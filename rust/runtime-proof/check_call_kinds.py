import json
from pathlib import Path
import subprocess
import sys
import tempfile

from replay import compare, host_environment, prepare


def check(recorder, session):
    with tempfile.TemporaryDirectory() as temp:
        folder = Path(temp)
        page = folder / "overloads.loom"
        bundle = folder / "bundle"
        page.write_text('''import api
state result = 0
on send() { api.save(1) }
on save() {
    let answer = await api.save(2)
    result = answer
}
Text("\\(result)")
''')
        functions = [dict(name="api.save", parameters=["id"], optional=0, kind=kind,
                          access="public", summary="Save") for kind in ("action", "async")]
        page.with_suffix(".libraries.json").write_text(json.dumps(
            dict(name="api", summary="API", functions=functions)))
        page.with_suffix(".mock.json").write_text(json.dumps(
            dict(libraries={"api.save": {"sequence": [1, 42]}})))
        page.with_suffix(".test.loom").write_text('''test "save and await" {
    handle("send")
    handle("save")
    expectCall("api.save", count: 2)
    expect(result == 42)
}
test "await and save" {
    handle("save")
    handle("send")
    expectCall("api.save", count: 2)
    expect(result == 1)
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
