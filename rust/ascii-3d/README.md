# Loom ASCII 3D

Standalone Rust port of the portable ASCII cell computation. No application links this crate yet.
Frame pixels are RGBA bytes. Each info entry holds distance, style, node set and facing.
The caller supplies glyph counts after font filtering and one output cell per grid position.
Each cell stores RGB ink, the glyph index, RGB paper and a mode byte (0 ordinary, 1 divided, 2 plain).
Keep the analyzer and output buffer across frames. Detail follows parent order, then row order.

Run from this directory with Rust and Swift installed.

```sh
cargo test --release
python3 -B compare.py /tmp/loom-ascii
```

The driver builds a standalone reference from the checkout, captures the portable Swift test
inputs and makes additional pictures with a fixed seed. Rust checks every cell byte.
The reference needs no XCTest, so it builds the same way on Linux, macOS and Windows.

Swift takes its cube root from the C library, and the last bit of `cbrtf` is not the same in all of them.
`f32::cbrt` is no way out: on Windows it is the function of the system too. The crate has a cube root of
its own, a few additions, multiplications and divisions that give the nearest number on every system.
The reference rounds a cube root of double precision. Everything else is the Swift source as it is.
A second run uses the cube root of the system and counts the cells that change.
