"""Screenshots of the real Orpheo, as Windows Terminal would show it (test tooling, not part of the product).

Drives the built executable through the POSIX pseudo-terminal harness of the journeys (tests/test_tui.py), takes the
pyte screen with its colours and attributes, writes it as HTML, and renders a PNG with a headless Chromium. Each
scenario runs once in truecolor (COLORTERM=truecolor) and once in 256 colours (TERM=xterm-256color alone, as Windows
Terminal reports itself under WSL).

The HTML draws every cell at a fixed place in a fixed grid, as a terminal does. Block elements (eighths, halves,
quadrants, shades) and light box-drawing lines are painted by the renderer itself, as Windows Terminal does with its
built-in glyphs, so charts look the way they do there whatever the font has. The 16 base colours are Windows
Terminal's Campbell scheme. Bold text uses Windows Terminal's default (intense text style "bright": the 8 base colours
turn bright, the weight stays); --bold-weight draws bold as bold instead.

    python tools/screens.py OUT [--sizes 120x30,164x40,200x50] [--engine strudel --browser PATH] [--workspace DIR]
                                [--font FILE] [--profiles truecolor,256]

The font is the first of --font, Cascadia Mono and Consolas from C:\\Windows\\Fonts that exists, else the browser's
monospace; it is referenced, never copied.
"""

import argparse
import html
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tests'))

from harness import CTRL_Q, ESCAPE, F4, F5, RIGHT  # noqa: E402
from test_tui import Terminal, pyte  # noqa: E402

CAMPBELL = ['#0c0c0c', '#c50f1f', '#13a10e', '#c19c00', '#0037da', '#881798', '#3a96dd', '#cccccc',
            '#767676', '#e74856', '#16c60c', '#f9f1a5', '#3b78ff', '#b4009e', '#61d6d6', '#f2f2f2']
DEFAULT_FG = '#cccccc'
DEFAULT_BG = '#0c0c0c'
NAMES = ['black', 'red', 'green', 'brown', 'blue', 'magenta', 'cyan', 'white']
CELL_W = 9
CELL_H = 19
FONT_PX = 15
F1_KEY = '\x1bOP'
FONTS = [Path('/mnt/c/Windows/Fonts/CascadiaMono.ttf'), Path('/mnt/c/Windows/Fonts/CascadiaCode.ttf'),
         Path('/mnt/c/Windows/Fonts/consola.ttf')]


def base_index(colour):
    """The 0-15 index of a pyte colour that is one of the 16 base colours, else None."""
    if colour in NAMES:
        return NAMES.index(colour)
    if colour.startswith('bright') and colour[6:] in NAMES:
        return 8 + NAMES.index(colour[6:])
    if colour == 'bfightmagenta':  # pyte's spelling for 105
        return 13
    table = [c.lower() for c in pyte.graphics.FG_BG_256[:16]]
    if colour.lower() in table:
        return table.index(colour.lower())
    return None


def resolve(colour, default, bold, bold_weight):
    if colour == 'default':
        return default
    index = base_index(colour)
    if index is not None:
        if bold and not bold_weight and index < 8:
            index += 8
        return CAMPBELL[index]
    return '#' + colour.lower()


def block_style(code, fg, bg):
    """CSS painting a block element or light box-drawing character, or None for an ordinary glyph."""
    def bottom(frac):
        return f'linear-gradient(to top,{fg} {frac * 100:.2f}%,{bg} {frac * 100:.2f}%)'

    def left(frac):
        return f'linear-gradient(to right,{fg} {frac * 100:.2f}%,{bg} {frac * 100:.2f}%)'

    if 0x2581 <= code <= 0x2588:
        return bottom((code - 0x2580) / 8)
    if 0x2589 <= code <= 0x258F:
        return left((0x2590 - code) / 8)
    if code == 0x2580:
        return f'linear-gradient(to bottom,{fg} 50%,{bg} 50%)'
    if code == 0x2590:
        return f'linear-gradient(to left,{fg} 50%,{bg} 50%)'
    if code == 0x2594:
        return f'linear-gradient(to bottom,{fg} 12.5%,{bg} 12.5%)'
    if code == 0x2595:
        return f'linear-gradient(to left,{fg} 12.5%,{bg} 12.5%)'
    if code in (0x2591, 0x2592, 0x2593):
        share = {0x2591: 25, 0x2592: 50, 0x2593: 75}[code]
        return f'color-mix(in srgb,{fg} {share}%,{bg})'
    quadrants = {0x2596: 'c', 0x2597: 'd', 0x2598: 'a', 0x2599: 'acd', 0x259A: 'ad', 0x259B: 'abc', 0x259C: 'abd',
                 0x259D: 'b', 0x259E: 'bc', 0x259F: 'bcd'}
    if code in quadrants:
        parts = []
        for q, pos in (('a', '0 0'), ('b', '100% 0'), ('c', '0 100%'), ('d', '100% 100%')):
            if q in quadrants[code]:
                parts.append(f'linear-gradient({fg},{fg}) {pos}/50% 50% no-repeat')
        return ','.join(parts) + f',{bg}'
    lines = {0x2500: 'lr', 0x2502: 'ud', 0x250C: 'rd', 0x2510: 'ld', 0x2514: 'ru', 0x2518: 'lu', 0x251C: 'udr',
             0x2524: 'udl', 0x252C: 'lrd', 0x2534: 'lru', 0x253C: 'lrud', 0x256D: 'rd', 0x256E: 'ld', 0x2570: 'ru',
             0x256F: 'lu', 0x2574: 'l', 0x2575: 'u', 0x2576: 'r', 0x2577: 'd'}
    if code in lines:
        parts = []
        for d, spec in (('l', '0 50%/50% 1px'), ('r', '100% 50%/50% 1px'), ('u', '50% 0/1px 50%'),
                        ('d', '50% 100%/1px 50%')):
            if d in lines[code]:
                parts.append(f'linear-gradient({fg},{fg}) {spec} no-repeat')
        parts.append(f'linear-gradient({fg},{fg}) 50% 50%/1px 1px no-repeat')
        return ','.join(parts) + f',{bg}'
    return None


def screen_html(screen, title, font, bold_weight=False):
    columns, rows = screen.columns, screen.lines
    face = f"@font-face{{font-family:Term;src:url('{font.as_uri()}')}}" if font else ''
    out = [f'<!doctype html><meta charset="utf-8"><title>{html.escape(title)}</title><style>{face}'
           f'body{{margin:0;background:{DEFAULT_BG}}}'
           f'.s{{position:relative;width:{columns * CELL_W}px;height:{rows * CELL_H}px;background:{DEFAULT_BG};'
           f'font:{FONT_PX}px/{CELL_H}px Term,"Cascadia Mono",Consolas,"DejaVu Sans Mono",monospace;overflow:hidden}}'
           f'.s i{{position:absolute;width:{CELL_W}px;height:{CELL_H}px;font-style:normal;text-align:center;'
           f'white-space:pre;overflow:visible}}</style><div class="s">']
    for y in range(rows):
        line = screen.buffer[y]
        x = 0
        while x < columns:
            char = line[x]
            fg = resolve(char.fg, DEFAULT_FG, char.bold, bold_weight)
            bg = resolve(char.bg, DEFAULT_BG, False, bold_weight)
            if char.reverse:
                fg, bg = bg, fg
            text = char.data or ' '
            wide = x + 1 < columns and line[x + 1].data == ''
            width = CELL_W * (2 if wide else 1)
            style = f'left:{x * CELL_W}px;top:{y * CELL_H}px;width:{width}px'
            painted = block_style(ord(text[0]), fg, bg) if len(text) == 1 else None
            if painted:
                out.append(f'<i style="{style};background:{painted}"></i>')
            elif text != ' ' or bg != DEFAULT_BG:
                extra = ''
                if bg != DEFAULT_BG:
                    extra += f';background:{bg}'
                if char.bold and bold_weight:
                    extra += ';font-weight:700'
                if char.italics:
                    extra += ';font-style:italic'
                if char.underscore:
                    extra += ';text-decoration:underline'
                out.append(f'<i style="{style};color:{fg}{extra}">{html.escape(text) if text != " " else ""}</i>')
            x += 2 if wide else 1
    out.append('</div>')
    return ''.join(out)


def render_png(browser, page, png, columns, rows, env):
    subprocess.run([browser, '--headless', '--no-sandbox', '--hide-scrollbars', '--disable-gpu',
                    f'--window-size={columns * CELL_W},{rows * CELL_H}', f'--screenshot={png}', page.as_uri()],
                   check=True, capture_output=True, timeout=60, env=env)


class Shots:
    def __init__(self, terminal, out, prefix, font, browser, browser_env, bold_weight):
        self.terminal, self.out, self.prefix = terminal, out, prefix
        self.font, self.browser, self.browser_env, self.bold_weight = font, browser, browser_env, bold_weight

    def settle(self, seconds):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            self.terminal.pump()

    def wait(self, text, seconds=60):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            self.terminal.pump()
            if text in self.terminal.display():
                return True
        print(f'  (did not see {text!r})', file=sys.stderr)
        return False

    def take(self, name, settle=0.6):
        self.settle(settle)
        stem = f'{self.prefix}-{name}'
        page = self.out / f'{stem}.html'
        page.write_text(screen_html(self.terminal.screen, stem, self.font, self.bold_weight), encoding='utf-8')
        render_png(self.browser, page, self.out / f'{stem}.png', self.terminal.screen.columns,
                   self.terminal.screen.lines, self.browser_env)
        print(f'  {stem}.png')


def hover(terminal, text, from_row=0):
    """The pointer moved (no button) onto the middle of `text`, as a terminal with motion reports sends it."""
    column, row = terminal.where(text, from_row)
    terminal.mouse(35, column + len(text) // 2, row)


def journey(shots, send, top_has, terminal=None):
    """The standard set: Workspace, File before the first play, File playing, Pattern playing, help, layout mode."""
    shots.wait('listen.strudel')
    shots.take('1-workspace', 1.0)
    send('\r')
    shots.wait('› listen.strudel')
    shots.take('2-file-before-play', 1.5)
    send(F5)
    end = time.monotonic() + 90
    while time.monotonic() < end and not top_has('playing'):
        shots.settle(0.5)
    shots.take('3-file-playing', 4.0)
    send(ESCAPE)
    send(RIGHT)
    send(RIGHT)
    send('\r')
    shots.wait('pattern 3 of')
    shots.take('4-pattern-playing', 3.0)
    send(F1_KEY)
    shots.take('5-help', 1.0)
    send(ESCAPE)
    send(ESCAPE)
    shots.settle(0.5)
    send(F4)
    shots.wait('ARRANGING')
    shots.take('6-layout-mode', 1.0)
    send(ESCAPE)
    if terminal is None:
        return
    # The mouse, back at the File level: a hovered chip, a hovered pattern line (its S and › chips show), and the
    # layout chip's menu.
    shots.settle(0.5)
    if 'pattern ' in terminal.display().split('\n')[0]:
        terminal.click('listen.strudel')
    shots.wait('▶ Update')
    hover(terminal, '■ Hush')
    shots.take('7-hover', 1.0)
    hover(terminal, 'bass:', 1)
    shots.take('7-hover-row', 1.0)
    top = terminal.display().split('\n')[0]
    name = next((n for n in ('Stage', 'Deck', 'Plain', 'Focus') if f' {n} ' in top), None)
    if name:
        terminal.click(name)
        shots.wait('●')
        shots.take('8-layout-menu', 1.0)
        send(ESCAPE)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('out', type=Path)
    parser.add_argument('--sizes', default='120x30,164x40,200x50')
    parser.add_argument('--profiles', default='truecolor,256')
    parser.add_argument('--engine', default='null')
    parser.add_argument('--browser', help='Chromium for Strudel and for rendering PNGs')
    parser.add_argument('--render-browser', help='Chromium for rendering, when not --browser')
    parser.add_argument('--workspace', type=Path, help='folder of pattern files, copied before each run')
    parser.add_argument('--font', type=Path)
    parser.add_argument('--bold-weight', action='store_true')
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    font = next((f for f in ([args.font] if args.font else []) + FONTS if f and f.is_file()), None)
    renderer = args.render_browser or args.browser or shutil.which('chromium') or shutil.which('google-chrome')
    if not renderer:
        raise SystemExit('no browser to render with: give --browser or --render-browser')
    browser_env = dict(os.environ)
    browser_env.pop('PULSE_SERVER', None)
    print(f'font: {font or "browser monospace"}')
    for size in args.sizes.split(','):
        columns, rows = (int(n) for n in size.split('x'))
        for profile in args.profiles.split(','):
            saved = {name: os.environ.get(name) for name in ('COLORTERM', 'PULSE_SERVER')}
            os.environ.pop('PULSE_SERVER', None)
            if profile == 'truecolor':
                os.environ['COLORTERM'] = 'truecolor'
            else:
                os.environ.pop('COLORTERM', None)
            try:
                with tempfile.TemporaryDirectory(prefix='orpheo-screens-') as folder:
                    workspace = Path(folder) / 'ws'
                    if args.workspace:
                        shutil.copytree(args.workspace, workspace)
                    else:
                        workspace.mkdir()
                        (workspace / 'listen.strudel').write_text(
                            'setcps(0.5)\n\ndrums: s("bd sd bd sd")\n\nhats: s("hh*8").gain(0.4)\n\n'
                            'bass: note("c2 eb2 g2 bb2").s("sawtooth").lpf(600)\n', encoding='utf-8')
                    extra = ['--browser', args.browser] if args.engine == 'strudel' and args.browser else []
                    print(f'{size} {profile}')
                    with Terminal(str(workspace), *extra, cwd=workspace, columns=columns, rows=rows,
                                  engine=args.engine) as terminal:
                        shots = Shots(terminal, args.out, f'{size}-{profile}', font, renderer, browser_env,
                                      args.bold_weight)
                        journey(shots, terminal.send, lambda text: text in terminal.display().split('\n')[0],
                                terminal)
                        terminal.send(CTRL_Q)
                        shots.settle(0.5)
                        if 'Unsaved' in terminal.display():
                            terminal.send('n')
                        shots.settle(1.0)
            finally:
                for name, value in saved.items():
                    if value is None:
                        os.environ.pop(name, None)
                    else:
                        os.environ[name] = value


if __name__ == '__main__':
    main()
