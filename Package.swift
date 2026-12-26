// swift-tools-version: 6.2
import PackageDescription

var targets: [Target] = [
    // Starting a program in a pseudo-terminal, which Swift can't do safely itself.
    .target(name: "CPty", linkerSettings: [.linkedLibrary("util", .when(platforms: [.linux]))]),
    // Everything that isn't a window: shells, hosts, files, themes, the AI link. Shared by both apps.
    .target(name: "UmbraCore", dependencies: ["CPty", "SwiftTerm"]),
    // What Claude Code starts. It passes requests to the open app.
    .executableTarget(name: "umbra-mcp", dependencies: ["UmbraCore"], path: "Sources/UmbraMCP"),
    .testTarget(name: "UmbraCoreTests", dependencies: ["UmbraCore"]),
]
#if os(macOS)
targets.append(.executableTarget(name: "UmbraMac", dependencies: ["UmbraCore", "SwiftTerm"]))
#else
targets += [
    .systemLibrary(name: "CGtk", pkgConfig: "vte-2.91-gtk4", providers: [.apt(["libvte-2.91-gtk4-dev"])]),
    .executableTarget(name: "umbra", dependencies: ["UmbraCore", "CGtk"], path: "Sources/UmbraGtk"),
]
#endif

let package = Package(
    name: "Umbra",
    platforms: [.macOS(.v26)],
    dependencies: [.package(url: "https://github.com/migueldeicaza/SwiftTerm", from: "1.99.6")],
    targets: targets
)
