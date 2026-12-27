# Loom shader programs

This crate handles the portable shader IR. LoomCore uses it through the [shader bridge](../bridge/SHADER.md). Its only dependency is the workspace strings crate for canonical key comparisons. Swift keeps the language front end, document values, texture lookup and renderer scheduling.

`Program::from_value` reads the version 1 record at `meta.shaders[name].program`. `Program::value` produces that record in sorted key order. A compiler embedding it must intern the strings and shapes together with the rest of the document. There is no separate shader file format.

`Program::encode` and `Program::decode` isolate one such value for comparison. They use the document string table, shape table and shaped value bytes with initially empty tables. They omit the document magic, document version and other document fields. The reader uses the default document limits. Use `decode_bundled` for the bundled value depth. Directly constructed programs must pass the same structural and semantic checks before use.

Run from this directory with a release Swift toolchain and Python 3.10 or newer.

```sh
cargo test --release
cargo fmt --check
cargo clippy --all-targets -- -D warnings
python3 -B compare.py ../../.build/loom-shader-check
```

The comparison builds LoomCompiler with testing enabled and extracts the old Swift shader sources from 4def79d1f1058af0f3d139b44c582764a3a59552. That commit must be available in the clone. The same driver runs against those sources and against the current Swift API through the bridge. It copies the Swift test generators into the build directory to collect the inputs of parameterized tests. It also asks the Swift shader compiler to compile declarations found in tests and documentation. Only successful compilations have a stored program. The driver compares canonical bytes, the work estimate and the full error text, including offsets. It exercises the original seeded mutations, truncations, every replacement byte at each offset of small programs and random damage to larger ones.

## Evaluating a program

`Machine::<8>::new(&program)` checks the IR, charges the same logical register and call-depth limits as Swift, then resolves operands and reuses dead temporary storage. Each live component occupies one array of lanes. Make one machine per worker and reuse it. `set` and `set_argument` update uniforms. The first run after a change evaluates the uniform part of the program. `set_lanes` supplies per-point inputs. `run_with` returns channel-major values for the active bits in its mask. `row` fills a slice of RGBA pixels and masks the last block. A sampler receives the image, UV and optional LOD. `run` uses a zero sampler.

The caller still applies the page work budget using `Program::work` and `Machine::cost`. The fragment evaluator handles one block at a time. The host owns texture decoding, color conversion, caching and parallel scheduling. `Quad::unpack` reads one complete 20-float instance. `Coverage` preflights a group of placements and restores the placer. `Placement::draw` blends into a dense slice or a sparse `PlacedLayer`.

`Program::metal_source(name)` and `Program::wgsl_source()` emit complete strings. Metal names use the identifier check from `LoomShaderCode`. Expressions that duplicate operands can grow exponentially. Both emitters stop at 16 MiB per module with `shader source is too large`.

## Comparing with Swift

The driver checks machine cost, sampler calls and the raw bits of every active output component. It repeats the four Swift points in reverse order in the high Rust lanes. Programs over one million work units run for one round. The other corpus programs run for twelve rounds. Operation probes use four random rounds and a grid of special values. Dense and sparse placement checks include the visit order, tile allocations and coverage decisions. Both GPU strings are compared in full.

The Swift generator also makes in-memory programs with nonfinite literals. Both decoders reject their stored bytes. For a separate typed comparison the test harness transports these literals as finite placeholders, restores them in the Rust example, and requires the original bytes back before comparing execution and source text. The document decoder always performs the finite check. Only the typed compiler path accepts nonfinite literals. NaN payloads are ignored when comparing two NaNs.

For an existing SwiftPM host build with testing enabled, pass `--tool-products` and the release directory containing `Modules-tool` to `compare.py`. Use `--no-build` to rerun existing drivers. The benchmark uses the same output directory as the comparison.

```sh
python3 -B benchmark.py ../../.build/loom-shader-check --repeats 9
python3 -B benchmark.py ../../.build/loom-shader-check --bridge --repeats 9
```

With `--bridge` the benchmark alternates separate Swift processes for the original and current implementations at three frame sizes. Both write RGBA pixels and then sum all component bits. The current implementation fills the frame in a single call.

The benchmark verifies one checksum over all component bits in each timed batch. After one warmup batch it measures nine batches. Each sample contains 1,500 decodes, one large frame or a group of 4 to 16 small frames to reduce scheduler clock quantization. The first two time columns give median thread CPU time on Linux and elapsed time elsewhere. Decode times are microseconds per program including validation. Frame times are milliseconds. The remaining columns show the speed ratio, elapsed medians, register bytes and Linux peak process RSS in KiB. RSS includes the whole runtime and comparison executable. A zero RSS means that the process counters were unavailable.
