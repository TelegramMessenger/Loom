import subprocess
import unittest
from pathlib import Path
from unittest.mock import patch

from bench_time import measure


class BenchTimeTests(unittest.TestCase):
    @patch("sys.platform", "linux")
    @patch("shutil.which", return_value="/usr/bin/time")
    def test_linux_converts_kib_to_bytes_and_ignores_stderr(self, which):
        def run(command, **options):
            self.assertEqual(options["env"]["LC_ALL"], "C")
            self.assertEqual(command[:4], ["/usr/bin/time", "-f", "%e %M", "-o"])
            self.assertEqual(command[5:], ["swipe", "--bench"])
            Path(command[4]).write_text("0.12 3072\n")
            return subprocess.CompletedProcess(command, 0, "1234\n", "a warning\n")

        with patch("subprocess.run", run):
            self.assertEqual(measure("swipe", "--bench"), ("1234\n", "0.12", 3145728))
        which.assert_called_once_with("time")

    @patch("sys.platform", "linux")
    def test_missing_timer(self):
        with patch("shutil.which", return_value=None), self.assertRaisesRegex(SystemExit, "GNU time"):
            measure("scene")

    @patch("sys.platform", "darwin")
    @patch("subprocess.run")
    def test_mac_already_reports_bytes(self, run):
        report = "  0.12 real  0.10 user  0.02 sys\n   3145728  maximum resident set size\n"
        run.return_value = subprocess.CompletedProcess([], 0, "1234\n", report)
        self.assertEqual(measure("swipe", "--bench"), ("1234\n", "0.12", 3145728))
        self.assertEqual(run.call_args.args[0], ["/usr/bin/time", "-l", "swipe", "--bench"])

    @patch("sys.platform", "linux")
    @patch("subprocess.run")
    def test_failed_program_reports_its_error_before_parsing_time(self, run):
        run.return_value = subprocess.CompletedProcess([], 17, "", "missing input\n")
        with patch("shutil.which", return_value="/usr/bin/time"):
            with self.assertRaisesRegex(SystemExit, "status 17\nmissing input"):
                measure("scene")


if __name__ == "__main__":
    unittest.main()
