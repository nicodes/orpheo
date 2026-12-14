"""The Strudel engine for real: Orpheo starts a Chromium-family browser, which loads Strudel from the CDN.

Needs a browser (found as Orpheo finds one, or named by ORPHEO_BROWSER) and the network; without either, the tests
are skipped and say why. Run with `mise run test:integration` after `mise run build`.
"""

import os
from pathlib import Path
import re
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.request

from harness import CTRL_DOT, CTRL_ENTER, CTRL_Q, CTRL_T, DOWN, ESCAPE, F2, F3, F5, LEFT, run_cli

BUNDLE = 'https://cdn.jsdelivr.net/npm/@strudel/web@1.4.0/dist/index.js'

# Two patterns far apart in loudness, so their own levels at the Pattern level differ clearly.
LIVE = ('setcps(0.5)\n\n$: s("sawtooth*4").note("c3 e3").pan(0.2).gain(0.6)\n\n'
        'bass: note("c2 e2").s("square").lpf(400).gain(0.12)\n')
# With reverb: Strudel renders its impulse response in an offline audio context, which must not take the meter over.
REVERB = '$: s("sawtooth*4").note("c3").room(0.4)\n'
# A label inside a block, which Orpheo's scan does not count as a pattern of its own.
BLOCK = '$: s("sawtooth*2").note("c3")\n{\n  $: s("square*2").note("e3")\n}\n'
UNMATCHED = 'some patterns could not be matched to their lines' 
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


def pattern_db(display, name):
    """The focused pattern's own peak from the Level panel at the Pattern level, in dB (None when not shown)."""
    if f'Level · pattern {name}' not in display:
        return None
    match = re.search(r'│P [^\n]*?(-?\d+) dB', display)
    return int(match[1]) if match else None


def cycle(display):
    match = re.search(r'cycle (\d+)', display)
    return int(match[1]) if match else None


class Journeys(unittest.TestCase):
    """Orpheo in a pseudo-terminal, with the browser's per-user folder in a folder of the test's own."""

    def setUp(self):
        from test_tui import Terminal
        self.Terminal = Terminal
        self.folder = tempfile.TemporaryDirectory(prefix='orpheo-strudel-')
        self.addCleanup(self.folder.cleanup)
        self.path = Path(self.folder.name)
        (self.path / 'live.strudel').write_text(LIVE, encoding='utf-8')
        (self.path / 'broken.strudel').write_text(BROKEN, encoding='utf-8')
        # Profiles go in $XDG_CACHE_HOME/orpheo, here a folder of the test's own, to see that nothing is left in it.
        self.cache = self.path / 'cache'
        self.cache.mkdir()
        self.temp = self.cache / 'orpheo'
        self.environment = {'XDG_CACHE_HOME': str(self.cache)}

    def terminal(self, **options):
        saved = {name: os.environ.get(name) for name in self.environment}
        os.environ.update(self.environment)
        try:
            return self.Terminal(str(self.path), cwd=self.path, columns=140, rows=40, engine='strudel', **options)
        finally:
            for name, value in saved.items():
                if value is None:
                    os.environ.pop(name, None)
                else:
                    os.environ[name] = value

    def browser_pids(self):
        return processes_mentioning(str(self.temp))

    def profiles(self):
        return sorted(p.name for p in self.temp.iterdir()) if self.temp.exists() else []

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
        while time.monotonic() < end and (self.browser_pids() or self.profiles()):
            time.sleep(0.1)
        self.assertEqual(self.browser_pids(), [], 'a browser process is still running')
        self.assertEqual(self.profiles(), [], 'the browser profile was left behind')


@unittest.skipIf(os.name == 'nt', 'the Strudel journeys use a POSIX pseudo-terminal (Linux and macOS)')
class Strudel(Journeys):
    @classmethod
    def setUpClass(cls):
        problem = browser_problem() or network_problem()
        if problem:
            raise unittest.SkipTest(problem)

    def test_play_tempo_errors_hush_crash_and_restart(self):
        with self.terminal() as terminal:
            terminal.contains('live.strudel')
            terminal.send(DOWN + '\r')
            started = time.monotonic()
            terminal.contains('engine strudel: running', 60)
            print(f'\nstart to ready: {time.monotonic() - started:.2f} s', file=sys.stderr)
            self.assertTrue(self.browser_pids(), 'no browser process uses the private profile')
            # The profile is the browser's own making, private to the user.
            # Beside it is its lock file, held for the run so that no other Orpheo's sweep removes it.
            names = self.profiles()
            self.assertEqual(len(names), 2, names)
            profile = self.temp / names[0]
            self.assertRegex(names[0], r'^browser-[0-9a-f]{16}$')
            self.assertEqual(names[1], names[0] + '.lock')
            self.assertEqual(stat.S_IMODE(profile.stat().st_mode) & 0o077, 0, oct(profile.stat().st_mode))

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

            # The Pattern level shows each pattern's own sound: two patterns of different loudness read differently.
            terminal.send(ESCAPE)
            terminal.send('\r')
            terminal.contains('Level · pattern $1', 10)
            loud = self.median_db(terminal, '$1')
            terminal.send(ESCAPE)  # the pattern's code has the keys; Esc leaves it for the panels
            terminal.send('\x1b[C')  # Right: the next pattern
            terminal.contains('Level · pattern bass', 10)
            quiet = self.median_db(terminal, 'bass')
            print(f'pattern levels: $1 {loud} dB, bass {quiet} dB', file=sys.stderr)
            self.assertGreaterEqual(loud - quiet, 6, f'$1 {loud} dB, bass {quiet} dB')
            terminal.send(ESCAPE)  # out to the File level

            # Hush stops the sound but not the engine.
            terminal.send(CTRL_DOT)
            terminal.contains('[cyclist] stop', 15)
            terminal.contains('engine strudel: running', 5)

            # A second file plays in a page of its own; its error is reported on its line.
            terminal.send(ESCAPE)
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

    def median_db(self, terminal, name):
        """The median of a pattern's own level over about two seconds of frames."""
        readings = []
        end = time.monotonic() + 2.5
        while time.monotonic() < end or not readings:
            terminal.pump()
            value = pattern_db(terminal.display(), name)
            if value is not None:
                readings.append(value)
            if time.monotonic() > end + 10:
                raise AssertionError(f'no level for pattern {name}:\n{terminal.display()}')
        return sorted(readings)[len(readings) // 2]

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

    def test_reverb_leaves_the_meter_working(self):
        (self.path / 'reverb.strudel').write_text(REVERB, encoding='utf-8')
        with self.terminal() as terminal:
            terminal.contains('reverb.strudel')
            terminal.send(DOWN + DOWN + '\r')
            terminal.contains('opened reverb.strudel')
            terminal.contains('engine strudel: running', 60)
            terminal.send(CTRL_ENTER)
            terminal.contains('playing', 30)
            started = time.monotonic()
            self.wait(terminal, lambda d: (level_db(d) or -99) > -40, 15, 'a level above -40 dB')
            time.sleep(4)
            loud = self.wait(terminal, lambda d: (level_db(d) or -99) > -40 and level_db(d), 5,
                             'a level above -40 dB several seconds after the reverb started')
            print(f'\nwith reverb: {loud} dB after {time.monotonic() - started:.1f} s', file=sys.stderr)
            terminal.send(CTRL_Q)
            terminal.restored()
        self.assert_nothing_left()

    def test_a_label_inside_a_block(self):
        # How Strudel 1.4.0 registers a label inside a block: as a pattern of its own, which Orpheo's scan does not
        # count, so the patterns cannot all be matched to lines and the log says so, once.
        (self.path / 'zz-block.strudel').write_text(BLOCK, encoding='utf-8')
        with self.terminal() as terminal:
            terminal.contains('zz-block.strudel')
            terminal.send(DOWN + DOWN + '\r')
            terminal.contains('opened zz-block.strudel')
            terminal.contains('engine strudel: running', 60)
            terminal.send(F5)
            terminal.contains('playing', 30)
            terminal.send(F3 + F3)
            terminal.contains('layout: Plain', 5)
            terminal.contains(UNMATCHED, 15)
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
            print(f'\nafter killing Orpheo: browser processes left {left}, profile left {self.profiles()}',
                  file=sys.stderr)
            self.assertEqual(left, [], 'the browser outlived a killed Orpheo')
            ended_after_kill(terminal)
        # The profile and its lock file are left; the next start removes them, and says so.
        self.assertEqual(len(self.profiles()), 2, self.profiles())
        self.environment['ORPHEO_BROWSER'] = str(stand_in(self.path, 'browser', 'exit 1\n'))
        with self.terminal() as terminal:
            terminal.contains('live.strudel')
            terminal.send(DOWN + '\r')
            terminal.contains('engine strudel: failed', 30)
            terminal.send(F3 + F3)
            terminal.contains('layout: Plain', 5)
            terminal.contains(': 1 removed', 5)
            terminal.send(CTRL_Q)
            terminal.restored()
        self.assertEqual(self.profiles(), [])


def stand_in(folder, name, script):
    """A shell script standing in for the browser."""
    program = folder / name
    program.write_text('#!/bin/sh\n' + script, encoding='utf-8')
    program.chmod(0o755)
    return program


def ended_after_kill(terminal):
    """Lets the pseudo-terminal's session end after Orpheo was killed, as it does after a quit: it reports the exit,
    then waits to be released."""
    terminal.wait_for_report()
    terminal.wait_for_report()
    os.write(terminal.release, b'1')
    # Keep reading the terminal: macOS holds the session's exit until its output has been read.
    end = time.monotonic() + 10
    while terminal.process.poll() is None and time.monotonic() < end:
        terminal.pump()


@unittest.skipIf(os.name == 'nt', 'the journeys use a POSIX pseudo-terminal (Linux and macOS)')
class Profiles(Journeys):
    """No browser or network needed: a stand-in browser that never answers."""

    def stand_in(self, name, script):
        return stand_in(self.path, name, script)

    def waiting_browser(self, started):
        """A stand-in that, like Chromium, runs until the pipe Orpheo writes to (descriptor 3) is closed, which happens
        when Orpheo ends, however it ends."""
        return self.stand_in('browser', f'echo $$ >> "{started}"\nexec cat <&3 >/dev/null\n')

    def start_waiting(self, terminal, started):
        # Wait for this start's own line: an earlier stand-in may have written its own already.
        before = len(started.read_text().split()) if started.exists() else 0
        terminal.contains('live.strudel')
        terminal.send(DOWN + '\r')
        terminal.contains('engine strudel: starting', 10)
        end = time.monotonic() + 10
        while time.monotonic() < end and not (started.exists() and len(started.read_text().split()) > before):
            terminal.pump()
        pids = started.read_text().split()
        self.assertGreater(len(pids), before, 'the stand-in browser did not start')
        return int(pids[-1])

    def planted(self, cache):
        """A stale-looking profile in `cache`/orpheo that is a link to another folder (here a scratch one), as someone
        who could write there might plant it; returns the victim folder and a listing of it."""
        victim = self.path / ('victim-' + cache.name)
        (victim / 'sub').mkdir(parents=True)
        (victim / 'precious.txt').write_text('keep me')
        (victim / 'sub' / 'deep.txt').write_text('keep me too')
        (cache / 'orpheo').mkdir(parents=True, exist_ok=True)
        os.symlink(victim, cache / 'orpheo' / 'browser-0123456789abcdef')
        (cache / 'orpheo' / 'browser-0123456789abcdef.beat').write_text('1')
        return victim, sorted(str(p.relative_to(victim)) for p in victim.rglob('*'))

    def start_and_quit(self, failed_line, *more_lines, absent=(), once=(), **options):
        # A browser that exits at once: Orpheo goes through finding the folder and starting the browser.
        self.environment['ORPHEO_BROWSER'] = str(self.stand_in('browser', 'exit 1\n'))
        with self.terminal(**options) as terminal:
            terminal.contains('live.strudel')
            terminal.send(DOWN + '\r')
            terminal.contains('engine strudel: failed', 30)
            terminal.send(F3 + F3)
            terminal.contains('layout: Plain', 5)
            for line in (failed_line, *more_lines):
                self.logged(terminal, line)
            joined = ' '.join(line.strip('│ ') for line in terminal.display().split('\n'))
            for text in absent:
                self.assertNotIn(text, joined)
            for text in once:
                self.assertEqual(joined.count(text), 1, joined)
            terminal.send(CTRL_Q)
            terminal.restored()

    def started_cleanly(self):
        # The browser was started (and exited), with no warning and no refusal on the way.
        self.start_and_quit('the browser exited with status 1', absent=('could not establish', 'refused', 'belongs to',
                                                                      'others can write', 'is a link'))

    def logged(self, terminal, text, seconds=5):
        """Waits for `text` in the screen's lines joined with spaces, borders and padding dropped, so that a log line
        the panel wraps (a long cache path, as on macOS) is still found."""
        end = time.monotonic() + seconds
        while True:
            terminal.pump()
            joined = ' '.join(line.strip('│ ') for line in terminal.display().split('\n'))
            if text in joined:
                return
            if time.monotonic() >= end:
                raise AssertionError(f'Missing {text!r}:\n{terminal.display()}')

    def assert_untouched(self, cache, victim, before):
        self.assertEqual(sorted(str(p.relative_to(victim)) for p in victim.rglob('*')), before)
        self.assertEqual((victim / 'precious.txt').read_text(), 'keep me')
        self.assertTrue((cache / 'orpheo' / 'browser-0123456789abcdef').is_symlink())
        self.assertEqual((cache / 'orpheo' / 'browser-0123456789abcdef.beat').read_text(), '1')

    def test_planted_profiles_are_never_touched(self):
        # The sweep refuses a profile that is a link by its kind: the link, the old heartbeat file beside it and the
        # folder it points to stay; only this run's own profile comes and goes.
        victim, before = self.planted(self.cache)
        self.start_and_quit('1 not touched')
        self.assert_untouched(self.cache, victim, before)
        self.assertEqual(self.profiles(), ['browser-0123456789abcdef', 'browser-0123456789abcdef.beat'])

    def test_a_linked_profile_with_a_lock_it_can_take_is_refused(self):
        # As above, with a lock file beside the link that nobody holds: the sweep could lock it, and still refuses the
        # link by its kind; the lock file is not touched either.
        victim, before = self.planted(self.cache)
        (self.cache / 'orpheo' / 'browser-0123456789abcdef.lock').write_text('')
        self.start_and_quit('1 not touched')
        self.assert_untouched(self.cache, victim, before)
        self.assertEqual(self.profiles(), ['browser-0123456789abcdef', 'browser-0123456789abcdef.beat',
                                           'browser-0123456789abcdef.lock'])

    def linked_cache(self, read_only):
        """`<cache>/orpheo` is itself a link to another folder, which holds what looks like a stale profile."""
        victim = self.path / 'victim-root'
        (victim / 'browser-0123456789abcdef' / 'Default').mkdir(parents=True)
        (victim / 'browser-0123456789abcdef' / 'Default' / 'precious.txt').write_text('keep me')
        (victim / 'browser-0123456789abcdef.lock').write_text('')
        os.symlink(victim, self.cache / 'orpheo')
        before = sorted(str(p.relative_to(victim)) for p in victim.rglob('*'))
        if read_only:
            self.cache.chmod(0o555)
            self.addCleanup(self.cache.chmod, 0o755)
        self.start_and_quit('is a link; Orpheo uses only')
        self.assertEqual(sorted(str(p.relative_to(victim)) for p in victim.rglob('*')), before)
        self.assertTrue((self.cache / 'orpheo').is_symlink())

    def test_a_cache_folder_that_is_a_link_is_refused(self):
        self.linked_cache(False)

    @unittest.skipIf(hasattr(os, 'geteuid') and os.geteuid() == 0, 'root can write in any folder')
    def test_a_cache_folder_that_is_a_link_in_a_read_only_cache_is_refused(self):
        self.linked_cache(True)

    def test_the_next_start_removes_a_killed_orpheos_profile(self):
        # Orpheo is killed outright while its browser runs: the browser ends too (on Linux the kernel ends it with
        # Orpheo; on macOS it ends when the pipe from Orpheo closes, as Chromium does), so nothing keeps using the
        # profile, which is left with its lock file, unlocked. The next start removes both, and says so.
        started = self.path / 'started'
        self.environment['ORPHEO_BROWSER'] = str(self.waiting_browser(started))
        with self.terminal() as terminal:
            browser = self.start_waiting(terminal, started)
            self.assertEqual(len(self.profiles()), 2, self.profiles())
            os.kill(terminal.child, signal.SIGKILL)
            end = time.monotonic() + 10
            while time.monotonic() < end and alive(browser):
                time.sleep(0.1)
            self.assertFalse(alive(browser), 'the browser outlived a killed Orpheo')
            ended_after_kill(terminal)
        left = self.profiles()
        self.assertEqual(len(left), 2, left)
        self.start_and_quit(': 1 removed')
        self.assertEqual(self.profiles(), [])

    def test_two_orpheos_at_once_keep_their_own_profiles(self):
        # A second Orpheo starting while the first runs must not remove the first one's profile: its lock is held.
        started = self.path / 'started'
        self.environment['ORPHEO_BROWSER'] = str(self.waiting_browser(started))
        with self.terminal() as first:
            browser = self.start_waiting(first, started)
            mine = self.profiles()
            self.assertEqual(len(mine), 2, mine)
            with self.terminal() as second:
                other = self.start_waiting(second, started)
                self.assertNotEqual(browser, other)
                both = self.profiles()
                self.assertEqual(len(both), 4, both)
                self.assertTrue(set(mine) <= set(both), 'the second Orpheo removed the first one\'s profile')
                second.send(F3 + F3)
                second.contains('layout: Plain', 5)
                self.logged(second, '0 removed, 1 in use by another Orpheo')
                second.send(CTRL_Q)
                second.restored()
            self.assertEqual(self.profiles(), mine)
            self.assertTrue(alive(browser), 'the first Orpheo\'s browser was ended')
            first.send(CTRL_Q)
            first.restored()
        self.assertEqual(self.profiles(), [])

    def timed_start(self, failed_line):
        """As start_and_quit, with a stand-in that notes when it starts; returns the seconds from Enter to the browser
        starting, which is when the start-up sweep is over."""
        started = self.path / 'started-at'
        self.environment['ORPHEO_BROWSER'] = str(self.stand_in('browser', f'echo $$ >> "{started}"\nexit 1\n'))
        before = len(started.read_text().split()) if started.exists() else 0
        with self.terminal() as terminal:
            terminal.contains('live.strudel')
            began = time.monotonic()
            terminal.send(DOWN + '\r')
            end = began + 60
            while time.monotonic() < end and not (started.exists() and len(started.read_text().split()) > before):
                terminal.pump()
            took = time.monotonic() - began
            terminal.contains('engine strudel: failed', 30)
            terminal.send(F3 + F3)
            terminal.contains('layout: Plain', 5)
            self.logged(terminal, failed_line)
            terminal.send(CTRL_Q)
            terminal.restored()
        print(f'\nstart-up with the sweep: {took * 1000:.0f} ms', file=sys.stderr)
        return took

    def start_up_bound(self):
        """What a start with a sweep may take on this machine: a start with nothing to sweep, plus 1.5 s for the
        sweep's 250 ms, one removal call past it and a slow runner's hiccups. Before the bounds, 30,000 planted names
        took 4 s on a fast machine."""
        return self.timed_start('engine strudel: failed') + 1.5

    def test_many_planted_lock_files_do_not_hold_the_start_up(self):
        # 30,000 lock files without profiles, as anyone who can write in the folder could plant: the sweep reads the
        # names in one pass, tries 8 locks and stops, inside its 250 ms; before, this start took seconds.
        bound = self.start_up_bound()
        folder = self.cache / 'orpheo'
        for i in range(30000):
            (folder / f'browser-{i:016x}.lock').touch()
        took = self.timed_start('8 lone lock files removed')
        self.assertLess(took, bound)
        self.assertEqual(len(self.profiles()), 30000 - 8)

    def test_refused_entries_do_not_hide_a_stale_profile(self):
        # More links with profile names than the sweep tries locks, ahead of a stale profile in the listing: refused
        # entries count only towards the time, so the stale profile is removed at the first start.
        folder = self.cache / 'orpheo'
        folder.mkdir(parents=True)
        for i in range(12):
            os.symlink('/nonexistent', folder / f'browser-{i:016x}')
        stale = folder / 'browser-ffffffffffffffff'
        (stale / 'Default').mkdir(parents=True)
        (stale / 'Default' / 'Cookies').write_text('x')
        self.timed_start(': 1 removed')
        self.assertFalse(os.path.lexists(stale))
        self.assertEqual(len(self.profiles()), 12)

    def test_a_large_stale_profile_is_removed_over_several_starts(self):
        # 100,000 files take longer to remove than a start may spend: the sweep removes what it can in its time, a few
        # thousand entries a call, leaves the rest with its lock file unlocked, and the next starts go on until it is
        # gone.
        bound = self.start_up_bound()
        stale = self.cache / 'orpheo' / 'browser-eeeeeeeeeeeeeeee'
        for d in range(100):
            (stale / f'd{d}').mkdir(parents=True)
            for f in range(1000):
                (stale / f'd{d}' / f'f{f}').touch()
        took = self.timed_start('1 partly removed')
        self.assertLess(took, bound)
        self.assertTrue(stale.is_dir())
        self.assertEqual(self.profiles(), ['browser-eeeeeeeeeeeeeeee', 'browser-eeeeeeeeeeeeeeee.lock'])
        # Every start removes at least one call's worth (4,000 entries), so about 26 starts finish it on any machine;
        # a fast one needs 3 or 4.
        left = sum(1 for _ in stale.rglob('*'))
        for attempt in range(30):
            if not stale.exists():
                break
            took = self.timed_start('stale browser profiles in')
            self.assertLess(took, bound)
            now = sum(1 for _ in stale.rglob('*')) if stale.exists() else 0
            self.assertLess(now, left, 'a start made no progress')
            left = now
        self.assertEqual(self.profiles(), [])

    @unittest.skipIf(hasattr(os, 'geteuid') and os.geteuid() == 0, 'root can read any folder')
    def test_a_profiles_folder_orpheo_cannot_read_is_said(self):
        # Write and search permission without read (mode 0300): profiles can be made but not listed, so none is ever
        # removed by a sweep; the log says so once.
        folder = self.cache / 'orpheo'
        folder.mkdir(parents=True)
        folder.chmod(0o300)
        self.addCleanup(folder.chmod, 0o700)
        self.start_and_quit('cannot be read, so profiles')

    @unittest.skipIf(hasattr(os, 'geteuid') and os.geteuid() == 0, 'root can write in any folder')
    def test_a_cache_orpheo_cannot_write_is_refused(self):
        victim, before = self.planted(self.cache)
        (self.cache / 'orpheo').chmod(0o555)
        self.addCleanup((self.cache / 'orpheo').chmod, 0o755)
        self.start_and_quit('Orpheo cannot write in')
        self.assert_untouched(self.cache, victim, before)

    @unittest.skipIf(hasattr(os, 'geteuid') and os.geteuid() == 0, 'root owns the folders it makes for anyone')
    def test_a_profiles_folder_others_can_write_is_refused(self):
        # Someone else who can write to the profiles folder could delete a held lock file or swap a live profile: the
        # folder is refused, with how to fix it, before anything in it is touched.
        victim, before = self.planted(self.cache)
        (self.cache / 'orpheo').chmod(0o777)
        self.addCleanup((self.cache / 'orpheo').chmod, 0o700)
        self.start_and_quit('others can write to', 'chmod go-w')
        self.assert_untouched(self.cache, victim, before)
        self.assertEqual(self.profiles(), ['browser-0123456789abcdef', 'browser-0123456789abcdef.beat'])

    @unittest.skipIf(hasattr(os, 'geteuid') and os.geteuid() == 0, 'root owns the folders it makes for anyone')
    def test_a_cache_root_others_can_write_is_refused(self):
        # The same one folder up: XDG_CACHE_HOME itself is world-writable and not sticky. Nothing is made in it.
        self.cache.chmod(0o777)
        self.addCleanup(self.cache.chmod, 0o700)
        self.start_and_quit('others can write to')
        self.assertFalse(self.temp.exists())

    @unittest.skipIf(hasattr(os, 'geteuid') and os.geteuid() == 0, 'root owns the folders it makes for anyone')
    def test_a_sticky_cache_root_holds_a_private_profiles_folder(self):
        # A sticky world-writable XDG_CACHE_HOME, as /tmp is: others may add names there but not remove or rename the
        # user's own profiles folder, which Orpheo makes private in it.
        self.cache.chmod(0o1777)
        self.addCleanup(self.cache.chmod, 0o700)
        self.started_cleanly()
        self.assertEqual(stat.S_IMODE(self.temp.stat().st_mode), 0o700)

    def test_a_profiles_folder_of_another_user_is_refused(self):
        # A profiles folder made beforehand by another user, as an attacker sharing the cache's parent might: made
        # with sudo, or as another user of a user namespace that maps more users than the caller's.
        plant = f"mkdir -m 755 '{self.temp}' && chown 4242:4242 '{self.temp}'"
        if subprocess.run(['sudo', '-n', 'true'], capture_output=True).returncode == 0:
            how = ['sudo', '-n', 'sh', '-c']
        elif sys.platform.startswith('linux') and subprocess.run(
                ['unshare', '--map-root-user', '--map-auto', 'true'], capture_output=True).returncode == 0:
            how = ['unshare', '--map-root-user', '--map-auto', 'sh', '-c']
        else:
            self.skipTest('no sudo and no mapped user namespace to make a folder of another user with')
        subprocess.run([*how, plant], check=True)
        self.addCleanup(subprocess.run, [*how, f"rmdir '{self.temp}'"], check=False)
        self.start_and_quit('belongs to another user')
        self.assertEqual(self.profiles(), [])

    @unittest.skipUnless(sys.platform.startswith('linux') and hasattr(os, 'unshare'), 'user namespaces are Linux only')
    def test_a_folder_whose_owner_cannot_be_told_is_used_with_a_note(self):
        # In a user namespace without a mapping every file seems to be the overflow user's, the process's own user
        # included, so nobody can tell whose the folders are: Orpheo goes on, and says so once.
        if subprocess.run([sys.executable, '-c', 'import os; os.unshare(os.CLONE_NEWUSER)']).returncode != 0:
            self.skipTest('this machine does not allow user namespaces')
        self.start_and_quit('could not establish who may change', 'the browser exited with status 1',
                           once=('could not establish',), user_namespace=True)
        self.assertEqual(self.profiles(), [])

    @unittest.skipIf(sys.platform == 'win32' or os.geteuid() == 0, "the system's folders are root's own")
    def test_a_cache_root_the_system_owns_is_refused(self):
        # The system's own folder passes on the way, but Orpheo cannot make its profiles folder there.
        self.environment['XDG_CACHE_HOME'] = '/'
        self.start_and_quit('could not be made')

    def test_a_cache_root_that_is_a_link_is_followed(self):
        # XDG_CACHE_HOME names a link in a folder of the user's own: the walk follows it, checks where it leads, and
        # the profiles folder is made there.
        target = self.path / 'elsewhere'
        target.mkdir(mode=0o700)
        os.symlink(target, self.path / 'xdg')
        self.environment['XDG_CACHE_HOME'] = str(self.path / 'xdg')
        self.started_cleanly()
        self.assertEqual([p.name for p in target.iterdir()], ['orpheo'])

    @unittest.skipIf(hasattr(os, 'geteuid') and os.geteuid() == 0, 'root owns the folders it makes for anyone')
    def test_a_link_in_a_folder_others_can_write_is_refused(self):
        # In a world-writable folder, sticky or not, a link could be anyone's: never followed. The non-sticky folder
        # is refused itself, before its link is reached.
        target = self.path / 'elsewhere'
        target.mkdir(mode=0o700)
        for mode, line in ((0o1777, 'is a link in a folder others can add to'), (0o777, 'others can write to')):
            shared = self.path / f'shared-{mode:o}'
            shared.mkdir()
            shared.chmod(mode)
            os.symlink(target, shared / 'xdg')
            self.environment['XDG_CACHE_HOME'] = str(shared / 'xdg')
            self.start_and_quit(line)
            self.assertEqual(list(target.iterdir()), [])

    def test_link_loops_and_long_chains_are_refused(self):
        # A loop, and a chain of 41 links, end at the 41st link; a chain of 40 is followed to the end.
        os.symlink(self.path / 'loop-b', self.path / 'loop-a')
        os.symlink(self.path / 'loop-a', self.path / 'loop-b')
        self.environment['XDG_CACHE_HOME'] = str(self.path / 'loop-a')
        self.start_and_quit('more than 40 links')
        for count, line in ((41, 'more than 40 links'), (40, None)):
            # Under the resolved folder, so that no link on the way to it (macOS's /var) counts towards the 40.
            chain = Path(os.path.realpath(self.path)) / f'chain-{count}'
            chain.mkdir()
            real = chain / 'real'
            real.mkdir(mode=0o700)
            for n in range(count):
                os.symlink(chain / f'l{n + 1}' if n + 1 < count else real, chain / f'l{n}')
            self.environment['XDG_CACHE_HOME'] = str(chain / 'l0')
            if line:
                self.start_and_quit(line)
                self.assertEqual(list(real.iterdir()), [])
            else:
                self.started_cleanly()
                self.assertEqual([p.name for p in real.iterdir()], ['orpheo'])

    @unittest.skipUnless(sys.platform != 'win32' and 'HOME' in os.environ, 'the default place is under HOME')
    def test_the_default_place_starts_without_a_warning(self):
        # No XDG_CACHE_HOME: the profiles go under the real home folder (~/.cache on Linux, ~/Library/Caches on
        # macOS), checked from / down with no warning and no refusal on an ordinary machine.
        self.environment['XDG_CACHE_HOME'] = ''
        self.started_cleanly()

    def test_a_cache_root_in_a_folder_the_user_made_in_tmp_is_used(self):
        # XDG_CACHE_HOME in a folder the user made in /tmp: /tmp is the system's, sticky, and the user's folder in it
        # is theirs alone. On macOS /tmp is a link to /private/tmp, in the system's own /.
        made = Path(tempfile.mkdtemp(prefix='orpheo-tmp-', dir='/tmp'))
        self.addCleanup(shutil.rmtree, made, True)
        self.environment['XDG_CACHE_HOME'] = str(made / 'cache')
        self.started_cleanly()
        self.assertTrue((made / 'cache' / 'orpheo').is_dir())

    def test_a_cache_root_under_another_users_folder_is_refused(self):
        # XDG_CACHE_HOME inside a folder another user owns: refused there, whatever is below.
        theirs = self.path / 'theirs'
        plant = f"mkdir -m 755 '{theirs}' && mkdir -m 777 '{theirs}/cache' && chown -R 4242:4242 '{theirs}'"
        if subprocess.run(['sudo', '-n', 'true'], capture_output=True).returncode == 0:
            how = ['sudo', '-n', 'sh', '-c']
        elif sys.platform.startswith('linux') and subprocess.run(
                ['unshare', '--map-root-user', '--map-auto', 'true'], capture_output=True).returncode == 0:
            how = ['unshare', '--map-root-user', '--map-auto', 'sh', '-c']
        else:
            self.skipTest('no sudo and no mapped user namespace to make a folder of another user with')
        subprocess.run([*how, plant], check=True)
        self.addCleanup(subprocess.run, [*how, f"rm -rf '{theirs}'"], check=False)
        self.environment['XDG_CACHE_HOME'] = str(theirs / 'cache')
        # The walk names folders as it resolved them (on macOS the temporary folder is under the /var link).
        self.start_and_quit('belongs to another user', f'cache folder walk: {os.path.realpath(theirs)}: another user')

    def test_a_home_cache_that_is_a_link_to_the_users_own_folder_is_used(self):
        # ~/.cache a link to a folder of the user's elsewhere, as dotfile managers make it.
        home = self.path / 'home'
        home.mkdir(mode=0o700)
        real = self.path / 'real-cache'
        real.mkdir(mode=0o700)
        os.symlink(real, home / '.cache')
        self.environment.update({'XDG_CACHE_HOME': '', 'HOME': str(home)})
        if sys.platform == 'darwin':
            (home / 'Library').mkdir()
            os.symlink(real, home / 'Library' / 'Caches')
        self.started_cleanly()
        self.assertEqual([p.name for p in real.iterdir()], ['orpheo'])

    @unittest.skipUnless(sys.platform.startswith('linux'), 'an overlay mount is Linux only')
    def test_a_home_on_an_overlay_is_used_with_a_warning(self):
        # A home folder on a file system whose owners Orpheo cannot trust (here an overlay, as in a container): one
        # warning, and Orpheo goes on.
        if subprocess.run(['sudo', '-n', 'true'], capture_output=True).returncode != 0:
            self.skipTest('mounting an overlay needs sudo')
        base = self.path / 'overlay'
        for sub in ('low', 'up', 'work', 'merged'):
            (base / sub).mkdir(parents=True)
        subprocess.run(['sudo', '-n', 'mount', '-t', 'overlay', 'overlay', '-o',
                        f'lowerdir={base}/low,upperdir={base}/up,workdir={base}/work', str(base / 'merged')], check=True)
        self.addCleanup(subprocess.run, ['sudo', '-n', 'rm', '-rf', str(base / 'work')], check=False)
        self.addCleanup(subprocess.run, ['sudo', '-n', 'umount', str(base / 'merged')], check=False)
        self.environment.update({'XDG_CACHE_HOME': '', 'HOME': str(base / 'merged')})
        self.start_and_quit('could not establish who may change', 'the browser exited with status 1')
        # A home reached through a link in that overlay, as Fedora Atomic's /home links to var/home on a composefs /:
        # the link is followed under the same one warning, and the profiles go where it leads.
        home = self.path / 'real-home'
        home.mkdir(mode=0o700)
        subprocess.run(['sudo', '-n', 'ln', '-s', str(home), str(base / 'merged' / 'home')], check=True)
        self.environment['HOME'] = str(base / 'merged' / 'home')
        self.start_and_quit('could not establish who may change', 'the browser exited with status 1',
                            once=('could not establish',))
        self.assertTrue((home / '.cache' / 'orpheo').is_dir() or (home / 'Library').exists())

    def mapped_namespace(self, uid_map, gid_map, inner):
        """Skips unless `id -u` in a user namespace with these maps, written from outside as the journey terminal
        writes them, says `inner`."""
        from test_tui import Terminal
        probe = Path(tempfile.mkdtemp(prefix='orpheo-ns-'))
        self.addCleanup(shutil.rmtree, probe, True)
        script = probe / 'id.sh'
        script.write_text(f'#!/bin/sh\nid -u > "{probe}/uid"\n')
        script.chmod(0o755)
        try:
            Terminal.run_mapped([str(script)], (uid_map, gid_map))
            got = (probe / 'uid').read_text().strip()
        except Exception as e:
            self.skipTest(f'no user namespace with that map here ({e})')
        if got != str(inner):
            self.skipTest(f'no user namespace with that map here (inside, uid {got})')

    @unittest.skipUnless(sys.platform.startswith('linux'), 'user namespaces are Linux only')
    def test_the_default_place_starts_where_only_the_user_is_mapped(self):
        # `unshare -r`, bwrap, flatpak: the user is mapped (here to 0) and the host's root is not, so the system's
        # folders show as the overflow user's: whose they are cannot be told. One warning, and the default place is
        # used.
        uid, gid = os.getuid(), os.getgid()
        self.mapped_namespace(f'0 {uid} 1', f'0 {gid} 1', 0)
        self.environment['XDG_CACHE_HOME'] = ''
        self.start_and_quit('could not establish who may change', 'the browser exited with status 1',
                            once=('could not establish',), user_map=(f'0 {uid} 1', f'0 {gid} 1'))

    @unittest.skipUnless(sys.platform.startswith('linux'), 'user namespaces are Linux only')
    def test_the_default_place_starts_in_a_keep_id_container(self):
        # toolbox, distrobox, rootless podman with keep-id: the namespace's 0 is a subordinate host user, the user
        # keeps their own id (inner 1000), and the host's root is not mapped. One warning, and the default place is
        # used.
        if subprocess.run(['sudo', '-n', 'true'], capture_output=True).returncode != 0:
            self.skipTest('a map of another host user needs root (sudo)')
        uid, gid = os.getuid(), os.getgid()
        self.mapped_namespace(f'0 100001 1\\n1000 {uid} 1', f'0 100001 1\\n1000 {gid} 1', 1000)
        self.environment['XDG_CACHE_HOME'] = ''
        self.start_and_quit('could not establish who may change', 'the browser exited with status 1',
                            once=('could not establish',),
                            user_map=(f'0 100001 1\\n1000 {uid} 1', f'0 100001 1\\n1000 {gid} 1'))

    @unittest.skipIf(hasattr(os, 'geteuid') and os.geteuid() == 0, 'root owns the folders it makes for anyone')
    @unittest.skipIf(sys.platform == 'win32', 'POSIX paths')
    def test_two_leading_slashes_are_one_root(self):
        # `//tmp/x/mine` is `/tmp/x/mine` on POSIX, not a share named `tmp/x`: every folder from / down is checked, so
        # a folder others can write to on the way is refused.
        shared = self.path / 'open'
        shared.mkdir()
        shared.chmod(0o777)
        self.addCleanup(shared.chmod, 0o700)
        self.environment['XDG_CACHE_HOME'] = '/' + str(shared / 'mine')
        self.start_and_quit('others can write to')
        self.assertEqual(list(shared.iterdir()), [])

    @unittest.skipUnless(sys.platform.startswith('linux'), '/proc/self is Linux')
    def test_a_proc_self_link_is_resolved_and_walked(self):
        # `/proc/self/cwd` is a link whose target is the real folder (here the test's own): it is followed and its
        # target walked from the root. /proc's owners cannot be told, so the one warning is given.
        self.environment['XDG_CACHE_HOME'] = '/proc/self/cwd/cache'
        self.start_and_quit('the browser exited with status 1', once=('could not establish',))
        self.assertTrue(self.temp.is_dir())
        # A target that is a path to something else (fd 0, the terminal): not a folder, refused.
        self.environment['XDG_CACHE_HOME'] = '/proc/self/fd/0/cache'
        self.start_and_quit('is not a folder')
        # A target that is not a path (a pipe's `pipe:[N]`, here a link holding that text) names nothing: refused,
        # never another place instead, since the user named this folder; the refusal and the debug line agree.
        os.symlink('pipe:[123]', self.path / 'pipe')
        self.environment['XDG_CACHE_HOME'] = str(self.path / 'pipe' / 'cache')
        self.start_and_quit(f"{self.path / 'pipe'} points to pipe:[123], which is not there",
                            'missing -> refused (a link on the way leads nowhere)')

    def test_a_dangling_link_in_a_built_in_place_skips_to_the_next(self):
        # ~/Library/Caches a link to nothing (by reading, macOS's place): the place does not apply, as if the folder
        # were missing, and ~/.cache is used; the same holds on any system, the places being the same list. The
        # variable the user names is different: a dangling link on its way stops the start (above).
        home = self.path / 'home'
        home.mkdir(mode=0o700)
        os.symlink(self.path / 'nowhere', home / 'Library')
        self.environment.update({'XDG_CACHE_HOME': '', 'HOME': str(home)})
        self.started_cleanly()
        self.assertTrue((home / '.cache' / 'orpheo').is_dir())
        self.assertFalse((self.path / 'nowhere').exists())

    def test_a_cache_root_ending_in_a_dot_is_the_folder(self):
        # `cache/.` and `cache/` name the cache folder itself; `cache/..` is refused with a clear line.
        self.environment['XDG_CACHE_HOME'] = str(self.cache) + '/./'
        self.start_and_quit('the browser exited with status 1')
        self.assertEqual(self.profiles(), [])
        self.assertTrue(self.temp.is_dir())
        self.environment['XDG_CACHE_HOME'] = str(self.cache) + '/..'
        self.start_and_quit('which ends in ..; set it to the folder itself')

    def test_a_relative_cache_folder_is_ignored(self):
        # A relative XDG_CACHE_HOME is ignored, as the XDG specification requires: the profile goes under HOME.
        relative = self.path / 'relative'
        victim, before = self.planted(relative)
        home = self.path / 'home'
        home.mkdir()
        self.environment.update({'XDG_CACHE_HOME': 'relative', 'HOME': str(home)})
        self.start_and_quit('the browser exited with status 1')
        self.assert_untouched(relative, victim, before)
        self.assertEqual(sorted(p.name for p in (home / '.cache' / 'orpheo').iterdir()), [])

    def test_a_browser_that_never_answers_is_ended(self):
        # As a launcher script that does not pass the pipe on would: it runs, and never says anything.
        started = self.path / 'started'
        self.environment['ORPHEO_BROWSER'] = str(self.stand_in('browser', f'echo $$ >> "{started}"\nexec sleep 600\n'))
        with self.terminal() as terminal:
            terminal.contains('live.strudel')
            terminal.send(DOWN + '\r')
            terminal.contains('engine strudel: starting', 10)
            terminal.contains('engine strudel: failed', 45)
            terminal.send(F3 + F3)
            terminal.contains('layout: Plain', 5)
            terminal.contains('did not answer on its DevTools pipe within 30 seconds', 5)
            first = int(started.read_text().split()[0])
            end = time.monotonic() + 10
            while time.monotonic() < end and alive(first):
                terminal.pump()
            self.assertFalse(alive(first), 'the browser that never answered is still running')
            # F2 starts the engine again, with a new browser.
            terminal.send(F2)
            end = time.monotonic() + 15
            while time.monotonic() < end and len(started.read_text().split()) < 2:
                terminal.pump()
            pids = [int(pid) for pid in started.read_text().split()]
            self.assertEqual(len(pids), 2, 'F2 did not start a new browser')
            terminal.send(CTRL_Q)
            terminal.restored()
        end = time.monotonic() + 5
        while time.monotonic() < end and alive(pids[1]):
            time.sleep(0.1)
        self.assertFalse(alive(pids[1]), 'the second browser outlived Orpheo')
        self.assertEqual(self.profiles(), [])


def alive(pid):
    """True while process `pid` runs (a zombie, ended but not yet reaped by its parent, counts as ended)."""
    done = subprocess.run(['ps', '-o', 'stat=', '-p', str(pid)], capture_output=True, text=True)
    state = done.stdout.strip()
    return bool(state) and not state.startswith('Z')


if __name__ == '__main__':
    unittest.main(verbosity=2)
