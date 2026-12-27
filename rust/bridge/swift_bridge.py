import os
import subprocess
import sys
from pathlib import Path

bridge = Path(__file__).resolve().parent


def include(target):
    return ["-I", str(bridge / "include"), "-I", str(target)]


def library(target):
    subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", bridge / "Cargo.toml", "--target-dir", target], check=True)
    system = {"win32": ["ntdll", "userenv", "ws2_32", "dbghelp"], "linux": ["pthread", "dl", "m"]}.get(sys.platform, [])
    archive = Path(target) / "release" / ("loom_bridge.lib" if os.name == "nt" else "libloom_bridge.a")
    return [str(archive), *(f"-l{name}" for name in system)]


def build(target, compiler):
    archive = library(target)
    made = Path(target) / ("LoomBridge.obj" if os.name == "nt" else "LoomBridge.o")
    subprocess.run([*compiler, *include(target), "-wmo", "-parse-as-library", "-emit-object", "-emit-module", "-module-name", "LoomBridge",
                    "-emit-module-path", Path(target) / "LoomBridge.swiftmodule", *sorted((bridge.parents[1] / "Sources/LoomBridge").glob("*.swift")),
                    "-o", made], check=True)
    return [str(made), *archive]
