# Loom compiler port

This standalone experimental crate is for differential testing on trusted development inputs. No application or helper links it. Trust enforcement, resource limits and bytecode compatibility are incomplete. Keep external documents in the existing isolated Swift service.

Based on [TelegramMessenger/loom-rs](https://github.com/TelegramMessenger/loom-rs/tree/3be0da5c051b1b218c969a055e43598ff28368ed) at 3be0da5c051b1b218c969a055e43598ff28368ed, MIT (see LICENSE). Includes the compiler, standard declarations, modules, feature catalog, selected front-end tests and the page types and expression evaluator needed for constant folding. There is no renderer, runtime session or third-party crate dependency. FEATURES.md is the imported catalog used by build.rs.

## Development

From rust/ run `cargo test -j 6 --release -p loom-compiler` and `cargo build -j 6 --release -p loom-compiler`. No network is required. The comparison uses an existing Swift executable and the newly built Rust executable.

```sh
python3 -B compiler/compare.py --swift /path/to/loomc-telegram --rust target/release/loom-compile --telegram /path/to/telegram --out /tmp/loom-results
```

Use a new output directory. The driver exports the expanded host profile, includes modules from the Telegram checkout, and runs both compilers over the same ordered inputs. Pass explicit source paths for a subset. Omit --telegram and use plain loomc for standalone files. Both compilers' diagnostics include the same absolute input path. A failure on both sides counts as a diagnostic comparison only. Missing output, a crash or a mismatch fails the run. The binary fixtures in tests/bytecode.rs cover successive format versions and come from the Swift CLI. The AST fixtures are historical parser cases from the import.

This checks compilation and diagnostics only. The host module resolver in the comparison runner restricts relative files to the input directory. Do not use this development executable on external input.

Add `--samples skins` to `--telegram` for one page per skin component using the corresponding host contract sample. Use `--samples mockups` for the example mockups and the mock library. Each sample set runs separately from the screens. Use a new output directory per invocation.

Use `--swift-test-literals` to compare static Loom source strings from tracked Swift tests. The driver writes each distinct input once and records its Swift file and line in `swift-test-inputs/origins.json`. Use `--telegram` to run this corpus with the host prelude and libraries. Interpolated Swift strings require the enclosing test to run.

## Source CLI preview

Build the engine-free `loomc-source` and batch compiler with `cargo build --release -j 6 -p loom-compiler` in `rust/`. Build the combined `loomc` with `cargo build --release -j 6 -p loom-cli`. It delegates source tools to `loom-tools` and looks for a sibling `loomc-runtime` for execution commands. The companion is pending the switch. Neither program is installed in the application.

Compile with a source path, `-o`, `--dump`, `--skip-modules`, `--profile`, `--prelude` and repeatable `--library`. Profile files use `profile.json`. Use `--modules` for the Telegram module directory. Compare source commands, exit status, standard streams and output files with `python3 -B compiler/transcripts.py --swift /path/to/loomc --rust target/release/loomc`.

The batch binary and loomc use the same compilation driver. Add --dump to compare.py to compare the complete Swift and Rust stdout transcripts including compiled instructions. The driver always compares stdout, stderr, status and bytes. With --dump it also reports inputs with an SVG node in the Swift document separately, including those whose first Rust error has another cause. Such differences still fail the comparison.


For standalone fixtures use a plain Swift loomc. When comparing with loomc-telegram, add `--host-modules /path/to/telegram/packages/LoomTelegram/Sources/LoomTelegram/Resources/modules` to mirror the modules registered at startup. This leaves the prelude and host libraries unloaded.

The proof binary also accepts `loom-compile OUTPUT PROFILE MODULES --document TRUST` with a trust level of `app`, `user` or `untrusted`. This compares compiler documents before Metal library embedding. The default runner includes embedding. Use the Swift compiler API as the reference for document mode. The CLI reference includes the library.

For editor and isolated compile-helper comparisons, set `LOOM_SOURCE_MAP=1` and use `--document TRUST`. This mode matches Swift’s `compileWithSourceMap` before unused expressions and actions are stripped. Each successful input also writes a `.map` file with one line per node in node-index order. The three decimal fields give the node index, inclusive UTF-16 start and exclusive UTF-16 end. The public Rust entry point is `compile_with_source_map`.

Inspection also returns `Compiled::document_functions`. Each pure function carries its expression index in this document and its parameter count. Actions identify whether they are asynchronous. Higher-order functions have a distinct entry. The batch comparison writes the ordered entries to `.functions` alongside the source ranges.

The inspection result includes the component call tree and source sites for surviving nodes. The comparison binary writes these to `.symbols` in a fixed order so the Swift and Rust records can be compared independently of dictionary iteration order.
