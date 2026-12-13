"""Shared paths and helpers for the journeys that drive the built Orpheo executable."""

import os
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
# ORPHEO_BINARY names another executable to drive, such as one unpacked from a release archive.
BINARY = Path(os.environ.get('ORPHEO_BINARY')
              or ROOT / '.artifacts' / 'build' / ('orpheo.exe' if os.name == 'nt' else 'orpheo'))
if not BINARY.is_file():
    raise SystemExit(f'{BINARY} does not exist: run `mise run build` first')
VERSION = re.search(r'^const VERSION = "(\d+\.\d+\.\d+)";$', (ROOT / 'src/version.goose').read_text(encoding='utf-8'),
                    re.MULTILINE)[1]

# Keys as a terminal sends them. Ctrl+Enter and Ctrl+. use the kitty keyboard protocol, which Orpheo asks for.
CTRL_ENTER = '\x1b[13;5u'
CTRL_DOT = '\x1b[46;5u'
ALT_ENTER = '\x1b\r'
ALT_DOT = '\x1b.'
F2 = '\x1bOQ'
F3 = '\x1bOR'
F4 = '\x1bOS'
F5 = '\x1b[15~'
F6 = '\x1b[17~'
SHIFT_LEFT = '\x1b[1;2D'
CTRL_S = '\x13'
CTRL_N = '\x0e'
CTRL_Q = '\x11'
CTRL_T = '\x14'
TAB = '\t'
UP = '\x1b[A'
DOWN = '\x1b[B'
RIGHT = '\x1b[C'
LEFT = '\x1b[D'
END = '\x1b[F'
PAGE_UP = '\x1b[5~'
ESCAPE = '\x1b[27u'


def mouse(x, y, action='press'):
    """A left-button mouse event at 0-based x, y in SGR form: a press, a move with the button held, or a release."""
    code, end = {'press': (0, 'M'), 'drag': (32, 'M'), 'release': (0, 'm')}[action]
    return f'\x1b[<{code};{x + 1};{y + 1}{end}'

FIRST = 's("bd sd")\n\nnote("c e g")\n.slow(2)\n'
SECOND = 'sound("hh*4")\n'
PATTERNS = ('setcps(0.5)\n\n$: s("bd sd")\n\nbass: note("c2 e2 g2").s("saw")\n  .lpf(sine.range(300, 2000).slow(4))\n\n'
            '$: s("hh*4")\n')


def workspace(folder):
    """Three pattern files and a hidden one Orpheo must not list."""
    Path(folder, 'a.strudel').write_bytes(FIRST.encode())
    Path(folder, 'b.strudel').write_bytes(SECOND.encode())
    Path(folder, 'patterns.strudel').write_bytes(PATTERNS.encode())
    Path(folder, '.hidden').write_text('secret\n', encoding='utf-8')
    Path(folder, 'sub').mkdir()


def run_cli(*args, cwd=ROOT):
    return subprocess.run([str(BINARY), *map(str, args)], cwd=cwd, capture_output=True, text=True, encoding='utf-8',
                          stdin=subprocess.DEVNULL, timeout=60)
