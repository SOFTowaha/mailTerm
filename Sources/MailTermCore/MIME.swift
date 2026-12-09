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
