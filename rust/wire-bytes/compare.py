import argparse
import base64
import os
import random
import re
import struct
import subprocess
import zlib
from pathlib import Path

parser = argparse.ArgumentParser(description="Give Rust and Swift the same bytes and compare every result and refusal.")
parser.add_argument("out", type=Path, help="directory for build products and the Swift reference driver")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
root = crate.parents[1]
reference = out / "main.swift"
reference.write_text(r"""import Foundation

struct Walker {
    var scanner: LoomJSONScanner
    let options: Int
    var output: [UInt8] = []

    mutating func record(_ kind: UInt8, _ content: [UInt8] = []) {
        output += [kind] + little(UInt64(scanner.cursor)) + content
    }

    mutating func value(_ depth: Int) -> Bool {
        let numbers = [LoomJSONScanner.NumberMode.exact, .exactIntegers, .safeIntegers][options & 3]
        switch scanner.readValueStart(allowContainers: depth > 0, numbers: numbers, rejectLeadingBOM: options & 8 != 0) {
        case .invalid: return false
        case .null: record(110)
        case let .bool(flag): record(98, [flag ? 1 : 0])
        case let .string(text): record(115, Array(text.utf8))
        case let .number(.int(value)): record(105, little(UInt64(bitPattern: Int64(value))))
        case let .number(.double(value)): record(100, little(value.bitPattern))
        case .array: return members(depth, 93, false)
        case .object: return members(depth, 125, true)
        }
        return true
    }

    mutating func members(_ depth: Int, _ close: UInt8, _ hasKeys: Bool) -> Bool {
        record(close)
        if scanner.take(close) { return true }
        while true {
            if hasKeys {
                guard let text = scanner.readString(rejectLeadingBOM: options & 8 != 0) else { return false }
                record(115, Array(text.utf8))
                guard scanner.consumeMemberSeparator() else { return false }
            }
            guard value(depth - 1), let ended = scanner.consumeContainerEnd(close, allowTrailingComma: options & 4 != 0) else { return false }
            if ended {
                record(close)
                return true
            }
        }
    }
}

func little<Word: FixedWidthInteger>(_ word: Word) -> [UInt8] { withUnsafeBytes(of: word.littleEndian) { Array($0) } }

func answer(_ kind: UInt8, _ option: Int, _ bytes: [UInt8]) -> [UInt8]? {
    switch kind {
    case 122: return LoomInflater.zlib(bytes, expected: option)
    case 114: return LoomInflater.raw(bytes[...], expected: option)
    case 115: return LoomZstandard.frames(bytes[...], expected: option)
    case 98: return LoomBase64.decode(String(decoding: bytes, as: UTF8.self)).map { [UInt8]($0) }
    case 116: return LoomWireBytes.text(bytes[...]).map { Array($0.utf8) }
    case 106:
        var walker = Walker(scanner: LoomJSONScanner(bytes, skipBOM: option & 16 != 0), options: option)
        walker.scanner.skipWhitespace()
        guard walker.value(40) else { return nil }
        walker.scanner.skipWhitespace()
        return walker.scanner.isAtEnd ? walker.output : nil
    case 99: return little(LoomInflater.crc32(bytes[...])) + little(LoomInflater.adler32(bytes)) + little(XXHash64.digest(bytes, bytes.indices))
    case 109: return LoomWireSHA256.hmac(key: Array(bytes[..<option]), message: Array(bytes[option...]))
    default:
        var hasher = LoomWireSHA256.Hasher(), digests = LoomWireSHA256.digest(bytes)
        for start in stride(from: 0, to: bytes.count, by: option) {
            hasher.update(bytes[start..<min(bytes.count, start + option)])
            digests += hasher.finalize()
        }
        return digests
    }
}

let input = [UInt8](try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var output: [UInt8] = [], cursor = 0
while cursor < input.count {
    let option = Int(truncatingIfNeeded: LoomWireBytes.u64(input, at: cursor + 1))
    let start = cursor + 13
    let count = input[(cursor + 9)..<start].reversed().reduce(0) { $0 << 8 | Int($1) }
    if let result = answer(input[cursor], option, Array(input[start..<(start + count)])) {
        output += little(UInt32(result.count)) + result
    } else {
        output += little(UInt32.max)
    }
    cursor = start + count
}
try Data(output).write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
""")
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"))
suffix = ".exe" if os.name == "nt" else ""
swift_program = out / f"swift-reference{suffix}"
rust_program = out / "target" / "release" / "examples" / f"compare{suffix}"
modules = sorted((root / "Sources/LoomWireBytes").glob("*.swift"))
subprocess.run([os.environ.get("SWIFTC", "swiftc"), "-O", "-package-name", "loom", "-module-cache-path", out / "modules", *modules, reference,
                "-o", swift_program], check=True, cwd=out)
subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "compare"], env=env, check=True)

rng = random.Random(1951)
cases = {}
UNSEEN = [-(1 << 63), -1, 0, (1 << 31) - 1, 1 << 34, (1 << 63) - 1]

def add(kind, option, data):
    cases[(kind, option, bytes(data))] = None

def damage(kind, option, data, bits=range(8)):
    add(kind, option, data)
    add(kind, option, data + b"\0")
    for end in range(len(data)):
        add(kind, option, data[:end])
        for bit in bits:
            add(kind, option, data[:end] + bytes([data[end] ^ 1 << bit]) + data[end + 1:])
        for value in (0, 255, rng.randrange(256)):
            add(kind, option, data[:end] + bytes([value]) + data[end + 1:])

def raw_size(data):
    reader = zlib.decompressobj(-15)
    try:
        return len(reader.decompress(data))
    except zlib.error:
        return rng.randrange(400)

def add_raw(data):
    size = raw_size(data)
    for expected in (size, size + 1, size - 1):
        add(b"r", expected, data)

def damage_raw(data):
    for end in range(len(data)):
        add_raw(data[:end])
        for bit in range(8):
            add_raw(data[:end] + bytes([data[end] ^ 1 << bit]) + data[end + 1:])

class Bits:
    def __init__(self):
        self.value = self.count = 0

    def add(self, value, count):
        self.value |= value << self.count
        self.count += count
        return self

    def code(self, value, count):
        return self.add(int(format(value, f"0{count}b")[::-1], 2), count) if count else self

    def bytes(self):
        return self.value.to_bytes((self.count + 7) // 8, "little")

def codes(lengths):
    code, result = 0, {}
    for length in range(1, 16):
        for symbol, count in enumerate(lengths):
            if count == length:
                result[symbol] = code & (1 << length) - 1, length
                code += 1
        code <<= 1
    return result

def split_lengths(count, longest):
    parts = [1, 1]
    while len(parts) < count:
        places = [place for place, length in enumerate(parts) if length < longest]
        place = rng.choice(places[-3:] if rng.random() < 0.7 else places)
        parts[place] += 1
        parts.append(parts[place])
    return parts

def dynamic_block(literal_lengths, distance_lengths, symbols, meta_lengths=(5,) * 13 + (4, 4, 5, 5, 4, 3)):
    order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
    stream = Bits().add(5, 3).add(len(literal_lengths) - 257, 5).add(len(distance_lengths) - 1, 5).add(15, 4)
    for place in order:
        stream.add(meta_lengths[place], 3)
    meta = codes(meta_lengths)
    for length in [*literal_lengths, *distance_lengths]:
        stream.code(*meta.get(length, (0, 1)))
    literals, distances = codes(literal_lengths), codes(distance_lengths)
    for symbol, length_bits, distance, distance_bits in symbols:
        if symbol not in literals or symbol > 256 and distance not in distances:
            continue
        stream.code(*literals[symbol])
        if symbol > 256:
            stream.add(length_bits, max(0, (symbol - 261) // 4) if symbol < 285 else 0)
            stream.code(*distances[distance]).add(distance_bits, max(0, distance // 2 - 1))
    return stream.code(*literals.get(256, (0, 1))).bytes()

inflater_tests = (root / "Tests/LoomGameTests/LoomInflaterTests.swift").read_text()
for text in re.findall(r'private let \w+ = "([A-Za-z0-9+/=]+)"', inflater_tests):
    data = base64.b64decode(text)
    size = raw_size(data[2:-4])
    damage(b"z", size, data)
    damage_raw(data[2:-4])
    for expected in UNSEEN:
        add(b"z", expected, data)

contents = [b"", b"a", b"abc" * 5, bytes(300), rng.randbytes(70), bytes(rng.choice(b"etaoin ") for _ in range(900)),
            b"".join(struct.pack("<I", index * index // 9) for index in range(120))]
large = [bytes(200_000), rng.randbytes(70_000), bytes(rng.choice(b"etaoin shrdlu") for _ in range(300_000)),
         b"".join(rng.randbytes(rng.randrange(1, 9)) * rng.randrange(1, 60) for _ in range(3000))]
for content in contents + large:
    for level, strategy in ((0, 0), (1, 0), (6, 0), (9, 0), (9, 2), (9, 3), (9, 4)):
        for width in (15, 9):
            packer = zlib.compressobj(level, zlib.DEFLATED, width, 8, strategy)
            half = len(content) // 2
            data = packer.compress(content[:half]) + packer.flush(rng.choice([1, 2, 3])) + packer.compress(content[half:]) + packer.flush()
            for expected in (len(content), len(content) + 1, len(content) - 1, *UNSEEN):
                add(b"z", expected, data)
            if len(data) < 260:
                damage(b"z", len(content), data)
                damage_raw(data[2:-4])
            for _ in range(40):
                place = rng.randrange(len(data))
                add_raw(data[2:place] + rng.randbytes(1) + data[place + 1:-4])

patterns = [(rng.randbytes(distance) * length)[:length] for distance in range(1, 60) for length in (700, 40_000)]
for content in patterns + [bytes(8 << 20)]:
    for expected in (len(content), len(content) + 1, len(content) - 1):
        add(b"z", expected, zlib.compress(content, 9))

for round in range(6000):
    literal_count, distance_count = rng.randrange(257, 289), rng.randrange(1, 33)
    literal_lengths = split_lengths(rng.randrange(2, 200), rng.randrange(9, 16))
    literal_lengths += [0] * (literal_count - len(literal_lengths))
    rng.shuffle(literal_lengths)
    distance_lengths = split_lengths(rng.randrange(2, distance_count + 1), 15) if distance_count > 2 else [rng.randrange(3)]
    distance_lengths += [0] * (distance_count - len(distance_lengths))
    rng.shuffle(distance_lengths)
    if literal_lengths[256] == 0 and rng.random() < 0.9:
        place = next(place for place, length in enumerate(literal_lengths) if length)
        literal_lengths[256], literal_lengths[place] = literal_lengths[place], 0
    if round % 5 == 0:
        chosen = rng.choice([literal_lengths, distance_lengths])
        chosen[rng.randrange(len(chosen))] = rng.randrange(16)
    used = [symbol for symbol, length in enumerate(literal_lengths) if length and symbol != 256]
    small = [symbol for symbol in used if symbol < 256] or [0]
    symbols = [(rng.choice(small if step < 30 else used), rng.getrandbits(5) & 1, rng.randrange(distance_count), 0) for step in range(rng.randrange(60))]
    add_raw(dynamic_block(literal_lengths, distance_lengths, symbols))
for _ in range(20000):
    add_raw(rng.randbytes(rng.randrange(1, 40)))

def little(value, count):
    return (value & (1 << count * 8) - 1).to_bytes(count, "little")

def block(kind, size, content, is_last=True):
    return little(size << 3 | kind << 1 | is_last, 3) + content

def frame(blocks, descriptor=0, header=b"\x58"):
    return b"\x28\xB5\x2F\xFD" + bytes([descriptor]) + header + blocks

def packed(*content):
    return block(2, len(content), bytes(content))

def add_frame(size, data, bits=range(8)):
    for expected in (size, size + 1, size - 1, size * 2, *UNSEEN):
        add(b"s", expected, data)
        add(b"s", expected, data + data)
    damage(b"s", size, data, bits)

zstandard_tests = (root / "Tests/LoomGameTests/LoomZstandardTests.swift").read_text()
for size, text in re.findall(r'\((\d+), 0x\w+, "([A-Za-z0-9+/=]+)"\)', zstandard_tests) + re.findall(r'cellsFrame = ()"([A-Za-z0-9+/=]+)"', zstandard_tests):
    data, size = base64.b64decode(text), int(size or 96)
    add_frame(size, data)
    if data[4] & 4:
        add_frame(size, data[:4] + bytes([data[4] & ~4]) + data[5:-4])
for size, data in [
    (4, frame(block(1, 4, b"\0"))), (4, frame(block(1, 4, b"\0"), 1, b"\x58\0")), (4, frame(block(1, 4, b"\0"), 0x20, b"\4")),
    (1024, frame(block(1, 1024, b"\0"), 0, b"\0")), (1025, frame(block(1, 1025, b"\0"), 0, b"\0")), (131073, frame(block(1, 131073, b"\0"))),
    (4, frame(packed(1 << 3, 65, 1, 0x54, 1, 0, 0, 1))), (3, frame(packed(0, 1, 0x54, 0, 1, 0, 3))), (1, frame(packed(1 << 3, 65, 0))),
    (4, frame(packed(1 << 3, 65, 1, 0x54, 1, 2, 0, 5))), (131072, frame(packed(1 << 3, 6, 1, 0x54, 1, 0, 52, 0xFC, 0xFF, 1))),
    (400, frame(block(1, 400, b"\7"), 0x40, b"\x58" + little(144, 2))), (400, frame(block(1, 400, b"\7"), 0xC0, b"\x58" + little(400, 8))),
    (400, frame(block(1, 400, b"\7"), 0xE0, little(-1, 8))), (0, little(0x184D2A50, 4) + little(5, 4) + b"hello"), (0, frame(block(0, 0, b""))),
    (1025, frame(packed(*little(1025 << 4 | 3 << 2 | 1, 3), 9, 0), 0, b"\0")), (1, frame(packed(0x13, 0x40, 0, 1, 0))),
    (5000, frame(packed(*little(5000 << 4 | 3 << 2, 3), *rng.randbytes(5000), 0))),
]:
    add_frame(size, data) if len(data) < 100 else add(b"s", size, data)
try:
    from compression import zstd
except ImportError:
    zstd = None
if zstd:
    for content in contents + large:
        for level in (-5, 1, 3, 9, 19):
            for checksum in (0, 1):
                options = {zstd.CompressionParameter.compression_level: level, zstd.CompressionParameter.checksum_flag: checksum}
                data = zstd.compress(content, options=options)
                for expected in (len(content), len(content) + 1, len(content) - 1):
                    add(b"s", expected, data)
                if len(data) < 300:
                    damage(b"s", len(content), data)
                for _ in range(60):
                    place = rng.randrange(len(data))
                    add(b"s", len(content), data[:place] + rng.randbytes(1) + data[place + 1:])
    for content in patterns + [bytes(8 << 20)]:
        for level in (1, 19):
            add(b"s", len(content), zstd.compress(content, level))
for _ in range(20000):
    add(b"s", rng.randrange(300), frame(packed(*rng.randbytes(rng.randrange(1, 40)))))

for count in [*range(140), 5551, 5552, 5553, 70_000]:
    for data in (rng.randbytes(count), b"\xFF" * count):
        add(b"c", 0, data)
        for piece in (1, 7, 63, 64, 65, 300) if count < 1000 else (4096,):
            add(b"h", piece, data)
        add(b"m", rng.randrange(count + 1), data)
        text = base64.b64encode(data)
        add(b"b", 0, text)
        if count < 40:
            for place in range(len(text)):
                for letter in (*b"=-_ A/\0", 0x7F):
                    add(b"b", 0, text[:place] + bytes([letter]) + text[place + 1:])
                add(b"b", 0, text[:place] + "é".encode() + text[place + 2:])
                add(b"b", 0, text[:place])
for length in range(6):
    for value in range(5 ** length):
        add(b"b", 0, bytes(b"AB/=\n"[value // 5 ** place % 5] for place in range(length)))

documents = [rb'{"a":[1,-0,0.5,1e3,-1.25E-2],"b\n\u00e9\ud83d\ude00":{"c":null,"d":true,"e":false},"":"\"\\\/\b\f\r\t"}', b'\xEF\xBB\xBF [ 1 , 2 , ] ',
             '["é漢😀","\u007f\u0080\u07ff\u0800\ud7ff\ue000\uffff\U00010000\U0010ffff"]'.encode(), b'"\xEF\xBB\xBFx"', rb'"\ufeffx"', b"[" * 41 + b"]" * 41,
             rb'"\ud800"', rb'"\udc00"', rb'"\ud83d\ud83d"', rb'"\uD83D\u0041"', b"[1,,2]", b'{"a" 1}', b"[1}", b"nul", b"[01]", b"[+1]", b"[.5]", b"[1.]"]
documents += (path.read_bytes() for path in sorted((root / "Tests/Fixtures").glob("*.json")) if path.stat().st_size < 400_000)
for data in documents:
    for options in range(32):
        if options & 3 < 3:
            add(b"j", options, data)
            if len(data) < 200:
                damage(b"j", options, data, range(8) if options in (0, 21) else ())
for high in range(0x80, 0x100):
    for low in (0x22, 0x7F, 0x80, 0x8F, 0x90, 0x9F, 0xA0, 0xBF, 0xC0):
        for tail in (b"", b"\x80", b"\x80\x80", b"\xBF\x22"):
            add(b"j", 0, b'"' + bytes([high, low]) + tail + b'"')
            add(b"j", 0, b'"\\n' + bytes([high, low]) + tail + b'"')
            add(b"t", 0, bytes([high, low]) + tail)
numbers = ["9223372036854775807", "9223372036854775808", "18446744073709551615", "18446744073709551616", "9007199254740993", "9999999999999999",
           "10000000000000000", "0.1", "1.7976931348623157", "1.7976931348623159", "4.9406564584124654", "2.4703282292062327", "0", "0.0", "123456789012345678901234567890", "0.30000000000000004"]
numbers += ["".join(rng.choices("0123456789", k=rng.randrange(1, 25))).lstrip("0") + rng.choice(["", ".0", "." + "".join(rng.choices("0123456789", k=rng.randrange(1, 25)))]) for _ in range(3000)]
exponents = ["", "e0", "e-1", "E+1", "e5", "e18", "e19", "e-19", "e22", "e23", "e-22", "e-23", "e308", "e309", "e-308", "e-324", "e-325", "e99999", "e-100001", "e99999999999999999999"]
for index, number in enumerate(numbers):
    for sign in ("", "-"):
        for exponent in exponents if index < 16 else rng.sample(exponents, 3):
            for mode in range(3):
                add(b"j", mode, f"{sign}{number}{exponent}".encode())

cases = list(cases)
accepted = 0
for start in range(0, len(cases), 100_000):
    batch = cases[start:start + 100_000]
    (out / "cases").write_bytes(b"".join(kind + struct.pack("<qI", option, len(data)) + data for kind, option, data in batch))
    answers = []
    for name, program in (("swift", swift_program), ("rust", rust_program)):
        subprocess.run([program, out / "cases", out / name], check=True)
        data, cursor, results = (out / name).read_bytes(), 0, []
        while cursor < len(data):
            size, = struct.unpack_from("<I", data, cursor)
            cursor += 4
            results.append(None if size == 0xFFFFFFFF else data[cursor:cursor + size])
            cursor += 0 if size == 0xFFFFFFFF else size
        answers.append(results)
    swift, rust = answers
    if not len(batch) == len(swift) == len(rust):
        raise SystemExit("A program returned an incomplete batch")
    for case, expected, actual in zip(batch, swift, rust):
        if expected != actual:
            raise SystemExit((case, expected, actual))
        accepted += expected is not None
print(f"{len(cases)} inputs, {accepted} accepted, {len(cases) - accepted} refused, zero differences")
