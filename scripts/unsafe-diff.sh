#!/bin/bash
cd "$(dirname "$0")/.." || exit 1
if [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
  echo "usage: scripts/unsafe-diff.sh [<base> [<head>]]   lines added since the merge base of <base> (default origin/main) and <head> (default HEAD)"
  echo "       scripts/unsafe-diff.sh -                     a unified diff on stdin, e.g. gh pr diff 123 | scripts/unsafe-diff.sh -"
  exit 0
fi
export UNSAFE_PATTERN='Unsafe[A-Za-z]*Pointer|withUnsafe|unsafeBitCast|unsafeDowncast|Unmanaged|assumingMemoryBound|bindMemory|withMemoryRebound|unsafeAddress|unsafelyUnwrapped|\.allocate\(|ManagedBuffer|nonisolated\(unsafe\)|@exclusivity\(unchecked\)|enforce-exclusivity=unchecked|loadUnaligned|storeBytes|copyMemory|withContiguousStorageIfAvailable|withContiguousMutableStorageIfAvailable|\.baseAddress|Ounchecked'
if [ "$1" = "-" ]; then
  diff=$(cat)
else
  diff=$(set -o pipefail; git -c core.quotePath=false diff --text --unified=0 --no-color --no-ext-diff "${1:-origin/main}...${2:-HEAD}" -- '*.swift' '*.xcconfig' '*.pbxproj' '*.sh' '*.yml' '*.yaml' | LC_ALL=C tr -d '\000') || exit 2
fi
printf '%s\n' "$diff" | LC_ALL=C awk '
  /^\+\+\+ / { file = substr($0, 5); sub(/\t$/, "", file); gsub(/^"|"$/, "", file); sub(/^b\//, "", file); checked = file ~ /\.(swift|xcconfig|pbxproj|sh|yml|yaml)$/ && file !~ /^(scripts\/unsafe-[a-z-]+\.sh|Tests\/LoomTests\/UnsafeInventoryTests\.swift)$/; next }
  /^@@ / { split($3, range, ","); line = substr(range[1], 2) + 0; next }
  /^\+/ { if (checked && substr($0, 2) ~ ENVIRON["UNSAFE_PATTERN"]) { print file ":" line ": " substr($0, 2); found = 1 } line++; next }
  /^ / { line++ }
  END { exit found }
'
status=$?
if [ $status = 1 ]; then
  echo "These added lines use an unsafe API or flag. No unsafe code, in any case: see README.md#contributing and docs/unsafe.md." >&2
fi
exit $status
