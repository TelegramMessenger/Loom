// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RenderOracle",
    dependencies: [.package(name: "Loom", path: "../../../..")],
    targets: [
        .executableTarget(
            name: "RenderOracle",
            dependencies: [.product(name: "LoomRenderer", package: "Loom"), .product(name: "CLoomHost", package: "Loom")],
            path: ".",
            exclude: ["paint.tsv", "layers.tsv", "gradients.tsv", "resources.tsv", "edges.tsv"],
            sources: ["main.swift"],
            linkerSettings: [.linkedLibrary("loom_gpui")]
        )
    ]
)
