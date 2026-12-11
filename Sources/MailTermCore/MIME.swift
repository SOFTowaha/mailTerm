import Foundation

// Raw bytes are held as Latin-1 strings (one character per byte) until a part's
// charset is known.

public struct Body: Equatable, Sendable {
    public var text: String
    public var attachments: [String]
}

/// An .emlx file is a byte count on the first line, that many bytes of message,
/// then a property list.
public func emlxMessage(_ data: Data) -> Data? {
    guard let newline = data.firstIndex(of: 0x0A),
          let count = Int(String(decoding: data[..<newline], as: UTF8.self)
            .trimmingCharacters(in: .whitespaces)), count >= 0
    else { return nil }
    return data[data.index(after: newline)...].prefix(count)
}

/// A file attached to a message.
public struct Attachment: Equatable, Sendable {
    public var name: String
    public var data: Data
    public init(name: String, data: Data) { self.name = name; self.data = data }
}

/// The files inside a downloaded message.
public func parseAttachments(_ data: Data) -> [Attachment] {
    let raw = String(data: data, encoding: .isoLatin1) ?? ""
    var plain: [String] = [], html: [String] = [], names: [String] = [], files: [Attachment] = []
    walk(raw.replacingOccurrences(of: "\r\n", with: "\n"), depth: 0,
         plain: &plain, html: &html, attachments: &names) { files.append(Attachment(name: $0, data: $1)) }
    return files
}

public func parseMessage(_ data: Data) -> Body {
    let raw = String(data: data, encoding: .isoLatin1) ?? ""
    var plain: [String] = [], html: [String] = [], attachments: [String] = []
    walk(raw.replacingOccurrences(of: "\r\n", with: "\n"), depth: 0,
         plain: &plain, html: &html, attachments: &attachments, keep: nil)
    var text = plain.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    // Some senders put markup in the plain part.
    let markup = text.range(of: "<(html|body|div|table|td|span)\\b[^<>]*>",
                            options: [.regularExpression, .caseInsensitive]) != nil
    if text.isEmpty || markup {
        let source = html.isEmpty ? text : html.joined(separator: "\n")
        text = htmlToText(source)
    }
    return Body(text: text, attachments: attachments)
}

private func walk(_ part: String, depth: Int, plain: inout [String],
                  html: inout [String], attachments: inout [String],
                  keep: ((String, Data) -> Void)?) {
    let split = part.range(of: "\n\n")
    let head = String(part[..<(split?.lowerBound ?? part.endIndex)])
    let body = split.map { String(part[$0.upperBound...]) } ?? ""
    let headers = parseHeaders(head)
    let type = headers["content-type"] ?? "text/plain"
    let kind = type.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces).lowercased()
    let disposition = headers["content-disposition"] ?? ""
    let name = parameter("filename", in: disposition) ?? parameter("name", in: type)

    if kind.hasPrefix("multipart/"), depth < 12, let boundary = parameter("boundary", in: type) {
        // The first piece is the preamble; "--boundary--" ends the list.
        for piece in ("\n" + body).components(separatedBy: "\n--" + boundary).dropFirst() {
            if piece.hasPrefix("--") { break }
            let start = piece.firstIndex(of: "\n").map { piece.index(after: $0) } ?? piece.endIndex
            walk(String(piece[start...]), depth: depth + 1,
                 plain: &plain, html: &html, attachments: &attachments, keep: keep)
        }
    } else if disposition.lowercased().hasPrefix("attachment") || !kind.hasPrefix("text/") {
        if let name {
            attachments.append(decodeWords(name))
            keep?(decodeWords(name), decodeTransfer(body, headers["content-transfer-encoding"] ?? ""))
        }
    } else if kind == "text/plain" || kind == "text/html" {
        let bytes = decodeTransfer(body, headers["content-transfer-encoding"] ?? "")
        let text = decode(bytes, charset: parameter("charset", in: type))
            .replacingOccurrences(of: "\r\n", with: "\n")
        if kind == "text/plain" { plain.append(text) } else { html.append(text) }
    } else if let name {
        attachments.append(decodeWords(name))
        keep?(decodeWords(name), decodeTransfer(body, headers["content-transfer-encoding"] ?? ""))
    }
}

func parseHeaders(_ head: String) -> [String: String] {
    let unfolded = head.replacingOccurrences(of: "\n[ \t]+", with: " ", options: .regularExpression)
    var headers: [String: String] = [:]
    for line in unfolded.split(separator: "\n") {
        guard let colon = line.firstIndex(of: ":") else { continue }
        let key = line[..<colon].lowercased()
        if headers[key] == nil {
            headers[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
    }
    return headers
}

func parameter(_ name: String, in value: String) -> String? {
    guard let match = value.range(of: "(^|;)\\s*\(name)\\s*=\\s*(\"[^\"]*\"|[^;]*)",
                                  options: [.regularExpression, .caseInsensitive])
    else { return nil }
    let found = value[match]
    guard let equals = found.firstIndex(of: "=") else { return nil }
    return found[found.index(after: equals)...]
        .trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))
}

func decodeTransfer(_ body: String, _ encoding: String) -> Data {
    switch encoding.trimmingCharacters(in: .whitespaces).lowercased() {
    case "base64":
        return Data(base64Encoded: body, options: .ignoreUnknownCharacters) ?? Data()
    case "quoted-printable":
        return quotedPrintable(body)
    default:
        return body.data(using: .isoLatin1) ?? Data()
    }
}

func quotedPrintable(_ text: String) -> Data {
    let bytes = Array(text.data(using: .isoLatin1) ?? Data())
    var out = Data()
    var i = 0
    while i < bytes.count {
        if bytes[i] == UInt8(ascii: "=") {
            if i + 1 < bytes.count, bytes[i + 1] == 0x0A { i += 2; continue }
            if i + 2 < bytes.count,
               let value = UInt8(String(decoding: bytes[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) {
                out.append(value)
                i += 3
                continue
            }
        }
        out.append(bytes[i])
        i += 1
    }
    return out
}

func decode(_ data: Data, charset: String?) -> String {
    if let charset {
        let cf = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
        if cf != kCFStringEncodingInvalidId {
            let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
            if let text = String(data: data, encoding: encoding) { return text }
        }
    }
    return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
}

/// RFC 2047 encoded words, e.g. =?utf-8?q?caf=C3=A9?=
func decodeWords(_ text: String) -> String {
    let pattern = /=\?([^?*]+)(?:\*[^?]*)?\?([bBqQ])\?([^?]*)\?=/
    var out = ""
    var rest = Substring(text)
    var afterWord = false
    while let match = rest.firstMatch(of: pattern) {
        let between = rest[..<match.range.lowerBound]
        // Space between two encoded words is not part of the text.
        if !(afterWord && between.allSatisfy(\.isWhitespace)) { out += between }
        let payload = String(match.3)
        let data = match.2.lowercased() == "b"
            ? Data(base64Encoded: payload, options: .ignoreUnknownCharacters) ?? Data()
            : quotedPrintable(payload.replacingOccurrences(of: "_", with: " "))
        out += decode(data, charset: String(match.1))
        rest = rest[match.range.upperBound...]
        afterWord = true
    }
    return out + rest
}
