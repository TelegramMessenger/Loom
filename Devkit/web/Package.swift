// swift-tools-version:5.9
import PackageDescription

let loom: [Target.Dependency] = [.product(name: "LoomCore", package: "Loom"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomGeometry", package: "Loom")]

let package = Package(
    name: "LoomWeb",
    dependencies: [.package(name: "Loom", path: "../..")],
    targets: [
        .target(name: "CLoomHost"),
        .target(name: "CLoomTraceHost", dependencies: ["CLoomHost"]),
        .executableTarget(
            name: "LoomTraceNative",
            dependencies: ["CLoomHost", "CLoomTraceHost"] + loom,
            linkerSettings: [.unsafeFlags(["-Xlinker", "-stack_size", "-Xlinker", "0x10000000"])]
        ),
        .executableTarget(name: "LoomPack", dependencies: loom),
    ]
)
