import Foundation

struct SVGFile: Identifiable, Hashable, Sendable {
    let url: URL
    /// Path from the base folder, e.g. "remix/Design/brush-line.svg". Also the stable ID.
    let relativePath: String
    let name: String
    /// Relative folder, "" for files directly in the base folder.
    let folder: String
    /// When the file last changed, so previews redraw after an edit and a Reload.
    let modified: Date?
    var tags: [String] = []

    var id: String { relativePath }

    init(url: URL, relativePath: String, modified: Date? = nil, tags: [String] = []) {
        self.url = url
        self.relativePath = relativePath
        self.name = url.deletingPathExtension().lastPathComponent
        self.folder = (relativePath as NSString).deletingLastPathComponent
        self.modified = modified
        self.tags = tags
    }
}

struct FolderSection: Identifiable {
    let id: String
    let title: String
    let files: [SVGFile]
}

enum SVGScanner {
    static let tagFileName = "svg-tags.json"

    struct Result: Sendable {
        var files: [SVGFile]
        var tagFileError: String?
    }

    /// Finds every .svg under `base`, then attaches tags from `svg-tags.json`, generating
    /// tags only for files the data file does not know yet (so hand edits survive). Entries for
    /// files that were not found are kept: a renamed folder or an iCloud file that is not downloaded
    /// must not erase hand-edited tags. `regenerateTags` rebuilds the file from the files found.
    /// `downloading` gets the number of files tagging must wait for iCloud to download, when there are any.
    static func load(base: URL, regenerateTags: Bool, downloading: (Int) -> Void = { _ in }) -> Result {
        let baseDepth = base.standardizedFileURL.pathComponents.count
        var files: [SVGFile] = []
        var offloaded = Set<String>()
        let enumerator = FileManager.default.enumerator(
            at: base, includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants])
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension.lowercased() == "svg" else { continue }
            let relative = url.standardizedFileURL.pathComponents.dropFirst(baseDepth).joined(separator: "/")
            let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            // Reading an iCloud file that is not downloaded waits about a second for it alone; asking for
            // all of them first lets iCloud fetch them together, so tagging and previews don't crawl.
            if isOffloaded(url) {
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                offloaded.insert(relative)
            }
            files.append(SVGFile(url: url, relativePath: relative, modified: modified))
        }

        let tagURL = base.appendingPathComponent(tagFileName)
        var stored: [String: [String]] = [:]
        var tagError: String?
        if !regenerateTags, FileManager.default.fileExists(atPath: tagURL.path) {
            do {
                stored = try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: tagURL))
            } catch {
                // Never overwrite a data file we failed to read or decode: it may hold hand-edited tags.
                // Reading fails without permission, or offline for a file that is only in iCloud.
                return Result(
                    files: tagged(files, stored: [:], offloaded: offloaded, downloading: downloading),
                    tagFileError: "Could not read \(tagFileName): \(error.localizedDescription) Fix or delete the file. It was not overwritten.")
            }
        }

        files = tagged(files, stored: stored, offloaded: offloaded, downloading: downloading)
        // A newer scan replaced this one: its tagging stopped early, so its tags must not be saved.
        guard !Task.isCancelled else { return Result(files: files, tagFileError: nil) }
        var current = stored
        for file in files where stored[file.id] == nil { current[file.id] = file.tags }
        if current != stored {
            do {
                // One line per SVG keeps the file easy to read, edit and diff.
                let encoder = JSONEncoder()
                encoder.outputFormatting = .withoutEscapingSlashes
                let lines = try current.keys.sorted().map { path in
                    let key = String(decoding: try encoder.encode(path), as: UTF8.self)
                    let tags = String(decoding: try encoder.encode(current[path]!), as: UTF8.self)
                    return "  \(key): \(tags)"
                }
                try Data("{\n\(lines.joined(separator: ",\n"))\n}\n".utf8).write(to: tagURL, options: .atomic)
            } catch {
                tagError = "Tags were generated but could not be saved to \(tagFileName): \(error.localizedDescription)"
            }
        }
        return Result(files: files, tagFileError: tagError)
    }

    /// True for a file whose contents are in iCloud only. Reads the file's dataless flag: asking for
    /// `ubiquitousItemDownloadingStatusKey` instead made scanning 14,000 files take 25 s, not 0.1 s.
    static func isOffloaded(_ url: URL) -> Bool {
        var info = stat()
        return stat(url.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
    }

    /// Tags files `stored` does not know; reading those waits for any that are still in iCloud.
    private static func tagged(_ files: [SVGFile], stored: [String: [String]], offloaded: Set<String>,
                               downloading: (Int) -> Void) -> [SVGFile] {
        let waiting = offloaded.count { stored[$0] == nil }
        if waiting > 0 { downloading(waiting) }
        var tagger = Tagger()
        return files.map { file in
            var file = file
            // Once cancelled, skip tagging: each read can wait on an iCloud download.
            file.tags = stored[file.id] ?? (Task.isCancelled ? [] : tagger.tags(for: file))
            return file
        }
    }

    /// Top-level subfolders and how many SVGs each holds, nested folders included.
    static func topFolders(_ files: [SVGFile]) -> [(name: String, count: Int)] {
        Dictionary(grouping: files.filter { !$0.folder.isEmpty }) { String($0.folder.prefix { $0 != "/" }) }
            .map { (name: $0.key, count: $0.value.count) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func sections(_ files: [SVGFile], rootTitle: String) -> [FolderSection] {
        Dictionary(grouping: files, by: \.folder)
            .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            .map { folder, files in
                FolderSection(
                    id: folder,
                    title: folder.isEmpty ? rootTitle : folder,
                    files: files.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
            }
    }
}

enum SVGSearch {
    /// Every query word must match the name or the start of a tag. Name matches rank first.
    static func search(_ files: [SVGFile], query: String) -> [SVGFile] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let terms = q.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return files }

        return files.compactMap { file -> (rank: Int, file: SVGFile)? in
            let name = file.name.lowercased()
            guard terms.allSatisfy({ term in name.contains(term) || file.tags.contains { $0.hasPrefix(term) } })
            else { return nil }
            let rank =
                name == q ? 0
                : name.hasPrefix(q) ? 1
                : name.contains(q) ? 2
                : terms.allSatisfy(name.contains) ? 3
                : 4
            return (rank, file)
        }
        .sorted {
            $0.rank != $1.rank
                ? $0.rank < $1.rank
                : $0.file.name.localizedStandardCompare($1.file.name) == .orderedAscending
        }
        .map(\.file)
    }
}
