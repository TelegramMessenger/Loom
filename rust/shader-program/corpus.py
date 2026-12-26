import base64
from pathlib import Path
import re
import subprocess

root = Path(__file__).resolve().parents[2]
tests = root / "Tests/LoomTests"


def fixtures():
    language = (tests / "ShaderLanguageTests.swift").read_text(encoding="utf-8")
    machine = (tests / "ShaderMachineTests.swift").read_text(encoding="utf-8")
    random = (tests / "ShaderMachineRandomTests.swift").read_text(encoding="utf-8")
    maker = random[random.index("private struct Dice"):random.index("final class ShaderMachineRandomTests")]
    language = language[:language.index("    #if os(macOS)")]
    language = re.sub(r"    static let packageRoot = .*", '    static let packageRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)', language)
    language = language.replace("if let program = try? LoomShaderProgram(value: v) {",
                                'print("mutation", stored(v).base64EncodedString())\n            if let program = try? LoomShaderProgram(value: v) {')
    language = language.replace('let metal = program.metalSource(name: "edge")',
                                'print("edge", stored(program.value).base64EncodedString())\n        let metal = program.metalSource(name: "edge")')
    machine = machine[:machine.index("    private func chain")]
    desktop = (root / "Devkit/desktop/Tests/LoomDesktopTests/DocumentShaderTests.swift").read_text(encoding="utf-8")
    generator = desktop[desktop.index("    private struct Rng"):desktop.index("    private func picture")]
    generator = "enum Desktop {\n" + generator + """
    static func capturePrograms() throws {
        var writer = Writer(rng: Rng(state: 2728))
        for i in 0..<120 {
            let name = "random" + String(i)
            _ = try capture(writer.source(name), name: name)
        }
    }
}
"""
    code = generator + maker + "\n" + language + "}\n" + machine + "}\n"
    code = code.replace("LoomShaderLanguage.compile(", "capture(")
    code = code.replace(": XCTestCase", "")
    names = re.findall(r"func (test\w+)\(\) throws", machine)
    calls = ["Desktop.capturePrograms()", "l.testWGSLFixturesAreCurrent()", "l.testLoopsBecomeCountedLoops()",
             "l.testOpenLoopsKeepTheSmallestLimitTheirBoundGives()", "l.testImplicitConversionsBecomeExplicit()",
             "l.testDecoderRejectsMalformedProgramsWithoutCrashing()", "l.testSharedEmitterCoversAllTargetEdgeCases()"]
    calls += ["m." + n + "()" for n in names]
    return code + "\nfunc fixtures() throws {\nlet l = ShaderLanguageTests(), m = ShaderMachineTests()\ntry " + "\ntry ".join(calls) + "\n}\n"


def documents():
    pattern = r"LOOM_(?:FILL|MATERIAL|PLACE|INSTANCE|(?:COLOR|DISTORTION|LAYER)_EFFECT)\s*\(\s*(\w+)\s*\)\s*\{"
    files = subprocess.check_output(["git", "grep", "-l", "-E", r"LOOM_[A-Z_]+[[:space:]]*\(", "--",
                                     "*.loom", "*.md", "*Tests*.swift", "Sources/LoomFuzz/FuzzShader.swift"], cwd=root)
    for file in files.decode().splitlines():
        text = (root / file).read_text(encoding="utf-8").replace(r'\"', '"').replace(r"\n", "\n")
        if file.endswith("DocumentShaderTests.swift"):
            unpack = re.search(r'let unpack = "([^"]+)"', text)[1]
            glow = re.search(r'let glow = "([^"]+)"', text)[1]
            text = text.replace(r"\(unpack)", unpack)
            text = re.sub(r'\\\(glow\.replacingOccurrences\(of: "PLACE", with: "([^"]+)"\)\)',
                          lambda m: glow.replace("PLACE", m[1]), text)
        if file.endswith("ShaderCodeTests.swift"):
            for body in re.findall(r'let (?:numbers|subscripts|colors) = "([^"]+)"', text):
                yield file, "fill", "LOOM_FILL(fill) {\n" + body + "\n}"
        if file.endswith("LoomLayerHostTests.swift"):
            text = text.replace(r"\(name)", "test")
        for match in re.finditer(pattern, text):
            depth = 1
            for end in range(match.end(), len(text)):
                depth += (text[end] == "{") - (text[end] == "}")
                if not depth:
                    start = match.start()
                    source = text[start:end+1]
                    before = text[:start].rsplit('"""', 1)[-1].rsplit('"', 1)[-1].strip()
                    if before.startswith(("static ", "constant ", "float", "int ", "bool ", "uint ", "half")):
                        source = before + "\n" + source
                    if "\\(" not in source:
                        yield file, match[1], source
                    break


def sources(swift, items):
    lines = [name.encode() + b" " + base64.b64encode(source.encode()) for _, name, source in items]
    results = subprocess.check_output([swift, "sources"], input=b"\n".join(lines) + b"\n", cwd=root).splitlines()
    for item, result in zip(items, results, strict=True):
        yield item, base64.b64decode(result) if result != b"!" else None
