import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "loom-check.sh"


class LoomCheck(unittest.TestCase):
    def test_find_failure_makes_the_check_fail(self) -> None:
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            for name, status in (("find", 2), ("loomc", 0)):
                command = root / name
                command.write_text(f"#!/bin/sh\nexit {status}\n", encoding="utf-8")
                command.chmod(0o755)
            environment = {
                **os.environ,
                "PATH": f"{root}{os.pathsep}{os.environ['PATH']}",
                "LOOMC": str(root / "loomc"),
            }
            result = subprocess.run(
                ["bash", str(SCRIPT), str(root)],
                env=environment,
                check=False,
            )
            self.assertNotEqual(result.returncode, 0)

    def test_cdpath_does_not_change_the_paths_given_to_loomc(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work).resolve()
            for folder in ("widget", "profile", "other/widget", "other/profile"):
                (root / folder).mkdir(parents=True)
            (root / "widget/counter.test.loom").touch()
            (root / "profile/host.json").touch()
            log = root / "args.jsonl"
            loomc = root / "loomc"
            loomc.write_text(
                "#!/usr/bin/env python3\n"
                "import json, os, sys\n"
                "with open(os.environ['LOOM_TEST_LOG'], 'a') as log:\n"
                "    log.write(json.dumps(sys.argv[1:]) + '\\n')\n"
            )
            loomc.chmod(0o755)
            environment = {
                **os.environ,
                "CDPATH": f"other{os.pathsep}.",
                "LOOMC": str(loomc),
                "LOOM_TEST_LOG": str(log),
            }
            subprocess.run(
                ["bash", str(SCRIPT), "widget", "--profile", "profile",
                 "--library", "profile/host.json"],
                cwd=root, env=environment, check=True,
            )
            args = ["--profile", str(root / "profile"),
                    "--library", str(root / "profile/host.json"),
                    "--trust", "user"]
            self.assertEqual(
                [json.loads(line) for line in log.read_text().splitlines()],
                [[command, str(root / "widget"), *args] for command in ("check", "test")],
            )


if __name__ == "__main__":
    unittest.main()
