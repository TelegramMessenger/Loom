from pathlib import Path
import subprocess
import sys
import tempfile

from replay import compare, host_environment, prepare


def check(recorder, session):
    with tempfile.TemporaryDirectory() as temp:
        folder = Path(temp)
        page = folder / "pager.loom"
        bundle = folder / "bundle"
        page.write_text('''state page = 0
VStack {
    Pager(selection: $page) {
        Text("A").frame(width: 320, height: 80)
        Text("B").frame(width: 320, height: 80)
    }.frame(width: 320, height: 80).id("pager")
}
''')
        page.with_suffix(".test.loom").write_text('''test "scroll between pages" {
    scroll(240, id: "pager")
    expect(element("pager").scrollOffset == 240)
    scroll(to: 80, id: "pager")
    expect(element("pager").scrollOffset == 80)
    expect(page == 0)
}
''')
        subprocess.run([recorder, "prepare", page, bundle], check=True)
        reference = subprocess.run([recorder, "record", bundle], check=True, capture_output=True)
        if b"ASSERT " in reference.stderr:
            raise ValueError(reference.stderr.decode())
        result = dict(page=str(page), bundle=str(bundle))
        prepare(recorder, result, folder, folder / "telegram/profile")
        compare(session, folder, result, host_environment(recorder, bundle, folder))
        if not result["same"] or result["steps"] != int((bundle / "steps").read_text()):
            raise ValueError(result)


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
