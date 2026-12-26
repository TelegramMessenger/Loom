# Loom runtime

Experimental Rust port of LoomCore. The shared types in model.rs belong to the document, VM and layout lanes. Production callers continue to use Swift.

The number formatting and parsing implementation, its tests and the basic layout geometry types come from [TelegramMessenger/loom-rs](https://github.com/TelegramMessenger/loom-rs/tree/3be0da5c051b1b218c969a055e43598ff28368ed/page) at 3be0da5c051b1b218c969a055e43598ff28368ed under the MIT licence in LICENSE.

The decoder reads versions 1 through 10, including expression and action operands. Vector payloads and non-ASCII identifier/record ordering need the corresponding shared implementations. Those cases return errors. The experimental reader has no production or FFI entry point. To check trusted development fixtures, pass one file path per line to the decode example. Its output counts slots, functions, expressions, actions, nodes and the root index. It exits unsuccessfully if any file fails.
