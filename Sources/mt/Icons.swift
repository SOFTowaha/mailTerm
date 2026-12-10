import Foundation
import MailTermCore

/// Small site icons beside each message, in terminals that can show images.
/// Everything else keeps the emoji.
let iconsWork = interactive && color
    && ["iTerm.app", "WezTerm"].contains(ProcessInfo.processInfo.environment["TERM_PROGRAM"] ?? "")

private let imageIntro = "\u{1B}]1337;File=inline=1;width=2;height=1;preserveAspectRatio=1:"

/// Pages that give no usable icon of their own.
private let knownIcons = [
    "gmail.com": "https://ssl.gstatic.com/ui/v1/icons/mail/rfr/gmail.ico",
    "googlemail.com": "https://ssl.gstatic.com/ui/v1/icons/mail/rfr/gmail.ico",
    "yahoo.com": "https://s.yimg.com/cv/apiv2/default/favicon.ico",
    "yahoo.co.uk": "https://s.yimg.com/cv/apiv2/default/favicon.ico",
]

private func get(_ url: URL) -> (Data, URLResponse)? {
    var request = URLRequest(url: url, timeoutInterval: 4)
    request.setValue("Mozilla/5.0 mt", forHTTPHeaderField: "User-Agent")
    nonisolated(unsafe) var result: (Data, URLResponse)?
    let done = DispatchSemaphore(value: 0)
    URLSession.shared.dataTask(with: request) { data, response, _ in
        if let data, let response { result = (data, response) }
        done.signal()
    }.resume()
    _ = done.wait(timeout: .now() + 6)
    return result
}

private func isImage(_ result: (Data, URLResponse)?) -> Data? {
    guard let (data, response) = result, let http = response as? HTTPURLResponse, http.statusCode == 200,
          !data.isEmpty, data.count < 200_000,
          !(http.value(forHTTPHeaderField: "Content-Type") ?? "").contains("text") else { return nil }
    return data
}

/// The site's own icon: the page's <link rel="icon">, else /favicon.ico.
private func download(_ domain: String) -> Data? {
    if let known = knownIcons[domain], let url = URL(string: known), let data = isImage(get(url)) { return data }
    var candidates: [URL] = []
    if let page = URL(string: "https://\(domain)/"), let (html, response) = get(page),
       let text = String(data: html.prefix(200_000), encoding: .utf8) {
        let base = response.url ?? page
        for link in text.matches(of: /<link[^>]*>/.ignoresCase()) {
            let tag = String(link.0)
            guard tag.range(of: #"rel=["'][^"']*icon"#, options: [.regularExpression, .caseInsensitive]) != nil,
                  let href = tag.firstMatch(of: /href=["']([^"']+)["']/.ignoresCase())?.1,
                  let url = URL(string: String(href), relativeTo: base)?.absoluteURL,
                  url.scheme == "https" else { continue }
            candidates.append(url)
        }
    }
    if let url = URL(string: "https://\(domain)/favicon.ico") { candidates.append(url) }
    for url in candidates.prefix(4) { if let data = isImage(get(url)) { return data } }
    return nil
}

/// The escape sequence that draws each account's icon, by address.
func loadIcons(_ badges: [Badge], folder: URL) -> [String: String] {
    guard iconsWork else { return [:] }
    let fm = FileManager.default
    let directory = folder.appendingPathComponent("icons")
    try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
    let files = (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
    func file(_ stem: String) -> String? {
        files.first { $0.lowercased() == stem || $0.lowercased().hasPrefix(stem + ".") && !$0.hasSuffix(".none") }
    }
    func domain(_ badge: Badge) -> String { String(badge.address.split(separator: "@").last ?? "") }

    // A failed fetch is not retried for a day.
    func failedRecently(_ site: String) -> Bool {
        let date = (try? fm.attributesOfItem(atPath: directory.appendingPathComponent(site + ".none").path))?[.modificationDate] as? Date
        return date.map { Date().timeIntervalSince($0) < 86400 } ?? false
    }

    // Your own file (named by address or badge name) wins, then one fetched earlier.
    var missing = Set<String>()
    for badge in badges where file(badge.address) == nil && file(badge.name.lowercased()) == nil {
        let site = domain(badge)
        if !site.isEmpty, file(site) == nil, !failedRecently(site) { missing.insert(site) }
    }
    if !missing.isEmpty {
        FileHandle.standardError.write(Data("mt: fetching \(missing.count) site icons, once\n".utf8))
        let group = DispatchGroup()
        for site in missing {
            DispatchQueue.global().async(group: group) {
                if let data = download(site) { try? data.write(to: directory.appendingPathComponent(site + ".ico")) }
                else { try? Data().write(to: directory.appendingPathComponent(site + ".none")) }
            }
        }
        group.wait()
    }
    var result: [String: String] = [:]
    for badge in badges {
        for stem in [badge.address, badge.name.lowercased(), domain(badge)] {
            guard let name = (try? fm.contentsOfDirectory(atPath: directory.path))?.first(where: {
                      $0.lowercased().hasPrefix(stem + ".") && !$0.hasSuffix(".none") }),
                  let data = fm.contents(atPath: directory.appendingPathComponent(name).path),
                  !data.isEmpty, data.count < 200_000 else { continue }
            result[badge.address] = imageIntro + data.base64EncodedString() + "\u{7}"
            break
        }
    }
    return result
}
