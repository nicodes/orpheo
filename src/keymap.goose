namespace orpheo;

import loon;

// Every key binding, in one table. A binding applies everywhere, only while typing in the editor (`Editing`), or
// only outside it (`Browsing`), where plain letters and arrows are free. Keys that only mean something in one panel
// (arrows in the file tiles or the log, y and n in a question) are handled where they apply, in update.goose.
//
// Every action is reachable on a terminal with no enhanced keyboard protocol, on every system: Ctrl+Enter and Ctrl+.
// have Alt and function-key fallbacks, and mute and solo are plain M and S outside the editor (Alt+M and Alt+S inside
// it where the terminal reports Alt).
//
// The code editor (Loon's CodeEditor, buffer.goose) gets every key this table does not take while editing: arrows,
// Home/End, Page Up/Down, Shift to select, Ctrl+Left/Right by word, Ctrl+A select all, Ctrl+Z/Ctrl+Y undo and redo,
// Ctrl+C/X/V copy, cut and paste, Ctrl+/ (Ctrl+_ on legacy terminals) to toggle the dialect's comment, Tab and
// Shift+Tab to indent and dedent, and bracketed paste. Where the two meet:
// - Tab and Shift+Tab move the focus only outside the editor; inside it they indent, and Esc leaves the editor.
// - Esc first clears a selection, and leaves the editor only when there is none.
// - Alt+Left/Right stay pattern stepping (Loon reads them as word motion; Ctrl+Left/Right still move by word).
// - Ctrl+C copies the selection when there is one and otherwise asks to quit, as before.
// - Ctrl+F finds in the file (new); Ctrl+S, Ctrl+N, Ctrl+T, Ctrl+Q, Ctrl+J and Ctrl+Enter keep Orpheo's meaning,
//   which Loon's editor leaves unbound.
// Commands bound here to `None` in `Editing` are the editor's own keys, listed so the hint line can name them.

enum Command {
    None, FocusNext, FocusPrevious, Evaluate, EvaluateDocument, Hush, Save, NewFile, Quit, ToggleEngine, Tempo, ZoomIn,
    ZoomOut, LeaveEditor, CycleLayout, NextPattern, PreviousPattern, Mute, Solo, MuteNumber, HidePanel, ShowPanels, Find, ReloadConfig, ArrangeLayout,
    EditConfig,
}

enum KeyContext { Any, Editing, Browsing }

struct Binding {
    command: Command,
    code:    loon_terminal::KeyCode,
    scalar:  i64        = 0,
    number:  i32        = 0,
    control: bool       = false,
    alt:     bool       = false,
    shift:   bool       = false,
    context: KeyContext = KeyContext.Any,
}

// Ctrl+Enter and Ctrl+. are Strudel's own keys. A terminal without the kitty keyboard protocol sends Ctrl+Enter as a
// plain Enter and Ctrl+. as a plain dot, so Alt+Enter and Alt+. do the same everywhere, and F5 evaluates the whole
// document. LIBRARY GAP (Loon): Loon reports Ctrl+Enter from the Windows console as Ctrl+J, and decodes a legacy
// terminal's Ctrl+J (a line feed) as a plain Enter, so Ctrl+J is bound to evaluate as well. Alt+1 to Alt+9 mute the
// pattern of that number (`MuteNumber`; the digit is read from the key).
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
    Binding { command: Command.CycleLayout, code: loon_terminal::KeyCode.Function, number: 3 },
    Binding { command: Command.ArrangeLayout, code: loon_terminal::KeyCode.Function, number: 4 },
    Binding { command: Command.Find, code: loon_terminal::KeyCode.Character, scalar: 'f', control: true },
    Binding { command: Command.EditConfig, code: loon_terminal::KeyCode.Function, number: 6 },
    Binding { command: Command.ReloadConfig, code: loon_terminal::KeyCode.Character, scalar: 'r', control: true },
    Binding { command: Command.FocusNext, code: loon_terminal::KeyCode.Tab, context: KeyContext.Browsing },
    Binding { command: Command.FocusPrevious, code: loon_terminal::KeyCode.Tab, shift: true, context: KeyContext.Browsing },
    Binding { command: Command.ZoomIn, code: loon_terminal::KeyCode.Enter, context: KeyContext.Browsing },
    Binding { command: Command.ZoomOut, code: loon_terminal::KeyCode.Escape, context: KeyContext.Browsing },
    Binding { command: Command.LeaveEditor, code: loon_terminal::KeyCode.Escape, context: KeyContext.Editing },
    Binding { command: Command.PreviousPattern, code: loon_terminal::KeyCode.Left, context: KeyContext.Browsing },
    Binding { command: Command.NextPattern, code: loon_terminal::KeyCode.Right, context: KeyContext.Browsing },
    Binding { command: Command.PreviousPattern, code: loon_terminal::KeyCode.Left, alt: true },
    Binding { command: Command.NextPattern, code: loon_terminal::KeyCode.Right, alt: true },
    Binding { command: Command.Mute, code: loon_terminal::KeyCode.Character, scalar: 'm', context: KeyContext.Browsing },
    Binding { command: Command.Mute, code: loon_terminal::KeyCode.Character, scalar: 'm', alt: true },
    Binding { command: Command.Solo, code: loon_terminal::KeyCode.Character, scalar: 's', context: KeyContext.Browsing },
    Binding { command: Command.Solo, code: loon_terminal::KeyCode.Character, scalar: 's', alt: true },
    Binding { command: Command.HidePanel, code: loon_terminal::KeyCode.Character, scalar: 'h', context: KeyContext.Browsing },
    Binding { command: Command.ShowPanels, code: loon_terminal::KeyCode.Character, scalar: 'u', context: KeyContext.Browsing },
];

// The key hint line. Hints are listed most important first; the line shows those that apply to the level and to
// whether the editor has the keys, in this order, and leaves out whole hints that do not fit. It sits beside the table
// so a rebinding updates both. `levels` is a mask of the levels a hint shows at (registry.goose); `context` whether it
// shows while editing, browsing or both. `Command.None` marks the editor's own keys (code_editor in Loon), which are
// not in the table above because the editor handles them itself.
struct KeyHelp {
    command: Command,
    keys:    const u8[:],
    label:   const u8[:],
    levels:  i64        = 7,
    context: KeyContext = KeyContext.Any,
}

let KEY_HELP = [
    KeyHelp { Command.ZoomIn, "Enter", "open", AT_WORKSPACE, KeyContext.Browsing },
    KeyHelp { Command.ZoomIn, "Enter", "pattern", AT_FILE, KeyContext.Browsing },
    KeyHelp { Command.ZoomIn, "Enter", "edit", AT_PATTERN, KeyContext.Browsing },
    KeyHelp { Command.Evaluate, "C-Enter", "eval", AT_FILE | AT_PATTERN },
    KeyHelp { Command.Hush, "C-.", "hush", AT_FILE | AT_PATTERN },
    KeyHelp { Command.LeaveEditor, "Esc", "leave editor", AT_FILE | AT_PATTERN, KeyContext.Editing },
    KeyHelp { Command.ZoomOut, "Esc", "back", AT_FILE | AT_PATTERN, KeyContext.Browsing },
    KeyHelp { Command.PreviousPattern, "←/→", "pattern", AT_PATTERN, KeyContext.Browsing },
    KeyHelp { Command.Mute, "M", "mute", AT_FILE | AT_PATTERN, KeyContext.Browsing },
    KeyHelp { Command.Solo, "S", "solo", AT_FILE | AT_PATTERN, KeyContext.Browsing },
    KeyHelp { Command.Mute, "A-m", "mute", AT_FILE | AT_PATTERN, KeyContext.Editing },
    KeyHelp { Command.Solo, "A-s", "solo", AT_FILE | AT_PATTERN, KeyContext.Editing },
    KeyHelp { Command.Save, "C-s", "save", AT_FILE | AT_PATTERN },
    KeyHelp { Command.None, "C-z", "undo", AT_FILE | AT_PATTERN, KeyContext.Editing },
    KeyHelp { Command.Find, "C-f", "find", AT_FILE | AT_PATTERN, KeyContext.Editing },
    KeyHelp { Command.None, "C-/", "comment", AT_FILE | AT_PATTERN, KeyContext.Editing },
    KeyHelp { Command.FocusNext, "Tab", "focus", 7, KeyContext.Browsing },
    KeyHelp { Command.CycleLayout, "F3", "layout" },
    KeyHelp { Command.ArrangeLayout, "F4", "arrange" },
    KeyHelp { Command.EvaluateDocument, "F5", "eval all", AT_FILE | AT_PATTERN },
    KeyHelp { Command.ToggleEngine, "F2", "engine", AT_FILE | AT_PATTERN },
    KeyHelp { Command.Tempo, "C-t", "tempo", AT_FILE | AT_PATTERN },
    KeyHelp { Command.HidePanel, "H", "hide panel", AT_PATTERN, KeyContext.Browsing },
    KeyHelp { Command.EditConfig, "F6", "config" },
    KeyHelp { Command.NewFile, "C-n", "new" },
    KeyHelp { Command.Quit, "C-q", "quit" },
];

// True for the commands that act on patterns or an engine: they mean nothing in a configuration file.
fn engine_command(command: Command) -> bool {
    return command == Command.Evaluate || command == Command.EvaluateDocument || command == Command.Hush
           || command == Command.Mute || command == Command.Solo || command == Command.MuteNumber
           || command == Command.ToggleEngine || command == Command.Tempo || command == Command.NextPattern
           || command == Command.PreviousPattern || command == Command.HidePanel || command == Command.ShowPanels
           || command == Command.ArrangeLayout || command == Command.CycleLayout;
}

fn detail_fold(scalar: i64) -> i64 { return if scalar >= 'A' && scalar <= 'Z' { scalar + 32 } else { scalar }; }

// The command a key press runs, or None. `editing` is true while the keys go to the editor.
fn command_for(key: loon_terminal::Key, editing: bool = false) -> Command {
    if key.action == loon_terminal::KeyAction.Release { return Command.None; }
    let m = key.modifiers;
    if key.code == loon_terminal::KeyCode.Character && m.alt && !m.control && key.scalar >= '1' && key.scalar <= '9' {
        return Command.MuteNumber;
    }
    for b in BINDINGS {
        if b.context == KeyContext.Editing && !editing { continue; }
        if b.context == KeyContext.Browsing && editing { continue; }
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
