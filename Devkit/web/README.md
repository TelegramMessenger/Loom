# Loom in the browser

A Loom host for web pages, in plain JavaScript: no WebAssembly build of Loom, no bundler, no dependencies.

- `src` is a port of Loom's Swift: `core` (LoomCore), `compiler` (LoomCompiler), `coreanimation`, `geometry`,
  `game`, `tiled`, and `desktop` (the LoomDesktop driver). Screens are compiled in the browser from `.loom` source.
- `web/host.js` implements `loom_host.h` with Canvas 2D, following the GPUI host (`Devkit/gpui`). `web/text.js`
  measures and draws text, `web/media` plays pictures, video and sound with the browser's decoders.
- `src/engine.js` gives the page the same entry points LoomDesktop gives a native window.

## Run

```
scripts/assets.sh          # packs the demo, the fixtures and the compiler docs into web/build/app.bin
python3 scripts/serve.py   # then open http://127.0.0.1:8765/web/index.html
```

`?screen=demo/glass.loom` opens one screen, `?screen=media-demo/media.loom` the media demo (`test/media`).
The Telegram screens of `Devkit/desktop/fixtures` need the private assets: run `Devkit/desktop/sync-fixtures.py`
first, as for LoomDesktop, and `assets.sh` includes them.

## Checks

The port is checked against the Swift it ports:

- **Compiler**: `scripts/reference.sh` compiles every `.loom` of the demo, `Tests/Fixtures` and, with the assets,
  the desktop fixtures with the Swift compiler (`LoomPack`). `node test/compile.mjs` compiles them again in JS
  and compares the encoded documents byte for byte, and the compile errors line for line.
- **Driver**: `scripts/build-native.sh` builds `LoomTraceNative`, LoomDesktop's Swift with every `loom_host.h`
  function answered by `web/host.js` over a pipe. `node test/trace.mjs native <screen> [steps]` and
  `node test/trace.mjs js <screen> [steps]` print every `loom_*` call each engine makes for the same input
  (`frame`, `click:x,y`, `move:x,y`, `scroll:x,y,dx,dy`, `key:name`, `type:text`, `wait:seconds`); the two
  outputs must match.
- **Media**: `node --test test/media.mjs` covers the containers, frame timing and Ogg packets.

## Porting rules

One JS module per Swift file, with the same base name, and every Swift name kept. `symbols.json` maps each
top-level Swift name to the file that declares it, and lists the files that extend it.

- Overloads are named by their argument labels: `eval(_:slots:)` is `eval$_$slots`.
- Structs are classes with `clone()` and `equals()`. They are cloned wherever Swift copies one and then changes it.
- Enums without payloads are frozen instances. Enums with payloads are `{ $: 'case', ...payload }`.
- Loom integers are exact within ±(2^53 − 1), the same rule as the Swift engine. Arithmetic that leaves that
  range gives a double. 64-bit hashes and random generators use `src/core/u64.js` and give Swift's bits.
- Extensions are attached in each module's `install()`, which `src/*/index.js` runs after loading every module.

## Differences from the Swift

- Not ported: the kernel tier (`Kernel`, `KernelLoop`, `FastTree`), whose entry points report "no kernel" so the
  interpreter runs; the profiler, the debugger, benchmarks and Metal glass.
- `Math.sin`, `cos`, `pow`, `atan2` and `hypot` can differ from the platform's libm in the last bit. Four of the
  compiled demo and fixture documents differ from Swift's only there.
- Dates, numbers and names come from `Intl`, whose CLDR data can be newer than ICU's on the Swift side.
- Where Swift iterates a `Dictionary` or `Set` and only the order of an error message depends on it, JS uses
  insertion order.
- Canvas 2D has no GPU passes: shader effects, the scroll-edge bend, variable blur edges and liquid glass are
  drawn as their closest Canvas pictures; linear burn, subtract and divide blend as the nearest composite operation.
- A page cannot minimize its window, keep itself out of screen captures or share files; those wishes are dropped.
- There is no screen-reader tree yet.

## Third-party code

`web/vendor` holds two decoders with their licenses and notices: tlottie (MIT), which draws Lottie stickers,
and Ethan Halsall's Opus decoder (MIT, with libopus under BSD-3-Clause and puff under the zlib license), for
Opus voice messages in browsers that cannot decode Ogg Opus themselves. Both are WebAssembly builds from their
upstream projects.
