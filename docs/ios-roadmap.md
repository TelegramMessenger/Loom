# iOS port

Loom builds for iOS 15 and later from the same Swift package as macOS. The minimum version follows the Telegram iOS app (`minimum_os_version` in `telegram-ios/Telegram/BUILD`).

## Products by platform

| Product | macOS | iOS |
|---|---|---|
| `LoomCore`, `LoomCompiler`, `LoomGame`, `LoomWireBytes`, `LoomModelPayload`, `LoomAudioPayload`, `LoomGLTF`, `Loom3DPhysics`, `LoomAssetWire`, `LoomPayloadTransport` | yes | yes |
| `LoomPlatform`, `LoomUI`, `Loom2D`, `Loom3D`, `LoomAudio`, `LoomNavigation` | AppKit | UIKit |
| `LoomTools`, `LoomGalleryDemos`, `LoomCommandLine`, `loomc`, the benches | yes | no: editor, gallery and command line run on the Mac |
| `LoomAssetServer`, `LoomCMSVerifierServer`, `LoomAssetClient` | yes | no: the servers run as a sandboxed XPC helper and the client talks to it over XPC, which iOS does not offer |

Build an iOS product from the command line:

```sh
swift build --target LoomUI --triple arm64-apple-ios15.0-simulator --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)"
```

## How the platform split is written

- `LoomPlatform` re-exports AppKit on macOS and UIKit on iOS, and names the types shared code uses: `LoomPlatformView`, `LoomColor`, `LoomFont`, `LoomImage`, `LoomEdgeInsets`, `LoomWindow`, `LoomResponder`, `LoomFontDescriptor`, `LoomPlatformAccessibilityElement`, `LoomPlatformAccessibilityCustomAction`, `LoomLayoutDirection` and `LoomInputEvent`. On macOS each is a typealias of the AppKit type, so the macOS API and behaviour do not change.
- On iOS, `LoomInputEvent` (`InputEvent.swift`) is a small class with the `NSEvent` members the engine reads (location, type, click count, modifier flags, key code and characters, scroll deltas and phases, magnification, rotation). `LoomView` builds one from touches, gestures and hardware key presses and feeds it to the same handlers as the Mac.
- Members that AppKit and UIKit spell differently get one shim in `Sources/LoomPlatform`, in a file named for the type (`ValueCompat.swift`, `ColorCompat.swift`, `FontCompat.swift`, `EdgeInsetsCompat.swift`, `WindowCompat.swift`, `ViewCompat.swift`, `TextFieldCompat.swift`, `AttributedStringCompat.swift`, `AccessibilityCompat.swift`). These are `package` access and compiled only on iOS, so they never reach clients. A few neutral helpers have a body on each platform and are compiled on both: `backingLayer` (`BackingLayer.swift`), `backingScale` (`BackingScale.swift`, the scale of the view's screen, or of the main screen while the view has no window), `LoomSound.beep()` (`SoundCompat.swift`) and `animateFrame` (`AnimationCompat.swift`, with a duration and timing, or with an animation per key path). On iOS `animateFrame` animates `position` and `bounds.size`, never the bounds origin, which is a scroll view's content offset.
- Code that only one platform has lives in its own file: `Foo+AppKit.swift` wrapped in `#if os(macOS)`, `Foo+UIKit.swift` wrapped in `#if os(iOS)`. Shared files keep their logic and call into those files. A few `#if` blocks remain inside shared bodies where splitting would duplicate the body: AppKit layer redraw policies in view initialisers (`AboveNatives.swift`, `BelowNatives.swift`, `LayerBackedProgress.swift`, `Reorder.swift`), Metal `.managed` buffer synchronisation and the macOS-only embedded shader library (`Shaders.swift`), the pointer-lock calls in LoomView (`pointerDown` and `pointerScrolled` in `LoomView.swift`, the lock releases in `routeGameKey` in `Focus.swift` and `setPlaybackActive` in `LoomView.swift`, and the lock release and capture-hint removal in `resignFirstResponder` in `LoomView.swift`, whose iOS branch forgets held modifier keys), the AppKit autoresizing reset of a cloned material backdrop (`LoomMaterial.configure` in `VisualEffect.swift`), the ahead-of-time shader library step in `LoomScreenBuild.compile` (`ScreenBuild.swift`), and the reduced-motion setting and its change notification in `LoomCore` (`LoomStandardLibrary.swift`, `canImport(AppKit)` / `canImport(UIKit)` branches in `reduceMotion` and the `motion.reduced` source).
- `#if` around a declaration is allowed for stored properties and protocol requirements, which an extension in a per-platform file cannot hold: stored properties in `LoomView.swift`, `LoomSplitView.swift`, `Modal.swift`, `CodeField.swift`, `LoomMagnifyView.swift`, `Navigation.swift`, `Sections.swift`, `TokenizedInput.swift`, `OpeningPress.swift`, `TabGroup.swift`, `TextSelection.swift` and `AudioEngine.swift` (LoomAudio), and the requirements `LoomViewPlugin.mouseCancelled` (`Plugins.swift`, iOS) and `LoomSplitViewDelegate.splitResizeCursor` (`LoomSplitView.swift`, macOS).
- `UIView` already has a Boolean `focused`, so on iOS the element with keyboard focus is `LoomView.focusedElement`, while macOS keeps its public `focused` and gains no second public name for it. Host code that runs on both platforms reads it per platform. For the same reason `LoomTokenizedView` reports its focus as `isInputFocused` on iOS and `isFocused` on macOS. `LoomSearchView` has no `onScroll`, `onCommand` or `textInput` on iOS: they pass an `NSEvent`, an AppKit command selector and the `NSTextView`, and remain macOS-only API. For the same reasons `LoomMagnifyView.mouseInContent` (it reads the mouse location outside the event stream) and `LoomTokenizedView.perform(command:)` (it takes an AppKit command selector) are macOS-only API.
- `LoomPlatform` is a product of its own, because hosts and plugins name `LoomInputEvent` and the other platform types in the `LoomViewPlugin` API.
- A feature that cannot exist on one platform is compiled out there and listed below, not replaced by an empty stub.
- Shader blocks: `loomc` compiles them ahead of time with the macOS Metal toolchain; `LoomShaderBuild` exists only on macOS, and `LoomScreenBuild` builds iOS documents without an embedded library. On iOS the engine compiles the shader source on the device the first time a document uses it, as it already does when a document has no embedded library.

## Tests on iOS

The shared scheme `Loom-iOS` builds every product the table above marks for iOS and runs the suites that apply to iOS: `LoomTests` (language, compiler and runtime), `LoomGameTests`, `Loom3DPhysicsTests`, `LoomGLTFTests`, `LoomAudioTests` and `LoomUIKitTests` (renders documents through `LoomView` in the simulator and checks pixels, touches, held presses, key repeat, scrolling, text fields and cancellation). Tests of the editor and command line are in `LoomToolsTests`, which runs on macOS.

```sh
xcodebuild test -scheme Loom-iOS -destination 'platform=iOS Simulator,name=<an existing simulator>'
```

## Status

Every product the table above marks for iOS builds for iOS 15, for the simulator and for devices (arm64), but the port has only been run on the iOS 27.2 simulator runtime, where the `Loom-iOS` scheme passes. No iOS 15 runtime was run: by decision, no simulator runtimes were installed.

### How documents behave on iOS

| Area | iOS |
|---|---|
| Rendering, layout, text, images, charts, shaders | Same engine and layers as macOS. Document shaders compile from source on the device, because an embedded macOS metallib does not load for iOS. Animations, shaders and particles run while their window is shown and its scene is in the foreground (active or inactive); a window without a scene counts as in the foreground. |
| Touch | A touch is the primary pointer: press, tap (`tapCount` is the click count), long press (10 pt slop), drags, sliders, segments, charts, toggles. Where a scroll could begin, the press is held for 150 ms or until the scroll is ruled out, as `UIScrollView` does; a quick tap still activates. Cancelled touches end the press without activating and end an `onDrag` without its `ended` call, so the document keeps the last dragged state; plugins get `mouseCancelled` (iOS only), which defaults to `mouseUp`. |
| Scrolling | A pan becomes scroll-wheel events with phases; on release the engine's own momentum model continues it. A touch during momentum or a glide only stops the motion. Horizontal pans over swipeable rows reveal swipe actions. |
| Pinch and rotation | Magnify and rotate events, only when the document has pinch handlers; they recognise together with scrolling. |
| Keyboard | Hardware keys become key events with the macOS virtual key codes the engine uses; Escape cancels drags and gestures. UIKit does not repeat held keys, so LoomView repeats the newest key the document handled (after 0.4 s, every 0.05 s, with `isARepeat` set) until it is released, the document passes a repeat on, or the view leaves its window or first-responder chain. Repeats carry the modifiers held when they fire, as on the Mac. |
| Text input | Single-line fields are `UITextField` (secure entry for secret fields), multiline fields a TextKit 1 `UITextView`, search and token fields UIKit views with the same layers, one-time-code fields adopt `UIKeyInput`. |
| Text selection | Double and triple tap select a word and a paragraph, a long press selects a word, and the system edit menu offers Copy unless the host provides a text menu. |
| Menus | Document menus become `UIMenu` and show through `UIEditMenuInteraction` on iOS 16 and later (horizontal on iPhone) and as an action sheet on iOS 15. UIKit menus close on every choice, so a pick the host refuses (`shouldPick`) closes the menu instead of keeping it open as on the Mac. An entry that picks with its submenu (`picksWithSubmenu`, picked by a click on the Mac) offers its own pick, under its title, as the first item of its submenu; when its loaded submenu comes back empty, the iOS 15 sheet picks the entry at once and the `UIMenu` shows a submenu with only that pick. When the loaded submenu of any other entry comes back empty, the iOS 15 sheet closes and the `UIMenu` shows the submenu with one disabled item titled `LoomMenuPresenter.emptySubmenuTitle` ("No Items" unless the host sets it), where the Mac keeps the menu open and shows no submenu. |
| Modals, navigation, sections, split view, magnifier | Overlay views in the hosting window; back swipe, section paging, split divider and zoom are driven by touch gestures. Section paging follows the finger whatever `LoomNavigationView.scrollInverted` says, as the back swipe does. A modal morph snapshot of a view outside a window renders its layers. |
| Reorder | Rows lift on a hold in both reorder modes, so lists stay scrollable. |
| Drag and drop | `UIDropInteraction`; contents are known only at drop time, so hover reports no files or text. An item is a file when it is a real file (it offers a file URL or opens in place) or has no text to give; styled text and web archives arrive as text. Dropped files are copied into a folder per drop, which lasts until the next drop on the same view has been delivered or the view is released, so `onDrop` paths stay valid for later actions, across tab switches and while the view is out of its window. |
| Time picker | A compact `UIDatePicker`; it follows the device 12/24-hour setting and has no seconds field. It takes no keyboard focus: focusing it makes the LoomView first responder, and it is not reported as a text input responder. |
| Materials and glass | Materials and the layer-only glass blur are captured from `UIVisualEffectView`; with Reduce Transparency glass is tint and border. |
| Accessibility | `UIAccessibilityElement`s with traits from roles, adjustable sliders, custom actions, activation and scroll paging; elements with children become containers. |
| Tooltips | `UIToolTipInteraction`, which shows only where the system supports pointer tooltips. |
| Audio | LoomAudio plays in the host's audio session category and restarts after configuration changes. After an interruption it restarts only when the system says playback should resume and the engine was playing, not paused for idleness; otherwise the next sound or unpause restarts it, and looping sounds and music resume with it. |
| Plugins | 2D, 3D and audio plugins receive touches as pointer events and hardware keys as key events; key-driven games need a hardware keyboard. |

### Known limits on iOS

- Documents with plugins, or with an open swipe reveal, get presses without the scroll delay, because plugins have no side-effect-free hit query.
- A drag that starts on the colour picker, the split-view handle, a zoomed magnifier or an overflowing token field is not taken by the document's scroll pan. Host-provided native views cannot opt into this yet (the `LoomDragTracking` protocol is internal), and the section paging pan and the 24 pt navigation edge swipe do not consult it.
- `LoomUIKitTests` cannot check screen-space accessibility frames: in the test host `UIAccessibility.convertToScreenCoordinates` returns its input unchanged and `accessibilityFrameInContainerSpace` reads back as zero, so the tests check frames in view space instead.
- A multiline field submits on Return from the software keyboard; a newline needs Shift- or Option-Return on a hardware keyboard, as on the Mac.
- When a modal resizes its width while host content inside it is a scrolling `UIScrollView`, the 0.2 s size animation holds the scroll position until it ends (the animation keeps the `"bounds"` key path shared with macOS).
- iOS does not report an ancestor becoming hidden, so a LoomView under a newly hidden container stops its clock and timers at the next layout; it restarts at once when the container is shown again.
- Swipe actions revealed by a touch pan still read `LoomView.revealScrollInverted`, or `LoomNavigationView.scrollInverted` when it is nil. With the default `{ true }` they follow the finger; a host that returns `false` reverses them on iOS. The same pan deltas drive document scrolling, so the reveal cannot be inverted at the pan as section paging is.
- Third-party plugins that do not implement `mouseCancelled` get `mouseUp` on a cancelled touch; the built-in 2D physics and tab group plugins cancel without committing.
- `LoomUIKitTests` drive menus, modals, navigation and back-swipe, section paging, assistant context resolution, accessibility, text selection, code, secret, search and token fields, native frame animations, the time picker, drop sessions, 2D and 3D plugins on Metal, and pinch with scrolling in the simulator. A `UITouch` cannot be constructed there, so touches enter through the same entry points the touch handlers call, and gesture recognizers are subclassed to report their state. The iOS 15 action sheet is presented and its choices are driven on the iOS 27.2 runtime; the on-screen edit menu was not shown, and no iOS 15 runtime is installed.
- On iOS 15 the Copy menu for a text selection is `UIMenuController`, which needs the LoomView to become first responder; a view with `acceptsFocus = false` shows no Copy menu there unless the host provides `textMenu`.

### macOS only

- The liquid-glass lens (`LoomLensRuntime`). It is compiled on iOS but never active there: `LoomLensRuntime.shared` is nil without `NSGlassEffectView` templates, as on older macOS, and glass uses the material blur instead.
- Pointer lock and capture hints (`onLook` never fires on iOS), cursors and cursor callbacks (`pointerCursor`), tracking areas, live resize.
- `scrollElasticity` (iOS has `scrollBounces`), window key/main-state materials, the AppKit menu window styles and top panels, child-window modal overlays (`LoomModalOverlayPresentation`), `LoomPreviewWindow`, chart preview cursors.
- Ahead-of-time shader compilation (`LoomShaderBuild`), the editor, gallery, `loomc`, benches and the XPC asset services.

## Changes that also apply to macOS

- An offline `LoomAudioEngine` (`LoomAudioEngine(offline: true)`) now starts inside the first `play` or `playMusic` that starts a player, after that voice's nodes are attached and its buffer is scheduled. Before the port it started at the beginning of the first `play` or `playMusic`, before the voice was created and attached. AVFAudio applies the start and schedule commands of a player attached to an engine that is already running asynchronously, so in manual rendering the first render of a new voice was silent whenever those commands landed late, which made `AudioEngineTests` level checks fail at random. The AVFAudio behaviour is the same on macOS, so the fix applies to both platforms. Players attached before the start render from the first frame every time. What a caller can observe:
  - After a first `play` or `playMusic` that plays at once, the engine is running and counted in `starts`, as before. `pump` and `render` still start a stopped engine themselves, without counting it in `starts`.
  - A `play` or `playMusic` while the session is paused no longer starts the engine; unpausing starts it. A `play` dropped by the voice limits no longer starts it.
  - When the engine cannot start, the voice is scheduled but its player is not told to play, where before `play()` was called on a player of a stopped engine. The same holds when a paused session is unpaused: its voices resume only if the engine starts. `play` still returns `true` in that case, as before.
  - The live engine (`LoomAudioEngine.shared`) still starts at the beginning of every `play` and `playMusic`, before the voice is created, and a `play` returns `false` when it cannot start. The unpause rule above covers it too: if its engine cannot start when a session is unpaused, the session's voices stay scheduled instead of raising, and loops and music resume at the next start that follows a reset (an interruption on iOS or a configuration change), not at an ordinary start.
  - `AudioEngineTests` checks the start at the first play, the start at the unpause and the onset in the first render on both platforms.
  - A voice added while an offline engine is already rendering can still start one render call late, for the same AVFAudio reason.
- A code field takes only decimal digits from typing and pasting (Unicode decimal digits, so `0`–`9` and, for example, Arabic-Indic digits). Before the port a paste took every character with a whole-number value, so `十` filled a cell with 10, `万` with 10000, and `一` or `²` counted as digits. A pasted string with no decimal digit is now skipped like one with no digits at all. Typing on the Mac is unchanged, because it reads key codes.
- When a modal's size animation changes the width (`Modal.animateSize`), the `bounds` animation now keeps the content layer's bounds origin; before the port it animated the origin to zero.
- An Option-click in a document scroller reads the modifiers of the click event; before the port it read the live `NSEvent.modifierFlags`.
