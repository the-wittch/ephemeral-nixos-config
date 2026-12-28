import json
import os
import sys
import time
import unittest

import fakes
from ephemeral_desktop.contracts import parse_lost
from ephemeral_desktop.runner import Runner
from gi.repository import GLib


class Real(unittest.TestCase):
    """Programs that really run."""

    def setUp(self):
        self.held = 0
        self.runner = Runner(fakes.WORDS, lambda: self.hold(1), lambda: self.hold(-1))

    def hold(self, by):
        self.held += by

    def python(self, code):
        return [sys.executable, "-c", code]

    def wait(self, begin, limit=20):
        loop, said = GLib.MainLoop(), []
        begin(lambda *answer: (said.append(answer), loop.quit()))
        # it may have been told already
        if not said:
            GLib.timeout_add_seconds(limit, loop.quit)
            loop.run()
        self.assertEqual(len(said), 1)
        return said[0]

    def read(self, code, **more):
        return self.wait(lambda done: self.runner.read(self.python(code), parse_lost, done, **more))

    def test_answers(self):
        good = f"print({json.dumps(json.dumps(fakes.lost(['/ü'])))})"
        data, why = self.read(good)
        self.assertEqual((data.paths, why), (("/ü",), None))
        self.assertEqual(self.read(good + "; raise SystemExit(1)", highest=1)[1], None)
        self.assertEqual(self.read("import sys; sys.exit('error: it broke')"), (None, "it broke"))
        self.assertEqual(self.read("raise SystemExit(1)")[1], fakes.WORDS("error.failed"))
        self.assertEqual(self.read("raise SystemExit(1)", highest=1)[1], fakes.WORDS("error.failed"))
        self.assertEqual(self.read("print('{')")[1], fakes.WORDS("error.unexpected"))
        self.assertEqual(self.read("import sys; sys.stdout.buffer.write(b'\\xff')")[1], fakes.WORDS("error.unexpected"))
        self.assertIn("version 7", self.read("print('{\"version\": 7}')")[1])
        self.assertEqual(self.read("import os; os.kill(os.getpid(), 9)")[0], None)

    def until(self, ready):
        """runs the main loop until ready() is true"""
        loop, late = GLib.MainLoop(), []

        def look():
            if ready() or late:
                loop.quit()
                return GLib.SOURCE_REMOVE
            return GLib.SOURCE_CONTINUE

        GLib.timeout_add(50, look)
        limit = GLib.timeout_add_seconds(30, lambda: late.append(1) or GLib.SOURCE_CONTINUE)
        loop.run()
        GLib.source_remove(limit)
        self.assertFalse(late, "it took too long")

    def test_a_scan_ends_with_all_it_started(self):
        # a script with a child that holds the pipes, and won't end when it's asked
        script = "(trap '' TERM; echo $BASHPID >&2; exec sleep 60) & (echo $BASHPID; exec sleep 60) & wait"

        def alive(pid):
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                return False
            return True

        for stop in ("timeout", "cancel"):
            said = []
            job = self.runner.read(["bash", "-c", script], parse_lost, lambda *answer: said.append(answer), timeout=3 if stop == "timeout" else 60)
            self.until(lambda: job._out.endswith(b"\n") and job._err.endswith(b"\n"))
            asked, stubborn = int(job._out), int(job._err)
            if stop == "cancel":
                self.runner.stop_reads()
            else:
                self.until(lambda: said)
                self.assertEqual(said, [(None, fakes.WORDS("error.timeout"))])
                self.assertTrue(alive(stubborn), "the answer waited for all of it to end")
            self.until(lambda: not alive(asked) and not alive(stubborn))
            self.assertEqual(len(said), 1 if stop == "timeout" else 0)

    def test_too_much_too_slow_and_not_there(self):
        self.assertEqual(self.read("while True: print('x' * 100000)")[1], fakes.WORDS("error.too_long"))
        self.assertEqual(self.read("import time; time.sleep(60)", timeout=1)[1], fakes.WORDS("error.timeout"))
        self.assertEqual(self.wait(lambda done: self.runner.read(["/nonexistent"], parse_lost, done))[1], fakes.WORDS("error.start"))
        self.assertEqual(self.wait(lambda done: self.runner.write(["/nonexistent"], done))[0], fakes.WORDS("error.start"))
        self.assertEqual(self.held, 0)

    def test_a_cancelled_one_says_nothing(self):
        said = []
        started = time.monotonic()
        self.runner.read(self.python("import time; time.sleep(60)"), parse_lost, lambda *answer: said.append(answer))
        self.runner.stop_reads()
        loop = GLib.MainLoop()
        GLib.timeout_add(500, loop.quit)
        loop.run()
        self.assertEqual(said, [])
        self.assertLess(time.monotonic() - started, 5)

    def test_what_saves_holds_the_app_and_isnt_stopped(self):
        def begin(done):
            self.runner.write(self.python("import time; time.sleep(1)"), done)
            self.assertEqual(self.held, 1)
            self.runner.stop_reads()

        self.assertEqual(self.wait(begin), (None,))
        self.assertEqual(self.held, 0)
        self.assertEqual(self.wait(lambda done: self.runner.write(self.python("import sys; sys.exit('no')"), done)), ("no",))

    def test_the_window_isnt_held_up(self):
        ticks = []
        GLib.timeout_add(50, lambda: ticks.append(1) or True)
        self.read("import time; time.sleep(1); print('{}')")
        self.assertGreater(len(ticks), 10)

    def test_a_terminal_that_ends_in_an_error_at_once(self):
        self.wait(lambda done: self.runner.spawn(self.python("raise SystemExit(1)"), done))
        self.wait(lambda done: self.runner.spawn(["/nonexistent"], done))
