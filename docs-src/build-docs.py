"""Generate Orpheo's public page sources from templates, the repository's source and the built binary.

Run by docs-src/build.py, after `mise run setup` and `mise run build` (Linux or macOS: the screens need a pseudo-terminal).

Templates in `src/*.in.html` become `pages/*.html`. Directives:
  {{style}}            Orpheo's site-local styles from src/local.css
  {{screen:NAME}}      a screen captured from the real binary by capture.py (see its docstring), as styled HTML
  {{help}}             the output of `orpheo --help`
  {{print-config}}     the output of `orpheo --print-config`, the whole built-in configuration
  {{example}}          the configuration example from tests/config.goose, which that test reads and checks
  {{keys}}             the key table, from BINDINGS and command_for in src/keymap.goose
  {{arrange-keys}}     the layout mode's keys, checked against arrange_key in src/arrange.goose
  {{panels}}           the panel registry, from PANELS in src/registry.goose
  {{presets}}          the built-in layouts, from the [[layout]] tables of `--print-config`
  {{config-places}}    where the configuration file is looked for, from src/config.goose
  {{config-keys}}      every configuration key, checked against the reader in src/config.goose
  {{theme}}            the theme's keys with their built-in colours, from src/config.goose and `--print-config`
  {{browser-names}}    the programs looked for on the PATH, from src/browsers.goose
  {{browser-places}}   the install places looked in, from src/browsers.goose
  {{cache-places}}     where browser profiles live, from src/browsers.goose
  {{min-size}}         the smallest terminal Orpheo draws in, from src/view.goose

Descriptions written here (what a command, panel or key does) are checked both ways against the source: the build
fails when the source has an entry this file does not describe, or this file describes one the source lacks, so a
changed table cannot be published wrong. Run it again after every Orpheo change that touches these files.
"""

import json
import re
import subprocess
import sys
import tomllib
from html import escape
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import capture  # noqa: E402

PAGES = ("home", "start", "guide", "configure", "reference")

# What each command does, by its name in `enum Command` (src/keymap.goose). `None` is the editor's own keys.
COMMANDS = {
    "Evaluate": "Evaluate. The engine decides what is sent: the whole file (Strudel), or the block of non-blank lines around the caret (the null engine)",
    "EvaluateDocument": "Evaluate the whole file",
    "Hush": "Hush: stop the sound",
    "Save": "Save the file",
    "NewFile": "Make a new file in the workspace",
    "Quit": "Quit (asks first when a file has unsaved changes)",
    "Tempo": "Set the tempo in beats per minute, when the engine supports it",
    "ToggleEngine": "Start or stop this file's engine",
    "CycleLayout": "The next layout of this level",
    "ArrangeLayout": "Enter or leave the layout mode",
    "Find": "Find in the file",
    "ReloadConfig": "Read the configuration files again",
    "EditConfig": "Edit your <code>config.toml</code> in Orpheo; again for the workspace's <code>orpheo.toml</code>",
    "FocusNext": "Move the focus to the next panel shown",
    "FocusPrevious": "Move the focus to the previous panel",
    "ZoomIn": "Open the selected file, zoom into the focused pattern, or edit it",
    "ZoomOut": "Zoom out a level",
    "LeaveEditor": "Clear the selection, or leave the editor when there is none",
    "PreviousPattern": "The previous pattern",
    "NextPattern": "The next pattern",
    "Mute": "Mute or unmute the focused pattern: rewrites its <code>_</code> marker and evaluates again",
    "Solo": "Solo the focused pattern: the others are muted in what is sent, never in your text",
    "MuteNumber": "Mute or unmute pattern 1 to 9",
    "HidePanel": "At the Pattern level: hide the focused panel for this pattern",
    "ShowPanels": "At the Pattern level: show this pattern's hidden panels again",
    "MoreKeys": "The next page of the key hints on the bottom line, when they do not all fit",
}
CONTEXTS = {"Any": "Everywhere", "Editing": "In the editor", "Browsing": "Outside the editor"}
KEY_NAMES = {"Enter": "Enter", "Tab": "Tab", "Escape": "Esc", "Left": "Left", "Right": "Right", "Up": "Up",
             "Down": "Down"}

# The layout mode's keys: (characters or key names as arrange_key matches them, the keys as shown, what they do).
ARRANGE = [
    (["Left", "Right", "Up", "Down", "Tab"], "Arrows, Tab, Shift+Tab", "Select the cell in that direction, or the next or previous one"),
    (["'a'"], "a", "Select the split around the cell; Enter on a split goes back into it"),
    (["'r'", "'b'"], "r, b", "Split the cell: a new cell to its right, or below it. The panel picker then chooses its panel; cancelling removes the cell"),
    (["Enter", "'c'"], "Enter, c", "Choose the cell's panel. Type to filter: usable panels come first, then those waiting for a trait of the pattern, then the rest greyed with the reason"),
    (["'+'", "'='", "'-'"], "+, -", "Grow or shrink the cell: its weight, or its fixed size by one"),
    (["'f'"], "f", "Switch the cell between a weight and a fixed size"),
    (["shift"], "Shift+arrows", "Swap the cell's panel with its neighbour's"),
    (["'m'"], "m", "Mark the cell, then m on another cell moves it there; Esc drops the mark"),
    (["'d'", "Delete"], "d, Delete", "Remove the cell (the root stays)"),
    (["'h'", "'p'"], "h, p", "At the Pattern level only: hide or pin the cell's panel for the focused pattern; again to take it back. At the other levels <code>d</code> removes a panel"),
    (["'u'", "'z'"], "u, Ctrl+Z", "Undo, up to 24 steps, hides and pins included"),
    (["'s'"], "s", "Save the layout under a name"),
    (["'t'"], "t", "Start this level in this layout (\"start here\"), written to <code>layouts.toml</code>; save a changed layout first"),
    (["Function"], "F3", "The next layout, without leaving the mode"),
    (["'?'"], "?, F1", "The next page of the mode's key hints, when they do not all fit"),
    (["Escape"], "Esc, F4", "Leave the mode"),
]

# What each panel shows, by id (src/registry.goose).
PANEL_TEXT = {
    "editor": "Your code in the editor: the whole file at the File level, only the focused pattern's lines at the Pattern level. The gutter marks each pattern's label line: ● playing, ○ muted, S soloed, E an evaluation error.",
    "log": "The log, newest at the bottom: the current file's lines, or every file's at the Workspace level and with the option <code>\"all\"</code>. The arrow keys, Page Up and Page Down scroll it when it has the focus.",
    "file-tiles": "One tile per file of the workspace: its state, engine, tempo, a live spectrum, its patterns with their mute and solo state, and its last log line. The arrows choose a tile and Enter opens it.",
    "pattern-strips": "One strip per pattern of the file: its name and state, an activity light and the steps it plays this cycle. Up and Down choose the focused pattern.",
    "tempo": "The tempo in big figures in beats per minute (four beats to a cycle), with cycles per second and the cycle and beat.",
    "beat-bar": "The beats of the current cycle as lights, the current one lit, and the cycle's progress. When nothing plays it says so: <em>not playing</em> and the key that plays the code, or the engine's state and the key that starts it, in a shorter form where the panel is narrow.",
    "spectrum": "The spectrum as bars, low frequencies at the left, with falling peak marks. At the Pattern level, the focused pattern's own sound.",
    "mirrored-spectrum": "The spectrum mirrored about the middle line, for a stage.",
    "spectrogram": "The spectrum over time, newest at the right, low frequencies at the bottom.",
    "scope": "The latest samples as a trace about the centre line. At the Pattern level, the focused pattern's own sound.",
    "waveform": "The latest samples as a filled envelope, with a playhead at the position in the cycle.",
    "stereo-field": "Where the sound sits between the speakers: each sounding event as a point, left to right by its pan, up by its gain.",
    "level-meters": "Left and right levels: RMS as the bar, the peak as a mark, from -60 dB. At the Pattern level, one meter of the focused pattern's own level.",
    "loudness-history": "Loudness over the last moments as a filled area: every open file summed at the Workspace level, the focused pattern's own at the Pattern level.",
    "piano-roll": "The notes of the next two cycles: time across, pitch up, coloured by pattern, with the playhead.",
    "step-grid": "The named sounds of the cycle as a drum-machine grid: one lane per sound, a block per hit.",
    "structure-strip": "The steps of the next two cycles as cells, each with its note or sound and where it starts; the step sounding now is lit.",
    "parameter-curve": "One parameter over the next two cycles, such as a filter sweep, as a filled area scaled to the range it covers, with that range as text. The option names the parameter, such as <code>\"lpf\"</code>.",
    "events-table": "The events around now, one per line: when, in cycles from the start of the current cycle, which pattern, what it plays and its parameters. The ones sounding now are marked ▶ in the accent colour. The panel's title names the cycle, as in Events · cycle 2, and with fewer than 5 rows also the playhead, as in now 0.42. With 5 rows or more, a first row explains the times and, when nothing is sounding, a ▶ now row stands at the playhead; with 2 to 4 rows there is the column header and the events; with 1 row, one event. Every row is cut with an ellipsis.",
    "cycle-radar": "The cycle as a clock face: a dot per event at its place in the cycle and the hand at the current position; one ring per playing file at the Workspace level.",
    "engine-health": "Each open file's engine: its name, state, round trip time and memory.",
}
LEVEL_BITS = {"AT_WORKSPACE": "Workspace", "AT_FILE": "File", "AT_PATTERN": "Pattern"}
TRAIT_BITS = {"NEEDS_EVENTS": "any events", "NEEDS_PITCH": "pitched events", "NEEDS_NAMED": "named sounds",
              "NEEDS_VARYING": "a parameter that changes"}

# Every configuration key: (table, key, what it takes). Checked against the reader in src/config.goose.
CONFIG_KEYS = [
    ("[start]", "workspace, file, pattern", "The id of the layout that level starts in."),
    ("[[layout]]", "id", "Required. A string of at most 24 bytes. The id of a built-in layout replaces it."),
    ("[[layout]]", "name", "The name shown on the top line, where there is room, and when F3 cycles; the id when left out."),
    ("[[layout]]", "level", "Required: <code>\"workspace\"</code>, <code>\"file\"</code> or <code>\"pattern\"</code>."),
    ("[[layout]]", "root", "The layout's tree: one node (below). Required unless the layout is automatic."),
    ("[[layout]]", "automatic", "<code>true</code> for a pattern layout built from the panels that apply to the focused pattern."),
    ("layout node", "panel", "A leaf: the id of a panel (see <a href=\"#panels\">Panels</a>)."),
    ("layout node", "row", "A split whose parts sit side by side: an array of nodes."),
    ("layout node", "column", "A split whose parts are stacked: an array of nodes."),
    ("layout node", "weight", "A share, 1 to 1000, of what the fixed parts of the split leave."),
    ("layout node", "cells", "A fixed size, 1 to 1000: columns in a row, rows in a column. A node has a weight or cells, not both."),
    ("layout node", "option", "A leaf's option, at most 16 bytes: <code>\"all\"</code> for a log of every file, a parameter's name for a parameter curve."),
    ("[panel.ID]", "hidden", "<code>true</code> leaves the panel out everywhere. The code panel cannot be hidden."),
    ("[panel.ID]", "option", "The option a leaf of this panel gets when its layout gives none."),
    ("[[rule]]", "when", "<code>\"always\"</code>, <code>\"events\"</code>, <code>\"pitched\"</code>, <code>\"named\"</code> or <code>\"varying\"</code>: the trait of the focused pattern that turns the rule on."),
    ("[[rule]]", "show", "Panel ids to add at the Pattern level, where the engine can supply them."),
    ("[[rule]]", "hide", "Panel ids to take away at the Pattern level."),
    ("[theme]", "a colour key", "A colour as <code>\"#rrggbb\"</code>; the keys are listed under <a href=\"@ROOT@configure/#theme\">Theme</a>."),
    ("[theme]", "signal", "The scale charts use from quiet to loud: 2 to 7 colours."),
    ("[workspace]", "extensions", "The file extensions the workspace lists, with their dots, compared without case: an array such as <code>[\".strudel\", \".tidal\"]</code>. A new file without an extension gets the first. Default <code>[\".strudel\", \".str\", \".js\"]</code>."),
    ("[workspace]", "all", "<code>true</code> lists every visible file, whatever its extension."),
    ("[keys]", "an action", "One key or an array of keys, such as <code>\"Ctrl+E\"</code> or <code>[\"Ctrl+E\", \"Alt+Enter\"]</code>; <code>[]</code> leaves the action with none. The actions are named in the <a href=\"@ROOT@reference/#keys\">key table</a>."),
]


def read(checkout, path):
    return (checkout / path).read_text(encoding="utf-8")


def need(found, what):
    if not found:
        raise SystemExit(f"build-docs: {what} not found in the source; update build-docs.py")
    return found


def table(headers, rows):
    head = "".join(f"<th>{h}</th>" for h in headers)
    body = "".join("<tr>" + "".join(f"<td>{c}</td>" for c in row) + "</tr>" for row in rows)
    return f'<div class="table-scroll"><table><thead><tr>{head}</tr></thead><tbody>{body}</tbody></table></div>'


def figure(command, output):
    return ('<figure class="output"><figcaption class="command-bar"><span class="terminal-prompt" aria-hidden="true">$</span>'
            f'<code>{escape(command)}</code><button type="button" class="copy" data-copy aria-label="Copy command" hidden></button>'
            f"</figcaption><pre>{escape(output.rstrip())}</pre></figure>")


def listing(name, body):
    return ('<div class="listing"><div class="listing-bar"><strong><span class="file-icon" aria-hidden="true"></span>'
            f'{escape(name)}</strong><button type="button" class="copy" data-copy aria-label="Copy {escape(name)}" hidden></button></div>'
            f'<pre tabindex="0"><code>{escape(body.rstrip())}</code></pre></div>')


def run(checkout, *args):
    done = subprocess.run([str(checkout / ".artifacts/build/orpheo"), *args], capture_output=True, text=True,
                          encoding="utf-8", stdin=subprocess.DEVNULL, timeout=60)
    if done.returncode != 0:
        raise SystemExit(f"orpheo {' '.join(args)} failed: {done.stderr}")
    return done.stdout


def keys_table(checkout):
    source = read(checkout, "src/keymap.goose")
    enum = need(re.search(r"enum Command \{([^}]*)\}", source), "enum Command")[1]
    commands = [c.strip() for c in enum.split(",") if c.strip()]
    described = set(COMMANDS) | {"None"}
    if set(commands) != described:
        raise SystemExit(f"build-docs: commands differ: source only {set(commands) - described}, "
                         f"described only {described - set(commands)}")
    block = need(re.search(r"let BINDINGS = \[(.*?)\n\];", source, re.DOTALL), "BINDINGS")[1]
    rows, order = {}, []
    for line in block.splitlines():
        line = line.strip()
        if not line.startswith("Binding {"):
            continue
        fields = {k: v.strip() for k, v in re.findall(r"(\w+): ([^,}]+)", line)}
        command = fields["command"].removeprefix("Command.")
        code = fields["code"].rsplit(".", 1)[1]
        if code == "Character":
            key = need(re.match(r"'(.)'", fields["scalar"]), f"the character of {line}")[1].upper()
        elif code == "Function":
            key = f"F{fields['number']}"
        else:
            key = need(KEY_NAMES.get(code), f"a name for key code {code}")
        mods = [m for m, f in (("Ctrl", "control"), ("Alt", "alt"), ("Shift", "shift")) if fields.get(f) == "true"]
        name = "+".join(mods + [key])
        where = fields.get("context", "KeyContext.Any").removeprefix("KeyContext.")
        if (command, where) not in rows:
            rows[(command, where)] = []
            order.append((command, where))
        rows[(command, where)].append(name)
    if not re.search(r"key\.scalar >= '1' && key\.scalar <= '9'\s*\{\s*return Command\.MuteNumber;", source):
        raise SystemExit("build-docs: Alt+1 to Alt+9 no longer mute by number; update build-docs.py")
    rows[("MuteNumber", "Any")] = ["Alt+1 to Alt+9"]
    order.append(("MuteNumber", "Any"))
    unbound = set(COMMANDS) - {c for c, _ in order}
    if unbound:
        raise SystemExit(f"build-docs: described commands with no key: {unbound}")
    # The names the configuration's [keys] table binds, from ACTIONS: every command but MuteNumber has one.
    actions = need(re.search(r"let ACTIONS = \[(.*?)\n\];", source, re.DOTALL), "ACTIONS")[1]
    names = {}
    for name, command in re.findall(r'Action \{ "([\w-]+)", Command\.(\w+),', actions):
        names[command] = name
    if set(names) != set(COMMANDS) - {"MuteNumber"}:
        raise SystemExit(f"build-docs: [keys] actions differ: source only {set(names) - set(COMMANDS)}, "
                         f"without a name {set(COMMANDS) - {'MuteNumber'} - set(names)}")
    body = []
    for c, w in order:
        name = f'<code id="action-{names[c]}">{names[c]}</code>' if c in names else "(fixed)"
        if any(c == o and w != ow for o, ow in order[:order.index((c, w))]):
            name = f"<code>{names[c]}</code>" if c in names else "(fixed)"
        body.append([", ".join(f"<kbd>{escape(k)}</kbd>" for k in rows[(c, w)]), CONTEXTS[w], name, COMMANDS[c]])
    return table(["Keys", "Where", "In <code>[keys]</code>", "Action"], body)


def arrange_table(checkout):
    source = read(checkout, "src/arrange.goose")
    body = need(re.search(r"fn arrange_key\(.*?\n\}\n", source, re.DOTALL), "arrange_key")[0]
    matched = set(re.findall(r"'.'", body)) | set(re.findall(r"^\s*(\w+) =>", body, re.MULTILINE))
    if "shift" in body:
        matched.add("shift")
    listed = {k for keys, _, _ in ARRANGE for k in keys}
    extra = matched - listed - {"'q'", "_", "Character"}
    if extra or listed - matched:
        raise SystemExit(f"build-docs: layout mode keys differ: source only {extra}, described only {listed - matched}")
    return table(["Keys", "Action"], [[escape(shown), text] for _, shown, text in ARRANGE])


def panel_rows(checkout):
    source = read(checkout, "src/registry.goose")
    block = need(re.search(r"let PANELS = \[(.*?)\n\];", source, re.DOTALL), "PANELS")[1]
    rows = []
    for entry in re.findall(r"PanelInfo \{(.*?)\},?\n", block + "\n", re.DOTALL):
        fields = dict(re.findall(r"(\w+): (\"[^\"]*\"|TelemetryCaps \{[^}]*\}|[^,]+)", " ".join(entry.split())))
        panel = fields["id"].strip('"')
        levels = [LEVEL_BITS[b.strip()] for b in fields["levels"].split("|")]
        traits = [TRAIT_BITS[b.strip()] for b in fields.get("traits", "").split("|") if b.strip()]
        rows.append((panel, fields["title"].strip('"'), levels, traits))
    ids = {r[0] for r in rows}
    if ids != set(PANEL_TEXT):
        raise SystemExit(f"build-docs: panels differ: source only {ids - set(PANEL_TEXT)}, "
                         f"described only {set(PANEL_TEXT) - ids}")
    return rows


def panels_table(checkout):
    body = []
    for panel, title, levels, traits in panel_rows(checkout):
        body.append([f'<code id="panel-{panel}">{panel}</code>', escape(title), ", ".join(levels),
                     ", ".join(traits) if traits else "", PANEL_TEXT[panel]])
    return table(["Id", "Title", "Levels", "At the Pattern level, needs", "Shows"], body)


def presets_table(config):
    body = []
    for layout in config["layout"]:
        panels = sorted(set(re.findall(r"'panel': '([\w-]+)'", repr(layout.get("root", {})))))
        what = "built from the panels that apply to the focused pattern" if layout.get("automatic") else ", ".join(
            f"<code>{p}</code>" for p in panels)
        body.append([layout["level"].capitalize(), escape(layout["name"]), f"<code>{escape(layout['id'])}</code>", what])
    return table(["Level", "Layout", "Id", "Panels"], body)


def places(checkout, path, name, fields):
    source = read(checkout, path)
    block = need(re.search(rf"let {name} = \[(.*?)\n\];", source, re.DOTALL), name)[1]
    return [re.findall(r'"((?:[^"\\]|\\.)*)"|\b(true|false)\b', line) for line in block.splitlines()
            if line.strip().startswith(fields)]


def unescape(text):
    return text.replace("\\\\", "\\")


def config_places(checkout):
    items = []
    for row in places(checkout, "src/config.goose", "detail_CONFIG_PLACES", "ConfigPlace"):
        root, needs, path = (unescape(s) for s, _ in row)
        sigil = f"%{root}%" if "\\" in path else f"${root}"
        text = f"<code>{escape(sigil + path)}</code>"
        if needs:
            text += f", when <code>{escape(sigil + needs)}</code> exists"
        items.append(f"<li>{text}</li>")
    return "<ol>" + "".join(items) + "</ol>"


def cache_places(checkout):
    items = []
    for row in places(checkout, "src/browsers.goose", "detail_CACHE_PLACES", "CachePlace"):
        strings = [unescape(s) for s, b in row if not b]
        root, needs, make, path = strings
        sigil = f"%{root}%" if "\\" in path else f"${root}"
        text = f"<code>{escape(sigil + path)}</code>"
        if needs:
            text += f", when <code>{escape(sigil + needs)}</code> exists"
        items.append(f"<li>{text}</li>")
    return "<ol>" + "".join(items) + "</ol>"


def browser_names(checkout):
    source = read(checkout, "src/browsers.goose")
    block = need(re.search(r"let detail_BROWSER_NAMES = \[(.*?)\];", source, re.DOTALL), "detail_BROWSER_NAMES")[1]
    return ", ".join(f"<code>{escape(n)}</code>" for n in re.findall(r'"([^"]+)"', block))


def browser_places(checkout):
    items = []
    for row in places(checkout, "src/browsers.goose", "detail_BROWSER_PLACES", "BrowserPlace"):
        root, path = (unescape(s) for s, _ in row)
        text = (f"%{root}%" if "\\" in path else f"${root}") + path if root else path
        items.append(f"<li><code>{escape(text)}</code></li>")
    return "<ul>" + "".join(items) + "</ul>"


def config_keys(checkout):
    source = read(checkout, "src/config.goose")
    named = set(re.findall(r'key [!=]= "([\w-]+)"', source)) | set(re.findall(r'toml::get\(doc, \w+, "([\w-]+)"\)', source))
    named |= set(re.findall(r'name == "(\w+)"', source))
    described = set()
    for _, keys, _ in CONFIG_KEYS:
        described |= {k.strip() for k in keys.split(",")}
    described |= {t.strip("[]").split(".")[0] for t, _, _ in CONFIG_KEYS if t.startswith("[")}
    missing = named - described
    if missing:
        raise SystemExit(f"build-docs: configuration keys the reader takes but the page does not describe: {missing}")
    for key in described - {"a colour key", "an action", "panel", "ID"}:
        if key not in named:
            raise SystemExit(f"build-docs: the page describes configuration key {key!r}, which the reader lacks")
    return table(["Table", "Key", "Takes"], [[f"<code>{escape(t)}</code>", k if k in ("a colour key", "an action") else ", ".join(f"<code>{escape(x.strip())}</code>" for x in k.split(",")), d]
                                            for t, k, d in CONFIG_KEYS])


def theme_table(checkout, config):
    source = read(checkout, "src/config.goose")
    block = need(re.search(r"let detail_THEME_KEYS = \[(.*?)\];", source, re.DOTALL), "detail_THEME_KEYS")[1]
    keys = re.findall(r'"([\w-]+)"', block)
    theme = config["theme"]
    if set(theme) != set(keys) | {"signal"}:
        raise SystemExit(f"build-docs: --print-config [theme] keys {sorted(theme)} differ from {keys}")
    swatch = lambda c: f'<span class="swatch" style="background:{c}"></span><code>{c}</code>'  # noqa: E731
    rows = [[f"<code>{k}</code>", swatch(theme[k])] for k in keys]
    rows.append(["<code>signal</code>", " ".join(swatch(c) for c in theme["signal"])])
    return table(["Key", "Built-in colour"], rows)


def example(checkout, name="EXAMPLE"):
    source = read(checkout, "tests/config.goose")
    block = need(re.search(rf"let {name} = str\((.*?)\);", source, re.DOTALL), f"{name} in tests/config.goose")[1]
    return "".join(json.loads(s) for s in re.findall(r'"(?:[^"\\]|\\.)*"', block))


def min_size(checkout):
    source = read(checkout, "src/view.goose")
    w = need(re.search(r"let MIN_WIDTH = (\d+);", source), "MIN_WIDTH")[1]
    h = need(re.search(r"let MIN_HEIGHT = (\d+);", source), "MIN_HEIGHT")[1]
    return f"{w} columns by {h} rows"


def main():
    checkout = Path(sys.argv[1]).resolve(strict=True)
    help_text = run(checkout, "--help")
    printed = run(checkout, "--print-config")
    config = tomllib.loads(printed)
    # The configuration session's screen: the second example with a mistake added, a plain key for an action that
    # works while typing, which Orpheo leaves out and marks on its line.
    mistake = example(checkout, "EXAMPLE_KEYS") + 'hush = "x"\n'
    shots = capture.capture(checkout, example=example(checkout), mistake=mistake)
    values = {
        "style": "<style>" + (HERE / "src/local.css").read_text(encoding="utf-8") + "</style>",
        "help": figure("orpheo --help", help_text),
        "print-config": figure("orpheo --print-config", printed),
        "example": listing("config.toml", example(checkout)),
        "example-keys": listing("config.toml", example(checkout, "EXAMPLE_KEYS")),
        "keys": keys_table(checkout),
        "arrange-keys": arrange_table(checkout),
        "panels": panels_table(checkout),
        "presets": presets_table(config),
        "config-places": config_places(checkout),
        "config-keys": config_keys(checkout),
        "theme": theme_table(checkout, config),
        "browser-names": browser_names(checkout),
        "browser-places": browser_places(checkout),
        "cache-places": cache_places(checkout),
        "min-size": min_size(checkout),
    }
    used = set()

    def expand(match):
        name = match[1]
        if name.startswith("screen:"):
            shot = name.split(":", 1)[1]
            used.add(shot)
            return need(shots.get(shot), f"the screen {shot}")
        return need(values.get(name), f"the directive {{{{{name}}}}}")

    out = HERE / "pages"
    for page in PAGES:
        template = (HERE / "src" / f"{page}.in.html").read_text(encoding="utf-8")
        (out / f"{page}.html").write_text(re.sub(r"\{\{([\w:-]+)\}\}", expand, template), encoding="utf-8")
    unused = set(shots) - used
    if unused:
        raise SystemExit(f"build-docs: screens captured but not shown: {unused}")
    print(f"Wrote {', '.join(PAGES)} from {checkout}")


if __name__ == "__main__":
    main()
