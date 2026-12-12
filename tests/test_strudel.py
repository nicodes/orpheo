"""The Strudel engine for real: Orpheo starts a Chromium-family browser, which loads Strudel from the CDN.

Needs a browser (found as Orpheo finds one, or named by ORPHEO_BROWSER) and the network; without either, the tests
are skipped and say why. Run with `mise run test:integration` after `mise run build`.
"""

import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.request

from harness import CTRL_DOT, CTRL_ENTER, CTRL_Q, CTRL_T, DOWN, ESCAPE, F2, F3, F5, LEFT, run_cli

BUNDLE = 'https://cdn.jsdelivr.net/npm/@strudel/web@1.4.0/dist/index.js'

LIVE = ('setcps(0.5)\n\n$: s("sawtooth*4").note("c3 e3").pan(0.2).gain(0.6)\n\n'
        'bass: note("c2 e2").s("square").lpf(400).gain(0.5)\n')
# The evaluation error is on line 4 of the file.
BROKEN = '$: s("bd")\n\n$: note("c e g")\n$: s("hh*4"))\n'


def network_problem():
    """Why the bundle cannot be fetched, or None. A few tries, since a runner's resolver can be slow to start."""
    problem = None
    for attempt in range(3):
        try:
            with urllib.request.urlopen(urllib.request.Request(BUNDLE, method='HEAD'), timeout=15) as reply:
                if reply.status == 200:
                    return None
                problem = f'the Strudel bundle answered {reply.status}'
        except OSError as error:
            problem = f'the Strudel bundle cannot be fetched ({error})'
        time.sleep(5)
    return problem


def browser_problem():
    """Orpheo's own search, through its command line: --help needs no browser, so ask for the engine on a missing
    folder, which fails after the browser search."""
    done = run_cli('--engine', 'strudel', str(Path(tempfile.gettempdir(), 'orpheo-no-such-folder')))
    if 'needs a browser' in done.stderr:
        return done.stderr.strip()
    return None


def processes_mentioning(text):
    """Process ids whose command line contains `text` (Linux and macOS)."""
    done = subprocess.run(['pgrep', '-f', text], capture_output=True, text=True)
    return [int(pid) for pid in done.stdout.split()]


def descendants(pid):
    found = []
    todo = [pid]
    while todo:
        done = subprocess.run(['pgrep', '-P', str(todo.pop())], capture_output=True, text=True)
        for child in map(int, done.stdout.split()):
            found.append(child)
            todo.append(child)
    return found


def command_line(pid):
    done = subprocess.run(['ps', '-o', 'command=', '-p', str(pid)], capture_output=True, text=True)
    return done.stdout.strip()


def level_db(display):
    """The left channel's peak from the Level panel, in dB (None when not shown)."""
    match = re.search(r'L [^\n]*?(-?\d+) dB', display)
    return int(match[1]) if match else None


def cycle(display):
    match = re.search(r'cycle (\d+)', display)
    return int(match[1]) if match else None


@unittest.skipIf(os.name == 'nt', 'the Strudel journeys use a POSIX pseudo-terminal (Linux and macOS)')
class Strudel(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        problem = browser_problem() or network_problem()
        if problem:
            raise unittest.SkipTest(problem)

    def setUp(self):
        from test_tui import Terminal
        self.Terminal = Terminal
        self.folder = tempfile.TemporaryDirectory(prefix='orpheo-strudel-')
        self.addCleanup(self.folder.cleanup)
        self.path = Path(self.folder.name)
        (self.path / 'live.strudel').write_text(LIVE, encoding='utf-8')
        (self.path / 'broken.strudel').write_text(BROKEN, encoding='utf-8')
        # The browser's profile goes in a folder of the test's own, to see that nothing is left in it.
        self.temp = self.path / 'tmp'
        self.temp.mkdir()
        self.environment = {'TMPDIR': str(self.temp)}

    def terminal(self):
        saved = {name: os.environ.get(name) for name in self.environment}
        os.environ.update(self.environment)
        try:
            return self.Terminal(str(self.path), cwd=self.path, columns=140, rows=40, engine='strudel')
        finally:
            for name, value in saved.items():
                if value is None:
                    os.environ.pop(name, None)
                else:
                    os.environ[name] = value

    def browser_pids(self):
        return processes_mentioning(str(self.temp))

    def wait(self, terminal, test, seconds, what):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            terminal.pump()
            value = test(terminal.display())
            if value:
                return value
        raise AssertionError(f'{what} did not happen in {seconds} s:\n{terminal.display()}')

    def assert_nothing_left(self):
        end = time.monotonic() + 5
        while time.monotonic() < end and (self.browser_pids() or any(self.temp.iterdir())):
            time.sleep(0.1)
        self.assertEqual(self.browser_pids(), [], 'a browser process is still running')
        self.assertEqual([p.name for p in self.temp.iterdir() if p.name.startswith('orpheo-browser-')], [],
                         'the browser profile was left behind')

    def test_play_tempo_errors_hush_crash_and_restart(self):
        with self.terminal() as terminal:
            terminal.contains('live.strudel')
            terminal.send(DOWN + '\r')
            started = time.monotonic()
            terminal.contains('engine strudel: running', 60)
            print(f'\nstart to ready: {time.monotonic() - started:.2f} s', file=sys.stderr)
            self.assertTrue(self.browser_pids(), 'no browser process uses the private profile')

            # Evaluate: the sound plays, the clock runs and the analyser hears it.
            evaluated = time.monotonic()
            terminal.send(CTRL_ENTER)
            terminal.contains('[cyclist] start', 30)
            terminal.contains('playing', 30)
            print(f'evaluate to playing: {time.monotonic() - evaluated:.2f} s', file=sys.stderr)
            loud = self.wait(terminal, lambda d: (level_db(d) or -99) > -40 and level_db(d), 15, 'a level above -40 dB')
            first = self.wait(terminal, cycle, 5, 'a cycle number')
            time.sleep(2.5)
            later = self.wait(terminal, lambda d: (cycle(d) or 0) > first and cycle(d), 10, 'the clock advancing')
            print(f'level {loud} dB, cycle {first} -> {later}', file=sys.stderr)
            terminal.contains('0.500 cps')

            # Tempo: 180 bpm is 0.75 cycles a second.
            terminal.send(CTRL_T)
            terminal.contains('Tempo (bpm):')
            terminal.send('180\r')
            terminal.contains('tempo 180.0 bpm', 15)
            terminal.contains('0.750 cps', 15)

            # Hush stops the sound but not the engine.
            terminal.send(CTRL_DOT)
            terminal.contains('[cyclist] stop', 15)
            terminal.contains('engine strudel: running', 5)

            # A second file plays in a page of its own; its error is reported on its line.
            terminal.send(ESCAPE + ESCAPE)
            terminal.contains('2 files · 1 open')
            terminal.send(LEFT)
            terminal.send('\r')
            terminal.contains('opened broken.strudel')
            terminal.contains('engine strudel: running', 60)
            terminal.send(F5)
            terminal.contains('broken.strudel:4:', 30)

            # A crashed page: its session fails with a clear line, and F2 starts it again.
            renderers = [pid for pid in self.descendants_of_browser() if '--type=renderer' in command_line(pid)]
            self.assertTrue(renderers, 'no renderer process found')
            for pid in renderers:
                os.kill(pid, signal.SIGKILL)
            terminal.contains('engine strudel: failed', 20)
            terminal.contains('Strudel stopped: the page crashed', 5)
            terminal.send(F2)
            terminal.contains('engine strudel: running', 60)
            terminal.send(F5)
            terminal.contains('broken.strudel:4:', 30)

            terminal.send(CTRL_Q)
            terminal.restored()
        self.assert_nothing_left()

    def descendants_of_browser(self):
        pids = self.browser_pids()
        found = []
        for pid in pids:
            found.append(pid)
            found.extend(descendants(pid))
        return sorted(set(found))

    @unittest.skipUnless(sys.platform.startswith('linux'), 'Chromium reads a proxy from the environment on Linux only')
    def test_bundle_that_cannot_be_loaded_says_so(self):
        # A proxy that refuses every connection: the bundle cannot be fetched.
        self.environment.update({'all_proxy': 'http://127.0.0.1:9', 'https_proxy': 'http://127.0.0.1:9'})
        with self.terminal() as terminal:
            terminal.contains('live.strudel')
            terminal.send(DOWN + '\r')
            terminal.contains('engine strudel: failed', 60)
            # The plain layout has the widest log.
            terminal.send(F3 + F3)
            terminal.contains('layout: Plain', 5)
            terminal.contains('Strudel stopped: its bundle could not be', 10)
            terminal.send(CTRL_Q)
            terminal.restored()
        self.assert_nothing_left()

    def test_killed_orpheo_leaves_no_browser_running(self):
        with self.terminal() as terminal:
            terminal.contains('live.strudel')
            terminal.send(DOWN + '\r')
            terminal.contains('engine strudel: running', 60)
            browser = self.browser_pids()
            self.assertTrue(browser)
            os.kill(terminal.child, signal.SIGKILL)
            end = time.monotonic() + 10
            while time.monotonic() < end and self.browser_pids():
                time.sleep(0.1)
            left = self.browser_pids()
            print(f'\nafter killing Orpheo: browser processes left {left}, profile left '
                  f'{[p.name for p in self.temp.iterdir()]}', file=sys.stderr)
            self.assertEqual(left, [], 'the browser outlived a killed Orpheo')
            # Let the pseudo-terminal's session end as it does after a quit: it reports the exit, then waits to be released.
            terminal.wait_for_report()
            terminal.wait_for_report()
            os.write(terminal.release, b'1')
            # Keep reading the terminal: macOS holds the session's exit until its output has been read.
            end = time.monotonic() + 10
            while terminal.process.poll() is None and time.monotonic() < end:
                terminal.pump()


if __name__ == '__main__':
    unittest.main(verbosity=2)
