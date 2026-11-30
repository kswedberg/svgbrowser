import Foundation
import NaturalLanguage

/// Builds search tags from an SVG's file name, `<title>` and folder path. Name words are expanded
/// with their lemma, a curated icon-synonym table, and close neighbors from Apple's on-device
/// English word embedding (e.g. "trash" also gets "delete", "bin", "garbage").
struct Tagger {
    private let embedding = NLEmbedding.wordEmbedding(for: .english)
    private let lemmatizer = NLTagger(tagSchemes: [.lemma])
    private var expansions: [String: [String]] = [:]

    /// Embedding cosine distance below which a neighbor counts as related; tuned on icon names.
    private static let neighborDistance = 0.8

    mutating func tags(for file: SVGFile) -> [String] {
        let content = try? String(contentsOf: file.url, encoding: .utf8)
        let title = content?.firstMatch(of: #/<title[^>]*>([^<]*)</title>/#).map { String($0.output.1) }
        return tags(name: file.name, title: title, folder: file.folder)
    }

    mutating func tags(name: String, title: String?, folder: String) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        func add(_ tag: String) {
            if tag.count >= 2, !Self.stopwords.contains(tag), seen.insert(tag).inserted { result.append(tag) }
        }
        for word in Self.words(in: name) + Self.words(in: title ?? "") {
            add(word)
            expansion(of: word).forEach(add)
        }
        Self.words(in: folder).forEach(add)
        return result
    }

    private mutating func expansion(of word: String) -> [String] {
        if let cached = expansions[word] { return cached }
        var out: [String] = []
        let lemma = lemma(of: word)
        if lemma != word { out.append(lemma) }
        out += Self.synonyms[word, default: []] + Self.synonyms[lemma, default: []]
        if lemma.count >= 3, let embedding {
            out += embedding.neighbors(for: lemma, maximumCount: 3)
                .filter { $0.1 < Self.neighborDistance }
                .map { $0.0.lowercased() }
        }
        expansions[word] = out
        return out
    }

    private func lemma(of word: String) -> String {
        lemmatizer.string = word
        return lemmatizer.tag(at: word.startIndex, unit: .word, scheme: .lemma).0?.rawValue.lowercased() ?? word
    }

    /// Splits on non-alphanumerics, camelCase humps and letter/digit boundaries; drops pure numbers.
    static func words(in text: String) -> [String] {
        var words: [String] = []
        var current = ""
        var previous: Character?
        func flush() {
            if !current.isEmpty, !current.allSatisfy(\.isNumber) { words.append(current.lowercased()) }
            current = ""
        }
        for char in text {
            guard char.isLetter || char.isNumber else {
                flush()
                previous = nil
                continue
            }
            if let previous, (previous.isLowercase && char.isUppercase) || (previous.isLetter != char.isLetter) {
                flush()
            }
            current.append(char)
            previous = char
        }
        flush()
        return words
    }

    static let stopwords: Set<String> = ["icon", "icons", "svg", "px", "the", "and", "of", "for", "with", "to", "in", "on", "an"]

    /// Icon vocabulary the general-purpose embedding misses (gear → settings, plus → add, …).
    static let synonyms: [String: [String]] = {
        let groups: [[String]] = [
            ["add", "plus", "new", "create"],
            ["delete", "remove", "trash", "bin", "garbage", "erase"],
            ["close", "x", "cancel", "dismiss", "times"],
            ["search", "find", "magnifier", "magnifying", "lookup"],
            ["zoom", "magnifier", "magnify"],
            ["settings", "setting", "gear", "cog", "preferences", "options", "config"],
            ["edit", "pencil", "pen", "write", "compose"],
            ["user", "person", "profile", "account", "avatar"],
            ["users", "people", "group", "team"],
            ["home", "house"],
            ["mail", "email", "envelope", "inbox"],
            ["chat", "message", "comment", "bubble", "conversation"],
            ["notification", "bell", "alert", "alarm"],
            ["heart", "like", "love", "favorite"],
            ["star", "favorite", "rating"],
            ["check", "tick", "checkmark", "done", "success", "accept", "confirm"],
            ["warning", "alert", "caution", "exclamation", "danger"],
            ["info", "information", "about"],
            ["help", "question", "support"],
            ["download", "import"],
            ["upload", "export"],
            ["save", "floppy", "disk"],
            ["share", "send", "forward"],
            ["calendar", "date", "schedule", "event"],
            ["clock", "time", "watch", "hour"],
            ["lock", "secure", "security", "padlock", "private"],
            ["unlock", "unlocked"],
            ["camera", "photo"],
            ["image", "photo", "picture", "gallery"],
            ["video", "movie", "film"],
            ["music", "audio", "song", "note"],
            ["volume", "sound", "speaker", "audio"],
            ["mic", "microphone", "record", "voice"],
            ["phone", "call", "telephone", "mobile"],
            ["location", "pin", "marker", "place", "gps"],
            ["map", "navigation", "directions"],
            ["cart", "shopping", "basket", "buy", "checkout"],
            ["bag", "shopping"],
            ["money", "dollar", "currency", "cash", "payment", "coin"],
            ["chart", "graph", "analytics", "statistics", "stats", "report"],
            ["document", "file", "page", "paper"],
            ["folder", "directory"],
            ["link", "chain", "url", "hyperlink"],
            ["menu", "hamburger", "bars"],
            ["grid", "layout", "apps", "dashboard"],
            ["list", "bullets", "items"],
            ["refresh", "reload", "sync", "rotate", "repeat"],
            ["play", "start"],
            ["pause", "stop"],
            ["eye", "view", "visible", "show", "preview"],
            ["sun", "day", "brightness"],
            ["moon", "night", "dark"],
            ["cloud", "weather"],
            ["wifi", "wireless", "network", "signal", "internet"],
            ["battery", "power", "charge"],
            ["logout", "signout", "exit"],
            ["login", "signin", "enter"],
            ["filter", "funnel"],
            ["sort", "order"],
            ["copy", "duplicate", "clone"],
            ["paste", "clipboard"],
            ["cut", "scissors"],
            ["print", "printer"],
            ["code", "developer", "programming", "brackets"],
            ["globe", "world", "earth", "internet", "language"],
            ["arrow", "direction", "pointer"],
            ["chevron", "caret", "arrow"],
            ["expand", "maximize", "fullscreen", "enlarge"],
            ["collapse", "minimize", "shrink"],
            ["sliders", "adjust", "controls", "equalizer"],
            ["tag", "label", "price"],
            ["flag", "report", "banner"],
            ["gift", "present"],
            ["trophy", "award", "prize", "achievement"],
            ["bulb", "lightbulb", "idea"],
            ["bookmark", "ribbon"],
            ["key", "password", "access"],
            ["shield", "security", "protection"],
            ["bug", "issue", "debug"],
            ["car", "vehicle", "auto", "transport"],
            ["truck", "delivery", "shipping", "vehicle"],
            ["plane", "airplane", "flight", "travel"],
            ["book", "read", "library", "education"],
            ["school", "education", "academic", "graduation"],
            ["attachment", "paperclip", "clip", "attach"],
        ]
        var map: [String: [String]] = [:]
        for group in groups {
            for word in group { map[word, default: []] += group.filter { $0 != word } }
        }
        return map
    }()
}
