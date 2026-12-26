# Runtime proof v1

From the checkout on macOS, build one tool at a time.

```sh
LOOM_PORTABLE=1 LOOM_RUNTIME_PROOF=1 CLANG_MODULE_CACHE_PATH="$PWD/../out/clang" swift build -j 6 -c release --disable-sandbox --scratch-path ../out/swift --cache-path ../out/cache --config-path ../out/config --security-path ../out/security -Xswiftc -num-threads -Xswiftc 1 --product loom-runtime-record
CARGO_TARGET_DIR=../out/rust cargo build --release -j 6 --manifest-path rust/Cargo.toml -p loom-runtime-proof
python3 rust/runtime-proof/corpus.py smoke
```

The executable is development-only. The corpus driver runs two independent processes. Pass `--candidate /path/to/rust-recorder` to substitute an executable backed by loom-runtime. Each engine takes `record BUNDLE` and writes only the transcript to stdout. Diagnostics go to stderr and failures return nonzero. Compare individual bundles with `loom-runtime-proof REFERENCE CANDIDATE BUNDLE...`.

## Replay inputs

`loom-runtime-record prepare PAGE BUNDLE` accepts a source page with its sibling files or a binary. Use a fresh output directory. Binary inputs retain their original bytes. The bundle contains page.loomb, optional page.mock.json or page.mock.loom, page.libraries.json and page.test.loom, script.json, the decimal expected step count in steps, and the original path in name. LOOM_PROOF_PROFILE selects a host profile directory including optional modules. Use UTC and the C locale.

Read script.json in array order. Version 1 has a functions array of document function symbols for fixture expressions and a scripts array. Each script opens a fresh page with its named scenario. Use scenario dimensions, then document metadata, then 400 × 700 points. Use one pixel per point for paint. Measure UTF-16 units in 8 × 16 cells, wrapping at the integral column count (minimum one), splitting LF and respecting line limits. Images measure 16 × 16. Use the scenario theme and writing direction. The clock starts at zero, with wall epoch 1700000000. LoomMockSession supplies the recorded libraries, pending replies, timers and await timeouts.

Record open after immediate deliveries, then every step. Indices are zero-based. `mock` executes scenario.actions[index], `update` sets scenario.update, `fixture` executes step index in the original test block named by source (including setup in the indexing). `handle` sends source with args null parameters. `scrollIfPresent` moves the first visible scrollable by 240 points. `frame` advances 1000/60 ms and updates motion and layout. `idle` updates without advancing time. Tests run after scenarios with fresh state. The fixture parser evaluates each assertion. A failed fixture assertion adds an assertion row after that step and a diagnostic on stderr. Replay continues so subsequent states can be compared. The corpus command reports assertion failures separately and returns a failure status for them. Other execution errors end the recording.

## Transcript

Each UTF-8 row has four fields separated by ASCII TAB and ends with LF. The fields are decimal step (starting at 0 across the whole bundle), element path or section, property, and payload. Compare bytes in order. The last row of each script repeats the last step with fields `- complete t` separated by tabs. Exit status, completion and step count must all agree.

* Values use n for null, t/f for booleans, i followed by a signed decimal integer, d followed by 16 lowercase hex digits of the binary64 bit pattern, and s followed by RFC 4648 padded base64 of the original UTF-8. b denotes base64 bytes. Lists are comma-separated in square brackets without spaces. Records are r followed by a list of key/value pairs sorted by key UTF-8 bytes. p prefixes the span run value list. A dash means absent.
* Step name and time in seconds come first, followed by state in slot order (encoded name as property), then all elements in child preorder. @0 is root, .N appends the child index. Each element gives kind, id, key, node, local frame (x,y,width,height), scroll (x,y,content width,height) and hidden flag.
* display.N is the back-to-front, depth-stable paint sequence starting at 0. A layer carries kind, absolute frame, clip and opacity. Each portable FlatDrawing operation carries its tag and operands in FlatOp order. Colors are sRGB RGBA. Text carries rect, color, text, spans, measured width and height, four insets and alignment. Vector carries rect, encoded bytes, current color and tint. Paint properties supply transform (x,y,scale,scaleX,scaleY,rotation), content and control inputs. This is a logical display list before device compositing.
* access properties form the logical LoomAccessibilityReader tree in reading order with explicit parent paths, role, label, value, number, on, help and enabled. A dash denotes the root parent.
* call and event rows have separate per-step indices and contain name, arguments and the selected mock answer or pure result. Only new entries appear. A scripted async answer includes its delay and replies.

## Corpus and Release measurements

Run the following from the checkout after the Swift build. The decoder is the existing example in the runtime crate. Its six fields check slot, function, expression, action and node counts and the root index against model.tsv. Full step comparison requires an executable implementing the record protocol.

    CARGO_TARGET_DIR=../out/rust cargo build --release -j 6 --manifest-path rust/Cargo.toml -p loom-runtime --example decode --example proof-session
    python3 -B rust/runtime-proof/corpus.py all --telegram /path/to/prland --rust-decoder ../out/rust/release/examples/decode --rust-session ../out/rust/release/examples/proof-session
    python3 -B rust/runtime-proof/bench.py

Results go to ../out/proof. The corpus includes Telegram modules, English localization, tests and mocks, gallery sources and their modules, runtime fuzz samples and seeded layout benchmark pages. Paths identify source and binary inputs independently. results.jsonl records each page and bundle, preparation or playback error, observed parity, failed assertions and optional Rust decoder result.

The proof host assigns consecutive timer-handle suffixes starting at 1 within each script. Unmocked theme.key yields 1 for light and 2 for dark. Unmocked time.media returns the script clock in seconds. Generated layout benchmark dimensions are capped at the test host's 2,048-point limit. paint.scenePixels contains the current portable 3D raster bytes. Host windows, native resources and device compositor output are outside this projection.

The benchmark uses five fresh processes per page. bench BUNDLE returns four tab-separated fields per step (index, operation, elapsed nanoseconds, current whole-process resident bytes). Timings exclude transcript formatting. The list workload uses the seeded 3,000-chat benchmark and changes the connection string once. The game bundle uses the g3d-lighting gallery scene with orbiting point lights and shadows. The frame step synchronizes the portable scene, advances its clock and draws the next frame. Replay the same bundles with bench.py --prepared --recorder PATH.

## Comparing Rust session state

The advance operation carries the absolute script time in seconds as binary64. This includes frame steps and explicit fixture advances. Rust passes that time to Event::Clock.

`loom-runtime-record core BUNDLE | proof-session BUNDLE` replays resolved fixture inputs in the Rust crate. Swift sends one frame after each script step. Rust decodes the original page.loomb, opens a fresh Session per script and compares every named slot with the expected state. Open uses scenario overrides. Set and handler inputs go through Session::step. Idle and observation steps use an empty event batch. Unsupported events and state differences invalidate that script until its next open. results.jsonl records the first affected step and property or operation. The corpus reports state matches separately from full transcript matches and exits nonzero for gaps in either comparison.

Each frame begins with its little-endian UInt32 payload size, followed by three values in order: operation string, arguments and expected state record. One byte selects the value type: 0 null, 1 false, 2 true, 3 signed Int64, 4 binary64, 5 UTF-8 string, 6 list, 7 record, 8 span run list. Numbers are little-endian. Strings, lists and records carry a UInt32 byte, element or pair count respectively. Records contain alternating string keys and values sorted by UTF-8 key bytes. The argument to open or set is a record. A handler receives a list beginning with its name. The Swift reference supplies only the inputs to Rust operations. Expected state is read for comparison after Rust executes the operation.
