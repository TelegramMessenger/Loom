from pathlib import Path
import json
import subprocess
import sys
import tempfile

from pixels import page, visible
from replay import prepare


def check(swift, native, name, content, width):
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        source = root / f"{name}.loom"
        source.write_text(content)
        source.with_suffix(".mock.json").write_text(json.dumps(dict(
            width=width, height=24, scenarios={"rtl": {"direction": "rtl"}})))
        bundle = root / "bundles/0"
        folder = root / "projection/0"
        folder.mkdir(parents=True)
        subprocess.run([swift, "prepare", source, bundle], check=True)
        row = dict(page=str(source), recorded=True, bundle=str(bundle))
        prepare(swift, row, folder, root / "telegram/profile")
        result = page(row, swift, native, 120, root)
        if result["status"] != "equal" or not visible(result):
            raise ValueError(result)


def trailing_space(swift, native):
    check(swift, native, "space", '''state name = "Anna "
TextField("", text: $name).font(size: 14).frame(width: 160, height: 24)
''', 160)


def truncated_title(swift, native):
    check(swift, native, "title", '''VStack { Text(spans: [["text": "Icon", "size": 14]]).lineLimit(1).frame(width: 28, height: 24) }
''', 28)


if __name__ == "__main__":
    swift, native = map(Path, sys.argv[1:])
    trailing_space(swift, native)
    truncated_title(swift, native)
