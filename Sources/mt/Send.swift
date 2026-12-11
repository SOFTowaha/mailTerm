import Foundation
import MailTermCore

// Values arrive as arguments, never as part of the script.
private let script = """
on run argv
  set {theMode, theSender, toList, ccList, theSubject, theBody, theAccount, theBox, theID} to argv
  set showIt to theMode is "draft"
  with timeout of 120 seconds
    tell application "Mail"
      if theMode is "open" then
        open (first message of mailbox theBox of account id theAccount whose id is (theID as integer))
        activate
        return ""
      end if
      if theMode is "read" then
        set read status of (first message of mailbox theBox of account id theAccount whose id is (theID as integer)) to true
        return ""
      end if
      if theMode is "delete" then
        delete (first message of mailbox theBox of account id theAccount whose id is (theID as integer))
        return ""
      end if
      if theID is "" then
        set m to make new outgoing message with properties {subject:theSubject, content:theBody, visible:showIt}
      else
        set original to first message of mailbox theBox of account id theAccount whose id is (theID as integer)
        set m to reply original opening window showIt
        delay 1
        delete every to recipient of m
        delete every cc recipient of m
        set subject of m to theSubject
        set content of m to theBody
      end if
      tell m
        repeat with a in paragraphs of toList
          if (a as text) is not "" then make new to recipient at end of to recipients with properties {address:(a as text)}
        end repeat
        repeat with a in paragraphs of ccList
          if (a as text) is not "" then make new cc recipient at end of cc recipients with properties {address:(a as text)}
        end repeat
      end tell
      if theSender is not "" then set sender of m to theSender
      delay 1
      set report to ((count of to recipients of m) as text) & "|" & ((count of cc recipients of m) as text) & "|" & (sender of m) & "|" & (content of m as text)
      if theMode is "send" then
        -- Never send something other than what was asked for.
        if (content of m as text) does not contain (paragraph 1 of theBody) then error "Mail did not take the message text; nothing was sent"
        if theSender is not "" and (sender of m) does not contain theSender then error "Mail cannot send from " & theSender & "; nothing was sent"
        send m
      else
        activate
      end if
      return report
    end tell
  end timeout
end run
"""

/// Runs a program on this terminal and returns its exit status.
private func spawn(_ arguments: [String]) -> Int32 {
    var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
    defer { argv.forEach { free($0) } }
    var pid = pid_t()
    guard posix_spawnp(&pid, arguments[0], nil, nil, &argv, environ) == 0 else { return -1 }
    var status: Int32 = 0
    while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
    return status
}

/// Hands the draft to Mail. `mode` is "send", "draft", "delete" (move to Trash), "read" (mark read) or "open" (show `message`
/// in Mail, ignoring the draft).
func deliver(_ draft: Draft, replyingTo message: Message?, mode: String) throws -> String {
    var account = "", mailbox = "", id = ""
    if let message, let scheme = message.mailbox.range(of: "://") {
        let parts = message.mailbox[scheme.upperBound...].split(separator: "/")
        account = String(parts.first ?? "")
        mailbox = parts.dropFirst().map { String($0).removingPercentEncoding ?? String($0) }
            .joined(separator: "/")
        id = String(message.id)
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = ["-", mode, draft.from, draft.to.joined(separator: "\n"),
                         draft.cc.joined(separator: "\n"), draft.subject, draft.body,
                         account, mailbox, id]
    let input = Pipe(), output = Pipe(), errors = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = errors
    try process.run()
    input.fileHandleForWriting.write(Data(script.utf8))
    try input.fileHandleForWriting.close()
    let result = output.fileHandleForReading.readDataToEndOfFile()
    let problem = errors.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw StoreError(message: "Mail refused: " + sanitize(String(decoding: problem, as: UTF8.self)))
    }
    return String(decoding: result, as: UTF8.self)
}

/// Edit, review, then send or keep as a draft.
func compose(_ start: Draft, replyingTo message: Message?, names: [String: String]) throws {
    guard isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1 else {
        throw StoreError(message: "send and reply need an interactive terminal")
    }
    let file = FileManager.default.temporaryDirectory
        .appendingPathComponent("mt-\(UUID().uuidString).eml")
    guard FileManager.default.createFile(atPath: file.path, contents: Data(start.template.utf8),
                                         attributes: [.posixPermissions: 0o600])
    else { throw StoreError(message: "cannot create the draft file") }
    var keep = false
    defer { if !keep { try? FileManager.default.removeItem(at: file) } }

    let environment = ProcessInfo.processInfo.environment
    let editor = environment["VISUAL"] ?? environment["EDITOR"] ?? "vim"
    var edit = true
    while true {
        if edit, spawn(["/bin/sh", "-c", "\(editor) \"$1\"", "sh", file.path]) != 0 {
            throw StoreError(message: "the editor failed; nothing was sent")
        }
        edit = false
        let text = try String(contentsOf: file, encoding: .utf8)
        if text == start.template { return print("Unchanged, so nothing was sent.") }

        var draft: Draft?
        do {
            let parsed = try parseDraft(text, names: names)
            if parsed.body.isEmpty { throw StoreError(message: "the message is empty") }
            draft = parsed
            print()
            print("  \(style("From", theme["label"]))     \(sanitize(parsed.from))")
            print("  \(style("To", theme["label"]))       \(sanitize(parsed.to.joined(separator: ", ")))")
            if !parsed.cc.isEmpty { print("  \(style("Cc", theme["label"]))       \(sanitize(parsed.cc.joined(separator: ", ")))") }
            print("  \(style("Subject", theme["label"]))  \(sanitize(parsed.subject))")
        } catch let error as StoreError {
            print(style("Problem: \(sanitize(error.message))", theme["error"]))
        }
        print(draft == nil ? "\n[e]dit or [q]uit: "
              : "\nType send to send it, [d]raft in Mail, [e]dit or [q]uit: ", terminator: "")
        switch (readLine() ?? "q").trimmingCharacters(in: .whitespaces).lowercased() {
        case "send" where draft != nil:
            keep = true
            _ = try deliver(draft!, replyingTo: message, mode: "send")
            keep = false
            return print(style("✓ Handed to Mail to send.", theme["success"]))
        case "d" where draft != nil:
            keep = true
            _ = try deliver(draft!, replyingTo: message, mode: "draft")
            keep = false
            return print("Opened in Mail. Check it and send from there.")
        case "e": edit = true
        case "q": return print(style("Discarded. Nothing was sent.", theme["warning"]))
        default: break
        }
    }
}
