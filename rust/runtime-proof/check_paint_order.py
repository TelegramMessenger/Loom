import base64
from pathlib import Path
import subprocess
import sys
import tempfile

from replay import compare, host_environment, prepare


def check(recorder, session, source, expected, commands=None):
    with tempfile.TemporaryDirectory() as temp:
        folder = Path(temp)
        page = folder / "order.loom"
        bundle = folder / "bundle"
        page.write_text(source)
        if commands:
            page.with_suffix(".test.loom").write_text(commands)
        subprocess.run([recorder, "prepare", page, bundle], check=True)
        output = subprocess.run([recorder, "record", bundle], check=True, capture_output=True)
        if b"ASSERT " in output.stderr:
            raise ValueError(output.stderr.decode())
        ids, kinds = {}, {}
        layers = {}
        for line in output.stdout.decode().splitlines():
            step, path, key, data = line.split("\t")
            if key == "kind":
                kinds[step, path] = data
            if key == "id":
                ids[step, path] = base64.b64decode(data[1:]).decode()
            if key.startswith("display.") and data.startswith("[" + kinds[step, path] + ",") and ids[step, path]:
                layers.setdefault(step, []).append(ids[step, path])
        if len(layers) != int((bundle / "steps").read_text()) or any(order != expected for order in layers.values()):
            raise ValueError((layers, expected))
        result = dict(page=str(page), bundle=str(bundle))
        prepare(recorder, result, folder, folder / "telegram/profile")
        compare(session, folder, result, host_environment(recorder, bundle, folder))
        if not result["same"] or result["steps"] != len(layers):
            raise ValueError(result)


if __name__ == "__main__":
    recorder, session = (Path(arg).resolve() for arg in sys.argv[1:])
    check(recorder, session, r'''state shown = true
ZStack {
    for i in [1, 2] key i {
        if shown {
            Rect().frame(width: 10, height: 10).zIndex(3 - i).id("raised-\(i)")
            Rect().frame(width: 10, height: 10).id("plain-\(i)")
        }
    }
}
''', ["plain-1", "plain-2", "raised-2", "raised-1"])
    check(recorder, session, '''ZStack {
    Group {
        Rect().frame(width: 20, height: 20).zIndex(-1).id("inside")
        Rect().frame(width: 20, height: 20).id("also")
    }.zIndex(2)
    Rect().frame(width: 20, height: 20).zIndex(1).id("outside")
}
''', ["outside", "inside", "also"])
    check(recorder, session, r'''state items = [1, 2]
VStack {
    for item in items key item {
        Rect().frame(width: 30, height: 20).zIndex(item).id("row-\(item)")
    }.onMove { emit("moved", from, to) }
}
''', ["row-1", "row-2"], '''test "after the move" {
    move("row-1", to: 1)
    expectEvent("moved", args: [0, 1])
}
''')
