#!/usr/bin/env bash
set -euo pipefail

parity=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
glass=$(cd -- "$parity/.." && pwd)
repo=$(cd -- "$glass/../.." && pwd)
products=${SWIFT_PRODUCTS_DIR:-"$repo/.build/out/Products/Debug-linux-x86_64"}
maps=${SWIFT_MODULE_MAPS_DIR:-"$(dirname -- "$(dirname -- "$products")")/Intermediates.noindex/GeneratedModuleMaps-linux-x86_64"}
swiftc=${SWIFTC:-swiftc}
rustc=${RUSTC:-rustc}

for command in "$swiftc" "$rustc" python3; do
    if ! command -v -- "$command" >/dev/null; then
        printf 'Команда недоступна: %s\n' "$command" >&2
        exit 1
    fi
done

objects=()
for module in LoomCore LoomGame LoomSIMD LoomPortableSIMD LoomGeometry LoomCoreAnimation LoomWireBytes LoomLayoutPlans LoomNavigation LoomSpelling; do
    objects+=("$products/$module.o")
done
for file in "$products/LoomTests.so" "$products/LoomUIPortableTests.so" "$products/libLoomCore.a" "${objects[@]}"; do
    if [[ ! -r "$file" ]]; then
        printf 'Не найден продукт SwiftPM: %s\n' "$file" >&2
        exit 1
    fi
done

swift_flags=(-I "$products" -Xlinker -rpath -Xlinker "$products")
if [[ -d "$maps" ]]; then
    for map in "$maps"/*.modulemap; do
        [[ -f "$map" ]] && swift_flags+=(-Xcc "-fmodule-map-file=$map")
    done
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/loom-glass-parity.XXXXXX")
printf 'Артефакты сверки: %s\n' "$work"

swift_compile() {
    "$swiftc" "${swift_flags[@]}" -module-cache-path "$work/module-cache" "$@"
}

rust_module() {
    local module=$1
    local name=$2
    "$rustc" --edition 2024 -O --crate-name "$name" --crate-type rlib "$glass/src/$module.rs" -o "$out/lib$name.rlib"
}

begin() {
    local suite=$1
    input="$parity/$suite"
    out="$work/$suite"
    mkdir -- "$out"
    printf '\n[%s]\n' "$suite"
}

compare() {
    cmp -- "$out/swift.out" "$out/rust.out"
}

report_lines() {
    printf 'Совпало строк: %s\n' "$(wc -l < "$out/rust.out")"
}

report_bytes() {
    printf 'Совпало байтов: %s\n' "$(wc -c < "$out/rust.out")"
}

begin builder
swift_compile "$input/Export.swift" "$products/LoomTests.so" -o "$out/swift"
"$rustc" --edition 2024 -O -D warnings "$input/Compare.rs" -o "$out/rust"
"$out/swift" "$out/inputs.txt" "$out/swift.out"
"$out/rust" "$out/inputs.txt" "$out/swift.out"

begin controls
swift_compile "$input/reference.swift" "$products/LoomCore.o" "$products/LoomTests.so" -o "$out/swift"
"$rustc" --edition 2024 "$input/port.rs" -o "$out/rust"
"$out/swift" > "$out/swift.out"
"$out/rust" > "$out/rust.out"
compare
report_lines

begin disc
swift_compile "$input/compare.swift" -L "$products" -lLoomCore "$products/LoomTests.so" -o "$out/swift"
"$rustc" --edition 2024 -O "$input/fixtures.rs" -o "$out/rust"
"$out/rust" > "$out/inputs.txt" 2> "$out/rust.out"
"$out/swift" < "$out/inputs.txt" > "$out/swift.out"
compare
report_lines

begin glow
swift_compile -use-ld=lld "$input/main.swift" "$products/LoomCore.o" "$products/libLoomCore.a" -o "$out/swift"
"$rustc" --edition 2024 -O "$input/verify.rs" -o "$out/rust"
"$out/swift" > "$out/swift.out"
"$out/rust" < "$out/swift.out"

begin model
swift_compile -use-ld=lld -O "$input/main.swift" "${objects[@]}" -o "$out/swift"
rust_module model model
"$rustc" --edition 2024 -O --extern "model=$out/libmodel.rlib" "$input/main.rs" -o "$out/rust"
"$out/swift" > "$out/swift.out"
"$out/rust" > "$out/rust.out"
compare
awk '{ values += NF - 1 } END { print NR, "строк,", values, "значений совпали" }' "$out/rust.out"

begin motion
swift_compile "$input/reference.swift" "$products/LoomUIPortableTests.so" -o "$out/swift"
rust_module motion motion
"$rustc" --edition 2024 -O --extern "motion=$out/libmotion.rlib" "$input/reference.rs" -o "$out/rust"
"$out/swift" > "$out/swift.out"
"$out/rust" > "$out/rust.out"
compare
report_lines

begin outline
swift_compile -use-ld=lld "$input/compare.swift" "${objects[@]}" -o "$out/swift"
"$rustc" --edition 2024 -O "$input/compare.rs" -o "$out/rust"
python3 "$input/cases.py" > "$out/inputs.txt"
"$out/swift" < "$out/inputs.txt" > "$out/swift.out"
"$out/rust" < "$out/inputs.txt" > "$out/rust.out"
compare
report_lines

begin path
swift_compile "$input/reference.swift" "$products/LoomTests.so" -o "$out/swift"
rust_module path glass_path
"$rustc" --edition 2024 -O --extern "glass_path=$out/libglass_path.rlib" "$input/compare.rs" -o "$out/rust"
"$out/swift" "$out/inputs.txt" "$out/swift.out"
"$out/rust" "$out/inputs.txt" "$out/rust.out"
compare
report_lines

begin program
swift_compile "$input/parity.swift" "$products/LoomTests.so" -o "$out/swift"
"$rustc" --edition 2024 -D warnings "$input/parity.rs" -o "$out/rust"
"$out/swift" > "$out/swift.out"
"$out/rust" > "$out/rust.out"
compare
report_bytes

begin wave
swift_compile -use-ld=lld "$input/main.swift" "${objects[@]}" -o "$out/swift"
rust_module wave wave
"$rustc" --edition 2024 -O --extern "wave=$out/libwave.rlib" "$input/main.rs" -o "$out/rust"
"$out/swift" > "$out/swift.out"
"$out/rust" > "$out/rust.out"
compare
report_bytes

printf '\nПрошли все 10 сравнений.\n'
