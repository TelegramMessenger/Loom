import errno
import functools
import gzip
import hashlib
import os
import subprocess
import sys
import tempfile
import threading
import time
from contextlib import contextmanager
from pathlib import Path


def default_store():
    farm = Path.home() / "farm/handover/loom-rust-tools"
    return farm / "swift-frames" if farm.is_dir() else None


files = {}
asset_lock = threading.Lock()


def fingerprint(path):
    stat = path.stat()
    identity = stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime_ns
    if identity not in files:
        result = hashlib.sha256()
        with path.open("rb") as source:
            for block in iter(lambda: source.read(262144), b""):
                result.update(block)
        files[identity] = result.digest()
    return files[identity]


def digest(folder):
    if folder.is_file():
        return fingerprint(folder)
    result = hashlib.sha256()
    for file in sorted(folder.rglob("*")):
        if file.is_file():
            result.update(os.fsencode(file.relative_to(folder)) + b"\0" + fingerprint(file))
    return result.digest()


@functools.cache
def assets(folder, modified):
    return digest(folder)


@functools.cache
def linked_libraries(executable, search):
    if sys.platform != "darwin":
        return ()
    listing = subprocess.run(["otool", "-L", executable], capture_output=True, text=True, check=False)
    paths = []
    for line in listing.stdout.splitlines()[1:]:
        name = line.strip().split(" (compatibility version")[0]
        if "loom" not in name.lower():
            continue
        lib = Path(name.replace("@executable_path", str(executable.parent)))
        candidates = [Path(directory) / lib.name for directory in search.split(os.pathsep) if directory]
        paths.append(next((file for file in candidates if file.is_file()), lib))
    return tuple(paths)


def cache_path(root, command, env):
    swift, _, bundle, scale = command
    key = hashlib.sha256(b"LPX1-SLT1-v1")
    for file in (swift, *linked_libraries(swift, env.get("DYLD_LIBRARY_PATH", ""))):
        key.update(fingerprint(file))
    key.update(digest(bundle))
    key.update(scale.encode())
    for name in ("PROFILE", "STRINGS", "SLOT_ROOT", "PICTURE_CATALOG"):
        if value := env.get("LOOM_PROOF_" + name):
            folder = Path(value)
            key.update(name.encode())
            paths = (folder / "day", folder / "night") if name == "PICTURE_CATALOG" else (folder,)
            for path in paths:
                with asset_lock:
                    key.update(assets(path, path.stat().st_mtime_ns))
    for name in ("LOOM_PROOF_SLOT_ONCE", "LOOM_PROOF_BENCH_PICTURES", "LOOM_PROOF_WHITE_HOST",
                 "LOOM_PROOF_SLOT_AUDIT", "LOOM_CAPTURE_RETAIN_RESOURCES"):
        key.update(name.encode() + b"\0" + env.get(name, "").encode() + b"\0")
    token = key.hexdigest()
    return root / token[:2] / (token + ".gz")


@contextmanager
def exclusive(path):
    with path.with_suffix(".lock").open("ab") as lock:
        if os.name == "posix":
            import fcntl
            fcntl.flock(lock, fcntl.LOCK_EX)
        if os.name != "nt":
            yield
            return

        import msvcrt
        lock.seek(0)
        while True:
            try:
                msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
                break
            except OSError as error:
                if error.errno != errno.EACCES:
                    raise
                time.sleep(0.05)
        try:
            yield
        finally:
            msvcrt.locking(lock.fileno(), msvcrt.LK_UNLCK, 1)


def populate(path, record):
    if path.is_file():
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    with exclusive(path):
        if path.is_file():
            return
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temporary:
            name = Path(temporary.name)
        try:
            with gzip.open(name, "wb", compresslevel=1) as output:
                record(output)
            name.replace(path)
        finally:
            name.unlink(missing_ok=True)
