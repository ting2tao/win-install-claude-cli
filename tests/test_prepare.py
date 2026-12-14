import unittest
from prepare import latest_version, verify, winget_asset

class PackagingTests(unittest.TestCase):
    def test_numeric_sort_excludes_preview(self):
        self.assertEqual(latest_version(["6.28899.6", "20.1.1-beta", "19.9903.1"]), "19.9903.1")

    def test_reject_tampering(self):
        with self.assertRaises(ValueError):
            verify(__file__, "0" * 64)

    def test_architecture_and_source(self):
        data = {"Installers": [
            {"Architecture": a, "InstallerUrl": "https://downloads.claude.ai/" + a + ".msix",
             "InstallerSha256": "A" * 64} for a in ["arm64", "x64"]]}
        self.assertEqual(winget_asset(data, "x64", "downloads.claude.ai", ".msix")[0],
                         "https://downloads.claude.ai/x64.msix")
        with self.assertRaises(ValueError):
            winget_asset(data, "x64", "other.example", ".msix")

    def test_missing_or_bad_digest(self):
        for value in ["", "Z" * 64, "0" * 96]:
            with self.assertRaises(ValueError):
                verify(__file__, value)

    def test_empty_or_preview_versions(self):
        with self.assertRaises(ValueError):
            latest_version(["v11", "19.1.1-beta"])

    def test_redirect_host_and_arch_must_match(self):
        from unittest.mock import patch
        from prepare import desktop_url
        with patch("prepare.output", return_value="https://example.org/win32/x64/19.0/a.msix"):
            with self.assertRaises(ValueError):
                desktop_url("x64")
        with patch("prepare.output", return_value="https://downloads.claude.ai/releases/win32/x64/19.0/a.msix"):
            with self.assertRaises(ValueError):
                desktop_url("arm64")

    def test_already_verified_package_is_reused(self):
        from pathlib import Path
        from unittest.mock import patch
        from prepare import fetch, digest
        with patch("prepare.subprocess.run") as download:
            fetch((Path(__file__), ("unused", digest(__file__))))
            download.assert_not_called()
