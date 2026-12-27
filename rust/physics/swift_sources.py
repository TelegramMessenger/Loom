import subprocess
import tarfile
from io import BytesIO
from pathlib import Path

SWIFT_PHYSICS = "0c6414071114e293a69abfb1e98802eb9886df42"
MODULES = ("Loom2DAtomics", "Loom3DPhysics", "LoomDeformables", "LoomPortableSIMD", "LoomSIMD", "LoomWorkers")


def swift_sources(out: Path, tree: Path | None) -> Path:
    if tree is not None:
        return tree.resolve() / "Sources"
    folder = out / "swift" / SWIFT_PHYSICS
    if not folder.exists():
        paths = [f"Sources/{name}" for name in MODULES]
        repository = Path(__file__).resolve().parents[2]
        archive = subprocess.check_output(["git", "archive", SWIFT_PHYSICS, *paths], cwd=repository)
        with tarfile.open(fileobj=BytesIO(archive)) as files:
            files.extractall(folder, filter="data")
    return folder / "Sources"
