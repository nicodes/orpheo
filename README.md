<!-- Generated from private documentation source. Do not edit directly. Source SHA256: d5a62df2c5bb9f0736986da4cf269aeea55e5c7504c0cdbf17cf26705a8a39c7 -->

# Orpheo

Orpheo is a terminal control room for live-coding music. You edit pattern code in the terminal, and Orpheo drives an external live-coding engine, such as Strudel, to play it: evaluate, hush, tempo and the engine's log, side by side with your files. Orpheo makes no sound itself.

It is written in [Goose](https://github.com/aardappel/goose) on [Loon](https://github.com/nicodes/loon) (terminal interface) and [Aukio](https://github.com/nicodes/aukio) (async runtime). The same code runs on Linux, macOS and Windows.

## Status

Early and unreleased (version 0.0.0). There are no release archives, installer or documentation site yet; build it from source. The only engine is a built-in **null engine** that logs what it is asked to evaluate, so every key works end to end without a real engine installed. The screen layout is a placeholder and will change, and so may the key bindings.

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
orpheo [DIR]       Open the folder DIR (default: the current folder) as a workspace
orpheo --help      Show the help
orpheo --version   Show the version
```

A workspace is a folder of pattern files: the plain files directly inside it. Hidden files and subfolders are not listed. Saving writes a new file beside the old one and renames it over it, so a failed save never leaves a half-written file.

## Keys

| Key | Action |
| --- | --- |
| Ctrl+Enter, or Alt+Enter | Evaluate. The engine decides what is sent: the whole document, or the block of non-blank lines around the caret (the null engine evaluates blocks). |
| Ctrl+Shift+Enter, or F5 | Evaluate the whole document |
| Ctrl+., or Alt+. | Hush |
| Ctrl+S | Save |
| Ctrl+N | New file |
| Ctrl+T | Set the tempo, when the engine supports it |
| F2 | Start or stop the engine |
| Tab, Shift+Tab | Move between the file list, the editor and the log |
| Up, Down, Enter | Choose and open a file in the file list |
| Up, Down, Page Up, Page Down, Home, End | Scroll the log |
| Ctrl+Q, or Ctrl+C | Quit |

Ctrl+Enter and Ctrl+. reach Orpheo as themselves only in terminals with the kitty keyboard protocol (kitty, WezTerm, foot, Ghostty and others) and in the Windows console. Elsewhere they arrive as a plain Enter and a plain dot, so use Alt+Enter, F5 and Alt+. instead. Orpheo asks before quitting, or before opening another file, when the open file has unsaved changes.

## Tests

```sh
mise run test           # every group below
mise run test:lint      # formatting, layering, and a type-check of every program
mise run test:unit      # the model, the engine seam, the workspace and the charts, headlessly
mise run test:security  # file access stays inside the workspace
mise run test:e2e       # the built executable in a pseudo-terminal (ConPTY on Windows)
```

GitHub Actions runs the setup, the build and every test group on Linux (x86-64 and arm64), macOS (Intel and Apple silicon) and Windows.

## License

MIT. See [LICENSE](LICENSE).
