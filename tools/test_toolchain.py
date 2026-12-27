"""The compiler floor is 1.0.0-rc3, independent of moon's date version."""

from contextlib import redirect_stdout
import io
import unittest
from unittest.mock import patch

from verify import check_toolchain, supported_compiler


class CompilerVersion(unittest.TestCase):
    def test_reject_old_or_unrecognized(self):
        for value in ("", "0.1.20261218", "v0.99.99", "v1.0.x", "1.0.0-alpha.9",
                      "v1.0.0-beta", "v1.0.0-rc0+build", "v1.0.0-rc1+abc",
                      "1.0.0-rc.1", "v1.0.0-rc2+ca74ebe6d (2026-12-04)",
                      "v1.0.0-rc.2", "v1.0.0-rc3-dev", "1.0.0-rc30oops"):
            with self.subTest(value=value):
                self.assertFalse(supported_compiler(value))

    @patch("verify.run")
    def test_old_compiler_is_rejected_even_with_a_recent_build_tool(self, run):
        run.return_value.stdout = (
            '{"items":[{"name":"moon","version":"0.1.20261218"},'
            '{"name":"moonc","version":"v1.0.0-rc2+ca74ebe6d (2026-12-04)"}]}'
        )
        with redirect_stdout(io.StringIO()), self.assertRaisesRegex(SystemExit, "rc3"):
            check_toolchain()
        run.assert_called_once_with("moon", "version", "--all", "--json", capture_output=True)

    def test_accept_rc3_and_newer(self):
        for value in ("v1.0.0-rc3", "1.0.0-rc.3", "v1.0.0-rc4", "v1.0.0-rc10",
                      "v1.0.0-rc3+59b6157b9 (2026-12-22)", "1.0.0", "v1.0.1", "v2.0.0"):
            with self.subTest(value=value):
                self.assertTrue(supported_compiler(value))


if __name__ == "__main__":
    unittest.main()
