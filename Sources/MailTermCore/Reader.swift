import Foundation

private func paint(_ text: String, _ code: String) -> String {
    code.isEmpty ? text : "\u{1B}[\(code)m\(text)\u{1B}[0m"
}

/// A word as shown: how many columns it takes, and how it is drawn.
private func token(_ word: Substring, hyperlinks: Bool, base: String?,
                   theme: Theme) -> (width: Int, text: String) {
    // A web address, possibly inside <> () [] or before punctuation.
    if let match = word.firstMatch(of: /https?:\/\/[^\s<>"\[\]()]+/) {
        var link = String(match.0)
        while let last = link.last, ".,;:!?'".contains(last) { link.removeLast() }
        let after = word[match.range.lowerBound...].dropFirst(link.count)
            .filter { !">)]".contains($0) }
        let before = word[..<match.range.lowerBound].filter { !"<([".contains($0) }
        // Show where the link really goes; the full address is behind it.
        if hyperlinks, link.count > 40, let url = URL(string: link), let host = url.host() {
            let label = host + "/… ↗"
            return (before.count + label.count + after.count,
                    before + "\u{1B}]8;;\(link)\u{1B}\\" + paint(label, theme["link"]) + "\u{1B}]8;;\u{1B}\\" + after)
        }
        return (before.count + link.count + after.count, before + paint(link, theme["link"]) + after)
    }
    var code = base
    if word.contains(/^[<(]?[\w.+-]+@[\w-]+\.[\w.-]+[>),.;:]?$/) { code = theme["email"] }
    return (word.count, code.map { paint(String(word), $0) } ?? String(word))
}

/// Lays out a message body for reading: wrapped and indented, with a coloured
/// bar per level of quoting. `text` must already be sanitized.
public func styled(_ text: String, width: Int, hyperlinks: Bool, theme: Theme = Theme()) -> String {
    let quoteColors = theme.list("quote-bars")
    var lines: [String] = []
    var signature = false
    var blank = true
    for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
        var line = Substring(raw)
        var depth = 0
        while line.first == ">" {
            depth += 1
            line = line.dropFirst()
            if line.first == " " { line = line.dropFirst() }
        }
        let bars = (0..<depth).map { paint("▎", "38;" + quoteColors[$0 % quoteColors.count]) }.joined()
        let prefix = "  " + bars + (depth > 0 ? " " : "")

        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            // One blank line is enough.
            if !blank { lines.append("  " + bars) }
            blank = true
            continue
        }
        blank = false

        // A rule drawn with punctuation.
        if trimmed.count > 4, trimmed.allSatisfy({ "-_=*~".contains($0) }) {
            lines.append(prefix + paint(String(repeating: "─", count: min(40, width)), "2"))
            continue
        }
        if depth == 0, raw == "-- " || raw == "--" { signature = true }

        var base: String? = signature || depth > 0 ? theme["quoted-text"] : nil
        if trimmed.wholeMatch(of: /On .+ wrote:/) != nil { base = "3;" + theme["quoted-text"] }

        let indent = String(line.prefix { $0 == " " }.prefix(8))
        var words = line.split(separator: " ")
        var current = indent
        var used = indent.count
        if let first = words.first, ["•", "-", "*"].contains(first) {
            current += paint("•", theme["bullet"])
            used += 1
            words.removeFirst()
        }
        let room = max(20, width - depth - 1)
        for word in words {
            let piece = token(word, hyperlinks: hyperlinks, base: base, theme: theme)
            let space = used > indent.count ? 1 : 0
            if space == 1, used + 1 + piece.width > room {
                lines.append(prefix + current)
                current = indent + piece.text
                used = indent.count + piece.width
            } else {
                current += (space == 1 ? " " : "") + piece.text
                used += space + piece.width
            }
        }
        lines.append(prefix + current)
    }
    return lines.joined(separator: "\n")
}
