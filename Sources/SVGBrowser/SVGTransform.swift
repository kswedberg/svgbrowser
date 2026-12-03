import Foundation

/// A small, safe subset of what SVGO does: drops editor cruft and comments, unused IDs and
/// whitespace, and rounds coordinates to 3 decimals. Unparsable input is returned unchanged.
enum SVGOptimizer {
    static func optimize(_ svg: String) -> String {
        guard let doc = parseSVG(svg), let root = doc.rootElement() else { return svg }
        clean(root)

        for name in ["version", "baseProfile", "enable-background", "xml:space"] { root.removeAttribute(forName: name) }
        for name in ["x", "y"] where ["0", "0px"].contains(root.attribute(forName: name)?.stringValue) {
            root.removeAttribute(forName: name)
        }

        // IDs nobody references are dead weight (and collide when icons are inlined together).
        // shortcut: skipped when a <style> exists, since CSS #id selectors are not parsed.
        let elements = descendants(of: root)
        if !elements.contains(where: { $0.name == "style" }) {
            let referenced = referencedIDs(in: elements)
            for element in elements {
                if let id = element.attribute(forName: "id")?.stringValue, !referenced.contains(id) {
                    element.removeAttribute(forName: "id")
                }
            }
        }

        let usesXlink = elements.contains { $0.attributes?.contains { $0.name?.hasPrefix("xlink:") == true } == true }
        for ns in root.namespaces ?? [] {
            if let prefix = ns.name, editorPrefixes.contains(prefix) || (prefix == "xlink" && !usesXlink) {
                root.removeNamespace(forPrefix: prefix)
            }
        }
        return root.xmlString(options: [.nodeCompactEmptyElement])
    }

    static let editorPrefixes: Set<String> = ["inkscape", "sodipodi", "sketch", "serif", "rdf", "cc", "dc", "i", "x", "graph"]
    /// Not `transform`: 3 decimals turn scale(0.0234375) into scale(.023), and the icon shrinks 2 %.
    private static let numericAttributes: Set<String> = [
        "d", "points", "viewBox", "x", "y", "x1", "y1", "x2", "y2", "cx", "cy", "r", "rx", "ry",
        "width", "height", "stroke-width", "offset", "opacity", "fill-opacity", "stroke-opacity",
    ]

    private static func clean(_ element: XMLElement) {
        for child in element.children ?? [] {
            switch child.kind {
            case .comment, .processingInstruction:
                child.detach()
            case .text where element.name != "text" && element.name != "tspan" && element.name != "style":
                if child.stringValue?.allSatisfy(\.isWhitespace) == true { child.detach() }
            case .element:
                guard let el = child as? XMLElement else { continue }
                if el.name == "metadata" || editorPrefixes.contains(el.prefix ?? "") {
                    el.detach()
                    continue
                }
                clean(el)
                if (el.name == "g" || el.name == "defs"), el.childCount == 0, el.attributes?.isEmpty ?? true {
                    el.detach()
                }
            default:
                break
            }
        }
        for attr in element.attributes ?? [] {
            guard let name = attr.name else { continue }
            if let prefix = attr.prefix, editorPrefixes.contains(prefix) {
                element.removeAttribute(forName: name)
            } else if numericAttributes.contains(name), let value = attr.stringValue {
                attr.stringValue = roundNumbers(in: value)
            }
        }
    }

    /// Rounds decimals and collapses whitespace. A number directly after a digit or "." is left
    /// alone: in path data that digit may be an arc flag ("01.665" is flags 0, 1 and 1.665).
    static func roundNumbers(in value: String) -> String {
        let value = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let ns = value as NSString
        var result = ""
        var last = 0
        for match in decimal.matches(in: value, range: NSRange(location: 0, length: ns.length)) {
            let text = ns.substring(with: match.range)
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            last = match.range.location + match.range.length
            var rounded = Double(text).map(compact) ?? text
            // "1.9999.5" is 1.9999 then .5; once rounded to "2" it needs a separator.
            if !rounded.contains("."), last < ns.length, ns.character(at: last) == 0x2E { rounded += " " }
            result += rounded
        }
        return result + ns.substring(from: last)
    }

    private static let decimal = try! NSRegularExpression(pattern: #"(?<![\d.])-?(?:0|[1-9]\d*)?\.\d+(?![\deE])"#)

    /// 3 decimals, no trailing zeros, no leading zero. "-0" is kept so a negative sign that
    /// separates two path numbers ("10-0.0001") never merges them.
    static func compact(_ value: Double) -> String {
        var s = String(format: "%.3f", value)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        if s.hasPrefix("0.") {
            s.removeFirst()
        } else if s.hasPrefix("-0.") {
            s.remove(at: s.index(after: s.startIndex))
        }
        return s
    }
}

enum SVGText {
    /// The file's text: UTF-8, the encoding of a byte-order mark, or the 8-bit encoding its XML declaration
    /// names (`encoding="ISO-8859-1"`). nil when unreadable. Used for copying, View Source, tags and Get Info.
    static func read(_ url: URL) -> String? {
        var encoding = String.Encoding.utf8
        if let text = try? String(contentsOf: url, usedEncoding: &encoding) { return text }
        guard let data = try? Data(contentsOf: url),
              let name = String(decoding: data.prefix(200), as: UTF8.self)
                  .firstMatch(of: #/^\s*<\?xml[^>]*?encoding\s*=\s*["']([\w.:-]+)["']/#)?.output.1
        else { return nil }
        let declared = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard declared != kCFStringEncodingInvalidId else { return nil }
        return String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(declared)))
    }

    /// Drops everything before the root `<svg` tag: XML declaration, comments, DOCTYPE.
    /// Returns the input unchanged when it has no `<svg` tag.
    /// shortcut: entities declared in an internal DOCTYPE (old Illustrator exports) would no longer resolve;
    /// none occur in the test icons. Use `SVGOptimizer`, which expands them, if that changes.
    static func fromRoot(_ svg: String) -> String {
        guard let start = svg.firstRange(of: #/<svg[\s>/]/#)?.lowerBound else { return svg }
        return String(svg[start...])
    }

    /// "24 × 24" from the root's width and height, else from its viewBox; nil when neither says.
    static func dimensions(_ svg: String) -> String? {
        guard let root = parseSVG(svg)?.rootElement() else { return nil }
        func value(_ name: String) -> String? { root.attribute(forName: name)?.stringValue }
        if let width = value("width"), let height = value("height") { return "\(width) × \(height)" }
        let box = value("viewBox")?.split(whereSeparator: { $0 == " " || $0 == "," }) ?? []
        return box.count == 4 ? "\(box[2]) × \(box[3])" : nil
    }

    /// Puts a space after each arc flag in `d` attributes ("a1 1 0 011-1" becomes "a1 1 0 0 1 1-1").
    /// macOS's SVG renderer misreads some packed flags (Heroicons' badge-check and cake draw as
    /// scribbles); browsers read them correctly. Only previews use this; copied code is unchanged.
    static func spacingArcFlags(_ svg: String) -> String {
        svg.replacing(#/(\sd\s*=\s*)("[^"]*"|'[^']*')/#) { match in
            let value = match.output.2
            guard value.contains(where: { $0 == "a" || $0 == "A" }) else { return match.output.0 }
            return match.output.1 + spacingArcFlags(inPath: value)
        }
    }

    /// Path data with a space after every arc flag; everything else is copied as it is.
    static func spacingArcFlags(inPath path: Substring) -> String {
        let bytes = Array(path.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + 16)
        var arc = false, argument = 0, i = 0
        func isDigit(_ i: Int) -> Bool { i < bytes.count && bytes[i] >= 0x30 && bytes[i] <= 0x39 }
        while i < bytes.count {
            let c = bytes[i]
            if (c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A {  // a command letter
                arc = (c | 0x20) == 0x61
                argument = 0
                out.append(c); i += 1
            } else if arc && (argument % 7 == 3 || argument % 7 == 4) && (c == 0x30 || c == 0x31) {
                out += [c, 0x20]; i += 1; argument += 1   // a flag is always one digit
            } else if isDigit(i) || c == 0x2E || c == 0x2D || c == 0x2B {
                let start = i  // sign, digits, at most one ".", then an optional exponent
                if c == 0x2D || c == 0x2B { i += 1 }
                while isDigit(i) { i += 1 }
                if i < bytes.count && bytes[i] == 0x2E { i += 1; while isDigit(i) { i += 1 } }
                if i < bytes.count && (bytes[i] | 0x20) == 0x65 {
                    i += 1
                    if i < bytes.count && (bytes[i] == 0x2D || bytes[i] == 0x2B) { i += 1 }
                    while isDigit(i) { i += 1 }
                }
                out += bytes[start..<i]
                argument += 1
            } else {
                out.append(c); i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}

/// Combines SVGs into one hidden sprite of `<symbol>`s, used as `<svg><use href="#id"/></svg>`.
enum SVGSprite {
    static func build(_ items: [(name: String, svg: String)]) -> String {
        var usedIDs = Set<String>()
        var symbols: [String] = []
        for item in items {
            guard let doc = parseSVG(item.svg), let root = doc.rootElement() else {
                symbols.append("<!-- skipped \(item.name): not valid XML -->")
                continue
            }
            let symbolID = uniqueID(for: item.name, used: &usedIDs)
            let symbol = XMLElement(name: "symbol")
            symbol.setAttributesWith(["id": symbolID])
            if let viewBox = viewBox(of: root) { symbol.addAttribute(attribute("viewBox", viewBox)) }
            // Root presentation attributes (fill="none", stroke="currentColor", …) must move to the symbol.
            for attr in root.attributes ?? [] {
                guard let name = attr.name, (attr.prefix ?? "").isEmpty, !rootOnlyAttributes.contains(name) else { continue }
                symbol.addAttribute(attribute(name, attr.stringValue ?? ""))
            }
            for child in root.children ?? [] {
                child.detach()
                symbol.addChild(child)
            }
            prefixIDs(in: symbol, with: symbolID)
            symbols.append(symbol.xmlString(options: [.nodeCompactEmptyElement]))
        }
        let xlink = symbols.contains { $0.contains("xlink:") } ? #" xmlns:xlink="http://www.w3.org/1999/xlink""# : ""
        return """
            <svg xmlns="http://www.w3.org/2000/svg"\(xlink) aria-hidden="true" style="position:absolute;width:0;height:0;overflow:hidden">
            \(symbols.joined(separator: "\n"))
            </svg>
            """
    }

    private static let rootOnlyAttributes: Set<String> = [
        "id", "viewBox", "width", "height", "x", "y", "version", "baseProfile", "xml:space", "enable-background",
        "role", "aria-labelledby", "aria-describedby", "aria-hidden", "focusable",
    ]

    private static func viewBox(of root: XMLElement) -> String? {
        if let viewBox = root.attribute(forName: "viewBox")?.stringValue { return viewBox }
        func number(_ name: String) -> Double? {
            root.attribute(forName: name)?.stringValue.flatMap { Double($0.replacingOccurrences(of: "px", with: "")) }
        }
        guard let width = number("width"), let height = number("height") else { return nil }
        return "0 0 \(SVGOptimizer.compact(width)) \(SVGOptimizer.compact(height))"
    }

    static func uniqueID(for name: String, used: inout Set<String>) -> String {
        var slug = Tagger.words(in: name).joined(separator: "-")
        if slug.isEmpty || slug.first!.isNumber { slug = "icon-" + slug }
        var id = slug
        var n = 2
        while !used.insert(id).inserted {
            id = "\(slug)-\(n)"
            n += 1
        }
        return id
    }

    /// Internal IDs (gradients, clip paths, …) get the symbol ID as a prefix so icons cannot clash.
    private static func prefixIDs(in symbol: XMLElement, with prefix: String) {
        let elements = descendants(of: symbol).filter { $0 !== symbol }
        var renamed: [String: String] = [:]
        for element in elements {
            if let attr = element.attribute(forName: "id"), let old = attr.stringValue {
                renamed[old] = "\(prefix)-\(old)"
                attr.stringValue = renamed[old]
            }
        }
        guard !renamed.isEmpty else { return }
        for element in elements {
            for attr in element.attributes ?? [] {
                guard let name = attr.name, let value = attr.stringValue else { continue }
                if name.hasSuffix("href"), value.hasPrefix("#"), let new = renamed[String(value.dropFirst())] {
                    attr.stringValue = "#" + new
                } else if value.contains("url(") {
                    attr.stringValue = replacingURLRefs(in: value, renamed)
                }
            }
            // shortcut: only url(#id) is rewritten inside <style>, not #id selectors.
            if element.name == "style", let css = element.stringValue, css.contains("url(") {
                element.stringValue = replacingURLRefs(in: css, renamed)
            }
        }
    }

    private static func replacingURLRefs(in value: String, _ renamed: [String: String]) -> String {
        value.replacing(#/url\(\s*#([^)\s'"]+)\s*\)/#) { match in
            renamed[String(match.output.1)].map { "url(#\($0))" } ?? String(match.output.0)
        }
    }

    private static func attribute(_ name: String, _ value: String) -> XMLNode {
        XMLNode.attribute(withName: name, stringValue: value) as! XMLNode
    }
}

/// Parses SVG markup without resolving external entities. By default `XMLDocument` would paste in
/// files or URLs that an SVG references (`<!ENTITY x SYSTEM "file:///…">`), so a hostile icon could
/// put private files into copied code.
func parseSVG(_ svg: String) -> XMLDocument? {
    try? XMLDocument(xmlString: svg, options: [.nodeLoadExternalEntitiesNever])
}

func descendants(of element: XMLElement) -> [XMLElement] {
    [element] + (element.children ?? []).compactMap { $0 as? XMLElement }.flatMap(descendants)
}

func referencedIDs(in elements: [XMLElement]) -> Set<String> {
    var ids = Set<String>()
    for element in elements {
        for attr in element.attributes ?? [] {
            guard let name = attr.name, let value = attr.stringValue else { continue }
            if name.hasSuffix("href"), value.hasPrefix("#") { ids.insert(String(value.dropFirst())) }
            if name == "aria-labelledby" || name == "aria-describedby" { value.split(separator: " ").forEach { ids.insert(String($0)) } }
            for match in value.matches(of: #/url\(\s*#([^)\s'"]+)\s*\)/#) { ids.insert(String(match.output.1)) }
        }
    }
    return ids
}
