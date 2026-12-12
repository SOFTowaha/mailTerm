import Foundation
import SQLite3

public let appVersion = "0.3.1"

public struct Message: Equatable, Sendable, Encodable {
    public var id: Int
    public var date: Date
    public var from: String
    public var address: String
    public var subject: String
    public var read: Bool
    public var summary: String
    /// Mail's URL for the folder holding the message.
    public var mailbox: String
    /// Which of your addresses received it.
    public var to: String = ""
}

public struct StoreError: Error, Equatable {
    public let message: String
    public init(message: String) { self.message = message }
}

public struct Query: Equatable, Sendable {
    /// Nil lists the inboxes; otherwise searches all mail but junk and trash.
    public var search: Search?
    public var unreadOnly = false
    public var limit = 25
    /// Inbox listings only: nothing older than this.
    public var since: Date?
    /// Inbox listings only: senders (name or address) containing any of these are left out.
    public var exclude: [String] = []
    public init(search: Search? = nil, unreadOnly: Bool = false, limit: Int = 25,
                since: Date? = nil, exclude: [String] = []) {
        self.search = search
        self.unreadOnly = unreadOnly
        self.limit = limit
        self.since = since
        self.exclude = exclude
    }
}

public struct Results: Sendable {
    public var messages: [Message]
    /// Words that matched nothing, and what was searched for as well.
    public var corrected: [String: [String]] = [:]
    /// True when nothing had every word, so these have at least one.
    public var partial = false
}

/// A message just moved to Trash. Mail updates its index late, and until then
/// older copies of the message would still be listed.
public struct Removal: Equatable, Sendable {
    /// The message, whichever folder its copies sit in.
    public var message: Int
    /// The newest row at the time. Later rows, such as a restored copy, still show.
    public var newestRow: Int
    public var date: Date

    /// Mail has caught up long before a day is out.
    public static func load(_ file: URL, now: Date = Date()) -> [Removal] {
        ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { line in
            let fields = line.split(separator: " ").compactMap { Int($0) }
            guard fields.count == 3 else { return nil }
            let date = Date(timeIntervalSince1970: Double(fields[2]))
            guard now.timeIntervalSince(date) < 86400 else { return nil }
            return Removal(message: fields[0], newestRow: fields[1], date: date)
        }
    }

    public static func save(_ removals: [Removal], to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try removals.map { "\($0.message) \($0.newestRow) \(Int($0.date.timeIntervalSince1970))\n" }
            .joined().write(to: file, atomically: true, encoding: .utf8)
    }
}

/// Read-only access to Mail's "Envelope Index" database.
public final class Store {
    private var db: OpaquePointer?
    private let root: URL
    /// Left out of lists and searches.
    public var removals: [Removal] = []

    public init(root: URL) throws {
        self.root = root
        let path = root.appendingPathComponent("MailData/Envelope Index").path
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            db = nil
            throw StoreError(message: "cannot open Mail's index. Give your terminal app Full Disk Access "
                             + "under System Settings > Privacy & Security.")
        }
        sqlite3_busy_timeout(db, 2000)
    }

    deinit { sqlite3_close(db) }

    private static let columns = """
        m.ROWID, m.date_received, COALESCE(a.comment, ''), COALESCE(a.address, ''),
        COALESCE(m.subject_prefix, '') || COALESCE(s.subject, ''), m.read,
        COALESCE(x.summary, ''), b.url
        """
    private static let joins = """
        FROM messages m
        JOIN mailboxes b ON b.ROWID = m.mailbox
        LEFT JOIN addresses a ON a.ROWID = m.sender
        LEFT JOIN subjects s ON s.ROWID = m.subject
        LEFT JOIN summaries x ON x.ROWID = m.summary
        """

    /// Newest first. Words match subject, sender and Mail's preview text, in any
    /// order; misspelt words are corrected.
    public func messages(_ query: Query) throws -> Results {
        var conditions = ["m.deleted = 0"]
        var values: [String] = []
        if query.unreadOnly { conditions.append("m.read = 0") }
        for removal in removals {
            conditions.append("NOT (m.global_message_id = \(removal.message) AND m.ROWID <= \(removal.newestRow))")
        }
        guard let search = query.search else {
            // Gmail keeps messages in All Mail and marks the inbox with a label.
            let inboxes = "SELECT ROWID FROM mailboxes WHERE lower(url) LIKE '%/inbox'"
            conditions.append("(m.mailbox IN (\(inboxes)) OR m.ROWID IN "
                              + "(SELECT message_id FROM labels WHERE mailbox_id IN (\(inboxes))))")
            if let since = query.since { conditions.append("m.date_received >= \(Int(since.timeIntervalSince1970))") }
            for word in query.exclude {
                conditions.append("NOT " + like(["a.address", "a.comment"]))
                values += Array(repeating: pattern(word), count: 2)
            }
            return Results(messages: try select(conditions, values, limit: query.limit))
        }

        for junk in ["%/spam", "%/junk%", "%/trash", "%/deleted%"] {
            conditions.append("lower(b.url) NOT LIKE '\(junk)'")
        }
        if let since = search.since { conditions.append("m.date_received >= \(Int(since.timeIntervalSince1970))") }
        if let before = search.before { conditions.append("m.date_received < \(Int(before.timeIntervalSince1970))") }
        if let unread = search.unread { conditions.append("m.read = \(unread ? 0 : 1)") }
        if search.flagged { conditions.append("m.flagged = 1") }
        if let type = search.attachment {
            conditions.append("EXISTS (SELECT 1 FROM attachments t WHERE t.message = m.ROWID"
                              + (type.isEmpty ? ")" : " AND t.name LIKE ?)"))
            if !type.isEmpty { values.append("%.\(type)") }
        }
        for sender in search.from {
            conditions.append(like(["a.address", "a.comment"]))
            values += Array(repeating: pattern(sender), count: 2)
        }
        if !search.to.isEmpty {
            func marks(_ count: Int) -> String { Array(repeating: "?", count: count).joined(separator: ",") }
            let accounts = identities.byAccount.filter { search.to.contains($0.value) }.map(\.key)
            var either = ["EXISTS (SELECT 1 FROM recipients r JOIN addresses t ON t.ROWID = r.address "
                          + "WHERE r.message = m.ROWID AND lower(t.address) IN (\(marks(search.to.count))))"]
            values += search.to
            for account in accounts {
                either.append("instr(b.url, ?) > 0")
                values.append("://\(account)/")
            }
            conditions.append("(" + either.joined(separator: " OR ") + ")")
        }

        var corrected: [String: [String]] = [:]
        var groups: [String] = []
        var wordValues: [[String]] = []
        let known = search.words.isEmpty ? [:] : vocabulary
        for word in search.words {
            let close = corrections(for: word, in: known)
            if !close.isEmpty { corrected[word] = close }
            let variants = [word] + close
            let columns = ["s.subject", "a.address", "a.comment", "x.summary"]
            groups.append("(" + variants.map { _ in like(columns) }.joined(separator: " OR ") + ")")
            wordValues.append(variants.flatMap { Array(repeating: pattern($0), count: columns.count) })
        }
        let all = try select(conditions + groups, values + wordValues.flatMap { $0 }, limit: query.limit)
        if !all.isEmpty || groups.count < 2 { return Results(messages: all, corrected: corrected) }
        let any = "(" + groups.joined(separator: " OR ") + ")"
        let some = try select(conditions + [any], values + wordValues.flatMap { $0 }, limit: query.limit)
        return Results(messages: some, corrected: corrected, partial: !some.isEmpty)
    }

    private func like(_ columns: [String]) -> String {
        "(" + columns.map { "\($0) LIKE ? ESCAPE '\\'" }.joined(separator: " OR ") + ")"
    }

    private func pattern(_ word: String) -> String {
        "%" + word.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_") + "%"
    }

    /// Every word used in subjects and senders, with how often.
    private var vocabulary: [String: Int] {
        var words: [String: Int] = [:]
        try? each("SELECT subject FROM subjects UNION ALL SELECT comment || ' ' || address FROM addresses", []) { row in
            for word in row.text(0).lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            where word.count > 2 && word.count < 25 {
                words[String(word), default: 0] += 1
            }
        }
        return words
    }

    private func select(_ conditions: [String], _ values: [String], limit: Int) throws -> [Message] {
        // The same message can sit in several folders or accounts; show it once.
        let sql = """
            SELECT \(Self.columns), MAX(m.ROWID) \(Self.joins)
            WHERE \(conditions.joined(separator: " AND "))
            GROUP BY m.global_message_id
            ORDER BY m.date_received DESC LIMIT \(max(1, limit))
            """
        return try addressed(rows(sql, values))
    }

    /// What to remember so that message `id` stays out of lists. Ask before deleting.
    public func removal(of id: Int) throws -> Removal? {
        var found: Removal?
        try each("SELECT global_message_id, (SELECT MAX(ROWID) FROM messages) FROM messages WHERE ROWID = \(id)",
                 []) { found = Removal(message: $0.int(0), newestRow: $0.int(1), date: Date()) }
        return found
    }

    public func message(id: Int) throws -> Message? {
        try addressed(rows("SELECT \(Self.columns) \(Self.joins) WHERE m.ROWID = \(id)", [])).first
    }

    /// Your addresses, worked out from who sent the mail in your Sent folders,
    /// most used first; and the main one for each account.
    public private(set) lazy var identities: (all: [String], byAccount: [String: String]) = {
        let sent = "SELECT ROWID FROM mailboxes WHERE lower(url) LIKE '%/sent%'"
        let sql = """
            SELECT b.url, lower(a.address), COUNT(*) FROM messages m
            JOIN mailboxes b ON b.ROWID = m.mailbox
            JOIN addresses a ON a.ROWID = m.sender
            WHERE m.mailbox IN (\(sent)) OR m.ROWID IN
              (SELECT message_id FROM labels WHERE mailbox_id IN (\(sent)))
            GROUP BY b.url, lower(a.address)
            """
        var counts: [String: [String: Int]] = [:]
        try? each(sql, []) { row in
            counts[account(of: row.text(0)), default: [:]][row.text(1), default: 0] += row.int(2)
        }
        var totals: [String: Int] = [:]
        var byAccount: [String: String] = [:]
        for (account, senders) in counts {
            // Fewer than three is more likely a stray than an address of yours.
            let mine = senders.filter { $0.value >= 3 }
            byAccount[account] = mine.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
            for (address, count) in mine { totals[address, default: 0] += count }
        }
        // Receive-only accounts have nothing in Sent: use whoever their mail is
        // most often addressed to.
        var urls: [String] = []
        try? each("SELECT url FROM mailboxes WHERE lower(url) LIKE '%/inbox'", []) { urls.append($0.text(0)) }
        for url in urls where byAccount[account(of: url)] == nil {
            try? each("""
                SELECT lower(a.address) FROM messages m
                JOIN mailboxes b ON b.ROWID = m.mailbox
                JOIN recipients r ON r.message = m.ROWID AND r.type = 0
                JOIN addresses a ON a.ROWID = r.address
                WHERE instr(b.url, ?) > 0 AND a.address NOT LIKE '%noreply%'
                GROUP BY lower(a.address) ORDER BY COUNT(*) DESC LIMIT 1
                """, ["://" + account(of: url) + "/"]) { row in
                byAccount[account(of: url)] = row.text(0)
                if totals[row.text(0)] == nil { totals[row.text(0)] = 0 }
            }
        }
        return (totals.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key), byAccount)
    }()

    private func addressed(_ messages: [Message]) throws -> [Message] {
        let mine = Set(identities.all)
        return try messages.map { message in
            var copy = message
            var found: String?
            // To before Cc. Mailing lists and Bcc fall back to the account.
            try each("""
                SELECT lower(a.address) FROM recipients r JOIN addresses a ON a.ROWID = r.address
                WHERE r.message = \(message.id) ORDER BY r.type, r.position
                """, []) { row in
                if found == nil, mine.contains(row.text(0)) { found = row.text(0) }
            }
            copy.to = found ?? identities.byAccount[account(of: message.mailbox)] ?? ""
            return copy
        }
    }

    private struct Row {
        let statement: OpaquePointer?
        func text(_ column: Int32) -> String {
            sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
        }
        func int(_ column: Int32) -> Int { Int(sqlite3_column_int64(statement, column)) }
    }

    private func each(_ sql: String, _ values: [String], _ body: (Row) -> Void) throws {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw failure() }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient)
        }
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { return }
            guard status == SQLITE_ROW else { throw failure() }
            body(Row(statement: statement))
        }
    }

    private func rows(_ sql: String, _ values: [String]) throws -> [Message] {
        var result: [Message] = []
        try each(sql, values) { row in
            result.append(Message(
                id: row.int(0),
                date: Date(timeIntervalSince1970: TimeInterval(row.int(1))),
                from: row.text(2), address: row.text(3), subject: row.text(4),
                read: row.int(5) != 0, summary: row.text(6), mailbox: row.text(7)))
        }
        return result
    }

    private func failure() -> StoreError {
        StoreError(message: "Mail's index could not be read: \(String(cString: sqlite3_errmsg(db)))")
    }

    /// The downloaded message, or nil if Mail has not saved a copy.
    public func body(of message: Message) -> Body? {
        raw(of: message).map(parseMessage)
    }

    /// The message's files: those inside the downloaded message, and those Mail saved beside a
    /// message it only partly downloaded.
    public func attachments(of message: Message) -> [Attachment] {
        var files = raw(of: message).map(parseAttachments) ?? []
        guard let folder = folder(for: message.mailbox),
              let stores = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return files }
        let fm = FileManager.default
        let beside = dataPath(for: message.id).split(separator: "/").dropLast().joined(separator: "/")
        for store in stores {
            let root = store.appendingPathComponent("\(beside)/Attachments/\(message.id)")
            guard let parts = try? fm.contentsOfDirectory(atPath: root.path) else { continue }
            for part in parts.sorted() {
                let directory = root.appendingPathComponent(part)
                for name in ((try? fm.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
                where !name.hasPrefix(".") && !files.contains(where: { $0.name == name }) {
                    if let data = fm.contents(atPath: directory.appendingPathComponent(name).path) {
                        files.append(Attachment(name: name, data: data))
                    }
                }
            }
        }
        return files
    }

    /// The headers of the downloaded message, with encoded words decoded.
    public func headers(of message: Message) -> [String: String] {
        guard let data = raw(of: message), let text = String(data: data, encoding: .isoLatin1) else { return [:] }
        let unix = text.replacingOccurrences(of: "\r\n", with: "\n")
        let head = unix.range(of: "\n\n").map { String(unix[..<$0.lowerBound]) } ?? unix
        return parseHeaders(head).mapValues(decodeWords)
    }

    private func raw(of message: Message) -> Data? {
        guard let folder = folder(for: message.mailbox),
              let stores = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil)
        else { return nil }
        for store in stores {
            let directory = store.appendingPathComponent(dataPath(for: message.id))
            for name in ["\(message.id).emlx", "\(message.id).partial.emlx"] {
                if let data = try? Data(contentsOf: directory.appendingPathComponent(name)),
                   let raw = emlxMessage(data) {
                    return raw
                }
            }
        }
        return nil
    }

    /// imap://ACCOUNT/%5BGmail%5D/Spam is ACCOUNT/[Gmail].mbox/Spam.mbox on disk.
    func folder(for mailbox: String) -> URL? {
        guard let scheme = mailbox.range(of: "://") else { return nil }
        let parts = mailbox[scheme.upperBound...].split(separator: "/")
            .map { String($0).removingPercentEncoding ?? String($0) }
        guard let account = parts.first, !parts.contains("..") else { return nil }
        return parts.dropFirst().reduce(root.appendingPathComponent(account)) {
            $0.appendingPathComponent($1 + ".mbox")
        }
    }
}

/// Message 112127 is in Data/2/1/1/Messages: the thousands, digits reversed.
func dataPath(for id: Int) -> String {
    var parts = ["Data"]
    var rest = id / 1000
    while rest > 0 {
        parts.append(String(rest % 10))
        rest /= 10
    }
    return (parts + ["Messages"]).joined(separator: "/")
}

/// "imap://ACCOUNT/INBOX" gives "ACCOUNT".
func account(of mailbox: String) -> String {
    let rest = mailbox.range(of: "://").map { mailbox[$0.upperBound...] } ?? Substring(mailbox)
    return String(rest.prefix { $0 != "/" })
}
