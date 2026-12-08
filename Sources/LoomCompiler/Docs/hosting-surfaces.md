# Hosting surfaces

The rest of the host guide after `hosting`: host text layouts and native fonts, hosted glass and glass groups, several ScrollViews in one view, elastic tab selection, gradient spaces and row thumbnails. Read it when you write the Swift side of a host.

[Host text](#host-text) · [Glass](#glass) · [Other host hooks](#other-host-hooks)

## Host text

### Host text layouts

**Host text.** With app trust supplied to the text system, a single span record can name a pre-shaped layout, for example `Text(spans: [["text": "Fallback", "host": "chat/message", "gen": 42]])`. Supply the final glyph origins with the pen offset, focus offset, the 4-point upward shift for big emoji, cutout shifts, and RTL quote shifts already included.
Register with `LoomHostText.shared.register` using the palette of the LoomView that draws the text (`loomView.theme.identity`). Always push `gen` with the host span record. Use the generation returned by `register` so Loom processes the push even when every other field is identical.
If `LoomHostTextLayout.init` returns `nil`, for example after an edit adds custom emoji, register a layout with `supported: false` and push its `gen`, or unregister the id and push a span without `host`. Leaving the old registration in place keeps its generation on screen.
On a palette switch, re-register every host id for the new palette before assigning the theme, with no layout pass between registration and theme assignment. Missing, unsupported or evicted registrations, layouts for a different palette, and trust below `.app` use the span's fallback text.

### Native fonts

A host can register exact AppKit fonts for named text styles through `LoomTheme.nativeFonts`. A matching style at its registered size uses the native font and standard-resolution smoothing. Other styles and sizes keep regular Loom font resolution.

## Glass

### Hosted glass

- **Hosted glass.** When the host sets `LoomUIContext.makeGlass`, the glass is the host's native glass view: its layer sits first in the view's own layer, so the children draw above it and the view's clip, mask, opacity, transform, scrolling and animations carry it, while the view stays a subview of the LoomView hidden from hit testing (real window, key state and appearance).
  The native view decides the glass modes (for example liquid glass, a blur fallback, a solid fill). Without a glass factory (for example in tests) the glass is cloned Core Animation layers of an `NSGlassEffectView` (or a 20 pt backdrop blur before macOS 26). It is stored as a `backdrop` record.

### glassGroup rules

`glassGroup(spacing: 0)` hosts the `.glass` views under the view in one shared glass container (the host's `LoomUIContext.makeGlassGroup`, for example an `NSGlassEffectContainerView` with liquid glass): one backdrop pass for all of them instead of one per glass, as Apple recommends for many glass shapes,
and the members' effect views sit in the container instead of a host view each. Hosts without `LoomUIContext.makeGlassGroup` ignore groups.
- The container's layer is first in the view's own layer, so every member draws below everything inside the view.
- A member joins only when it is not `clip:`, not masked, not `interactive`, and has no hidden, faded, transformed (beyond translation), clipping, masked or animating layer between it and the group.
- `spacing: 0` keeps the look of separate glass: shapes never blend. A member that overlaps an earlier one (closer than 0.5) goes to a second container above the first (up to three), so glass drawn over other glass (a price pill on a glass card) stays above it, and a member under earlier content of the group stays standalone.
- A `pressScale` on an ancestor springs the pooled glass about the pressed view's centre over 0.3 s while its frame stays put.

`glassGroup(spacing: 5)` is the blending mode for any positive spacing. Nearby shapes blend and overlapping shapes can merge into one. Eligible descendants share one container above the group's own hosted glass and paint layers and below its children. The nearest enclosing group owns the membership. Loom visits a nested group's children separately.
The shared container stacks members in document order, in Liquid Glass and in the blur fallback, so order overlapping members in the document the way they should stack.
- A member declares `glass`. A member and each intervening element must be free of clipping (including clipping corner shapes and glass `clip: true`), masks (including `mask: group` and `maskContent`), shaders, opacity below 1, opacity or transform keyframes, scale, rotation, matrix transforms, anchors and cube transforms. Layout translation with offsets is allowed.
  Interactive glass can join the group. Glass descendants of an interactive member stay standalone and follow their ancestor's press. An intervening non-interactive glass ancestor is allowed when it is also a member of the same group.
- Declared backgrounds (including clear), gradients, shimmer, wallpaper, non-glass backdrops or materials, blur, blend modes, borders, dashed strokes, shadows, hover or press backgrounds, rasterization, particles, replication, paths, raised routing and physics exclude an element and its descendants. Background, blur and shadow opacity keyframes also exclude them.
  Scrolls, lists and pagers also exclude them. Rect, circle, divider, image and SVG elements block their descendants. A document with an active transform composer uses standalone glass for positive-spacing groups.
- Transient animations, press feedback, and theme refresh preserve blending membership. A press leaves placement unchanged. Both kinds of group apply ancestor `pressScale` to the member's glass as a transform.
  Retiring and exiting members leave the container immediately even if their content animates out, unless the member's glass says `fadesOut: true`: then it stays in the container, out of membership, placement and presses, fades with its exit (`transition("|fade/0.2")`, the view's own fade, or the update's animation) and leaves when the fade ends.
  A render during a spacing-zero press can still move a member back to standalone glass under the spacing-zero animation eligibility rules.
- Coincident native shapes with ambiguous layer matches keep local control feedback and skip the pooled glass transform. A shape that joins mid-press starts unpressed. An appearance replacement replays the held press when the new ghost resolves to a native layer.
  Placement while held retains the current press transform until the next press event, which uses the held frame and anchor if a delayed placement is pending.
- Placement in blending groups uses group coordinates aligned to whole device pixels. A joining member starts at the displayed position and bounds and follows an active geometry animation on the member or an ancestor below the group. Joining ignores running transform animations. Later geometry changes follow a newly started position or bounds curve, including its delay.
  An animated `.offset` translation goes through `renderMotion` and places the glass immediately at the model frame. An interrupted placement restarts at the displayed glass frame. Structural row motion, additive residuals, and non-unit layer or animation speeds use immediate placement.
  When multiple eligible geometry curves run together, the placement uses the one with the latest end time.
- A placement that follows a Core Animation spring uses the cubic Bézier (0.5, 1.133, 1, 1) over the spring response `2π·sqrt(mass/stiffness)`. Non-merging mode always uses 0.22 s ease-out for animated placements.
- A host can press a member's glass directly with `LoomView.pressGlass(id:transform:motion:)`, so child controls keep their own press feedback.

### Several ScrollViews in one view

`firstScroll()`, `scrollPosition()`, `setScrollPosition(_:)` and `setScrollInsets(top:bottom:)` act on the first vertical ScrollView in document order. A document with several (the tabs of a `Pager`, a list and a side panel) gives each an `.id` and reaches it by that id.
- `scrollElement(id:)` finds the vertical ScrollView with that id (nil when there is none); the answer is cached until the document adds or removes a ScrollView. `scroll(id:toOffset:animated:)` moves it; `scroll(_:toOffset:animated:)` takes the element.
- `scrollPosition(of:)` and `scrollPosition(id:)` read the first visible row key and its offset; `setScrollPosition(_:in:)` and `setScrollPosition(_:inScrollWithID:)` hold it for that ScrollView only, so rows merged above one list keep its place while another list holds its own. The hold ends when that ScrollView is scrolled by the user or by `scroll(…)`.
- `.contentInsets(top:bottom:)` and `.scrollerInsets(top:bottom:)` on a ScrollView inset it from the document (the `lists` topic); a ScrollView with its own `.contentInsets` ignores `setScrollInsets`, which still applies to the first ScrollView without them.
- From a scroll observer, call `view.performAfterScrollUpdate { … }` to publish inset state and call `updateNow()` in the same turn. The closure runs after the outer scroll or layout pass and its observer delivery. Outside a pass it runs immediately. Update the inset and any scroll anchor together in the closure.
- `scroll(_:toOffset:positionAnimation:completion:)` commits the settled model offset and asks for a caller-authored Core Animation track. The factory receives the initial additive position correction in points. Return a basic, spring, or keyframe animation of CGPoint values starting at `(0, correction)` and ending at zero.
  Content, hosted views, sticky rows and the scroll indicator use the same clock. Read `visualScrollOffset(of:)` for the presented offset. The track survives layout and scroll anchor changes. Completion reports `true` on arrival and `false` on cancellation. `cancelScrollAnimation(in:)` catches the presented position within the current scroll bounds.
- For a disjoint keyed-list window replacement, call `replaceScrollWindow(in:list:toOffset:direction:positionAnimation:update:completion:)` outside a layout or scroll observer. Pass the realized keyed loop and put the data mutation in `update` without requesting an animated flush. Loom retains the outgoing mounted rows and their hosted views until the track ends.
  Backward travel places the outgoing leading edge at the trailing edge of the rows mounted at the destination. Speculative realization for that list resumes after the track ends. For an overlapping update, hold the shared key with `setScrollPosition` and use the regular programmatic scroll.
- `addScrollObserver` and `addLiveScrollObserver` report every ScrollView; compare `element.style.id` to pick yours.
- Use `glidePlan(of:)` to read a complete release trajectory with a stable ID, absolute offsets and times on its content layer’s clock. A coordinate shift republishes the remaining plan with a new ID. A brake reports a one-sample plan at the caught offset. Set `reportsGlidePlansOnly = true` to receive `onGlidePath` callbacks for release, retarget and brake.
  In that mode, use the live-scroll observer for natural completion. Both platforms default to reporting render-server track changes. `glidePath(of:)` reads the current track, including its lookahead extensions.
- `nativesFollowAncestorScale = true` makes hosted natives follow a static `.scale` of an ancestor (a pinch that scales a page): a native, or the media container of a ScrollView, is placed at its unscaled frame and gets a layer transform equal to the scale about the ancestor's anchor, so its pixels scale instead of its frame.
  A scale of a view between a native and its ScrollView is not followed. Off by default.

## Other host hooks

### Elastic tab selection

A host that installs `LoomTabGroup` can opt an individual document into elastic selection with `meta tabGroupElasticSelection = true`, alongside its existing `tabGroup` and `tabGroupState` metadata. It is off when omitted or false; it does not change other tab groups or segments.

The named group stretches with the pointer only while its state has `reorder: false` and Reduce Motion is off. Press and release use the glass lift springs. Dragging follows both axes, including movement below the selection threshold and beyond the first or last tab.
The lifted selection lens adds one-third of the container's translation in each axis, compensated for its scale; tab slots and selection targets do not move in layout coordinates.

Release and animated cancellation spring back. Nonanimated cancellation, selection replacement, item or size changes, hiding, detachment and accessibility display changes reset immediately. Reordering-enabled groups keep their existing behavior, including quick selection drags.
This option uses the group's existing layer and works with native or fallback selection lenses; it does not require `glass(interactive: true)`.

### Gradient spaces

`gradient(space:"name", samples: 8)` fills the element with a vertical gradient whose colours the host gives in its own coordinates.
`LoomView.setGradientSpace("name", offset:, color:)` registers a function from a y in the host's space to a colour, and the element's `samples` colours (2 to 64) are that function at `offset + top + height * i / (samples - 1)`, where `top` is the element's top in the LoomView, evenly spaced from top to bottom.
`setGradientSpaceOffset("name", offset)` moves the space (call it on every scroll step of a host table) and resamples only the bound gradients, without a document update or render; a render resamples the gradients whose element moved or resized, and `removeGradientSpace("name")` clears them. Without a registered space the element is clear.
The view keeps the function, so capture the host weakly. Scrolls inside the document do not resample.

### Row thumbnails

- `mask("row")` marks a row container. While a coloured `mask("thumb")` icon is inside it, the element renders as one masked group over the nearest ancestor background, 1 pt deeper than its frame, and the icon is a 16-bit bitmap in the window's colour space, so Core Animation dithers it like a native row thumbnail.
  In an sRGB window nothing is dithered, so the icon stays 8-bit and the row is not grouped; otherwise it costs nothing.
- A `LoomImageSource` image gets the same treatment when the source returns true from `drawsRowThumbInWindowSpace(name)` (default false), so a host source delivers plain images and the engine converts them; the conversion follows window colour-space changes.
