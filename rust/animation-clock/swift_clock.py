import io
import os
import subprocess
import tarfile
from pathlib import Path


def build_swift_clock(out, driver, output):
    crate = Path(__file__).resolve().parent
    last_with_swift_timeline = "f4b8d98af"
    archive = subprocess.check_output(["git", "archive", last_with_swift_timeline, "Sources/LoomGeometry", "Sources/LoomCoreAnimation"], cwd=crate.parents[1])
    tarfile.open(fileobj=io.BytesIO(archive)).extractall(out / "swift", filter="data")
    sources = out / "swift" / "Sources"
    reference = out / "main.swift"
    reference.write_text((crate / driver).read_text())
    swiftc = os.environ.get("SWIFTC", "swiftc")
    module = out / "LoomGeometry.swiftmodule"
    obj = out / "geometry.o"
    swift_program = out / output
    flags = ["-O", "-wmo", "-package-name", "Loom", "-module-cache-path", str(out / "modules")]
    exports = out / "exports.swift"
    exports.write_text("#if canImport(CoreGraphics)\n@_exported import CoreGraphics\n#endif\n")
    subprocess.run([swiftc, *flags, "-parse-as-library", "-emit-object", "-emit-module", "-module-name", "LoomGeometry",
                    "-emit-module-path", module, *sorted((sources / "LoomGeometry").glob("*.swift")), exports, "-o", obj], check=True, cwd=out)
    subprocess.run([swiftc, *flags, "-I", out, *sorted((sources / "LoomCoreAnimation").glob("*.swift")), reference, obj, "-o", swift_program],
                   check=True, cwd=out)
    return swift_program
