import Foundation

private let sensitive = [
    "password", "passcode", "passkey", "one[- ]time", "otp", "2fa", "two[- ]factor",
    "(verification|security|login|log-in|sign[- ]in|access|confirmation|authentication) code",
    "code is [0-9]{4,8}", "[0-9]{4,8} is your", "sign[- ]in", "log[- ]?in attempt", "security alert",
    "bank", "statement", "transaction", "e-?transfer", "credit card", "payslip", "pay ?stub",
    "salary", "payroll", "tax(es)?", "t4a?", "social insurance", "passport", "visa application",
    "immigration", "medical", "diagnosis", "prescription", "test results?", "offer letter",
]

/// Whether a listed message should be masked. `extra` holds your own words,
/// matched anywhere in the subject or sender.
public func isSensitive(subject: String, sender: String, extra: [String] = []) -> Bool {
    let words = "\\b(" + sensitive.joined(separator: "|") + ")s?\\b"
    if subject.range(of: words, options: [.regularExpression, .caseInsensitive]) != nil { return true }
    return extra.contains {
        subject.localizedCaseInsensitiveContains($0) || sender.localizedCaseInsensitiveContains($0)
    }
}

/// Keeps the shape of the text and none of its letters or digits.
public func mask(_ text: String) -> String {
    String(text.map { $0.isWhitespace ? " " : "•" })
}

/// One word or phrase per line; # starts a comment.
public func hiddenWords(_ text: String) -> [String] {
    text.split(whereSeparator: \.isNewline)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty && !$0.hasPrefix("#") }
}

public func hidden(_ message: Message, extra: [String] = []) -> Message {
    guard isSensitive(subject: message.subject, sender: message.from + " " + message.address,
                      extra: extra) else { return message }
    var copy = message
    copy.subject = mask(message.subject)
    copy.summary = mask(message.summary)
    return copy
}
