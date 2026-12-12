import Foundation
import SQLite3
import Testing
@testable import MailTermCore

private func parse(_ text: String) -> Body { parseMessage(Data(text.utf8)) }

@Test func emlxStopsAtTheByteCount() {
    #expect(emlxMessage(Data("5     \nhello<?xml".utf8)) == Data("hello".utf8))
    #expect(emlxMessage(Data("nonsense".utf8)) == nil)
}

@Test func prefersPlainTextAndNamesAttachments() {
    let body = parse("""
        Content-Type: multipart/mixed; boundary="a"

        preamble
        --a
        Content-Type: multipart/alternative;
         boundary=b

        --b
        Content-Type: text/plain; charset=utf-8
        Content-Transfer-Encoding: quoted-printable

        caf=C3=A9 au=
         lait
        --b
        Content-Type: text/html

        <p>html</p>
        --b--
        --a
        Content-Type: application/pdf
        Content-Disposition: attachment; filename="notes.pdf"

        xxxx
        --a--
        """)
    #expect(body == Body(text: "café au lait", attachments: ["notes.pdf"]))
}

@Test func fallsBackToHTML() {
    let html = Data("<style>p{}</style><p>Fish &amp; chips&#33;</p><div>Bye</div>".utf8)
    let body = parse("Content-Type: text/html\nContent-Transfer-Encoding: base64\n\n"
                     + html.base64EncodedString())
    #expect(body.text == "Fish & chips!\nBye")
}

@Test func decodesEncodedWords() {
    #expect(decodeWords("=?utf-8?q?caf=C3=A9?= =?utf-8?b?IG9r?=.pdf") == "café ok.pdf")
}

@Test func stripsEscapeSequences() {
    #expect(sanitize("a\u{1B}[2Jb\nc") == "a[2Jb c")
    #expect(sanitize("a\nb", keepNewlines: true) == "a\nb")
}

@Test func findsMessageFolders() {
    #expect(dataPath(for: 112127) == "Data/2/1/1/Messages")
    #expect(dataPath(for: 42) == "Data/Messages")
}

@Test func ignoresMarkupInThePlainPart() {
    let body = parse("""
        Content-Type: multipart/alternative; boundary=a

        --a
        Content-Type: text/plain

        <table><tr><td>raw</td></tr></table>
        --a
        Content-Type: text/html

        <p>clean</p>
        --a--
        """)
    #expect(body.text == "clean")
}

@Test func namesBadges() {
    let found = badges(for: ["ann@work.example", "a.b@gmail.com", "cat@gmail.com"],
                       custom: customNames("# mine\nCat@gmail.com  side project\n"))
    #expect(found.map(\.name) == ["work", "gmail·ab", "side project"])
    #expect(Set(found.map(\.color)).count == 3)
    #expect(account(of: "imap://ABC/INBOX") == "ABC")
}

private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}
private func on(_ year: Int, _ month: Int, _ day: Int = 1) -> Date {
    utc.date(from: DateComponents(year: year, month: month, day: day))!
}
private func ask(_ text: String, mine: [Badge] = []) -> Search {
    understand([text], mine: mine, now: on(2026, 12, 8), calendar: utc)
}

@Test func understandsSentences() {
    let search = ask("show me unread PDFs from Alex about the thesis last month")
    #expect(search.unread == true)
    #expect(search.attachment == "pdf")
    #expect(search.from == ["alex"])
    #expect(search.words == ["thesis"])
    #expect(search.since == on(2026, 11))
    #expect(search.before == on(2026, 12))
}

@Test func understandsDates() {
    #expect(ask("from last 3 days").since == on(2026, 12, 5))
    #expect(ask("from last 3 days").from.isEmpty)
    #expect(ask("since september").since == on(2026, 9))
    #expect(ask("in may").since == on(2026, 5))
    #expect(ask("you may enter").since == nil)
    #expect(ask("before 2025").before == on(2025, 1))
}

@Test func understandsYourAddresses() {
    let mine = badges(for: ["ann@work.example", "ann@home.example"])
    #expect(ask("to work", mine: mine).to == ["ann@work.example"])
    #expect(ask("welcome to canada", mine: mine).words == ["welcome", "canada"])
}

@Test func correctsTypos() {
    let vocabulary = ["invoice": 5, "invite": 2, "amazon": 9]
    #expect(corrections(for: "invioce", in: vocabulary) == ["invoice"])
    #expect(corrections(for: "amazn", in: vocabulary) == ["amazon"])
    #expect(corrections(for: "invo", in: vocabulary).isEmpty)
    #expect(corrections(for: "zzzzzz", in: vocabulary).isEmpty)
}

private func visible(_ text: String) -> String {
    text.replacing(/\u{1B}\]8;;[^\u{1B}]*\u{1B}\\|\u{1B}\[[0-9;]*m/, with: "")
}

@Test func wrapsAndMarksQuotes() {
    let out = visible(styled("one two three four five six seven\n\n\n\n> > deep\n- item",
                             width: 22, hyperlinks: false))
    #expect(out == "  one two three four\n  five six seven\n  \n  ▎▎ deep\n  • item")
}

@Test func shortensLongLinksButKeepsTheAddress() {
    let link = "https://example.com/track/abcdefghijklmnopqrstuvwxyz0123456789"
    let out = styled("see <\(link)>.", width: 80, hyperlinks: true)
    #expect(visible(out) == "  see example.com/… ↗.")
    #expect(out.contains("]8;;\(link)\u{1B}\\"))
    #expect(visible(styled(link, width: 80, hyperlinks: false)) == "  " + link)
}

@Test func masksSensitiveSubjects() {
    for subject in ["Your verification code", "123456 is your code", "Reset your passwords",
                    "Your March statement is ready", "Test results"] {
        #expect(isSensitive(subject: subject, sender: ""), "\(subject)")
    }
    #expect(!isSensitive(subject: "Syntax highlighting on the riverbank", sender: ""))
    #expect(isSensitive(subject: "Hello", sender: "x@clinic.example", extra: hiddenWords("# mine\nclinic\n")))
    #expect(mask("PIN 42 ok") == "••• •• ••")
}

@Test func keepsLinksFromHTML() {
    let html = #"<p><a class=x href="https://a.example/?u=1&amp;v=2"><b>Read</b> more</a> "#
        + #"<a href="https://a.example/img"><img src=y></a> <a href="javascript:x()">no</a></p>"#
    #expect(htmlToText(html) == "Read more <https://a.example/?u=1&v=2> no")
}

@Test func readsDraftsBack() throws {
    let draft = Draft(from: "me@x.org", to: ["a@b.com"], subject: "Hi: there", body: "Line\n\nTwo")
    #expect(try parseDraft(draft.template) == draft)
    #expect(try parseDraft("From: work\nTo: Ann <A@B.com>\n\nyo", names: ["work": "me@work.example"])
            == Draft(from: "me@work.example", to: ["a@b.com"], body: "yo"))
    #expect(throws: StoreError.self) { try parseDraft("To: nobody\n\nyo") }
    #expect(throws: StoreError.self) { try parseDraft("To:\n\nyo") }
}

@Test func addressesReplies() {
    let message = Message(id: 1, date: Date(), from: "Ann", address: "ann@x.org", subject: "Plan",
                          read: true, summary: "", mailbox: "", to: "me@x.org")
    let headers = ["to": "Me <me@x.org>, bo@x.org", "cc": "cy@x.org"]
    let one = replyDraft(to: message, headers: headers, text: "hi\n> old", all: false, mine: ["me@x.org"])
    #expect(one.to == ["ann@x.org"])
    #expect(one.cc.isEmpty)
    #expect(one.from == "me@x.org")
    #expect(one.subject == "Re: Plan")
    #expect(one.body.hasSuffix("> hi\n>> old"))
    let every = replyDraft(to: message, headers: headers, text: "", all: true, mine: ["me@x.org"])
    #expect(every.cc == ["bo@x.org", "cy@x.org"])
}

@Test func readsThemes() {
    let theme = Theme("# comment\nid #ff8800\nlink bold underline 75\nbadge-style text\nid2 5\ndate-old 999\n")
    #expect(theme["id"] == "38;2;255;136;0")
    #expect(theme["link"] == "1;4;38;5;75")
    #expect(theme["date-old"] == "38;5;244")
    #expect(theme.badge("5;24") == "38;5;24")
    #expect(theme.problems == ["id2 5", "date-old 999"])
    #expect(Theme(Theme.template).problems.isEmpty)
    // Every default must itself be accepted.
    let all = Theme.template.replacing(/(?m)^# (?=[a-z-]+ )/, with: "")
        .split(separator: "\n").filter { line in Theme.defaults.contains { line.hasPrefix($0.0 + " ") } }
    #expect(all.count == Theme.defaults.count)
    #expect(Theme(all.joined(separator: "\n")).problems.isEmpty)
}

@Test func picksEmoji() {
    let addresses = ["ann@work.example", "ann@home.example", "cat@gmail.com"]
    let found = badges(for: addresses, emoji: customNames("# mine\nann@home.example 🏠\nwork 🏫\n"))
    #expect(found[0].emoji == "🏫" && found[1].emoji == "🏠")
    #expect(Set(defaultEmoji(for: addresses).values).count == 3)
    #expect(found[2].emoji == defaultEmoji(for: addresses)["cat@gmail.com"])
}

@Test func understandsDaysAgo() {
    let search = ask("30 days ago")
    #expect(search.since == on(2026, 11, 8))
    #expect(search.before == on(2026, 11, 9))
    #expect(search.words.isEmpty)
    #expect(ask("before 2 weeks ago").before == on(2026, 11, 24))
}

@Test func readsAttachmentFiles() {
    let message = """
        Content-Type: multipart/mixed; boundary=b

        --b
        Content-Type: text/plain

        hi
        --b
        Content-Type: application/pdf; name="a.pdf"
        Content-Disposition: attachment; filename="a.pdf"
        Content-Transfer-Encoding: base64

        aGVsbG8=
        --b--
        """
    let files = parseAttachments(Data(message.utf8))
    #expect(files == [Attachment(name: "a.pdf", data: Data("hello".utf8))])
}

@Test func symbolsReplaceColouredCircles() {
    #expect(defaultEmoji(for: ["a@x.com"]).values.allSatisfy { $0.unicodeScalars.allSatisfy { !$0.properties.isEmojiPresentation } })
}

@Test func hidesDeletedMessagesBeforeMailCatchesUp() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mt-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = root.appendingPathComponent("MailData")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    #expect(sqlite3_open(folder.appendingPathComponent("Envelope Index").path, &db) == SQLITE_OK)
    func run(_ sql: String) { #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK) }
    run("""
        CREATE TABLE messages (global_message_id, date_received, subject_prefix, subject, sender, summary,
                               read, flagged, deleted, mailbox);
        CREATE TABLE mailboxes (url);
        CREATE TABLE addresses (address, comment);
        CREATE TABLE subjects (subject);
        CREATE TABLE summaries (summary);
        CREATE TABLE recipients (message, address, type, position);
        CREATE TABLE labels (message_id, mailbox_id);
        INSERT INTO mailboxes VALUES ('imap://A/INBOX');
        INSERT INTO messages (ROWID, global_message_id, date_received, read, deleted, mailbox)
            VALUES (1, 7, 100, 0, 0, 1), (2, 7, 100, 0, 0, 1);
        """)
    let store = try Store(root: root)
    func listed() throws -> [Int] { try store.messages(Query()).messages.map(\.id) }
    let removal = try #require(try store.removal(of: 2))
    #expect(try listed() == [2])

    let file = root.appendingPathComponent("deleted")
    try Removal.save([removal], to: file)
    store.removals = Removal.load(file)
    // Mail drops the deleted row first; the other copy must not take its place.
    run("DELETE FROM messages WHERE ROWID = 2")
    #expect(try listed() == [])
    // Restored from Trash, it arrives as a new row.
    run("""
        INSERT INTO messages (ROWID, global_message_id, date_received, read, deleted, mailbox)
            VALUES (3, 7, 100, 0, 0, 1)
        """)
    #expect(try listed() == [3])
    #expect(Removal.load(file, now: Date().addingTimeInterval(2 * 86400)).isEmpty)
}
