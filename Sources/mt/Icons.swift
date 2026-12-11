import CoreGraphics
import CoreText
import Foundation
import ImageIO
import MailTermCore
import UniformTypeIdentifiers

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

/// A PNG from drawing into a square of `side` pixels.
private func render(_ width: Int, _ height: Int, _ draw: (CGContext) -> Void) -> Data? {
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    context.interpolationQuality = .high
    draw(context)
    guard let image = context.makeImage() else { return nil }
    let buffer = NSMutableData()
    guard let target = CGImageDestinationCreateWithData(buffer, UTType.png.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(target, image, nil)
    return CGImageDestinationFinalize(target) ? buffer as Data : nil
}

/// The largest picture in an image file (an .ico holds several), shrunk to fit `side` pixels.
func shrink(_ data: Data, side: Int, square: Bool) -> Data? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    var best: CGImage?
    for index in 0..<CGImageSourceGetCount(source) {
        if let image = CGImageSourceCreateImageAtIndex(source, index, nil), image.width > (best?.width ?? 0) {
            best = image
        }
    }
    guard let image = best, image.width > 0, image.height > 0 else { return nil }
    let scale = min(1, Double(side) / Double(max(image.width, image.height)))
    let w = max(1, Int(Double(image.width) * scale)), h = max(1, Int(Double(image.height) * scale))
    return render(square ? side : w, square ? side : h) { context in
        let canvasW = square ? side : w, canvasH = square ? side : h
        let fit = min(Double(canvasW) / Double(image.width), Double(canvasH) / Double(image.height))
        let drawW = Double(image.width) * fit, drawH = Double(image.height) * fit
        context.draw(image, in: CGRect(x: (Double(canvasW) - drawW) / 2, y: (Double(canvasH) - drawH) / 2,
                                       width: drawW, height: drawH))
    }
}

/// A rounded square in a colour of its own with the badge's first letter, for sites with no icon.
private func letterIcon(_ badge: Badge, index: Int) -> Data? {
    let colors: [(Double, Double, Double)] = [
        (0.85, 0.30, 0.30), (0.20, 0.55, 0.85), (0.25, 0.65, 0.40), (0.90, 0.60, 0.15),
        (0.60, 0.40, 0.80), (0.15, 0.65, 0.65), (0.80, 0.35, 0.60), (0.45, 0.50, 0.60),
    ]
    let (r, g, b) = colors[index % colors.count]
    let letter = String(badge.name.first(where: \.isLetter) ?? "?").uppercased()
    return render(32, 32) { context in
        context.setFillColor(CGColor(red: r, green: g, blue: b, alpha: 1))
        context.addPath(CGPath(roundedRect: CGRect(x: 1, y: 1, width: 30, height: 30),
                               cornerWidth: 7, cornerHeight: 7, transform: nil))
        context.fillPath()
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 20, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: letter, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 1),
        ]))
        let box = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        context.textPosition = CGPoint(x: 16 - box.midX, y: 16 - box.midY)
        CTLineDraw(line, context)
    }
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
    // Icons are shrunk to 32 pixels so a long list is not megabytes of escape codes.
    let present = (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
    for (index, badge) in badges.enumerated() {
        var png: Data?
        for stem in [badge.address, badge.name.lowercased(), domain(badge)] {
            guard let name = present.first(where: { $0.lowercased().hasPrefix(stem + ".") && !$0.hasSuffix(".none") }),
                  let data = fm.contents(atPath: directory.appendingPathComponent(name).path),
                  !data.isEmpty, data.count < 5_000_000, let small = shrink(data, side: 32, square: true)
            else { continue }
            png = small
            break
        }
        if let png = png ?? letterIcon(badge, index: index) {
            result[badge.address] = imageIntro + png.base64EncodedString() + "\u{7}"
        }
    }
    return result
}
