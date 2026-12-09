import Foundation
import Testing
@testable import MailTermCore

@Test func stripsEscapeSequences() {
    #expect(sanitize("a\u{1B}[2Jb\nc") == "a[2Jb c")
    #expect(sanitize("a\nb", keepNewlines: true) == "a\nb")
}
