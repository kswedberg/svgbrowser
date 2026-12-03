import SwiftUI

/// State of the single preview window (like Quick Look): the SVGs it steps through and which one shows.
@MainActor @Observable
final class PreviewModel {
    private(set) var ids: [SVGFile.ID] = []
    private(set) var index = 0

    var currentID: SVGFile.ID? { ids.indices.contains(index) ? ids[index] : nil }

    /// The shown SVG as a one-item selection, so the Edit and File menu commands act on it.
    var selection: Set<SVGFile.ID> {
        get { currentID.map { [$0] } ?? [] }
        set {}  // Deselect All has nothing to deselect here.
    }

    /// Shows `id`; the arrow keys then step through the SVGs in `sections`, in display order.
    func show(_ id: SVGFile.ID, in sections: [FolderSection]) {
        ids = sections.flatMap { $0.files.map(\.id) }
        index = ids.firstIndex(of: id) ?? 0
    }

    /// Arrow keys step to the previous or next SVG, wrapping around; ⌘↑/⌘↓ and ⌥↑/⌥↓ go to the first or last.
    func move(_ direction: MoveDirection) {
        switch direction {
        case .left, .up: step(-1)
        case .right, .down: step(1)
        case .first: index = 0
        case .last: index = max(0, ids.count - 1)
        }
    }

    /// Next (+1) or previous (-1), wrapping around at either end.
    func step(_ delta: Int) {
        guard !ids.isEmpty else { return }
        index = ((index + delta) % ids.count + ids.count) % ids.count
    }
}

struct PreviewWindow: View {
    @Environment(Library.self) private var library
    @Environment(PreviewModel.self) private var preview
    @Environment(\.dismissWindow) private var dismissWindow

    private var file: SVGFile? {
        preview.currentID.flatMap { id in library.files.first { $0.id == id } }
    }

    private var subtitle: String {
        guard let file else { return "" }
        return "\(preview.index + 1) of \(preview.ids.count) · \(file.relativePath)"
    }

    private var copyAction: (@MainActor () -> Void)? {
        guard let id = preview.currentID else { return nil }
        return { library.copy([id], format: .web) }
    }

    var body: some View {
        @Bindable var preview = preview
        Group {
            if let file {
                LargePreview(file: file)
            } else {
                ContentUnavailableView("No SVG", systemImage: "photo")
            }
        }
        .frame(minWidth: 320, maxWidth: .infinity, minHeight: 320, maxHeight: .infinity)
        .navigationTitle(file?.name ?? "Preview")
        .navigationSubtitle(subtitle)
        .focusedSceneValue(\.selection, $preview.selection)
        .background(EditCommandResponder(
            takesFocus: true,
            focusRequest: 0,
            copy: copyAction,
            selectAll: nil,
            move: { preview.move($0) },
            cancel: { dismissWindow(id: "preview") }))
    }
}

private struct LargePreview: View {
    let file: SVGFile
    @AppStorage("previewColors") private var colors = PreviewColors.automatic
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colors.isDark(in: colorScheme)
        Group {
            if let image = SVGImageCache.image(for: file.url, modified: file.modified, points: 1024, onDark: dark) {
                Image(nsImage: image).renderingMode(image.isTemplate ? .template : .original)
                    .resizable().interpolation(.high).scaledToFit().foregroundStyle(.white)
            } else {
                Image(systemName: "questionmark.square.dashed").font(.largeTitle).foregroundStyle(.secondary)
            }
        }
        .padding(32)
        .background { PreviewTile(colors: colors, dark: dark).clipShape(.rect(cornerRadius: 12)) }
        .padding(24)
        .contextMenu { CopyMenu(targets: [file.id]) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(file.name)
    }
}

/// View Source: one window per SVG, in library order. Capped, so Select All then ⌥⌘U cannot open
/// thousands of windows.
@MainActor func openSourceWindows(for ids: Set<SVGFile.ID>, in library: Library, with openWindow: OpenWindowAction) {
    for file in library.files.lazy.filter({ ids.contains($0.id) }).prefix(10) {
        openWindow(id: "source", value: file.id)
    }
}

/// View Source window for one SVG: the file's text exactly as it is on disk, read-only.
struct SourceView: View {
    @Environment(Library.self) private var library
    let id: SVGFile.ID?

    var body: some View {
        if let file = library.files.first(where: { $0.id == id }) {
            SourceContent(file: file)
                .navigationTitle("\(file.name) Source")
                .navigationSubtitle(file.relativePath)
        } else {
            ContentUnavailableView("SVG Not Found", systemImage: "questionmark.square.dashed")
        }
    }
}

private struct SourceContent: View {
    let file: SVGFile
    @State private var source: String?
    @State private var unreadable = false

    var body: some View {
        Group {
            if unreadable {
                ContentUnavailableView("Can’t Read File", systemImage: "exclamationmark.triangle")
            } else {
                SourceTextView(text: source ?? "")
            }
        }
        .frame(minWidth: 320, maxWidth: .infinity, minHeight: 200, maxHeight: .infinity)
        // Reads the file off the main body pass; again when the file changes on disk.
        .task(id: file.modified) {
            source = Library.read(file)
            unreadable = source == nil
        }
    }
}

/// Read-only, selectable, monospaced text. An NSTextView, because SwiftUI `Text` lays out the
/// whole string at once and gets slow on large files.
private struct SourceTextView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        // TextKit 1 with noncontiguous layout. TextKit 2 lays out a whole paragraph at once, and a
        // minified SVG is one paragraph: a 1.3 MB file took 0.2–0.6 s per scroll, selection or redraw.
        let textView = NSTextView(usingTextLayoutManager: false)
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.isVerticallyResizable = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.autoresizingMask = .width  // wrap lines to the window width
        textView.isEditable = false
        textView.isRichText = false  // one font for all of the text
        textView.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let textView = scrollView.documentView as! NSTextView
        // Only on a real change, so redraws keep the reader's selection and scroll position.
        if textView.string != text { textView.string = text }
    }
}

/// The Get Info tray at the bottom of the sidebar: whether it is open, and which SVG it shows.
@MainActor @Observable
final class InfoTray {
    /// Open, or minimized to its header. Kept between launches.
    var isOpen = UserDefaults.standard.bool(forKey: "showInfo") {
        didSet { UserDefaults.standard.set(isOpen, forKey: "showInfo") }
    }
    /// The last selected SVG, or the one Get Info was chosen for.
    var fileID: SVGFile.ID?

    /// The SVG that Get Info and Show in Finder act on, given `ids` (the selection, the SVG in the
    /// preview, or a right-clicked SVG): the one the tray shows when it is among `ids`, else the first
    /// of `ids` in library order.
    func file(for ids: Set<SVGFile.ID>, in library: Library) -> SVGFile? {
        if let fileID, ids.contains(fileID), let file = library.files.first(where: { $0.id == fileID }) { return file }
        return library.files.first { ids.contains($0.id) }
    }

    /// Get Info: opens the tray on `file(for:in:)`.
    func show(_ ids: Set<SVGFile.ID>, in library: Library) {
        if let file = file(for: ids, in: library) { fileID = file.id }
        isOpen = true
    }

    /// File › Show in Finder: opens a Finder window with `file(for:in:)` selected.
    func showInFinder(_ ids: Set<SVGFile.ID>, in library: Library) {
        guard let file = file(for: ids, in: library) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }

    /// The SVG to show after the selection changes from `old` to `new`, given the shown order:
    /// - one SVG added: that one.
    /// - several added at once (⇧-click, Select All): the one farthest from the current SVG, which is
    ///   where a ⇧-click range ends.
    /// - none added: the current SVG while it stays selected, else the first selected one.
    nonisolated static func target(
        current: SVGFile.ID?, old: Set<SVGFile.ID>, new: Set<SVGFile.ID>, order: [SVGFile.ID]
    ) -> SVGFile.ID? {
        let added = new.subtracting(old)
        if added.count == 1 { return added.first }
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        // SVGs that are not shown come last; the ID breaks ties, so the result does not depend on set order.
        func position(_ id: SVGFile.ID) -> Int { rank[id] ?? Int.max }
        if !added.isEmpty {
            guard let current, let from = rank[current] else {
                return added.min { (position($0), $0) < (position($1), $1) }
            }
            return added.max { (abs(position($0) - from), $0) < (abs(position($1) - from), $1) }
        }
        if let current, new.contains(current) { return current }
        return new.min { (position($0), $0) < (position($1), $1) }
    }
}

/// File › Get Info (⌘I): a tray at the bottom of the sidebar with facts about the last selected SVG.
/// Minimized, only its header shows. It is a `safeAreaBar` on the folder list, so rows scroll under
/// it and can all still be scrolled into view, and the system's scroll edge effect marks rows under it.
/// No background or shadow of its own: the sidebar is Liquid Glass, and glass takes no material on top.
struct InfoTrayView: View {
    @Environment(Library.self) private var library
    @Environment(InfoTray.self) private var tray
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var file: SVGFile? {
        tray.fileID.flatMap { id in library.files.first { $0.id == id } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { tray.isOpen.toggle() } label: {
                HStack {
                    Label("Info", systemImage: "info.circle")
                    Spacer()
                    Image(systemName: "chevron.up")
                        .rotationEffect(.degrees(tray.isOpen ? 180 : 0))
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(tray.isOpen ? "Minimize the info tray (⌘I)" : "Show info for the selected SVG (⌘I)")
            .accessibilityLabel("Info")
            .accessibilityValue(tray.isOpen ? "Open" : "Minimized")

            if tray.isOpen {
                Group {
                    if let file {
                        InfoContent(file: file)
                    } else {
                        Text("No Selection")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    }
                }
                // Reduce Motion: a crossfade instead of sliding up.
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy, value: tray.isOpen)
    }
}

private struct InfoContent: View {
    let file: SVGFile
    @State private var info: SVGInfo?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SVGThumbnail(url: file.url, modified: file.modified, size: 32)
                Text(file.name)
                    .font(.headline)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                row("Size", info?.size ?? "—")
                row("Dimensions", info?.dimensions ?? "—")
                row("Where", file.url.deletingLastPathComponent().path, lines: 3)
                row("Created", info?.created?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                row("Modified", info?.modified?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                row("Tags", file.tags.isEmpty ? "None" : file.tags.joined(separator: ", "), lines: 4)
            }
            .font(.caption)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Reads the file off the main body pass; again for another SVG, or when the file changes on disk.
        .task(id: file) { info = SVGInfo(url: file.url) }
    }

    /// Line limits keep long paths and tag lists from making the tray taller than the sidebar;
    /// the full text is in the tooltip. Labels differ by weight, not `.secondary`, which is too faint on glass.
    private func row(_ label: String, _ value: String, lines: Int = 2) -> some View {
        GridRow {
            Text(label).fontWeight(.semibold).gridColumnAlignment(.trailing)
            Text(value)
                .lineLimit(lines)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(value)
        }
    }
}

/// File facts for the Info window.
struct SVGInfo {
    let size: String
    let dimensions: String?
    let created: Date?
    let modified: Date?

    init(url: URL) {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey])
        let bytes = values?.fileSize ?? 0
        let short = bytes.formatted(.byteCount(style: .file))
        // "319 bytes", or "1.2 KB (1,234 bytes)" like Finder.
        size = bytes < 1000 ? short : "\(short) (\(bytes.formatted()) bytes)"
        created = values?.creationDate
        modified = values?.contentModificationDate
        dimensions = (try? String(contentsOf: url, encoding: .utf8)).flatMap(SVGText.dimensions)
    }
}
