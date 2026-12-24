#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
LOOM=../..
set -- demo="$LOOM/Devkit/desktop/demo" fixtures="$LOOM/Devkit/desktop/fixtures" compiler-docs="$LOOM/Sources/LoomCompiler/Docs" media-demo=test/media
[ -d "$LOOM/Devkit/desktop/assets" ] && set -- "$@" assets="$LOOM/Devkit/desktop/assets"
python3 scripts/bundle.py web/build/app.bin "$@"
