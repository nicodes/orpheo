"""Drive the built Orpheo through a Windows pseudoconsole (ConPTY), with ctypes and pyte only.

The POSIX journeys in test_tui.py use a pseudo-terminal; this is the Windows counterpart. Orpheo waits on the console
through Aukio (`watch_console`), so typed keys and a window resize must wake it. A ConPTY host starts the child with
STARTF_USESTDHANDLES and null standard handles, or the child would inherit the host's own redirected handles instead of
the pseudoconsole. The journey asserts on what is on screen and on disk, never on positions.
"""

import os
from pathlib import Path
import sys
import tempfile
import threading
import time
import unittest

from harness import ALT_DOT, ALT_ENTER, BINARY, CTRL_Q, CTRL_S, F3, F5, FIRST, RIGHT, ROOT, workspace

# A lone Escape byte: the console host turns it into an Escape key once nothing follows it.
ESCAPE = '\x1b'

if os.name == 'nt':
    import ctypes
    from ctypes import wintypes as wt

    sys.path.insert(0, str(ROOT / '.artifacts/pty-python'))
    import pyte

    k32 = ctypes.WinDLL('kernel32', use_last_error=True)
    H = ctypes.c_void_p

    class COORD(ctypes.Structure):
        _fields_ = [('X', ctypes.c_short), ('Y', ctypes.c_short)]

    class STARTUPINFOW(ctypes.Structure):
        _fields_ = [('cb', wt.DWORD), ('lpReserved', wt.LPWSTR), ('lpDesktop', wt.LPWSTR), ('lpTitle', wt.LPWSTR),
                    ('dwX', wt.DWORD), ('dwY', wt.DWORD), ('dwXSize', wt.DWORD), ('dwYSize', wt.DWORD),
                    ('dwXCountChars', wt.DWORD), ('dwYCountChars', wt.DWORD), ('dwFillAttribute', wt.DWORD),
                    ('dwFlags', wt.DWORD), ('wShowWindow', wt.WORD), ('cbReserved2', wt.WORD),
                    ('lpReserved2', ctypes.c_void_p), ('hStdInput', H), ('hStdOutput', H), ('hStdError', H)]

    class STARTUPINFOEXW(ctypes.Structure):
        _fields_ = [('StartupInfo', STARTUPINFOW), ('lpAttributeList', ctypes.c_void_p)]

    class PROCESS_INFORMATION(ctypes.Structure):
        _fields_ = [('hProcess', H), ('hThread', H), ('dwProcessId', wt.DWORD), ('dwThreadId', wt.DWORD)]

    k32.CreatePipe.argtypes = [ctypes.POINTER(H), ctypes.POINTER(H), ctypes.c_void_p, wt.DWORD]
    k32.CreatePseudoConsole.argtypes = [COORD, H, H, wt.DWORD, ctypes.POINTER(H)]
    k32.CreatePseudoConsole.restype = ctypes.c_long
    k32.ResizePseudoConsole.argtypes = [H, COORD]
    k32.ResizePseudoConsole.restype = ctypes.c_long
    k32.ClosePseudoConsole.argtypes = [H]
    k32.InitializeProcThreadAttributeList.argtypes = [ctypes.c_void_p, wt.DWORD, wt.DWORD, ctypes.POINTER(ctypes.c_size_t)]
    k32.UpdateProcThreadAttribute.argtypes = [ctypes.c_void_p, wt.DWORD, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t,
                                              ctypes.c_void_p, ctypes.c_void_p]
    k32.CreateProcessW.argtypes = [wt.LPCWSTR, wt.LPWSTR, ctypes.c_void_p, ctypes.c_void_p, wt.BOOL, wt.DWORD,
                                   ctypes.c_void_p, wt.LPCWSTR, ctypes.c_void_p, ctypes.POINTER(PROCESS_INFORMATION)]
    k32.ReadFile.argtypes = [H, ctypes.c_void_p, wt.DWORD, ctypes.POINTER(wt.DWORD), ctypes.c_void_p]
    k32.WriteFile.argtypes = [H, ctypes.c_void_p, wt.DWORD, ctypes.POINTER(wt.DWORD), ctypes.c_void_p]
    k32.WaitForSingleObject.argtypes = [H, wt.DWORD]
    k32.TerminateProcess.argtypes = [H, wt.UINT]
    k32.GetExitCodeProcess.argtypes = [H, ctypes.POINTER(wt.DWORD)]
    k32.CloseHandle.argtypes = [H]

    STILL_ACTIVE = 259
    WAIT_TIMEOUT = 258

    class ConPty:
        def __init__(self, command, columns, rows, env):
            self.columns, self.rows = columns, rows
            in_r, in_w, out_r, out_w = H(), H(), H(), H()
            assert k32.CreatePipe(ctypes.byref(in_r), ctypes.byref(in_w), None, 0)
            assert k32.CreatePipe(ctypes.byref(out_r), ctypes.byref(out_w), None, 0)
            self.hpc = H()
            result = k32.CreatePseudoConsole(COORD(columns, rows), in_r, out_w, 0, ctypes.byref(self.hpc))
            if result != 0:
                raise OSError(f'CreatePseudoConsole failed: 0x{result & 0xFFFFFFFF:x}')
            self.in_w, self.out_r = in_w, out_r
            k32.CloseHandle(in_r)
            k32.CloseHandle(out_w)
            size = ctypes.c_size_t(0)
            k32.InitializeProcThreadAttributeList(None, 1, 0, ctypes.byref(size))
            self.attributes = (ctypes.c_char * size.value)()
            assert k32.InitializeProcThreadAttributeList(self.attributes, 1, 0, ctypes.byref(size))
            # PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE; the value is the HPCON itself.
            assert k32.UpdateProcThreadAttribute(self.attributes, 0, 0x20016, self.hpc, ctypes.sizeof(H), None, None), \
                ctypes.get_last_error()
            info = STARTUPINFOEXW()
            info.StartupInfo.cb = ctypes.sizeof(STARTUPINFOEXW)
            info.StartupInfo.dwFlags = 0x100
            info.lpAttributeList = ctypes.addressof(self.attributes)
            process = PROCESS_INFORMATION()
            block = ''.join(f'{key}={value}\0' for key, value in env.items()) + '\0'
            created = k32.CreateProcessW(None, ctypes.create_unicode_buffer(command), None, None, False,
                                         0x80000 | 0x400, ctypes.create_unicode_buffer(block), str(ROOT),
                                         ctypes.byref(info), ctypes.byref(process))
            if not created:
                raise OSError(f'CreateProcessW failed: {ctypes.get_last_error()}')
            self.process = process.hProcess
            self.screen = pyte.Screen(columns, rows)
            self.stream = pyte.Stream(self.screen)
            self.raw = bytearray()
            self.lock = threading.Lock()
            threading.Thread(target=self.reader, daemon=True).start()

        def reader(self):
            buffer = (ctypes.c_char * 4096)()
            count = wt.DWORD()
            while True:
                if not k32.ReadFile(self.out_r, buffer, 4096, ctypes.byref(count), None) or count.value == 0:
                    break
                with self.lock:
                    self.raw.extend(buffer[:count.value])
                    self.stream.feed(bytes(buffer[:count.value]).decode('utf-8', 'replace'))

        def send(self, text):
            data = text.encode()
            written = wt.DWORD()
            k32.WriteFile(self.in_w, data, len(data), ctypes.byref(written), None)
            # Keys a human types arrive apart; an Escape followed at once by text would read as Alt.
            time.sleep(0.05)

        def escape(self):
            self.send(ESCAPE)
            time.sleep(0.5)

        def resize(self, columns, rows):
            result = k32.ResizePseudoConsole(self.hpc, COORD(columns, rows))
            if result != 0:
                raise OSError(f'ResizePseudoConsole failed: 0x{result & 0xFFFFFFFF:x}')
            with self.lock:
                self.screen.resize(lines=rows, columns=columns)

        def alive(self):
            return k32.WaitForSingleObject(self.process, 0) == WAIT_TIMEOUT

        def exit_code(self):
            code = wt.DWORD()
            k32.GetExitCodeProcess(self.process, ctypes.byref(code))
            return code.value

        def display(self):
            with self.lock:
                return '\n'.join(self.screen.display)

        def contains(self, text, seconds=60):
            end = time.monotonic() + seconds
            while time.monotonic() < end:
                if text in self.display():
                    return
                if not self.alive():
                    break
                time.sleep(0.05)
            raise AssertionError(f'Missing {text!r}, exit {self.exit_code() if not self.alive() else "running"}:\n{self.display()}')

        def click(self, text, seconds=60):
            """A left click on the middle of `text`, as SGR reports the pseudoconsole turns into mouse records."""
            self.contains(text, seconds)
            with self.lock:
                lines = list(self.screen.display)
            row = next(i for i, line in enumerate(lines) if text in line)
            column = lines[row].index(text) + len(text) // 2
            self.send(f'\x1b[<0;{column + 1};{row + 1}M')
            self.send(f'\x1b[<0;{column + 1};{row + 1}m')

        def close(self):
            if self.alive():
                k32.TerminateProcess(self.process, 1)
            k32.ClosePseudoConsole(self.hpc)


# The glyphs Orpheo's controls use, checked under the pseudoconsole at 80 columns: shown, one cell wide, at the left
# and at the right edge (see `glyph` in controls.goose for the forms used where they may not show).
GLYPHS = '▶■●○‹›×−↑↓←→☰·━▏'


@unittest.skipUnless(os.name == 'nt', 'ConPTY journeys run on Windows')
class Glyphs(unittest.TestCase):
    def test_control_glyphs_under_the_pseudoconsole(self):
        with tempfile.TemporaryDirectory(prefix='orpheo-glyphs-') as folder:
            script = Path(folder, 'glyphs.py')
            script.write_text(
                'import sys, time\n'
                f'for g in {GLYPHS!r}:\n'
                '    sys.stdout.write(" " + g + "|" + " " * 73 + g + "|\\r\\n")\n'
                'sys.stdout.flush()\n'
                'time.sleep(5)\n', encoding='utf-8')
            env = dict(os.environ, PYTHONIOENCODING='utf-8')
            terminal = ConPty(f'"{sys.executable}" "{script}"', 80, len(GLYPHS) + 4, env)
            try:
                terminal.contains(GLYPHS[-1] + '|', 30)
                time.sleep(1)
                with terminal.lock:
                    lines = list(terminal.screen.display)
                failed = []
                for g in GLYPHS:
                    line = next((ln for ln in lines if '|' in ln and ln[1:2] == g), None)
                    if line is None:
                        line = next((ln for ln in lines if ln.count('|') == 2 and g in ln), '')
                    left = line[1:3] == g + '|'
                    right = line[76:78] == g + '|'
                    print(f'conpty glyph {g} U+{ord(g):04X}: left {left}, right edge {right}: {line.rstrip()!r}')
                    if not (left and right):
                        failed.append(g)
                print(f'conpty glyphs that do not show whole: {"".join(failed) or "none"}')
            finally:
                terminal.close()


@unittest.skipUnless(os.name == 'nt', 'ConPTY journeys run on Windows')
class Console(unittest.TestCase):
    def test_open_edit_evaluate_save_resize_and_quit(self):
        with tempfile.TemporaryDirectory(prefix='orpheo-conpty-') as folder:
            path = Path(folder)
            workspace(path)
            terminal = ConPty(f'"{BINARY}" --engine null "{folder}"', 100, 30, dict(os.environ))
            try:
                terminal.contains('a.strudel')
                terminal.contains('b.strudel')
                terminal.contains('Enter opens it')
                # Keys reach the loop through the console wait: Enter opens the selected file and starts its engine.
                terminal.send('\r')
                # The engine is on and quiet; the play button is on the top line.
                terminal.contains('○ silent')
                terminal.contains('▶ Play')
                terminal.contains('note("c e g")')
                # The plain layout keeps the log in view for the rest of the journey (Stage, Deck, then Plain).
                terminal.send(F3 + F3)
                terminal.contains('layout: Plain')
                terminal.contains('opened a.strudel')
                terminal.send('x')
                terminal.contains('(modified)')
                terminal.send(F5)
                terminal.contains('eval #1 document lines 1-4')
                # A telemetry frame says it plays; the screen animates on the frame timer from here.
                terminal.contains('playing · 120 bpm')
                terminal.send(ALT_ENTER)
                terminal.contains('eval #2 block lines 1-1')
                terminal.send(ALT_DOT)
                terminal.contains('hush')
                terminal.contains('silent')
                terminal.send(CTRL_S)
                terminal.contains('saved a.strudel')
                self.assertEqual(path.joinpath('a.strudel').read_bytes(), ('x' + FIRST).encode())
                # A resize wakes the wait and the screen is drawn again at the new size.
                terminal.resize(80, 24)
                time.sleep(1)
                terminal.contains('note("c e g")')
                # Out to the files and into another one, zooming to its second pattern and back.
                terminal.escape()
                terminal.escape()
                terminal.contains('FILES ◂')
                terminal.send('\x1b[F\r')  # End: the last tile
                terminal.contains('Workspace › patterns.strudel')
                terminal.escape()
                terminal.send(RIGHT + '\r')
                terminal.contains('pattern 2 of 3')
                terminal.escape()  # the pattern's code has the keys: leave it, then zoom out twice
                terminal.escape()
                terminal.escape()
                terminal.contains('FILES ◂')
                terminal.send('\x1b[H\r')  # Home: the first tile
                terminal.contains('Workspace › a.strudel')
                # The mouse: a click on Play plays (console mouse records, through Loon's decoding).
                terminal.click('▶ Play')
                terminal.contains('eval #3 block')
                with terminal.lock:
                    raw = bytes(terminal.raw)
                print(f'conpty: the menu glyph is in the output {"☰".encode() in raw}, on the screen {"☰" in terminal.display()}')
                # Quitting with unsaved changes asks; n discards them.
                terminal.send('y')
                terminal.contains('(modified)')
                terminal.send(CTRL_Q)
                terminal.contains('Unsaved changes in a.strudel')
                terminal.send('n')
                end = time.monotonic() + 30
                while terminal.alive() and time.monotonic() < end:
                    time.sleep(0.1)
                self.assertFalse(terminal.alive(), terminal.display())
                self.assertEqual(terminal.exit_code(), 0, terminal.display())
                self.assertEqual(path.joinpath('a.strudel').read_bytes(), ('x' + FIRST).encode())
            finally:
                terminal.close()


    def test_the_default_cache_place_starts_without_a_warning(self):
        # The Strudel engine's browser profiles go in %LOCALAPPDATA%\orpheo, checked from the drive's root down: C:\
        # is the system's, sticky, with C:\Users the system's alone below it. No warning and no refusal on the way. A
        # stand-in browser (findstr, which exits at once) is enough to get past the walk.
        with tempfile.TemporaryDirectory(prefix='orpheo-conpty-') as folder:
            workspace(Path(folder))
            env = dict(os.environ)
            env.pop('XDG_CACHE_HOME', None)
            env['ORPHEO_BROWSER'] = os.path.join(os.environ.get('SystemRoot', 'C:\\Windows'), 'System32', 'findstr.exe')
            terminal = ConPty(f'"{BINARY}" --engine strudel "{folder}"', 160, 40, env)
            try:
                terminal.contains('a.strudel')
                terminal.send('\r')
                terminal.send(F3 + F3)
                terminal.contains('layout: Plain')
                terminal.contains('the browser exited with status', 60)
                shown = terminal.display()
                for text in ('could not establish', 'refused', 'belongs to', 'others can write', 'is a link'):
                    self.assertNotIn(text, shown)
                self.assertTrue(Path(os.environ['LOCALAPPDATA'], 'orpheo').is_dir())
                terminal.send(CTRL_Q)
                end = time.monotonic() + 30
                while terminal.alive() and time.monotonic() < end:
                    time.sleep(0.1)
            finally:
                terminal.close()


if __name__ == '__main__':
    unittest.main(verbosity=2)
