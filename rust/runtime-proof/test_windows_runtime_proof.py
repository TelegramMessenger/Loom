import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import call, MagicMock, patch

from bench import measure_rust, resident_bytes
from replay import host_environment


class Benchmark(unittest.TestCase):
    def test_samples_resident_bytes_before_resuming_the_child(self):
        with tempfile.TemporaryDirectory() as folder:
            bundle = Path(folder)
            (bundle / "__main__.py").write_text(
                'print("0\\topen default\\t100", flush=True)\n'
                'assert input() == ""\n'
                'print("1\\tidle\\t200")\n',
                encoding="utf-8",
            )
            opening, idle = measure_rust(sys.executable, bundle, os.environ)
        step, operation, duration, rss = opening.split("\t")
        self.assertEqual((step, operation, duration), ("0", "open default", "100"))
        self.assertGreater(int(rss), 0)
        self.assertEqual(idle, "1\tidle\t200\t0")

    def test_posix_converts_ps_kib_to_bytes(self):
        with patch("bench.os.name", "posix"), patch("bench.subprocess.check_output", return_value=b" 2048\n") as ps:
            rss = resident_bytes(123)
        ps.assert_called_once_with(["ps", "-o", "rss=", "-p", "123"])
        self.assertEqual(rss, 2048 * 1024)

    def test_errors_kill_and_reap_the_child(self):
        sampling_error = OSError("resident memory unavailable")
        timeout = subprocess.TimeoutExpired(["proof"], 60)
        for error in (sampling_error, timeout):
            with self.subTest(error=error):
                process = MagicMock()
                process.__enter__.return_value = process
                process.stdout.readline.return_value = "0\topen default\t100\n"
                process.communicate.side_effect = timeout
                with patch("bench.subprocess.Popen", return_value=process), patch(
                    "bench.resident_bytes", return_value=4096,
                    side_effect=sampling_error if error is sampling_error else None,
                ):
                    with self.assertRaises(type(error)) as raised:
                        measure_rust("proof", Path("."), {})
                self.assertIs(raised.exception, error)
                process.assert_has_calls([call.kill(), call.wait()])


class Replay(unittest.TestCase):
    def test_mock_titles_use_utf8_under_a_non_utf8_locale(self):
        read_text = Path.read_text

        def read_with_cp1251_default(path, encoding=None):
            return read_text(path, encoding=encoding or "cp1251")

        with tempfile.TemporaryDirectory() as folder:
            bundle = Path(folder)
            titles = ["Caf\u00e9"]
            data = {"state": {"chats": [{"title": "ASCII"}, {"title": titles[0]}]}}
            (bundle / "page.mock.json").write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
            swift = bundle / "recorder"
            with patch.object(Path, "read_text", new=read_with_cp1251_default), patch("replay.subprocess.run") as run:
                env = host_environment(swift, bundle, bundle)

            titles_path = bundle / "titles.json"
            self.assertEqual(run.call_args.args, ([swift, "clusters", titles_path],))
            self.assertEqual(json.loads(titles_path.read_bytes()), titles)
            self.assertEqual(env["LOOM_PROOF_CLUSTERS"], str(bundle / "clusters"))
