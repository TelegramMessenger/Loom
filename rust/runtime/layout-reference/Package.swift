// swift-tools-version:5.9
import PackageDescription
import Foundation

let loom = ProcessInfo.processInfo.environment["LOOM_REFERENCE"] ?? "../../.."

let package = Package(
    name: "LayoutReference",
    platforms: [.macOS(.v12)],
    dependencies: [.package(name: "Loom", path: loom)],
    targets: [
        .executableTarget(name: "LayoutReference", dependencies: [.product(name: "LoomCore", package: "Loom")]),
    ]
)
