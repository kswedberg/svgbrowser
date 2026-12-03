import AppKit
import Foundation
import Testing

@testable import SVGBrowser

@Test func splitsNamesIntoWords() {
    #expect(Tagger.words(in: "arrowLeft_24px-Bold") == ["arrow", "left", "px", "bold"])
    #expect(Tagger.words(in: "accept-199") == ["accept"])
}

@Test func tagsIncludeSynonymsAndFolders() {
    var tagger = Tagger()
    let tags = tagger.tags(name: "trash-can", title: nil, folder: "remix/System")
    #expect(tags.starts(with: ["trash"]))
    #expect(tags.contains("delete") && tags.contains("remix") && tags.contains("system"))
    #expect(!tags.contains("svg") && !tags.contains("px"))
}

@Test func searchRanksNameMatchesBeforeTagMatches() {
    let base = URL(fileURLWithPath: "/icons")
    let files = [
        SVGFile(url: base.appending(path: "a/trash.svg"), relativePath: "a/trash.svg", tags: ["trash", "delete"]),
        SVGFile(url: base.appending(path: "b/delete-row.svg"), relativePath: "b/delete-row.svg", tags: ["delete", "row"]),
        SVGFile(url: base.appending(path: "b/delete.svg"), relativePath: "b/delete.svg", tags: ["delete"]),
        SVGFile(url: base.appending(path: "c/home.svg"), relativePath: "c/home.svg", tags: ["home"]),
    ]
    #expect(SVGSearch.search(files, query: " Delete ").map(\.name) == ["delete", "delete-row", "trash"])
    #expect(SVGSearch.search(files, query: "del row").map(\.name) == ["delete-row"])
    #expect(SVGSearch.search(files, query: "").count == 4)
}

@Test func roundsNumbersWithoutBreakingArcFlags() {
    #expect(SVGOptimizer.roundNumbers(in: "M0.12345 10-0.5000\n  L1.9999.5") == "M.123 10-.5 L2 .5")
    // "0 01.665" is flags 0 and 1 followed by 1.665; must stay intact.
    #expect(SVGOptimizer.roundNumbers(in: "a12.083 12.083 0 01.665 6.479") == "a12.083 12.083 0 01.665 6.479")
    #expect(SVGOptimizer.compact(-0.0001) == "-0")
}

@Test func optimizerRemovesCruftAndKeepsReferencedIDs() {
    let svg = """
        <?xml version="1.0"?>
        <!-- Generator: Illustrator -->
        <svg xmlns="http://www.w3.org/2000/svg" xmlns:inkscape="http://www.inkscape.org/namespaces/inkscape"
             xmlns:xlink="http://www.w3.org/1999/xlink" version="1.1" id="Layer_1" x="0px" y="0px" viewBox="0 0 24 24">
          <metadata>junk</metadata>
          <defs><linearGradient id="g"><stop offset="0"/></linearGradient></defs>
          <g></g>
          <path inkscape:label="x" id="unused" fill="url(#g)" d="M1.23456 2L3 4"/>
        </svg>
        """
    #expect(SVGOptimizer.optimize(svg) == #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><defs><linearGradient id="g"><stop offset="0"/></linearGradient></defs><path fill="url(#g)" d="M1.235 2L3 4"/></svg>"#)
    #expect(SVGOptimizer.optimize("not svg") == "not svg")
    // Transforms keep every decimal: scale(.023) would shrink a 1024-unit icon from 24 to 23.55 px.
    let scaled = #"<svg xmlns="http://www.w3.org/2000/svg"><path transform="scale(0.0234375)" d="M0 0h1024"/></svg>"#
    #expect(SVGOptimizer.optimize(scaled).contains(#"transform="scale(0.0234375)""#))
}

@Test func spriteMovesRootAttributesAndPrefixesInternalIDs() {
    let a = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor"><path d="M1 1"/></svg>"#
    let b = #"<svg xmlns="http://www.w3.org/2000/svg" width="16px" height="16"><defs><clipPath id="a"><rect width="4" height="4"/></clipPath></defs><path clip-path="url(#a)" d="M2 2"/></svg>"#
    let sprite = SVGSprite.build([("Home", a), ("home", b), ("bad", "<nope")])
    #expect(sprite.contains(#"<symbol id="home" viewBox="0 0 24 24" fill="none" stroke="currentColor"><path d="M1 1"/></symbol>"#))
    #expect(sprite.contains(#"<symbol id="home-2" viewBox="0 0 16 16"><defs><clipPath id="home-2-a">"#))
    #expect(sprite.contains(#"clip-path="url(#home-2-a)""#))
    #expect(sprite.contains("<!-- skipped bad: not valid XML -->"))
}

@Test func countsTopLevelFoldersIncludingNestedOnes() {
    let base = URL(fileURLWithPath: "/icons")
    let files = ["root.svg", "remix/Design/a.svg", "remix/Map/b.svg", "feather/c.svg"].map {
        SVGFile(url: base.appending(path: $0), relativePath: $0)
    }
    let folders = SVGScanner.topFolders(files)
    #expect(folders.map(\.name) == ["feather", "remix"])
    #expect(folders.map(\.count) == [1, 2])
}

@Test func arrowKeysMoveThroughSectionedGrid() {
    // Two sections, 3 columns: [0 1 2 / 3 4] and [0 1 2 / 3 4 5 / 6].
    let counts = [5, 7]
    func move(_ d: MoveDirection, _ s: Int, _ i: Int) -> [Int] {
        let p = GridNavigation.move(d, from: (s, i), counts: counts, columns: 3)
        return [p.section, p.index]
    }
    #expect(move(.right, 0, 1) == [0, 2])
    #expect(move(.right, 0, 4) == [1, 0])     // end of section → next section
    #expect(move(.left, 1, 0) == [0, 4])      // start of section → previous section
    #expect(move(.down, 0, 1) == [0, 4])
    #expect(move(.down, 0, 2) == [0, 4])      // shorter row below → last SVG
    #expect(move(.down, 0, 4) == [1, 1])      // last row → same column of next section
    #expect(move(.up, 1, 2) == [0, 4])        // column 2 is missing in the last row above → its last SVG
    #expect(move(.up, 1, 0) == [0, 3])
    #expect(move(.up, 1, 6) == [1, 3])
    #expect(move(.down, 1, 6) == [1, 6])      // last SVG stays put
    #expect(move(.first, 1, 4) == [0, 0])     // ⌘↑/⌥↑
    #expect(move(.last, 0, 2) == [1, 6])      // ⌘↓/⌥↓
    #expect(move(.left, 0, 0) == [0, 0])
}

@Test func shiftArrowsGrowAndShrinkTheSelectionFromTheAnchor() {
    let ids = Array("abcdefgh").map(String.init)
    func extend(_ selection: Set<String>, lead: Int, to newLead: Int) -> [String] {
        GridNavigation.extend(selection, ids: ids, anchor: 2, lead: lead, to: newLead).sorted()
    }
    #expect(extend(["c"], lead: 2, to: 3) == ["c", "d"])  // ⇧→ from the anchor
    #expect(extend(["c", "d"], lead: 3, to: 6) == ["c", "d", "e", "f", "g"])  // ⇧↓ a row of 3
    #expect(extend(["c", "d", "e", "f", "g"], lead: 6, to: 3) == ["c", "d"])  // ⇧↑ back shrinks
    #expect(extend(["c", "d"], lead: 3, to: 1) == ["b", "c"])  // past the anchor
    #expect(extend(["c", "h"], lead: 2, to: 3) == ["c", "d", "h"])  // a ⌘-clicked SVG stays
}

@Test func fromRootDropsPrologBeforeSVGTag() {
    let svg = """
        <?xml version="1.0" encoding="utf-8"?>
        <!-- Generator: Adobe Illustrator, SVG Export Plug-In -->
        <!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">
        <svg xmlns="http://www.w3.org/2000/svg"><path d="M1 1"/></svg>
        """
    #expect(SVGText.fromRoot(svg) == #"<svg xmlns="http://www.w3.org/2000/svg"><path d="M1 1"/></svg>"#)
    #expect(SVGText.fromRoot("<svg>x</svg>") == "<svg>x</svg>")
    #expect(SVGText.fromRoot("<svgfoo/>") == "<svgfoo/>")  // not an <svg> tag: unchanged
}

@Test func spacesOutPackedArcFlags() {
    // Heroicons' badge-check: flags 0 0, then 1.946 and -.806; the implicit repeat packs 1.946.806.
    #expect(SVGText.spacingArcFlags(inPath: "M7.8 4.7a3.42 3.42 0 001.946-.806 3.42 3.42 0 001.946.806")
            == "M7.8 4.7a3.42 3.42 0 0 0 1.946-.806 3.42 3.42 0 0 0 1.946.806")
    #expect(SVGText.spacingArcFlags(inPath: "M6 3a1 1 0 011-1h.01A3.7 3.7 0 0118 12.683")
            == "M6 3a1 1 0 0 1 1-1h.01A3.7 3.7 0 0 1 18 12.683")
    #expect(SVGText.spacingArcFlags(inPath: "a1e1 1e1 0 1,0 2e-1 3") == "a1e1 1e1 0 1 ,0  2e-1 3")  // extra spaces are harmless
    // Numbers outside arcs are untouched, even ones that look like flags.
    #expect(SVGText.spacingArcFlags(inPath: "M0 0l01 10c1 1 0 01 1 1") == "M0 0l01 10c1 1 0 01 1 1")
    let svg = #"<svg><path d="M0 0a1 1 0 011 1"/><path id='a' d='M2 2l1 1'/></svg>"#
    #expect(SVGText.spacingArcFlags(svg) == #"<svg><path d="M0 0a1 1 0 0 1 1 1"/><path id='a' d='M2 2l1 1'/></svg>"#)
}

@MainActor @Test func onlyNearBlackOneColorSVGsTurnWhiteOnDark() throws {
    func nearBlack(_ body: String) throws -> Bool {
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10">"# + body + "</svg>"
        return SVGImageCache.isNearBlack(try #require(NSImage(data: Data(svg.utf8))))
    }
    #expect(try nearBlack(#"<rect width="10" height="5"/>"#))                                  // default fill
    #expect(try nearBlack(##"<path d="M0 5h10" stroke="#202020" stroke-width="4" fill="none"/>"##)) // Orion
    #expect(try nearBlack(#"<rect width="10" height="10" fill="currentColor" opacity=".4"/>"#)) // duotone layer
    #expect(try !nearBlack(#"<rect width="10" height="10"/><rect width="4" height="4" fill="red"/>"#))
    #expect(try !nearBlack(##"<rect width="10" height="10"/><path d="M2 5h6" stroke="#fff" stroke-width="2"/>"##))
    #expect(try !nearBlack(""))                                                                // nothing drawn
}

@Test func localFilesAreNotOffloaded() {
    #expect(!SVGScanner.isOffloaded(URL(fileURLWithPath: #filePath)))
    #expect(!SVGScanner.isOffloaded(URL(fileURLWithPath: "/no/such/file.svg")))
}

@Test func statusBarTextLikeFinder() {
    #expect(StatusBar.text(shown: 1, selectedShown: 0, selectedTotal: 0) == "1 SVG")
    #expect(StatusBar.text(shown: 8550, selectedShown: 0, selectedTotal: 0) == "8,550 SVGs")
    #expect(StatusBar.text(shown: 240, selectedShown: 3, selectedTotal: 3) == "3 of 240 selected")
    #expect(StatusBar.text(shown: 240, selectedShown: 3, selectedTotal: 5) == "3 of 240 selected (5 in total)")
    #expect(StatusBar.loadingText(downloads: 0) == "Scanning and tagging SVGs…")
    #expect(StatusBar.loadingText(downloads: 99) == "Scanning and tagging SVGs…")
    #expect(StatusBar.loadingText(downloads: 3642) == "Downloading 3,642 SVGs from iCloud. This can take a few minutes.")
}

@Test func externalEntitiesAreNeverResolved() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let secret = dir.appending(path: "secret.txt")
    try "SECRET-42".write(to: secret, atomically: true, encoding: .utf8)
    let svg = """
        <?xml version="1.0"?>
        <!DOCTYPE svg [<!ENTITY leak SYSTEM "\(secret.absoluteString)">]>
        <svg xmlns="http://www.w3.org/2000/svg"><title>&leak;</title><path d="M1 1"/></svg>
        """
    #expect(!SVGOptimizer.optimize(svg).contains("SECRET-42"))
    #expect(!SVGSprite.build([("leak", svg)]).contains("SECRET-42"))
}

@Test func tagFileKeepsHandEditsAndIsNeverOverwrittenWhenUnreadable() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appending(path: UUID().uuidString)
    try fm.createDirectory(at: base.appending(path: "sub"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: base) }
    let svg = #"<svg xmlns="http://www.w3.org/2000/svg"/>"#
    try svg.write(to: base.appending(path: "arrow.svg"), atomically: true, encoding: .utf8)
    try svg.write(to: base.appending(path: "sub/bell.svg"), atomically: true, encoding: .utf8)
    let tagFile = base.appending(path: SVGScanner.tagFileName)

    // First scan writes tags for both files.
    let first = SVGScanner.load(base: base, regenerateTags: false)
    #expect(first.tagFileError == nil)
    #expect(first.files.allSatisfy { $0.modified != nil })  // previews redraw when this changes
    let written = try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: tagFile))
    #expect(Set(written.keys) == ["arrow.svg", "sub/bell.svg"])

    // A hand edit survives, and so does the entry of a file that is missing (renamed, not downloaded).
    try JSONEncoder().encode(["arrow.svg": ["custom"], "sub/bell.svg": ["kept"]]).write(to: tagFile)
    try fm.removeItem(at: base.appending(path: "sub/bell.svg"))
    let second = SVGScanner.load(base: base, regenerateTags: false)
    #expect(second.files.map(\.tags) == [["custom"]])
    let afterMissing = try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: tagFile))
    #expect(afterMissing == ["arrow.svg": ["custom"], "sub/bell.svg": ["kept"]])

    // An unreadable tag file is reported and left exactly as it was.
    try "{ broken".write(to: tagFile, atomically: true, encoding: .utf8)
    let third = SVGScanner.load(base: base, regenerateTags: false)
    #expect(third.tagFileError != nil)
    #expect(try String(contentsOf: tagFile, encoding: .utf8) == "{ broken")
    #expect(third.files.first?.tags.isEmpty == false)  // tags still generated for this session

    // So is a tag file that cannot be read at all: no permission, or only in iCloud while offline.
    let edited = #"{"arrow.svg": ["custom"]}"#
    try edited.write(to: tagFile, atomically: true, encoding: .utf8)
    try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: tagFile.path)
    let fourth = SVGScanner.load(base: base, regenerateTags: false)
    try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: tagFile.path)
    #expect(fourth.tagFileError != nil)
    #expect(try String(contentsOf: tagFile, encoding: .utf8) == edited)

    // Regenerate rebuilds the file from the files that exist.
    _ = SVGScanner.load(base: base, regenerateTags: true)
    let rebuilt = try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: tagFile))
    #expect(Set(rebuilt.keys) == ["arrow.svg"])
}

@Test func cancelledScanSavesNoTags() async throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appending(path: UUID().uuidString)
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: base) }
    try #"<svg xmlns="http://www.w3.org/2000/svg"/>"#.write(to: base.appending(path: "arrow.svg"), atomically: true, encoding: .utf8)
    // A newer scan cancelled this one: it skips tagging, so it must not save the empty tags.
    let result = await Task.detached {
        withUnsafeCurrentTask { $0?.cancel() }
        return SVGScanner.load(base: base, regenerateTags: false)
    }.value
    #expect(result.files.count == 1)
    #expect(!fm.fileExists(atPath: base.appending(path: SVGScanner.tagFileName).path))
}

@Test func readsTheEncodingAFileDeclares() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appending(path: UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    func svg(_ encoding: String) -> String {
        #"<?xml version="1.0" encoding="\#(encoding)"?><svg xmlns="http://www.w3.org/2000/svg"><title>Café</title></svg>"#
    }
    // UTF-16 has a byte-order mark; ISO-8859-1 is named only by the XML declaration.
    for (name, encoding) in [("UTF-16", String.Encoding.utf16), ("ISO-8859-1", .isoLatin1)] {
        let url = dir.appending(path: "\(name).svg")
        try svg(name).data(using: encoding)!.write(to: url)
        #expect(SVGText.read(url) == svg(name))
    }
}

@MainActor @Test func previewStepsThroughShownSVGsAndWraps() {
    let base = URL(fileURLWithPath: "/icons")
    func section(_ id: String, _ names: [String]) -> FolderSection {
        FolderSection(id: id, title: id, files: names.map { SVGFile(url: base.appending(path: "\(id)/\($0)"), relativePath: "\(id)/\($0)") })
    }
    let preview = PreviewModel()
    preview.show("b/y.svg", in: [section("a", ["x.svg"]), section("b", ["y.svg", "z.svg"])])
    #expect(preview.currentID == "b/y.svg" && preview.selection == ["b/y.svg"])
    preview.step(1)
    #expect(preview.currentID == "b/z.svg")
    preview.step(1)
    #expect(preview.currentID == "a/x.svg")   // wraps past the end
    preview.step(-1)
    #expect(preview.currentID == "b/z.svg")   // and back past the start
    preview.move(.first)
    #expect(preview.currentID == "a/x.svg")
    preview.move(.last)
    #expect(preview.currentID == "b/z.svg")
}

@Test func infoTrayFollowsLastSelectedSVG() {
    let order = ["a", "b", "c", "d", "e"]
    func target(_ current: String?, _ old: Set<String>, _ new: Set<String>) -> String? {
        InfoTray.target(current: current, old: old, new: new, order: order)
    }
    #expect(target(nil, [], ["c"]) == "c")                       // click
    #expect(target("c", ["c"], ["d"]) == "d")                    // click another, or an arrow key
    #expect(target("b", ["b"], ["b", "e"]) == "e")               // ⌘-click adds one
    #expect(target("b", ["b"], ["b", "c", "d"]) == "d")          // ⇧-click down: the range's far end
    #expect(target("d", ["d"], ["b", "c", "d"]) == "b")          // ⇧-click up
    #expect(target(nil, [], Set(order)) == "a")                  // Select All with nothing shown yet
    #expect(target("b", ["b", "e"], ["e"]) == "e")              // ⌘-click removes the shown SVG
    #expect(target("b", ["b", "e"], ["b"]) == "b")              // removing another keeps it
    #expect(target("b", ["b"], []) == nil)                       // Deselect All
    #expect(target(nil, [], ["x", "y"]) == "x")                  // not shown: ID order, not set order
}

@Test func dimensionsComeFromSizeOrViewBox() {
    #expect(SVGText.dimensions(#"<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24"/>"#) == "24 × 24")
    #expect(SVGText.dimensions(#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 256"/>"#) == "512 × 256")
    #expect(SVGText.dimensions(#"<svg xmlns="http://www.w3.org/2000/svg"/>"#) == nil)
}
