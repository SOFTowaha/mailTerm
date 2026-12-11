import Foundation
import MailTermCore

private let escape = "\u{1B}"

// Restores the terminal if mt is stopped from outside.
nonisolated(unsafe) private var savedTerminal = termios()
nonisolated(unsafe) private var terminalSaved = false

private func restoreTerminal() {
    guard terminalSaved else { return }
    let reset = "\u{1B}[?1006l\u{1B}[?1000l\u{1B}[?25h\u{1B}[?1049l"
    _ = reset.withCString { write(STDOUT_FILENO, $0, strlen($0)) }
    tcsetattr(STDIN_FILENO, TCSAFLUSH, &savedTerminal)
    terminalSaved = false
}

private func output(_ text: String) {
    FileHandle.standardOutput.write(Data(text.utf8))
}

private func height() -> Int {
    var size = winsize()
    return ioctl(STDOUT_FILENO, UInt(TIOCGWINSZ), &size) == 0 && size.ws_row > 0 ? Int(size.ws_row) : 30
}

/// Cuts a styled line to `columns` visible characters, keeping its escape codes.
private func clip(_ line: String, _ columns: Int) -> String {
    var out = ""
    var seen = 0
    var chars = line.makeIterator()
    var cut = false
    while let c = chars.next() {
        if c == "\u{1B}" {
            out.append(c)
            guard let kind = chars.next() else { break }
            out.append(kind)
            // CSI ends at a letter; OSC ends at ST (ESC \) or BEL.
            var previous: Character = kind
            var body = ""
            while let d = chars.next() {
                out.append(d)
                if kind == "[", d.isLetter || d == "~" { break }
                if kind == "]", d == "\u{7}" || (previous == "\u{1B}" && d == "\\") { break }
                if kind == "]", body.count < 12 { body.append(d) }
                previous = d
            }
            // An inline icon fills two columns.
            if body.hasPrefix("1337;File") { seen += 2 }
            continue
        }
        let size = cells(c)
        if seen + size > columns { cut = true; continue }
        out.append(c)
        seen += size
    }
    return out + (cut ? "\(escape)[0m" : "")
}

private enum Key: Equatable {
    case up, down, pageUp, pageDown, home, end, left, right, enter, escape, backspace
    case char(Character)
    case click(column: Int, row: Int)
    case wheel(Int)
}

private func keys(from bytes: [UInt8]) -> [Key] {
    var result: [Key] = []
    var i = 0
    while i < bytes.count {
        let b = bytes[i]
        if b == 0x1B {
            guard i + 1 < bytes.count, bytes[i + 1] == UInt8(ascii: "[") else {
                result.append(.escape)
                i += 1
                continue
            }
            var j = i + 2
            while j < bytes.count, !(0x40...0x7E).contains(bytes[j]) { j += 1 }
            guard j < bytes.count else { break }
            let body = String(decoding: bytes[(i + 2)..<j], as: UTF8.self)
            switch (body, bytes[j]) {
            case ("", UInt8(ascii: "A")): result.append(.up)
            case ("", UInt8(ascii: "B")): result.append(.down)
            case ("", UInt8(ascii: "C")): result.append(.right)
            case ("", UInt8(ascii: "D")): result.append(.left)
            case ("", UInt8(ascii: "H")), ("1", UInt8(ascii: "~")): result.append(.home)
            case ("", UInt8(ascii: "F")), ("4", UInt8(ascii: "~")): result.append(.end)
            case ("5", UInt8(ascii: "~")): result.append(.pageUp)
            case ("6", UInt8(ascii: "~")): result.append(.pageDown)
            case (_, UInt8(ascii: "M")) where body.hasPrefix("<"), (_, UInt8(ascii: "m")) where body.hasPrefix("<"):
                let parts = body.dropFirst().split(separator: ";").compactMap { Int($0) }
                if parts.count == 3 {
                    if parts[0] == 64 { result.append(.wheel(-3)) }
                    else if parts[0] == 65 { result.append(.wheel(3)) }
                    else if parts[0] == 0, bytes[j] == UInt8(ascii: "M") {
                        result.append(.click(column: parts[1], row: parts[2]))
                    }
                }
            default: break
            }
            i = j + 1
        } else if b == 0x0D || b == 0x0A {
            result.append(.enter)
            i += 1
        } else if b == 0x7F || b == 0x08 {
            result.append(.backspace)
            i += 1
        } else if b == 0x03 {
            result.append(.char("q"))
            i += 1
        } else {
            // One UTF-8 character.
            let length = b < 0x80 ? 1 : b < 0xE0 ? 2 : b < 0xF0 ? 3 : 4
            let end = min(bytes.count, i + length)
            if let c = String(decoding: bytes[i..<end], as: UTF8.self).first { result.append(.char(c)) }
            i = end
        }
    }
    return result
}

/// Full-screen list and reader: arrows, clicks and single keys.
struct Interface {
    let store: Store
    let badges: [String: Badge]
    let all: [Badge]
    let names: [String: String]
    let extra: [String]
    let reveal: Bool
    var query: Query

    private var messages: [Message] = []
    private var shown: [Message] = []
    private var selected = 0
    private var top = 0
    private var reading: (message: Message, body: Body?)?
    private var lines: [String] = []
    private var linesWidth = 0
    private var scroll = 0
    private var status = ""
    private var prompt: String?
    private var title = ""

    init(store: Store, badges: [String: Badge], all: [Badge], names: [String: String],
         extra: [String], reveal: Bool, query: Query) {
        self.store = store
        self.badges = badges
        self.all = all
        self.names = names
        self.extra = extra
        self.reveal = reveal
        self.query = query
        self.query.limit = max(query.limit, 200)
    }

    mutating func run() throws {
        try load()
        tcgetattr(STDIN_FILENO, &savedTerminal)
        terminalSaved = true
        for signalNumber in [SIGINT, SIGTERM, SIGHUP] {
            signal(signalNumber) { _ in restoreTerminal(); _exit(1) }
        }
        enter()
        defer { restoreTerminal() }
        var needsDraw = true
        var size = (width(), height())
        var buffer = [UInt8](repeating: 0, count: 256)
        while true {
            if (width(), height()) != size { size = (width(), height()); needsDraw = true }
            if needsDraw { draw(); needsDraw = false }
            let count = read(STDIN_FILENO, &buffer, buffer.count)
            guard count > 0 else { continue }
            for key in keys(from: Array(buffer[..<count])) {
                if try handle(key) == false { return }
                needsDraw = true
            }
        }
    }

    private func enter() {
        var raw = savedTerminal
        cfmakeraw(&raw)
        // Wake every tenth of a second to notice the window being resized.
        raw.c_cc.16 = 0   // VMIN
        raw.c_cc.17 = 1   // VTIME
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw)
        output("\(escape)[?1049h\(escape)[?25l\(escape)[?1000h\(escape)[?1006h")
    }

    private mutating func load() throws {
        messages = try store.messages(query).messages
        shown = reveal ? messages : messages.map { hidden($0, extra: extra) }
        selected = min(selected, max(0, messages.count - 1))
        top = 0
        let unread = messages.filter { !$0.read }.count
        title = (query.search.map { "Search: " + describe($0) } ?? (query.unreadOnly ? "Unread" : "Inbox"))
            + "  ·  \(messages.count) \(messages.count == 1 ? "message" : "messages")" + (unread > 0 ? "  ·  \(unread) unread" : "")
    }

    /// False to quit.
    private mutating func handle(_ key: Key) throws -> Bool {
        status = ""
        if var text = prompt {
            switch key {
            case .enter:
                prompt = nil
                let words = text.split(separator: " ").map(String.init)
                query.search = words.isEmpty ? nil : understand(words, mine: all)
                query.unreadOnly = false
                try load()
            case .escape: prompt = nil
            case .backspace: text.removeLast(text.isEmpty ? 0 : 1); prompt = text
            case .char(let c): text.append(c); prompt = text
            default: break
            }
            return true
        }
        return reading == nil ? try handleList(key) : try handleReading(key)
    }

    private mutating func handleList(_ key: Key) throws -> Bool {
        let page = max(1, height() - 3)
        switch key {
        case .char("q"), .escape: return false
        case .up, .char("k"): selected = max(0, selected - 1)
        case .down, .char("j"): selected = min(messages.count - 1, selected + 1)
        case .pageUp: selected = max(0, selected - page)
        case .pageDown: selected = min(messages.count - 1, selected + page)
        case .home, .char("g"): selected = 0
        case .end, .char("G"): selected = max(0, messages.count - 1)
        case .wheel(let n): selected = max(0, min(messages.count - 1, selected + n))
        case .enter, .right, .char("l"): open(selected)
        case .click(_, let row):
            let index = top + row - 2
            if row >= 2, index < messages.count { selected = index; open(index) }
        case .char("/"): prompt = ""
        case .char("i"): query.search = nil; query.unreadOnly = false; try load()
        case .char("u"): query.search = nil; query.unreadOnly = true; try load()
        case .char("R"): try load(); status = "Refreshed."
        case .char("r"), .char("a"), .char("o"), .char("s"): try act(key)
        case .char("?"): status = "↑↓ move · Enter read · / search · i inbox · u unread · r reply · a reply all · o open in Mail · s new · q quit"
        default: break
        }
        return true
    }

    private mutating func handleReading(_ key: Key) throws -> Bool {
        let page = max(1, height() - 3)
        let last = max(0, lines.count - (height() - 2))
        switch key {
        case .char("q"), .escape, .left, .char("h"), .backspace: reading = nil
        case .up, .char("k"): scroll = max(0, scroll - 1)
        case .down, .char("j"), .enter: scroll = min(last, scroll + 1)
        case .pageUp, .char("b"): scroll = max(0, scroll - page)
        case .pageDown, .char(" "), .char("f"): scroll = min(last, scroll + page)
        case .home, .char("g"): scroll = 0
        case .end, .char("G"): scroll = last
        case .wheel(let n): scroll = max(0, min(last, scroll + n))
        case .char("]"), .char("n"): if selected + 1 < messages.count { open(selected + 1) }
        case .char("["), .char("p"): if selected > 0 { open(selected - 1) }
        case .char("f"), .char("1"), .char("2"), .char("3"), .char("4"), .char("5"), .char("6"), .char("7"), .char("8"), .char("9"):
            guard let message = reading?.message else { break }
            let files = store.attachments(of: message)
            if files.isEmpty { status = "No files in this message."; break }
            do {
                if case .char(let c) = key, let n = c.wholeNumberValue {
                    guard files.indices.contains(n - 1) else { status = "No file \(n); there are \(files.count)."; break }
                    status = try openFile(message.id, files[n - 1]) ?? "Opened \(sanitize(files[n - 1].name))."
                } else {
                    try revealFiles(message.id, files)
                    status = "Showing \(files.count) file\(files.count == 1 ? "" : "s") in Finder."
                }
            } catch { status = "\(error)" }
        case .char("r"), .char("a"), .char("o"), .char("s"): try act(key)
        case .char("?"): status = "↑↓ scroll · space page · ] next · [ previous · r reply · a reply all · o open in Mail · f files in Finder · 1-9 open a file · q back"
        default: break
        }
        return true
    }

    private mutating func open(_ index: Int) {
        guard messages.indices.contains(index) else { return }
        selected = index
        let message = messages[index]
        if !message.read {
            // Mail is told in the background; the list shows it read straight away.
            messages[index].read = true
            if let at = shown.firstIndex(where: { $0.id == message.id }) { shown[at].read = true }
            DispatchQueue.global().async { markRead(message) }
        }
        reading = (message, store.body(of: message))
        linesWidth = 0
        scroll = 0
    }

    /// Reply, reply all, new message, or open in Mail.
    private mutating func act(_ key: Key) throws {
        guard messages.indices.contains(selected) || key == .char("s") else { return }
        let message = messages.indices.contains(selected) ? messages[selected] : nil
        if key == .char("o"), let message {
            do { _ = try deliver(Draft(), replyingTo: message, mode: "open"); status = "Opened in Mail." }
            catch let error as StoreError { status = error.message }
            return
        }
        let draft: Draft
        switch key {
        case .char("s"): draft = Draft(from: store.identities.all.first ?? "")
        default:
            guard let message else { return }
            draft = makeReply(message, store: store, all: key == .char("a"), from: nil, names: names)
        }
        // Hand the terminal over to the editor, then take it back.
        restoreTerminal()
        do {
            try compose(draft, replyingTo: key == .char("s") ? nil : message, names: names)
        } catch let error as StoreError {
            print(style(sanitize(error.message), theme["error"]))
        } catch {
            print("\(error)")
        }
        print("\nPress Enter to go back.", terminator: "")
        _ = readLine()
        terminalSaved = true
        tcgetattr(STDIN_FILENO, &savedTerminal)
        enter()
    }

    // MARK: drawing

    private mutating func draw() {
        let columns = width()
        let rows = height()
        var screen = "\(escape)[H"
        func put(_ row: Int, _ line: String) {
            screen += "\(escape)[\(row);1H" + clip(line, columns) + "\(escape)[0m\(escape)[K"
        }
        let keyColor = theme["command"]
        func hint(_ pairs: [(String, String)]) -> String {
            pairs.map { style($0.0, keyColor) + " " + style($0.1, theme["secondary"]) }.joined(separator: "  ")
        }

        if let (message, body) = reading {
            if linesWidth != columns {
                lines = readerLines(message, body, badges[message.to], columns: max(30, min(columns - 4, 88)))
                linesWidth = columns
            }
            let room = rows - 2
            scroll = max(0, min(scroll, max(0, lines.count - room)))
            put(1, style("  \(selected + 1)/\(messages.count)", theme["id"]) + lines[0])
            for row in 0..<room {
                let index = scroll + row
                put(row + 2, index < lines.count ? lines[index] : "")
            }
            let percent = lines.count <= room ? 100 : (scroll + room) * 100 / lines.count
            put(rows, status.isEmpty
                ? hint([("↑↓", "scroll"), ("space", "page"), ("[ ]", "prev/next"), ("r", "reply"),
                        ("a", "reply all"), ("o", "Mail"), ("f", "files"), ("q", "back")]) + style("  \(percent)%", theme["id"])
                : style(status, theme["warning"]))
            output(screen)
            return
        }

        let room = rows - 2
        if selected < top { top = selected }
        if selected >= top + room { top = selected - room + 1 }
        put(1, style(" ✉ " + sanitize(title), theme["header"]))
        let (idWidth, fromWidth, subjectWidth) = listWidths(shown)
        if shown.isEmpty { put(2, style("  No messages.", theme["secondary"])) }
        let highlight = color ? "\(escape)[48;" + String(theme["selected"].dropFirst(3)) + "m" : "\(escape)[7m"
        for slot in 0..<room {
            let index = top + slot
            guard index < shown.count else { put(slot + 2, ""); continue }
            var line = row(shown[index], badges, idWidth: idWidth, fromWidth: fromWidth, subjectWidth: subjectWidth)
            if index == selected {
                // Keep the highlight going after each colour reset.
                line = clip(line, columns)
                line = highlight + line.replacingOccurrences(of: "\(escape)[0m", with: "\(escape)[0m" + highlight)
                    + String(repeating: " ", count: max(0, columns - visibleCount(line))) + "\(escape)[0m"
            }
            put(slot + 2, line)
        }
        if let text = prompt {
            put(rows, style(" / ", keyColor) + sanitize(text) + "\(escape)[?25h")
        } else {
            put(rows, status.isEmpty
                ? hint([("↵", "read"), ("/", "search"), ("i", "inbox"), ("u", "unread"), ("r", "reply"),
                        ("o", "Mail"), ("s", "new"), ("?", "keys"), ("q", "quit")])
                : style(status, theme["warning"]))
        }
        output(screen + (prompt == nil ? "\(escape)[?25l" : ""))
    }
}

/// Characters that show, leaving out escape codes.
private func visibleCount(_ line: String) -> Int {
    var count = 0
    var chars = line.makeIterator()
    while let c = chars.next() {
        if c == "\u{1B}" {
            guard let kind = chars.next() else { break }
            var previous: Character = kind
            var body = ""
            while let d = chars.next() {
                if kind == "[", d.isLetter || d == "~" { break }
                if kind == "]", d == "\u{7}" || (previous == "\u{1B}" && d == "\\") { break }
                if kind == "]", body.count < 12 { body.append(d) }
                previous = d
            }
            if body.hasPrefix("1337;File") { count += 2 }
        } else { count += cells(c) }
    }
    return count
}

/// Emoji take two columns.
private func cells(_ c: Character) -> Int {
    c.unicodeScalars.first.map { $0.properties.isEmojiPresentation || $0.value >= 0x2B50 && $0.properties.isEmoji } == true ? 2 : 1
}
