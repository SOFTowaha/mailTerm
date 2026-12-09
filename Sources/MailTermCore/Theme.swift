import Foundation

/// Every colour mt uses. A theme file overrides any line of `defaults`.
public struct Theme: Sendable {
    /// Key, default, what it colours.
    static let defaults: [(String, String, String)] = [
        ("header", "bold 81", "message count above a list"),
        ("header-unread", "bold 215", "unread count above a list"),
        ("unread-dot", "215", ""),
        ("id", "242", ""),
        ("date-today", "120", ""),
        ("date-week", "80", ""),
        ("date-month", "74", ""),
        ("date-old", "244", ""),
        ("senders", "81 215 114 183 210 80 222 147 218 150", "each sender gets one of these"),
        ("subject-unread", "bold 231", ""),
        ("subject-read", "250", ""),
        ("subject-reply", "141", "the Re: or Fwd: in front"),
        ("subject-hidden", "167", "masked subjects"),
        ("badges", "24 94 22 96 95 23 58 60 89 65 25 130 29 54 101 88 31 66", "badge backgrounds"),
        ("badge-text", "254", ""),
        ("badge-style", "background", "background, or text for coloured letters only"),
        ("read-subject", "bold 231", "title when reading a message"),
        ("read-date", "80", ""),
        ("accent", "badge", "reading bar and labels: badge, or a colour"),
        ("secondary", "dim", "addresses and notes"),
        ("link", "underline 75", ""),
        ("email", "180", "addresses inside a message"),
        ("bullet", "39", ""),
        ("quote-bars", "39 108 180 139", "one per level of quoting"),
        ("quoted-text", "245", "quoted lines and signatures"),
        ("selected", "238", "highlighted row in mt ui"),
        ("label", "bold 81", "help heading and send review"),
        ("command", "bold 215", "commands in help"),
        ("success", "bold 78", ""),
        ("warning", "215", ""),
        ("error", "bold 203", ""),
    ]

    private var values: [String: String]
    /// Lines of the theme file that were not understood.
    public private(set) var problems: [String] = []

    /// `file` is lines of "key value"; # at the start of a line is a comment.
    public init(_ file: String = "") {
        values = Dictionary(uniqueKeysWithValues: Theme.defaults.map { ($0.0, $0.1) })
        for line in file.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
            guard let key = words.first, !key.hasPrefix("#") else { continue }
            let value = words.dropFirst().joined(separator: " ")
            let valid: Bool
            switch key {
            case "badge-style": valid = value == "background" || value == "text"
            case "accent": valid = value == "badge" || Theme.sgr(value) != nil
            case "senders", "badges", "quote-bars":
                valid = !value.isEmpty && words.dropFirst().allSatisfy { Theme.colour($0) != nil }
            default: valid = values[key] != nil && Theme.sgr(value) != nil
            }
            if valid { values[key] = value } else { problems.append(String(line)) }
        }
    }

    /// "208" or "#ff8800", as the tail of a 38; or 48; sequence.
    static func colour(_ word: String) -> String? {
        if word.hasPrefix("#"), word.count == 7, let rgb = Int(word.dropFirst(), radix: 16) {
            return "2;\(rgb >> 16);\(rgb >> 8 & 255);\(rgb & 255)"
        }
        guard let number = Int(word), (0...255).contains(number) else { return nil }
        return "5;\(number)"
    }

    /// "bold underline 75" as terminal codes; "none" is no styling.
    static func sgr(_ value: String) -> String? {
        let styles = ["bold": "1", "dim": "2", "italic": "3", "underline": "4"]
        var codes: [String] = []
        for word in value.split(separator: " ").map(String.init) where word != "none" {
            if let code = styles[word] { codes.append(code) }
            else if let colour = colour(word) { codes.append("38;" + colour) }
            else { return nil }
        }
        return value.isEmpty ? nil : codes.joined(separator: ";")
    }

    public subscript(_ key: String) -> String { Theme.sgr(values[key] ?? "") ?? "" }

    public func list(_ key: String) -> [String] {
        (values[key] ?? "").split(separator: " ").compactMap { Theme.colour(String($0)) }
    }

    public func accent(_ badge: Badge?) -> String {
        if values["accent"] != "badge" { return self["accent"] }
        return "38;" + (badge?.color ?? "5;39")
    }

    /// Codes for a badge of the given colour.
    public func badge(_ color: String) -> String {
        if values["badge-style"] == "text" { return "38;" + color }
        return [self["badge-text"], "48;" + color].filter { !$0.isEmpty }.joined(separator: ";")
    }

    /// The starting theme file, with every line commented out.
    public static var template: String {
        """
        # mailTerm theme. Remove the # in front of a line to change it.
        # Colours: 0-255 or #rrggbb. Styles: bold dim italic underline none.

        """ + defaults.map { key, value, note in
            (note.isEmpty ? "" : "\n# \(note)\n") + "# " + key.padding(toLength: 16, withPad: " ", startingAt: 0) + value
        }.joined(separator: "\n") + "\n"
    }
}
