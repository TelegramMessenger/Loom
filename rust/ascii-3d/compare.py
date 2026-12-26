import argparse
import os
from pathlib import Path
import re
import subprocess

crate = Path(__file__).resolve().parent
repo = crate.parents[1]
sources = repo / "Sources"
portable = sources / "Loom3D/Portable"
tests = repo / "Tests/Loom3DPortableTests"


def section(path, start, end=None):
    text = path.read_text(encoding="utf-8")
    left = text.index(start)
    return text[left:text.index(end, left) if end else None]


def reference(out):
    def ascii_file(name):
        return portable / f"Ascii{name}3D.swift"

    config = ascii_file("Config")
    style = ascii_file("Style")
    source = [
        "import Foundation",
        section(sources / "LoomPortableSIMD/LoomPortableSIMD.swift", "@inlinable public func simd_min", "@inlinable public func simd_clamp"),
        (sources / "LoomGeometry/PrefixEnd.swift").read_text(encoding="utf-8"),
        section(portable / "Math3D.swift", "public typealias F3", "public typealias M4"),
        section(portable / "Math3D.swift", "extension Float {"),
        "enum Scene3DModel {", section(portable / "Scene.swift", "    static func rgb(", "    func tagId"), "}",
        section(config, "public typealias SceneGlyph3D", "    public init?("), "}",
        "extension Ascii3DConfig {", section(config, "    var asciiAerialRange", "    static func number"), "}",
        section(config, "struct AsciiGlyphSet"),
        section(style, "public enum AsciiNodeStyle", "    static func parse"), "}",
        section(style, "enum AsciiColor").replace("= cbrt(", "= cubeRoot("),
        section(ascii_file("Buffer"), "struct AsciiNodeSets", "    private(set) var sets"), "}",
        section(ascii_file("Grid"), "struct AsciiGrid3D", "    let cellPixels:"), "}",
        section(tests / "SceneStage.swift", "struct AsciiRandom", "extension LoomRuntime"),
    ]
    for name in ["Input", "Cells", "Edges"]:
        source.append(ascii_file(name).read_text(encoding="utf-8"))
    suites = []
    for name in ["AsciiCells3DTests", "AsciiFastPathTests", "AsciiReferenceTests"]:
        text = (tests / f"{name}.swift").read_text(encoding="utf-8")
        if name == "AsciiFastPathTests":
            text = text[:text.index("    func testPicture")] + text[text.index("    func testCells"):]
        if name == "AsciiReferenceTests":
            text = text[:text.index("    static func picture")] + "}"
        source.append(text.replace(".analyze(", ".capture(").replace("asciiEdges(input)", "captureEdges(input)"))
        suites += [f'run("{name}.{m}") {{ try {name}().{m}() }}' for m in re.findall(r"    func (test\w+)\(", text)]
    source.append((crate / "reference.swift").read_text(encoding="utf-8"))
    source += suites + ["finish()"]
    swift = out / "main.swift"
    contents = re.sub(r"(?m)^(?:@testable )?import (?:Loom\w+|XCTest)\n", "", "\n".join(source))
    binary = out / ("reference.exe" if os.name == "nt" else "reference")
    if not binary.exists() or not swift.exists() or swift.read_text(encoding="utf-8") != contents:
        swift.write_text(contents, encoding="utf-8")
        subprocess.run(["swiftc", "-O", "-wmo", "-num-threads", "4", str(swift), "-o", str(binary)], check=True)
    return binary


def main():
    parser = argparse.ArgumentParser(description="Compare portable Swift ASCII tables with Rust")
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(exist_ok=True, parents=True)
    swift = reference(out)
    env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"))
    subprocess.run(["cargo", "build", "--release", "--example", "compare", "-j", "4"], cwd=crate, env=env, check=True)
    rust = out / "target/release/examples" / ("compare.exe" if os.name == "nt" else "compare")
    corpus = out / "tables.bin"
    corpus.write_bytes(b"")
    subprocess.run([swift, corpus], check=True)
    with corpus.open("rb") as stream:
        subprocess.run([rust], stdin=stream, check=True)


if __name__ == "__main__":
    main()
