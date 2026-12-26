#!/usr/bin/env bash
set -euo pipefail

parity_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd -- "$parity_dir/../../.." && pwd)
products=$(cd -- "${1:?Укажи каталог Products конфигурации SwiftBuild}" && pwd -P)
scratch=$(mktemp -d)
trap 'rm -f -- "$scratch/"*.rgba "$scratch/export"; rmdir -- "$scratch"' EXIT

intermediates="$products/../../Intermediates.noindex"
maps="$intermediates/GeneratedModuleMaps-$(basename "$products" | cut -d- -f2-)"
swift_objects=(LoomCore LoomGeometry LoomSIMD LoomPortableSIMD Loom2D Loom2DAtomics
  LoomModelPayload LoomCoreAnimation Loom3DPhysics LoomWorkers LoomDeformables LoomCompiler
  LoomUI LoomGame LoomWireBytes LoomAudioPayload LoomAudio LoomAssetCore LoomAssetWire LoomAssetClient
  LoomGLTF LoomLayoutPlans LoomNavigation LoomSpelling LoomTiledImport LoomAsepriteImport)
implementation="${LOOM3D_MODULE_DIR:-$products}"
objects=("$implementation/Loom3D.o")
swift_options=(-I "$implementation")
if [[ "$implementation" != "$products" ]]; then
    swift_options+=(-I "$products")
fi
for module in "${swift_objects[@]}"; do
    if [[ -f "$products/$module.o" ]]; then
        objects+=("$products/$module.o")
    fi
done

module_maps=()
for module in Loom2DAtomics CLoomHost; do
    if [[ -f "$maps/$module.modulemap" ]]; then
        module_maps+=(-Xcc "-fmodule-map-file=$maps/$module.modulemap")
    fi
done

"${SWIFTC:-swiftc}" -O "${swift_options[@]}" -use-ld=lld -Xlinker --gc-sections \
  "${module_maps[@]}" "$parity_dir/export.swift" "${objects[@]}" -o "$scratch/export"

cargo_flags=(--release --locked --offline --manifest-path "$repo/rust/Cargo.toml"
  -p loom-raster-3d --target-dir "${CARGO_TARGET_DIR:-${TMPDIR:-/tmp}/loom-raster-lead-target}")
if [[ "${2:-}" == bench ]]; then
    rust_test=$(cargo test "${cargo_flags[@]}" --no-run --message-format=json | python3 -c '
import json
import sys

executables = []
for line in sys.stdin:
    item = json.loads(line)
    if (
        item.get("reason") == "compiler-artifact"
        and item.get("profile", {}).get("test")
        and item.get("target", {}).get("name") == "loom_raster_3d"
        and item.get("executable")
    ):
        executables.append(item["executable"])
if len(executables) != 1:
    sys.exit(f"Ожидался один Rust-бинарник, получено {len(executables)}.")
print(executables[0])
')
    run_measured() {
        python3 - "$@" <<'PYTHON'
from pathlib import Path
import subprocess
import sys
import time

language, workers, *command = sys.argv[1:]
with subprocess.Popen(command, stdin=subprocess.DEVNULL) as process:
    status = Path(f"/proc/{process.pid}/status")
    peak = None
    while True:
        try:
            for line in status.read_text().splitlines():
                if line.startswith("VmHWM:"):
                    kib = int(line.split()[1])
                    peak = max(peak or 0, kib)
                    break
        except (FileNotFoundError, ProcessLookupError):
            pass
        code = process.poll()
        if code is not None:
            break
        time.sleep(0.001)
    if code != 0:
        sys.exit(code if code > 0 else 128 - code)
    if peak is None:
        sys.exit(f"{language}: не удалось прочитать VmHWM процесса.")
    print(f"{language} workers={workers} peak_rss_kib={peak} source=VmHWM")
PYTHON
    }
    run_swift() {
        run_measured Swift "$1" "$scratch/export" bench "$1" "$scratch"
    }
    run_rust() {
        LOOM_RASTER_BENCH_WORKERS="$1" LOOM_RASTER_BENCH_FRAMES="$scratch" \
            run_measured Rust "$1" "$rust_test" scene::tests::benchmark_scene --exact --ignored --nocapture
    }
    for repeat in 1 2 3; do
        for count in 1 6; do
            if (( repeat % 2 == 1 )); then
                run_swift "$count"
                run_rust "$count"
            else
                run_rust "$count"
                run_swift "$count"
            fi
            for size in 320x180 640x360; do
                cmp -- "$scratch/swift-$size-$count.rgba" "$scratch/rust-$size-$count.rgba"
            done
        done
    done
else
    "$scratch/export" "$scratch"
    LOOM_RASTER_SWIFT_FRAMES="$scratch" cargo test "${cargo_flags[@]}" scene::tests::
fi
