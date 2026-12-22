"""Capture Orpheo's screens from the real binary, as styled HTML.

Usage, from the repository root (build-docs.py calls this; it also runs alone, to look at the screens):
    python3 -B docs-src/capture.py CHECKOUT [OUTPUT-DIR]

The checkout must have run `mise run setup` and `mise run build`: the script runs `.artifacts/build/orpheo` and
reads the screen with pyte from `.artifacts/pty-python`, the terminal emulator Orpheo's own journeys use. It works
on Linux and macOS (it needs a POSIX pseudo-terminal).

How a capture is made:
1. A fixed workspace of three pattern files is written under a fresh home, /tmp/orpheo-docs/you, which is HOME for
   Orpheo (the XDG, APPDATA and LOCALAPPDATA variables are cleared), so no user file is read and every path Orpheo
   shows is the same in every build. The last two screens start with a configuration file in that home's
   .config/orpheo/config.toml: the example, and then the second example with a mistake added, opened for editing.
2. Orpheo starts on the null engine (`--engine null`, which makes no sound and draws a synthetic signal from the
   evaluated text) in a pseudo-terminal of a fixed size, with TERM and COLORTERM set for the colour profile asked
   for (true colour, or 16 colours with TERM=xterm).
3. The script types the keys a user would type, waits for text it expects on screen (so a changed screen fails the
   build instead of capturing the wrong thing), lets the animation run briefly, and reads pyte's screen buffer.
4. Each cell's character, foreground, background, bold, italics, underline and reverse become runs of `<span>`s
   with inline colours inside one `<pre class="screen">`. pyte reports true colour as hex, the 16 colours by name
   (mapped to the xterm palette below) and the terminal default as `default` (mapped to Orpheo's ground and text).

The null engine's signal animates, so a capture is a moment of a live screen, not a bit-exact image; the build is
reproducible in what each screen shows, not in every bar.
"""

import codecs
import fcntl
import html
import os
from pathlib import Path
import pty
import select
import signal
import struct
import sys
import shutil
import termios
import time

FILES = {
    "bass.strudel": ('setcps(0.5)\n\nbass: note("c2 eb2 g2 bb2").s("sawtooth")\n'
                     '  .lpf(sine.range(300, 2000).slow(4))\n\n'
                     'keys: note("<c4 eb4 g4>").s("piano").room(0.4)\n'),
    "drums.strudel": 'setcps(0.5)\n\n$: s("bd*2 [~ bd] sd ~")\n\nhats: s("hh*8").gain(0.6)\n',
    "sketch.strudel": '// ideas\n$: s("bd sd")\n',
}

# Keys as a terminal sends them.
F3, F4, F5 = "\x1bOR", "\x1bOS", "\x1b[15~"
ESC = "\x1b[27u"  # the kitty-protocol Escape, so it never reads as Alt with the next key
RIGHT, LEFT, END = "\x1b[C", "\x1b[D", "\x1b[F"
CTRL_Q = "\x11"

# The xterm palette for the 16 named colours (pyte's names; "bfightmagenta" is pyte 0.8.2's spelling of 105).
NAMED = {
    "black": "000000", "red": "cd0000", "green": "00cd00", "brown": "cdcd00", "blue": "0000ee", "magenta": "cd00cd",
    "cyan": "00cdcd", "white": "e5e5e5", "brightblack": "7f7f7f", "brightred": "ff0000", "brightgreen": "00ff00",
    "brightbrown": "ffff00", "brightblue": "5c5cff", "brightmagenta": "ff00ff", "bfightmagenta": "ff00ff",
    "brightcyan": "00ffff", "brightwhite": "ffffff",
}
DEFAULT_FG, DEFAULT_BG = "e7e5e4", "0b0b0c"


def cells(text):
    """`text` as HTML. A Braille character (the charts' dots) comes from a fallback font on most systems, wider than a
    cell of the page's monospace font, so each one is held to one cell."""
    out = []
    for c in text:
        if "\u2800" <= c <= "\u28ff":
            out.append(f'<span class="cell">{c}</span>')
        else:
            out.append(html.escape(c))
    return "".join(out)


class Screen:
    def __init__(self, checkout, folder, columns, rows, colors, home, extra=()):
        sys.path.insert(0, str(checkout / ".artifacts/pty-python"))
        import pyte
        self.screen = pyte.Screen(columns, rows)
        self.stream = pyte.Stream(self.screen)
        self.decoder = codecs.getincrementaldecoder("utf-8")("replace")
        self.master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", rows, columns, 0, 0))
        env = {k: v for k, v in os.environ.items()
               if k not in ("NO_COLOR", "WT_SESSION", "TERM_PROGRAM", "KITTY_WINDOW_ID", "VTE_VERSION", "TMUX")}
        env.update(TERM="xterm-256color" if colors == "truecolor" else "xterm",
                   COLORTERM="truecolor" if colors == "truecolor" else "",
                   HOME=str(home))
        for name in ("XDG_CONFIG_HOME", "XDG_CACHE_HOME", "APPDATA", "LOCALAPPDATA"):
            env.pop(name, None)

        def attach():
            os.setsid()
            fcntl.ioctl(0, termios.TIOCSCTTY, 0)

        binary = checkout / ".artifacts/build/orpheo"
        if not binary.is_file():
            raise SystemExit(f"{binary} does not exist: run `mise run setup` and `mise run build` in the checkout")
        self.process = __import__("subprocess").Popen(
            [str(binary), "--engine", "null", *extra, str(folder)], stdin=slave, stdout=slave, stderr=slave, cwd=folder,
            preexec_fn=attach, env=env)
        os.close(slave)

    def pump(self, seconds):
        end = time.monotonic() + seconds
        while True:
            left = end - time.monotonic()
            if left <= 0:
                return
            if select.select([self.master], [], [], left)[0]:
                try:
                    data = os.read(self.master, 65536)
                except OSError:
                    return
                if not data:
                    return
                self.stream.feed(self.decoder.decode(data))

    def text(self):
        return "\n".join(self.screen.display)

    def wait(self, text, seconds=15):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            self.pump(0.05)
            if text in self.text():
                return
        raise SystemExit(f"capture: {text!r} never appeared on the screen:\n{self.text()}")

    def send(self, keys):
        for key in keys if isinstance(keys, list) else [keys]:
            os.write(self.master, key.encode())
            self.pump(0.08)

    def html(self):
        lines = []
        for y in range(self.screen.lines):
            row = self.screen.buffer[y]
            runs, style, chars = [], None, []
            for x in range(self.screen.columns):
                cell = row[x]
                if cell.data == "":
                    continue  # the second half of a wide character
                fg = NAMED.get(cell.fg, cell.fg) if cell.fg != "default" else DEFAULT_FG
                bg = NAMED.get(cell.bg, cell.bg) if cell.bg != "default" else DEFAULT_BG
                if cell.reverse:
                    fg, bg = bg, fg
                key = (fg, bg, cell.bold, cell.italics, cell.underscore)
                if key != style:
                    if chars:
                        runs.append((style, "".join(chars)))
                    style, chars = key, []
                chars.append(cell.data)
            if chars:
                runs.append((style, "".join(chars)))
            out = []
            for (fg, bg, bold, italics, underline), text in runs:
                css = f"color:#{fg}"
                if bg != DEFAULT_BG:
                    css += f";background:#{bg}"
                if bold:
                    css += ";font-weight:700"
                if italics:
                    css += ";font-style:italic"
                if underline:
                    css += ";text-decoration:underline"
                out.append(f'<span style="{css}">{cells(text)}</span>')
            lines.append("".join(out))
        return '<pre class="screen" tabindex="0">' + "\n".join(lines) + "</pre>"

    def close(self):
        try:
            os.write(self.master, CTRL_Q.encode())
            self.process.wait(timeout=5)
        except Exception:
            try:
                os.killpg(self.process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            self.process.wait(timeout=5)
        os.close(self.master)


def capture(checkout, example=None, columns=120, rows=34, mistake=None):
    """Every screen the site shows, by name, as HTML. With `example`, a configuration file's text, also the File
    level in the layout that file starts with (`custom`). With `mistake`, a configuration file's text with a mistake
    in it, also Orpheo editing that file (`config-edit`)."""
    # A fixed home, so a path Orpheo shows (the configuration file's, in the log) is the same in every build:
    # /tmp/orpheo-docs/you, made fresh and removed afterwards. Its .config and .cache are the ones Orpheo uses.
    base = Path("/tmp/orpheo-docs")
    if base.exists():
        if not (base / ".capture").is_file():
            raise SystemExit(f"{base} exists and was not made by capture.py; remove it first")
        shutil.rmtree(base)
    base.mkdir(mode=0o700)
    (base / ".capture").touch()
    try:
        return capture_in(checkout, base / "you", example, columns, rows, mistake)
    finally:
        shutil.rmtree(base, ignore_errors=True)


def capture_in(checkout, home, example, columns, rows, mistake=None):
    shots = {}
    home.mkdir()
    folder = home / "set"
    folder.mkdir()
    for name, text in FILES.items():
        (folder / name).write_text(text, encoding="utf-8")
    for colors in ("truecolor", "ansi16"):
        s = Screen(checkout, folder, columns, rows, colors, home)
        try:
            s.wait("[Files]")
            s.wait("sketch.strudel")
            if colors == "truecolor":
                shots["workspace-new"] = s.html()
            # The first tile is bass.strudel: open it and play the whole file.
            s.send("\r")
            s.wait("opened bass.strudel")
            s.send(F5)
            s.wait("eval #1 document")
            s.pump(1.5)
            if colors == "ansi16":
                shots["file-deck-16"] = s.html()
                continue
            shots["file-deck"] = s.html()
            s.send(F3)
            s.wait("layout: Stage")
            s.pump(1.5)
            shots["file-stage"] = s.html()
            s.send(F3)
            s.wait("layout: Plain")
            s.send(F3)
            s.wait("layout: Deck")
            # Leave the editor and zoom into the bass pattern.
            s.send(ESC)
            s.wait("Enter pattern")
            s.send("\r")
            s.wait("› bass")
            s.pump(1.5)
            shots["pattern"] = s.html()
            # Back to the file (Esc leaves the pattern's code, Esc again zooms out), then the layout mode on the deck.
            s.send(ESC)
            s.wait("Enter edit")
            s.send(ESC)
            s.wait("Enter pattern")
            s.send(F4)
            s.wait("ARRANGING Deck")
            s.pump(0.5)
            shots["arrange"] = s.html()
            s.send(ESC)
            s.wait("layout: Deck")
            # Play the drums too, and look at every file.
            s.send(ESC)
            s.wait("[Files]")
            s.send([RIGHT, "\r"])
            s.wait("opened drums.strudel")
            s.send(F5)
            s.wait("eval #1 document")
            s.send([ESC, ESC])
            s.wait("3 files · 2 open")
            s.pump(1.5)
            shots["workspace"] = s.html()
        finally:
            s.close()
    # A muted pattern at the Pattern level says so and how to unmute it. Its own run, because muting rewrites the file's
    # text (not saved), which the other screens should not show.
    s = Screen(checkout, folder, columns, rows, "truecolor", home)
    try:
        s.wait("sketch.strudel")
        s.send("\r")
        s.wait("opened bass.strudel")
        s.send(F5)
        s.wait("eval #1 document")
        s.send(ESC)
        s.wait("Enter pattern")
        s.send("\r")
        s.wait("› bass")
        # Entering a pattern puts you in its code; Esc goes to the panels, where m mutes.
        s.send(ESC)
        s.wait("Enter edit")
        s.send("m")
        s.wait("This pattern is muted")
        s.pump(1.0)
        shots["pattern-muted"] = s.html()
    finally:
        s.close()
    if example is not None:
        (home / ".config/orpheo").mkdir(parents=True, exist_ok=True)
        (home / ".config/orpheo/config.toml").write_text(example, encoding="utf-8")
        s = Screen(checkout, folder, columns, rows, "truecolor", home)
        try:
            s.wait("sketch.strudel")
            s.send("\r")
            s.wait("opened bass.strudel")
            s.wait("layout: Mixing")
            s.send(F5)
            s.wait("eval #1 document")
            s.pump(1.5)
            shots["custom"] = s.html()
        finally:
            s.close()
    if mistake is not None:
        # Orpheo editing that configuration file (orpheo --edit-config), its mistake marked on its line.
        (home / ".config/orpheo").mkdir(parents=True, exist_ok=True)
        (home / ".config/orpheo/config.toml").write_text(mistake, encoding="utf-8")
        s = Screen(checkout, folder, columns, rows, "truecolor", home, extra=["--edit-config"])
        try:
            s.wait("editing ")
            s.wait("◂ ")
            s.pump(0.5)
            shots["config-edit"] = s.html()
        finally:
            s.close()
    return shots


if __name__ == "__main__":
    checkout = Path(sys.argv[1]).resolve()
    output = Path(sys.argv[2] if len(sys.argv) > 2 else "captures")
    output.mkdir(parents=True, exist_ok=True)
    for name, markup in capture(checkout).items():
        (output / f"{name}.html").write_text(markup + "\n", encoding="utf-8")
        print(output / f"{name}.html")
