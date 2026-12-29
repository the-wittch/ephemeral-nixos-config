"""The app's window on _small-machine.sh, with the real commands behind it."""

import json
import os
import unittest

import fakes
from ephemeral_desktop.app import App
from ephemeral_desktop.runner import Runner
from test_window import Case as Window
from test_window import settle

FLAKE = os.environ["FLAKE_DIR"]


class Real(Window):
    def setUp(self):
        self.root = os.environ["EPHEMERAL_ROOT"]
        self.runner = Runner(fakes.WORDS)
        self.spawned = []
        self.runner.spawn = lambda argv, failed: self.spawned.append(argv)
        environ = {"HOME": "/home/alice", "EPHEMERAL_ROOT": self.root, "TERMINAL": "ghostty"}
        self.app = App(self.runner, fakes.WORDS, environ=environ, which=lambda name: "/bin/" + name, helper="/run")
        self.begin()

    def until(self, done):
        for _ in range(200):
            if done():
                return
            settle(0.1)
        self.fail(f"still waiting; the window says {self.texts()}")

    def picks(self):
        with open(FLAKE + "/apps.json") as file:
            return json.load(file)

    def test_a_path_through_a_link(self):
        page = self.go("kept")
        for typed, answer, survives in (
            ("/home/alice/jump/../note", "/tmp/note", "No"),
            ("/tmp/back/../note", "/home/alice/note", "Yes"),
            ("~/note", "/home/alice/note", "Yes"),
        ):
            page.look(typed)
            self.until(lambda: page.check.source.data or page.check.source.error)
            self.shows(answer)
            self.shows("Survives a reboot: " + survives)
        page.look("/home/alice/loop/note")
        self.until(lambda: page.check.source.data or page.check.source.error)
        self.hides("Survives a reboot: Yes")

    def test_a_wiped_file_and_its_entry(self):
        page = self.go("lost")
        self.click("Look Now")
        self.until(lambda: self.app.store.lost.data)
        settle(0.3)
        paths = self.app.store.lost.data.paths
        self.assertIn("/var/lib/app/data", paths)
        for i in range(page.tree.get_n_items()):
            if getattr(page.tree.get_row(i).get_item(), "path", None) == "/var/lib/app/data":
                page.list.emit("activate", i)
        dialog = self.dialog()
        self.until(lambda: dialog.check.source.data)
        self.shows('file = "/var/lib/app/data"', dialog)

    def test_names_and_a_machine_that_cant_say_whats_kept(self):
        page = self.go("lost")
        self.click("Look Now")
        lost = self.app.store.lost
        self.until(lambda: lost.data)
        settle(0.3)
        self.assertIn("/etc/foo", lost.data.paths)
        self.assertIn("/etc/foo\nbar", lost.data.paths)
        self.assertNotIn("/home/alice/note", lost.data.paths)
        self.assertEqual((lost.data.unlisted, lost.data.total), (1, len(lost.data.paths) + 1))
        self.shows("a name that isn't text")
        for i in range(page.tree.get_n_items()):
            if getattr(page.tree.get_row(i).get_item(), "path", None) == "/etc/foo\nbar":
                page.list.emit("activate", i)
        dialog = self.dialog()
        self.until(lambda: dialog.check.source.data)
        self.assertEqual(dialog.check.source.data.facts.path, "/etc/foo\nbar")
        self.shows("/etc/foo␊bar", dialog)
        self.hides("Copy", dialog)
        self.click("Show in Kept", dialog)
        self.shows("line break")
        self.hides("Survives a reboot")
        kept = self.root + "/etc/ephemeral/kept.json"
        os.rename(kept, kept + ".away")
        self.addCleanup(os.rename, kept + ".away", kept)
        self.go("lost")
        self.click("Refresh")
        self.until(lambda: not lost.loading)
        self.assertIsNone(lost.data)
        self.shows("kept.json is missing")
        self.hides("to look at")

    def test_an_app_is_added_and_taken_back(self):
        with open(FLAKE + "/apps.json") as file:
            before = file.read()
        page = self.go("apps")
        self.until(lambda: self.app.store.picks.current)
        page.search.set_text("three")
        settle(0.5)
        self.click("Add")
        self.assertIn("careful", self.dialog().get_body())
        self.assertEqual(self.picks(), ["two"])
        self.respond("go")
        self.until(lambda: self.app.store.picks.current)
        self.assertEqual(self.picks(), ["three", "two"])
        self.shows("added at the next rebuild")
        self.click("Review…")
        self.shows("Add 2 apps", self.dialog())
        self.click("Apply", self.dialog())
        self.until(lambda: self.spawned)
        self.assertEqual(self.spawned, [["/bin/ghostty", "-e", "/run", "apply"]])
        self.click("Undo")
        self.until(lambda: self.app.store.picks.current)
        with open(FLAKE + "/apps.json") as file:
            self.assertEqual(json.loads(file.read()), json.loads(before))

    def test_no_flake(self):
        os.rename(FLAKE, FLAKE + ".away")
        self.addCleanup(os.rename, FLAKE + ".away", FLAKE)
        self.until(lambda: not self.app.store.picks.loading)
        self.window.activate_action("win.refresh", None)
        self.go("apps")
        self.window.activate_action("win.refresh", None)
        self.until(lambda: self.app.store.picks.error)
        self.shows("no flake")
        self.go("kept")
        self.shows("Your home folder is kept")


if __name__ == "__main__":
    unittest.main()
