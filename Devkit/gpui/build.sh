set -eu
unset CDPATH
cd "$(dirname "$0")"
flags="-D DEBUG"
if [ "${1:-}" = release ]; then
    flags=""
    shift
fi
if [ $# = 0 ]; then
    set -- --locked
fi
cargo build --release "$@"
library="${CARGO_TARGET_DIR:-target}/release/libloom_gpui.a"
bundle=target/LoomGPUI.bundle/Contents
binary="$bundle/MacOS/LoomGPUI"
dsym=target/LoomGPUI.bundle.dSYM
mkdir -p "$bundle/MacOS"
clang -O2 -c BridgeV2.c -o target/BridgeV2.o
swiftc $flags -O -emit-library -import-objc-header Bridge.h Bridge.swift BridgeV2.swift target/BridgeV2.o "$library" \
    -Xlinker -dead_strip \
    -framework Metal -framework CoreVideo -framework CoreGraphics -framework QuartzCore -framework AppKit \
    -o "$binary"
rm -rf "$dsym"
dsymutil "$binary" -o "$dsym"
strip -x "$binary"
cp Info.plist "$bundle/"
codesign --force --sign - "$bundle/.."
