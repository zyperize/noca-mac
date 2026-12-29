"""Read-only calls into real Windows APIs. Skipped elsewhere."""
import os
import unittest

import common  # noqa: F401
import skills


@unittest.skipUnless(os.name == "nt", "Windows only")
class Real(unittest.TestCase):
    def test_observe(self):
        for tool in ("display", "cursor", "windows"):
            self.assertTrue(skills.observe(tool))

    def test_start_apps(self):
        apps = skills.start_apps()
        self.assertTrue(apps)

    def test_volume_library_imports(self):
        from pycaw.pycaw import AudioUtilities  # noqa: F401


if __name__ == "__main__":
    unittest.main()
