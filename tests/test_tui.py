"""Drive the built Orpheo in a POSIX pseudo-terminal, as a user would. The journeys assert on what is on screen and
on disk, never on positions, so the layouts can change without touching them."""

import codecs
import os
from pathlib import Path
import select
import signal
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest

from harness import (ALT_DOT, ALT_ENTER, BINARY, CTRL_DOT, CTRL_ENTER, CTRL_N, CTRL_Q, CTRL_S, CTRL_T, DOWN, END, ESCAPE,
                     F2, F3, F4, F5, F6, FIRST, LEFT, PAGE_UP, PATTERNS, RIGHT, ROOT, SECOND, SHIFT_LEFT, TAB, UP, mouse,
                     workspace)

if os.name != 'nt':
    import fcntl
    import pty
    import termios

    sys.path.insert(0, str(ROOT / '.artifacts/pty-python'))
    import pyte


class Terminal:
    """Orpheo in a pseudo-terminal, behind tests/pty_session.py, which reports its exit status and whether it put
    the terminal's modes back. These journeys run on the null engine, whatever browser the machine has."""

    def __init__(self, *args, cwd, columns=80, rows=24, engine='null', config_home=None, user_namespace=False,
                 user_map=None):
        self.master, self.slave = pty.openpty()
        self.screen = pyte.Screen(columns, rows)
        self.stream = pyte.Stream(self.screen)
        self.decoder = codecs.getincrementaldecoder('utf-8')('replace')
        self.raw = bytearray()
        self.reports = bytearray()
        self.resize(columns, rows)

        # `user_map`: (uid map, gid map) for a user namespace of Orpheo's own, written from outside once the child has
        # made it, as a container runtime does: by this process when the maps name only its own ids, else by root
        # (sudo). Either way Orpheo's ids are already the inner ones the maps give the caller, so it needs no
        # capabilities in the namespace.
        if user_map:
            made, self.made_ns = os.pipe()
            self.go_ns, go = os.pipe()
            self.map_writer = threading.Thread(target=Terminal.write_maps, args=(made, go, user_map), daemon=True)
            self.map_writer.start()

        def attach_terminal():
            if user_namespace:
                # A user namespace without a mapping, as some sandboxes run programs: the process's user is then the
                # overflow user, who seems to own every file.
                os.unshare(os.CLONE_NEWUSER)
            if user_map:
                os.unshare(os.CLONE_NEWUSER)
                os.write(self.made_ns, str(os.getpid()).encode())
                os.read(self.go_ns, 1)
            os.setsid()
            fcntl.ioctl(0, termios.TIOCSCTTY, 0)

        self.report, reply = os.pipe()
        release, self.release = os.pipe()
        env = dict(os.environ, TERM='xterm-256color')
        # The user's own configuration file stays out of the journeys: a folder of the test's own, empty unless given.
        if config_home is None:
            self.config_home = tempfile.TemporaryDirectory(prefix='orpheo-config-')
            config_home = self.config_home.name
        env['XDG_CONFIG_HOME'] = str(config_home)
        for name in ('WT_SESSION', 'TERM_PROGRAM', 'KITTY_WINDOW_ID', 'VTE_VERSION', 'TMUX'):
            env[name] = ''
        try:
            self.process = subprocess.Popen(
                [sys.executable, ROOT / 'tests/pty_session.py', str(reply), str(release), BINARY, '--engine', engine,
                 *args],
                stdin=self.slave, stdout=self.slave, stderr=self.slave, cwd=cwd,
                preexec_fn=attach_terminal, pass_fds=(reply, release), env=env)
            if user_map:
                self.map_writer.join(10)
                os.close(self.made_ns)
                os.close(self.go_ns)
        except BaseException:
            for descriptor in (self.master, self.slave, self.report, self.release):
                os.close(descriptor)
            raise
        finally:
            os.close(reply)
            os.close(release)

    @staticmethod
    def write_maps(made, go, user_map):
        """Reads the child's pid from `made`, writes its user namespace's maps, and releases it through `go`."""
        pid = int(os.read(made, 32))
        os.close(made)
        own = all(line.split()[1] in (str(os.getuid()), str(os.getgid()))
                  for line in (*user_map[0].split('\\n'), *user_map[1].split('\\n')))
        try:
            if own:
                try:
                    with open(f'/proc/{pid}/setgroups', 'w') as f:
                        f.write('deny')
                    for name, text in (('uid_map', user_map[0]), ('gid_map', user_map[1])):
                        with open(f'/proc/{pid}/{name}', 'w') as f:
                            f.write(text.replace('\\n', '\n'))
                except PermissionError:
                    # Some systems (Ubuntu's AppArmor) let only root write even a user's own map.
                    own = False
            if not own:
                script = (f"printf '{user_map[0]}\\n' > /proc/{pid}/uid_map && "
                          f"printf '{user_map[1]}\\n' > /proc/{pid}/gid_map")
                subprocess.run(['sudo', '-n', 'sh', '-c', script], check=True, capture_output=True)
        finally:
            os.write(go, b'x')
            os.close(go)

    @staticmethod
    def run_mapped(command, user_map):
        """Runs `command` in a user namespace with `user_map` (uid map, gid map; lines joined by a literal `\\n`),
        written from outside as for the journeys."""
        made_r, made_w = os.pipe()
        go_r, go_w = os.pipe()
        failed = []

        def writer():
            try:
                Terminal.write_maps(made_r, go_w, user_map)
            except Exception as e:
                failed.append(e)

        thread = threading.Thread(target=writer, daemon=True)
        thread.start()

        def enter():
            os.unshare(os.CLONE_NEWUSER)
            os.write(made_w, str(os.getpid()).encode())
            os.read(go_r, 1)

        try:
            subprocess.run(command, preexec_fn=enter, check=True, timeout=30)
        finally:
            thread.join(10)
            os.close(made_w)
            os.close(go_r)
        if failed:
            raise failed[0]

    def __enter__(self):
        try:
            self.child = self.wait_for_report()
        except BaseException:
            self.__exit__()
            raise
        return self

    def __exit__(self, *_):
        try:
            if self.process.poll() is None:
                try:
                    os.killpg(self.process.pid, signal.SIGKILL)
                except (ProcessLookupError, PermissionError):
                    self.process.kill()
                self.process.wait(timeout=5)
        finally:
            for descriptor in (self.master, self.slave, self.report, self.release):
                os.close(descriptor)

    def resize(self, columns, rows):
        self.screen.resize(lines=rows, columns=columns)
        fcntl.ioctl(self.slave, termios.TIOCSWINSZ, struct.pack('HHHH', rows, columns, 0, 0))

    def send(self, text):
        os.write(self.master, text.encode())
        # Keys a human types arrive apart; an Escape followed at once by text would read as Alt.
        time.sleep(0.03)

    def pump(self, timeout=.05):
        if not select.select([self.master], [], [], timeout)[0]:
            return False
        try:
            data = os.read(self.master, 65536)
        except OSError:
            return False
        if not data:
            return False
        self.raw.extend(data)
        self.stream.feed(self.decoder.decode(data))
        return True

    def display(self):
        return '\n'.join(self.screen.display)

    def contains(self, text, seconds=15):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            self.pump()
            if text in self.display():
                return
            if self.process.poll() is not None:
                break
        raise AssertionError(f'Missing {text!r}, exit {self.process.poll()}:\n{self.display()}')

    def lacks(self, text, seconds=0.5):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            self.pump()
        if text in self.display():
            raise AssertionError(f'Unexpected {text!r}:\n{self.display()}')

    def where(self, text, from_row=0, seconds=15):
        """The column and row (0-based) where `text` first shows, from row `from_row` on, once it shows."""
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            self.pump()
            for row, line in enumerate(self.screen.display):
                if row >= from_row and text in line:
                    return line.index(text), row
        raise AssertionError(f'Missing {text!r} to point at:\n{self.display()}')

    def mouse(self, button, column, row, release=False):
        """An SGR mouse report at a 0-based cell."""
        self.send(f'\x1b[<{button};{column + 1};{row + 1}{"m" if release else "M"}')

    def click(self, text, from_row=0, times=1):
        """Clicks the middle of `text` where it shows, with the left button, `times` in a row (a double click)."""
        column, row = self.where(text, from_row)
        column += len(text) // 2
        for _ in range(times):
            self.mouse(0, column, row)
            self.mouse(0, column, row, release=True)
        # Past the double-click window, so the next click starts its own count.
        time.sleep(0.45)

    def wheel(self, text, up=True, shift=False, from_row=0):
        column, row = self.where(text, from_row)
        self.mouse((64 if up else 65) + (4 if shift else 0), column, row)

    def wait_for_report(self):
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            newline = self.reports.find(b'\n')
            if newline >= 0:
                value = int(self.reports[:newline])
                del self.reports[:newline + 1]
                return value
            self.pump()
            if select.select([self.report], [], [], 0)[0]:
                data = os.read(self.report, 128)
                if not data:
                    break
                self.reports.extend(data)
        raise AssertionError(f'Orpheo did not report its state: {self.raw[-500:]!r}\n{self.display()}')

    def restored(self, status=0):
        exit_code = self.wait_for_report()
        restored_mode = self.wait_for_report()
        while self.pump(0):
            pass
        if exit_code != status:
            raise AssertionError(f'Orpheo exited {exit_code}: {self.raw[-500:]!r}')
        if not restored_mode:
            raise AssertionError(f'Terminal mode was not restored: {self.raw[-700:]!r}')
        for sequence in (b'\x1b[?1049l', b'\x1b[<u', b'\x1b[?25h'):
            if sequence not in self.raw:
                raise AssertionError(f'Missing terminal restoration sequence {sequence!r}')
        os.write(self.release, b'1')
        self.process.wait(timeout=5)


def open_first(terminal):
    """Open a.strudel, the first file, from the file list."""
    terminal.contains('a.strudel')
    terminal.contains('b.strudel')
    terminal.send('\r')
    terminal.contains('Workspace › a.strudel')
    terminal.contains('note("c e g")')


@unittest.skipIf(os.name == 'nt', 'POSIX PTY journeys run on Linux and macOS')
class Journeys(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory(prefix='orpheo-tui-')
        self.addCleanup(self.folder.cleanup)
        self.path = Path(self.folder.name)
        workspace(self.path)

    def test_start_lists_pattern_files_and_opening_one_starts_its_engine(self):
        with Terminal(cwd=self.path) as terminal:
            terminal.contains('a.strudel')
            terminal.contains('b.strudel')
            terminal.contains('Enter opens it')
            terminal.lacks('.hidden')
            terminal.lacks('null engine ready')
            terminal.send('\r')
            terminal.contains('null engine ready')
            terminal.contains('○ silent')
            terminal.send(CTRL_Q)
            terminal.restored()

    def test_edit_evaluate_hush_and_save(self):
        with Terminal(str(self.path), cwd=ROOT) as terminal:
            open_first(terminal)
            terminal.send('x')
            terminal.contains('(modified)')
            # Ctrl+Enter evaluates the block at the caret: the first line only, since a blank line follows it.
            terminal.send(CTRL_ENTER)
            terminal.contains('eval #1 block lines 1-1')
            terminal.send(CTRL_DOT)
            terminal.contains('hush')
            # The fallbacks for terminals without the kitty keyboard protocol.
            terminal.send(DOWN + DOWN)
            terminal.send(ALT_ENTER)
            terminal.contains('eval #2 block lines 3-4')
            terminal.send(F5)
            terminal.contains('eval #3 document lines 1-4')
            terminal.send(ALT_DOT)
            terminal.send(CTRL_S)
            terminal.contains('saved a.strudel')
            terminal.lacks('(modified)')
            self.assertEqual((self.path / 'a.strudel').read_bytes(), ('x' + FIRST).encode())
            terminal.send(CTRL_Q)
            terminal.restored()

    def test_quit_with_unsaved_changes_asks_and_can_cancel_save_or_discard(self):
        with Terminal(str(self.path), cwd=ROOT) as terminal:
            open_first(terminal)
            terminal.send('1')
            terminal.send(CTRL_Q)
            terminal.contains('Unsaved changes in a.strudel')
            terminal.send(ESCAPE)
            terminal.lacks('Unsaved changes')
            terminal.send('2')
            terminal.send(CTRL_Q)
            terminal.contains('Unsaved changes in a.strudel')
            terminal.send('y')
            terminal.restored()
        self.assertEqual((self.path / 'a.strudel').read_bytes(), ('12' + FIRST).encode())
        with Terminal(str(self.path), cwd=ROOT) as terminal:
            open_first(terminal)
            terminal.send('3')
            # Ctrl+C asks too.
            terminal.send('\x03')
            terminal.contains('Unsaved changes in a.strudel')
            terminal.send('n')
            terminal.restored()
        self.assertEqual((self.path / 'a.strudel').read_bytes(), ('12' + FIRST).encode())

    def test_quit_without_changes_does_not_ask(self):
        with Terminal(str(self.path), cwd=ROOT) as terminal:
            open_first(terminal)
            terminal.send(CTRL_Q)
            terminal.restored()

    def test_several_files_stay_open_with_their_changes(self):
        with Terminal(str(self.path), cwd=ROOT) as terminal:
            open_first(terminal)
            terminal.send('z')
            terminal.send(ESCAPE + ESCAPE)  # leave the editor, then back to the files
            terminal.contains('nothing playing')
            terminal.send(RIGHT + '\r')  # the next tile
            terminal.contains('Workspace › b.strudel')
            terminal.contains('sound("hh*4")')
            terminal.send(ESCAPE + ESCAPE)
            terminal.contains('nothing playing')
            terminal.send(LEFT + '\r')
            terminal.contains('zs("bd sd")')
            terminal.contains('(modified)')
            terminal.send(CTRL_Q)
            terminal.contains('Unsaved changes in a.strudel')
            terminal.send('n')
            terminal.restored()
        self.assertEqual((self.path / 'a.strudel').read_bytes(), FIRST.encode())
        self.assertEqual((self.path / 'b.strudel').read_bytes(), SECOND.encode())

    def test_new_file_tempo_and_engine_toggle(self):
        with Terminal(str(self.path), cwd=ROOT) as terminal:
            terminal.contains('a.strudel')
            terminal.send(CTRL_N)
            terminal.contains('New file name:')
            terminal.send('sub/escape.strudel\r')
            terminal.contains('cannot create "sub/escape.strudel"')
            terminal.send('\x7f' * 20 + 'c.strudel\r')
            terminal.contains('Workspace › c.strudel')
            terminal.send('stack(s("bd"))')
            terminal.send(CTRL_S)
            terminal.contains('saved c.strudel')
            terminal.send(CTRL_T)
            terminal.contains('Tempo (bpm):')
            terminal.send('132\r')
            terminal.contains('tempo 132.0 bpm')
            terminal.send(F2)
            terminal.contains('null engine stopped')
            terminal.send(CTRL_ENTER)
            terminal.contains('the engine is not running')
            terminal.contains(' stopped ')
            terminal.send(F2)
            terminal.contains('○ silent')
            terminal.send(CTRL_Q)
            terminal.restored()
        self.assertEqual((self.path / 'c.strudel').read_bytes(), b'stack(s("bd"))')
        self.assertFalse((self.path / 'sub' / 'escape.strudel').exists())

    def test_configuration_file_is_read_watched_and_reported(self):
        home = self.path / 'config-home'
        (home / 'orpheo').mkdir(parents=True)
        config = home / 'orpheo' / 'config.toml'
        config.write_text('[start]\nworkspace = "plain"\n', encoding='utf-8')
        with Terminal(str(self.path), cwd=ROOT, columns=120, rows=30, config_home=home) as terminal:
            terminal.contains('Enter opens it')
            # A mistake is reported with its file and line, a second or so after the file changes.
            config.write_text('[start]\nworkspace = "plain"\ncolour = 3\n', encoding='utf-8')
            # The path is long and the log wraps it, so the file and line are what is looked for.
            terminal.contains('config.toml:3:', 10)
            terminal.send(CTRL_Q)
            terminal.restored()

    def test_configuration_edited_in_orpheo_and_pattern_files_by_extension(self):
        (self.path / 'notes.txt').write_text('not a pattern\n', encoding='utf-8')
        home = self.path / 'edit-home'
        config = home / 'orpheo' / 'config.toml'
        with Terminal(str(self.path), '--edit-config', cwd=ROOT, columns=120, rows=30, config_home=home) as terminal:
            # It starts in the user's config.toml, not there yet: the defaults, with no evaluation keys.
            # The log names the whole path, which wraps where temporary folders are long (macOS).
            terminal.contains('# Orpheo configuration.')
            terminal.contains('save and apply')
            terminal.lacks('Alt+Enter play')
            terminal.send(CTRL_ENTER)
            terminal.contains('is a configuration file, not patterns')
            # A mistake typed at the top is marked on its line once saved; the file and its folder are written.
            terminal.send('oops = 1\r')
            terminal.send(CTRL_S)
            terminal.contains("◂ unknown setting 'oops'")
            self.assertTrue(config.exists())
            # F6 goes on to the workspace's orpheo.toml.
            terminal.send(F6)
            terminal.contains("This workspace's settings")
            # Only pattern files are listed; a new file named without an extension gets the first one.
            terminal.send(ESCAPE)
            terminal.send(ESCAPE)
            terminal.contains('a.strudel')
            terminal.lacks('notes.txt')
            terminal.send(CTRL_N)
            terminal.send('beat\r')
            terminal.contains('beat.strudel')
            self.assertTrue((self.path / 'beat.strudel').exists())
            terminal.send(CTRL_Q)
            terminal.contains('Unsaved changes')
            terminal.send('n')
            terminal.restored()

    def arrange(self, columns, rows):
        """The layout mode: split the code, choose the scope in the picker, grow it, drag a border, save, leave."""
        home = self.path / f'config-home-{columns}'
        with Terminal(str(self.path), cwd=ROOT, columns=columns, rows=rows, config_home=home) as terminal:
            open_first(terminal)
            terminal.send(F3)  # Stage, the first, to Deck
            terminal.contains('layout: Deck')
            terminal.send(F4)
            terminal.contains('ARRANGING Deck')
            terminal.contains('Esc done')
            terminal.send('r')
            terminal.contains('Panel for the new cell')
            terminal.send('sco')
            terminal.contains('Scope (scope)')
            terminal.send('\r')
            terminal.contains('Scope · w1')
            terminal.send('+')
            terminal.contains('Scope · w2')
            terminal.contains('(changed, not saved)')
            # A panel that cannot go here says why.
            terminal.send('c')
            terminal.send('structure')
            terminal.contains('only at the pattern level')
            terminal.send(ESCAPE)
            terminal.lacks('Panel for this cell')
            if columns >= 120:
                # Drag the border at the piano roll's right edge ten columns to the left.
                lines = terminal.display().split('\n')
                row = next(i for i, line in enumerate(lines) if 'Piano roll' in line)
                edge = lines[row].index('╮', lines[row].index('Piano roll'))
                terminal.send(mouse(edge, row + 1) + mouse(edge - 10, row + 1, 'drag') + mouse(edge - 10, row + 1, 'release'))
                end = time.monotonic() + 5
                while time.monotonic() < end:
                    terminal.pump()
                    line = terminal.display().split('\n')[row]
                    if 'Piano roll' in line and line.index('╮', line.index('Piano roll')) == edge - 10:
                        break
                else:
                    raise AssertionError(f'the border did not move:\n{terminal.display()}')
            terminal.send('s')
            terminal.contains('Save the layout as')
            terminal.send('\x7f' * 4 + 'My mix\r')
            terminal.contains('saved layout', 10)
            saved = (home / 'orpheo' / 'layouts.toml').read_text(encoding='utf-8')
            self.assertIn('id = "my-mix"', saved)
            self.assertIn('{ panel = "scope", weight = 2 }', saved)
            terminal.send(ESCAPE)
            # Out of the layout mode and before anything plays, the charts are unlabelled; playing names them.
            terminal.contains('Click ▶ Play, or press')
            terminal.send(F5)
            terminal.contains('SCOPE')
            terminal.send(CTRL_Q)
            terminal.restored()
        # The next start reads it back: F3 reaches it after the built-in layouts.
        with Terminal(str(self.path), cwd=ROOT, columns=columns, rows=rows, config_home=home) as terminal:
            open_first(terminal)
            terminal.send(ESCAPE)
            terminal.send(F3 + F3 + F3)
            terminal.contains('layout: My mix')
            terminal.send(CTRL_Q)
            terminal.restored()

    def test_layout_mode_at_150_by_42(self):
        self.arrange(150, 42)

    def test_layout_mode_at_80_by_24(self):
        self.arrange(80, 24)

    def test_log_scrolls(self):
        with Terminal(str(self.path), cwd=ROOT) as terminal:
            open_first(terminal)
            for _ in range(8):
                terminal.send(F5)
            terminal.contains('eval #8 document')
            terminal.lacks('eval #1 document')
            terminal.send(F3 + F3)  # the plain layout: code and log
            terminal.contains('layout: Plain')
            terminal.send(ESCAPE)  # leaves the editor for the log (Tab indents in the editor)
            terminal.contains('LOG ◂')
            for _ in range(5):
                terminal.send(PAGE_UP)
            terminal.contains('opened a.strudel')
            terminal.contains('newer below')
            terminal.lacks('eval #8 document')
            terminal.send(CTRL_Q)
            terminal.restored()

    def test_resize_reflows_and_stays_usable(self):
        with Terminal(str(self.path), cwd=ROOT, columns=80, rows=24) as terminal:
            open_first(terminal)
            for columns, rows in ((120, 40), (60, 16), (30, 8), (80, 24)):
                terminal.resize(columns, rows)
                os.killpg(os.getpgid(terminal.child), signal.SIGWINCH)
                if columns < 40 or rows < 10:
                    terminal.contains('Orpheo needs at least')
                else:
                    terminal.contains('s("bd sd")')
                    terminal.contains('a.strudel')
            # A terminal that does not say Ctrl+Enter arrives gets the key that does.
            terminal.contains('Alt+Enter play')
            terminal.send('w')
            terminal.contains('(modified)')
            terminal.send(CTRL_S)
            terminal.contains('saved a.strudel')
            terminal.send(CTRL_Q)
            terminal.restored()


def open_patterns(terminal):
    """Open patterns.strudel, the third and last file, from the tiles."""
    terminal.contains('patterns.strudel')
    terminal.send(END)
    terminal.send('\r')
    terminal.contains('Workspace › patterns.strudel')
    terminal.contains('bass: note("c2 e2 g2")')


@unittest.skipIf(os.name == 'nt', 'POSIX PTY journeys run on Linux and macOS')
class Levels(unittest.TestCase):
    """Zooming between the levels, cycling layouts, mute and solo, at a large and the classic terminal size."""

    def setUp(self):
        self.folder = tempfile.TemporaryDirectory(prefix='orpheo-levels-')
        self.addCleanup(self.folder.cleanup)
        self.path = Path(self.folder.name)
        workspace(self.path)

    def journey(self, columns, rows):
        with Terminal(str(self.path), cwd=ROOT, columns=columns, rows=rows) as terminal:
            terminal.contains('Enter opens it')
            terminal.contains('Enter open')
            open_patterns(terminal)
            # The File level: Stage, the code first, with the clock across the top once evaluated. In the code: EDIT.
            terminal.contains('Esc controls')
            terminal.contains(' EDIT ')
            terminal.send(F5)
            terminal.contains('eval #1 document')
            terminal.contains('beat ')
            # Leave the editor, step to bass and zoom in to the Pattern level.
            terminal.send(ESCAPE)
            terminal.contains('Enter pattern')
            terminal.send(RIGHT)
            terminal.send('\r')
            terminal.contains('› bass')
            terminal.contains('pattern 2 of 3')
            terminal.contains('PIANO ROLL')
            terminal.contains('PARAMETER LPF')
            terminal.lacks('$: s("hh*4")')
            # The pattern's code has the keys; Esc leaves it for the controls, E goes back.
            terminal.contains('Esc controls')
            terminal.send(ESCAPE)
            terminal.contains(' CONTROL ')
            terminal.contains('E edit code')
            # Right and Left move between patterns.
            terminal.send(RIGHT)
            terminal.contains('pattern 3 of 3')
            terminal.contains('STEPS')
            terminal.send(LEFT)
            terminal.contains('pattern 2 of 3')
            # Mute: the marker appears in the source and the file is modified; again removes it.
            terminal.send('m')
            terminal.contains('_bass: note(')
            terminal.contains('(modified)')
            terminal.contains('eval #2 document')
            terminal.send('m')
            terminal.contains('eval #3 document')
            terminal.lacks('_bass:')
            terminal.lacks('(modified)')
            # Solo changes what is sent, never the text.
            terminal.send('s')
            terminal.contains('· solo')
            terminal.contains('eval #4 document')
            terminal.lacks('_$: s("bd sd")')
            terminal.send('s')
            terminal.lacks('· solo')
            # F3 cycles the Pattern layouts: focus, automatic, then plain, then back.
            terminal.send(F3)
            terminal.contains('layout: Automatic')
            terminal.send(F3)
            terminal.contains('layout: Plain')
            terminal.lacks('PIANO ROLL')
            terminal.send(F3)
            terminal.contains('layout: Focus')
            terminal.contains('PIANO ROLL')
            # Escape zooms back out, level by level.
            terminal.send(ESCAPE)
            terminal.contains('Enter pattern')
            terminal.lacks('pattern 2 of 3')
            terminal.lacks('› bass')
            terminal.send(F3)
            terminal.contains('layout: Deck')
            terminal.send(F3)
            terminal.send(F3)
            terminal.contains('layout: Stage')
            terminal.send(ESCAPE)
            terminal.contains('FILES ◂')
            terminal.contains('● 1 playing')
            terminal.send(F3)
            terminal.contains('layout: Plain')
            terminal.send(F3)
            terminal.contains('layout: Mission control')
            terminal.send(CTRL_Q)
            terminal.restored()

    def test_mouse_only(self):
        """Everything a newcomer needs with the mouse alone: open a file from the launcher, play, mute a pattern, go
        into a pattern and back by the breadcrumb, change the tempo with the wheel, hush, and quit through the command
        list."""
        with Terminal(str(self.path), cwd=ROOT, columns=160, rows=45) as terminal:
            terminal.contains('Enter opens it')
            # Motion and button reports, SGR-encoded, are asked for (the journey itself sends button reports only).
            for mode in (b'\x1b[?1003h', b'\x1b[?1006h'):
                if mode not in terminal.raw:
                    raise AssertionError(f'Mouse mode {mode!r} was not asked for: {terminal.raw[:400]!r}')
            terminal.click('patterns.strudel')
            terminal.contains('› patterns.strudel')
            terminal.click('patterns.strudel', from_row=2)
            terminal.contains('Workspace › patterns.strudel')
            # Play plays the whole file, wherever the caret is.
            terminal.click('▶ Play')
            terminal.contains('eval #1 document')
            terminal.contains('▶ Update')
            # The caret into bass by a click in the code; its line's chips show without hover (this journey sends no
            # motion reports, as a terminal with button reports only): ▶ plays bass alone, S solos it and back.
            terminal.click('bass: note')
            terminal.contains('bass: note')
            end = time.monotonic() + 10
            while True:
                column, row = terminal.where('▶   S   ›', from_row=2)
                if 'bass: note' in terminal.screen.display[row] or time.monotonic() > end:
                    break
                terminal.pump()
            self.assertIn('bass: note', terminal.screen.display[row], terminal.display())
            terminal.mouse(0, column, row)
            terminal.mouse(0, column, row, release=True)
            terminal.contains('eval #2 block')
            time.sleep(0.45)
            terminal.mouse(0, column + 4, row)
            terminal.mouse(0, column + 4, row, release=True)
            terminal.contains(' S  5 bass')  # the gutter marks the soloed pattern
            time.sleep(0.45)
            terminal.mouse(0, column + 4, row)
            terminal.mouse(0, column + 4, row, release=True)
            terminal.lacks(' S  5 bass', 2)
            # Into CONTROL by the mode badge, pick bass by its row, and mute it by the hint.
            terminal.click(' EDIT ', from_row=44)
            terminal.contains(' CONTROL ')
            # The layout chip's menu: Deck has the pattern rows.
            terminal.click('Stage')
            terminal.contains('● Stage')
            terminal.click('Deck', from_row=1)
            terminal.contains('PATTERNS')
            # A click on a row picks that pattern; bass is picked already (the caret is in it).
            terminal.click('$3  ', from_row=2)
            terminal.contains('› $3')
            terminal.click('M mute', from_row=44)
            terminal.contains('muted')
            # Into bass by its row: once to pick it, again to go in; back by the breadcrumb.
            terminal.click('bass  ', from_row=2)
            terminal.contains('› bass')
            terminal.click('bass  ', from_row=2)
            terminal.contains('pattern 2 of 3')
            terminal.click('patterns.strudel')
            terminal.lacks('pattern 2 of 3')
            # The wheel over the tempo.
            terminal.wheel('bpm', from_row=1)
            terminal.contains('tempo 121.0 bpm')
            terminal.click('■ Hush')
            terminal.contains('hush')
            terminal.click('Menu')
            terminal.contains('Click a row to run it')
            terminal.click('Quit', from_row=1)
            # Muting changed the file: the question has buttons.
            terminal.contains('Unsaved changes')
            terminal.click('Discard', from_row=44)
            terminal.restored()

    def test_levels_layouts_mute_and_solo_at_160_by_45(self):
        self.journey(160, 45)

    def test_levels_layouts_mute_and_solo_at_80_by_24(self):
        self.journey(80, 24)


if __name__ == '__main__':
    unittest.main(verbosity=2)
