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
        source = root / "slider.loom"
        source.write_text('''VStack(spacing: 0) {
    StepSlider(value: 1, steps: ["S", "M", "L", "XL"], markers: [11, 15]).frame(width: 240, height: 70)
    StepSlider(value: 0, steps: ["Off", "On"]).layoutDirection("leftToRight").frame(width: 240, height: 70)
}
''')
        source.with_suffix(".mock.json").write_text(json.dumps(dict(
            width=240, height=140, scenarios={"rtl": {"direction": "rtl"}})))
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
