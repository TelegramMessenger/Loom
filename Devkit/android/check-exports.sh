#!/bin/sh
set -eu
cd "$(dirname "$0")"
tools="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$(uname -s | tr '[:upper:]' '[:lower:]')-x86_64/bin"
header=../desktop/Sources/CLoomHost/include/loom_host.h
library=${1:-target/aarch64-linux-android/release/libloomhost.so}
windows_only=loom_host_keep_shaders
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
"$tools/clang" --target=aarch64-linux-android28 -x c -fsyntax-only "$header"
"$tools/clang" --target=aarch64-linux-android28 -x c -fsyntax-only -Xclang -ast-dump=json "$header" > "$scratch/header.json"
python3 -I -c '
import json, sys
for node in json.load(open(sys.argv[1]))["inner"]:
    if node.get("kind") == "FunctionDecl" and node.get("name", "").startswith("loom_") and node.get("storageClass") != "static":
        print(node["name"])
' "$scratch/header.json" | grep -vx "$windows_only" | sort -u > "$scratch/declared"
"$tools/llvm-nm" -D --defined-only "$library" | awk '{print $NF}' | sort -u > "$scratch/exported"
missing=$(comm -23 "$scratch/declared" "$scratch/exported")
echo "$(wc -l < "$scratch/declared" | tr -d ' ') declared"
if [ -n "$missing" ]; then
    echo "missing:"
    echo "$missing"
    exit 1
fi
echo "all exported"
