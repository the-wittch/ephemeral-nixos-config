"""Runs the ephemeral commands without holding up the window. Nothing goes through a shell."""

import os
import signal
import subprocess
import weakref

import gi

gi.require_version("Gio", "2.0")
gi.require_version("GioUnix", "2.0")
from gi.repository import Gio, GioUnix, GLib  # noqa: E402

from .contracts import Unexpected, Unsupported  # noqa: E402
from .model import clean  # noqa: E402

LIMIT = 8 * 1024 * 1024
CHUNK = 64 * 1024
# what this program's wrapper sets for itself, which another program could trip over
_OURS = ("GI_TYPELIB_PATH", "GDK_PIXBUF_MODULE_FILE", "PYTHONPATH", "NIX_PYTHONPATH", "PYTHONNOUSERSITE")


def _launcher(flags):
    launcher = Gio.SubprocessLauncher.new(flags)
    for name in _OURS:
        launcher.unsetenv(name)
    return launcher


class _Job:
    """One command: its output, up to LIMIT, and its exit code, to done(code, out, err, why). It runs
    in a group of its own, as a scan is a script and the programs it started, which end together."""

    def __init__(self, argv, timeout, done):
        self._done = done
        self._out, self._err = bytearray(), bytearray()
        self._why = None
        self._timer = 0
        self._open = 3
        self._code = None
        self._process = subprocess.Popen(
            argv,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env={name: value for name, value in os.environ.items() if name not in _OURS},
            start_new_session=True,
        )
        self._pull(GioUnix.InputStream.new(self._process.stdout.fileno(), False), self._out)
        self._pull(GioUnix.InputStream.new(self._process.stderr.fileno(), False), self._err)
        GLib.child_watch_add(GLib.PRIORITY_DEFAULT, self._process.pid, self._exited)
        if timeout:
            self._timer = GLib.timeout_add_seconds(timeout, self._late)

    def _pull(self, stream, into):
        def read(source, result):
            try:
                data = source.read_bytes_finish(result).get_data()
            except GLib.Error:
                data = None
            if not data:
                self._ended()
                return
            # past the limit it's read on and dropped, so the command isn't left hanging on a full pipe
            if len(into) + len(data) <= LIMIT:
                into.extend(data)
            else:
                self._stop("too_long")
            stream.read_bytes_async(CHUNK, GLib.PRIORITY_DEFAULT, None, read)

        stream.read_bytes_async(CHUNK, GLib.PRIORITY_DEFAULT, None, read)

    def _exited(self, _pid, status):
        self._code = self._process.returncode = os.waitstatus_to_exitcode(status)
        self._ended()

    def _ended(self):
        self._open -= 1
        if self._open:
            return
        self._process.stdout.close()
        self._process.stderr.close()
        self._tell(self._code)

    def _tell(self, code):
        if self._timer:
            GLib.source_remove(self._timer)
            self._timer = 0
        done, self._done = self._done, None
        if done:
            done(code, bytes(self._out), bytes(self._err), self._why)

    def _late(self):
        self._timer = 0
        self._stop("timeout")
        return GLib.SOURCE_REMOVE

    def _stop(self, why):
        if self._why is None and self._open:
            self._why = why
            # asked first, so a script can clean up after itself
            self._signal(signal.SIGTERM)
            GLib.timeout_add_seconds(3, self._kill)
            # without waiting for what doesn't want to end
            self._tell(None)

    def _signal(self, number):
        try:
            os.killpg(self._process.pid, number)
        except ProcessLookupError:
            pass

    def _kill(self):
        if self._open:
            self._signal(signal.SIGKILL)
        return GLib.SOURCE_REMOVE

    def cancel(self):
        """For an answer nobody waits for any more; it's never told to done."""
        self._done = None
        self._stop("cancelled")


class Runner:
    def __init__(self, words, hold=lambda: None, release=lambda: None):
        self._tr = words
        self._hold, self._release = hold, release
        self._reads = weakref.WeakSet()

    def _start(self, argv, timeout, done):
        try:
            return _Job(argv, timeout, done)
        except OSError:
            GLib.idle_add(lambda: done(None, b"", b"", "start") or GLib.SOURCE_REMOVE)
            return None

    def _failed(self, err):
        return clean(err.decode("utf-8", "replace")) or self._tr("error.failed")

    def read(self, argv, parse, done, highest=0, timeout=60):
        """done(data, None) or done(None, why). highest is the last exit code that still comes with
        an answer, as ephemeral doctor's 1 for a check that failed. The job can be cancelled."""

        def ended(code, out, err, why):
            if why:
                done(None, self._tr("error." + why))
            elif not 0 <= code <= highest:
                done(None, self._failed(err))
            else:
                try:
                    data = parse(out.decode())
                except Unsupported as error:
                    done(None, self._tr("error.version", version=error))
                except (Unexpected, UnicodeDecodeError):
                    # one that failed before it had an answer says why itself
                    done(None, self._failed(err) if code else self._tr("error.unexpected"))
                else:
                    done(data, None)

        job = self._start(argv, timeout, ended)
        if job:
            self._reads.add(job)
        return job

    def stop_reads(self):
        """When the app closes. What changes something is left to finish."""
        for job in list(self._reads):
            job.cancel()

    def write(self, argv, done):
        """done(None) or done(why). Never stopped half way: the app stays until it has ended, even
        when its window is closed."""
        self._hold()

        def ended(code, _out, err, why):
            try:
                done(None if code == 0 else self._tr("error.start") if why else self._failed(err))
            finally:
                self._release()

        self._start(argv, 0, ended)

    def spawn(self, argv, failed):
        """Starts a program that lives on its own, such as a terminal; failed() when it doesn't."""
        try:
            process = _launcher(Gio.SubprocessFlags.NONE).spawnv(argv)
        except GLib.Error:
            failed()
            return

        started = GLib.get_monotonic_time()

        def ended(process, result):
            try:
                good = process.wait_check_finish(result)
            except GLib.Error:
                good = False
            # one that ends in an error at once never showed anything
            if not good and GLib.get_monotonic_time() - started < 2_000_000:
                failed()

        process.wait_check_async(None, ended)
