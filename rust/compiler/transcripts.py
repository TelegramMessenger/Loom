import argparse
from pathlib import Path
import subprocess
import sys
import tempfile


def run(program, folder, arguments, stdin=b""):
    result = subprocess.run([program, *arguments], cwd=folder, input=stdin, capture_output=True, timeout=60)
    if result.returncode < 0:
        raise RuntimeError(f"{program} terminated by signal {-result.returncode}")
    files = {p.relative_to(folder): p.read_bytes() for p in folder.rglob("*") if p.is_file()}
    return dict(status=result.returncode, stdout=result.stdout, stderr=result.stderr, files=files)


def compare(programs, arguments, sources, stdin=b""):
    transcripts = []
    with tempfile.TemporaryDirectory() as name:
        for program in programs:
            with tempfile.TemporaryDirectory(dir=name) as attempt:
                folder = Path(attempt) / "project"
                folder.mkdir()
                for path, text in sources.items():
                    (folder / path).write_bytes(text.encode())
                transcripts.append(run(program, folder, arguments, stdin))
    left, right = transcripts
    return [key for key in left if left[key] != right[key]]


def cases():
    for source in [
        'Text("Hi")',
        'state x = [a: 1, b: true]\nText(str(x.a))',
        'state x = 1\nText(str(x > 0 && x < 3))',
        'state x = ""\nText(x).onTap { x = "done" }',
        'Text("a").mask { Circle() }',
        'Text("🏻").accessibility(role: "button")',
        'Text("a").glass(3).aboveNatives(inScroll: false)',
        'inline for x in ["a", "b"] { Text(x) }',
        'Text("abc"',
        'component Name() { Text("A") }',
    ]:
        files = {"input.loom": source + "\n"}
        for args in [[], ["-o", "page.loomb"], ["--dump"], ["--skip-modules"]]:
            yield ["input.loom", *args], files
    for args in [["-o"], ["-o", "--dump"], ["-o", "input.loom"], ["-o", "a", "-o", "b"]]:
        yield ["input.loom", *args], {"input.loom": 'Text("abc")\n'}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--swift", type=Path, required=True)
    parser.add_argument("--rust", type=Path, required=True)
    args = parser.parse_args()
    programs = [args.swift.resolve(), args.rust.resolve()]
    failed = 0
    total = 0
    for arguments, sources in cases():
        total += 1
        differences = compare(programs, arguments, sources)
        if differences:
            failed += 1
            print(arguments, sources["input.loom"].strip(), differences)
    print(f"{total - failed}/{total} identical transcripts and project files")
    return int(failed != 0)


if __name__ == "__main__":
    sys.exit(main())
