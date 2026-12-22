import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "loom-check.sh"


class LoomCheck(unittest.TestCase):
    def test_relative_paths_given_to_loomc(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work).resolve()
            for folder in ("widget", "profile", "other/widget", "other/profile", "-widget", "-profile", "-"):
                (root / folder).mkdir(parents=True)
            for folder in ("widget", "-widget", "-"):
                (root / folder / "counter.test.loom").touch()
            for library in ("profile/host.json", "-profile/host.json", "-host.json", "-/host.json"):
                (root / library).touch()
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
            for folder, profile, library in (
                ("widget", "profile", "profile/host.json"),
                ("-widget", "profile", "profile/host.json"),
                ("widget", "-profile", "profile/host.json"),
                ("widget", "profile", "-profile/host.json"),
                ("widget", "profile", "-host.json"),
                ("-", "-", "-/host.json"),
            ):
                with self.subTest(folder=folder, profile=profile, library=library):
                    log.write_text("")
                    subprocess.run(
                        ["bash", str(SCRIPT), folder, "--profile", profile,
                         "--library", library],
                        cwd=root, env=environment, check=True,
                    )
                    args = ["--profile", str(root / profile),
                            "--library", str(root / library), "--trust", "user"]
                    self.assertEqual(
                        [json.loads(line) for line in log.read_text().splitlines()],
                        [[command, str(root / folder), *args] for command in ("check", "test")],
                    )


if __name__ == "__main__":
    unittest.main()
