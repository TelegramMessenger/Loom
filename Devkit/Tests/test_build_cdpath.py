import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


DEVKIT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(os.name == "posix" and shutil.which("bash") and shutil.which("sh"),
                     "requires POSIX shells")
class BuildCDPATHTests(unittest.TestCase):
    def test_relative_build_scripts_use_their_own_checkout(self):
        scripts = (
            ("bash", "android/build.sh", "android"),
            ("bash", "desktop/package.sh", "gpui"),
            ("bash", "gpui/build.sh", "gpui"),
            ("sh", "gpui/demo/build.sh", "gpui"),
        )
        with tempfile.TemporaryDirectory() as work:
            root = Path(work).resolve()
            checkout, shadow = root / "checkout", root / "shadow"
            for tree in (checkout, shadow):
                for name in [*(script for _, script, _ in scripts), "desktop/package-library.py"]:
                    target = tree / "Devkit" / name
                    target.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy(DEVKIT / name, target)
            tools = root / "bin"
            tools.mkdir()
            log = root / "cargo-directory"
            cargo = tools / "cargo"
            cargo.write_text('#!/bin/sh\npwd -P > "$LOOM_TEST_LOG"\nexit 42\n', encoding="utf-8")
            cargo.chmod(0o755)
            environment = {
                **os.environ,
                "HOME": str(root),
                "CDPATH": str(shadow),
                "PATH": f"{tools}{os.pathsep}{os.environ['PATH']}",
                "LOOM_TEST_LOG": str(log),
                "LOOM_ANDROID_SCREEN": "demo",
            }
            for shell, script, expected in scripts:
                with self.subTest(script=script):
                    if log.exists():
                        log.unlink()
                    result = subprocess.run(
                        [shell, f"Devkit/{script}"], cwd=checkout,
                        env=environment, capture_output=True, text=True, check=False,
                    )
                    self.assertNotEqual(result.returncode, 0)
                    self.assertTrue(log.exists(), result.stderr)
                    self.assertEqual(Path(log.read_text().strip()), checkout / "Devkit" / expected)
