import argparse
import gzip
import json
import os
import shutil
import struct
import subprocess
import tempfile
import threading
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack, contextmanager
from pathlib import Path

from first_causes import first_cause, page_name


@contextmanager
def capture(command, timeout, env, source=None):
    with tempfile.TemporaryFile() as errors:
        process = subprocess.Popen(command, stdin=subprocess.PIPE if source else subprocess.DEVNULL,
                                   stdout=subprocess.PIPE, stderr=errors, env=env)
        failures = []

        def feed():
            try:
                with process.stdin as pipe, gzip.open(source, "rb") as archive:
                    shutil.copyfileobj(archive, pipe)
            except BrokenPipeError:
                pass
            except (OSError, EOFError) as exc:
                failures.append(exc)

        feeder = threading.Thread(target=feed) if source else None
        if feeder:
            feeder.start()
        expired = threading.Event()

        def stop():
            expired.set()
            process.kill()

        timer = threading.Timer(timeout, stop)
        timer.start()
        try:
            yield process.stdout
            code = process.wait()
            if feeder:
                feeder.join()
            if failures:
                raise ValueError(f"projection input: {failures[0]}")
            if code != 0:
                raise ValueError(f"{command[0].name} capture failed")
        except (ValueError, OSError) as exc:
            if expired.is_set():
                raise ValueError(f"{command[0].name} capture exceeded {timeout}s") from exc
            try:
                process.wait(timeout=0.1)
            except subprocess.TimeoutExpired:
                raise exc
            errors.seek(0)
            detail = errors.read(1024).decode(errors="replace").strip()
            if detail:
                raise ValueError(f"{exc}: {detail}") from exc
            raise
        finally:
            timer.cancel()
            process.kill()
            process.stdout.close()
            process.wait()
            if feeder:
                feeder.join()
            timer.join()


def read(stream, count, side, step):
    data = stream.read(count)
    if len(data) != count:
        raise ValueError(f"incomplete {side} pixel stream at checkpoint {step}")
    return data


def compare(left, right, steps, scale, sizes):
    varied = 0
    for step in range(steps):
        frames = []
        for side, stream in (("Swift", left), ("Rust", right)):
            magic, index, factor, width, height = struct.unpack("<4sIIII", read(stream, 20, side, step))
            if magic != b"LPX1" or index != step or factor != scale:
                raise ValueError(f"{side} frame header at step {step}")
            if not (0 < width <= 8192 and 0 < height <= 8192 and width * height <= 16777216):
                raise ValueError(f"{side} dimensions at step {step}: {width}x{height}")
            frames.append((width, height))
        if frames[0] != frames[1]:
            return dict(status="different", step=step, swiftSize=frames[0], rustSize=frames[1])
        width, height = frames[0]
        if scale == 1:
            sizes.append((width, height))
        elif step < len(sizes) and any(abs(a - 2 * b) > 1 for a, b in zip(frames[0], sizes[step])):
            raise ValueError(f"inconsistent 2x dimensions at step {step}")
        first_pixel = None
        solid = True
        for y in range(0, height, 32):
            length = min(32, height - y) * width * 4
            a, b = read(left, length, "Swift", step), read(right, length, "Rust", step)
            if first_pixel is None:
                first_pixel = a[:4]
            if solid and a.count(first_pixel) != length // 4:
                solid = False
            if a != b:
                pos = next(i for i in range(length) if a[i] != b[i]) // 4
                offset = pos * 4
                return dict(status="different", step=step, x=pos % width, y=y + pos // width,
                            swiftRGBA=list(a[offset:offset+4]), rustRGBA=list(b[offset:offset+4]))
        varied += not solid
    if left.read(1) or right.read(1):
        raise ValueError("extra pixel frames")
    return dict(status="equal", steps=steps, nonuniformFrames=varied)


def page(row, swift, rust, timeout, corpus):
    bundle = Path(row["bundle"])
    result = dict(page=row["page"], bundle=str(bundle), status="unavailable")
    if not row["recorded"]:
        return dict(result, recorded=False, error=row.get("error", "bundle was not recorded"))
    try:
        steps = int((bundle / "steps").read_text())
        scripts = json.loads((bundle / "script.json").read_text())["scripts"]
        if not 0 < steps == sum(1 + len(s["steps"]) for s in scripts):
            raise ValueError("invalid expected frame count")
    except (OSError, ValueError, KeyError) as exc:
        return dict(result, error=str(exc))
    directory = corpus / "projection" / bundle.name
    profile = corpus / "telegram/profile"
    env = dict(os.environ, TZ="UTC", LC_ALL="C", SWIFT_DETERMINISTIC_HASHING="1")
    if profile.parent in Path(row["page"]).parents or "/Devkit/desktop/fixtures/" in row["page"]:
        env["LOOM_PROOF_PROFILE"] = str(profile)
        env["LOOM_PROOF_STRINGS"] = str(directory.parent / "strings")
    if (directory / "clusters").is_file():
        env["LOOM_PROOF_CLUSTERS"] = str(directory / "clusters")
    sizes = []
    for scale in (1, 2):
        try:
            with ExitStack() as stack:
                source = directory / "steps.gz"
                right = stack.enter_context(capture([rust, bundle, directory / "hosts", str(scale)], timeout, env, source))
                if not right.peek(1):
                    raise ValueError("Rust emitted no frame")
                left = stack.enter_context(capture([swift, "pixels", bundle, str(scale)], timeout, env))
                outcome = compare(left, right, steps, scale, sizes)
                if outcome["status"] == "different":
                    raise Difference(outcome)
            result[str(scale)] = outcome
        except Difference as exc:
            result[str(scale)] = exc.args[0]
        except (OSError, EOFError, ValueError) as exc:
            result[str(scale)] = dict(status="unavailable", error=str(exc))
    statuses = {result[s]["status"] for s in ("1", "2")}
    result["status"] = "different" if "different" in statuses else "equal" if statuses == {"equal"} else "unavailable"
    return result


class Difference(Exception):
    pass


def select_pages(rows, previous, causes):
    with previous.open() as source:
        prior = {page_name(row["page"]): row for row in map(json.loads, source)
                 if row.get("recorded") is not False}
    selected = []
    missing = set(causes)
    for row in rows:
        if not row["recorded"]:
            continue
        old = prior.get(page_name(row["page"]))
        if old is None:
            raise ValueError(f"no prior result for {row['page']}")
        label = first_cause(old, Path(row["bundle"]))
        if label in causes:
            selected.append(row)
            missing.discard(label)
    if missing:
        raise ValueError(f"no pages for {', '.join(sorted(missing))}")
    return selected


def main():
    parser = argparse.ArgumentParser()
    for name in ("manifest", "swift", "rust", "output"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--picture-catalog", type=Path, default=os.environ.get("LOOM_PROOF_PICTURE_CATALOG"))
    parser.add_argument("--cause", action="append", help="exact first-causes.tsv label, repeat for multiple groups")
    parser.add_argument("--previous", type=Path, help="prior full pixel results JSONL for --cause")
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--timeout", type=int, default=240)
    args = parser.parse_args()
    if bool(args.cause) != bool(args.previous):
        parser.error("use --cause with --previous RESULTS.jsonl")
    if args.picture_catalog is not None:
        catalog = args.picture_catalog.resolve()
        if not all((catalog / variant).is_dir() for variant in ("day", "night")):
            parser.error("picture catalog must contain day and night directories")
        os.environ["LOOM_PROOF_PICTURE_CATALOG"] = str(catalog)
    if args.swift.samefile(args.rust):
        parser.error("the pixel proof requires independent Swift and Rust executables")
    if args.timeout < 1:
        parser.error("timeout must be positive")
    if not 1 <= args.jobs <= 5:
        parser.error("jobs must be between 1 and 5")
    counts = dict(equal=0, different=0, unavailable=0)
    unrecorded = nonuniform = 0
    swift, rust = args.swift.resolve(), args.rust.resolve()
    corpus = args.manifest.resolve().parent

    def run(row):
        return page(row, swift, rust, args.timeout, corpus)

    with args.manifest.open() as source:
        rows = list(map(json.loads, source))
    if args.cause:
        try:
            rows = select_pages(rows, args.previous, args.cause)
        except ValueError as error:
            parser.error(str(error))
    with args.output.open("x", buffering=1) as output, ThreadPoolExecutor(args.jobs) as workers:
        for result in workers.map(run, rows):
            print(json.dumps(result, ensure_ascii=False), file=output)
            counts[result["status"]] += 1
            if result.get("recorded") is False:
                unrecorded += 1
            elif result["status"] == "equal" and all(result[s]["nonuniformFrames"] for s in ("1", "2")):
                nonuniform += 1
    total = sum(counts.values()) - unrecorded
    print(f'{nonuniform}/{total} recorded pages equal at both scales with nonuniform drawing, '
          f'{counts["equal"] - nonuniform} equal without visible drawing at both scales, {counts["different"]} different, '
          f'{counts["unavailable"] - unrecorded} unavailable, {unrecorded} inputs not recorded')
    return 0 if nonuniform and nonuniform == len(rows) else 1


if __name__ == "__main__":
    raise SystemExit(main())
