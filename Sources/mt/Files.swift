import Foundation
import MailTermCore
import PDFKit

/// Files that would run something if opened; mt saves these but never opens them.
private let risky: Set<String> = ["app", "command", "terminal", "sh", "pkg", "dmg", "scpt", "workflow", "jar",
                                  "exe", "bat", "js", "py", "pl", "rb", "action", "tool", "webloc", "url", "fileloc"]
private let pictures: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "webp", "bmp", "tif", "tiff"]
private let plain: Set<String> = ["txt", "md", "csv", "tsv", "json", "log", "xml", "ics", "yml", "yaml", "html", "htm", "vcf"]
private let converted: Set<String> = ["doc", "docx", "rtf", "odt", "rtfd"]

/// A name that is safe to use as a file name.
private func safeName(_ name: String) -> String {
    var clean = sanitize(name).split(separator: "/").last.map(String.init) ?? "file"
    while clean.hasPrefix(".") { clean.removeFirst() }
    return clean.isEmpty ? "file" : clean
}

private func ext(_ file: Attachment) -> String { (file.name as NSString).pathExtension.lowercased() }

private func size(_ count: Int) -> String {
    count < 1024 ? "\(count) B" : count < 1_048_576 ? "\(count / 1024) KB" : String(format: "%.1f MB", Double(count) / 1_048_576)
}

/// Writes the files into `folder` without replacing anything; returns where each went.
@discardableResult
private func write(_ files: [Attachment], to folder: URL) throws -> [URL] {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return try files.map { file in
        var target = folder.appendingPathComponent(safeName(file.name))
        var n = 1
        while FileManager.default.fileExists(atPath: target.path) {
            let base = (safeName(file.name) as NSString)
            target = folder.appendingPathComponent("\(base.deletingPathExtension) (\(n))"
                + (base.pathExtension.isEmpty ? "" : "." + base.pathExtension))
            n += 1
        }
        try file.data.write(to: target)
        return target
    }
}

private func run(_ tool: String, _ arguments: [String]) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    try? process.run()
    process.waitUntilExit()
}

private func cacheFolder(_ id: Int) -> URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/mailTerm/\(id)")
}

/// Saves every file into the cache folder and shows it in Finder.
func revealFiles(_ id: Int, _ files: [Attachment]) throws {
    let folder = cacheFolder(id)
    try? FileManager.default.removeItem(at: folder)
    try write(files, to: folder)
    run("/usr/bin/open", [folder.path])
}

/// Opens one file with its usual app. Returns a problem, if any.
func openFile(_ id: Int, _ file: Attachment) throws -> String? {
    if risky.contains(ext(file)) { return "\(sanitize(file.name)) could run code, so it is not opened. Use --save instead." }
    let folder = cacheFolder(id)
    let url = try write([file], to: folder.appendingPathComponent(UUID().uuidString))[0]
    run("/usr/bin/open", [url.path])
    return nil
}

/// Shows a file in the terminal where that is possible, else opens it.
private func view(_ id: Int, _ file: Attachment) throws {
    let kind = ext(file)
    let env = ProcessInfo.processInfo.environment["TERM_PROGRAM"] ?? ""
    func lines(_ text: String) {
        let all = sanitize(text, keepNewlines: true).split(separator: "\n", omittingEmptySubsequences: false)
        print(all.prefix(300).joined(separator: "\n"))
        if all.count > 300 { print(style("… \(all.count - 300) more lines; use --open to see all", theme["secondary"])) }
    }
    if pictures.contains(kind), interactive, ["iTerm.app", "WezTerm"].contains(env),
       let png = shrink(file.data, side: 1000, square: false) {
        print("\u{1B}]1337;File=inline=1;width=\(min(60, max(20, width() - 4)));preserveAspectRatio=1:"
              + png.base64EncodedString() + "\u{7}")
    } else if kind == "pdf", let text = PDFDocument(data: file.data)?.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        lines(text)
    } else if plain.contains(kind) {
        let text = String(decoding: file.data, as: UTF8.self)
        lines(kind == "html" || kind == "htm" ? htmlToText(text) : text)
    } else if converted.contains(kind) {
        let temporary = try write([file], to: cacheFolder(id).appendingPathComponent(UUID().uuidString))[0]
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
        process.arguments = ["-convert", "txt", "-stdout", temporary.path]
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        lines(String(decoding: data, as: UTF8.self))
    } else if let problem = try openFile(id, file) {
        print(problem)
    } else {
        print(style("Not something a terminal can show, so it was opened with its app.", theme["secondary"]))
    }
}

/// `mt files ID [N]`: list, show, open or save a message's files.
func filesCommand(id: Int, files: [Attachment], pick: Int?, open: Bool, folder: Bool, save: String?) throws {
    if files.contains(where: { $0.data.isEmpty }) {
        FileHandle.standardError.write(Data("mt: some files are empty: Mail has not downloaded them. Open the message once in Mail.\n".utf8))
    }
    let files = files.filter { !$0.data.isEmpty }
    guard !files.isEmpty else { return print("No files in message \(id). (If Mail has not downloaded it, open it once in Mail.)") }
    if let pick, !files.indices.contains(pick - 1) { fail("no file \(pick); this message has \(files.count)", code: 64) }
    let chosen = pick.map { [files[$0 - 1]] } ?? files
    if let save {
        let target = URL(fileURLWithPath: (save as NSString).expandingTildeInPath)
        for url in try write(chosen, to: target) { print(style("✓ saved ", theme["success"]) + url.path) }
        return
    }
    if folder { return try revealFiles(id, chosen) }
    if let pick {
        if open {
            if let problem = try openFile(id, files[pick - 1]) { fail(problem, code: 64) }
        } else { try view(id, files[pick - 1]) }
        return
    }
    if open { for file in chosen { if let problem = try openFile(id, file) { print(problem) } }; return }
    for (index, file) in files.enumerated() {
        print(style(fit(String(index + 1), 3), theme["id"]) + style("◆ ", theme["command"])
              + sanitize(file.name) + "  " + style(size(file.data.count), theme["secondary"]))
    }
    print(style("\nmt files \(id) N shows one · --open opens it · --folder shows them in Finder · --save DIR", theme["secondary"]))
}

/// Marks a message read in Mail, quietly.
func markRead(_ message: Message) {
    do { _ = try deliver(Draft(), replyingTo: message, mode: "read") }
    catch { FileHandle.standardError.write(Data("mt: could not mark it read in Mail\n".utf8)) }
}
