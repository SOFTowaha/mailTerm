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
