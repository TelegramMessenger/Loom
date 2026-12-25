#!/usr/bin/env bash
# Runs the tests of Devkit/desktop on Windows (Git Bash): ./windows/test.sh [swift test arguments]
# LOOM_HOST_LIBRARY names the folder with loom_gpui.dll and loom_gpui.lib (default: ../gpui/target/release).
set -euo pipefail
cd "$(dirname "$0")/.."
here=$(pwd -W)
export LOOM_HOST_LIBRARY="${LOOM_HOST_LIBRARY:-$here/../gpui/target/release}"
library=$(cd "$LOOM_HOST_LIBRARY" && pwd)
export PATH="$library:$PATH"
export MSYS2_ARG_CONV_EXCL="/STACK:;/MANIFEST:;/MANIFESTINPUT:"
# The manifest has to reach the test runner programs, so it goes on the command line, not into Package.swift: loom_gpui.dll imports
# TaskDialogIndirect, which only comctl32 version 6 has, and a process gets that version only with this manifest; without it every runner
# ends with 0xC0000139 before its first test. The big stack is for the compiler tests.
exec swift test "$@" -Xlinker /STACK:8388608 -Xlinker /MANIFEST:EMBED -Xlinker "/MANIFESTINPUT:$here/windows/Tests.manifest"
