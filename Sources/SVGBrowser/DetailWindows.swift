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
            move: { preview.step($0 == .left || $0 == .up ? -1 : 1) },
            cancel: { dismissWindow(id: "preview") }))
    }
}

private struct LargePreview: View {
    let file: SVGFile

    var body: some View {
        Group {
            if let image = SVGImageCache.image(for: file.url, modified: file.modified, points: 1024) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: "questionmark.square.dashed").font(.largeTitle).foregroundStyle(.secondary)
            }
        }
        .padding(32)
        // Light tile so dark and currentColor icons stay visible in Dark Mode, as in the grid.
        .background(.white, in: .rect(cornerRadius: 12))
        .padding(24)
        .contextMenu { CopyMenu(targets: [file.id]) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(file.name)
    }
}

/// Get Info: one window per SVG, in library order. Capped, so Select All then ⌘I cannot open
/// thousands of windows.
@MainActor func openInfoWindows(for ids: Set<SVGFile.ID>, in library: Library, with openWindow: OpenWindowAction) {
    for file in library.files.lazy.filter({ ids.contains($0.id) }).prefix(10) {
        openWindow(value: file.id)
    }
}

/// Finder-style Get Info window for one SVG.
struct InfoView: View {
    @Environment(Library.self) private var library
    let id: SVGFile.ID?

    var body: some View {
        if let file = library.files.first(where: { $0.id == id }) {
            InfoContent(file: file)
                .navigationTitle("\(file.name) Info")
        } else {
            ContentUnavailableView("SVG Not Found", systemImage: "questionmark.square.dashed")
                .frame(width: 300, height: 200)
        }
    }
}

private struct InfoContent: View {
    let file: SVGFile
    @State private var info: SVGInfo?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                SVGThumbnail(url: file.url, modified: file.modified, size: 48)
                Text(file.name)
                    .font(.title3.bold())
                    .textSelection(.enabled)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                row("Kind", "SVG image")
                row("Size", info?.size ?? "—")
                row("Dimensions", info?.dimensions ?? "—")
                row("Where", file.url.deletingLastPathComponent().path)
                row("Created", info?.created?.formatted(date: .long, time: .shortened) ?? "—")
                row("Modified", info?.modified?.formatted(date: .long, time: .shortened) ?? "—")
                row("Tags", file.tags.isEmpty ? "None" : file.tags.joined(separator: ", "))
            }
            .font(.callout)
        }
        .padding(20)
        .frame(width: 360, alignment: .leading)
        // Reads the file off the main body pass; again when the file changes on disk.
        .task(id: file.modified) { info = SVGInfo(url: file.url) }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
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
