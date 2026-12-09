import Foundation

/// Mail is untrusted input: drop control and bidi characters so a message
/// cannot send escape sequences to the terminal.
public func sanitize(_ text: String, keepNewlines: Bool = false) -> String {
    var result = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
        switch scalar.value {
        case 0x0A where keepNewlines:
            result.append(scalar)
        case 0x09, 0x0A, 0x2028, 0x2029:
            result.append(" ")
        case 0x00...0x1F, 0x7F...0x9F, 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069:
            continue
        default:
            result.append(scalar)
        }
    }
    return String(result)
}

/// Pads or truncates to a number of terminal columns (wide characters count as two).
public func fit(_ text: String, _ width: Int) -> String {
    func columns(_ c: Character) -> Int {
        let s = c.unicodeScalars.first!
        if s.properties.isEmojiPresentation { return 2 }
        switch s.value {
        case 0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFF00...0xFF60: return 2
        default: return 1
        }
    }
    let total = text.reduce(0) { $0 + columns($1) }
    if total <= width { return text + String(repeating: " ", count: width - total) }
    var out = ""
    var used = 0
    for c in text {
        if used + columns(c) > width - 1 { break }
        out.append(c)
        used += columns(c)
    }
    return out + "…" + String(repeating: " ", count: max(0, width - used - 1))
}

public func htmlToText(_ html: String) -> String {
    func replace(_ s: String, _ pattern: String, _ with: String) -> String {
        s.replacingOccurrences(of: pattern, with: with, options: [.regularExpression, .caseInsensitive])
    }
    var s = replace(html, "<!--[\\s\\S]*?-->", "")
    s = replace(s, "<(script|style|head|title)\\b[\\s\\S]*?</\\1\\s*>", "")
    s = replace(s, "\\s+", " ")
    s = markLinks(s)
    s = replace(s, "<(br|/p|/div|/tr|/h[1-6]|/li|/table|/blockquote)\\b[^>]*>", "\n")
    s = replace(s, "<li\\b[^>]*>", "• ")
    s = replace(s, "</t[dh]\\s*>", " ")
    s = replace(s, "<[a-z/!][^>]*>", "")
    s = decodeEntities(s)
    s = s.replacingOccurrences(of: "\u{2}", with: "<").replacingOccurrences(of: "\u{3}", with: ">")
    s = replace(s, "[\\u00AD\\u034F\\u200B-\\u200D\\u2060\\uFEFF]", "")
    s = replace(s, "[ \\t\\u00A0]+", " ")
    s = replace(s, " ?\n ?", "\n")
    s = replace(s, "\n{3,}", "\n\n")
    return s.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Writes each web link's address after its text, so it survives tag removal.
/// \u{2} and \u{3} stand in for < and > until the tags are gone.
private func markLinks(_ html: String) -> String {
    let anchor = /<a\b[^>]*?\bhref\s*=\s*["']\s*(https?:\/\/[^"'\s<>]+)\s*["'][^>]*>(.*?)<\/a\s*>/
        .ignoresCase()
    return html.replacing(anchor) { match in
        let inner = String(match.2)
        let words = inner.replacing(/<[^>]*>|&nbsp;|&zwnj;/, with: " ")
            .trimmingCharacters(in: .whitespaces)
        // Image-only links have no words to click, and a bare address needs no copy.
        if words.isEmpty || words.hasPrefix("http") { return inner }
        return "\(inner) \u{2}\(match.1)\u{3}"
    }
}

func decodeEntities(_ text: String) -> String {
    let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
                 "ndash": "–", "mdash": "—", "hellip": "…", "rsquo": "’", "lsquo": "‘",
                 "ldquo": "“", "rdquo": "”", "copy": "©", "reg": "®", "bull": "•",
                 "middot": "·", "trade": "™", "zwnj": "", "zwj": "", "shy": ""]
    var out = ""
    var rest = Substring(text)
    while let amp = rest.firstIndex(of: "&") {
        out += rest[..<amp]
        rest = rest[amp...]
        if let semi = rest.prefix(12).firstIndex(of: ";") {
            let name = String(rest[rest.index(after: amp)..<semi])
            var value = named[name]
            if name.hasPrefix("#") {
                let hex = name.hasPrefix("#x") || name.hasPrefix("#X")
                value = UInt32(name.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10)
                    .flatMap(Unicode.Scalar.init).map { String($0) }
            }
            if let value {
                out += value
                rest = rest[rest.index(after: semi)...]
                continue
            }
        }
        out += "&"
        rest = rest.dropFirst()
    }
    return out + rest
}
