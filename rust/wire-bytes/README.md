# loom-wire-bytes

Reading of bytes for the other crates: inflate and zlib, Zstandard, Base64, JSON, SHA-256, CRC-32, Adler-32 and xxHash64. No `unsafe`, no other packages.

## How much one unpacking may grow

`inflate_raw`, `inflate_zlib` and `decode_zstandard` take the exact length of the result as `expected`. They give back exactly that many bytes, or `None`. The crate sets only the bound that the format itself has:

- **inflate and zlib:** at most 1,032 bytes for each byte of input
- **Zstandard:** at most 32,768 bytes for each byte of input, the memory grows with the output

So `expected` is the limit, and **the caller has to give a real one**. A small file can name any length it likes. Never pass on a length from a file before it is compared with a limit of your own:

1. Calculate the length from sizes that are checked already, for example width × height × 4.
2. Compare it with the most this kind of file may need, and refuse the file if it is larger.
3. If a file has many packed parts, count them together, not each one alone.

What the callers allow today:

| Caller | Most for one call | Together |
| --- | --- | --- |
| Pictures of Aseprite files | 16 MB | 16 MB for the file |
| Files of asset archives (ZIP) | 16 MB | 16 MB for the archive |
| Layers of Tiled maps | 4 MB, one map has at most 1,048,576 cells | the layers share the same number of cells |
| KTX2 textures in glTF models | one byte for each pixel, at most `source_pixels` | one after another |
| PNG textures in glTF models | up to 8 bytes for each pixel, at most `source_pixels` | one after another |

A new caller adds its line here.

## From Swift

`LoomInflater` and `LoomZstandard` in `Sources/LoomWireBytes` call this crate through `rust/bridge`. If `expected` is at most 16 bytes for each byte of input and 128 KB more, Swift reserves the whole result at once and Rust writes straight into it: nothing is copied. This buffer is `ROOM` bytes longer than the result, because short copies are always done with full width. For a larger `expected`, Rust checks the bound of the format and keeps the memory itself, and Swift copies the result once.

## Compared with Swift

`python3 -B rust/wire-bytes/compare.py <folder>` gives Swift and Rust the same input, ordinary, damaged and random, and shows every difference. The unpackers and checksums of Swift are this crate now, so for them it compares both sides of the border. With `--swift-tree <folder>` it takes the Swift files of another checkout: ec8a79513 is the last commit with the old Swift unpackers. Their answers are recorded in `tests/recorded.txt` too.
