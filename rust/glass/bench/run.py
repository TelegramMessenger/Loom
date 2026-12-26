import argparse
import hashlib
import math
import statistics
import subprocess
import tempfile
from pathlib import Path

BENCH = Path(__file__).resolve().parent
ROOT = BENCH.parents[2]
DEPENDENCIES = (
    "LoomCore",
    "LoomCoreAnimation",
    "LoomGeometry",
    "LoomGame",
    "LoomSIMD",
    "LoomPortableSIMD",
    "LoomWireBytes",
)
SCENARIOS = {"panel": 1, "motion": 64}


type Sample = tuple[int, list[float], int]


def run(command: list[str | Path]) -> None:
    subprocess.run(command, check=True)


def build_swift(args: argparse.Namespace, output: Path) -> str:
    if args.swift_release is not None:
        products = args.swift_release.resolve()
        objects = [products / (name + ".o") for name in DEPENDENCIES]
        missing = [str(path) for path in objects if not path.is_file()]
        if missing:
            raise SystemExit("Отсутствуют объекты Swift Release: " + ", ".join(missing))
        sources = [BENCH / "main.swift"]
        mode = "LoomCore Release"
    else:
        products = args.swift_debug.resolve()
        support = products / "LoomTests.so"
        if not support.is_file():
            raise SystemExit(
                "Нужен --swift-release или готовая Debug-сборка с LoomTests.so."
            )
        sources = []
        for name in ("GlassProgram.swift", "GlassProgramBuilder.swift"):
            source = ROOT / "Sources" / "LoomCore" / name
            target = output / name
            target.write_text("@testable import LoomCore\n" + source.read_text())
            sources.append(target)
        sources.append(BENCH / "main.swift")
        objects = [support]
        mode = "GlassProgramBuilder и GlassProgram -O, зависимости LoomCore Debug"
    run(
        [
            args.swiftc,
            "-O",
            "-whole-module-optimization",
            "-module-cache-path",
            output / "swift-cache",
            "-I",
            products,
            *sources,
            *objects,
            "-Xlinker",
            "-rpath",
            "-Xlinker",
            products,
            "-o",
            output / "swift",
        ]
    )
    return mode


def build_rust(output: Path) -> None:
    library = output / "libloom_glass.rlib"
    run(
        [
            "rustc",
            "--edition",
            "2024",
            "-O",
            "--crate-type",
            "rlib",
            "--crate-name",
            "loom_glass",
            BENCH.parent / "src" / "lib.rs",
            "-o",
            library,
        ]
    )
    run(
        [
            "rustc",
            "--edition",
            "2024",
            "-O",
            "--extern",
            f"loom_glass={library}",
            BENCH / "main.rs",
            "-o",
            output / "rust",
        ]
    )


def worker(command: list[str | Path], count: int) -> Sample:
    with tempfile.TemporaryFile(mode="w+t") as report:
        subprocess.run(command, stdout=report, check=True)
        report.seek(0)
        signature, peak, *samples = map(int, report.read().splitlines())
    if len(samples) != count:
        raise RuntimeError(f"Неверное число отсчётов для {command[0]}")
    samples.sort()
    p95 = samples[math.ceil(count * 0.95) - 1]
    timing: list[float] = [statistics.median(samples), p95, samples[-1]]
    return signature, timing, peak


def compare_outputs(reference: Path, actual: Path, name: str, frame_count: int) -> None:
    swift, rust = reference.read_bytes(), actual.read_bytes()
    if swift != rust:
        difference = next(
            (i for i, (left, right) in enumerate(zip(swift, rust)) if left != right),
            min(len(swift), len(rust)),
        )
        raise RuntimeError(
            f"{name}: первое отличие в байте {difference}, размеры {len(swift)} и {len(rust)}"
        )
    offset = 0
    sizes = []
    while offset < len(swift):
        size = int.from_bytes(swift[offset : offset + 4], "little")
        sizes.append(size)
        offset += size + 4
    if offset != len(swift) or len(sizes) != frame_count:
        raise RuntimeError(f"{name}: неверный размер или количество кадров")
    print(
        f"{name}: {frame_count} кадров, {sum(sizes)} байт программ, SHA-256 {hashlib.sha256(swift).hexdigest()}"
    )


def describe(lang: str, runs: list[Sample]) -> None:
    timings = [entry[1] for entry in runs]
    peaks = [entry[2] for entry in runs]
    medians = [run[0] / 1000 for run in timings]
    p95 = [run[1] / 1000 for run in timings]
    maximum = max(run[2] for run in timings) / 1000
    print(
        f"{lang:5}  median {statistics.median(medians):8.2f} мкс "
        f"[{min(medians):.2f}, {max(medians):.2f}]  "
        f"p95 {statistics.median(p95):8.2f} мкс [{min(p95):.2f}, {max(p95):.2f}]  "
        f"max {maximum:8.2f} мкс  RSS {statistics.median(peaks):.0f} КиБ "
        f"[{min(peaks)}, {max(peaks)}]"
    )


def benchmark(
    args: argparse.Namespace, output: Path, scenario: str, frame_count: int, cycles: int
) -> None:
    swift = output / "swift"
    rust = output / "rust"
    fixture = output / "fixture"
    reference = output / "swift.bin"
    actual = output / "rust.bin"
    run([swift, "export", scenario, fixture, reference])
    run([rust, "export", fixture, actual])
    compare_outputs(reference, actual, scenario, frame_count)
    warmups = args.warmup_cycles * frame_count
    samples = cycles * frame_count
    commands: dict[str, list[str | Path]] = {
        "Swift": [swift, "measure", scenario, str(warmups), str(samples)],
        "Rust": [rust, "measure", fixture, str(warmups), str(samples)],
    }
    if args.check_only:
        return
    results: dict[str, list[Sample]] = {language: [] for language in commands}
    for trial in range(args.pairs):
        order = list(commands) if trial % 2 == 0 else list(reversed(commands))
        for lang in order:
            results[lang].append(worker(commands[lang], samples))
        if results["Swift"][-1][0] != results["Rust"][-1][0]:
            raise RuntimeError(f"{scenario}: контрольные подписи прогонов различаются")
    print(f"{args.pairs} пар, {samples} замеров и {warmups} прогревов на процесс")
    for lang, runs in results.items():
        describe(lang, runs)


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Парный Linux-замер GlassProgramBuilder"
    )
    parser.add_argument("--swiftc", default="swiftc")
    products = parser.add_mutually_exclusive_group()
    products.add_argument("--swift-release", type=Path)
    products.add_argument(
        "--swift-debug",
        type=Path,
        default=ROOT / ".build" / "out" / "Products" / "Debug-linux-x86_64",
    )
    parser.add_argument("--pairs", type=int, default=5)
    parser.add_argument("--warmup-cycles", type=int, default=40)
    parser.add_argument("--cycles", type=int, default=120)
    parser.add_argument("--panel-cycles", type=int, default=7500)
    parser.add_argument("--check-only", action="store_true")
    args = parser.parse_args()
    if min(args.pairs, args.cycles, args.panel_cycles) < 1 or args.warmup_cycles < 0:
        parser.error("Пары и циклы должны быть положительными, прогрев допускает ноль.")

    with tempfile.TemporaryDirectory(prefix="loom-glass-") as directory:
        output = Path(directory)
        mode = build_swift(args, output)
        build_rust(output)
        print(f"Swift: {mode}. Rust: rustc -O.")
        for scenario, frame_count in SCENARIOS.items():
            cycles = args.panel_cycles if scenario == "panel" else args.cycles
            benchmark(args, output, scenario, frame_count, cycles)


if __name__ == "__main__":
    main()
