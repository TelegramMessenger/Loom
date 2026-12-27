from pathlib import Path
import json
import subprocess
import sys
import tempfile

from pixels import page, visible
from replay import prepare


def check(swift, native):
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        source = root / "recipients.loom"
        source.write_text('''state query = ""
state name = "Alice"
VStack(spacing: 0) {
    TokenField("Search", text: $query, tokens: []).frame(height: 30).fillWidth()
    TokenField("To", text: $name, tokens: []).frame(height: 30).fillWidth()
}
''')
        source.with_suffix(".mock.json").write_text(json.dumps(dict(
            width=340, height=60, scenarios={"rtl": {"direction": "rtl"}})))
        bundle = root / "bundles/0"
        folder = root / "projection/0"
        folder.mkdir(parents=True)
        subprocess.run([swift, "prepare", source, bundle], check=True)
        row = dict(page=str(source), recorded=True, bundle=str(bundle))
        prepare(swift, row, folder, root / "telegram/profile")
        result = page(row, swift, native, 120, root)
        if result["status"] != "equal" or not visible(result):
            raise ValueError(result)


if __name__ == "__main__":
    check(*map(Path, sys.argv[1:]))
