import argparse
import base64
import collections
import hashlib
import json
import os
import random
import re
import subprocess
from pathlib import Path

from odd_cases import odd_cases

parser = argparse.ArgumentParser(description="Compare the Rust and the Swift check of signatures: the yes or no and the bytes of the record.")
parser.add_argument("out", type=Path, help="directory for build products and the Swift reference driver")
parser.add_argument("--random", type=int, default=40000, help="how many randomly damaged messages to compare")
parser.add_argument("--odd", action="store_true", help="compare the odd cases only and print every answer")
parser.add_argument("--time", type=int, metavar="REPEATS", help="measure the recorded signatures instead")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
root = crate.parents[1]
fixtures = root / "Tests/Fixtures"

driver = r"""
func decode(_ text: Substring) -> [UInt8] {
    let digits = text.utf8.map { $0 < 58 ? $0 - 48 : $0 - 87 }
    return stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] }
}
func check(_ kind: Substring, _ bytes: [[UInt8]]) -> String {
    let valid: Bool
    switch kind {
    case "message":
        valid = LoomCMSSignature.verify(Data(bytes[0]), digest: Data(bytes[1]), certificate: Data(bytes[2]))
        let record = LoomCMSSignerExtractor.record(Data(bytes[0]))
        return "\(valid) " + (record?.encoded.map { String(format: "%02x", $0) }.joined() ?? "")
    case "rsa":
        valid = LoomCMSSignature.integers(bytes[2]).map { RSASignature.verify(bytes[0], digest: bytes[1], modulus: $0.0, exponent: $0.1) } ?? false
    default:
        let curve: SignatureCurve = kind == "p256" ? .p256 : kind == "p384" ? .p384 : .p521
        valid = LoomCMSSignature.integers(bytes[0]).map { curve.verify(r: $0.0, s: $0.1, digest: bytes[1], point: bytes[2]) } ?? false
    }
    return "\(valid) "
}
let repeats = CommandLine.arguments.count > 1 ? Int(CommandLine.arguments[1])! : 1
while let line = readLine() {
    let fields = line.split(separator: " ", omittingEmptySubsequences: false)
    let bytes = fields.dropFirst().map(decode)
    let start = DispatchTime.now().uptimeNanoseconds
    var answer = ""
    for _ in 0..<repeats { answer = check(fields[0], bytes) }
    if repeats > 1 { answer = String(format: "%.2f", Double(DispatchTime.now().uptimeNanoseconds - start) / 1000 / Double(repeats)) }
    print(answer)
}
"""
names = ["LoomAssetWire/CMSVerifierProtocol", "LoomCMSVerifierServer/CMSSignature", "LoomCMSVerifierServer/CMSSignerExtractor",
         "LoomCMSVerifierServer/SignatureKey", "LoomCMSVerifierServer/CurveField"]
last_swift = "3036ee4ee97596c840deaa3f46f8a67f9654092d"
sources = {f"{name.split('/')[1]}.swift": subprocess.run(["git", "show", f"{last_swift}:Sources/{name}.swift"], cwd=root, encoding="utf-8", capture_output=True, check=True).stdout
           for name in names}
sources |= {path.name: path.read_text() for path in (root / "Sources/LoomWireBytes").glob("*.swift") if "LoomWireSHA256" in path.read_text()}
copies = []
for name, text in sources.items():
    copies.append(out / name)
    copies[-1].write_text(re.sub(r"^import Loom\w+\n", "", text, flags=re.M))
(out / "main.swift").write_text("import Dispatch\nimport Foundation\n" + driver)
suffix = ".exe" if os.name == "nt" else ""
swift = out / f"swift-reference{suffix}"
subprocess.run(["swiftc", "-O", "-swift-version", "5", "-package-name", "Loom", *copies, out / "main.swift", "-o", swift], check=True)
subprocess.run(["cargo", "build", "--locked", "--release", "--example", "compare", "--target-dir", out / "target"], cwd=crate, check=True)
rust = out / "target/release/examples" / f"compare{suffix}"

messages = json.loads((fixtures / "cms-signatures.json").read_text())
content = base64.b64decode(messages["digest"])
certificates = {name: base64.b64decode(value) for name, value in messages["certificates"].items()}
recorded = {name: (base64.b64decode(value["message"]), certificates[value["certificate"]]) for name, value in messages["messages"].items()}
cases = []


def add(group, kind, *fields):
    cases.append((group, " ".join([kind, *(field.hex() for field in fields)])))


def integer(value):
    value = value.lstrip(b"\0") or b"\0"
    value = b"\0" + value if value[0] >= 0x80 else value
    return b"\x02" + length(len(value)) + value


def length(count):
    if count < 0x80:
        return bytes([count])
    digits = count.to_bytes((count.bit_length() + 7) // 8, "big")
    return bytes([0x80 | len(digits)]) + digits


def pair(first, second):
    body = integer(first) + integer(second)
    return b"\x30" + length(len(body)) + body


def previous(value):
    return value[:-1] + bytes((byte - 1) & 0xff for byte in value[-1:])


def raw():
    for group in json.loads((fixtures / "wycheproof-signatures.json").read_text())["groups"]:
        for test in group["tests"]:
            digest = hashlib.sha256(base64.b64decode(test[1])).digest()
            yield group["algorithm"], base64.b64decode(test[2]), digest, base64.b64decode(group["key"])
    edges = json.loads((fixtures / "signature-edge-cases.json").read_text())
    for test in edges["p521"]:
        yield "p521", base64.b64decode(test[3]), base64.b64decode(test[2]), base64.b64decode(test[1])
    for test in edges["rsa"]:
        modulus, exponent, digest, signature = (base64.b64decode(value) for value in test[1:5])
        yield "rsa", signature, digest, pair(modulus, exponent)
    for test in json.loads((fixtures / "p256-edge-signatures.json").read_text()):
        r, s = bytes.fromhex(test["r"]), bytes.fromhex(test["s"])
        yield "p256", pair(r, s), bytes.fromhex(test["digest"]), bytes.fromhex(test["point"])


def damage(value, dice):
    value = bytearray(value)
    for _ in range(dice.choice([1, 1, 1, 2, 4])):
        at = dice.randrange(len(value)) if value else 0
        kind = dice.randrange(6)
        if kind == 0 and value:
            value[at] ^= 1 << dice.randrange(8)
        elif kind == 1:
            value.insert(at, dice.randrange(256))
        elif kind == 2 and value:
            del value[at]
        elif kind == 3 and value:
            value[at] = dice.choice([0, 1, 0x7f, 0x80, 0x81, 0x82, 0x83, 0x84, 0xff, 0x30, 0x31, 0x24, 0xa0, 0xa1])
        elif kind == 4:
            del value[at:]
        elif value:
            end = min(len(value), at + dice.randrange(1, 40))
            value[at:at] = value[at:end]
    return bytes(value)


for name, (message, certificate) in recorded.items():
    add("recorded", "message", message, content, certificate)
for title, message, certificate in odd_cases(recorded, content, random.Random(2)):
    add(title if args.odd else "odd cases", "message", message, content, certificate)
if args.odd:
    del cases[:len(recorded)]
elif args.time:
    for case in raw():
        add("recorded " + case[0], *case)
else:
    dice = random.Random(1)
    good = [name for name in recorded if name.startswith("good")]
    for name, (message, certificate) in recorded.items():
        for other in certificates.values():
            add("every certificate", "message", message, content, other)
        add("another digest", "message", message, content[::-1], certificate)
        add("a digest of another length", "message", message, content[:31], certificate)
    for name in good:
        message, certificate = recorded[name]
        for at in range(len(message)):
            add("cut message", "message", message[:at], content, certificate)
            add("changed byte of a message", "message", message[:at] + bytes([message[at] ^ 1 << at % 8]) + message[at + 1:], content, certificate)
            add("another byte in a message", "message", message[:at] + bytes([message[at] ^ 0xff]) + message[at + 1:], content, certificate)
        for at in range(len(certificate)):
            add("cut certificate", "message", message, content, certificate[:at])
            changed = certificate[:at] + bytes([certificate[at] ^ 1 << at % 8]) + certificate[at + 1:]
            add("changed byte of a certificate", "message", message, content, changed)
            add("changed byte in both certificates", "message", message.replace(certificate, changed), content, changed)
    for _ in range(args.random):
        message, certificate = recorded[dice.choice(list(recorded))]
        add("random damage", "message", damage(message, dice), content, certificate)
    for kind, signature, digest, key in raw():
        add("public vectors", kind, signature, digest, key)
        for _ in range(12):
            add("damaged signature", kind, damage(signature, dice), digest, key)
            add("damaged key", kind, signature, digest, damage(key, dice))
        if kind != "rsa":
            size = {"p256": 32, "p384": 48, "p521": 72}[kind]
            for count in range(size - 7, size + 3):
                add("digest of another length", kind, signature, digest.rjust(count, b"\0")[:count], key)
                add("digest of another length", kind, signature, digest.ljust(count, b"\0")[:count], key)
        add("last digit of the signature", kind, previous(signature), digest, key)
        add("last digit of the key", kind, signature, digest, previous(key))

text = "\n".join(line for _, line in cases) + "\n"
extra = [str(args.time)] if args.time else []
answers = [subprocess.run([program, *extra], input=text, text=True, capture_output=True, check=True).stdout.splitlines() for program in (swift, rust)]
assert len(answers[0]) == len(answers[1]) == len(cases)
records = {}
totals = collections.defaultdict(lambda: [0, 0, 0, 0, 0])
for (group, line), reference, answer in zip(cases, *answers):
    total = totals[group]
    total[0] += 1
    if args.time:
        total[1] += float(reference)
        total[2] += float(answer)
        continue
    total[1] += reference.startswith("true")
    records[group] = "record" if reference.split(" ")[1] else "no record"
    if reference != answer:
        yes, no = reference.split(" ")[0], answer.split(" ")[0]
        total[2 if (yes, no) == ("false", "true") else 3 if (yes, no) == ("true", "false") else 4] += 1
        if sum(sum(counts[2:]) for counts in totals.values()) <= 20:
            print(f"{group}: Swift {reference[:40]} Rust {answer[:40]}\n  {line[:3000]}")
for group, total in totals.items():
    if args.time:
        print(f"{group}: {total[0]} signatures, Swift {total[1] / total[0]:.1f} µs, Rust {total[2] / total[0]:.1f} µs")
    elif args.odd:
        print(f"{'yes' if total[1] else 'no'}, {records[group]}: {group}")
    else:
        print(f"{group}: {total[0]} compared, {total[1]} accepted by Swift, only Rust accepts {total[2]}, only Swift accepts {total[3]}, other record {total[4]}")
raise SystemExit(any(any(total[2:]) for total in totals.values()) and not args.time)
