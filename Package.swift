// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "mailTerm",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MailTermCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "mt", dependencies: ["MailTermCore"]),
        .testTarget(name: "MailTermCoreTests", dependencies: ["MailTermCore"]),
    ]
)
