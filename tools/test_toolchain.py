"""The first MoonBit release candidate is the supported compiler floor."""

import unittest

from verify import supported_compiler


class CompilerVersion(unittest.TestCase):
    def test_reject_old_or_unrecognized(self):
        for value in ("", "0.1.20261218", "v0.99.99", "v1.0.x", "1.0.0-alpha.9",
                      "v1.0.0-beta", "v1.0.0-rc0+build"):
            with self.subTest(value=value):
                self.assertFalse(supported_compiler(value))

    def test_accept_rc1_and_newer(self):
        for value in ("v1.0.0-rc1+abc (2026-11-20)", "1.0.0-rc.1", "v1.0.0-rc10",
                      "v1.0.0-rc3+59b6157b9 (2026-12-22)", "1.0.0", "v1.0.1", "v2.0.0"):
            with self.subTest(value=value):
                self.assertTrue(supported_compiler(value))


if __name__ == "__main__":
    unittest.main()
