#!/usr/bin/env bash
set -euo pipefail
shopt -s nullglob

mixer_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
loom_dir=$(cd -- "$mixer_dir/../.." && pwd)
swiftc=${SWIFTC:-swiftc}
products=${SWIFT_PRODUCTS_DIR:-"$loom_dir/.build/out/Products/Debug-linux-x86_64"}
modules=(
    LoomAudio LoomAudioPayload LoomCore LoomUI LoomSIMD LoomPortableSIMD
    LoomGeometry LoomCoreAnimation LoomGame LoomWireBytes LoomLayoutPlans
    LoomNavigation LoomSpelling
)
objects=()
for module in "${modules[@]}"; do
    object="$products/$module.o"
    if [[ "$module" == LoomAudio ]]; then object="${LOOM_AUDIO_MODULE_DIR:-$products}/LoomAudio.o"; fi
    if [[ ! -f "$object" ]]; then
        printf 'Отсутствует готовый объект SwiftPM %s\n' "$object" >&2
        exit 1
    fi
    objects+=("$object")
done

work_dir=$(mktemp -d)
cleanup() {
    rm -f -- "$work_dir/main.swift" "$work_dir/swift-samples" "$work_dir/difference" \
        "$work_dir/rust/"*.pcm "$work_dir/swift/"*.pcm
    rmdir -- "$work_dir/rust" "$work_dir/swift" "$work_dir"
}
mkdir -- "$work_dir/rust" "$work_dir/swift"
trap cleanup EXIT

cat > "$work_dir/main.swift" <<'SWIFT'
import Foundation
@testable import LoomAudio

func appendWord(_ word: UInt32, to data: inout Data) {
    for shift in stride(from: 0, to: 32, by: 8) {
        data.append(UInt8(truncatingIfNeeded: word >> shift))
    }
}

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for name in LoomAudioSynth.names {
    guard let clip = LoomAudioSynth.make(LoomAudioSynth.prefix + name) else {
        FileHandle.standardError.write(Data("Звук \(name) отсутствует\n".utf8))
        exit(1)
    }
    var data = Data(capacity: (2 + clip.sourceFrames * clip.channels) * 4)
    appendWord(UInt32(clip.sourceRate), to: &data)
    appendWord(UInt32(clip.channels), to: &data)
    for channel in 0..<clip.channels {
        for sample in clip.samples(channel: channel) {
            appendWord(sample.bitPattern, to: &data)
        }
    }
    try data.write(to: directory.appendingPathComponent(name + ".pcm"))
}
SWIFT

"$swiftc" -use-ld=lld -O -I "${LOOM_AUDIO_MODULE_DIR:-$products}" -I "$products" "$work_dir/main.swift" "${objects[@]}" -o "$work_dir/swift-samples"
"$work_dir/swift-samples" "$work_dir/swift"
cargo run --quiet --offline --locked --release --manifest-path "$mixer_dir/Cargo.toml" \
    --example synth_samples -- "$work_dir/rust"

rust_sounds=("$work_dir/rust/"*.pcm)
swift_sounds=("$work_dir/swift/"*.pcm)
if (( ${#rust_sounds[@]} != 12 || ${#swift_sounds[@]} != 12 )); then
    printf 'Ожидалось по 12 звуков. Получено Rust %d, Swift %d\n' \
        "${#rust_sounds[@]}" "${#swift_sounds[@]}" >&2
    exit 1
fi

status=0
for swift_sound in "${swift_sounds[@]}"; do
    file=${swift_sound##*/}
    name=${file%.pcm}
    rust_sound="$work_dir/rust/$file"
    if [[ ! -f "$rust_sound" ]]; then
        printf '%s отсутствует в Rust\n' "$name" >&2
        status=1
    elif cmp -- "$rust_sound" "$swift_sound" > "$work_dir/difference" 2>&1; then
        printf '%s совпадает побайтно\n' "$name"
    else
        printf '%s отличается. ' "$name" >&2
        cat "$work_dir/difference" >&2
        status=1
    fi
done
exit "$status"
