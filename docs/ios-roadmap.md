# iOS port

Loom builds for iOS 15 and later from the same Swift package as macOS. The minimum version follows the Telegram iOS app (`minimum_os_version` in `telegram-ios/Telegram/BUILD`).

## Products by platform

| Product | macOS | iOS |
|---|---|---|
| `LoomCore`, `LoomCompiler`, `LoomGame`, `LoomWireBytes`, `LoomModelPayload`, `LoomAudioPayload`, `LoomGLTF`, `Loom3DPhysics`, `LoomAssetWire`, `LoomPayloadTransport` | yes | yes |
| `LoomUI`, `Loom2D`, `Loom3D`, `LoomAudio`, `LoomNavigation` | AppKit | UIKit |
| `LoomTools`, `LoomGalleryDemos`, `LoomCommandLine`, `loomc`, the benches | yes | no: editor, gallery and command line run on the Mac |
| `LoomAssetServer`, `LoomCMSVerifierServer`, `LoomAssetClient` | yes | no: the servers run as a sandboxed XPC helper and the client talks to it over XPC, which iOS does not offer |

Build an iOS product from the command line:

```sh
swift build --target LoomUI --triple arm64-apple-ios15.0-simulator --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)"
```

## How the platform split is written

- `LoomPlatform` re-exports AppKit on macOS and UIKit on iOS, and names the types shared code uses: `LoomPlatformView`, `LoomColor`, `LoomFont`, `LoomImage`, `LoomEdgeInsets`, `LoomWindow`, `LoomResponder` and `LoomInputEvent`. On macOS each is a typealias of the AppKit type, so the macOS API and behaviour do not change.
- On iOS, `LoomInputEvent` is a small class with the `NSEvent` members the engine reads (location, type, click count, modifier flags, key code and characters, scroll deltas and phases, magnification, rotation). `LoomView` builds one from touches, gestures and hardware key presses and feeds it to the same handlers as the Mac.
- Members that AppKit and UIKit spell differently get one shim in `Sources/LoomPlatform`, in a file named for the type (`ValueCompat.swift`, `ColorCompat.swift`, `WindowCompat.swift`). Shims are `package` access and compiled only on iOS, so they never reach clients.
- Code that only one platform has lives in its own file: `Foo+AppKit.swift` wrapped in `#if os(macOS)`, `Foo+UIKit.swift` wrapped in `#if os(iOS)`. Shared files keep their logic and call into those files; they do not branch on the platform inside function bodies.
- A feature that cannot exist on one platform is compiled out there and listed below, not replaced by an empty stub.
- Shader blocks: `loomc` compiles them ahead of time with the macOS Metal toolchain. On iOS the engine compiles the shader source on the device the first time a document uses it, as it already does when a document has no embedded library.

## Tests on iOS

The shared scheme `Loom-iOS` builds the iOS products and runs the suites that apply to iOS: `LoomTests` (language, compiler and runtime), `LoomGameTests`, `Loom3DPhysicsTests` and `LoomUIKitTests` (renders documents through `LoomView` in the simulator and checks the pixels). Tests of the editor and command line are in `LoomToolsTests`, which runs on macOS.

```sh
xcodebuild test -scheme Loom-iOS -destination 'platform=iOS Simulator,name=<an existing simulator>'
```

## Status

See the tables at the end of this file, updated as each part lands.
