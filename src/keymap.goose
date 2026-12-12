namespace orpheo;

import loon;

// Every global key binding, in one table. Keys that only mean something in one place (arrows in the file list, y
// and n in a question) are handled where they apply, in update.goose.

enum Command { None, FocusNext, FocusPrevious, Evaluate, EvaluateDocument, Hush, Save, NewFile, Quit, ToggleEngine, Tempo }

struct Binding {
    command: Command,
    code:    loon_terminal::KeyCode,
    scalar:  i64  = 0,
    number:  i32  = 0,
    control: bool = false,
    alt:     bool = false,
    shift:   bool = false,
}

// Ctrl+Enter and Ctrl+. are Strudel's own keys. A terminal without the kitty keyboard protocol sends Ctrl+Enter as a
// plain Enter and Ctrl+. as a plain dot, so Alt+Enter and Alt+. do the same everywhere, and F5 evaluates the whole
// document. LIBRARY GAP (Loon): Loon reports Ctrl+Enter from the Windows console as Ctrl+J, and decodes a legacy
// terminal's Ctrl+J (a line feed) as a plain Enter, so Ctrl+J is bound to evaluate as well.
let BINDINGS = [
    Binding { command: Command.Evaluate, code: loon_terminal::KeyCode.Enter, control: true },
    Binding { command: Command.Evaluate, code: loon_terminal::KeyCode.Enter, alt: true },
    Binding { command: Command.Evaluate, code: loon_terminal::KeyCode.Character, scalar: 'j', control: true },
    Binding { command: Command.EvaluateDocument, code: loon_terminal::KeyCode.Enter, control: true, shift: true },
    Binding { command: Command.EvaluateDocument, code: loon_terminal::KeyCode.Function, number: 5 },
    Binding { command: Command.Hush, code: loon_terminal::KeyCode.Character, scalar: '.', control: true },
    Binding { command: Command.Hush, code: loon_terminal::KeyCode.Character, scalar: '.', alt: true },
    Binding { command: Command.Save, code: loon_terminal::KeyCode.Character, scalar: 's', control: true },
    Binding { command: Command.NewFile, code: loon_terminal::KeyCode.Character, scalar: 'n', control: true },
    Binding { command: Command.Quit, code: loon_terminal::KeyCode.Character, scalar: 'q', control: true },
    Binding { command: Command.Tempo, code: loon_terminal::KeyCode.Character, scalar: 't', control: true },
    Binding { command: Command.ToggleEngine, code: loon_terminal::KeyCode.Function, number: 2 },
    Binding { command: Command.FocusNext, code: loon_terminal::KeyCode.Tab },
    Binding { command: Command.FocusPrevious, code: loon_terminal::KeyCode.Tab, shift: true },
];

// The key help line, most important first, since a narrow terminal cuts it short. It sits beside the table so a
// rebinding updates both.
struct KeyHelp { command: Command, keys: const u8[:], label: const u8[:] }

let KEY_HELP = [
    KeyHelp { Command.Quit, "C-q", "quit" },
    KeyHelp { Command.Evaluate, "C-Enter", "eval" },
    KeyHelp { Command.Hush, "C-.", "hush" },
    KeyHelp { Command.Save, "C-s", "save" },
    KeyHelp { Command.NewFile, "C-n", "new" },
    KeyHelp { Command.FocusNext, "Tab", "focus" },
    KeyHelp { Command.EvaluateDocument, "F5", "eval all" },
    KeyHelp { Command.ToggleEngine, "F2", "engine" },
    KeyHelp { Command.Tempo, "C-t", "tempo" },
];

fn detail_fold(scalar: i64) -> i64 { return if scalar >= 'A' && scalar <= 'Z' { scalar + 32 } else { scalar }; }

// The command a key press runs, or None.
fn command_for(key: loon_terminal::Key) -> Command {
    if key.action == loon_terminal::KeyAction.Release { return Command.None; }
    let m = key.modifiers;
    for b in BINDINGS {
        if b.code != key.code || b.control != m.control || b.alt != m.alt || m.super_key { continue; }
        if key.code == loon_terminal::KeyCode.Character {
            // A character's case already says whether Shift was down.
            if detail_fold(key.scalar) != b.scalar { continue; }
        } else {
            if b.shift != m.shift { continue; }
            if key.code == loon_terminal::KeyCode.Function && key.number != b.number { continue; }
        }
        return b.command;
    }
    return Command.None;
}
