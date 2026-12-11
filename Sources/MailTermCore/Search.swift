import Foundation

/// What a plain-English search asks for.
public struct Search: Equatable, Sendable {
    public var words: [String] = []
    public var from: [String] = []
    /// Addresses of yours that received it.
    public var to: [String] = []
    public var since: Date?
    public var before: Date?
    public var unread: Bool?
    public var flagged = false
    /// "" for any attachment, or a file extension such as "pdf".
    public var attachment: String?
    public init() {}
}

private let filler: Set<String> = [
    "a", "an", "the", "my", "me", "i", "show", "find", "get", "all", "any", "about", "with",
    "of", "for", "and", "or", "on", "in", "that", "is", "was", "sent", "received", "got",
    "email", "emails", "mail", "mails", "message", "messages", "from", "to",
]
private let months = ["january", "february", "march", "april", "may", "june", "july",
                      "august", "september", "october", "november", "december"]
private let fileTypes: Set<String> = ["pdf", "docx", "xlsx", "pptx", "zip", "png", "jpg", "csv", "ics"]

/// Reads filters out of a sentence such as "unread pdfs from alex last month".
/// `mine` is your badges, so "to mun" can be understood.
public func understand(_ input: [String], mine: [Badge] = [], now: Date = Date(),
                       calendar: Calendar = .current) -> Search {
    let words = input.flatMap { $0.split(whereSeparator: \.isWhitespace) }
        .map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",?!\"'")) }
        .filter { !$0.isEmpty }
    var search = Search()
    var i = 0
    func word(_ offset: Int) -> String { i + offset < words.count ? words[i + offset] : "" }

    let today = calendar.startOfDay(for: now)
    func shift(_ date: Date, _ unit: Calendar.Component, _ n: Int) -> Date {
        calendar.date(byAdding: unit, value: n, to: date)!
    }
    func start(_ unit: Calendar.Component) -> Date { calendar.dateInterval(of: unit, for: now)!.start }
    let units: [String: Calendar.Component] = [
        "day": .day, "days": .day, "week": .weekOfYear, "weeks": .weekOfYear,
        "month": .month, "months": .month, "year": .year, "years": .year,
    ]

    /// A date phrase at `offset`: its start, end and length in words.
    func period(_ offset: Int, prefixed: Bool) -> (Date, Date, Int)? {
        let first = word(offset), second = word(offset + 1), third = word(offset + 2)
        if first == "today" { return (today, shift(today, .day, 1), 1) }
        if first == "yesterday" { return (shift(today, .day, -1), today, 1) }
        // "30 days ago" is that day; "2 weeks ago" the week that began then.
        if let n = Int(first), n > 0, n < 1000, let unit = units[second], third == "ago" {
            let from = shift(today, unit, -n)
            return (from, shift(from, unit, 1), 3)
        }
        if first == "this", let unit = units[second] {
            return (start(unit), shift(today, .day, 1), 2)
        }
        if first == "last" || first == "past" {
            if let n = Int(second), n > 0, n < 1000, let unit = units[third] {
                return (shift(today, unit, -n), shift(today, .day, 1), 3)
            }
            if let unit = units[second] {
                return (shift(start(unit), unit, -1), start(unit), 2)
            }
        }
        // "may" and "march" are ordinary words unless something marks them as dates.
        if let index = months.firstIndex(of: first),
           prefixed || Int(second) != nil || (first != "may" && first != "march") {
            var year = calendar.component(.year, from: now)
            var length = 1
            if let given = Int(second), (1990...2100).contains(given) {
                year = given
                length = 2
            } else if index + 1 > calendar.component(.month, from: now) {
                year -= 1
            }
            let from = calendar.date(from: DateComponents(year: year, month: index + 1))!
            return (from, shift(from, .month, 1), length)
        }
        if prefixed, let year = Int(first), (1990...2100).contains(year) {
            let from = calendar.date(from: DateComponents(year: year))!
            return (from, shift(from, .year, 1), 1)
        }
        return nil
    }

    while i < words.count {
        let first = word(0)
        let marker = ["since", "after", "before", "in", "from", "during"].contains(first)
        if let (from, until, length) = period(marker ? 1 : 0, prefixed: marker) {
            switch first {
            case "since": search.since = from
            case "after": search.since = until
            case "before": search.before = from
            default: (search.since, search.before) = (from, until)
            }
            i += length + (marker ? 1 : 0)
            continue
        }
        if first == "from", !word(1).isEmpty, !filler.contains(word(1)) {
            search.from.append(word(1))
            i += 2
            continue
        }
        if first == "to" {
            let target = word(1)
            let found = mine.filter {
                $0.name.lowercased() == target || $0.address == target
                    || $0.name.lowercased().split(separator: "·").contains(Substring(target))
            }
            if !found.isEmpty {
                search.to = found.map(\.address)
                i += 2
                continue
            }
        }
        let single = first.hasSuffix("s") ? String(first.dropLast()) : first
        if first == "unread" { search.unread = true }
        else if first == "read" { search.unread = false }
        else if first == "flagged" || first == "starred" { search.flagged = true }
        else if ["attachment", "attachments", "attached"].contains(first) {
            search.attachment = search.attachment ?? ""
        } else if fileTypes.contains(single) { search.attachment = single }
        else if !filler.contains(first) { search.words.append(first) }
        i += 1
    }
    return search
}

/// Edits (insert, delete, change, swap) between two words, giving up past `limit`.
func distance(_ a: [UInt8], _ b: [UInt8], limit: Int) -> Int {
    if abs(a.count - b.count) > limit { return limit + 1 }
    if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
    var older = [Int](repeating: 0, count: b.count + 1)
    var previous = Array(0...b.count)
    var current = older
    for i in 1...a.count {
        current[0] = i
        var best = i
        for j in 1...b.count {
            var value = min(previous[j] + 1, current[j - 1] + 1,
                            previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                value = min(value, older[j - 2] + 1)
            }
            current[j] = value
            best = min(best, value)
        }
        if best > limit { return limit + 1 }
        (older, previous, current) = (previous, current, older)
    }
    return previous[b.count]
}

/// If `word` appears nowhere in the vocabulary, the closest words that do.
public func corrections(for word: String, in vocabulary: [String: Int]) -> [String] {
    let limit = word.count < 4 ? 0 : word.count < 8 ? 1 : 2
    if limit == 0 || vocabulary.keys.contains(where: { $0.contains(word) }) { return [] }
    let target = Array(word.utf8)
    let close = vocabulary.compactMap { entry -> (word: String, edits: Int, uses: Int)? in
        let edits = distance(target, Array(entry.key.utf8), limit: limit)
        return edits <= limit ? (entry.key, edits, entry.value) : nil
    }
    guard let best = close.map(\.edits).min() else { return [] }
    return close.filter { $0.edits == best }
        .sorted { ($1.uses, $0.word) < ($0.uses, $1.word) }
        .prefix(3).map(\.word)
}
