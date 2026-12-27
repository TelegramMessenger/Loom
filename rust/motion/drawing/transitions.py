import itertools
import random
import sys
import shutil
import os
import subprocess
from pathlib import Path

here = Path(__file__).resolve().parent
crate = here.parent
sources = crate.parents[1] / "Sources"
out = Path(sys.argv[1]).resolve()
out.mkdir(parents=True, exist_ok=True)

def read(path):
    return "\n".join(s for s in (sources / path).read_text().splitlines() if not s.startswith("import Loom")) + "\n"

def between(text, start, end):
    return text[text.index(start):text.index(end, text.index(start))]

core = read("LoomCore/Motion.swift")
transition = read("LoomCore/Transition.swift")
renderer = read("LoomUI/Renderer/Transitions.swift")
animation = read("LoomUI/Renderer/Animations.swift")
fixture = (here / "transition.swift.in").read_text()
header, run = fixture.split("    func sample(")
source = "\n".join(["#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif",
    read("LoomCoreAnimation/ResidualCurve.swift"), read("LoomCoreAnimation/Timing.swift"),
    between(core,"public enum LoomTiming:", "    public static func parse") + "}",
    between(core,"public typealias LoomCurve", "    private static func spread") + "}",
    "public enum LoomSpringCurve {" + between(core, "    static func settling(mass:", "    public func remaining(at time:") + "}",
    between(read("LoomCore/HostedMotion.swift"),"package struct LoomSlide","public struct LoomHostedMotion"),
    between(transition,"public struct LoomTransition", "public extension Element {"),
    transition[transition.index("private extension Substring"):],
    between(transition,"public enum LoomExit", "    public init?(_ element: Element, root:") + "}",
    read("LoomCore/SideMotion.swift"), read("LoomCore/EntranceTracks.swift"),
    between(animation,"protocol Blended","extension CGSize"), between(animation,"final class Pace","extension Track where"),
    header, between(renderer,"    struct Pose", "    private struct Leaving"),
    between(renderer, "    private func enter(_ e:", "    private func siblings"),
    between(renderer, "    private func departure", "\n}\n"), "    func sample(" + run,
])
reference = out / "main.swift"
reference.write_text(source)
swift = out / "swift-transition"
command = ["swiftc", "-O", "-whole-module-optimization", "-package-name", "Drawing", reference, "-o", swift]
if os.getenv("FW_LANE"):
    sys.path.insert(0, str(Path(shutil.which("fw")).resolve().parent))
    from fwlib import build, slots
    build.heavy(slots.current(), command, "element-transition-reference", cwd=out)
else:
    subprocess.run(command, check=True)
subprocess.run(["cargo", "build", "--offline", "--release", "-j", "5", "--example", "element_transition", "--target-dir", out / "rust"], cwd=crate, check=True)
modes = ["", "none", "fade", "opacity", "grow", "shrink", "springGrow", "springShrink", "softGrow", "softGrowHold", "softShrink", "nativeSoftGrow", "nativeSoftShrink", "slideRight", "slideLeftFade", "slideBottom", "slideTopFade", "slideLeading", "slide", "scale", "pop", "bounce", "unknown"]
extras = ["", "+x4+y-7", "+blur40/0.25+below", "/0.5/linear+x3", "@0.9/0.4/spring+blur7", "//easeOutCirc+lift", "@0/0/linear", "+xinf+y-0", "+blurNaN"]
rng = random.Random(4044)
inputs = [f"{name}{extra}|{rng.choice(modes)}{rng.choice(extras)}" for name, extra in itertools.product(modes,extras)]
extremes = ["-0", "0", "-0.5", "1.7976931348623157e308", "5e-324", "inf", "-inf", "nan", "-9223372036854775808", "9223372036854775807"]
for value in extremes:
    for form in ["grow@{}|shrink", "fade/{}/linear|fade", "slideRight+x{}|slideLeft", "fade+blur{}/0.4|shrink+blur9", "softGrow|springShrink@{}"]:
        inputs.append(form.format(value))
for _ in range(1600):
    enter, leave = rng.choices(modes, k=2)
    inputs.append(f"{enter}@{rng.random():.17g}/{rng.random():.17g}/linear+x{rng.randint(-130000,130000)}|{leave}{rng.choice(extras)}")
data = ("\n".join(inputs)+"\n").encode()
outputs = [subprocess.check_output([runner],input=data).splitlines() for runner in (swift, out/"rust/release/examples/element_transition")]
samples = 8
expected = samples * len(inputs)
for engine, rows in zip(("Swift", "Rust"), outputs):
    if len(rows) != expected:
        sys.exit(f"{engine} returned {len(rows)} transition poses, expected {expected}")
for i, (a,b) in enumerate(zip(*outputs)):
    if a != b:
        sys.exit(f"input {inputs[i//samples]!r} sample {i%samples}: Swift {a}, Rust {b}")
print(f"{len(outputs[0])} transition poses identical across {len(inputs)} interrupted transitions")
