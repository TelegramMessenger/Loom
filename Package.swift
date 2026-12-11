// swift-tools-version:5.9
import PackageDescription

#if os(macOS)
let applePlatform: [Target.Dependency] = ["LoomPlatform"]
#else
let applePlatform: [Target.Dependency] = []
#endif

let package = Package(
    name: "Loom",
    platforms: [.macOS(.v10_13), .iOS(.v15)],
    products: [
        .library(name: "LoomBenchSupport", targets: ["LoomBenchSupport"]),
        .library(name: "LoomCore", targets: ["LoomCore"]),
        .library(name: "LoomPlatform", targets: ["LoomPlatform"]),
        .library(name: "LoomCompiler", targets: ["LoomCompiler"]),
        .library(name: "LoomUI", targets: ["LoomUI"]),
        .library(name: "LoomNavigation", targets: ["LoomNavigation"]),
        .library(name: "LoomTools", targets: ["LoomTools"]),
        .library(name: "LoomGalleryDemos", targets: ["LoomGalleryDemos"]),
        .library(name: "LoomCommandLine", targets: ["LoomCommandLine"]),
        .library(name: "Loom2D", targets: ["Loom2D"]),
        .library(name: "LoomModelPayload", targets: ["LoomModelPayload"]),
        .library(name: "LoomWireBytes", targets: ["LoomWireBytes"]),
        .library(name: "LoomAssetWire", targets: ["LoomAssetWire"]),
        .library(name: "LoomPayloadTransport", targets: ["LoomPayloadTransport"]),
        .library(name: "LoomAssetClient", targets: ["LoomAssetClient"]),
        .library(name: "LoomAssetServer", targets: ["LoomAssetServer"]),
        .library(name: "LoomCMSVerifierServer", targets: ["LoomCMSVerifierServer"]),
        .library(name: "Loom3D", targets: ["Loom3D"]),
        .library(name: "LoomGLTF", targets: ["LoomGLTF"]),
        .library(name: "Loom3DPhysics", targets: ["Loom3DPhysics"]),
        .library(name: "LoomGame", targets: ["LoomGame"]),
        .library(name: "LoomAudioPayload", targets: ["LoomAudioPayload"]),
        .library(name: "LoomAudio", targets: ["LoomAudio"]),
        .executable(name: "loomc", targets: ["loomc"]),
    ],
    targets: [
        .target(name: "LoomBenchSupport"),
        .target(name: "LoomSIMD"),
        .target(name: "LoomGeometry"),
        .target(name: "LoomAtomic"),
        .target(name: "LoomPlatform"),
        .target(name: "LoomGame", dependencies: ["LoomSIMD"]),
        .target(name: "LoomTiledImport", dependencies: ["LoomSIMD", "LoomGame", "LoomWireBytes"], linkerSettings: [.linkedLibrary("z", .when(platforms: [.macOS]))]),
        .target(name: "LoomCore", dependencies: ["LoomGeometry", "LoomSIMD", "LoomAtomic", "LoomGame", "LoomWireBytes"]),
        .target(name: "LoomCompiler", dependencies: ["LoomGeometry", "LoomCore", "LoomGame", "LoomTiledImport"], resources: [.copy("Docs")]),
        .target(name: "LoomUICore", dependencies: ["LoomSIMD", "LoomGeometry", "LoomCore", "LoomAtomic"] + applePlatform),
        .target(name: "LoomUI", dependencies: ["LoomSIMD", "LoomGeometry", "LoomCore", "LoomAtomic", "LoomPlatform", "LoomUICore"]),
        .target(name: "LoomNavigation", dependencies: ["LoomPlatform"]),
        .target(name: "Loom2DAtomics"),
        .target(name: "LoomDeformables", dependencies: ["LoomSIMD"]),
        .target(name: "Loom2D", dependencies: ["LoomSIMD", "LoomGeometry", "LoomCore", "LoomUI", "LoomPlatform", "Loom2DAtomics", "LoomDeformables", "LoomGame"]),
        .target(name: "LoomWireBytes"),
        .target(name: "LoomAssetWire", dependencies: ["LoomWireBytes"]),
        .target(name: "LoomPayloadTransport", dependencies: ["LoomWireBytes"]),
        .target(name: "LoomAssetClient", dependencies: ["LoomAssetWire", "LoomCore"]),
        .target(name: "LoomServiceSandbox", linkerSettings: [.linkedFramework("Security")]),
        .target(name: "LoomAssetServer", dependencies: ["LoomAssetWire", "LoomWireBytes", "LoomServiceSandbox"], linkerSettings: [.linkedLibrary("z", .when(platforms: [.macOS]))]),
        .target(name: "LoomCMSVerifierServer", dependencies: ["LoomAssetWire", "LoomServiceSandbox"], linkerSettings: [.linkedFramework("Security")]),
        .target(name: "LoomModelPayload", dependencies: ["LoomSIMD", "LoomWireBytes"]),
        .target(name: "Loom3D", dependencies: ["LoomSIMD", "LoomGeometry", "LoomCore", "LoomUI", "LoomPlatform", "Loom3DPhysics", "LoomModelPayload", "LoomDeformables", "LoomGame"]),
        .target(name: "LoomGLTF", dependencies: ["LoomSIMD", "LoomModelPayload", "LoomWireBytes"]),
        .target(name: "LoomAudioPayload", dependencies: ["LoomWireBytes"]),
        .target(name: "LoomAudio", dependencies: ["LoomSIMD", "LoomCore", "LoomUI", "LoomPlatform", "LoomAudioPayload"], linkerSettings: [.linkedFramework("AVFoundation")]),
        .target(name: "Loom3DPhysics", dependencies: ["LoomSIMD", "Loom2DAtomics"]),
        .target(name: "LoomTools", dependencies: ["LoomCore", "LoomCompiler", "LoomUI", "LoomBenchSupport", "LoomAssetClient", "LoomAssetWire"]),
        .target(name: "LoomGalleryDemos", dependencies: ["LoomCore", "LoomCompiler", "LoomUI", "LoomTools"],
                resources: [.copy("Resources/message-finder.loom"), .copy("Resources/message-finder-mask.png")]),
        .target(name: "LoomFuzz", dependencies: ["LoomSIMD", "LoomCore", "LoomCompiler", "LoomUI", "LoomModelPayload", "LoomAudioPayload", "Loom3D", "LoomGLTF"]),
        .target(name: "LoomCommandLine", dependencies: ["LoomCompiler", "LoomCore", "LoomUI", "LoomTools", "LoomFuzz"]),
        .executableTarget(name: "loomc", dependencies: ["LoomCommandLine"]),
        .executableTarget(name: "loombench", dependencies: ["LoomCompiler", "LoomCore", "LoomUI", "LoomBenchSupport"]),
        .executableTarget(name: "loom2dbench", dependencies: ["Loom2D", "LoomCompiler", "LoomCore", "LoomUI"]),
        .executableTarget(name: "loom3dphysbench", dependencies: ["Loom3DPhysics"]),
        .testTarget(name: "Loom2DTests", dependencies: ["LoomDeformables", "LoomGame", "Loom2D", "LoomCore", "LoomCompiler", "LoomUI", "LoomTools", "LoomGalleryDemos"]),
        .testTarget(name: "Loom3DTests", dependencies: ["LoomTools", "LoomGalleryDemos", "LoomGLTF", "LoomGame", "LoomDeformables", "Loom3D", "Loom3DPhysics", "Loom2D", "LoomCore", "LoomCompiler", "LoomUI", "LoomModelPayload"]),
        .testTarget(name: "LoomGLTFTests", dependencies: ["LoomGLTF", "LoomModelPayload", "Loom3D"]),
        .executableTarget(name: "loomaudiobench", dependencies: ["LoomAudio", "LoomAudioPayload", "LoomUI"]),
        .testTarget(name: "LoomAudioTests", dependencies: ["LoomAudio", "LoomAudioPayload", "LoomCore", "LoomCompiler", "LoomUI"]),
        .testTarget(name: "Loom3DPhysicsTests", dependencies: ["Loom3DPhysics"]),
        .testTarget(name: "LoomAssetTests", dependencies: ["LoomAssetServer", "LoomAssetClient", "LoomAssetWire", "LoomPayloadTransport", "LoomCMSVerifierServer"]),
        .testTarget(name: "LoomGameTests", dependencies: ["LoomGame", "LoomBenchSupport", "LoomTiledImport"]),
        .testTarget(name: "LoomTests", dependencies: ["LoomCore", "LoomCompiler", "LoomGeometry", "LoomTools"]),
        .testTarget(name: "LoomUICoreTests", dependencies: ["LoomUICore", "LoomGeometry", "LoomCompiler"]),
        .testTarget(name: "LoomUITests", dependencies: ["LoomCore", "LoomCompiler", "LoomUI", "LoomTools", "LoomFuzz"]),
    ]
)

#if !os(macOS)
let portableTargets: Set<String> = ["LoomSIMD", "LoomGeometry", "LoomAtomic", "LoomGame", "LoomWireBytes", "LoomTiledImport", "LoomCore", "LoomCompiler", "LoomUICore", "LoomUICoreTests"]
package.targets = package.targets.filter { portableTargets.contains($0.name) }
package.targets.append(.testTarget(name: "LoomTests", dependencies: ["LoomCore", "LoomCompiler", "LoomGeometry"]))
package.products = package.products.filter { portableTargets.contains($0.name) }

#if os(Windows)
package.targets.append(.target(name: "LoomBenchSupport"))
package.targets.append(.target(name: "LoomAssetWire", dependencies: ["LoomWireBytes"], sources: ["ArchivePayload.swift", "MetadataDecoder.swift", "ValuePayload.swift"]))
package.targets.append(.target(name: "LoomAssetClient", dependencies: ["LoomAssetWire", "LoomCore"], sources: ["AssetValueBridge.swift"]))
package.targets.append(.target(name: "LoomTools", dependencies: ["LoomCore", "LoomCompiler", "LoomUI", "LoomBenchSupport", "LoomAssetClient", "LoomAssetWire"], sources: ["Exports.swift", "HostProfileFile.swift", "InProcessCompiler.swift", "ToolJSON.swift", "Agent/LoomAgentTools.swift", "Agent/LoomDirectoryHost.swift", "Agent/ThemeExport.swift", "Developer/Command.swift", "Developer/DeveloperTools.swift", "Developer/Journal.swift", "Developer/LibraryManifest.swift", "Developer/Profile.swift", "Developer/Scenarios.swift"]))
package.targets.append(.target(name: "LoomCommandLine", dependencies: ["LoomCompiler", "LoomCore", "LoomUI", "LoomUIWindows", "LoomTools"]))
package.targets.append(.executableTarget(name: "loomc", dependencies: ["LoomCommandLine"], linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"])]))
package.dependencies.append(.package(path: "../LoomWindows"))
package.targets.first { $0.name == "LoomUICore" }!.dependencies.append(.product(name: "LoomWindows", package: "LoomWindows"))
package.targets.append(.target(name: "LoomPlatform", dependencies: ["LoomGeometry", "LoomUICore"]))
package.targets.append(.target(name: "LoomUI", dependencies: ["LoomSIMD", "LoomGeometry", "LoomCore", "LoomAtomic", "LoomPlatform", "LoomUICore"]))
package.targets.append(.target(name: "LoomUIWindows", dependencies: ["LoomUICore", "LoomGeometry", "LoomPlatform", .product(name: "LoomWindows", package: "LoomWindows")]))
package.targets.append(.testTarget(name: "LoomUIWindowsTests", dependencies: ["LoomUIWindows", "LoomUI", "LoomTools", "LoomPlatform", "LoomUICore", "LoomCore", "LoomGeometry", "LoomCompiler", .product(name: "LoomWindows", package: "LoomWindows")]))
package.products += ["LoomPlatform", "LoomUI", "LoomUIWindows"].map { .library(name: $0, targets: [$0]) }
package.products.append(.executable(name: "loomc", targets: ["loomc"]))
#endif
#endif
