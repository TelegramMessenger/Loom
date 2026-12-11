# Porting Loom to iOS and Windows

`ports` holds the groundwork the macOS, iOS and Windows hosts share: the modules every platform builds on and the names they agree on. It starts from `main` and lands on `main` in slices. When it is ready, `ios-port` and `windows-port` are rebased onto it, and each keeps only the code of its own platform.

This page is the plan: scope, rules, tasks and what is still open. What iOS supports today is in `ios-port`'s `docs/ios-roadmap.md`.

## Goals

- **One engine.** Documents, the runtime, layout and the models behind scrolling, gestures, hit testing and animation are the same code on every host.
- **The Mac keeps working.** Telegram for macOS pins Loom at a commit from `main` and moves the pin forward, so whatever lands on `main` reaches the app. Nothing on `ports` changes the app's behaviour or costs it anything a frame can show, and an API change the app has to follow is listed, so moving the pin is a known edit.
- **Each port keeps only its platform.** The `+AppKit`, `+UIKit` and `+Windows` files in `LoomUI`, and what talks to WinRT in `LoomUIWindows`.
- **Small steps.** Every task can be reviewed on its own and lands on `main` before much depends on it.

## Layering

The two ports work at different layers, so they stack. `ios-port` keeps Core Animation, Core Text and Core Graphics, which iOS has, and abstracts AppKit against UIKit. `windows-port` builds the same `LoomUI` over Loom's own layers, text and views from `LoomUICore` and `LoomPlatform`, and `LoomUIWindows` shows those layers through Windows' compositor.

| Module | Builds on | Holds | macOS | iOS | Windows |
|---|---|---|---|---|---|
| `LoomSIMD`, `LoomGeometry` | simd and Core Graphics on Apple, their own types elsewhere | Vectors, points, sizes, rects, transforms | yes | yes | yes |
| `LoomCore`, `LoomCompiler` | Foundation, `LoomSIMD`, `LoomGeometry` | Documents, runtime, layout, the compiler | yes | yes | yes |
| `LoomUICore` | `LoomCore`; on Apple also `LoomPlatform` and Core Text | The models every host shares: scroll velocity, momentum and rubber band, glide plans, paging, frame pacing, transforms, hit testing, gesture state, presented values, overrides and the screen resolver; themes and text layout; layers, animations, paths and colours for hosts without Core Animation | yes | yes | yes |
| `LoomPlatform` | AppKit or UIKit on Apple, `LoomUICore` on Windows | The names shared code uses: `LoomPlatformView`, `LoomColor`, `LoomFont`, `LoomImage`, `LoomInputEvent`, ... On Windows these are Loom's own classes, with a view tree over Loom's layers | AppKit | UIKit | yes, on `windows-port` |
| `LoomUI` | `LoomUICore`, `LoomPlatform`; on Apple also Core Animation and Core Text | The renderer and `LoomView` | AppKit | UIKit | yes, on `windows-port` |
| `LoomUIWindows` | `LoomUICore` | Loom's layers on Windows' compositor, and the window that hosts them | no | no | yes, on `windows-port` |

A model goes into `LoomUICore` when more than one host needs it and it can be written without AppKit, UIKit or Core Animation. Anything that touches those, or WinRT, stays in its host. Text is the exception: its Core Text half sits in `LoomUICore` inside `#if canImport(CoreText)`, taking fonts and colours from `LoomPlatform`, because the layout above it is the same on every host. A host without Core Text supplies `LoomFont`, `LoomTextLine`, `LoomTextShaper` and `LoomStyledText` itself. `LoomUI` re-exports `LoomUICore`, so `import LoomUI` keeps seeing every type that moves there under the same name.

## Rules for every commit

- **Builds and passes on the Mac.** `swift build` with no warnings. `LoomTests`, `LoomUICoreTests` and `LoomUITests` fail nowhere `main` does not fail at the same point.
- **Public API breaks are allowed when they buy something.** Loom is still evolving fast, and keeping old forms alive is not a goal of its own. A break is deliberate and loud: it is listed under [API changes](#api-changes) with what a caller changes, and it fails to compile rather than changing what runs. A protocol requirement whose old implementations would keep compiling but stop being called is never acceptable. `swift package diagnose-api-breaking-changes origin/main` reports nothing that is not listed there or a type moved into `LoomUICore`. Because the digester cannot see through a re-export, a small client package that imports `LoomUI` without `@testable` and names each moved type has to build against `ports` and against `main`.
- **No behaviour change on the Mac,** unless it is listed under [Behaviour changes](#behaviour-changes) and both ports agree.
- **Cost.** `loombench` in Release, instructions per event, against `main`, for whatever the commit moves: wheel, hit testing, presses, text. Sharing code may cost a handler a few hundred instructions; it may not cost anything a whole-frame bench (a list scrolled by the wheel, a screen opened or updated) or a profile of the app can see. Results go under [Cost](#cost).
- **Portable modules build off Apple.** Off macOS the package keeps only the portable modules and a `LoomTests` without `LoomTools`. Every commit that touches them builds with no warnings and passes `LoomTests` on Windows: `swift build --build-tests -Xlinker /STACK:8388608`, then `swift test --skip-build`. A test that needs `LoomTools` or AppKit sits inside `#if canImport(AppKit)`.
- **No platform code.** No `#if os(Windows)` branch, no UIKit file, nothing only one port calls. The exceptions are the package manifest's platform blocks and `LoomPlatform`, which names each type for AppKit and for UIKit and keeps the UIKit shims those names need.
- The repository's rules hold as everywhere: no unsafe code, no comments in code, linear history, every commit builds.

## Names

Shared names take a `Loom` prefix, as `LoomPlatform`'s do. Two ports must never declare the same name.

| Name | What it is | Where |
|---|---|---|
| `LoomPlatformView`, `LoomColor`, `LoomFont`, `LoomFontDescriptor`, `LoomImage`, `LoomEdgeInsets`, `LoomWindow`, `LoomResponder`, `LoomLayoutDirection`, `LoomInputEvent`, the accessibility types | The AppKit or UIKit type | `LoomPlatform` |
| `LoomCoreColor`, `LoomCoreImage`, `LoomPath`, `LoomGradient`, `LoomGraphicsContext`, ... | Loom's own stand-ins for the Core Graphics types where Apple's are missing | `LoomUICore` |
| `LoomCoreLayer`, `LoomCoreShapeLayer`, `LoomCoreGradientLayer`, `LoomAnimation`, `LoomTransaction`, ... | Layers and animations with Core Animation's rules, for hosts without Core Animation | `LoomUICore` |
| `LoomCALayer`, `LoomCAAnimation`, `LoomCATransaction`, `LoomCGColor`, `LoomCGPath`, `LoomCGContext`, ... | The Core Animation or Core Graphics type on Apple, Loom's stand-in elsewhere. Shared code that has to build off Apple names these; geometry keeps `LoomGeometry`'s own names, `CGAffineTransform` and `CATransform3D` | `LoomUICore` |
| `LoomTextFont` | The font metrics text layout reads, over `LoomFont` | `LoomUICore` |
| `LoomCursor`, `LoomInputPhase` | Cursor shapes; input phases | `LoomUICore` |

**Input.** `LoomInputEvent` is the event the Apple host passes around: `NSEvent` on the Mac, an `NSEvent`-shaped class on iOS. `LoomUICore` takes plain values (points, deltas, phases), so the Windows host feeds the same models without it. `LoomInputPhase`'s bits are `NSEvent.Phase`'s (began `0x1` to mayBegin `0x20`), which the iOS phase also uses, so `LoomUI` converts by raw value. `windows-port`'s own event types (`LoomScrollEvent`, `LoomPointerEvent`, `LoomKeyEvent`) are dropped, and with them the change of the plugins' key handlers from `NSEvent`.

## Tasks

In landing order. **On `ports`** means committed and checked there; **built** means checked on another branch; **todo** means not started.

| # | Task | From | Status |
|---|---|---|---|
| 1 | Fixes that stand alone: the chart tick value, the theme image test provider's lock | `windows-port` | On `ports` |
| 2 | Portable base: SHA-256 and HMAC in `LoomCore`; `LoomSIMD`; `LoomGeometry`; `LoomCore`, `LoomCompiler` and `LoomTiledImport` without Darwin | `windows-port` | On `ports` |
| 3 | A Windows package block for the portable modules and their tests, so the rule above is checked | `windows-port` | On `ports` |
| 4a | `LoomPlatform` as `ios-port` has it; `LoomUI`, `LoomNavigation`, `Loom2D`, `Loom3D` and `LoomAudio` import it in place of AppKit and name colours, fonts, images and insets through it, wherever `ios-port` has the same line | `ios-port` | On `ports` |
| 4b | The `+AppKit` halves of `ios-port`'s split files, the shared halves they pair with, and `LoomInputEvent` in place of `NSEvent` | `ios-port` | On `ports` |
| 5 | `LoomUICore` and its first models: scroll models, overrides and the screen resolver; frame pacer, glide plan and paging; transforms, hit testing and gesture state; presented values; Core Text behind Loom's text types; the wheel bench | `windows-port` | On `ports` |
| 6 | `ios-port`'s portable scroll logic into `LoomUICore`: `TouchScrollDriver`, `TouchScrollPhysics`, `LoomMotionTrack`, `ScrollPhysicsProfile` and their tests. `LoomGlidePlan`'s touch flight and its two tests stay on `ios-port` | `ios-port` | On `ports` |
| 7 | Core Animation and Core Graphics names for hosts without them: `windows-port`'s `Platform*` aliases as `LoomCALayer`, `LoomCGColor` and so on, in `LoomUICore`. `LoomUI` keeps naming Core Animation | `windows-port` | On `ports` |
| 8 | Loom's own types behind those names, and text in `LoomUICore` | `windows-port` | On `ports` |

### What task 4b took

`ports` took 4b from `ios-port` without its iOS work, in three steps:

- **The split.** Every declaration `ios-port` keeps in a `+AppKit` file moved there with `main`'s text, 60 pairs in `LoomUI`, `LoomNavigation`, `Loom2D`, `Loom3D` and `LoomAudio`. Conformances to AppKit protocols moved with them, and about 120 private members the other half now reaches became internal.
- **The hooks.** Where `ios-port`'s shared half calls a hook that its `+AppKit` half implements, and the hook does what `main` wrote in line, the shared half calls the hook too: about 60 of them, from window focus and visibility to haptics, automation keys and display links.
- **`LoomInputEvent`.** 65 lines that name `NSEvent` in a shared half, where `ios-port`'s same line names `LoomInputEvent`.

Left on `ios-port`, because each brings behaviour the Mac does not have yet or rewrites code `main` has since changed: `LoomView`'s `pointerDown(with:)`, its field helpers (`makeField`, `reshapeField`, `applyFieldAttributes`) and key hooks, the accessibility collection cache and `LoomAccessibilityRole`, `LoomFrameClock`'s fixed and pager rates, the item-list insets in swipe actions, `LoomTokenizedView`'s initializer, the `windowWillChange(to:)` hooks of navigation, sections and pointer lock, `LoomGlass.fill`, the material template helpers, tooltip regions, the colour and font shims in `ColorHex` and `SystemCompat`, the media scroll container's document overrides, the modal container's `configureView(shadow:)`, the audio engine's restart, and `LoomDisplayOptions`, `ScrollGestureArbitration` and `ScrollWindow`. About 20 lines in shared halves still name `NSEvent`; each belongs to one of those.

## API changes

Each entry names the task, the declaration and what a caller writes instead.

- **Task 4a.** `LoomSearchView.Style.init`'s `font:` is declared as `LoomFont`. On the Mac that is `NSFont`, so callers change nothing; the digester reports it as a type change because it compares spellings.
- **Task 5.** None a caller sees. Twenty types moved from `LoomUI` into `LoomUICore`, from `LoomCompilation`, `LoomFile` and `LoomUserPrelude` to the override, frame-sample and screen-resolver types. `LoomUI` re-exports `LoomUICore`, so a client that imports only `LoomUI` names all twenty unchanged; that client builds against `ports` and against `main`.
- **Task 4b.** None. The members it widened became internal, not public, and `LoomInputEvent` is `NSEvent` on the Mac. The digester's one report, `MTLDevice` gaining `NSObjectProtocol`, comes from the SDK's Metal header, not from Loom.
- **Task 6.** Additions only. `LoomMotionTrack`, `LoomScrollInputKind` and `LoomScrollPhysicsProfile` are public in `LoomUICore`, as they are in `LoomUI` on `ios-port`, and `LoomUI` re-exports them. `LoomCurve` gains `initialVelocity` and `init(kind:duration:delay:initialVelocity:)`; the old initializer sets it to 0, where every curve reads as before. Nothing on the Mac uses them yet.
- **Task 7.** Additions only: 29 `LoomCA*` and 16 `LoomCG*` type names, each an alias for the Apple type it names, with `LoomCATransitionKey`, `LoomCGColorSpaceCreateDeviceRGB()`, `LoomCGColorSpaceCreateDeviceGray()` and `LoomCACurrentMediaTime()`.
- **Task 8.** Nothing a caller changes. `LoomTheme`, `LoomWallpaperMode`, `LoomMarkdown`, `LoomHostTextDecoration` and `TextKey` moved from `LoomUI` into `LoomUICore`, with `CGColor.loomSRGB`, and `LoomUI` re-exports them; `LoomTheme.hostTextContentFilter` stays in `LoomUI` as an extension. `LoomImageSource` now refines the new `LoomImageSizing`, which takes over `handles(_:)` and `imageSize(_:scale:)`: a class that conforms to `LoomImageSource` conforms as before, and `imageSize` keeps its default. A client that imports only `LoomUI`, names all of these and conforms to `LoomImageSource` builds against `ports` and against `main`. Additions: `HostTextIdentity` as an open class, `ColorRef.isLiteral`, `CATransform3D`'s members in `LoomGeometry`, and Loom's layers, animations, colours, paths and images, which are there on Apple too but which `LoomUI` does not use.

`windows-port` against `main` (`swift package diagnose-api-breaking-changes`): 67 breaks, besides the `MTLDevice` line the SDK always gives. Each is reported twice, hence the 136 in its summary. None needs work from callers.

- **Key events (tasks 4b and 8).** `LoomViewPlugin.keyDown(_:event:)` and `keyUp(_:event:)` take `LoomKeyEvent`, and so do `LoomPhysicsPlugin`'s and `LoomScenePlugin`'s. On the Mac the `NSEvent` signatures stay as requirements: the view calls them when a key has an `NSEvent`, and their defaults pass a `LoomKeyEvent` on, so a plugin that implements either signature gets its keys and a caller may pass either event. The macOS app's two plugins implement neither. 4b brings `LoomInputEvent` for the same job, so the two are settled together.
- **Moved to `LoomUICore` (tasks 5 and 8).** `LoomCompilation`, `LoomFrameRateMode`, `LoomFrameSample`, `LoomHostTextDecoration`, `LoomLiveRevisions`, `LoomServedSource`, `LoomSourceCatalog`, `LoomTextMerge`, `LoomOverrideReconciler`, `LoomOverrideBase`, `LoomOverrideVersioning`, `LoomOverrideRecord`, `LoomOverrideSignature`, `LoomOverrideError`, `LoomOverrideSigner`, `LoomOverrideCompileCache`, `LoomFile`, `LoomScreenOrigin`, `LoomModules`, `LoomScreenResolver`, `TextKey`, `LoomMarkdown`, `LoomWallpaperMode`, `LoomUserPrelude`, `LoomTheme` with all its members, and `CGColor.loomSRGB(red:green:blue:alpha:)`. All stay public and `LoomUI` re-exports `LoomUICore`, so `import LoomUI` still finds them. The digester reports them removed from `LoomUI`.
- **`LoomImageSource` (task 5).** `handles(_:)` and `imageSize(_:scale:)` moved to `LoomImageSizing`, which `LoomImageSource` now inherits and which is also class-only. Conformers change nothing.
- **Names for the same types (task 7).** `LoomView.init`'s `frame:` is `CGRect` (`NSRect` is `CGRect`); `LoomModalMorph.open` and `close` take `controlCorners:` as `LoomCACornerMask` (`CACornerMask`); `LoomSearchView.Style.init`'s `font:`, `LoomTokenizedView.Style.init`'s `font:` and `inputFont:`, and `LoomTokenizedView.height(titles:width:font:)` take `LoomFont` (`NSFont`). The digester compares spellings; callers change nothing.

- **`LoomUI` on Windows (`windows-port`).** Nothing a caller on Apple changes. `LoomView.pointerCursor` and `scrollElasticity` name their AppKit types through the new aliases `LoomPlatformCursor` and `LoomScrollElasticity`, and accessibility code names `LoomAccessibilityRole`. On Windows `LoomUI` leaves out the modal, the colour picker and the split view. `LoomSearchView` there leaves out `textInput` and `onCommand`, and `LoomTokenizedView` leaves out `perform(command:)`, as these name AppKit types; token tooltips do not show yet. `LoomMenuPresenter` there has one window per open level, leaves out the top panel, `announceAccessibility`, `keepOpenOnNextMouseUp` and the panel's shape and shadow API, draws `.glass` and `.blur` as opaque, and shortcut labels read `Ctrl+Shift+Enter`. In a code or time field, Tab goes on to the next control and the arrow keys move between the cells; on the Mac, Tab moves between them. Screen readers get the same elements through UI Automation; an element's custom actions are buttons inside it, and `PlatformAccessibilitySettings.isScreenReaderRunning` is read-only.

## Behaviour changes

- **Presented values (task 5).** A presented value comes from Loom's animation model, so an animation not yet committed reads as its start value. `presentation()` gave the committed state, or nil outside a window. One `ScrollToTests` case asserted the old reading. On iOS a scroll catch stops at the presented value by default (`catchStop: .presented`), so this touches touch scrolling too. Both ports take it: every host runs one model, and the Mac's tests check the one Windows and iOS ship.

## Cost

Task 5 as built on `main`, `loombench` in Release on a Mac mini, instructions per event, best of three:

| Bench | `main` | Task 5 | Change |
|---|---:|---:|---|
| Wheel, list | 522,171 | 523,160 | noise |
| Wheel, handler | 21,517 | 22,362 | +3.9% |
| Hit testing, settings, per move | 88,680 | 90,076 | +1.6% |
| Hit testing, chat, per hit | 5,594 | 5,805 | +3.7% |

Accepted. The handler's cost is the scroll decision running in `LoomUICore` and handing back what to deliver: about 0.2 µs per wheel event, where a frame at 120 Hz is 8,300 µs, and scrolling a whole list measures the same as `main`. The hit tester lost a closure-specialized copy of its walk when it moved, about 200 instructions per hit. Getting these back would mean keeping the scroll decision in each host, which is the duplication `LoomUICore` exists to remove. The benches stay, so a cost that does reach a frame shows up. The wheel pager bench is left out: without a window it skips work a windowed `main` does, so it does not compare.

Task 8 against task 7, the same way:

| Bench | Task 7 | Task 8 | Change |
|---|---:|---:|---|
| Wheel, list | 561,504 | 560,365 | noise |
| Wheel, handler | 22,936 | 22,950 | noise |
| Hit testing, chat, per move | 17,783 | 17,789 | noise |
| Creating a view, 2,405 nodes | 1,232,000 | 1,237,000 | +0.4% |
| First population of a list, average of 12 | 5,990,000 | 6,150,000 | +2.7% |

Text layout and themes are now in another module, which the compiler optimizes across less. Its effect on a list's first population is about 0.04 ms. A presented value read during an animation costs 1,000 to 5,000 instructions more for the same reason.

## Landing

- Until a slice lands, `ports` is rebased onto `main`, never merged. After it lands, `ports` is rebased and drops it.
- Slices go to `main` as pull requests in task order.
- When `ports` is ready, `ios-port` and `windows-port` are rebased onto it. A commit that `ports` took in a changed form is dropped from the port rather than resolved as a conflict.

## Open questions

1. Does this page go to `main`, or leave with the branch?
