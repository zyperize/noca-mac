import os
import subprocess
import unittest

from common import scratch
from files import Files, Refused, recycle_bin


class Guard(unittest.TestCase):
    def setUp(self):
        self.base = scratch(self)
        self.root = self.base / "root"
        for name in ("root/docs", "root/AppData", "root/.ssh", "root/Startup", "outside"):
            (self.base / name).mkdir(parents=True)
        self.files = Files([self.root])

    def refused(self, path):
        with self.assertRaises(Refused, msg=str(path)):
            self.files.checked(path)

    def test_create_read_search_move(self):
        self.files.create(str(self.root / "docs" / "a.txt"), "hello")
        self.assertEqual(self.files.read("docs" + os.sep + "a.txt"), "hello")
        self.assertEqual(len(self.files.search("A.TXT")), 1)
        self.files.move(str(self.root / "docs" / "a.txt"), str(self.root / "b.txt"))
        self.assertTrue((self.root / "b.txt").exists())
        with self.assertRaises(FileExistsError):
            self.files.create(str(self.root / "b.txt"), "no overwrite")

    def test_protected_names_in_any_case(self):
        for name in ("appdata", "AppData", "APPDATA", ".ssh", ".SSH", "startup", "StartUp", "library", "Library"):
            self.refused(str(self.root / name / "new.txt"))

    def test_escapes(self):
        for path in (str(self.base / "outside" / "x"), str(self.root) + "/../outside/x", "\\\\server\\share\\x",
                     "//server/share/x", "\\\\?\\C:\\x", str(self.root / "a.txt") + ":hidden", str(self.root / "CON"),
                     str(self.root / "nul.txt"), str(self.root / "AppData.") + os.sep + "x", str(self.root / "trail ") + os.sep + "x"):
            self.refused(path)

    def test_cannot_move_a_chosen_folder(self):
        with self.assertRaises(Refused):
            self.files.move(str(self.root), str(self.root) + "2")

    @unittest.skipIf(os.name == "nt", "symlinks need extra rights on Windows; junctions are tested instead")
    def test_symlink(self):
        os.symlink(self.base / "outside", self.root / "link")
        self.refused_under(self.root / "link")

    def refused_under(self, link):
        """A path that does not exist yet must still resolve its existing parent."""
        for path in (link / "new.txt", link / "a" / "new.txt"):
            self.refused(str(path))
            with self.assertRaises(Refused):
                self.files.create(str(path), "x")
        self.assertEqual(list((self.base / "outside").iterdir()), [])


@unittest.skipUnless(os.name == "nt", "Windows only")
class WindowsGuard(Guard):
    def test_junction(self):
        link = self.root / "junction"
        subprocess.run(["cmd", "/c", "mklink", "/J", str(link), str(self.base / "outside")], check=True, capture_output=True)
        self.refused_under(link)
        self.assertEqual(self.files.search("junction"), [])

    def test_short_name_of_protected_folder(self):
        import ctypes
        long = str(self.root / "Application Data")
        os.mkdir(long)
        buffer = ctypes.create_unicode_buffer(600)
        ctypes.windll.kernel32.GetShortPathNameW(long, buffer, 600)
        if "~" not in os.path.basename(buffer.value):
            self.skipTest("8.3 names are off on this volume")
        self.refused(os.path.join(buffer.value, "x"))

    def test_other_case_is_the_same_folder(self):
        self.files.checked(str(self.root).upper() + "\\new.txt")

    def test_recycle(self):
        path = self.files.create(str(self.root / "bin-me.txt"), "x")
        recycle_bin(path)
        self.assertFalse(path.exists())


if __name__ == "__main__":
    unittest.main()
