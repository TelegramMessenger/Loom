import argparse
import base64
import os
from pathlib import Path
import subprocess
import time

parser = argparse.ArgumentParser(description="Replay the Swift soundFile and audioPayload input generators against both release readers.")
parser.add_argument("build", type=Path, help="output of compare.py")
parser.add_argument("--swift-tree", type=Path, help="independent Loom checkout containing the original fuzzer")
generation = parser.add_mutually_exclusive_group()
generation.add_argument("--prepare-only", action="store_true", help="compile the original Swift input generator and exit")
generation.add_argument("--generator", type=Path, help="use an already built Swift input generator")
parser.add_argument("--seconds", type=int, default=3600)
parser.add_argument("--seed", type=int, default=360)
parser.add_argument("--first", type=int, default=0)
args = parser.parse_args()
if args.seconds <= 0 or args.first < 0 or not 0 <= args.seed < 2**64:
    parser.error("seconds must be positive, first nonnegative and seed a UInt64")
out = args.build.resolve()
swift_tree = (args.swift_tree or Path(__file__).resolve().parents[2]).resolve()
fuzzer = swift_tree / "Sources/LoomFuzz"
source = (fuzzer / "Fuzz.swift").read_text()
sound = (fuzzer / "FuzzSound.swift").read_text()
rng = source[source.index("public struct LoomFuzzRng"):source.index("public enum LoomFuzz")]
mutate = source[source.index("    static func mutate(_"):source.index("    static let tokens =")]
payload = source[source.index("        case .audioPayload:") + len("        case .audioPayload:"):source.index("        case .gltf: return mutateGLTF")]
sound = sound[sound.index("extension LoomFuzz"):sound.index("    static func executeSound")] + "}\n"
payload = payload.replace("LoomAudioPayload(sampleRate: 8000, channels: channels, frames: 12, samples: samples).encoded()", "encoded(channels, samples)")
driver = """import Foundation
""" + rng + """
enum LoomFuzz {
    static func encoded(_ channels: Int, _ samples: [Float]) -> Data {
        var bytes = Data([84,71,65,49,1,0,UInt8(channels),0,64,31,0,0,12,0,0,0])
        for value in samples {
            for shift in [0,8,16,24] { bytes.append(UInt8(truncatingIfNeeded: value.bitPattern >> shift)) }
        }
        return bytes
    }
    static func payloadInput(_ rng: inout LoomFuzzRng, iteration: Int) -> Data {
""" + payload + "    }\n" + mutate + "}\n" + sound + """
let args = CommandLine.arguments
let seed = UInt64(args[1])!, first = Int(args[2])!, count = Int(args[3])!
for i in first..<(first + count) {
    var sound = LoomFuzzRng(seed: seed, iteration: i)
    var pcm = sound
    print("s " + LoomFuzz.soundInput(&sound, iteration: i).base64EncodedString())
    print("p " + LoomFuzz.payloadInput(&pcm, iteration: i).base64EncodedString())
}
"""
directory = out / "fuzz"
directory.mkdir(exist_ok=True)
(directory / "main.swift").write_text(driver)
suffix = ".exe" if os.name == "nt" else ""
generator = directory / ("generate" + suffix)
if args.generator:
    generator = args.generator.resolve()
    if not generator.is_file():
        parser.error(f"generator does not exist: {generator}")
else:
    subprocess.run([os.getenv("SWIFTC", "swiftc"), "-O", "-j", "6", "-module-cache-path", out / "modules", directory / "main.swift", "-o", generator], check=True, cwd=directory)
if args.prepare_only:
    print(generator)
    raise SystemExit(0)
programs = [out / ("swift-reference" + suffix), out / "target/release/examples" / ("compare" + suffix)]
index = args.first
accepted = refused = 0
start = time.monotonic()
next_progress = start + 60
print(f"seed {args.seed}, first iteration {index}, duration {args.seconds}s", flush=True)
while time.monotonic() - start < args.seconds:
    cases = subprocess.check_output([generator, str(args.seed), str(index), "32"], text=True).splitlines()
    if len(cases) != 64:
        raise RuntimeError("generator returned an incomplete batch")
    rows = [[], []]
    for case in cases:
        mode, encoded = case.split(" ", 1)
        hex_input = base64.b64decode(encoded, validate=True).hex()
        for policy in range(3):
            rows[0].append(f"{mode} {policy} {encoded}\n")
            rows[1].append(f"{mode} {policy} {hex_input}\n")
    results = []
    for program, lines in zip(programs, rows):
        process = subprocess.run([program], input="".join(lines), capture_output=True, text=True)
        replies = process.stdout.splitlines()
        if process.returncode or len(replies) != len(lines):
            (directory / "failed-batch.txt").write_text("".join(rows[0]))
            raise SystemExit(f"{program.name} exited {process.returncode} in batch {index}; inputs in {directory}")
        results.append(replies)
    for i, (ref, new) in enumerate(zip(*results)):
        expected = ref if ref.startswith("!") else base64.b64decode(ref, validate=True).hex()
        if expected != new:
            case = cases[i // 3]
            mode, encoded = case.split(" ", 1)
            (directory / "difference.input").write_bytes(base64.b64decode(encoded))
            raise SystemExit(f"difference at iteration {index+i//6}, mode {mode}, policy {i%3}; input in {directory}")
        if ref.startswith("!"):
            refused += 1
        else:
            accepted += 1
    index += 32
    now = time.monotonic()
    if now >= next_progress:
        print(f"{now-start:.1f}s, {accepted+refused} comparisons, next iteration {index}", flush=True)
        next_progress = now + 60
print(f"{time.monotonic()-start:.1f}s, {index-args.first} iterations, {accepted} accepted, {refused} refused, zero differences", flush=True)
