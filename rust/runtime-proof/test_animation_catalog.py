from pathlib import Path
import tempfile
import unittest

from animation_catalog import prepare


class AnimationCatalogTests(unittest.TestCase):
    def test_flat_bundle_lookup_and_explicit_menu_use_the_same_art(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            menu = base / "tgs/menu"
            menu.mkdir(parents=True)
            (base / "lottie").mkdir()
            (menu / "action.tgs").write_bytes(b"menu")
            (base / "lottie/roll.tgs").write_bytes(b"roll")
            output = base / "out"
            prepare(base, output)
            self.assertEqual((output / "action.tgs").read_bytes(), b"menu")
            self.assertTrue((output / "menu/action.tgs").samefile(output / "action.tgs"))
            self.assertEqual((output / "roll.tgs").read_bytes(), b"roll")
            self.assertFalse((output / "menu/roll.tgs").exists())

    def test_conflicting_names_are_not_published(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            for name in ("tgs", "lottie"):
                (base / name).mkdir()
                (base / name / "motion.tgs").write_bytes(name.encode())
            with self.assertRaises(ValueError):
                prepare(base, base / "out")
            self.assertFalse((base / "out").exists())


if __name__ == "__main__":
    unittest.main()
