import pathlib
import subprocess
import sys
import tempfile

FILES = "/tmp/b 東京.txt,/tmp/a.png"
CASES = {
    "drop in order": (["--drop", "210,90," + FILES], ["outer(true)", "inner(true, 2)", "DROPPED", "inner(false, 2)", "outer(false)"]),
    "outer only": (["--drop", "210,20," + FILES], ["outer(true)", "outer(false)"]),
    "leave": (["--drag", "210,90," + FILES], ["outer(true)", "inner(true, 2)", "inner(false, 2)", "outer(false)"]),
    "text only": (["--drop", "210,250," + FILES], []),
    "one after another": (["--drag", "210,90,/tmp/x", "--drag", "210,90,/tmp/y,/tmp/z"],
                          ["outer(true)", "inner(true, 1)", "inner(false, 1)", "outer(false)", "inner(true, 2)", "inner(false, 2)"]),
}


def main(app):
    folder = pathlib.Path(app)
    program = next(p for p in (folder / "LoomDesktop.exe", folder / "LoomDesktop") if p.exists())
    screen = pathlib.Path(__file__).with_name("drop.loom")
    failed = False
    with tempfile.TemporaryDirectory() as work:
        for name, (steps, expected) in CASES.items():
            command = [program, screen, "--verbose", "--size", "420x400", *steps, "--shot", pathlib.Path(work, "shot.png")]
            trace = subprocess.run(command, stderr=subprocess.PIPE, timeout=120, check=True).stderr.decode("utf-8")
            found = [line.split("event ", 1)[1] for line in trace.splitlines() if "event " in line]
            paths = FILES.split(",")
            found = ["DROPPED" if e.startswith("dropped(") and "files" in e and 0 < e.find(paths[0]) < e.find(paths[1]) else e for e in found]
            failed |= found != expected
            print("same" if found == expected else "DIFFERENT", name, *found)
    return failed


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.exit(main(sys.argv[1]))
