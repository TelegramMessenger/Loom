# Hosting

How a host embeds documents: native views over and under Loom's layers, click routing, the text menu, rendered-text find, pointer lock, hosted media that follows animations, host switches on `LoomView` and the particles engine.
Host text, native fonts, hosted glass and glass groups, several ScrollViews in one view, gradient spaces and the other host hooks are in `hosting-surfaces`. Read it when you write the Swift side of a host; a document author needs only the reference topics.

[Native views and click routing](#native-views-and-click-routing) · [Hosted media](#hosted-media) · more in `hosting-surfaces`: Host text, Glass, Other host hooks

## Native views and click routing

### aboveNatives details

`aboveNatives()` (or `aboveNatives(cond)`) draws the view and its subtree above every native view of the screen (hosted `Media`, text fields, search fields, native scroll hosts). Without it, Loom layers always draw under native views, so a bottom panel over a hosted native block is hidden.
- **How it draws.** The subtree's layers move into one extra layer-backed view that the screen keeps above its native subviews, created only while such a view is shown. Native views inside the subtree move into that view too.
  The nearest `clip()` ancestor still clips it (with its corner radius), and the view goes away when the subtree is removed or hidden (an animated removal fades it out first). Ancestors' opacity, transforms and masks don't apply to it.
- **Text fields.** Native fields inside the subtree move into the raised view with it. A sheet that holds its own fields does not need the modifier; a dialog that must cover a sheet's fields does.
- **Clicks.** Clicks over the subtree's painted parts (anything with a background, border, shadow, effect or `onTap`, and every leaf view) go to the screen; clicks anywhere else, including the subtree's transparent stacks and spacers, reach the native views below.
- **In scrolls.** Inside a `ScrollView` or `List` the modifier is ignored: scrolled content keeps drawing under natives, so put the panel outside the scroll: `ZStack(alignment: .bottom) { ScrollView { … }; SelectPanel().aboveNatives() }`.
  A host whose page scrolls natively (a view with `nativeScrolling` and responsive scrolling, or `mediaFollowsScroll`) can opt in with `LoomView.aboveNativesInScrolls = true`: then an `aboveNatives()` subtree inside one vertical `ScrollView` (not a `List`, a horizontal scroll or a scroll inside another scroll,
  which still ignore it) draws in a raised view inside that scroll's native container, above the scroll's hosted views, and scrolls with the rows: `ScrollView { ZStack(alignment: .topLeading) { Media("avatar").frame(width: 100, height: 100); EditButton().aboveNatives() } … }` keeps Loom buttons and pills over a hosted view in the same page. Clicks follow the same painted rule;
  the nearest `clip()` inside the scroll clips it, and the scroll's viewport clips it like the rows.
- **Document-order lifting over media.** When the screen opts in with `LoomView.liftsContentOverMedia` and `LoomView.mediaFollowsScroll`, document order works without the modifier inside a vertical `ScrollView`: a view declared after a hosted `Media` in the same row (a later sibling of the media or of one of its ancestors,
  below the lazy row) whose frame overlaps the media's frame draws above it, for example a time pill in `ZStack(alignment: .bottomTrailing) { Media(…); TimePill() }`. It draws in its own layer-backed view inside the scroll's media container, above the hosted views and below the host's `mediaScrollOverlay`, at content coordinates. Not lifted: content declared before the media;
  content that doesn't overlap it; siblings up to and including the last later sibling that is or holds a `Media` (only content after the last media at a level is lifted, and that media lifts it too where it overlaps); content under an ancestor in the row with `pressScale`, opacity below 1, scale, rotation or a transform (those would not apply to the lifted copy);
  rows that are a single `Media`. A lifted view moves like the hosted views (snapped, or eased over the update's animation), and its ancestors' opacity, transforms and masks don't apply to it; the nearest `clip()` ancestor inside the scroll still clips it.
  There are two planes only: a `Media` declared after lifted content still draws under it, and a `Media` inside a lifted subtree stays with the scroll's other hosted views. The environment variable `TG_LOOM_SCROLL_MEDIA_ORDER=0` turns document-order lifting off.
- **Lifted content following its row (opt-in).** Set `LoomView.liftedContentFollowsRow = true` (default `false`) alongside `liftsContentOverMedia` and `mediaFollowsScroll` so lifted content follows its row and attachments across backends:
  - **Row modifiers and animations.** Ancestors inside the row with `opacity`, `pressScale`, `scale` / `scaleX` / `scaleY`, or `offset` no longer block lifting; rotation, matrix, 3D and cube transforms still do.
  Every backend must apply the row's static and animated opacity, scale, translation, `pressScale`, structural moves, keyed-row insertion/removal fades, and inserted-block slides and fades to the lifted content in the same coordinate space and timing curve as the row. Zero-opacity lifted content takes no pointer hits, and hit testing accounts for ancestor scale and translation.
  - **Attachments.** In a scroll with hosted media, content declared after a hosted `Media` inside a run attachment (and a purely drawn attachment over hosted rows) lifts into a separate attachment plane above row media, row lifted content, and attachment hosted media, and below `mediaScrollOverlay` and explicit `aboveNatives()`.
  An attachment's lifted content follows the attachment's solved position, scroll/glide tracks, anchored pass tracks, and its own idle visibility opacity and fade animations, independent of its host row's opacity or fades, and passes hits through when hidden.
  - **Animations followed.** The lifted copy follows a row animation of opacity, a 2D scale or translation transform (basic or keyframe), `transform.scale` / `.x` / `.y`, `transform.translation.x` / `.y` and `position` / `.x` / `.y`, alone or in a group, that runs once and is removed on completion, plus `pressScale`.
  Removing such an animation from the row before it ends removes it from the lifted copy at once.
  Not followed, so the lifted copy jumps to the row's model value: an opacity animation without a start value (`byValue` only, or relying on the current value),
  a repeating or not-removed-on-completion animation other than `pressScale`, a keyframe or basic transform that rotates, skews or is 3D,
  and every animated opacity ancestor but the nearest (the others apply at their model value while the nearest animates).
  - **Defaults.** With `liftedContentFollowsRow = false`, lifting behaviour, blockers, the lifted plane's shape (one clipped layer per lifted view), attachment idle fades and the media container's stacking order (including attachment media) are unchanged, and no layer records lift animations. Each view decides for itself: opting one view in leaves every other view's layers untouched.
- **Click-through.** With `LoomView.passesThroughUnpainted` (opt-in; give the view a clear `backgroundToken`) a click over no painted and no interactive element reaches the view under the `LoomView` (the same painted rule, plus any `onTap`, `onDrag`, `onPress`, `onScroll`, `onMagnify`, `onRotate`, `onDoubleTap`, `onMenu`, drop handler, scroll or list;
  `Media` slots and spacers don't count), so a row-wide document over a native view does not take that view's clicks or context menu. Drag-and-drop destinations are not guaranteed to follow this hit test. A `ScrollView` or `List` keeps every click in its frame, so a scroll-rooted page passes nothing through.

### belowNatives details

`belowNatives()` (or `belowNatives(cond)`) is the mirror of `aboveNatives()`: the view and its subtree draw in a layer plane under every hosted native view, including natives the host sank below the document with a negative `zPosition`.
Use it for a window backdrop or material that must sit under native video views, which an ordinary first child cannot do because it draws over them.
- **How it draws.** The subtree renders into its own anchor layer inside one `LoomBelowView`, a layer-backed subview created on first use and removed when the last such view leaves. Its layer sits at `LoomView.belowPlaneZ` (-1000), under the document and under any host `zPosition` above that. A document without the modifier creates nothing.
- **Clipping and motion.** The nearest `clip()` ancestor clips it (with its corner radius), as for `aboveNatives()`. Ancestors' opacity, transforms and masks don't apply to it, and its frame follows the view's laid-out frame.
- **Clicks.** The plane never takes a click: a click over it reaches the `LoomView`, so `onTap`, hover and menus of the subtree work as usual, and natives above it keep theirs.
- **Where it is ignored.** Inside a `ScrollView`, `List`, `HList` or lazy container, and inside an `aboveNatives()` or `belowNatives()` ancestor, the view draws in place. A view with both modifiers keeps `aboveNatives()`. Hosted native views inside a `belowNatives()` subtree are not lowered: they stay in the screen's native stack above the plane.
- **Glass.** A `.glass(...)` view in the plane draws its material there, under the natives.

### hitThrough details

`hitThrough()` (or `hitThrough(cond)`) makes the view and everything under it event-less for the click routing of raised and pass-through views: a click over its painted parts reaches the native views below an `aboveNatives()` subtree, and a `passesThroughUnpainted` view lets it through (for example an edge fade drawn over a native list).
Taps, hover and menus of Loom elements are not affected: give the view no handlers.

### Text interaction overlays

In an app-trusted document, `meta textInteractionOccluder = "overlay-id"` blocks pointer text selection, links, spoilers and implicit text menus when the element with that ID comes first in pointer hit order. Use it on an overlay with its own pointer action. Explicit `.onMenu` targets keep the same pointer ordering as without the occluder.
A container whose pointer ordering must honour its children's z-index can use `meta hitTestDepthContainer`.

### Text menu

**Text menu.** Right click or Control-click on a `Text` shows the host's text menu (`LoomUIContext.textMenu`).
- **Which texts:** a text with its own `onLink` (headers, footers, linked texts) gets it anywhere in its text box. A `selectable()` text without one gets it only over a link or while it holds a selection; elsewhere its `onMenu` container's menu shows. Other texts never get it.
- **What it acts on:** with no selection in the text, the word under the pointer (the whole link over a link) is what the menu copies. A selectable text also selects and draws it. Past the end of a line the whole text is used.
- **Precedence:** a text's own `onMenu` wins over the text menu, and the text menu wins over its containers' `onMenu`.
- **Copy:** the menu's Copy and Cmd+C go through `LoomUIContext.copyText` when the host sets it.

### Rendered-text find

All find APIs run on the main thread. `LoomView.renderedTextSnapshot(maximumGlyphs:)` reads the existing renderer without performing layout. The immutable snapshot contains separate UTF-16 `segments`, a `generation`, and `omissions`; `isComplete` is false when content is not yet realized, work exceeds the glyph budget, or a rendering mode cannot be represented safely.
Do not present an incomplete snapshot as a whole-document result.

`snapshot.matches(query)` performs literal, case-insensitive search independently in each segment. Hidden ancestors, transparent runs, concealed spoilers, inline replacements, clipped-away glyphs and truncation tokens are excluded. Glyph-cluster geometry preserves ligatures, composed characters and bidirectional runs.
Scroll clipping affects `view.rects(for: match)` rather than the searchable text of an already-rendered row. Rectangles use the view's flipped coordinates and are clipped to its viewport. Custom host text, masks, rounded clipping, shader text and animated text modes can produce `unsupportedContent`; they are not approximated by searching the document's raw string.

`setFindHighlights(_:selected:color:selectedColor:)` and `clearFindHighlights()` manage an independent, viewport-limited overlay. They never alter ordinary selection or copy state. `reveal(match)` scrolls the actual match. Snapshot creation replaces the previous generation and clears its highlights.
Rendering, scrolling, text replacement, recycling, theme changes and spoiler revelation invalidate snapshots; `isCurrent(snapshot)` and result operations reject stale IDs. `onRenderedTextInvalidated` coalesces notifications onto the next main-queue turn. Rebuild the snapshot and overlays there; never cache glyph rectangles across updates.

For an app-trusted lazy vertical list, `makeTextSearch(in:query:projection:)` starts an opt-in `LoomLazyTextSearch`. Call `advance(maximumRows:)` on successive main-queue turns, or `cancel()`. Each batch stops after at most 64 rows and checks an 8 ms deadline between rows. Each row has a 2,048-element limit; a search has a 1,048,576-glyph and 16,384-result limit.
A single row is not preempted during layout. `status` distinguishes `searching`, `complete`, `incomplete`, `invalidated` and `cancelled`; only `complete` is a whole-list result.

The search projects one row at a time through the production runtime, layout and renderer, retaining only logical matches, not all rows or layouts. It does not activate sources, actions, native controls, live host libraries or row-resource bindings.
`LoomTextFindProjection` explicitly supplies read-only localization, pure-function and image lookups when needed; these callbacks must be deterministic and side-effect-free, and return nil for unsupported requests. No live host callback is inherited automatically. Resource-bound rows, unsupported controls or effects and exhausted budgets yield `incomplete`.
Nested horizontal tables and fixed-frame media slots are supported; hosted native text is not searched. Existing revealed spoiler state is copied only from a matching live text layer; recycled spoilers remain concealed.

While a lazy search is alive, only the row containing ordinary selection is protected from recycling. Cancellation, invalidation and deallocation release that protection; no historical selected rows accumulate. Hidden host views, interaction-hidden content, inactive fit alternatives and lists inside pagers are rejected rather than projected.
Logical matches survive viewport recycling, not relevant content, width, theme, row reordering or reveal-state changes. `search.reveal(match)` realizes and validates the selected row before returning a fresh rendered match. `search.renderedMatch(_:in:)` maps a logical result to a current snapshot without realizing it.
An opaque `location(of:)` can be used with a replacement search's `match(at:)` to preserve the same row, text path and UTF-16 range across a rebuild. A host should still handle failure when the text changed or disappeared.

### Menus and drags in the host

`onMenu { actions }`: runs on right click, Control-click and VoiceOver "show menu" over the view; the nearest one under the pointer wins, and Control-click never taps. While it runs, `LoomView.menuEvent` holds the triggering event, so the host can show a menu at it.

Menu pointer tracking resolves `menu.<index>` rows from the current view tree once per movement. Hover uses the row bounds, and the highlight uses the inset bounds.

For a native Return shortcut, set `LoomMenuEntry.key` with `LoomMenuNavigation.returnKeyEquivalent(key:modifiers:)`, passing the native `NSMenuItem.keyEquivalent` and modifier mask. It accepts Return (`"\r"`) and keypad Enter (`"\u{3}"`), formats the control/option/shift/command symbols in that order, and returns `nil` for other keys. Pass the same formatted string in the menu's display record.

Return and keypad Enter match either Return label with exactly the specified control/option/shift/command modifiers; Caps Lock, numeric-pad and function flags do not change the match. The first enabled, selectable item without a submenu in the active menu level wins. A matching repeated key is consumed without invoking it again.
Without a matching shortcut, unmodified Return retains selected-item activation and submenu navigation; a modified Return is consumed without activating an unrelated highlighted item. Hosts should omit hidden native items and refresh entries when native availability or shortcut metadata changes. Existing letter shortcuts are unchanged.

The host can change the drag threshold with `LoomView.dragThreshold` (opt-in, default 3): `0` starts the drag on the first moved pixel, so a 1 pt press-move-release is a drag, not a tap.

### Pointer lock and input capture

A document with `onLook` locks the pointer by itself on a click (see `onLook` in input); the host only adds what the engine can't know:
- **Notice.** Set `LoomView.inputCaptureHint` to the localized "Press Esc to exit" text. The engine shows it as a pill at the top of the view when the lock starts and fades it after 2.5 s; `showInputCaptureHint()` shows it again, for example when the host gives a game keyboard focus, and losing focus hides it. Without a text the pointer never locks, so a lock always comes with the notice.
- **Window routing.** If the window routes events before the view (a chat list's swipe-to-reply or back navigation), offer the view mouse moves, drags, scrolls, magnify, rotate and swipe while it is first responder: `routeCapturedPointer(event)` takes them while the pointer is locked.
  Without a lock, `capturesGesture(event)` says whether the document has an `onScroll`, `onSwipe`, `onMagnify` or `onRotate` under the event; latch that answer at a gesture's first event and send the gesture with `deliverCapturedGesture(event)`, which reaches only those handlers and never scrolls anything.
- **Release.** The engine releases on Esc, focus loss, key, occlusion, sheet, app and window changes, menus and modals, and when the view leaves the window or stops playback. `releasePointerLock()` and `LoomView.releaseActivePointerLock()` release it from the host; `pointerLocked` tells whether this view holds it. Only one view holds the lock at a time.

## Hosted media

### Media hosting

Content the host draws: the host's media factory (`LoomView.media`) turns the name into a native view, for example an animation or a sticker player; the name's format (schemes, suffixes) is the host's. Without a factory, or for a name the factory doesn't know, the box stays empty. The element's `.color(...)` reaches the factory, so a host can tint with it.
The name can follow state (`Media(playing ? "\(id):play" : "\(id):still")` with `.onHover { playing = hovering }`), and the factory updates the view in place. Rigid; the size comes from `.frame`. Never flattened into a row bitmap.
Inside a rounded clipping container (`.cornerRadius(r).clip()`) the view is masked to the container's rounded rect when it reaches a corner, unless the host view has its own layer mask. `.padding` insets the hosted view (and the host's measured width) from the element's frame.
A host control that returns true from `followsAncestorMotion` (default false; every other hosted view is left as it is) follows the animations that its ancestors' layers run while it is placed at the final frame: `x`/`y` and scale keyframes (with their `since:` start), a spring or eased `offset`/`scale` change (not a press scale or a swipe reveal, which have their own handling,
and not a rotation), the settle spring of a `Pager` or horizontal `ScrollView`, and, with `followsAncestorOpacity` (also default false), opacity keyframes and changes.
Loom copies them (additively, scale pivoting on the ancestor's centre) onto the view's own layer, or onto the scroll container for the scroll view's own and its ancestors' animations, when they start, so hosted content fades, slides and springs with its drawn row, with no per-frame work;
when several ancestors animate opacity at once only the innermost is followed, and a view that is moving on its own frame animation ignores the ancestors' translation and scale while it moves.
A control with `followsAncestorOpacity` also takes the static `.opacity` of itself and its ancestors (the host view's layer opacity, and the scroll container's for the scroll view and its ancestors), and, inside a scrolled container,
an `"in|out"` transition on it or an ancestor appears the view when the drawn row appears (not for rows realized by scrolling) and fades it out when the row leaves; its moves in a container stay immediate.

### Host switches and control protocols

- **Hosted media.** Hosted `Media` views take the same appear, exit and move from the nearest view at or above them with an `"in|out"` transition: with `Media(m).transition("springGrow|springShrink").animation(duration: 0.2)` the native view springs in, shrinks about its centre and fades before it is removed, and slides to its new frame.
  A media view re-created by a theme or document change doesn't animate.
- **Host switches for hosted views (opt-in).** `LoomView.nativesFollowPaintOrder` keeps the screen's own hosted views stacked in the document's paint order (keyed siblings that swap places swap their views too, without re-creating them; a new view goes under a later sibling).
  `LoomView.nativeMovesFollowCurve` moves a hosted `Media` view on the curve of its `"in|out"` owner: a spring `animation(mass:stiffness:damping:springDuration:duration:)` becomes Core Animation spring animations on the view's position and bounds; a zero duration and drag-tracking updates move it at once.
  A host that starts a flush with `LoomRuntime.animateNextFlush(_ duration:, curve:)` makes every structural move of that flush (siblings sliding to their new place, hosted `Media` views) use the given `LoomCurve` instead of the default easeOut, stretched to the longest duration requested for that flush.
- **Keyed row fades.** Give a vertical `List` an `.id` and include it in `LoomView.structuralRowFadeListIDs`. Use stable, unique keys derived from each item. During an explicitly animated flush, inserted keys fade at their final slots and deleted keys fade from sampled opacity on the old scroll-relative geometry.
  Passive `Media` views hosted in the scroll follow the exit, along with a reveal already projected on that row. The flush's authored curve drives both fades. Existing keys newly mounted in the viewport and immediate data edits have no row fade.
- **Host control protocols.** A host control that conforms to `LoomNativeMotionControl` gets every move as `move(to:curve:)` (the owner's curve, the structural easeOut, or nil for an immediate move) and lays out its own layers on it.
  A host control that conforms to `LoomHostFramedControl` (opt-in per hosted view: the screen's media factory returns such a control for the `Media` names it wants to own) keeps the frame its host gives it: Loom never sets its frame, never animates its appear, move or exit and never masks it to a rounded ancestor, so the host's own frame code and transitions stay as they are.
  Loom still creates it, updates it, stacks it (with `nativesFollowPaintOrder`) and removes it at once with its element, and calls `slotChanged(_ frame:)` with the rect its layout gives the `Media` (after `.padding`, in the `LoomView`'s coordinates, or the scroll document's inside a natively hosted `ScrollView`) when the view is created and whenever that rect changes;
  the default implementation ignores it.

### Particles engine

A particle emitter filling its frame. Arguments are those of `particles(…)`. Core Animation (CAEmitterLayer) by default, on the render server; `Particles("name.sks")` (an Xcode particle file in the host's bundle) or `engine: "spritekit"` runs SpriteKit in a hosted view that pauses when hidden, culled or occluded and is released when it leaves. Give it a `.frame`.
