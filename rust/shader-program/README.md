# Loom shader programs

This crate handles the portable shader IR. It has no dependencies and no application links it yet. The compiler, document reader and renderers still use Swift.

`Program::from_value` reads the version 1 record at `meta.shaders[name].program`. `Program::value` produces that record in sorted key order. A compiler embedding it must intern the strings and shapes together with the rest of the document. There is no separate shader file format.

`Program::encode` and `Program::decode` isolate one such value for comparison. They use the document string table, shape table and shaped value bytes with initially empty tables. They omit the document magic, document version and other document fields. The reader uses the default document limits. Use `decode_bundled` for the bundled value depth. Directly constructed programs must pass the same structural and semantic checks before use.

Run from this directory with a release Swift toolchain and Python 3.10 or newer.

```sh
cargo test --release
cargo fmt --check
cargo clippy --all-targets -- -D warnings
python3 -B compare.py /tmp/loom-shader-check
```

The comparison builds LoomCompiler with testing enabled and links a reference driver against the real Swift reader, writer and shader code. It copies the Swift test generators into the build directory to collect the inputs of parameterized tests. It also asks the Swift shader compiler to compile declarations found in tests and documentation. Only successful compilations have a stored program. The driver compares canonical bytes, the work estimate and the full error text, including offsets. It exercises the original seeded mutations, truncations, every replacement byte at each offset of small programs and random damage to larger ones.
