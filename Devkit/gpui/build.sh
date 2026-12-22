set -eu
unset CDPATH
cd "$(dirname "$0")"
cargo build --release --locked
bundle=target/LoomGPUI.bundle/Contents
binary="$bundle/MacOS/LoomGPUI"
dsym=target/LoomGPUI.bundle.dSYM
mkdir -p "$bundle/MacOS"
clang -O2 -c BridgeV2.c -o target/BridgeV2.o
swiftc -D DEBUG -O -emit-library -import-objc-header Bridge.h Bridge.swift BridgeV2.swift target/BridgeV2.o target/release/libloom_gpui.a \
    -Xlinker -dead_strip \
    -framework Metal -framework CoreVideo -framework CoreGraphics -framework QuartzCore -framework AppKit \
    -o "$binary"
rm -rf "$dsym"
dsymutil "$binary" -o "$dsym"
strip -x "$binary"
cp Info.plist "$bundle/"
codesign --force --sign - "$bundle/.."
