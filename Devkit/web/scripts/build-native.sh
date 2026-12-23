#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
CONFIG=${CONFIG:-release}
TRIPLE=${TRIPLE:-arm64-apple-ios26.0-macabi}
SWIFT=${NATIVE_SWIFT:-swift}
SDK=$(xcrun --sdk macosx --show-sdk-path)
if [ -z "${SDK_AS_IS:-}" ]; then
    FARM=$(pwd)/.build-native/sdk/$(basename "$SDK")
    if [ ! -d "$FARM" ]; then
        mkdir -p "$FARM/System/Library/Frameworks"
        for entry in "$SDK"/*; do [ "$(basename "$entry")" = System ] || ln -s "$entry" "$FARM/"; done
        for entry in "$SDK"/System/*; do [ "$(basename "$entry")" = Library ] || ln -s "$entry" "$FARM/System/"; done
        for entry in "$SDK"/System/Library/*; do [ "$(basename "$entry")" = Frameworks ] || ln -s "$entry" "$FARM/System/Library/"; done
        for entry in "$SDK"/System/Library/Frameworks/*; do
            case $(basename "$entry") in
                AppKit.framework|Cocoa.framework|_*_AppKit.framework) ;;
                *) ln -s "$entry" "$FARM/System/Library/Frameworks/" ;;
            esac
        done
    fi
    SDK=$FARM
fi
node scripts/native-host.mjs
ln -sf ../../../../desktop/Sources/CLoomHost/include/loom_host.h Sources/CLoomHost/include/loom_host.h
for file in ../desktop/Sources/LoomDesktop/*.swift; do
    name=$(basename "$file")
    case $name in main.swift|Cards.swift|Window.swift) continue ;; esac
    [ -L "Sources/LoomTraceNative/$name" ] || ln -s "../../../desktop/Sources/LoomDesktop/$name" "Sources/LoomTraceNative/$name"
done
for link in Sources/LoomTraceNative/*.swift; do
    if [ -L "$link" ] && [ ! -e "$link" ]; then rm "$link"; fi
done
set -- -c "$CONFIG" --build-system native --scratch-path .build-native --triple "$TRIPLE" --sdk "$SDK" -Xswiftc -target -Xswiftc "$TRIPLE" "$@"

"$SWIFT" build "$@" --product LoomTraceNative
BIN=$("$SWIFT" build "$@" --show-bin-path)
mkdir -p web/build
NAME=LoomTraceNative
[ "$CONFIG" = release ] || NAME=LoomTraceNative-$CONFIG
cp "$BIN/LoomTraceNative" "web/build/$NAME"
ls -la "web/build/$NAME"
