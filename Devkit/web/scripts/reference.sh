#!/bin/sh
set -u
cd "$(dirname "$0")/.."
swift build -c release --product LoomPack >/dev/null
PRELUDE=../desktop/assets/prelude/prelude.loom
rm -rf build/ref && mkdir -p build/ref
DIRS="Devkit/desktop/demo Tests/Fixtures"
[ -f "$PRELUDE" ] && DIRS="$DIRS Devkit/desktop/fixtures"
(cd ../.. && find $DIRS -name '*.loom' | sed 's|/[^/]*$||' | sort -u) | while read -r dir; do
    out="build/ref/$dir"
    mkdir -p "$out"
    case "$dir" in Devkit/desktop/fixtures) p="--prelude $PRELUDE" ;; *) p="" ;; esac
    find "../../$dir" -maxdepth 1 -name '*.loom' | sort | xargs .build/release/LoomPack $p --out "$out" > "$out/log.txt" 2> "$out/errors.txt"
done
echo "$(find build/ref -name '*.loomb' | wc -l) documents, $(cat $(find build/ref -name errors.txt) | wc -l) error lines"
