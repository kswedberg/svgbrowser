import AppKit
import Observation

@MainActor @Observable
final class Library {
    private(set) var files: [SVGFile] = []
    private(set) var sections: [FolderSection] = []
    private(set) var topFolders: [(name: String, count: Int)] = []
    /// Bumped after every load, so views can refresh values they derive from `sections`.
    private(set) var revision = 0
    private(set) var isLoading = false
    /// How many SVGs the running scan waits for iCloud to download; 0 when none.
    private(set) var downloadCount = 0
    private(set) var tagFileError: String?

    var baseURL: URL? {
        didSet {
            UserDefaults.standard.set(baseURL?.path, forKey: Self.baseFolderKey)
            reload()
        }
    }

    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// Identifies the newest scan, so a replaced scan's download count is ignored.
    @ObservationIgnored private var loadID = 0
    private static let baseFolderKey = "baseFolder"

    init() {
        var isDirectory: ObjCBool = false
        if let path = UserDefaults.standard.string(forKey: Self.baseFolderKey),
            FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue
        {
            baseURL = URL(fileURLWithPath: path, isDirectory: true)
            reload()
        }
    }

    func reload(regenerateTags: Bool = false) {
        loadTask?.cancel()
        guard let base = baseURL else {
            files = []
            sections = []
            topFolders = []
            return
        }
        isLoading = true
        downloadCount = 0
        loadID += 1
        let id = loadID
        loadTask = Task {
            let result = await Task.detached(priority: .userInitiated) {
                SVGScanner.load(base: base, regenerateTags: regenerateTags) { count in
                    Task { @MainActor in if self.loadID == id { self.downloadCount = count } }
                }
            }.value
            guard !Task.isCancelled else { return }
            files = result.files
            sections = SVGScanner.sections(result.files, rootTitle: base.lastPathComponent)
            topFolders = SVGScanner.topFolders(result.files)
            revision += 1
            tagFileError = result.tagFileError
            isLoading = false
            downloadCount = 0
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Choose"
        panel.message = "Choose the folder that holds your SVGs. Subfolders are included."
        if panel.runModal() == .OK, let url = panel.url { baseURL = url }
    }

    enum CodeFormat {
        /// Starts at the `<svg` tag (no XML declaration, comments or DOCTYPE), ready to inline in HTML.
        /// Used by ⌘C and drag and drop.
        case web
        /// The file exactly as it is.
        case fileContents
        case optimized
    }

    /// Code of the given SVGs in library order, one per line when several.
    func code(for ids: Set<SVGFile.ID>, format: CodeFormat) -> String? {
        let svgs = files.filter { ids.contains($0.id) }.compactMap(Self.read)
        guard !svgs.isEmpty else { return nil }
        let code = switch format {
        case .web: svgs.map(SVGText.fromRoot)
        case .fileContents: svgs
        case .optimized: svgs.map(SVGOptimizer.optimize)
        }
        return code.joined(separator: "\n")
    }

    func copy(_ ids: Set<SVGFile.ID>, format: CodeFormat) {
        guard let code = code(for: ids, format: format) else { return NSSound.beep() }
        Self.setPasteboard(code)
    }

    /// Drag payload: the same web-ready code as ⌘C, as plain text, so editors and IDEs insert it.
    /// Dragging a selected SVG drags the whole selection; an unselected one drags only itself.
    func dragItem(_ file: SVGFile, selection: Set<SVGFile.ID>) -> NSItemProvider {
        let ids = selection.contains(file.id) ? selection : [file.id]
        return NSItemProvider(object: (code(for: ids, format: .web) ?? "") as NSString)
    }

    func copySprite(_ ids: Set<SVGFile.ID>) {
        let items = files.filter { ids.contains($0.id) }.compactMap { file in
            Self.read(file).map { (name: file.name, svg: SVGOptimizer.optimize($0)) }
        }
        guard !items.isEmpty else { return NSSound.beep() }
        Self.setPasteboard(SVGSprite.build(items))
    }

    /// The file's text, in whatever encoding it declares (UTF-8 when none). Also used by View Source.
    static func read(_ file: SVGFile) -> String? {
        var encoding = String.Encoding.utf8
        return try? String(contentsOf: file.url, usedEncoding: &encoding)
    }

    private static func setPasteboard(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }
}
