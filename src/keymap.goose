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
    EditConfig, Help, Edit,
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
    // The line of the configuration that set it; 0 for a built-in binding.
    line: i64 = 0,
}

// Ctrl+Enter and Ctrl+. are Strudel's own keys. A terminal without the kitty keyboard protocol sends Ctrl+Enter as a
// plain Enter and Ctrl+. as a plain dot, so Alt+Enter and Alt+. do the same everywhere, and F5 evaluates the whole
// document. Without an extended keyboard protocol Ctrl+Enter arrives as Ctrl+J (a line feed), so Ctrl+J is bound to
// evaluate as well; F7 plays the pattern and F8 hushes on any terminal, and Windows Terminal, where Alt+Enter is the
// terminal's own, names those in its hints until its reply settles what arrives (`KeyDelivery.function_first`). Alt+1 to Alt+9 mute the
// pattern of that number (`MuteNumber`; the digit is read from the key). Every action that works while typing also has
// a key from the set every terminal delivers (F-keys, Ctrl+letter, Alt+letter): Alt+H hushes where Ctrl+. and Alt+.
// do not arrive (`arrives`), and the hints then name it.
let BINDINGS = [
    Binding { command: Command.Evaluate, code: loon_terminal::KeyCode.Enter, control: true },
    Binding { command: Command.Evaluate, code: loon_terminal::KeyCode.Enter, alt: true },
    Binding { command: Command.Evaluate, code: loon_terminal::KeyCode.Character, scalar: 'j', control: true },
    Binding { command: Command.Evaluate, code: loon_terminal::KeyCode.Function, number: 7 },
    Binding { command: Command.EvaluateDocument, code: loon_terminal::KeyCode.Enter, control: true, shift: true },
    Binding { command: Command.EvaluateDocument, code: loon_terminal::KeyCode.Function, number: 5 },
    Binding { command: Command.Hush, code: loon_terminal::KeyCode.Character, scalar: '.', control: true },
    Binding { command: Command.Hush, code: loon_terminal::KeyCode.Character, scalar: '.', alt: true },
    Binding { command: Command.Hush, code: loon_terminal::KeyCode.Character, scalar: 'h', alt: true },
    Binding { command: Command.Hush, code: loon_terminal::KeyCode.Function, number: 8 },
    Binding { command: Command.Save, code: loon_terminal::KeyCode.Character, scalar: 's', control: true },
    Binding { command: Command.NewFile, code: loon_terminal::KeyCode.Character, scalar: 'n', control: true },
    Binding { command: Command.Quit, code: loon_terminal::KeyCode.Character, scalar: 'q', control: true },
    Binding { command: Command.Tempo, code: loon_terminal::KeyCode.Character, scalar: 't', control: true },
    Binding { command: Command.ToggleEngine, code: loon_terminal::KeyCode.Function, number: 2 },
    Binding { command: Command.CycleLayout, code: loon_terminal::KeyCode.Function, number: 3 },
    Binding { command: Command.ArrangeLayout, code: loon_terminal::KeyCode.Function, number: 4 },
    Binding { command: Command.Find, code: loon_terminal::KeyCode.Character, scalar: 'f', control: true },
    Binding { command: Command.EditConfig, code: loon_terminal::KeyCode.Function, number: 6 },
    Binding { command: Command.Help, code: loon_terminal::KeyCode.Function, number: 1 },
    Binding { command: Command.Help, code: loon_terminal::KeyCode.Character, scalar: 'k', control: true },
    Binding { command: Command.Help, code: loon_terminal::KeyCode.Character, scalar: '?', context: KeyContext.Browsing },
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
    Binding { command: Command.Edit, code: loon_terminal::KeyCode.Character, scalar: 'e', context: KeyContext.Browsing },
    Binding { command: Command.HidePanel, code: loon_terminal::KeyCode.Character, scalar: 'h', context: KeyContext.Browsing },
    Binding { command: Command.ShowPanels, code: loon_terminal::KeyCode.Character, scalar: 'u', context: KeyContext.Browsing },
];

// The key hint line: at most four hints for where you are, in plain words ("Ctrl+Enter play"), then "F1 help", which
// opens every action with its key. The keys are the user's own (`command_key` over the configuration's bindings). The
// table is in order of importance; the line takes the first four that apply to the level and to whether the code has
// the keys (`context`). `levels` is a mask of levels (registry.goose).
struct KeyHelp {
    command: Command,
    label:   const u8[:],
    levels:  i64        = 7,
    context: KeyContext = KeyContext.Any,
}

// In the code (EDIT) the line says how to play, hush, save and leave it; at the controls (CONTROL) how to get back to
// the code, go in and out, and mute.
let KEY_HELP = [
    KeyHelp { Command.ZoomIn, "open", AT_WORKSPACE, KeyContext.Browsing },
    KeyHelp { Command.NewFile, "new file", AT_WORKSPACE },
    KeyHelp { Command.Quit, "quit", AT_WORKSPACE },
    KeyHelp { Command.Evaluate, "play", AT_FILE | AT_PATTERN, KeyContext.Editing },
    KeyHelp { Command.Hush, "hush", AT_FILE | AT_PATTERN, KeyContext.Editing },
    KeyHelp { Command.LeaveEditor, "controls", AT_FILE | AT_PATTERN, KeyContext.Editing },
    KeyHelp { Command.Save, "save", AT_FILE | AT_PATTERN, KeyContext.Editing },
    KeyHelp { Command.Edit, "edit code", AT_FILE | AT_PATTERN, KeyContext.Browsing },
    KeyHelp { Command.ZoomIn, "pattern", AT_FILE, KeyContext.Browsing },
    KeyHelp { Command.PreviousPattern, "pattern", AT_PATTERN, KeyContext.Browsing },
    KeyHelp { Command.Mute, "mute", AT_FILE | AT_PATTERN, KeyContext.Browsing },
    KeyHelp { Command.ZoomOut, "back", AT_FILE | AT_PATTERN, KeyContext.Browsing },
    KeyHelp { Command.Solo, "solo", AT_FILE | AT_PATTERN, KeyContext.Browsing },
    KeyHelp { Command.Evaluate, "play", AT_FILE | AT_PATTERN, KeyContext.Browsing },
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
fn command_for(key: loon_terminal::Key, editing: bool = false) -> Command { return command_in(BINDINGS[..], key, editing); }

// The same with the bindings of a configuration (`config_bindings`).
fn command_in(bindings: const Binding[:], key: loon_terminal::Key, editing: bool = false) -> Command {
    if key.action == loon_terminal::KeyAction.Release { return Command.None; }
    let m = key.modifiers;
    if key.code == loon_terminal::KeyCode.Character && m.alt && !m.control && key.scalar >= '1' && key.scalar <= '9' {
        return Command.MuteNumber;
    }
    for b in bindings {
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

// The actions the configuration's [keys] table can bind, by name. A key bound to an action that applies outside the
// editor (`Browsing`) may be a plain key, which then works only outside it; a key of an action that works everywhere
// (`Any`) needs Ctrl, Alt or a function key, so typing never runs it. Alt+1 to Alt+9 (mute that pattern) and the
// editor's own keys are not configurable.
struct Action { name: const u8[:], command: Command, context: KeyContext, about: const u8[:] }

// In the help list's order: what people need first, then layout and configuration. The words are the hints' words.
let ACTIONS = [
    Action { "evaluate", Command.Evaluate, KeyContext.Any, "Play the pattern at the caret" },
    Action { "evaluate-all", Command.EvaluateDocument, KeyContext.Any, "Play the whole file" },
    Action { "hush", Command.Hush, KeyContext.Any, "Hush: silence everything" },
    Action { "tempo", Command.Tempo, KeyContext.Any, "Set the tempo" },
    Action { "mute", Command.Mute, KeyContext.Browsing, "Mute or unmute this pattern" },
    Action { "solo", Command.Solo, KeyContext.Browsing, "Solo this pattern, or end the solo" },
    Action { "zoom-in", Command.ZoomIn, KeyContext.Browsing, "Open a file, or go into a pattern" },
    Action { "zoom-out", Command.ZoomOut, KeyContext.Browsing, "Go back out" },
    Action { "save", Command.Save, KeyContext.Any, "Save the file" },
    Action { "quit", Command.Quit, KeyContext.Any, "Quit" },
    Action { "new-file", Command.NewFile, KeyContext.Any, "New file" },
    Action { "edit", Command.Edit, KeyContext.Browsing, "Edit the code" },
    Action { "leave-editor", Command.LeaveEditor, KeyContext.Editing, "Leave the code for the controls" },
    Action { "previous-pattern", Command.PreviousPattern, KeyContext.Browsing, "Previous pattern" },
    Action { "next-pattern", Command.NextPattern, KeyContext.Browsing, "Next pattern" },
    Action { "find", Command.Find, KeyContext.Any, "Find in the file" },
    Action { "engine", Command.ToggleEngine, KeyContext.Any, "Start or stop the sound engine" },
    Action { "help", Command.Help, KeyContext.Browsing, "Every action and its key (this list)" },
    Action { "focus-next", Command.FocusNext, KeyContext.Browsing, "Next panel" },
    Action { "focus-previous", Command.FocusPrevious, KeyContext.Browsing, "Previous panel" },
    Action { "next-layout", Command.CycleLayout, KeyContext.Any, "Next layout" },
    Action { "arrange", Command.ArrangeLayout, KeyContext.Any, "Arrange the layout" },
    Action { "hide-panel", Command.HidePanel, KeyContext.Browsing, "Hide this panel for this pattern" },
    Action { "show-panels", Command.ShowPanels, KeyContext.Browsing, "Show this pattern's hidden panels" },
    Action { "reload-config", Command.ReloadConfig, KeyContext.Any, "Read the configuration again" },
    Action { "edit-config", Command.EditConfig, KeyContext.Any, "Edit the configuration (config.toml, then orpheo.toml)" },
];

let MAX_BINDINGS = 96;

// The editor's own keys with Ctrl: a binding of one of them takes it from the editor while typing.
let detail_EDITOR_CTRL = "zycxva/";

fn command_index(command: Command) -> i64 {
    for i in ACTIONS.len { if ACTIONS[i].command == command { return i; } }
    return -1;
}

fn detail_same_word(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len { if detail_lower(a[i]) != detail_lower(b[i]) { return false; } }
    return true;
}

let detail_KEY_NAMES = ["Enter", "Tab", "Esc", "Escape", "Backspace", "Up", "Down", "Left", "Right", "Home", "End",
                        "Insert", "Delete", "PageUp", "PageDown", "Space", "Return", "Del", "Ins", "PgUp", "PgDn"];

fn detail_key_named(name: const u8[:]) -> loon_terminal::KeyCode, i64, bool {
    if detail_same_word(name, "enter") || detail_same_word(name, "return") { return loon_terminal::KeyCode.Enter, 0, true; }
    if detail_same_word(name, "tab") { return loon_terminal::KeyCode.Tab, 0, true; }
    if detail_same_word(name, "esc") || detail_same_word(name, "escape") { return loon_terminal::KeyCode.Escape, 0, true; }
    if detail_same_word(name, "backspace") { return loon_terminal::KeyCode.Backspace, 0, true; }
    if detail_same_word(name, "up") { return loon_terminal::KeyCode.Up, 0, true; }
    if detail_same_word(name, "down") { return loon_terminal::KeyCode.Down, 0, true; }
    if detail_same_word(name, "left") { return loon_terminal::KeyCode.Left, 0, true; }
    if detail_same_word(name, "right") { return loon_terminal::KeyCode.Right, 0, true; }
    if detail_same_word(name, "home") { return loon_terminal::KeyCode.Home, 0, true; }
    if detail_same_word(name, "end") { return loon_terminal::KeyCode.End, 0, true; }
    if detail_same_word(name, "insert") || detail_same_word(name, "ins") { return loon_terminal::KeyCode.Insert, 0, true; }
    if detail_same_word(name, "delete") || detail_same_word(name, "del") { return loon_terminal::KeyCode.Delete, 0, true; }
    if detail_same_word(name, "pageup") || detail_same_word(name, "pgup") { return loon_terminal::KeyCode.PageUp, 0, true; }
    if detail_same_word(name, "pagedown") || detail_same_word(name, "pgdn") { return loon_terminal::KeyCode.PageDown, 0, true; }
    if detail_same_word(name, "space") { return loon_terminal::KeyCode.Character, ' ', true; }
    if name.len == 1 && name[0] > ' ' && name[0] < 0x7f { return loon_terminal::KeyCode.Character, detail_lower(name[0]), true; }
    return loon_terminal::KeyCode.Character, 0, false;
}

// Reads a key name such as "Ctrl+S", "Alt+Enter", "Shift+Tab", "F5", "Ctrl+." or "m": modifiers (Ctrl, Alt, Shift,
// in any case and order) joined by +, then one key: a printable character, a function key F1 to F12, or Enter, Tab,
// Esc, Backspace, Space, Up, Down, Left, Right, Home, End, Insert, Delete, PageUp or PageDown. Empty `problem` when
// it reads; the binding's command and context are the caller's.
fn parse_key(text: const u8[:], out: Binding&) -> const u8[:] {
    out.code = loon_terminal::KeyCode.Character;
    out.scalar = 0;
    out.number = 0;
    out.control = false;
    out.alt = false;
    out.shift = false;
    if text.len == 0 { return "a key name is empty"; }
    // The key is after the last + ("Ctrl++" is Ctrl and +); the modifiers before it, each followed by a +.
    var split = text.len - 1;
    if text[split] != '+' {
        while split > 0 && text[split - 1] != '+' { split -= 1; }
    }
    var at = 0;
    while at < split {
        var end = at;
        while end < split && text[end] != '+' { end += 1; }
        if end >= split { return "a key name is modifiers and a key joined by +, such as Ctrl+S"; }
        let word = text[at..end];
        if detail_same_word(word, "ctrl") || detail_same_word(word, "control") { out.control = true; }
        else if detail_same_word(word, "alt") || detail_same_word(word, "meta") || detail_same_word(word, "option") { out.alt = true; }
        else if detail_same_word(word, "shift") { out.shift = true; }
        else { return "a modifier is Ctrl, Alt or Shift"; }
        at = end + 1;
    }
    let name = text[split..];
    if name.len >= 2 && (name[0] == 'F' || name[0] == 'f') && ascii::is_digit(name[1]) {
        var number = 0;
        for c in name[1..] {
            if !ascii::is_digit(c) { return "a function key is F1 to F12"; }
            number = number * 10 + (c - '0');
        }
        if number < 1 || number > 12 { return "a function key is F1 to F12"; }
        out.code = loon_terminal::KeyCode.Function;
        out.number = number as i32;
        return "";
    }
    let code, scalar, known = detail_key_named(name);
    if !known { return "unknown key name (a key is a character, F1 to F12, or a name such as Enter, Tab, Esc or Left)"; }
    out.code = code;
    out.scalar = scalar;
    if code == loon_terminal::KeyCode.Character && out.shift {
        return "Shift with a character is the character itself: write the character";
    }
    return "";
}

// The key of a binding as the configuration writes it ("Ctrl+Enter").
fn key_name(b: Binding, out: u8[>..]&) {
    if b.control { out.append("Ctrl+"); }
    if b.alt { out.append("Alt+"); }
    if b.shift { out.append("Shift+"); }
    match b.code {
        Character => {
            if b.scalar == ' ' { out.append("Space"); }
            else if b.scalar >= 'a' && b.scalar <= 'z' && (b.control || b.alt) { out.push((b.scalar - 32) as u8); }
            else { out.push(b.scalar as u8); }
        },
        Function => { format(out, "F", b.number); },
        Escape => { out.append("Esc"); }, Enter => { out.append("Enter"); }, Tab => { out.append("Tab"); },
        Backspace => { out.append("Backspace"); }, Up => { out.append("Up"); }, Down => { out.append("Down"); },
        Left => { out.append("Left"); }, Right => { out.append("Right"); }, Home => { out.append("Home"); },
        End => { out.append("End"); }, Insert => { out.append("Insert"); }, Delete => { out.append("Delete"); },
        PageUp => { out.append("PageUp"); }, PageDown => { out.append("PageDown"); },
    }
}

// The form the screen shows ("Ctrl+Enter", "Alt+M", "Shift+Tab", "M", "F5", "←"): plain words, as the
// configuration writes keys, with arrows as arrows.
fn key_hint(b: Binding, out: u8[>..]&) {
    if b.control { out.append("Ctrl+"); }
    if b.alt { out.append("Alt+"); }
    if b.shift { out.append("Shift+"); }
    match b.code {
        Character => {
            if b.scalar == ' ' { out.append("Space"); }
            else if b.scalar >= 'a' && b.scalar <= 'z' { out.push((b.scalar - 32) as u8); }
            else { out.push(b.scalar as u8); }
        },
        Function => { format(out, "F", b.number); },
        Escape => { out.append("Esc"); }, Enter => { out.append("Enter"); }, Tab => { out.append("Tab"); },
        Backspace => { out.append("Backspace"); }, Up => { out.append("↑"); }, Down => { out.append("↓"); },
        Left => { out.append("←"); }, Right => { out.append("→"); }, Home => { out.append("Home"); },
        End => { out.append("End"); }, Insert => { out.append("Insert"); }, Delete => { out.append("Delete"); },
        PageUp => { out.append("PageUp"); }, PageDown => { out.append("PageDown"); },
    }
}

fn detail_same_key(a: Binding, b: Binding) -> bool {
    if a.code != b.code || a.control != b.control || a.alt != b.alt { return false; }
    if a.code == loon_terminal::KeyCode.Character { return a.scalar == b.scalar; }
    if a.shift != b.shift { return false; }
    return a.code != loon_terminal::KeyCode.Function || a.number == b.number;
}

fn detail_overlap(a: KeyContext, b: KeyContext) -> bool { return a == KeyContext.Any || b == KeyContext.Any || a == b; }

// The context a key of `action` gets: a plain key (no Ctrl or Alt, not a function key) of an action outside the
// editor works only outside it; any other key of it works everywhere.
fn detail_key_context(action: Action, b: Binding) -> KeyContext {
    if action.context != KeyContext.Browsing { return action.context; }
    let plain = !b.control && !b.alt && b.code != loon_terminal::KeyCode.Function;
    return if plain { KeyContext.Browsing } else { KeyContext.Any };
}

// Binds `action` to the keys `keys` (already parsed, with their lines) in `bindings`, replacing its keys. A key another
// action has in an overlapping context moves to this one, with a note; a plain key of an action that works
// everywhere is refused. Notes go to `notes` as `file:line: message`, `line` being the setting's.
fn bind_action(bindings: Binding[..MAX_BINDINGS]&, action: Action, keys: const Binding[:], line: i64, notes: u8[>..]&,
               file: const u8[:]) {
    var i = 0;
    while i < bindings.len {
        if bindings[i].command == action.command { remove_at(bindings, i); } else { i += 1; }
    }
    for key in keys {
        var b = key;
        b.command = action.command;
        b.context = detail_key_context(action, b);
        var name: u8[>..] = [];
        key_name(b, name);
        let plain = !b.control && !b.alt && b.code != loon_terminal::KeyCode.Function;
        if (action.context == KeyContext.Any && plain)
           || (action.context == KeyContext.Editing && plain && b.code == loon_terminal::KeyCode.Character) {
            format(notes, file, ":", b.line, ": ", name[..], " cannot be ", action.name, ": it works while typing, ",
                   "so it needs Ctrl, Alt or a function key; it is left out\n");
            continue;
        }
        if b.control && b.code == loon_terminal::KeyCode.Character && find(detail_EDITOR_CTRL, [b.scalar as u8][..]) >= 0 {
            format(notes, file, ":", b.line, ": ", name[..], " is the editor's own key; while typing it is ", action.name, " now\n");
        }
        var k = 0;
        while k < bindings.len {
            let other = bindings[k];
            if !detail_same_key(other, b) || !detail_overlap(other.context, b.context) { k += 1; continue; }
            let was = ACTIONS[command_index(other.command)].name;
            if other.command == action.command {
                format(notes, file, ":", b.line, ": ", name[..], " is given to ", action.name, " twice\n");
            } else if other.line > 0 {
                format(notes, file, ":", b.line, ": ", name[..], " is also ", was, " (line ", other.line, "); it is ",
                       action.name, " now\n");
            } else {
                format(notes, file, ":", b.line, ": ", name[..], " was ", was, " by default; it is ", action.name, " now\n");
            }
            remove_at(bindings, k);
        }
        if bindings.len < MAX_BINDINGS { bindings.push(b); }
    }
    if keys.len == 0 { format(notes, file, ":", line, ": ", action.name, " has no key now\n"); }
}

// The built-in bindings, to start a configuration's from.
fn default_bindings(out: Binding[..MAX_BINDINGS]&) {
    out.clear();
    for b in BINDINGS { out.push(b); }
}

// The short name of the first key of `command` that works in `context` (Any: a key that works everywhere first, else
// any), as the hint line writes it; empty when the command has none.
// Which keys this terminal delivers as themselves (Loon's probe, app/session.goose): Ctrl+Enter apart from Enter
// and Ctrl+J, Ctrl with punctuation at all, and Alt+Enter (Windows Terminal keeps it for full screen). Everything is
// assumed to arrive until the probe says otherwise. F-keys, Ctrl+letter and Alt+letter always arrive.
// What the terminal delivers, for the hints. `function_first`: name an F-key where the command has one (Windows
// Terminal before its reply settles which keys arrive: Ctrl+J for play would be true but reads as a riddle).
struct KeyDelivery { ctrl_enter: bool = true, ctrl_punctuation: bool = true, alt_enter: bool = true, function_first: bool = false }

// True when the terminal delivers this binding's key.
fn arrives(b: Binding, delivery: KeyDelivery) -> bool {
    if b.code == loon_terminal::KeyCode.Enter && b.control && !delivery.ctrl_enter { return false; }
    if b.code == loon_terminal::KeyCode.Enter && b.alt && !b.control && !delivery.alt_enter { return false; }
    let punctuation = b.code == loon_terminal::KeyCode.Character && b.scalar > ' ' && b.scalar < 0x7f
                      && !ascii::is_alnum(b.scalar as u8);
    if punctuation && (b.control || b.alt) && !delivery.ctrl_punctuation { return false; }
    return true;
}

// The key a hint names for `command`: its first binding in `context` that this terminal delivers (an F-key first
// where `function_first`), else its first.
fn command_key(bindings: const Binding[:], command: Command, context: KeyContext = KeyContext.Any,
               delivery: KeyDelivery = KeyDelivery { .. }) -> u8[>..] {
    var out: u8[>..] = [];
    for pass in 6 {
        for b in bindings {
            if b.command != command { continue; }
            if pass < 2 && (!delivery.function_first || b.code != loon_terminal::KeyCode.Function) { continue; }
            if pass < 4 && !arrives(b, delivery) { continue; }
            let wide = pass % 2 == 1;
            let fits = if context == KeyContext.Any { wide || b.context == KeyContext.Any }
                       else { b.context == KeyContext.Any || b.context == context };
            if !fits { continue; }
            key_hint(b, out);
            return out;
        }
    }
    return out;
}

// The keys a hint shows: the command's first key in the hint's context, from the user's bindings; both arrows for
// the previous/next pattern hint ("←/→").
fn hint_keys(bindings: const Binding[:], help: KeyHelp, delivery: KeyDelivery = KeyDelivery { .. }) -> u8[>..] {
    var out = command_key(bindings, help.command, help.context, delivery);
    if help.command == Command.PreviousPattern {
        let other = command_key(bindings, Command.NextPattern, help.context, delivery);
        if out.len > 0 && other.len > 0 { out.push('/'); }
        out.append(other[..]);
    }
    return out;
}
