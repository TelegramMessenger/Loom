import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import bench

BENCH = Path(__file__).resolve().with_name("bench.py")


class BenchmarkProjection(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.bundle = self.root / "list"
        self.bundle.mkdir()
        self.hosts = self.bundle / "hosts"
        self.projection = self.bundle / "projection"
        self.hosts.write_bytes(b"original hosts")
        self.projection.write_bytes(b"original projection")

    def run_bench(self, recorder):
        return subprocess.run(
            [sys.executable, "-B", BENCH, "--prepared", "--bundles", self.root,
             "--rust", sys.executable, "--recorder", recorder],
            cwd=self.root, capture_output=True, timeout=30,
            env=dict(os.environ, PYTHONDONTWRITEBYTECODE="1"),
        )

    def assert_original(self):
        self.assertEqual((self.hosts.read_bytes(), self.projection.read_bytes()),
                         (b"original hosts", b"original projection"))
        self.assertEqual({path.name for path in self.bundle.iterdir()}, {"hosts", "projection"})

    def test_missing_recorder_preserves_prepared_files(self):
        result = self.run_bench(self.root / "absent-recorder")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"FileNotFoundError", result.stderr)
        self.assert_original()

    def test_failed_recorder_after_partial_output_preserves_prepared_files(self):
        (self.root / "project").write_text(
            'import sys\nfrom pathlib import Path\n'
            'assert Path(sys.argv[2]).read_bytes() == b""\n'
            'Path(sys.argv[2]).write_bytes(b"partial hosts")\n'
            'sys.stdout.buffer.write(b"partial projection")\n'
            'sys.stdout.flush()\n'
            'sys.exit(7)\n',
            encoding="utf-8",
        )
        result = self.run_bench(sys.executable)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"returned non-zero exit status 7", result.stderr)
        self.assert_original()

    def test_failed_first_recording_does_not_leave_partial_files(self):
        self.hosts.unlink()
        self.projection.unlink()
        (self.root / "project").write_text(
            'import sys\nfrom pathlib import Path\n'
            'Path(sys.argv[2]).write_bytes(b"partial hosts")\n'
            'sys.stdout.buffer.write(b"partial projection")\nsys.exit(7)\n',
            encoding="utf-8",
        )
        result = self.run_bench(sys.executable)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"returned non-zero exit status 7", result.stderr)
        self.assertEqual(list(self.bundle.iterdir()), [])

    def test_successful_recording_reaches_all_five_measurements(self) -> None:
        (self.root / "project").write_text(
            'import sys\nfrom pathlib import Path\n'
            'assert Path(sys.argv[2]).read_bytes() == b""\n'
            'Path(sys.argv[2]).write_bytes(b"fresh hosts")\n'
            'sys.stdout.buffer.write(b"fresh projection")\n',
            encoding="utf-8",
        )
        (self.bundle / "__main__.py").write_text(
            'import sys\nfrom pathlib import Path\n'
            'assert sys.argv[1] == "measure"\n'
            'assert Path(sys.argv[2]).read_bytes() == b"fresh hosts"\n'
            'assert Path(sys.argv[3]).read_bytes() == b"fresh projection"\n'
            'print("0\\topen default\\t100", flush=True)\n'
            'assert input() == ""\n'
            'print("1\\tupdate\\t200\\n2\\tscrollIfPresent\\t300\\n3\\tframe\\t500\\n4\\tidle\\t400")\n',
            encoding="utf-8",
        )
        result = self.run_bench(sys.executable)
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))
        self.assertEqual(self.hosts.read_bytes(), b"fresh hosts")
        self.assertEqual(self.projection.read_bytes(), b"fresh projection")
        samples = json.loads((self.root / "rust-samples.json").read_bytes())
        self.assertEqual(
            list(samples),
            [
                "open page RSS (MiB)",
                "list open default (ms)",
                "list update (ms)",
                "list scrollIfPresent (ms)",
                "list idle (ms)",
            ],
        )
        self.assertEqual(
            [line.split(": ", 1)[0] for line in result.stdout.decode().splitlines()], list(samples)
        )
        self.assertEqual(samples["list open default (ms)"], [0.0001] * 5)
        self.assertEqual(samples["list update (ms)"], [0.0002] * 5)
        self.assertEqual(samples["list scrollIfPresent (ms)"], [0.0003] * 5)
        self.assertEqual(samples["list idle (ms)"], [0.0004] * 5)
        self.assertEqual(len(samples["open page RSS (MiB)"]), 5)
        self.assertTrue(all(value > 0 for value in samples["open page RSS (MiB)"]))
        self.assertEqual({path.name for path in self.bundle.iterdir()},
                         {"hosts", "projection", "__main__.py"})

    def test_rejects_unbalanced_operations_across_runs(self) -> None:
        opening = "0\topen default\t1000000\t1048576\n"
        update = "1\tupdate\t2000000\t0\n"
        scroll_and_idle = "2\tscrollIfPresent\t3000000\t0\n3\tidle\t4000000\t0\n"
        frame = "0\tframe\t5000000\t0\n"
        duplicate = update + "1\tupdate\t9000000\t0\n"
        for updates_by_run, error in (
            (("", duplicate, update, update, update), "list run 1: missing operations: update"),
            ((update, duplicate, "", update, update), "list run 2: duplicate operation 'update'"),
        ):
            with self.subTest(error=error):
                outputs = [
                    output
                    for updates in updates_by_run
                    for output in (opening + updates + scroll_and_idle, frame)
                ]
                with (
                    patch.object(
                        sys, "argv", [str(BENCH), "--prepared", "--bundles", str(self.root)]
                    ),
                    patch.dict(os.environ),
                    patch("bench.subprocess.check_output", side_effect=outputs),
                    self.assertRaisesRegex(ValueError, error),
                ):
                    bench.main()
                self.assertFalse((self.root / "samples.json").exists())


if __name__ == "__main__":
    unittest.main()
