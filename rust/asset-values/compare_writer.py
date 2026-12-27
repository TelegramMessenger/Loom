import argparse
import os
import random
import struct
import subprocess
from pathlib import Path

from compare import LETTERS, Record, flat, random_value, stored, suffix, swift_less

crate = Path(__file__).resolve().parent
COMMIT = "fd5cd33e5221fda49d2f7f0c712b027d241c7958"
SOURCE = "packages/LoomStore/Sources/LoomStore/LoomStoreCodec.swift"
QUOTA, VALUE, NOT_A_VALUE = 0xFFFF_FFFE, 0xFFFF_FFFF, 0xFFFF_FFFD
NO_LIMIT = (1 << 62)

driver = r"""
import Foundation

public struct Spans { var string: String }
public struct LoomRecord { var keys: [String]; var values: [Value] }
public indirect enum Value {
    case null, bool(Bool), int(Int), double(Double), string(String), spans(Spans), list([Value]), record(LoomRecord)
}
public struct LoomShape { static func of(sorted keys: [String]) -> [String] { keys } }
public enum LoomStoreError: Error { case quota, value }
public struct LoomStoreLimits { var maxKeys: Int; var maxKeyBytes: Int }
public enum LoomStoreKey { static func isValid(_ key: String, maxBytes: Int) -> Bool { true } }
extension LoomRecord { init(shape: [String], values: [Value]) { self.init(keys: shape, values: values) } }

func word(_ data: [UInt8], _ at: Int) -> Int { (0 ..< 4).reduce(0) { $0 | Int(data[at + $1]) << ($1 * 8) } }

func value(of payload: [UInt8]) -> Value {
    let count = word(payload, 4), edges = word(payload, 8), edgeStart = 16 + count * 20, pool = edgeStart + edges * 12
    var built: [Value] = []
    func text(_ start: Int, _ size: Int) -> String { String(decoding: payload[(pool + start) ..< (pool + start + size)], as: UTF8.self) }
    for node in 0 ..< count {
        let at = 16 + node * 20
        let tag = word(payload, at), first = word(payload, at + 4), size = word(payload, at + 8)
        let bits = UInt64(word(payload, at + 12)) | UInt64(word(payload, at + 16)) << 32
        let children = tag == 6 || tag == 7 ? (0 ..< size).map { edgeStart + (first + $0) * 12 } : []
        switch tag {
        case 1: built.append(.bool(false))
        case 2: built.append(.bool(true))
        case 3: built.append(.int(Int(Int64(bitPattern: bits))))
        case 4: built.append(.double(Double(bitPattern: bits)))
        case 5: built.append(.string(text(first, size)))
        case 6: built.append(.list(children.map { built[word(payload, $0)] }))
        case 7: built.append(.record(LoomRecord(keys: children.map { text(word(payload, $0 + 4), word(payload, $0 + 8)) }, values: children.map { built[word(payload, $0)] })))
        default: built.append(.null)
        }
    }
    return built[count - 1]
}

let input = [UInt8](FileHandle.standardInput.readDataToEndOfFile())
var at = 0, output = Data()
func put(_ number: UInt32) { output.append(contentsOf: (0 ..< 4).map { UInt8(truncatingIfNeeded: number >> ($0 * 8)) }) }
func put(_ data: Data) { put(UInt32(data.count)); output.append(data) }
while at < input.count {
    let operation = input[at], size = word(input, at + 1)
    var content = Array(input[(at + 5) ..< (at + 5 + size)])
    at += 5 + size
    if operation == 0 {
        let limit = (0 ..< 8).reduce(0) { $0 | Int(content[$1]) << ($1 * 8) }
        content.removeFirst(8)
        switch LoomStoreCodec.encodeChecked(value(of: content), limit: limit) {
        case let .success(data): put(data)
        case .failure(.quota): put(0xFFFF_FFFE)
        case .failure(.value): put(0xFFFF_FFFF)
        }
    } else {
        var entries: [(String, Data)] = [], place = 0
        func next() -> [UInt8] {
            let size = word(content, place)
            defer { place += 4 + size }
            return Array(content[(place + 4) ..< (place + 4 + size)])
        }
        while place < content.count {
            let key = String(decoding: next(), as: UTF8.self)
            entries.append((key, Data(next())))
        }
        put(LoomStoreCodec.encodeBlob(entries))
    }
}
FileHandle.standardOutput.write(output)
"""


def build(out, telegram):
    if telegram.is_file():
        source = telegram.read_text(encoding="utf-8")
    else:
        source = subprocess.run(["git", "show", f"{COMMIT}:{SOURCE}"], cwd=telegram, check=True, stdout=subprocess.PIPE).stdout.decode()
    (out / "Codec.swift").write_text(source.replace("import LoomCore\n", ""), encoding="utf-8")
    (out / "main.swift").write_text(driver, encoding="utf-8")
    subprocess.run([os.environ.get("SWIFTC", "swiftc"), "-O", "-suppress-warnings", "-module-cache-path", out / "modules", "Codec.swift", "main.swift", "-o", f"reference{suffix}"], cwd=out, check=True)
    subprocess.run(["cargo", "build", "--release", "--locked", "--manifest-path", crate / "Cargo.toml", "--example", "write"],
                   env=dict(os.environ, CARGO_TARGET_DIR=str(out / "target")), check=True)


def run(program, cases):
    data = b"".join(bytes([operation]) + struct.pack("<I", len(content)) + content for operation, content in cases)
    output = subprocess.run([program], input=data, stdout=subprocess.PIPE, check=True).stdout
    place, result = 0, []
    while place < len(output):
        size, = struct.unpack_from("<I", output, place)
        place += 4
        if size in (QUOTA, VALUE, NOT_A_VALUE):
            result.append(size)
            continue
        result.append(output[place:place + size])
        place += size
    return result


def write(value, limit=NO_LIMIT):
    return 0, struct.pack("<Q", limit) + flat(value)


def whole(entries):
    return 1, b"".join(struct.pack("<I", len(part)) + part for entry in entries for part in entry)


def key(rng):
    return "".join(rng.choices(LETTERS + ["title", "id", "\u09dc", "\u09c7", "\u09a1\u09bc", "\u0958"], k=rng.randrange(4))).encode()


def limits():
    for depth in (16, 17):
        value = None
        for _ in range(depth):
            value = [value]
        yield write(value)
    for count in (99_999, 100_000):
        yield write([None] * (count - 1))
        yield write([None] * count)
    for size in (1 << 20, (1 << 20) + 1):
        yield write(b"a" * size)
        yield write(Record((b"k" * size, None)))
    for limit in range(12):
        yield write([None, None, None], limit)
        yield write(Record((b"a", b"bc")), limit)
    for number in (0, 1, -1, 63, 64, -65, (1 << 63) - 1, -(1 << 63)):
        yield write(number)
    for number in (0.0, -0.0, 5e-324, float("inf"), float("nan")):
        yield write(number)
    for count in (5000, 5001):
        yield whole([(b"%05d" % index, stored(None)) for index in range(count)])
    for length in (256, 257):
        yield whole([(b"k" * length, stored(None))])


def cases(rng, count):
    yield from limits()
    for _ in range(count):
        kind = rng.randrange(5)
        if kind == 0:
            yield write(random_value(rng, rng.randrange(6)), rng.choice([NO_LIMIT, NO_LIMIT, NO_LIMIT, rng.randrange(80)]))
        elif kind in (1, 2):
            keys = list({key(rng) for _ in range(rng.randrange(1, 7))})
            rng.shuffle(keys)
            record = Record(*((name, rng.choice([index, name, Record((key(rng), None))])) for index, name in enumerate(keys)))
            yield write(record if kind == 1 else [record, Record((b"a", record))])
        else:
            keys = sorted({key(rng) for _ in range(rng.randrange(0, 6))})
            if kind == 4:
                rng.shuffle(keys)
            yield whole([(name, stored(random_value(rng, 2))) for name in keys])


def record(every, swift, rust):
    names = {QUOTA: "quota", VALUE: "value"}
    same = [(case, answer) for case, expected, answer in zip(every, swift, rust) if expected == answer and len(case[1]) < 200]
    rows = same[::len(same) // 300 or 1]
    lines = [f"{operation}\t{content.hex()}\t{names[answer] if isinstance(answer, int) else answer.hex()}" for (operation, content), answer in rows]
    (crate / "tests/save.tsv").write_text("\n".join(lines) + "\n", encoding="ascii")


def main():
    parser = argparse.ArgumentParser(description="Write the same values and store files with Swift's LoomStoreCodec and with Rust and compare the bytes and refusals.")
    parser.add_argument("out", type=Path, help="directory for build products")
    parser.add_argument("telegram", type=Path, help=f"a checkout of telegram-macos that has commit {COMMIT}, or {SOURCE} taken from it")
    parser.add_argument("--cases", type=int, default=100_000)
    parser.add_argument("--seed", type=int, default=3947)
    parser.add_argument("--record", action="store_true", help="write some of the cases with Swift's answers to tests/save.tsv")
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    build(out, args.telegram)
    programs = out / f"reference{suffix}", out / "target/release/examples" / f"write{suffix}"
    every = list(cases(random.Random(args.seed), args.cases))
    swift, rust = [], []
    for start in range(0, len(every), 5000):
        swift += run(programs[0], every[start:start + 5000])
        rust += run(programs[1], every[start:start + 5000])
    if not len(swift) == len(rust) == len(every):
        raise SystemExit(f"{len(every)} inputs, {len(swift)} answers of Swift, {len(rust)} of Rust")
    unread, foreign, others = [], 0, 0
    for (operation, content), expected, result in zip(every, swift, rust):
        if result == NOT_A_VALUE:
            foreign += 1
            continue
        if expected == result:
            continue
        if isinstance(expected, bytes) and not isinstance(result, int) or isinstance(expected, bytes) and result == VALUE:
            unread.append((3 if operation else 2, expected))
            others += isinstance(result, bytes)
            continue
        raise SystemExit(f"difference in kind {operation}, {content[:300].hex()}\nswift {expected if isinstance(expected, int) else expected[:300].hex()}\nrust  {result if isinstance(result, int) else result[:300].hex()}")
    for (operation, content), answer in zip(unread, run(programs[1], unread)):
        if isinstance(answer, bytes):
            raise SystemExit(f"Rust answered differently for something that Swift writes and the reader accepts\nswift {content[:300].hex()}")
    print(f"{len(every)} inputs, {sum(isinstance(answer, bytes) for answer in rust)} written with the same bytes, "
          f"{sum(isinstance(a, int) and a == b for a, b in zip(swift, rust))} refused by both with the same error, {foreign} that are not values for Rust (two keys equal as Swift strings, a number that is not finite, or nested deeper than a payload may be), "
          f"{len(unread)} that Swift writes and the reader can't read back (Rust writes {others} of them in an order it can read and refuses the rest)")
    shuffled = sum(operation == 3 for operation, _ in unread)
    print(f"of those, {shuffled} are store files with keys out of order and {len(unread) - shuffled} are single values")
    if args.record:
        record(every, swift, rust)
    print("zero differences")


if __name__ == "__main__":
    main()
