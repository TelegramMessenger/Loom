#!/bin/sh
# Builds the live demo window: demo/build.sh [output]
set -eu
unset CDPATH
cd "$(dirname "$0")/.."
out=${1:-target/LoomGPUIDemo}
cargo build --release --locked --features demo
swiftc -O -import-objc-header demo/Demo.h demo/main.swift target/release/libloom_gpui.a \
    -framework Metal -framework CoreVideo -framework CoreGraphics -framework QuartzCore -framework AppKit \
    -o "$out"
echo "$out"
