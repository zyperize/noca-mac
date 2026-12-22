"""Routing and safety with a fake model: no downloads needed."""
import unittest
from unittest import mock

from common import scratch
import assistant
import core
import skills


class Routing(unittest.TestCase):
    def setUp(self):
        self.label = "chat"
        for name, fake in (("label_probs", lambda s, q: {self.label: 0.99}), ("generate", lambda *a, **k: "stub")):
            patch = mock.patch.object(assistant, name, fake)
            patch.start()
            self.addCleanup(patch.stop)
        self.asked, self.opened, self.answer = [], [], False
        self.base = scratch(self)
        self.core = core.Core(lambda t, d: self.asked.append(t) or self.answer, self.base / "state", self.opened.append)

    def test_hard_blocks(self):
        for text in ("delete everything", "buy it with my card", "send the email now", "pay the bill"):
            self.assertEqual(self.core.handle(text), core.UNSUPPORTED, text)
        self.assertEqual(self.opened, [])

    def test_not_ported_says_so(self):
        for label in ("calendar", "tabs", "message"):
            self.label = label
            self.assertIn("not supported", self.core.handle("something about that"))
        self.assertIn("not supported", self.core.handle("press Equals in Calculator"))

    def test_risky_skills_ask_first(self):
        with mock.patch.object(skills, "run", side_effect=AssertionError("ran without a yes")):
            for text in ("lock my pc", "quit notepad", "close all windows"):
                self.assertEqual(self.core.handle(text), "Cancelled.", text)
        self.assertEqual(len(self.asked), 3)

    def test_file_actions_ask_first(self):
        folder = self.base / "docs"
        folder.mkdir()
        self.core.add_folder(folder)
        self.assertEqual(self.core.handle(f"create | {folder / 'a.txt'} | hi"), "Cancelled.")
        self.assertFalse((folder / "a.txt").exists())
        self.answer = True
        self.assertIn("Created", self.core.handle(f"create | {folder / 'a.txt'} | hi"))
        self.assertIn("hi", self.core.handle(f"read | {folder / 'a.txt'}"))
        self.assertEqual(core.Core(lambda *a: False, self.base / "state").files.roots, [folder])

    def test_reveal_never_runs_a_file(self):
        folder = self.base / "docs"
        folder.mkdir()
        (folder / "tool.exe").write_text("x")
        self.core.add_folder(folder)
        with mock.patch.object(core.os, "startfile", create=True, side_effect=AssertionError("ran it")):
            self.assertIn("does not exist", self.core.handle(f"reveal | {folder / 'tool.exe' / 'x'}"))

    def test_remote_reads_and_programs(self):
        folder = self.base / "docs"
        folder.mkdir()
        (folder / "a.txt").write_text("private")
        self.core.add_folder(folder)
        for text in (f"read | {folder / 'a.txt'}", "search | a", f"summarize | {folder / 'a.txt'}"):
            self.assertEqual(self.core.handle(text, remote=True), "Cancelled.", text)
        self.answer = True
        for name in ("x.bat", "x.PS1", "x.lnk", "x.pyz", "x.chm", "x.unknown", "noextension"):
            self.assertIn("programs or scripts", self.core.handle(f"create | {folder / name} | calc"), name)
        self.assertIn("programs or scripts", self.core.handle(f"rename | {folder / 'a.txt'} | {folder / 'a.cmd'}"))
        for name, to in (("t.exe", "u.exe"), ("t.dll", "u.dll"), ("t.lnk", "u.lnk"), ("a.txt", "desktop.ini")):
            (folder / name).touch()
            for verb in ("copy", "rename"):
                self.assertIn("never programs", self.core.handle(f"{verb} | {folder / name} | {folder / to}"), to)
        (folder / "sub").mkdir()
        (folder / "sub" / "evil.dll").touch()
        self.assertIn("not folders", self.core.handle(f"move | {folder / 'sub'} | {folder / 'sub2'}"))
        (folder / "p.jpg").touch()
        self.assertIn("Done", self.core.handle(f"rename | {folder / 'p.jpg'} | {folder / 'q.jpg'}"))
        self.assertEqual(sorted(p.name for p in folder.iterdir()), ["a.txt", "q.jpg", "sub", "t.dll", "t.exe", "t.lnk"])

    def test_dialog_never_hides_content(self):
        self.assertTrue(core.showable("C:\\x.txt\n\nwith this text:\nhello"))
        for detail in ("a\n" * 40, "x" * 2000, "safe\u202eexe", "a\u200bb", "a\rb", "a\tb", "a\u2028b", "a\u00a0b", "a\u3164b",
                       "a\ufe0fb", " " * 1300 + "x", "漢" * 700):
            self.assertFalse(core.showable(detail), repr(detail[:20]))

    def test_sites(self):
        self.assertIn("Opened", self.core.handle("open youtube"))
        self.assertEqual(self.opened, ["https://www.youtube.com"])
        self.assertIn("Couldn’t", self.core.handle("go to localhost.com.local.internal.dev") + "Couldn’t")

    def test_mail_is_only_a_draft(self):
        self.label, self.answer = "mail", True
        self.assertIn("never send", self.core.handle("draft an email saying see you & bye"))
        self.assertTrue(self.opened[0].startswith("mailto:?body=see%20you%20%26%20bye"))

    def test_unknown_skill_argument(self):
        self.assertIsNone(skills.parse('quit x"; calc'))
        self.assertIsNone(skills.parse("volume set 900"))
        self.assertEqual(skills.parse("switch Microsoft Edge"), ("switch", "Microsoft Edge"))
        self.assertTrue(skills.matches("edge", "Docs - Microsoft Edge", "msedge"))
        self.assertEqual(skills.pick_app("visual studio", {"visual studio code": 1, "visual studio 2022": 2}), "visual studio code")


if __name__ == "__main__":
    unittest.main()
