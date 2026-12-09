import Foundation

public struct Badge: Equatable, Sendable {
    public var address: String
    public var name: String
    /// A colour from the theme's `badges` list.
    public var color: String

    /// At most five columns, for lists: "gmail·alice" becomes "gm·al".
    public var code: String {
        let parts = name.split(separator: "·")
        return parts.count == 2 ? "\(parts[0].prefix(2))·\(parts[1].prefix(2))" : String(name.prefix(5))
    }
}

/// One badge per address. The name is the provider ("mun"), plus the start of
/// the user name when two addresses share a provider ("gmail·alice").
/// `custom` maps an address to a name you chose.
public func badges(for addresses: [String], custom: [String: String] = [:],
                   theme: Theme = Theme()) -> [Badge] {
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
        return Badge(address: address, name: custom[address] ?? name,
                     color: palette[index % palette.count])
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
