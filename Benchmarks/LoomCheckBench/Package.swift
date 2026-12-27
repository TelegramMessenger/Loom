// swift-tools-version:5.9
import PackageDescription
import Foundation

let rustLibrary = Context.environment["LOOM_RUST_LIBRARY"] ?? Context.packageDirectory + "/../../rust/target/release"
#if os(macOS)
let rustLink: [LinkerSetting] = []
#else
let rustLink: [LinkerSetting] = [.unsafeFlags(["-L", rustLibrary]), .linkedLibrary("loom_bridge")] + ["ntdll", "userenv", "ws2_32", "dbghelp"].map { .linkedLibrary($0, .when(platforms: [.windows])) }
#endif

let package = Package(
    name: "LoomCheckBench",
    platforms: [.macOS(.v10_13)],
    dependencies: [.package(name: "Loom", path: "../..")],
    targets: [
        .executableTarget(name: "loom-check-bench", dependencies: [.product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomUI", package: "Loom")], path: "Sources", linkerSettings: rustLink),
    ]
)
