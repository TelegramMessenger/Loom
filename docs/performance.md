# Performance

Loom is built so that the work an update, a scroll event or a theme switch does is proportional to what changed, not to the size of the screen, and so that nothing runs while a screen is at rest: no timers, display links or polling unless an animation, a physics world or a playing medium needs them.

## Debug signposts

Capture the `Loom` category with Instruments or the unified log. The subsystem defaults to `Loom`. A debug host can call `LoomView.setSignpostSubsystem` before recording to use its own subsystem. Passing `nil` restores the default. The API and instrumentation compile only in `DEBUG` builds. On macOS the intervals require macOS 10.14 or later.

| Interval | Counts |
|---|---|
| `Loom.init` | Construction time, including an initial update when the initializer requests one. The owner pairs a document name with a per-view ID. The same ID appears on `Loom.update` when tracing started before construction. |
| `Loom.update`, `Loom.update.scroll`, `Loom.update.prefetch` | Live elements and rows realized during the pass at interval end |
| `Loom.update.diff` | Old and new list sizes at start, then the sizes of the two unmatched ranges |
| `Loom.update.diff.hinted`, `Loom.update.diff.apply` | Supplied range and emitted operations for a hinted snapshot, or operation count for a batch apply |
| `Loom.update.build`, `Loom.update.layout`, `Loom.update.render` | Elements created and rows reevaluated, measurements and boundaries, or live and newly created layers at interval end |
| `Loom.update.native` | Mounted native controls and calls to their content update method at interval end |
| `Loom.lazy.realize` and `Loom.lazy.realize.glide` | Rows actually realized during a viewport or glide pass |
| `Loom.a11y` | Published Loom accessibility nodes and visited elements |
| `Loom.image` and its related intervals | Images per delivery batch, subscribers per delivery and queued work |
| `Loom.glide.plan` and its related intervals | Samples built for release, retarget, exported plans and keyframe tracks |
| `Loom.commit` | Main-thread work between the first and last before-waiting observers after Loom changes layers. Includes Core Animation's implicit commit and other work in that observer band. The interval ends before the run loop sleeps. |

Intervals can nest. Use their union when attributing time to a main-thread turn.

The owner name uses `meta signpostOwner = "Screen name"` when set, then the document's `title`, then its root element's constant `.id`. An unnamed document still has a per-view ID. Use a static name that can appear in performance captures.

## Reactivity and updates

- **Fine-grained dependencies.** Each expression records the state slots it reads. A change re-evaluates only the dependent properties, and a property whose new value equals the old one is dropped. Paint-only changes skip layout. A dependency set stores the words for slots above the first 64 only from its first non-empty word, so checks, unions and memory skip the empty words below it.
- **Field-level dependencies through calls and lets.** A record slot read as `s.field` depends on that top-level field only. An expression that passes a slot to a function (or calls one that does) is marked `refinable` when the document is linked; the first time a record change with known keys reaches it, a stack-flow pass over its bytecode (`LoomReadFlow`) follows every slot to the instruction that consumes it, and `LoomArgumentReads` gives each called function the fields each parameter reads, through nested calls, recursion (a fixed point) and lambdas. Anything else (a builtin, a comparison, a ternary that returns the record, a `let` alias inside a function, a backward jump) counts as the whole record. The result is cached per runtime, so decoding and expressions that never pass a slot cost nothing extra. When a view `let` rebinds, its subtree re-evaluates only the expressions that read the changed locals, and a `let` holding a record passes on its changed top-level keys, checked against a per-expression summary of the locals it reads (cached on first use). On a farm-shaped document (60 plots, a HUD, a 40-row window; `ReactivityTests`, Release) a selection change costs 80 evaluations and 33 µs instead of 148 and 88 µs; when the record goes through `let`s, 83 and 63 µs instead of 220 and 109 µs; with hand-written copies that drop the UI fields, 81 and 25 µs instead of 83 and 34 µs.
- **Paint only what changed.** `opacity` and transform changes (`scale`, `rotation`, `offsetX`, `offsetY`) set only that layer property instead of repainting the layer. An element whose frame moved is repositioned, not repainted, and a layerless container passes a reposition to its children only when it moved itself, so a change inside a stack does not revisit its untouched siblings. Inherited font and colour changes reach text descendants only when the container's font or `foreground` value actually changed.
- **Relayout boundaries.** A changed element inside a `VStack` row is re-measured under its old proposal first; when its size is unchanged it is re-placed in its old frame and the row's siblings are not visited. Texts, fixed-size elements and `ZStack`s of intrinsic children reuse their measured size for proposals that cannot change it, so a ticking label or badge in a long list re-places only itself.
- **Shrinking a row.** When the children of an `HStack` do not fit, they shrink in `priority(n)` order: the pass sorts them once and counts the lower-priority siblings left by binary search, so it costs O(n log n) in the number of children for any mix of priorities.
- **Eager grid rows.** `Grid` measures each cell and keeps one maximum height per row. Placement uses that height for every cell in the row.
- **Scroll and size bindings.** `ScrollView(offset: $y)` and `.geometry($g)` write their slot only when the value changes, in the same update as the scroll or the layout; when the new value changes the layout, the view lays out again in that update (at most twice). After a layout, a `.geometry` value that flips back to its previous value within 0.25 s is not written again, so a layout that depends on its own size settles. Views without these bindings cost nothing.
- **Selector index.** An expression like `selected == i` is indexed by the row's value. Changing `selected` touches two rows, not every row.
- **Row scopes.** Each `for` row and each `let` owns one scope holding its locals. Every element under it shares that scope, so a changed item is written once per row, and a keyed reconcile updates rows in place.
- **Hot expressions.** Expressions that run often are fused into a faster form after they have run a few times, and numeric expressions run over unboxed values. The fused form lives only in memory; the binary format does not change.
- **String slices.** `substring` walks to the requested grapheme boundaries and copies the selected text. Short previews avoid traversing the rest of the string.
- **Shared static styles.** A node's leading constant modifiers (`Rect().fill(.surface).frame(width: 40, height: 40).cornerRadius(20)`, a stack's `spacing` and `padding`) are applied once into a shared style the second time the node is instantiated; later instances copy it and apply only the props after that prefix. The prefix stops at the first expression, binding or action, so source order is always respected. The shared style keeps colour tokens, so a theme switch recolours it like any other style. Writing constant modifiers before dynamic ones lets more of a repeated row share its style.

### Native controls and accessibility

Set `LoomView.updatesNativeControlOnlyWhenChanged` to select native controls whose `update(_:theme:animated:)` uses the element's own style and layout size, the theme or feedback sent through the factory's `changed` callback. Set `nativeControlContentKey` to return the specific inputs or revision that drive a selected control. A nil key compares the element's full style by value. Keys are compared by value on each pass, so freshly built equal records compare equal. Selected controls update on mount, content or layout size changes, theme changes and pending feedback. Position changes still place the view and update its mirrors, clipping and playback. Controls that need every callback can use the default cadence. The regression fixtures exercise zero redundant callbacks across eight scroll samples that reposition existing controls.

With `mediaFollowsScroll` enabled and `updatesNativeContentOnScroll` disabled, set `incrementallyUpdatesScrollHostedNatives` to visit only the selected media leaves whose rendered geometry or style changed, along with mounts and removals. The scroll container moves the clean views together. This path assumes the selector and key depend on the element. If a key also reads host state, call `invalidateNativeControlContent(for:)` when that input changes. The regular pass handles mixed hosting and transitions that need to reproject native views. In a 55-control fixture, steady scrolling reads zero keys, two content changes read two keys, and the regular pass reads all 55.

Repeated accessibility queries use one tree collection per view per main run-loop turn. A scroll or update, a native-view replacement or a change to the VoiceOver filtering state refreshes it when needed. Native hit testing reuses the tree and receives the same hosted-view registrations. Accessibility frames and actions are read live. A view using a dynamic host row-proxy policy collects on demand, so changes to the host's selection remain visible immediately. In the nested-group fixture, 36 queries without a mutation use one tree collection.

## Documents

The lexer classifies ASCII identifier characters by byte value. Other graphemes use Unicode letter and number checks, and token locations retain their UTF-16 offsets and grapheme columns.

Document-only compilation skips the source map. The compiler records view ranges and maps nodes to source when the editor or another caller uses `compileWithSourceMap`.

The parser tracks function and handler names in separate sets while reading declarations. It keeps declarations in source order for code generation and reports duplicates at the original validation point.

A compiled document is small (a typical settings screen is about 2 KB) and decodes in microseconds. The decoded form is compact as well: runs of consecutive child indices are stored as a range, identical property lists are shared across the document, and ASCII string tables skip re-validation. Decoding is bounded and validated; see [security.md](security.md).

When at least eight property lists repeat in a document of 256 nodes or more, the decoder starts reusing recently validated property lists up to 128 bytes long. A hit compares the whole encoded list and charges its constant values to the document budget.

JSON decoding converts plain integers from their scanned digits. Decimal and exponent tokens use the existing exact-integer and floating-point conversion, including numbers outside the native integer range.

Type checking a fully populated record literal validates each supplied field once. For a partial literal it finds the first absent required field in lexical order.

The compiler follows direct wrapper calls from known pure functions. Each wrapper is considered once before bytecode generation.

After the compiler emits a theme warning, repeated component expansions reuse the diagnostic decision for the same source location and token. Distinct tokens and source locations still produce their own warnings.

Building the documentation search index reuses the stem of recurring ASCII words across its sections. The temporary cache holds up to 4,096 words of at most 64 bytes and is released after each index build.

A document finds its tooltip nodes (`.tooltip` and `.help`) the first time a `LoomView` shows it and keeps them with the document, so a screen created again from the same document does not walk its nodes; changing `nodes` or `root`, or loading a new document, finds them again. `loombench create <sections> <views>` measures `LoomView` creation.

The editor reuses its local-time formatter when appending timestamped events to the Events tab.

Rendered text search reuses the clipped glyph rectangles for each match when checking its visibility and building its highlight path.

Rendered text snapshots check single-unit UTF-16 clusters directly for object replacement markers and use the Unicode range search for longer clusters.

Reloading a live view reuses prepared graphics paths, gradients and clips for SVG drawings with identical vector data.

## Lazy lists

A `List`, `List(.horizontal)` or `LazyGrid` instantiates rows only near the viewport and releases far rows.

- Unrealised rows use the height of the first measured row (or the host's `rowHeightHint`), corrected when they are realised. A correction recomputes offsets from that row on in one vectorised pass, never a walk over every row.
- An update that inserts, deletes, moves or changes items costs the size of the edit, not of the list: old and new items are compared from both ends, only the edited range is keyed, and the offsets after it shift with one vectorised add.
- Republishing a list in which most items are the same values costs nothing per unchanged row: realised rows with an unchanged item are not evaluated, measured or redrawn, even when the list is derived in the document (`let shown = filter(rows, …)`), and a change of a value from outside the row only re-evaluates the expressions that read it. `loombench rows 400 20 let-heavy` measures the first population and a 1-of-400 change.
- When rows above the viewport get their real height, the scroll offset moves by the same amount in the same pass, so visible rows never jump. [list-stability.md](list-stability.md) has the full stability rules.
- A scroll event costs what enters or leaves the viewport: stale rows are found from the realised index span, only rows whose subtree changed are measured and placed, and the containers above the scroll view are not repainted.

### Prefetch and release

Rows and their layers are built between frames, when the run loop is idle, so a scroll event usually only moves a layer.

| Setting | Default | Meaning |
|---|---|---|
| `lazyMargin` | 1.5 viewports | how far ahead rows are realised; a document sets it with `meta lazyMargin = <viewports>` |
| `lazyGridMargin` | as `lazyMargin` | the same for `LazyGrid`, `meta lazyGridMargin = <viewports>` |
| `lazyRefill` | 1 viewport | an idle pass is requested when fewer realised rows than this are left ahead |
| `lazyKeep` | 4 viewports (grids 1.5) | rows beyond this are released |
| `prefetchSlice` | 1 ms | the most one idle pass spends realising rows before it yields to the run loop |

Layers are created a fixed distance beyond the viewport and a scroll event asks for an idle pass only when the created rows ahead run low, so prefetch runs in batches, not after every event. Rows leaving the keep range are detached by the next idle pass, not by the scroll event. An idle pass renders only when it realised a row in the rendered range, released a row that still had layers, or moved a scroll anchor.

Set `LoomView.allowsCoveredListInLayoutOverlay` to allow the same layer-only move for a covered lazy list inside a layout-only `ZStack` on either platform. The list and its hosted-media mirror move together. A visible or fading sibling, an active reveal, a geometry binding, or uncovered rows still use the regular scroll pass. The opt-in is consulted during scroll updates. Initial rendering uses the same path while the overlay is visible. The setting defaults to `false`. In the macOS regression fixture with a warmed 400 pt viewport, the covered scroll step goes from one renderer pass to zero. A visible or fading skeleton still takes one pass.

Set `LoomView.budgetsLazyListPrefetch` to select individual lists. Selected lists share one speculative prefetch pass per frame in the view. The first visible fill leaves speculative work until after the main run loop wakes. A round yields to a pending update, which the normal update or scroll path processes. The pass starts at most two row realizations or evictions and stops starting rows once 4 ms have elapsed. Each row operation runs to completion. The viewport and one neighboring row at each edge stay synchronous, including the visible range of an active motion. Covered scrolling uses the same row range. The ordinary prefetch policy applies to other lists.

Set `LoomView.prefetchDefersDuringMotion = true` to move speculative scroll-window prefetch to idle wakes. Every backend must keep the viewport, glide look-ahead and required attachment hosts synchronous. A speculative round yields in a turn where the view applies a scroll frame and retries on the next wake. It applies and commits its changes within a wake without a scroll step, during motion or after it stops. All lists in the view share the existing budget of two row realizations or evictions per round, with a 4 ms cutoff for starting more work. The setting applies on macOS and iOS, works independently of `budgetsLazyListPrefetch`, and defaults to `false`.

The frame-batching fixture realizes two speculative rows in the frame with the default setting. With deferral enabled it realizes zero in the frame and two on an idle wake. The opt-in caps ordinary prefetch at two row operations per round, so the margin can fill more slowly. Measure scroll-frame time and margin fill before enabling it. If idle fill becomes a bottleneck, consider allowing back-to-back rounds while no motion is pending.

Set `LoomView.prefetchesBudgetedLazyListsAfterLayout` to select budgeted lists that should prefetch an unfilled margin after a full layout. Increasing `lazyMargin` after the first fill also queues work for these lists. The main queue schedules its own wake after the fill turn and spaces rounds one frame apart. The same budget applies until the margin is filled up to the keep range. Touch, pointer press and scroll input stop the idle rounds, and normal scroll refill remains available. The callback defaults to `nil`. Hosts can also queue a coalesced request on the main thread with `LoomView.resumeScrollWindowPrefetch()`.

In the no-scroll regression fixture with `lazyRefill = 0`, restoring a zero first-fill margin previously queued zero rounds. The opt-in now realizes the remaining 15 rows in eight main-queue rounds with a fixed test clock. Zero rounds run in the fill turn.

Set `LoomView.lazyRowRecyclingKind` to return a stable kind for a list and its raw row item. When a projected row scrolls out, Loom can retain the compatible Core Animation hierarchy and rebind it to the next realization of that kind in the same loop. Layer slots match the compiled node, row position and layer class. Loom rebuilds the logical row and keeps the normal lifetimes for its key, accessibility elements, resources and native views. The renderer bounds the pool and returns unmatched layers to its general pool.

### One Core Animation commit per scroll frame

Every top-level `CATransaction` on the main thread is a separate commit to the render server. While a view's scroll frame clock runs, Loom queues bitmap deliveries (text, flattened rows, images) and by default batches ordinary prefetch passes into the next frame. It applies that work before the scroll step in the frame's transaction, so nothing new wakes the main thread for that work. With no scroll clock running, deliveries apply at once. The `prefetchDefersDuringMotion` opt-in adds idle wakes and commits each deferred round in its own transaction.

- Host image sources (`LoomImageSource`) that deliver after `loadImage` has returned join the same frame automatically. An image delivered inside `loadImage` (a cached one) applies at once.
- Host code that changes layers from its own signals while a list scrolls should call `LoomView.performOnScrollFrame(_:)`. It runs the closure at once when no scroll clock runs, inside a frame or off the main thread; otherwise it queues it for the next frame, in order.
- Core Animation retains every layer a transaction changes until its commit ends; freeing the last reference there forces a second commit. Engine and host code that removes layers while a list scrolls should pool them or keep them alive past the commit. Row bitmaps replaced during scroll frames are released off the main thread for the same reason.
- A bitmap that lands mid-frame shows one frame later. Inside a frame, `presentation()` reports the previous commit for layers the frame has already changed.

### Layers and drawing

- **Static layer tree.** A scroll step moves the scroll layer; rows are created ahead by idle passes and detached in batches, so most frames attach and detach nothing.
- **Row flattening.** A list row with no live controls (toggle, slider, text field, spinner) or animations is drawn on a background queue into one bitmap. A visible row that changes keeps its old bitmap until the new one is ready, and a recycled layer drops its bitmap so it never shows another row's content.
- **Parallel synchronous drawing.** Bitmaps that must be in the current frame (first frame, theme switch, rows reached by a fast fling) are collected during the render walk and drawn concurrently before the transaction commits; equal text is drawn once.
- **Layer economy.** Pure layout containers create no layers, layers are pooled, and culling works on row index windows with hysteresis. In a non-lazy `ScrollView`, culling also reaches down through plain stack and grid containers.
- **Hosted playback.** Hosted players (`LoomHostedLayer.playsMedia`) and native controls that conform to `LoomNativePlaybackControl` start when they enter the viewport and stop shortly after they leave it. With `pacesHostedStartsWhileScrolling`, a view paces starts while it scrolls: a player starts only after it has been visible briefly, a few start per pass, and nothing new starts when the scroll would carry the cell out again before its first frame. The static first frame is shown from the start.

## Text

- `replace` can normalize a printable ASCII delimiter in long ASCII text with a checked byte pass. It checks the final UTF-8 length before allocating the output.
- `split` scans CRLF separators through the input’s UTF-8 bytes and converts each resulting field once. Bare CR and LF characters stay inside the field.
- CoreText layouts are cached per string, font and width (4,000 boxes, least recently used out). A single-line fast path skips the typesetter. A box laid out at width W serves every width from its used width up to W, since greedy line breaking is monotonic. Colour comes from the context, so a colour change does not relayout.
- The text of upcoming list rows is evaluated and shaped on a background queue before the rows are realised, at infinite width and at the widths each text template wrapped at before, so scrolling a list of wrapped text shapes nothing on the main thread.
- When a layout has many texts that need new layouts (opening a screen, a large state change), they are shaped concurrently before layout. The result equals a serial layout.
- Text is rasterised in batches on a background queue, and equal strings share one bitmap.

## Theme switches

A theme switch with the same fonts runs one colour pass over the layers that resolved a colour token: no new context, layout, text shaping or render walk. Shaped text keeps its lines and redraws its runs in the new colours. A font change takes the full path. See [architecture.md](architecture.md#context-theme-and-strings).

## Memory

Caches that hold memory while values keep changing are bounded and are emptied by `LoomCaches.purge()` and by memory pressure:

| Cache | Limit |
|---|---|
| Text layouts (`TextSystem`, per string, font and width) | 4,000 boxes |
| Text bitmaps (`TextRasterizer`) | 4,000 images, 32 MB |
| Glyph ink (`LoomGlyphInk`) | 256 slots per font, 64 fonts, then cleared |
| Learned wrap widths | 3 per text node |
| Images (`LoomImagePipeline`) | 4,096 images, 64 MB; partial stages 1,024, 16 MB |
| `ImageLayer` tinted images | 512, 16 MB |
| Vector rasters | 512, 32 MB |
| Drawn boxes, flattened drawings, progress paints, toggle knobs | 256 / 2 MB, 256 / 2 MB, 256 / 4 MB, 32 / 1 MB |

Purging also drops the shared spinner frame sets and wallpaper stills and transitions. Layers that are already displaying an image keep it until their contents change.

A `LoomView` that opts in with `imageReleaseDelay` (`nil` by default, from `LoomView.defaultImageReleaseDelay`, so nothing is dropped unless a screen asks) and has been out of its window, or hidden with an ancestor, for that many seconds drops the images its source delivered (`LoomImageSource`) and keeps a 24-pixel copy of each distinct bitmap, made off the main thread. Layers showing the same bitmap share that copy. One timer runs per hidden view and showing the view again cancels it; a visible view never drops. On return, before the first frame, each image is asked for again: an image the source delivers inside `loadImage` (its cache) is back at once, otherwise the source's `thumbnailImage(_:size:scale:)`, or the 24-pixel copy, is shown and the full image cross-fades in when it arrives. An image loaded while the view is hidden is dropped again after the same delay. Flattened rows keep their bitmaps.

A `Text` that shows a new string on every update fills the text caches up to their limits and stays there; it does not grow without bound. An animated `counter()` holds its leaving digits until their fade ends.

## Rules and pitfalls

- Write constant modifiers before dynamic ones in repeated rows, so the constant prefix is shared.
- Keep list rows static where you can: live controls, running animations and watched images keep a row from being flattened into one bitmap.
- A `Text` that produces a new string on every update in many rows fills the text caches; format to the precision the user sees.
- Larger `lazyMargin` or `lazyKeep` values trade memory for fewer realisations while scrolling.
- From host code, change layers during scrolling only through `LoomView.performOnScrollFrame(_:)`, and pool layers you remove.
- Measure Release builds with a run loop, not Debug builds or tight loops over `handle`.

## Measuring

- `loomc profile <screen> [--scenario name]` measures synchronous opening, an update and fixed scroll steps with the main-thread instruction counter. The editor's **Profile → Measure preview** gives the same report at the preview size ([tools/cli.md](tools/cli.md), [tools/editor.md](tools/editor.md)).
- `loombench` renders the same scene in Loom and in SwiftUI, static and animated, and reports frames, CPU, GPU, wakeups and footprint. `loombench hit` measures hit testing and `loombench parity` compares the two renderings pixel by pixel. `loom2dbench`, `loom3dphysbench` and `loomaudiobench` measure the plugins ([loom2d.md](loom2d.md), [loom3d-physics.md](loom3d-physics.md), [audio.md](audio.md)).
- Measure Release builds, prefer instruction counts to wall time, and alternate runs of the base and the changed binary.
- A bench or test that calls `LoomView.handle` in a loop without a run loop lets work the app would run on the next main-queue turn pile up (bitmap deliveries, Core Animation's releases of old backing stores). That is not a leak; drain the main queue between updates (`CFRunLoopRunInMode(.defaultMode, 0, true)`). Background rasterisation uses `DispatchQueue.concurrentPerform`, whose per-thread continuation caches look like growth for the first few thousand updates and then stay flat.
