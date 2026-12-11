import Foundation

public struct Badge: Equatable, Sendable {
    public var address: String
    public var name: String
    /// A colour from the theme's `badges` list.
    public var color: String
    /// One emoji for lists; yours from the `emoji` file, or a small symbol (coloured in lists).
    public var emoji: String = ""

    /// At most three columns, for lists: "gmail·alice" becomes "gal".
    public var code: String {
        let parts = name.split(separator: "·")
        return parts.count == 2 ? "\(parts[0].prefix(1))\(parts[1].prefix(2))" : String(name.prefix(3))
    }
}

/// One badge per address. The name is the provider ("mun"), plus the start of
/// the user name when two addresses share a provider ("gmail·alice").
/// `custom` maps an address to a name you chose.
public func badges(for addresses: [String], custom: [String: String] = [:],
                   emoji: [String: String] = [:], theme: Theme = Theme()) -> [Badge] {
    let shapes = defaultEmoji(for: addresses)
    let palette = theme.list("badges")
    func provider(_ address: String) -> String {
        String(address.split(separator: "@").last?.split(separator: ".").first ?? "?")
    }
    let shared = Dictionary(grouping: addresses, by: provider)
    return addresses.enumerated().map { index, address in
        var name = provider(address)
        if shared[name]!.count > 1 {
            name += "·" + String(address.prefix { $0 != "@" }.filter { $0.isLetter || $0.isNumber }.prefix(5))
        }
        let shown = custom[address] ?? name
        return Badge(address: address, name: shown, color: palette[index % palette.count],
                     emoji: emoji[address] ?? emoji[shown.lowercased()] ?? shapes[address] ?? "")
    }
}

/// Lines of "address name"; # starts a comment.
public func customNames(_ text: String) -> [String: String] {
    var names: [String: String] = [:]
    for line in text.split(whereSeparator: \.isNewline) {
        let words = line.split(whereSeparator: \.isWhitespace)
        guard words.count >= 2, !words[0].hasPrefix("#") else { continue }
        names[words[0].lowercased()] = words.dropFirst().joined(separator: " ")
    }
    return names
}

let emojiPalette = ["◆", "●", "■", "▲", "★", "✦", "❖", "✚", "⬢", "◉", "✿", "✪",
                    "▼", "◐", "◒", "✱", "⬟", "❂", "✸", "❋", "✜", "⬣", "◈", "✹"]

/// A stable, mostly different emoji per address: each starts at a spot picked
/// from its text and moves on if another address already has it.
public func defaultEmoji(for addresses: [String]) -> [String: String] {
    var taken = Set<Int>()
    var result: [String: String] = [:]
    for address in addresses.sorted() {
        var slot = address.utf8.reduce(7) { ($0 &* 31 &+ Int($1)) % 100_003 } % emojiPalette.count
        if taken.count < emojiPalette.count { while taken.contains(slot) { slot = (slot + 1) % emojiPalette.count } }
        taken.insert(slot)
        result[address] = emojiPalette[slot]
    }
    return result
}

/// The `emoji` file's starting text: every address with its default, commented out.
public func emojiTemplate(for badges: [Badge]) -> String {
    "# One per line: an address or badge name, then an emoji. Remove the # to use a line.\n"
        + badges.map { "# \($0.address) \($0.emoji)" }.joined(separator: "\n") + "\n"
}
