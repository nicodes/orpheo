<!-- Generated from private documentation source. Do not edit directly. Source SHA256: fdd2fbab03669949a377c10347af191291ebfb6afdb4e737753183d94b9531c4 -->

# Orpheo

[![Build and test](https://github.com/nicodes/orpheo/actions/workflows/build-and-test.yml/badge.svg?branch=main)](https://github.com/nicodes/orpheo/actions/workflows/build-and-test.yml) [![Latest release](https://img.shields.io/github/v/release/nicodes/orpheo?sort=semver)](https://github.com/nicodes/orpheo/releases)

Orpheo is a terminal control room for live-coding music. You edit pattern code in the terminal, and Orpheo drives an external live-coding engine, such as Strudel, to play it: evaluate, hush, tempo and the engine's log, side by side with your files, and live views of what plays (spectrum, scope, piano roll, step grid, levels). Orpheo makes no sound itself.

It is written in [Goose](https://github.com/aardappel/goose) on [Loon](https://github.com/nicodes/loon) (terminal interface) and [Aukio](https://github.com/nicodes/aukio) (async runtime). The same code runs on Linux, macOS and Windows.

## Status

Early (version 0.0.0). The first release, v0.1.0, is being prepared: until it is published, the install commands below find no release, and the [documentation](https://nicodes.github.io/orpheo/) is not online yet, so build Orpheo from source. The layouts and key bindings may still change.

There are two engines. **Strudel** plays your patterns for real, in a browser that Orpheo starts and drives in the background (see [Strudel](#strudel)). The built-in **null engine** makes no sound: it logs what it is asked to evaluate and draws a synthetic signal from the evaluated text, so every key and every view works end to end with nothing installed. Like Strudel, it takes its tempo from a `setcps(x)` or `setcpm(x)` call with a plain number in the evaluated text (cycles per second or per minute); Orpheo counts four beats to a cycle, so `setcps(0.5)` is 120 bpm.

## Install

Release archives for Linux (x86-64 and arm64, glibc), macOS (Intel and Apple silicon) and Windows (x86-64) are on [GitHub Releases](https://github.com/nicodes/orpheo/releases), with a `checksums.txt` and build provenance attestations (`gh attestation verify FILE --repo nicodes/orpheo`). The installers download the archive for your system, check its SHA-256 against `checksums.txt`, and replace the executable in one step, so a failed install leaves the old one in place. They need no administrator rights and do not change your `PATH`; they tell you when the folder is not on it.

On Linux and macOS, into `~/.local/bin`:

```sh
curl -fsSL https://nicodes.github.io/orpheo/install | sh
```

On Windows, in PowerShell, into `%LOCALAPPDATA%\Programs\orpheo`:

```powershell
powershell -ExecutionPolicy Bypass -c "irm https://nicodes.github.io/orpheo/install.ps1 | iex"
```

Run the same command again to upgrade. Options: `sh -s -- --version v0.1.0 --install-dir /absolute/path` after `curl ... |`, or, on Windows, `& ([scriptblock]::Create((irm https://nicodes.github.io/orpheo/install.ps1))) -Version v0.1.0 -InstallDir C:\path`. To uninstall, pass `--uninstall` (`-Uninstall`): it removes the executable and keeps your configuration and the cache folder (see [Strudel](#strudel) and [Configuration](#configuration)).

To play Strudel, Orpheo needs a Chromium-family browser (Chrome, Chromium, Edge or Brave); the installers do not install one. Without one, Orpheo starts on its silent null engine and says how to name a browser. Each archive holds the executable, `LICENSE` and `THIRD_PARTY_NOTICES.txt`, and no Strudel code.

## Build and run from source

Install [Mise](https://mise.jdx.dev), Git and a C compiler (clang or gcc; on Windows, Visual Studio with the C++ tools). Then, from a clone of this repository:

```sh
mise run setup   # builds the pinned Goose compiler (a few minutes the first time), fetches Loon and Aukio
mise run build   # builds .artifacts/build/orpheo (orpheo.exe on Windows)
.artifacts/build/orpheo path/to/patterns
```

Orpheo runs on Aukio's coroutines, which exist only on Goose `main`, so `mise run setup` builds the Goose commit named in `goose.pin` from source. Mise provides CMake, Ninja and Python. `mise run help` lists every task.

`mise run gallery` shows every chart Orpheo draws, animated with synthetic data and no engine: spectrum bars, spectrogram, scope, waveform, level meters, piano roll, cycle radar, stereo field and large digits. Tab switches between its two screens; q quits.

```
orpheo [DIR] [OPTIONS]    Open the folder DIR (default: the current folder) as a workspace
orpheo --help             Show the help
orpheo --version          Show the version

--engine strudel|null     The engine that plays every file you open in this run. Default: strudel when a browser is found, else null
--browser PATH            The browser that runs Strudel (or set ORPHEO_BROWSER=PATH)
--config PATH             The configuration file to use instead of your own (see Configuration)
--edit-config             Start in your configuration file (F6 opens it, and the workspace's, at any time)
--print-config            Write the built-in configuration as a commented file, and stop
```

A workspace is a folder of pattern files: the plain files directly inside it whose extension is `.strudel`, `.str` or `.js`, the ones Strudel users save patterns as (`.strudel` is the language's own, `.str` its short form, and `.js` is how many keep Strudel code to get JavaScript colouring). `.mjs` (JavaScript modules: code, not patterns) and `.tidal` (Tidal Cycles, which no engine of Orpheo's plays) are left out. `[workspace]` in the configuration changes the list (see [Configuration](#configuration)). Hidden files, subfolders and `orpheo.toml` are never listed. Ctrl+N gives a new file named without an extension the first one, `.strudel` by default. Saving writes a new file beside the old one and renames it over it, so a failed save never leaves a half-written file. A file is saved byte for byte as you left it: Windows line endings (CRLF) and tabs are kept.

## The editor

Each open file has its own editor, with undo and redo, selection with Shift and the mouse, word motion, indenting, comment toggling in the language's comment style, find, bracket matching and pasting. A gutter shows line numbers and marks each pattern's label line: active, muted or soloed. Code is coloured as you type, and the words that are sounding now are lit. Evaluating flashes the lines sent; an evaluation error marks its line and shows the message beside it until the next evaluation. At the Pattern level the editor shows only that pattern's lines, and edits there change the file.

Copying writes to the system clipboard through the terminal (OSC 52) where the terminal allows it; Ctrl+V always pastes what was last copied in Orpheo, and your terminal's own paste works as well.

## Strudel

[Strudel](https://strudel.cc) runs in a Chromium-family browser: Chrome, Chromium, Edge, Brave or `chrome-headless-shell`. Orpheo looks for one on the `PATH` and in the usual install places, lightest first, or uses the one you name with `--browser PATH` or the `ORPHEO_BROWSER` environment variable. If none is found, Orpheo starts on the null engine and its log says how to name one. On Ubuntu 23.10 and later, use a Chrome or Chromium installed from the system's packages: there a browser unpacked by hand cannot start its sandbox, and Orpheo never turns the sandbox off.

The browser runs headless, with a fresh private profile that Orpheo removes when it quits. Profiles live in a folder of your own: `$XDG_CACHE_HOME/orpheo`, `%LOCALAPPDATA%\orpheo` on Windows, `~/Library/Caches/orpheo` on macOS, otherwise `~/.cache/orpheo`. If Orpheo is killed, its browser ends with it, and the next time the engine starts Orpheo removes the profile it left (a `browser-` folder there whose lock no running Orpheo holds); it never touches a profile another Orpheo is using, or a link. Orpheo checks every folder on the way to the profiles folder, from the file-system root (`/`, `C:\`) down. Folders of yours or the system's alone pass. A folder others can add to passes only if it is sticky, as `/tmp` is, and the next folder down is yours or the system's alone. A link is followed, at most 40 of them, unless it is in a folder others can add to, and read again once the walk is done; a link that leads nowhere is refused. Anything else (a folder others can write that is not sticky, another user's folder, a link in a shared folder, a profiles folder that is a link or the system's) stops the engine with a line saying how to fix it. Where it cannot tell who may write (a network or WSL Windows drive, a FUSE or overlay file system such as Fedora Atomic's `/`, a container or sandbox that does not map the host's root: toolbox, distrobox, rootless podman, bwrap, flatpak) it uses the folder, and links below it, and logs one warning. One browser serves every open file, each in a page of its own, so each file has its own clock and a crash in one leaves the others playing. Orpheo talks to it over a private pipe, never a network port. Each time the engine starts, the browser fetches Strudel (`@strudel/web` 1.4.0, checked against its integrity hash) from cdn.jsdelivr.net, then the lists of Strudel's sample collections from Strudel's CDN, and each sample the first time a pattern plays it, so Strudel needs the network. Nothing about your files is sent anywhere: their code goes only to the local browser.

- Ctrl+Enter sends the whole file, as Strudel's own editor does; mute and solo work on its `$:` and named patterns.
- A syntax error marks its line in the editor; other errors and Strudel's own messages go to the log, and the last good pattern keeps playing.
- Ctrl+T sets the tempo (four beats to a cycle). The views show Strudel's clock, levels, spectrum, waveform, the notes and sounds that play, the code that is sounding, and the page's memory and round trip.
- If the browser or a page crashes, hangs or cannot load Strudel, that file's engine shows **failed** with a line saying why; F2 starts it again.
- A browser that does not answer on its pipe within 30 seconds is ended. A launcher script or a snap wrapper may not pass the pipe on: name the browser's own program with `--browser`.
- A file that is not valid UTF-8 is not sent; the error marks the line of the first bad byte.
- When Orpheo cannot tell for sure which line a pattern came from (a label inside a block or a function, `.p()` called in code), it shows that pattern's events and levels without a pattern, and says so once in the log.
- On Windows the Strudel engine is built the same way but not yet tested end to end.
- Not supported yet: Strudel's visuals (pianoroll, Hydra) and its soundfonts (`gm_` sounds), which `@strudel/web` does not include; playing offline.

Strudel is AGPL-licensed; Orpheo (MIT) contains none of it, and only starts it in your browser and talks to it.

## Levels and layouts

Orpheo has three levels, and Enter and Esc move between them:

- **Workspace**: a grid of tiles, one per file, with its state, engine, tempo, a live spectrum, its patterns with their mute and solo state, and its last log line, beside a cycle radar, the tempo, loudness, engine health and the log of every file. A file not opened yet says how to open it.
- **File**: one file, in the editor, with its patterns, tempo, beat, levels, spectrum, scope, piano roll and log.
- **Pattern**: one pattern of the file, with the panels that fit it: a piano roll when it plays notes, a step grid when it plays named sounds, a curve per parameter that moves, its events and structure. Its spectrum, scope, level and loudness show that pattern's own sound, not the mix (both engines report each pattern's sound); their titles say so, for example `Spectrum · pattern bass`, or `· whole mix` for an engine that cannot. A muted pattern shows only its code and the clock, and says it is muted and how to unmute it; a pattern silenced by another's solo, or that has not played yet, says why it is quiet.

Every file you open runs at once, each with its own engine, text and state; a file you have not opened costs nothing. A pattern is a section that starts with a label line: `$:`, or a name such as `bass:`. A label written `_$:` or `_bass:` is muted.

F3 cycles the layouts of a level: **Mission control** and **Plain** for the workspace; **Deck**, **Stage** and **Plain** for a file; **Automatic** and **Plain** for a pattern. The top line names the current layout where there is room; whether the engine is playing comes first. Panels that do not fit the terminal, or have nothing to show for the engine or pattern, are left out and the others take their space. Your own layouts, written in the configuration file or saved in the layout mode, join these.

### Layout mode

F4 rearranges the layout you are looking at. The top line says **ARRANGING**, the selected cell is outlined, each cell's title gives its size (`w2` for a weight of 2, `5 cells` for a fixed size), and the bottom line shows the keys:

| Key | Action |
| --- | --- |
| Arrows, Tab, Shift+Tab | Select the cell in that direction, or the next or previous one |
| a, Enter | Select the split around the cell; Enter on a split goes back into it |
| r, b | Split the cell: a new cell to its right, or below it. The picker then chooses its panel |
| Enter, c | Choose the cell's panel. Type to filter; panels that cannot go here are listed last with the reason, such as "only at the pattern level" |
| +, - | Grow or shrink the cell: its weight, or its fixed size by one |
| f | Switch the cell between a weight and a fixed size |
| Shift+arrows | Swap the cell's panel with its neighbour's |
| m | Mark the cell to move, then m on another cell moves it there |
| d, Delete | Remove the cell |
| h, p | At the Pattern level: hide or pin the cell's panel for this pattern (again to take it back). Hiding and pinning are for one pattern, so the other levels have no such keys: there d removes a panel from the layout |
| u, Ctrl+Z | Undo |
| Mouse | Click a cell to select it; drag the border between two cells to resize them |
| s | Save the layout under a name |
| t | Start this level in this layout ("start here"), once it is saved |
| ?, F1 | The next page of the key hints, when they do not fit |
| Esc, F4 | Leave the mode |

An automatic Pattern layout stays automatic until you change its tree; then it becomes a fixed layout of what it showed. Leaving the mode without saving keeps your changes in use for that level, marked "(changed, not saved)", until F3 moves on. Saving writes the layout to `layouts.toml`, a file Orpheo owns, next to your `config.toml`. Orpheo rewrites that file whenever you save, and never rewrites `config.toml`, so your own file and its comments stay exactly as you wrote them. A saved layout with the name of a built-in one (such as "Deck") replaces it. t records the start layout in `layouts.toml` too, where it replaces `[start]` of `config.toml`. The workspace's `orpheo.toml` is read after `layouts.toml`.

## Configuration

Orpheo reads a TOML file of your own, from the first of these places that applies, or the file named by `--config PATH`:

1. `$XDG_CONFIG_HOME/orpheo/config.toml`
2. `%APPDATA%\orpheo\config.toml`
3. `$HOME/Library/Application Support/orpheo/config.toml`, when that folder exists
4. `$HOME/.config/orpheo/config.toml`

Then it reads `layouts.toml` next to that file, where the layout mode saves, and `orpheo.toml` in the workspace folder, if there is one; its settings override yours, and a layout with the same id replaces yours. The workspace's `orpheo.toml` is never listed or opened as a pattern file. Orpheo reads both again when either changes, and Ctrl+R reads them at once. `orpheo --print-config` writes the built-in configuration, with comments, as a starting point.

F6 opens your `config.toml` in Orpheo's editor, and F6 again the workspace's `orpheo.toml` (`orpheo --edit-config` starts there). A file not there yet starts from the built-in configuration, or a short starting text for `orpheo.toml`, and is written only when you save it. These are text files, not patterns: there is no engine, the evaluation keys say so instead of playing anything, and nothing in them is ever sent to an engine. Ctrl+S saves the file and applies it at once; each mistake in it is marked on its line, with the message beside it, the way an evaluation error is. `layouts.toml` is not opened: the layout mode writes it.

```toml
# Start the File level in my own layout.
[start]
file = "mixing"

[[layout]]
id = "mixing"
name = "Mixing"
level = "file"
root = { column = [
  { panel = "tempo", cells = 3 },
  { row = [
    { panel = "editor", weight = 3 },
    { column = [ { panel = "spectrum", weight = 2 }, { panel = "level-meters", cells = 4 } ], weight = 2 },
  ], weight = 1 },
  { panel = "log", option = "all", cells = 6 },
] }

# Never show the spectrogram.
[panel.spectrogram]
hidden = true

# A pitched pattern also gets the step grid, and no events table.
[[rule]]
when = "pitched"
show = ["step-grid"]
hide = ["events-table"]

[theme]
accent = "#38bdf8"
signal = ["#0b1d3a", "#1d4ed8", "#38bdf8", "#e0f2fe"]
```

```toml
# List Tidal files too, and evaluate with Ctrl+E.
[workspace]
extensions = [".strudel", ".tidal"]

[keys]
evaluate = ["Ctrl+E", "Alt+Enter"]
```

- **`[start]`**: the layout each level (`workspace`, `file`, `pattern`) starts in, by id.
- **`[[layout]]`**: a named layout for one level. `root` is a tree: `{ row = [...] }` places its parts side by side, `{ column = [...] }` stacks them, and `{ panel = "id" }` is a panel. Each part takes `weight = N`, a share of what fixed parts leave, or `cells = N`, a fixed number of columns in a row or rows in a column. A pattern layout may instead be `automatic = true`. A layout with the id of a built-in one replaces it; the others come after the built-in ones when F3 cycles. `orpheo --print-config` lists every panel id.
- **`[panel.ID]`**: `hidden = true` leaves a panel out everywhere (not the code panel); `option` is what the panel's parts get when a layout gives them none: `"all"` makes the log show every file, and a parameter curve takes its parameter's name, such as `"lpf"`.
- **`[[rule]]`**: for the Pattern level, when the focused pattern has a trait (`events`, `pitched`, `named` for named sounds, `varying` for a parameter that moves, or `always`), the panels in `show` are added where the engine can supply them and those in `hide` are taken away. A pattern's own H and U still apply after the rules.
- **`[workspace]`**: `extensions`, the file extensions the workspace lists (compared without case; a new file without one gets the first), and `all = true` to list every visible file.
- **`[keys]`**: an action's keys, as one key or a list: `"Ctrl+S"`, `"Alt+Enter"`, `"Shift+Tab"`, `"F5"`, `"Ctrl+."` or `"m"` (Ctrl, Alt and Shift joined by `+`, then a character, F1 to F12, or Enter, Tab, Esc, Backspace, Space, an arrow, Home, End, Insert, Delete, PageUp or PageDown). An action named here loses its other keys, and `[]` leaves it with none. A key another action had moves to this one, and the log says so with both lines. Keys of actions that work while typing need Ctrl, Alt or a function key; a plain key of an action outside the editor, such as `mute = "x"`, works only outside it. The bottom line shows your keys. `orpheo --print-config` lists every action with its keys: `evaluate`, `evaluate-all`, `hush`, `save`, `new-file`, `quit`, `tempo`, `engine`, `next-layout`, `arrange`, `find`, `reload-config`, `edit-config`, `focus-next`, `focus-previous`, `zoom-in`, `zoom-out`, `leave-editor`, `previous-pattern`, `next-pattern`, `mute`, `solo`, `hide-panel`, `show-panels` and `more-keys`. Alt+1 to Alt+9 and the editor's own keys are fixed.
- **`[theme]`**: colours as `"#rrggbb"`: `ground`, `border`, `text`, `dim`, `accent`, `highlight`, `keyword`, `string`, `sounding-bg`, `sounding-fg`, `number`, `method`, `selection`, `flash`, `unlit`, and `signal`, the scale charts use from quiet to loud, as 2 to 7 colours.

A mistake never stops Orpheo: an unknown key or a bad value is reported in the log with its file's name and line and skipped (the log gives each file's full path once, when it is first read), and a file that is not valid TOML is reported and ignored, so the built-in configuration stays. The reader takes standard TOML except multi-line strings, dates and times, and integers in hexadecimal, octal or binary.

## Keys

| Key | Action |
| --- | --- |
| Ctrl+Enter, Alt+Enter, or Ctrl+J | Evaluate. The engine decides what is sent: the whole document (Strudel), or the block of non-blank lines around the caret (the null engine). Ctrl+J is there because the Windows console and some terminals send it for Ctrl+Enter. |
| Ctrl+Shift+Enter, or F5 | Evaluate the whole document |
| Ctrl+., or Alt+. | Hush |
| Ctrl+S | Save |
| Ctrl+N | New file |
| Ctrl+T | Set the tempo, when the engine supports it |
| F2 | Start or stop the engine |
| F3 | Next layout of this level |
| F4 | Enter or leave the layout mode (see [Layout mode](#layout-mode)) |
| Ctrl+R | Read the configuration files again |
| F6 | Edit your `config.toml`, then the workspace's `orpheo.toml` |
| Enter | Outside the editor: open the selected file, zoom into the focused pattern, or edit it. Opening a file or zooming into a pattern puts you in its code |
| Esc | In the editor: clear the selection, or leave the editor when there is none. Elsewhere: zoom out a level |
| Left, Right (outside the editor), or Alt+Left, Alt+Right | Previous or next pattern |
| M (outside the editor), or Alt+M | Mute or unmute the focused pattern: rewrites its `_` marker and evaluates again |
| S (outside the editor), or Alt+S | Solo the focused pattern: the other patterns are muted in what is sent, never in your text |
| Alt+1 to Alt+9 | Mute or unmute pattern 1 to 9 |
| H, U | At the Pattern level: hide the focused panel for this pattern; show the hidden ones again |
| Tab, Shift+Tab | Outside the editor: move the focus between the panels shown; the focused one is outlined. In the editor: indent or dedent |
| Arrows, Home, End, Enter | Choose and open a file in the file tiles; choose a pattern in the pattern strips |
| Up, Down, Page Up, Page Down, Home, End, mouse wheel | Scroll the log |
| Ctrl+Z, Ctrl+Y | In the editor: undo, redo |
| Ctrl+C, Ctrl+X, Ctrl+V, Ctrl+A | In the editor: copy, cut, paste, select all. Ctrl+C with nothing selected quits |
| Ctrl+/ | In the editor: comment or uncomment the selected lines (Ctrl+_ in terminals that send that) |
| Ctrl+F | Find in the file: Enter or Down for the next match, Shift+Enter or Up for the previous, Esc to close |
| Shift+arrows, Ctrl+Left, Ctrl+Right | In the editor: select; move by word |
| Mouse click, drag, wheel | Focus a panel; in the editor, place the caret, select and scroll |
| Ctrl+Q, or Ctrl+C | Quit |

Ctrl+Enter and Ctrl+. reach Orpheo as themselves only in terminals with the kitty keyboard protocol (kitty, WezTerm, foot, Ghostty and others) and in the Windows console. Elsewhere they arrive as a plain Enter and a plain dot, so use Alt+Enter, F5 and Alt+. instead. Every action has a key that works without that protocol. The bottom line shows the keys that apply where you are, as your configuration binds them (see `[keys]` in [Configuration](#configuration)). When they do not all fit, it shows them a page at a time, most used first, and names the key for the next page: ? outside the editor, F1 anywhere. Orpheo asks before quitting when any open file has unsaved changes, and y saves them all.

The screen redraws about 30 times a second while a file it shows is playing, and not at all otherwise.

Orpheo uses the colours the terminal reports: true colour, 256 colours, 16 colours or none. With 16 colours, panel borders and unlit beats and steps are dark grey so they stay off the black ground, and each pattern keeps its own colour. Without colour, the current beat is shaded brighter than the others, and the step sounding now, the words sounding now, the selection and the flash of an evaluation are shown in reverse video.

## Tests

```sh
mise run test           # every group below
mise run test:lint      # formatting, layering, and a type-check of every program
mise run test:unit      # the model, patterns, layouts, the configuration file, the layout mode, the engine seam, the Strudel engine against a scripted browser, the workspace and the charts, headlessly
mise run test:security  # file access stays inside the workspace
mise run test:e2e       # the built executable in a pseudo-terminal (ConPTY on Windows), the installer and the release checks

mise run test:integration  # Strudel for real: needs a browser and the network, skips without them
```

`mise run test` needs no network and no browser. GitHub Actions runs the setup, the build, every test group and the Strudel integration journeys on Linux (x86-64 and arm64), macOS (Intel and Apple silicon) and Windows.

## Releases

A release is an annotated `v0.y.z` tag on `main` whose version matches `src/version.goose`. The Release workflow builds that tag on all five systems, runs every test group there, packs and checks the archives (only the executable and its notices, no Strudel code), tests both installers against them, attests them and publishes the release, with the tag's message as its notes; then it installs the published release on every system. `mise run package` packs this system's archive from a build.

## License

MIT. See [LICENSE](LICENSE).
