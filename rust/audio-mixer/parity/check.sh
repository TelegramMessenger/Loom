#!/usr/bin/env bash
set -euo pipefail

parity=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
crate=$(cd -- "$parity/.." && pwd)
repo=$(cd -- "$crate/../.." && pwd)
products=${SWIFT_PRODUCTS_DIR:-"$repo/.build/out/Products/Release-linux-x86_64"}
swiftc=${SWIFTC:-swiftc}
audio=${LOOM_AUDIO_MODULE_DIR:-"$products"}
work=$(mktemp -d)
cleanup() {
    rm -f -- "$work"/{swift,swift.pcm,rust.pcm,swift.log,rust.log,swift.sums,rust.sums}
    rmdir -- "$work"
}
trap cleanup EXIT
objects=("$audio/LoomAudio.o")
for module in LoomAudioPayload LoomCore LoomUI LoomSIMD LoomPortableSIMD LoomGeometry LoomCoreAnimation LoomGame LoomWireBytes LoomLayoutPlans LoomNavigation LoomSpelling; do
    objects+=("$products/$module.o")
done
build_swift() {
    "$swiftc" -O -whole-module-optimization -use-ld=lld -I "$audio" -I "$products" "$parity/$1.swift" "${objects[@]}" -o "$work/swift"
}
flags=(--release --locked --offline --manifest-path "$crate/Cargo.toml")
build_swift main
"$work/swift" > "$work/swift.pcm"
cargo run --quiet "${flags[@]}" --example compare > "$work/rust.pcm"
cmp -- "$work/swift.pcm" "$work/rust.pcm"
size=$(wc -c < "$work/rust.pcm")
[[ "$size" -eq 2746368 ]]
printf 'Совпали %d сэмплов в 96 сценариях.\n' "$((size / 4))"

if [[ ${1:-} == bench ]]; then
    build_swift timing
    cargo build "${flags[@]}" --example timing
    target=${CARGO_TARGET_DIR:-"$repo/rust/target"}
    for trial in 1 2 3; do
        if ((trial % 2)); then
            order=(swift rust)
        else
            order=(rust swift)
        fi
        for language in "${order[@]}"; do
            executable="$work/swift"
            if [[ "$language" == rust ]]; then executable="$target/release/examples/timing"; fi
            printf '%s %d\n' "$language" "$trial"
            "$executable" | tee "$work/$language.log"
            awk '/checksum_l=/ { print $1, $2, $3, $4, $5, $9, $10 }' "$work/$language.log" > "$work/$language.sums"
        done
        [[ $(wc -l < "$work/swift.sums") -eq 7 ]]
        diff -u "$work/swift.sums" "$work/rust.sums"
    done
fi
