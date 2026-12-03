import SwiftUI

@main
struct SVGBrowserApp: App {
    @State private var library = Library()
    @State private var preview = PreviewModel()
    @State private var info = InfoTray()

    var body: some Scene {
        Window("SVG Browser", id: "main") {
            ContentView()
                .environment(library)
                .environment(preview)
                .environment(info)
                .frame(minWidth: 560, minHeight: 400)
        }
        .commands {
            SidebarCommands()
            BrowserCommands(library: library, info: info)
        }
        Settings {
            SettingsView()
                .environment(library)
        }
        // Double-click an SVG. One window, like Quick Look; it shows whichever SVG was opened last.
        Window("Preview", id: "preview") {
            PreviewWindow()
                .environment(library)
                .environment(preview)
                .environment(info)  // its context menu has Get Info
        }
        .defaultSize(width: 520, height: 560)
        // File › View Source (⌥⌘U): one window per SVG; opening the same SVG again brings its window forward.
        WindowGroup("Source", id: "source", for: SVGFile.ID.self) { $id in
            SourceView(id: id)
                .environment(library)
        }
        .defaultSize(width: 640, height: 520)
        Window("SVG Browser Help", id: "help") {
            HelpView()
        }
        .defaultSize(width: 620, height: 720)
    }
}

enum ViewMode: String {
    case grid, list
}

/// Preview tile size range for each view mode, in points, for the toolbar slider.
struct PreviewSize {
    let range: ClosedRange<Double>
    let `default`: Double

    static let grid = PreviewSize(range: 32...128, default: 48)
    static let list = PreviewSize(range: 16...64, default: 28)
    static func of(_ mode: ViewMode) -> PreviewSize { mode == .grid ? grid : list }
}

extension FocusedValues {
    /// The browser window's SVG selection, for the Edit menu. A binding, not closures: focused
    /// values are compared on every update, and closures never compare equal.
    @Entry var selection: Binding<Set<SVGFile.ID>>?
    /// Edit › Search (⌥⌘F) sets this to true; the browser window then focuses its search field and resets it.
    @Entry var searchRequest: Binding<Bool>?
}

/// File › Open Folder, Edit › copy and selection items, View › grid/list and Reload, Help.
/// Edit › Copy and Select All are the standard items; the list and grid handle them.
struct BrowserCommands: Commands {
    let library: Library
    let info: InfoTray
    @FocusedBinding(\.selection) private var selection
    @FocusedBinding(\.searchRequest) private var searchRequest
    @AppStorage("viewMode") private var mode = ViewMode.grid
    @AppStorage("showStatusBar") private var showStatusBar = true
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open Folder…") { library.chooseFolder() }
                .keyboardShortcut("o")
            // Opens or minimizes the info tray at the bottom of the sidebar.
            Button(info.isOpen ? "Hide Info" : "Get Info") {
                if info.isOpen { info.isOpen = false } else { info.show(selection ?? [], in: library) }
            }
            .keyboardShortcut("i")
            // ⌥⌘U, as for View Source in Safari and Chrome.
            Button("View Source") { openSourceWindows(for: selection ?? [], in: library, with: openWindow) }
                .keyboardShortcut("u", modifiers: [.command, .option])
                .disabled((selection ?? []).isEmpty)
            // ⌥⌘R, as for Reveal in Finder in VS Code. Shows the last selected SVG, like Get Info.
            Button("Show in Finder") { info.showInFinder(selection ?? [], in: library) }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled((selection ?? []).isEmpty)
        }
        // ⌥⌘F moves to the search field, as in Finder and Mail.
        CommandGroup(after: .textEditing) {
            Button("Search") { searchRequest = true }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(searchRequest == nil)
        }
        CommandGroup(after: .pasteboard) {
            let ids = selection ?? []
            Button("Deselect All") { selection = [] }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(ids.isEmpty)
            Divider()
            // Edit › Copy (⌘C) is the standard item, so it still copies text in the search field;
            // for SVGs it copies the web-ready code ("Copy for Web" in the context menu).
            Button("Copy File Contents") { library.copy(ids, format: .fileContents) }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(ids.isEmpty)
            Button("Copy Optimized") { library.copy(ids, format: .optimized) }
                .keyboardShortcut("c", modifiers: [.command, .control])
                .disabled(ids.isEmpty)
            Button("Copy as Sprite") { library.copySprite(ids) }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(ids.isEmpty)
        }
        // After the sidebar item: an inline picker brings its own separators, which would lead the menu.
        CommandGroup(after: .sidebar) {
            Button(showStatusBar ? "Hide Status Bar" : "Show Status Bar") { showStatusBar.toggle() }
                .keyboardShortcut("/")
            Picker("View", selection: $mode) {
                Text("as Grid").tag(ViewMode.grid).keyboardShortcut("1")
                Text("as List").tag(ViewMode.list).keyboardShortcut("2")
            }
            .pickerStyle(.inline)  // adds its own separators
            .labelsHidden()
            // Not while a scan runs: a second scan could read the tag file before the first one rewrites it.
            Button("Reload") { library.reload() }
                .keyboardShortcut("r")
                .disabled(library.baseURL == nil || library.isLoading)
        }
        CommandGroup(replacing: .help) {
            Button("SVG Browser Help") { openWindow(id: "help") }
                .keyboardShortcut("?")
        }
    }
}

struct ContentView: View {
    @Environment(Library.self) private var library
    @AppStorage("viewMode") private var mode = ViewMode.grid
    @State private var query = ""
    @State private var selection = Set<SVGFile.ID>()
    /// Sidebar selection, kept between launches: `[""]` is All SVGs, otherwise top-level folder names.
    @State private var scopes = Self.savedScopes()
    @AppStorage("showStatusBar") private var showStatusBar = true
    @AppStorage("gridPreviewSize") private var gridPreviewSize = PreviewSize.grid.default
    @AppStorage("listPreviewSize") private var listPreviewSize = PreviewSize.list.default
    /// Folder sections or search results. Cached, so selection clicks don't re-run the search;
    /// refreshed when the query, the folder or the library changes.
    @State private var sections: [FolderSection] = []
    /// IDs of the SVGs in `sections`, for the status bar's "N of M selected".
    @State private var visibleIDs = Set<SVGFile.ID>()
    /// The view mode whose content last took keyboard focus. The grid or list takes focus when it first
    /// appears and after a view-mode switch, like Finder's file view; not on folder changes, so keyboard
    /// navigation in the sidebar keeps working.
    @State private var focusedMode: ViewMode?
    @FocusState private var searchFocused: Bool
    /// Set by Edit › Search; a plain Bool binding, because focused values must not hold closures.
    @State private var searchRequest = false
    @Environment(InfoTray.self) private var info

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    private static func savedScopes() -> Set<String> {
        let defaults = UserDefaults.standard
        if let saved = defaults.stringArray(forKey: "scopes") { return Set(saved) }
        return [defaults.string(forKey: "scope") ?? ""]  // saved before multiple folders could be selected
    }

    /// Selected folders that still exist. Empty means all SVGs, including after a reload removes them.
    private var activeFolders: Set<String> {
        scopes.intersection(library.topFolders.map(\.name))
    }

    private func isInScope(_ folder: String) -> Bool {
        activeFolders.isEmpty || activeFolders.contains(String(folder.prefix { $0 != "/" }))
    }

    private func updateSections() {
        if isSearching {
            let results = SVGSearch.search(library.files, query: query).filter { isInScope($0.folder) }
            sections = results.isEmpty
                ? [] : [FolderSection(id: "results", title: countLabel(results.count, "result", "results"), files: results)]
        } else {
            sections = library.sections.filter { isInScope($0.id) }
        }
        visibleIDs = Set(sections.flatMap { $0.files.map(\.id) })
    }

    private var title: String {
        guard !activeFolders.isEmpty else { return library.baseURL?.lastPathComponent ?? "SVG Browser" }
        return activeFolders.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.formatted(.list(type: .and))
    }


    var body: some View {
        NavigationSplitView {
            // The tray goes on here, not inside SidebarView, so tray changes don't rebuild the folder list.
            SidebarView(selection: $scopes)
                // Hard: the tray shows text at rest, so rows under it need a backing, not just a fade.
                .scrollEdgeEffectStyle(.hard, for: .bottom)
                .safeAreaBar(edge: .bottom, spacing: 0) { InfoTrayView() }
        } detail: {
            detail
        }
        .dropDestination(for: URL.self) { urls, _ in
            // A dropped folder becomes the base folder; anything else is ignored.
            if let url = urls.first, (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                library.baseURL = url
            }
        }
        .onChange(of: library.baseURL) {
            selection = []
            scopes = [""]
        }
        // The info tray follows the last selected SVG.
        .onChange(of: selection) { old, new in
            info.fileID = InfoTray.target(
                current: info.fileID, old: old, new: new, order: sections.flatMap { $0.files.map(\.id) })
        }
        // Done after the update, not from inside the sidebar table's delegate callback.
        .onChange(of: scopes) { old, new in
            // "All SVGs" and folders exclude each other: whichever was just picked wins.
            if new.isEmpty {
                scopes = [""]
            } else if new.contains(""), new.count > 1 {
                scopes = old.contains("") ? new.subtracting([""]) : [""]
            } else {
                UserDefaults.standard.set(Array(new), forKey: "scopes")
            }
        }
        .onChange(of: query, initial: true) { updateSections() }
        .onChange(of: activeFolders) { updateSections() }
        .onChange(of: library.revision) {
            // The selection outlives folder and search changes, but not files deleted or renamed on disk.
            selection.formIntersection(library.files.map(\.id))
            updateSections()
        }
    }

    private var detail: some View {
        VStack(spacing: 0) {
            // Tag-file problems would otherwise only show in Settings.
            if let error = library.tagFileError {
                TagFileBanner(message: error)
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showStatusBar, library.baseURL != nil {
                StatusBar(
                    // A Reload keeps the icons showing, so the status bar is where it reports progress.
                    text: library.isLoading && !library.files.isEmpty
                        ? StatusBar.loadingText(downloads: library.downloadCount)
                        : StatusBar.text(
                            shown: visibleIDs.count,
                            selectedShown: selection.lazy.filter(visibleIDs.contains).count,
                            selectedTotal: selection.count),
                    previewSize: mode == .grid ? $gridPreviewSize : $listPreviewSize,
                    range: PreviewSize.of(mode).range)
            }
        }
            // The toolbar has no background (so it lines up with the sidebar); keep scrolled content out from under it.
            .clipped()
            .focusedSceneValue(\.selection, $selection)
            .focusedSceneValue(\.searchRequest, $searchRequest)
            .searchable(text: $query, prompt: "Search names and tags")
            .searchFocused($searchFocused)
            .onChange(of: searchRequest) { _, requested in
                guard requested else { return }
                searchFocused = true
                searchRequest = false
            }
            .navigationTitle(title)
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .toolbar {
                ToolbarItemGroup {
                    Picker("View", selection: $mode) {
                        Label("Grid", systemImage: "square.grid.2x2").tag(ViewMode.grid)
                        Label("List", systemImage: "list.bullet").tag(ViewMode.list)
                    }
                    .pickerStyle(.segmented)
                    .help("Show as grid or list")

                    Button("Copy as Sprite", systemImage: "square.stack.3d.up") {
                        library.copySprite(selection)
                    }
                    .disabled(selection.isEmpty)
                    .help("Copy the selected SVGs as one SVG sprite (⇧⌘C)")

                    Button("Reload", systemImage: "arrow.clockwise") { library.reload() }
                        .disabled(library.baseURL == nil || library.isLoading)
                        .help("Rescan the folder (⌘R)")
                }
            }
    }

    @ViewBuilder private var content: some View {
        if library.baseURL == nil {
            ContentUnavailableView {
                Label("Choose an SVG Folder", systemImage: "folder")
            } description: {
                Text("Choose or drop a folder. SVGs in all of its subfolders are listed.")
            } actions: {
                Button("Choose Folder…") { library.chooseFolder() }
                    .keyboardShortcut(.defaultAction)
            }
        } else if library.isLoading && library.files.isEmpty {
            ProgressView(StatusBar.loadingText(downloads: library.downloadCount))
                .multilineTextAlignment(.center)
                .padding()
        } else if sections.isEmpty {
            if isSearching {
                ContentUnavailableView.search(text: query)
            } else {
                ContentUnavailableView("No SVGs Found", systemImage: "photo", description: Text("This folder has no .svg files."))
            }
        } else if mode == .list {
            SVGListView(
                sections: sections, selection: $selection, showPath: isSearching, previewSize: listPreviewSize,
                takesFocus: focusedMode != mode)
                .id(activeFolders) // a new folder choice starts scrolled to the top
                .onAppear { focusedMode = mode }
        } else {
            SVGGridView(
                sections: sections, selection: $selection, showPath: isSearching, previewSize: gridPreviewSize,
                takesFocus: focusedMode != mode)
                .id(activeFolders)
                .onAppear { focusedMode = mode }
        }
    }
}

/// Finder-style status bar under the content: the SVG count (and selection) centered, and the
/// preview size slider at the trailing edge. View › Hide Status Bar (⌘/) turns it off.
struct StatusBar: View {
    let text: String
    @Binding var previewSize: Double
    let range: ClosedRange<Double>

    /// "240 SVGs", "3 of 240 selected", or, when the selection reaches past what is shown
    /// (it survives folder and search changes), "3 of 240 selected (5 in total)".
    nonisolated static func text(shown: Int, selectedShown: Int, selectedTotal: Int) -> String {
        guard selectedTotal > 0 else { return countLabel(shown, "SVG", "SVGs") }
        let base = "\(selectedShown.formatted()) of \(shown.formatted()) selected"
        return selectedTotal == selectedShown ? base : "\(base) (\(selectedTotal.formatted()) in total)"
    }

    /// What a running scan is doing. Waiting on 100 or more iCloud downloads is worth a warning;
    /// fewer finish in a few seconds (about 25 a second).
    nonisolated static func loadingText(downloads: Int) -> String {
        guard downloads >= 100 else { return "Scanning and tagging SVGs…" }
        return "Downloading \(countLabel(downloads, "SVG", "SVGs")) from iCloud. This can take a few minutes."
    }

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .help(text)  // long messages truncate in a narrow window
            .padding(.horizontal, 104)  // stays centered and clear of the slider
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) {
                Slider(value: $previewSize, in: range) { Text("Preview Size") }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 96)
                    .help("Preview size")
            }
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
    }
}

struct TagFileBanner: View {
    let message: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
                .accessibilityHidden(true)
            // No fixedSize: its ideal height at a narrow width would become the window's minimum height.
            Text(message)
                .lineLimit(2)
                .help(message)
            Spacer(minLength: 8)
            SettingsLink { Text("Open Settings") }
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.yellow.opacity(0.15))
        .accessibilityElement(children: .contain)
    }
}

struct SidebarView: View {
    @Environment(Library.self) private var library
    /// ⌘-click and ⇧-click select several folders.
    @Binding var selection: Set<String>

    var body: some View {
        List(selection: $selection) {
            if !library.files.isEmpty {
                Label("All SVGs", systemImage: "square.grid.2x2")
                    .badge(library.files.count)
                    // Plain String tags: a `String?` tag is not selectable by clicking.
                    .tag("")
                Section("Folders") {
                    ForEach(library.topFolders, id: \.name) { folder in
                        Label(folder.name, systemImage: "folder")
                            .badge(folder.count)
                            .tag(folder.name)
                    }
                }
            }
        }
        .navigationSplitViewColumnWidth(min: 160, ideal: 200)
    }
}

/// "1 SVG", "8,550 SVGs". English only, like the rest of the UI.
func countLabel(_ count: Int, _ one: String, _ many: String) -> String {
    "\(count.formatted()) \(count == 1 ? one : many)"
}

struct SVGListView: View {
    @Environment(Library.self) private var library
    @Environment(PreviewModel.self) private var preview
    @Environment(\.openWindow) private var openWindow
    let sections: [FolderSection]
    @Binding var selection: Set<SVGFile.ID>
    let showPath: Bool
    let previewSize: CGFloat
    let takesFocus: Bool
    @FocusState private var isFocused: Bool

    var body: some View {
        // A table drag asks every selected row for an item. Only the first selected row supplies the
        // combined code; the rest return nil, so the drop gets the selection once, as one text item.
        let firstSelected = sections.lazy.flatMap(\.files).first { selection.contains($0.id) }?.id
        ScrollViewReader { proxy in
            List(selection: $selection) {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.files) { file in
                            HStack(spacing: 10) {
                                SVGThumbnail(url: file.url, modified: file.modified, size: previewSize)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(file.name)
                                    if showPath {
                                        Text(file.relativePath).font(.caption).foregroundStyle(.secondary)
                                    }
                                    // Quieter than the name: smaller and lighter.
                                    Text(file.tags.joined(separator: ", "))
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.vertical, 2)
                            .help(file.tooltip)
                            // List rows use itemProvider: onDrag on a row stops clicks from selecting it.
                            .itemProvider {
                                !selection.contains(file.id) || file.id == firstSelected
                                    ? library.dragItem(file, selection: selection) : nil
                            }
                        }
                    } header: {
                        // Headers are tagged with the folder ID; without this, Select All selects them too.
                        Text(section.title).selectionDisabled()
                    }
                }
            }
            // The table's own context menu targets the clicked row, or the selection when that row is in it;
            // double-click (and Return) opens the preview.
            .contextMenu(forSelectionType: SVGFile.ID.self) { ids in
                CopyMenu(targets: ids)
            } primaryAction: { ids in
                guard let id = sections.lazy.flatMap(\.files).first(where: { ids.contains($0.id) })?.id else { return }
                preview.show(id, in: sections)
                openWindow(id: "preview")
            }
            // ⌘↑/⌘↓: the first or last SVG. The table itself does this for ⌥↑/⌥↓, as in Finder, and
            // ⇧↑/⇧↓ extend the selection.
            // shortcut: after ⌘↑/⌘↓, ⇧↑/⇧↓ need one plain arrow first, because the table only extends from
            // selections it made itself; ⌥↑/⌥↓ don't have this problem.
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                guard press.modifiers.contains(.command), press.modifiers.isDisjoint(with: [.shift, .option, .control]),
                      let file = press.key == .upArrow ? sections.first?.files.first : sections.last?.files.last
                else { return .ignored }
                selection = [file.id]
                scroll(press.key == .upArrow ? .top : .bottom, with: proxy)
                return .handled
            }
            // Home and End scroll without changing the selection. The table's own versions stop short:
            // it measures rows lazily, so the list's height changes after it scrolls.
            .onKeyPress(keys: [.home, .end]) { press in
                scroll(press.key == .home ? .top : .bottom, with: proxy)
                return .handled
            }
            .focused($isFocused)
            .onAppear { if takesFocus { isFocused = true } }
            // The list (an AppKit table) takes focus on click, so SwiftUI's copy hook works here.
            .onCopyCommand(perform: selection.isEmpty ? nil : {
                library.code(for: selection, format: .web).map { [NSItemProvider(object: $0 as NSString)] } ?? []
            })
        }
    }

    /// The top is the first section, so its header shows too.
    private func scroll(_ edge: VerticalEdge, with proxy: ScrollViewProxy) {
        if edge == .top, let first = sections.first {
            proxy.scrollTo(first.id, anchor: .top)
        } else if let last = sections.last?.files.last {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }
}

struct SVGGridView: View {
    @Environment(Library.self) private var library
    @Environment(PreviewModel.self) private var preview
    @Environment(\.openWindow) private var openWindow
    let sections: [FolderSection]
    @Binding var selection: Set<SVGFile.ID>
    let showPath: Bool
    let previewSize: CGFloat
    let takesFocus: Bool
    @State private var focusRequest = 0
    /// Last clicked or arrow-key-selected SVG; ⇧-click and ⇧-arrows select from here, arrow keys move from here.
    @State private var anchor: SVGFile.ID?
    /// Where ⇧-arrows or ⇧-click last extended the selection to; arrow keys then move on from here.
    @State private var lead: SVGFile.ID?
    @State private var contentWidth: CGFloat = 0
    /// Home/End and the first/last SVG scroll to an edge: `proxy.scrollTo` cannot reach a cell of a
    /// nested lazy grid that is far from the screen.
    @State private var scrollPosition = ScrollPosition()

    /// The tile (preview plus its padding) with room for a name; small previews fit more columns.
    private var cellWidth: CGFloat { max(80, SVGThumbnail.tileSize(previewSize) + 40) }
    private static let spacing: CGFloat = 8
    private static let inset: CGFloat = 16

    /// Matches what the adaptive `GridItem` fits in one row, for up and down arrows.
    private var columns: Int {
        max(1, Int((contentWidth - 2 * Self.inset + Self.spacing) / (cellWidth + Self.spacing)))
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // One grid per section, so the pinned headers can span the full width.
                LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                    ForEach(sections) { section in
                        Section {
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: cellWidth), spacing: Self.spacing, alignment: .top)],
                                spacing: Self.spacing
                            ) {
                                ForEach(section.files) { cell($0) }
                            }
                            .padding(Self.inset)
                        } header: {
                            Text(section.title)
                                .font(.headline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, Self.inset)
                                .padding(.vertical, 6)
                                .background(.bar)
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
            }
            .scrollPosition($scrollPosition)
            .background(EditCommandResponder(
                takesFocus: takesFocus, focusRequest: focusRequest, copy: copyAction, selectAll: selectAll,
                move: { direction in
                    guard let id = move(direction) else { return }
                    switch direction {
                    case .first: scrollPosition.scrollTo(edge: .top)
                    case .last: scrollPosition.scrollTo(edge: .bottom)
                    default: proxy.scrollTo(id)
                    }
                },
                extend: { if let id = move($0, extending: true) { proxy.scrollTo(id) } },
                scroll: { scrollPosition.scrollTo(edge: $0 == .top ? .top : .bottom) },
                open: selection.isEmpty ? nil : openSelection))
        }
    }

    /// Arrow keys move the selection from the lead (where ⇧ last extended it to) or else the anchor; with
    /// neither they select the first SVG. With `extending` (⇧), the selection grows or shrinks from the anchor.
    /// Returns the SVG moved to, so the caller can scroll to it.
    private func move(_ direction: MoveDirection, extending: Bool = false) -> SVGFile.ID? {
        guard let first = sections.first?.files.first else { return nil }
        guard let start = position(of: lead) ?? position(of: anchor) ?? (direction == .last ? (0, 0) : nil) else {
            return select(first.id)
        }
        let target = GridNavigation.move(
            direction, from: start, counts: sections.map(\.files.count), columns: columns)
        let id = sections[target.section].files[target.index].id
        let ids = sections.flatMap { $0.files.map(\.id) }
        guard extending, let anchor, let from = ids.firstIndex(of: anchor), let to = ids.firstIndex(of: id) else {
            return select(id)
        }
        let lead = lead.flatMap { ids.firstIndex(of: $0) } ?? from
        selection = GridNavigation.extend(selection, ids: ids, anchor: from, lead: lead, to: to)
        self.lead = id
        return id
    }

    /// (section, index) of an SVG shown in the grid.
    private func position(of id: SVGFile.ID?) -> (section: Int, index: Int)? {
        guard let id, let s = sections.firstIndex(where: { $0.files.contains { $0.id == id } }),
              let i = sections[s].files.firstIndex(where: { $0.id == id }) else { return nil }
        return (s, i)
    }

    private func select(_ id: SVGFile.ID) -> SVGFile.ID {
        selection = [id]
        anchor = id
        lead = nil
        return id
    }

    /// Double-click, Return, or VoiceOver's Open Preview action.
    private func openPreview(_ id: SVGFile.ID) {
        preview.show(id, in: sections)
        openWindow(id: "preview")
    }

    /// Return: the preview of the first selected SVG, as in the list.
    private func openSelection() {
        guard let id = sections.lazy.flatMap(\.files).first(where: { selection.contains($0.id) })?.id else { return }
        openPreview(id)
    }

    private var copyAction: (@MainActor () -> Void)? {
        guard !selection.isEmpty else { return nil }
        let ids = selection
        return { library.copy(ids, format: .web) }
    }

    /// Click selects, ⌘-click toggles, ⇧-click adds the range from the anchor (like Finder's list view).
    private func click(_ file: SVGFile) {
        focusRequest += 1
        // Click count and modifier keys come only from a mouse event: reading `clickCount` from another event
        // throws. VoiceOver's press arrives with whatever event came last, often a key press: a plain click.
        let event = NSApp.currentEvent.flatMap { [.leftMouseDown, .leftMouseUp].contains($0.type) ? $0 : nil }
        let flags = event?.modifierFlags ?? []
        if event?.clickCount == 2, flags.isDisjoint(with: [.command, .shift]) {
            openPreview(file.id)
            return
        }
        let ids = sections.flatMap { $0.files.map(\.id) }
        if flags.contains(.shift), let anchor, let from = ids.firstIndex(of: anchor), let to = ids.firstIndex(of: file.id) {
            selection.formUnion(ids[min(from, to)...max(from, to)])
            lead = file.id  // ⇧-arrows go on from here
        } else if flags.contains(.command) {
            if selection.contains(file.id) { selection.remove(file.id) } else { selection.insert(file.id) }
            anchor = file.id
            lead = nil
        } else {
            selection = [file.id]
            anchor = file.id
            lead = nil
        }
    }

    private func selectAll() {
        selection = Set(sections.flatMap { $0.files.map(\.id) })
    }

    private func cell(_ file: SVGFile) -> some View {
        let isSelected = selection.contains(file.id)
        return VStack(spacing: 6) {
            SVGThumbnail(url: file.url, modified: file.modified, size: previewSize)
            Text(file.name)
                .font(.caption)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            if showPath {
                Text(file.relativePath)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, minHeight: SVGThumbnail.tileSize(previewSize) + 32, alignment: .top)
        .padding(6)
        .background(isSelected ? Color.accentColor.opacity(0.25) : .clear, in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onTapGesture { click(file) }
        .help(file.tooltip)
        .onDrag { library.dragItem(file, selection: selection) }
        // Like Finder: right-clicking a selected item acts on the whole selection.
        .contextMenu { CopyMenu(targets: selection.contains(file.id) ? selection : [file.id]) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        // VoiceOver's press (VO-Space); the tap gesture alone gives the button no press action.
        .accessibilityAction { click(file) }
        // Double-click's job, which VoiceOver can't do (VO-⌘-Space lists actions).
        .accessibilityAction(named: "Open Preview") { openPreview(file.id) }
    }
}

/// Gives the grid an AppKit first responder so the standard Edit › Copy and Select All, and the
/// arrow keys, reach it. (SwiftUI focus does not move to a grid on click unless system keyboard
/// navigation is on.)
struct EditCommandResponder: NSViewRepresentable {
    /// Become first responder when first added to the window.
    let takesFocus: Bool
    /// Changing this makes the view first responder.
    let focusRequest: Int
    /// nil disables Edit › Copy.
    let copy: (@MainActor () -> Void)?
    /// nil disables Edit › Select All.
    let selectAll: (@MainActor () -> Void)?
    let move: @MainActor (MoveDirection) -> Void
    /// ⇧-arrow keys: extend the selection; the default ignores them.
    var extend: @MainActor (MoveDirection) -> Void = { _ in }
    /// Home and End: scroll to the top or bottom without changing the selection.
    var scroll: @MainActor (VerticalEdge) -> Void = { _ in }
    /// Esc; nil leaves it to the rest of the responder chain.
    var cancel: (@MainActor () -> Void)? = nil
    /// Return and Enter; nil leaves them to the rest of the responder chain.
    var open: (@MainActor () -> Void)? = nil

    final class ResponderView: NSView, NSMenuItemValidation {
        var copyAction: (@MainActor () -> Void)?
        var selectAllAction: (@MainActor () -> Void)?
        var moveAction: (@MainActor (MoveDirection) -> Void)?
        var scrollAction: (@MainActor (VerticalEdge) -> Void)?
        var cancelAction: (@MainActor () -> Void)?
        var extendAction: (@MainActor (MoveDirection) -> Void)?
        var openAction: (@MainActor () -> Void)?
        var focusRequest = 0
        var takesFocusInWindow = false

        override var acceptsFirstResponder: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard takesFocusInWindow, window != nil else { return }
            takesFocusInWindow = false
            // Next run-loop turn: after SwiftUI has finished placing its own views.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeFirstResponder(self)
            }
        }

        @objc func copy(_ sender: Any?) { copyAction?() }
        override func selectAll(_ sender: Any?) { selectAllAction?() }
        override func keyDown(with event: NSEvent) { interpretKeyEvents([event]) }
        override func moveLeft(_ sender: Any?) { moveAction?(.left) }
        override func moveRight(_ sender: Any?) { moveAction?(.right) }
        override func moveUp(_ sender: Any?) { moveAction?(.up) }
        override func moveDown(_ sender: Any?) { moveAction?(.down) }
        // ⌘↑/⌘↓ and ⌥↑/⌥↓ (standard key bindings): the first or last SVG, as in Finder.
        override func moveToBeginningOfDocument(_ sender: Any?) { moveAction?(.first) }
        override func moveToEndOfDocument(_ sender: Any?) { moveAction?(.last) }
        override func moveToBeginningOfParagraph(_ sender: Any?) { moveAction?(.first) }
        override func moveToEndOfParagraph(_ sender: Any?) { moveAction?(.last) }
        // ⌥↑/⌥↓ send these before the paragraph moves; ignored here, so they don't beep.
        override func moveBackward(_ sender: Any?) {}
        override func moveForward(_ sender: Any?) {}
        override func scrollToBeginningOfDocument(_ sender: Any?) { scrollAction?(.top) }
        override func scrollToEndOfDocument(_ sender: Any?) { scrollAction?(.bottom) }
        // ⇧-arrow keys (standard key bindings).
        override func moveLeftAndModifySelection(_ sender: Any?) { extendAction?(.left) }
        override func moveRightAndModifySelection(_ sender: Any?) { extendAction?(.right) }
        override func moveUpAndModifySelection(_ sender: Any?) { extendAction?(.up) }
        override func moveDownAndModifySelection(_ sender: Any?) { extendAction?(.down) }
        override func insertNewline(_ sender: Any?) {
            if let openAction { openAction() } else { super.insertNewline(sender) }
        }
        // keyDown routes Tab here too; pass focus on like any other control.
        override func insertTab(_ sender: Any?) { window?.selectNextKeyView(self) }
        override func insertBacktab(_ sender: Any?) { window?.selectPreviousKeyView(self) }
        override func cancelOperation(_ sender: Any?) {
            if let cancelAction { cancelAction() } else { super.cancelOperation(sender) }
        }

        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            switch item.action {
            case #selector(copy(_:)): copyAction != nil
            case #selector(selectAll(_:)): selectAllAction != nil
            default: true
            }
        }
    }

    func makeNSView(context: Context) -> ResponderView {
        let view = ResponderView()
        view.takesFocusInWindow = takesFocus
        return view
    }

    func updateNSView(_ view: ResponderView, context: Context) {
        view.copyAction = copy
        view.selectAllAction = selectAll
        view.moveAction = move
        view.scrollAction = scroll
        view.cancelAction = cancel
        view.extendAction = extend
        view.openAction = open
        if view.focusRequest != focusRequest {
            view.focusRequest = focusRequest
            view.window?.makeFirstResponder(view)
        }
    }
}

struct CopyMenu: View {
    @Environment(Library.self) private var library
    @Environment(InfoTray.self) private var info
    @Environment(\.openWindow) private var openWindow
    let targets: Set<SVGFile.ID>

    var body: some View {
        let many = targets.count > 1
        Button(many ? "Copy \(targets.count) SVGs for Web" : "Copy for Web") { library.copy(targets, format: .web) }
        Button(many ? "Copy Contents of \(targets.count) Files" : "Copy File Contents") { library.copy(targets, format: .fileContents) }
        Button(many ? "Copy \(targets.count) Optimized SVGs" : "Copy Optimized") { library.copy(targets, format: .optimized) }
        Divider()
        Button(many ? "Copy \(targets.count) SVGs as Sprite" : "Copy as Sprite") { library.copySprite(targets) }
        Divider()
        Button("Get Info") { info.show(targets, in: library) }
        Button("View Source") { openSourceWindows(for: targets, in: library, with: openWindow) }
        Button("Show in Finder") { info.showInFinder(targets, in: library) }
    }
}

struct SVGThumbnail: View {
    let url: URL
    /// Part of the input so an edited file draws anew; an unchanged input is never redrawn.
    let modified: Date?
    let size: CGFloat

    static func padding(_ size: CGFloat) -> CGFloat { size / 6 }
    /// Full tile width: the preview plus padding on both sides.
    static func tileSize(_ size: CGFloat) -> CGFloat { size + 2 * padding(size) }

    var body: some View {
        TiledSVG(url: url, modified: modified, size: size, padding: Self.padding(size), cornerRadius: 6)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
            .accessibilityHidden(true)
    }
}

/// An SVG on its preview tile, in the Settings › Previews colors: thumbnails, the info tray and the
/// Preview window. On a dark tile, near-black one-color SVGs are drawn in white.
struct TiledSVG: View {
    let url: URL
    let modified: Date?
    /// The size the image is rendered at (its longest side); SwiftUI then only scales it down.
    var points: CGFloat = 128
    /// A fixed preview size; nil fills the space offered.
    var size: CGFloat?
    let padding: CGFloat
    let cornerRadius: CGFloat

    @AppStorage("previewColors") private var colors = PreviewColors.automatic
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colors.isDark(in: colorScheme)
        Group {
            if let image = SVGImageCache.image(for: url, modified: modified, points: points, onDark: dark) {
                Image(nsImage: image).renderingMode(image.isTemplate ? .template : .original)
                    .resizable().interpolation(.high).scaledToFit().foregroundStyle(.white)
            } else {
                Image(systemName: "questionmark.square.dashed").foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .padding(padding)
        .background { PreviewTile(colors: colors, dark: dark).clipShape(.rect(cornerRadius: cornerRadius)) }
    }
}

/// Settings › Previews: the colors SVGs are drawn on. Saved as `previewColors`.
enum PreviewColors: String {
    case automatic, light, dark, checkerboard

    /// On a dark tile, near-black one-color SVGs are drawn in white.
    func isDark(in scheme: ColorScheme) -> Bool {
        switch self {
        case .light: false
        case .dark: true
        case .automatic, .checkerboard: scheme == .dark
        }
    }
}

/// The tile behind an SVG: white, dark gray (#121212) or a checkerboard in those colors.
struct PreviewTile: View {
    let colors: PreviewColors
    let dark: Bool

    var body: some View {
        let base = dark ? Color(white: 18 / 255) : .white
        if colors == .checkerboard {
            Canvas { context, size in
                let square: CGFloat = 8
                var squares = Path()
                for row in 0..<Int((size.height / square).rounded(.up)) {
                    for column in stride(from: row % 2, to: Int((size.width / square).rounded(.up)), by: 2) {
                        squares.addRect(CGRect(x: CGFloat(column) * square, y: CGFloat(row) * square, width: square, height: square))
                    }
                }
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(base))
                context.fill(squares, with: .color(dark ? Color(white: 0.2) : Color(white: 0.85)))
            }
        } else {
            base
        }
    }
}

@MainActor
enum SVGImageCache {
    private static let cache = NSCache<NSString, NSImage>()

    /// Keyed by path and modification date, so a file changed on disk is read again after a Reload.
    /// `points` is the longest side it is drawn at; SwiftUI then only scales down, so nothing blurs.
    /// With `onDark`, a near-black one-color SVG comes back as a template, for drawing in white.
    static func image(for url: URL, modified: Date?, points: CGFloat = 128, onDark: Bool = false) -> NSImage? {
        let key = "\(url.path)\n\(modified?.timeIntervalSinceReferenceDate ?? 0)\n\(points)\n\(onDark)" as NSString
        if let image = cache.object(forKey: key) { return image }
        // Packed arc flags confuse the renderer; a file the spacing leaves unchanged loads from its URL as before.
        // UTF-8 only, not `SVGText.read`: the spaced text goes to the renderer as UTF-8, and a UTF-16 file's
        // XML declaration would then name the wrong encoding, so it would not draw at all.
        let text = try? String(contentsOf: url, encoding: .utf8)
        let spaced = text.map(SVGText.spacingArcFlags)
        let loaded = spaced != text ? spaced.flatMap { NSImage(data: Data($0.utf8)) } : NSImage(contentsOf: url)
        guard let image = loaded, image.isValid, image.size.width > 0, image.size.height > 0 else {
            return nil
        }
        let scale = points / max(image.size.width, image.size.height)
        image.size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        image.isTemplate = onDark && isNearBlack(image)
        cache.setObject(image, forKey: key)
        return image
    }

    /// True when every visible pixel is near black: one-color icons, whether black comes from the
    /// default fill, `currentColor`, or an explicit color (Feather's `#000`, Orion's `#202020`).
    /// shortcut: a black icon with colored or white details stays as it is, so on a dark tile its
    /// black parts are hard to see. Recoloring the SVG code would not fix the 5 such icons in the
    /// author's 8,550, which draw white details on black.
    static func isNearBlack(_ image: NSImage) -> Bool {
        let side = 32
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = context.data else { return false }
        let pixels = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: side * side * 4)
        var visible = false
        for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] > 50 {
            // Premultiplied: near black means every channel is under 30 % of the alpha.
            if Int(max(pixels[i], pixels[i + 1], pixels[i + 2])) * 10 > Int(pixels[i + 3]) * 3 { return false }
            visible = true
        }
        return visible
    }
}

extension SVGFile {
    var tooltip: String { "\(relativePath)\nTags: \(tags.joined(separator: ", "))" }
}

struct SettingsView: View {
    @Environment(Library.self) private var library
    @AppStorage("previewColors") private var previewColors = PreviewColors.automatic
    @State private var confirmRegenerate = false

    var body: some View {
        Form {
            LabeledContent("SVG folder") {
                VStack(alignment: .leading) {
                    Text(library.baseURL?.path ?? "None")
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Button("Choose…") { library.chooseFolder() }
                }
            }
            .padding(.bottom, 12)
            LabeledContent("Previews") {
                VStack(alignment: .leading) {
                    Picker("Previews", selection: $previewColors) {
                        Text("Automatic").tag(PreviewColors.automatic)
                        Text("Light").tag(PreviewColors.light)
                        Text("Dark").tag(PreviewColors.dark)
                        Text("Checkerboard").tag(PreviewColors.checkerboard)
                    }
                    .labelsHidden()
                    .fixedSize()
                    Text("Automatic uses white in Light Mode and dark gray in Dark Mode. On dark gray, black one-color SVGs are drawn in white. Checkerboard follows the appearance too.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, 12)
            LabeledContent("Tags") {
                VStack(alignment: .leading) {
                    Text("Stored in \(SVGScanner.tagFileName) in the SVG folder. Edit that file to change tags; new SVGs get tags on reload.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Regenerate All Tags…") { confirmRegenerate = true }
                        .disabled(library.baseURL == nil || library.isLoading)
                        .help("Replaces every tag, including your edits")
                        // It can't be undone, so it asks first.
                        .confirmationDialog("Regenerate all tags?", isPresented: $confirmRegenerate) {
                            Button("Regenerate", role: .destructive) { library.reload(regenerateTags: true) }
                        } message: {
                            Text("Every SVG will get new tags, and your edits to \(SVGScanner.tagFileName) will be replaced. This action can't be undone.")
                        }
                    if let error = library.tagFileError {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
