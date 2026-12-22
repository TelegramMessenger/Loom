import pathlib
import subprocess
import sys
import tempfile

SYNC = pathlib.Path(__file__).resolve().parents[2] / "sync-fixtures.py"


def generate(root, output, mode):
    subprocess.run([
        sys.executable, "-X", f"utf8={mode}", "-X", "warn_default_encoding",
        "-W", "error::EncodingWarning", SYNC, root, output,
    ], check=True)
    return {path.relative_to(output) for path in output.rglob("*") if path.is_file()}


def main(root):
    with tempfile.TemporaryDirectory() as work:
        local = pathlib.Path(work, "local")
        utf8 = pathlib.Path(work, "utf8")
        files = generate(root, local, 0)
        if not files or files != generate(root, utf8, 1):
            sys.exit("Generated file lists differ or are empty")
        for path in sorted(files):
            if (local / path).read_bytes() != (utf8 / path).read_bytes():
                sys.exit(f"Encoding-dependent output in {path}")
        print(f"{len(files)} identical files")


if __name__ == "__main__":
    main(sys.argv[1])
