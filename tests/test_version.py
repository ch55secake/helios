import unittest

from scripts.version import next_version


class VersionTests(unittest.TestCase):
    def test_first_and_patch(self):
        self.assertEqual(next_version([]), "0.1.0")
        self.assertEqual(next_version(["v1.2.10", "v1.2.9", "v2.0.0-rc"]), "1.2.11")

    def test_override(self):
        self.assertEqual(next_version(["v1.0.0"], "1.1.0"), "1.1.0")
        for version in ("0.9.0", "1.0.0", "1.01.1", "v2.0.0", "../2"):
            with self.assertRaises(ValueError):
                next_version(["v1.0.0"], version)
