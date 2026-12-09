import Foundation
import Testing
@testable import MailTermCore

@Test func stripsEscapeSequences() {
    #expect(sanitize("a\u{1B}[2Jb\nc") == "a[2Jb c")
    #expect(sanitize("a\nb", keepNewlines: true) == "a\nb")
}

@Test func keepsLinksFromHTML() {
    let html = #"<p><a class=x href="https://a.example/?u=1&amp;v=2"><b>Read</b> more</a> "#
        + #"<a href="https://a.example/img"><img src=y></a> <a href="javascript:x()">no</a></p>"#
    #expect(htmlToText(html) == "Read more <https://a.example/?u=1&v=2> no")
}

@Test func emlxStopsAtTheByteCount() {
    #expect(emlxMessage(Data("5     \nhello<?xml".utf8)) == Data("hello".utf8))
    #expect(emlxMessage(Data("nonsense".utf8)) == nil)
}

@Test func decodesEncodedWords() {
    #expect(decodeWords("=?utf-8?q?caf=C3=A9?= =?utf-8?b?IG9r?=.pdf") == "café ok.pdf")
}
