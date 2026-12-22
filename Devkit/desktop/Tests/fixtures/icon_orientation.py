import json
from pathlib import Path
import subprocess
import sys
import tempfile


desktop = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory() as output:
    subprocess.run([sys.executable, str(desktop / "sync-fixtures.py"), sys.argv[1], output], check=True)
    icons = json.loads((Path(output) / "assets/icons/icons.json").read_text(encoding="utf-8"))

expected = {
    "icon.callOutgoing": False,
    "icon.quickSwitcherAddAccount": False,
    "icon.joinGroupCallClose": True,
    "icon.glassClose": False,
    "icon.headerNext": True,
    "icon.affiliateNext": False,
}
actual = {name: icons[name].get("flip", False) for name in expected}
assert actual == expected, actual
