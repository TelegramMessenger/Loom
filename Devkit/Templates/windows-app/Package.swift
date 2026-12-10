// swift-tools-version:5.9
import PackageDescription

let loom = "../../.."

let package = Package(
    name: "App",
    dependencies: [.package(name: "Loom", path: loom)],
    targets: [
        .executableTarget(
            name: "App",
            dependencies: ["LoomCompiler", "LoomUI", "LoomUIWindows"].map { .product(name: $0, package: "Loom") },
            exclude: ["app.test.loom"],
            resources: [.copy("app.loom")],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "/STACK:8388608"]),
                .unsafeFlags(["-Xlinker", "/SUBSYSTEM:WINDOWS", "-Xlinker", "/ENTRY:mainCRTStartup"], .when(configuration: .release)),
            ]
        ),
    ]
)
