import argparse
import concurrent.futures
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from corpus import generated, standalone
from test_inputs import swift_test_inputs


def screens(repo):
    paths = (repo / "packages").glob
    return sorted(p.resolve() for pattern in ("*/Sources/Loom/*.loom", "*/Sources/*/Loom/*.loom")
                  for p in paths(pattern) if not p.name.endswith((".test.loom", ".mock.loom")))


def skin_samples(repo, folder):
    folder.mkdir()
    resource = repo / "packages/LoomTelegram/Sources/LoomTelegram/Resources/contracts.json"
    contracts = json.loads(resource.read_bytes())["contracts"]
    for index, source in enumerate(sorted((repo / "skins").glob("*/components/*.loom"))):
        sample = contracts[source.stem]["sample"]
        page = folder / f"{index}-{source.name}"
        page.write_text(source.read_text(encoding="utf-8") + f"\n{source.stem}({sample})\n", encoding="utf-8")
        yield page.resolve()


def mock_library():
    functions = [("state", ["name"], "pure"), ("toast", ["text"], "action"),
                 ("log", ["text"], "action"), ("close", [], "action")]
    return dict(name="mock", summary="", functions=[
        dict(name="mock." + name, parameters=params, access="public", kind=kind, summary="", optional=0)
        for name, params, kind in functions
    ])


def reference(swift, output, inputs, host, dump=False, mockups=False):
    output.mkdir()
    if host:
        subprocess.run([swift, "export-profile", output / "profile", "--host-prelude"], check=True)

    if mockups:
        manifest = output / "profile/libraries/mock.json"
        manifest.write_text(json.dumps(mock_library()), encoding="utf-8")

    def run(pair):
        index, path = pair
        target = output / str(index)
        args = [swift, path, "-o", target.with_suffix(".loomb")]
        if dump:
            args.append("--dump")
        if host:
            args.append("--host-prelude")
        if mockups:
            args.extend(["--library", manifest])
        proc = subprocess.run(args, capture_output=True, timeout=60)
        if proc.returncode not in (0, 1) or (proc.returncode == 0) != target.with_suffix(".loomb").is_file():
            raise RuntimeError(f"{path}: invalid Swift result {proc.returncode}: {proc.stderr!r}")
        target.with_suffix(".stdout").write_bytes(proc.stdout)
        target.with_suffix(".stderr").write_bytes(proc.stderr)
        target.with_suffix(".status").write_text(str(proc.returncode))

    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as workers:
        list(workers.map(run, enumerate(inputs)))


def compare(swift, rust, inputs, dump=False):
    matches = 0
    swift_outputs = 0
    identical_errors = 0
    failures = []
    svg = []
    for index, path in enumerate(inputs):
        a, b = swift / str(index), rust / str(index)
        left, right = a.with_suffix(".loomb"), b.with_suffix(".loomb")
        equal = left.is_file() and right.is_file() and left.read_bytes() == right.read_bytes()
        matches += int(equal)
        swift_outputs += int(left.exists())
        differences = []
        if not equal and (left.exists() or right.exists()):
            differences.append("bytecode")
        if a.with_suffix(".stderr").read_bytes() != b.with_suffix(".stderr").read_bytes():
            differences.append("diagnostics")
        if dump and any(line.startswith(b"node[") and b"] svg children=" in line
                        for line in a.with_suffix(".stdout").read_bytes().splitlines()):
            svg.append({"path": str(path), "same_bytes": equal})
        for ext in [".stdout", ".status"]:
            if a.with_suffix(ext).read_bytes() != b.with_suffix(ext).read_bytes():
                differences.append(ext[1:])
        if not left.exists() and not right.exists() and not differences:
            identical_errors += 1
        if differences:
            failures.append({"index": index, "path": str(path), "differences": differences})
    result = {"inputs": len(inputs), "swift_outputs": swift_outputs, "same_bytes": matches,
              "identical_errors": identical_errors, "failures": failures}
    if dump:
        result["svg"] = svg
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--swift", required=True, type=Path)
    parser.add_argument("--rust", required=True, type=Path)
    parser.add_argument("--telegram", type=Path)
    parser.add_argument("--out", type=Path)
    parser.add_argument("--host-modules", type=Path, help="Mirror modules registered by the Swift host without loading its prelude")
    parser.add_argument("--dump", action="store_true")
    parser.add_argument("--generated", action="store_true")
    parser.add_argument("--samples", choices=["skins", "mockups"])
    parser.add_argument("--swift-test-literals", action="store_true", help="Compile static Loom inputs extracted from Swift tests")
    parser.add_argument("--standalone", action="store_true")
    parser.add_argument("paths", type=Path, nargs="*")
    args = parser.parse_args()
    if args.host_modules and args.telegram:
        parser.error("--telegram already supplies the host modules")
    if args.samples and (not args.telegram or args.paths or args.generated or args.swift_test_literals):
        parser.error("--samples uses --telegram and its own inputs")
    paths = [p.resolve() for p in args.paths] or (screens(args.telegram) if args.telegram and not args.samples and not args.swift_test_literals else [])
    if args.standalone:
        if args.telegram:
            parser.error("--standalone uses an engine-only profile")
        paths.extend(standalone(Path(__file__).resolve().parents[2]))
    if (not paths and not args.generated and not args.samples and not args.swift_test_literals) or any("\n" in str(p) for p in paths):
        parser.error("supply source files or --telegram <checkout>")
    with tempfile.TemporaryDirectory() as temporary:
        out = args.out or Path(temporary)
        if args.out:
            out.mkdir()
        if args.swift_test_literals:
            paths.extend(swift_test_inputs(Path(__file__).resolve().parents[2], out / "swift-test-inputs"))
        if args.generated:
            paths.extend(generated(out / "generated"))
        if args.samples == "skins":
            paths.extend(skin_samples(args.telegram, out / "samples"))
        if args.samples == "mockups":
            paths.extend(sorted(p.resolve() for p in (args.telegram / "mockups").glob("*.loom")))
        if not paths:
            parser.error("no inputs found")
        (out / "inputs.json").write_text(json.dumps([str(p) for p in paths]))
        swift, rust = out / "swift", out / "rust"
        reference(args.swift, swift, paths, args.telegram, args.dump, args.samples == "mockups")
        modules = args.telegram / "packages/LoomTelegram/Sources/LoomTelegram/Resources/modules" if args.telegram else (args.host_modules or "-")
        command = [args.rust, rust, swift / "profile" if args.telegram else "-", modules]
        env = os.environ.copy()
        env.pop("LOOM_DUMP", None)
        if args.dump:
            env["LOOM_DUMP"] = "1"
        subprocess.run(command, env=env, input="".join(f"{p}\n" for p in paths).encode(), check=True, timeout=60 * len(paths))
        result = compare(swift, rust, paths, args.dump)
        (out / "result.json").write_text(json.dumps(result, indent=2))
        print(f"{result['same_bytes']}/{len(paths)} identical binaries, {len(result['failures'])} differences")
        if args.dump:
            svg = result["svg"]
            print(f"{sum(item['same_bytes'] for item in svg)}/{len(svg)} identical binaries with SVG")
        for failure in result["failures"][:10]:
            print(failure)
        return int(bool(result["failures"]))


if __name__ == "__main__":
    sys.exit(main())
