import Foundation

public struct Draft: Equatable, Sendable {
    public var from: String
    public var to: [String]
    public var cc: [String]
    public var subject: String
    public var body: String

    public init(from: String = "", to: [String] = [], cc: [String] = [],
                subject: String = "", body: String = "") {
        self.from = from
        self.to = to
        self.cc = cc
        self.subject = subject
        self.body = body
    }

    /// What is opened in your editor.
    public var template: String {
        """
        From: \(from)
        To: \(to.joined(separator: ", "))
        Cc: \(cc.joined(separator: ", "))
        Subject: \(subject)

        \(body)
        """
    }
}

public func emailAddresses(in text: String) -> [String] {
    text.matches(of: /[A-Za-z0-9._%+\-']+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}/)
        .map { String($0.0).lowercased() }
}

/// Reads an edited template back. `names` maps badge names to addresses, so
/// "From: mun" works.
public func parseDraft(_ text: String, names: [String: String] = [:]) throws -> Draft {
    let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
        .split(separator: "\n", omittingEmptySubsequences: false)
    var draft = Draft()
    var index = 0
    while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
        let line = lines[index]
        guard let colon = line.firstIndex(of: ":") else {
            throw StoreError(message: "keep a blank line between the headers and your message")
        }
        let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        func list() throws -> [String] {
            try value.split(whereSeparator: { ",;".contains($0) }).map { entry in
                guard let address = emailAddresses(in: String(entry)).first else {
                    throw StoreError(message: "not an email address: \(entry)")
                }
                return address
            }
        }
        switch line[..<colon].lowercased() {
        case "from": draft.from = names[value.lowercased()] ?? emailAddresses(in: value).first ?? value
        case "to": draft.to = try list()
        case "cc": draft.cc = try list()
        case "subject": draft.subject = value
        default: throw StoreError(message: "unknown header: \(line[..<colon])")
        }
        index += 1
    }
    draft.body = lines.dropFirst(index + 1).joined(separator: "\n")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    if draft.to.isEmpty { throw StoreError(message: "add at least one address after To:") }
    return draft
}

/// A reply with the original quoted under it. With `all`, the other recipients
/// are copied in, leaving out your own addresses.
public func replyDraft(to message: Message, headers: [String: String], text: String,
                       all: Bool, mine: [String]) -> Draft {
    let replyTo = emailAddresses(in: headers["reply-to"] ?? "")
    var to = replyTo.isEmpty ? [message.address.lowercased()] : replyTo
    var others = emailAddresses(in: (headers["to"] ?? "") + "," + (headers["cc"] ?? ""))
    // Replying to something you sent goes to the people you sent it to.
    if mine.contains(to[0]), !others.isEmpty {
        to = emailAddresses(in: headers["to"] ?? "")
    }
    var seen = Set(to + mine)
    others = others.filter { seen.insert($0).inserted }

    var subject = message.subject
    if !subject.lowercased().hasPrefix("re:") { subject = "Re: " + subject }
    let quoted = text.split(separator: "\n", omittingEmptySubsequences: false)
        .map { $0.hasPrefix(">") ? ">\($0)" : "> \($0)" }
        .joined(separator: "\n")
    let who = message.from.isEmpty ? message.address : message.from
    let when = message.date.formatted(date: .abbreviated, time: .shortened)
    return Draft(from: message.to, to: to, cc: all ? others : [], subject: subject,
                 body: "\n\nOn \(when), \(who) wrote:\n\(quoted)")
}
