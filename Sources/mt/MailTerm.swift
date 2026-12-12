import Foundation
import MailTermCore

let usage = """
usage: mt [command] [options]

  inbox           inbox messages from the last 3 days (default); --days N or --all for more
  unread          unread inbox messages
  ui              interactive: arrows or clicks to pick, Enter to read, ? for keys
  WORDS           search (or: search WORDS): words in any order, typos allowed, plus plain-English filters:
                    from NAME, to BADGE, unread, flagged, pdf, with attachment,
                    today, last week, last 3 months, 30 days ago, in november, since 2025
  ID              show one message (or: read ID); marks it read in Mail (--keep-unread to skip)
  files ID [N]    list a message's attachments, or show number N here (images in iTerm2/WezTerm,
                    text, PDF); --open opens it, --folder shows all in Finder, --save DIR saves
  hide WORD       hide senders matching WORD from the inbox list (no WORD: list them)
  unhide WORD     show them again
  delete ID...    move one or more messages to Trash (or: rm)
  open ID         show the message in the Mail app
  reply ID        answer a message; --all copies in the other recipients
  send [ADDRESS]  write a new message; --from BADGE picks your address
  theme           create and show the path of the colour theme file
  emoji           create and show the path of the file where you pick each account's emoji
  accounts        your addresses and their badges
  help            show this text
  --version       show the version

  -n N            how many to list (default 25; 500 for the 3-day inbox)
  --days N        inbox and unread: go back N days instead of 3
  --all           inbox and unread: no day limit, and show muted senders
  --from NAME     list/search: only mail from NAME (send/reply: the address to send from)
  --to BADGE      list/search: only mail that came to this badge
  --json          machine-readable list
  --show          do not mask sensitive subjects (passwords, codes, money, health)

Rename badges in ~/.config/mailTerm/badges, one "address name" per line.
Hide senders from the inbox list by adding words to ~/.config/mailTerm/mute, one per line
(for example walmart, tesla, newsletter). Searches still find them.
Mask more by adding words to ~/.config/mailTerm/hide, one per line.
"""

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data("mt: \(message)\n".utf8))
    exit(code)
}

let interactive = isatty(STDOUT_FILENO) == 1
let color = interactive && ProcessInfo.processInfo.environment["NO_COLOR"] == nil

let environment = ProcessInfo.processInfo.environment
// MT_CONFIG_DIR and MT_MAIL_DIR point mt somewhere else, for screenshots and tests.
let configFolder = environment["MT_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/mailTerm")
let theme = Theme((try? String(contentsOf: configFolder.appendingPathComponent("theme"), encoding: .utf8)) ?? "")

/// Site icons by address, filled in once the accounts are known.
nonisolated(unsafe) var icons: [String: String] = [:]

func style(_ text: String, _ code: String) -> String {
    color && !code.isEmpty ? "\u{1B}[\(code)m\(text)\u{1B}[0m" : text
}

func width() -> Int {
    var size = winsize()
    return ioctl(STDOUT_FILENO, UInt(TIOCGWINSZ), &size) == 0 && size.ws_col > 0 ? Int(size.ws_col) : 100
}

func day(_ date: Date) -> String {
    let formatter = DateFormatter()
    let calendar = Calendar.current
    formatter.dateFormat = calendar.isDateInToday(date) ? "HH:mm"
        : calendar.isDate(date, equalTo: Date(), toGranularity: .year) ? "MMM d" : "yyyy-MM"
    return formatter.string(from: date)
}

/// A coloured label, padded to `width` columns outside the colour.
func tag(_ badge: Badge?, _ width: Int) -> String {
    guard let badge else { return String(repeating: " ", count: width) }
    let name = fit(sanitize(badge.name), min(badge.name.count, width - 2))
    let padding = String(repeating: " ", count: max(0, width - name.count - 2))
    return (color ? style(" \(name) ", theme.badge(badge.color)) : "[\(name)]") + padding
}

/// The same sender always gets the same colour.
func senderColor(_ address: String) -> String {
    let colors = theme.list("senders")
    return "38;" + colors[address.lowercased().utf8.reduce(0) { ($0 &* 31 &+ Int($1)) % 100_003 } % colors.count]
}

/// Brighter for newer mail.
func dateColor(_ date: Date) -> String {
    let age = Date().timeIntervalSince(date)
    return theme[Calendar.current.isDateInToday(date) ? "date-today"
                 : age < 7 * 86400 ? "date-week" : age < 31 * 86400 ? "date-month" : "date-old"]
}

func subjectText(_ subject: String, read: Bool) -> String {
    let base = theme[read ? "subject-read" : "subject-unread"]
    if subject.contains("•"), subject.allSatisfy({ "• …".contains($0) }) {
        return style(subject, theme["subject-hidden"])
    }
    // Re: and Fwd: stand apart from the subject itself.
    if let prefix = subject.prefixMatch(of: /(?i)(re|fwd?): */) {
        return style(String(prefix.0), theme["subject-reply"])
            + style(String(subject[prefix.range.upperBound...]), base)
    }
    return style(subject, base)
}

func list(_ messages: [Message], _ badges: [String: Badge]) {
    if messages.isEmpty { return print("No messages.") }
    let (idWidth, fromWidth, subjectWidth) = listWidths(messages)
    let unreadCount = messages.filter { !$0.read }.count
    if interactive {
        print(style("✉ \(messages.count) \(messages.count == 1 ? "message" : "messages")", theme["header"])
              + (unreadCount > 0 ? style("  ● \(unreadCount) unread", theme["header-unread"]) : ""))
    }
    for message in messages {
        print(row(message, badges, idWidth: idWidth, fromWidth: fromWidth, subjectWidth: subjectWidth))
    }
}

/// One line of a list.
func row(_ message: Message, _ badges: [String: Badge], idWidth: Int, fromWidth: Int,
         subjectWidth: Int) -> String {
    let from = sanitize(message.from.isEmpty ? message.address : message.from)
    let weight = message.read ? "" : "1;"
    // The site icon, else the account's symbol in a colour of its own, two columns wide.
    let badge = icons[message.to].map { $0 + " " }
        ?? (badges[message.to]?.emoji).flatMap {
            $0.isEmpty ? nil : style(fit(sanitize($0), 2), senderColor(message.to)) + " "
        } ?? "   "
    return [
        badge,
        (message.read ? " " : style("●", senderColor(message.address))) + style(fit(String(message.id), idWidth), theme["id"]),
        style(fit(day(message.date), 7), dateColor(message.date)),
        style(fit(from, fromWidth), weight + senderColor(message.address)),
        subjectText(fit(sanitize(message.subject), subjectWidth).trimmingCharacters(in: .whitespaces),
                    read: message.read),
    ].joined(separator: " ")
}

func listWidths(_ messages: [Message]) -> (id: Int, from: Int, subject: Int) {
    let idWidth = messages.map { String($0.id).count }.max() ?? 6
    let fromWidth = min(18, max(10, width() / 6))
    return (idWidth, fromWidth, max(20, width() - idWidth - fromWidth - 18))
}

func show(_ message: Message, _ body: Body?, _ badge: Badge?) {
    print(readerLines(message, body, badge, columns: max(30, min(width() - 4, 88))).joined(separator: "\n"))
}

/// A message laid out for reading, one string per line.
func readerLines(_ message: Message, _ body: Body?, _ badge: Badge?, columns: Int) -> [String] {
    let text = body.map { $0.text.isEmpty ? message.summary : $0.text } ?? message.summary
    let clean = sanitize(text, keepNewlines: true)
    let accent = theme.accent(badge)
    var out: [String] = [""]
    // Piped output stays plain, with lines left as they came.
    func head(_ line: String) { out.append((color ? style("▌", accent) + " " : "") + line) }
    func field(_ name: String, _ value: String) { head(style(fit(name, 6), accent) + value) }

    head(style(sanitize(message.subject), theme["read-subject"]))
    let name = sanitize(message.from)
    field("From", (name.isEmpty ? "" : style(name, "1;" + senderColor(message.address)) + " ")
          + style("<\(sanitize(message.address))>", theme["secondary"]))
    if let badge { field("To", tag(badge, badge.name.count + 2) + " " + style(sanitize(badge.address), theme["secondary"])) }
    field("Date", style(message.date.formatted(date: .complete, time: .shortened), theme["read-date"]))
    for (index, file) in (body?.attachments ?? []).enumerated() {
        field(index == 0 ? "Files" : "", style("◆ ", accent) + sanitize(file))
    }
    out.append(style(String(repeating: "─", count: columns + 2), accent))
    out.append("")
    if color {
        let links = ["iTerm.app", "WezTerm", "ghostty", "vscode"]
            .contains(ProcessInfo.processInfo.environment["TERM_PROGRAM"] ?? "")
        out += styled(clean, width: columns, hyperlinks: links, theme: theme)
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    } else {
        out.append(clean)
    }
    if body?.text.isEmpty ?? true {
        out.append(style("\n  (Full text not downloaded. Open it once in Mail to fetch it.)", theme["quoted-text"]))
    }
    out.append("")
    return out
}

/// A reply to `message`, from the address that received it unless told otherwise.
func makeReply(_ message: Message, store: Store, all: Bool, from: String?, names: [String: String]) -> Draft {
    var draft = replyDraft(to: message, headers: store.headers(of: message),
                           text: store.body(of: message).map(\.text) ?? message.summary,
                           all: all, mine: store.identities.all)
    if let from { draft.from = names[from] ?? from }
    return draft
}

/// Commands and options picked out in the help text.
func colored(_ help: String) -> String {
    help.split(separator: "\n", omittingEmptySubsequences: false).map { line in
        if line.hasPrefix("usage:") { return style(String(line), theme["label"]) }
        guard let match = line.prefixMatch(of: /\ \ (\S+(?: [A-Z.\[\]]+)?)( {2,})/) else { return String(line) }
        return "  " + style(String(match.1), theme["command"]) + match.2 + line[match.range.upperBound...]
    }.joined(separator: "\n")
}

/// How a search was understood.
func describe(_ search: Search) -> String {
    func date(_ value: Date) -> String { value.formatted(date: .abbreviated, time: .omitted) }
    var parts: [String] = []
    if !search.words.isEmpty { parts.append("words " + search.words.joined(separator: " ")) }
    if !search.from.isEmpty { parts.append("from " + search.from.joined(separator: " ")) }
    if !search.to.isEmpty { parts.append("to " + search.to.joined(separator: ", ")) }
    if let since = search.since { parts.append("since " + date(since)) }
    if let before = search.before { parts.append("before " + date(before)) }
    if let unread = search.unread { parts.append(unread ? "unread" : "read") }
    if search.flagged { parts.append("flagged") }
    if let type = search.attachment { parts.append(type.isEmpty ? "has attachment" : "has .\(type)") }
    return parts.isEmpty ? "everything" : parts.joined(separator: " · ")
}

@main
struct MailTerm {
    static func main() {
        var arguments = Array(CommandLine.arguments.dropFirst())
        var query = Query()
        var json = false
        var reveal = false
        var replyAll = false
        var days: Int? = 3
        var limitGiven = false
        var showMuted = false
        var sender: String?
        var onlyTo: String?
        var keepUnread = false
        var openFileFlag = false
        var folderFlag = false
        var saveTo: String?
        var words: [String] = []
        while !arguments.isEmpty {
            let argument = arguments.removeFirst()
            switch argument {
            case "-h", "--help", "help": return print(colored(usage))
            case "--version": return print("mt \(appVersion) (mailTerm)")
            case "--json": json = true
            case "--show": reveal = true
            case "--from":
                guard !arguments.isEmpty else { fail("--from needs a badge or address", code: 64) }
                sender = arguments.removeFirst().lowercased()
            case "--to":
                guard !arguments.isEmpty else { fail("--to needs a badge or address", code: 64) }
                onlyTo = arguments.removeFirst().lowercased()
            case "--keep-unread", "--peek": keepUnread = true
            case "--open": openFileFlag = true
            case "--folder": folderFlag = true
            case "--save":
                guard !arguments.isEmpty else { fail("--save needs a folder", code: 64) }
                saveTo = arguments.removeFirst()
            case "--all": replyAll = true; days = nil; showMuted = true
            case "--days":
                guard !arguments.isEmpty, let n = Int(arguments.removeFirst()), n > 0 else {
                    fail("--days needs a positive number", code: 64)
                }
                days = n
            case "-n":
                guard !arguments.isEmpty, let n = Int(arguments.removeFirst()), n > 0 else {
                    fail("-n needs a positive number", code: 64)
                }
                query.limit = n
                limitGiven = true
            default: words.append(argument)
            }
        }
        var command = words.isEmpty ? "inbox" : words.removeFirst()
        // "mt 112125" means "mt read 112125".
        if words.isEmpty, Int(command) != nil {
            words = [command]
            command = "read"
        }

        let root = environment["MT_MAIL_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mail/V10")
        for line in theme.problems {
            FileHandle.standardError.write(Data("mt: theme line ignored: \(sanitize(line))\n".utf8))
        }
        if command == "theme", words.isEmpty {
            let file = configFolder.appendingPathComponent("theme")
            if !FileManager.default.fileExists(atPath: file.path) {
                do {
                    try FileManager.default.createDirectory(at: configFolder, withIntermediateDirectories: true)
                    try Theme.template.write(to: file, atomically: true, encoding: .utf8)
                } catch { fail("cannot create the theme file: \(error.localizedDescription)", code: 73) }
            }
            return print(file.path)
        }
        do {
            let store = try Store(root: root)
            let removed = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Caches/mailTerm/deleted")
            store.removals = Removal.load(removed)
            let config = configFolder.appendingPathComponent("badges")
            let all = badges(for: store.identities.all,
                             custom: customNames((try? String(contentsOf: config, encoding: .utf8)) ?? ""),
                             emoji: customNames((try? String(
                                 contentsOf: configFolder.appendingPathComponent("emoji"), encoding: .utf8)) ?? ""),
                             theme: theme)
            let byAddress = Dictionary(uniqueKeysWithValues: all.map { ($0.address, $0) })
            let names = Dictionary(all.map { ($0.name.lowercased(), $0.address) }, uniquingKeysWith: { a, _ in a })
            let extra = hiddenWords((try? String(
                contentsOf: configFolder.appendingPathComponent("hide"),
                encoding: .utf8)) ?? "")
            let muted = showMuted ? [] : hiddenWords((try? String(
                contentsOf: configFolder.appendingPathComponent("mute"), encoding: .utf8)) ?? "")
            /// --from and --to narrow a list or search.
            func filtered(_ search: Search?) -> Search? {
                guard sender != nil || onlyTo != nil, !["send", "reply"].contains(command) else { return search }
                var result = search ?? Search()
                if let sender { result.from.append(sender) }
                if let onlyTo {
                    let found = all.filter { $0.name.lowercased() == onlyTo || $0.address == onlyTo
                        || $0.name.lowercased().split(separator: "·").contains(Substring(onlyTo)) }
                    if found.isEmpty { fail("--to: no badge or address \(sanitize(onlyTo)); see mt accounts", code: 64) }
                    result.to = found.map(\.address)
                }
                return result
            }
            func listQuery() {
                query.search = filtered(query.search)
                if let days {
                    query.since = Date().addingTimeInterval(-Double(days) * 86400)
                    if !limitGiven { query.limit = 500 }
                }
                query.exclude = muted
            }
            switch command {
            case "delete", "rm":
                let ids = words.compactMap { Int($0) }
                guard !words.isEmpty, ids.count == words.count else { fail("delete needs message IDs", code: 64) }
                var failed = false
                for id in ids {
                    do {
                        guard let message = try store.message(id: id) else {
                            FileHandle.standardError.write(Data("mt: no message \(id)\n".utf8))
                            failed = true
                            continue
                        }
                        let removal = try store.removal(of: id)
                        _ = try deliver(Draft(), replyingTo: message, mode: "delete")
                        if let removal {
                            store.removals.append(removal)
                            // Only the listing suffers if this cannot be written.
                            try? Removal.save(store.removals, to: removed)
                        }
                        print(style("✓ \(id) moved to Trash: ", theme["success"]) + sanitize(hidden(message, extra: extra).subject))
                    } catch {
                        FileHandle.standardError.write(Data("mt: \(id): \((error as? StoreError)?.message ?? "\(error)")\n".utf8))
                        failed = true
                    }
                }
                if failed { exit(1) }
                return
            case "ui":
                guard interactive, isatty(STDIN_FILENO) == 1 else { fail("ui needs a terminal", code: 64) }
                if !words.isEmpty { query.search = understand(words, mine: all) }
                listQuery()
                icons = loadIcons(all, folder: configFolder)
                var screen = Interface(store: store, badges: byAddress, all: all, names: names,
                                       extra: extra, reveal: reveal, query: query)
                return try screen.run()
            case "inbox" where words.isEmpty, "unread" where words.isEmpty:
                query.unreadOnly = command == "unread"
            case "hide", "unhide":
                let file = configFolder.appendingPathComponent("mute")
                let current = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
                let known = hiddenWords(current)
                if command == "hide", words.isEmpty {
                    return print(known.isEmpty ? "Nothing is hidden. Try: mt hide instagram" : known.joined(separator: "\n"))
                }
                guard !words.isEmpty else { fail("unhide needs a word", code: 64) }
                let lower = words.map { $0.lowercased() }
                var text = current
                if command == "hide" {
                    for word in lower where !known.contains(word) {
                        text += (text.isEmpty || text.hasSuffix("\n") ? "" : "\n") + word + "\n"
                    }
                } else {
                    // Drop matching lines, keep comments and everything else.
                    text = current.split(separator: "\n", omittingEmptySubsequences: false).filter { line in
                        let word = line.trimmingCharacters(in: .whitespaces).lowercased()
                        return !lower.contains(word)
                    }.joined(separator: "\n")
                    for word in lower where !known.contains(word) { print("\(word) was not hidden") }
                }
                do {
                    try FileManager.default.createDirectory(at: configFolder, withIntermediateDirectories: true)
                    try text.write(to: file, atomically: true, encoding: .utf8)
                } catch { fail("cannot update the mute file: \(error.localizedDescription)", code: 73) }
                for word in lower where command == "hide" || known.contains(word) {
                    print(style(command == "hide" ? "✓ hiding " : "✓ showing ", theme["success"]) + sanitize(word))
                }
                return
            case "files", "attachments", "attach":
                guard (1...2).contains(words.count), let id = Int(words[0]), words.count == 1 || Int(words[1]) != nil
                else { fail("files needs a message ID and optionally a file number", code: 64) }
                guard let message = try store.message(id: id) else { fail("no message \(id)", code: 66) }
                return try filesCommand(id: id, files: store.attachments(of: message),
                                        pick: words.count == 2 ? Int(words[1]) : nil,
                                        open: openFileFlag, folder: folderFlag, save: saveTo)
            case "emoji" where words.isEmpty:
                let file = configFolder.appendingPathComponent("emoji")
                if !FileManager.default.fileExists(atPath: file.path) {
                    do {
                        try FileManager.default.createDirectory(at: configFolder, withIntermediateDirectories: true)
                        try emojiTemplate(for: all).write(to: file, atomically: true, encoding: .utf8)
                    } catch { fail("cannot create the emoji file: \(error.localizedDescription)", code: 73) }
                }
                return print(file.path)
            case "accounts":
                let tagWidth = (all.map(\.name.count).max() ?? 0) + 2
                for badge in all {
                    print("\(badge.emoji)  \(style(fit(badge.code, 3), theme.badge(badge.color)))  "
                          + "\(tag(badge, tagWidth))  \(sanitize(badge.address))")
                }
                return
            case "open" where words.count == 1 && Int(words[0]) != nil:
                let id = Int(words[0])!
                guard let message = try store.message(id: id) else { fail("no message \(id)", code: 66) }
                _ = try deliver(Draft(), replyingTo: message, mode: "open")
                return
            case "reply":
                guard words.count == 1, let id = Int(words[0]) else {
                    fail("reply needs one message ID", code: 64)
                }
                guard let message = try store.message(id: id) else { fail("no message \(id)", code: 66) }
                let draft = makeReply(message, store: store, all: replyAll, from: sender, names: names)
                return try compose(draft, replyingTo: message, names: names)
            case "send":
                let from = sender.map { names[$0] ?? $0 } ?? store.identities.all.first ?? ""
                return try compose(Draft(from: from, to: words), replyingTo: nil, names: names)
            case "search":
                guard !words.isEmpty else { fail("search needs words", code: 64) }
                query.search = understand(words, mine: all)
            case "read":
                guard words.count == 1, let id = Int(words[0]) else {
                    fail("read needs one message ID", code: 64)
                }
                guard let message = try store.message(id: id) else { fail("no message \(id)", code: 66) }
                show(message, store.body(of: message), byAddress[message.to])
                if !message.read, !keepUnread { markRead(message) }
                return
            default:
                // Anything else is a search: "mt pat papers", "mt unread github".
                if command.hasPrefix("-") {
                    fail("unknown option: \(sanitize(command))\n\(usage)", code: 64)
                }
                query.search = understand([command] + words, mine: all)
            }
            listQuery()
            icons = loadIcons(all, folder: configFolder)
            let results = try store.messages(query)
            let messages = reveal ? results.messages : results.messages.map { hidden($0, extra: extra) }
            // Notes go to stderr so piped and JSON output stay clean.
            func note(_ text: String) {
                FileHandle.standardError.write(Data((style(sanitize(text), theme["secondary"]) + "\n").utf8))
            }
            if let search = query.search { note("Searching: " + describe(search)) }
            for (word, close) in results.corrected {
                note("Also matching \(close.joined(separator: ", ")) for \"\(word)\"")
            }
            if results.partial { note("Nothing has every word; showing matches for any.") }
            if json {
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                print(String(decoding: try encoder.encode(messages), as: UTF8.self))
            } else {
                list(messages, byAddress)
            }
        } catch let error as StoreError {
            fail(error.message, code: 70)
        } catch {
            fail("\(error)", code: 70)
        }
    }
}
