namespace orpheo;

import loon;
import std;

// What the mouse can act on: the zones the screen registers while it paints (pointer.goose), by target, and the one
// look every control has. A control is a chip: a faint raised ground, brighter under the pointer, inverted while held,
// dim where it does not apply. No frames.

// Zone ids. The argument says which one of several: a file, a pattern, a hint, a row.
let T_PANEL = 1;           // arg: the panel kind's index in PANELS; the ground of every panel
let T_EDITOR = 2;          // the code
let T_CRUMB = 3;           // arg 0 the Workspace, 1 the file
let T_PLAY = 4;
let T_HUSH = 5;
let T_ENGINE = 6;
let T_LAYOUT = 7;          // the layout chip: a click opens the menu, the wheel cycles
let T_MENU = 8;            // the command list
let T_HINT = 9;            // arg: the hint's index in `line_hints`
let T_BADGE = 10;          // EDIT / CONTROL
let T_STATUS = 11;         // the status message
let T_FILE = 12;           // arg: the file's index (launcher row or tile)
let T_NEW_FILE = 13;
let T_FILES = 14;          // the launcher list, for the wheel
let T_PATTERN = 15;        // arg: the pattern's index (a row of the patterns panel)
let T_MUTE = 16;           // arg: the pattern's index
let T_SOLO = 17;
let T_INTO = 18;
let T_PREVIOUS = 19;
let T_NEXT = 20;
let T_TEMPO = 21;
let T_TEMPO_DOWN = 22;
let T_TEMPO_UP = 23;
let T_DIVIDER = 24;        // arg: the split's node in the layout shown, times 64, plus the child before the border
let T_HELP_ROW = 25;       // arg: the row's index among the entries shown
let T_OK = 26;
let T_CANCEL = 27;
let T_BACKDROP = 28;       // everything outside an open list or prompt
let T_LAYOUT_ROW = 29;     // arg: the layout's index at the level
let T_ELEMENT = 30;        // arg: a byte offset in the document (a step, a note, an event's source)
let T_EVENTS = 31;         // the events table, for the wheel
let T_LOG = 32;            // the log panel, for the wheel
let T_DISCARD = 33;        // the unsaved-changes question
let T_ARRANGE_TITLE = 34;  // arg: the layout node; drag onto another to swap
let T_ARRANGE_REMOVE = 35; // arg: the layout node
let T_ARRANGE_SPLIT = 36;  // arg 0 side by side, 1 stacked
let T_PLAY_ROW = 37;       // arg pattern index: play that pattern

fn panel_index(kind: PanelKind) -> i64 {
    for i in PANELS.len { if PANELS[i].kind == kind { return i; } }
    return 0;
}

// Registers a zone, where there is a list to register into (the panels get theirs through `PanelContext.zones`).
fn zone(ctx: PanelContext, id: i64, arg: i64, area: loon::Rect, accepts: i32 = pointer::CLICK) {
    if ctx.zones.len == 0 { return; }
    let zones .= ctx.zones[0];
    pointer::add(zones, id, arg, area, accepts);
}

fn hovered(model: const Model&, id: i64, arg: i64 = 0) -> bool { return pointer::is_hovered(model.pointer, id, arg); }

// The styles of a chip: off (does not apply), held, under the pointer, or at rest.
fn chip_style(model: const Model&, id: i64, arg: i64, enabled: bool = true, lit: bool = false) -> loon::Style {
    let theme = model.theme;
    if !enabled { return loon::Style { fg: color(theme.dim), bg: color(theme.unlit), .. }; }
    if pointer::is_pressed(model.pointer, id, arg) { return loon::Style { fg: color(theme.ground), bg: color(theme.text), .. }; }
    let fg = color(if lit { theme.accent } else { theme.text });
    if hovered(model, id, arg) { return loon::Style { fg: fg, bg: color(theme.selection), .. }; }
    return loon::Style { fg: fg, bg: color(theme.unlit), .. };
}

// The glyphs controls use, and the one-cell ASCII form each takes where the terminal may not show it: the Linux
// console, whose fonts lack most of them (`Model.plain_glyphs`). Under the Windows pseudoconsole all of them show (the
// ConPTY glyph test checks that).
let FANCY_GLYPHS = ["▶", "■", "●", "○", "‹", "›", "×", "−", "↑", "↓", "←", "→"];
let PLAIN_GLYPHS = [">", "#", "*", "o", "<", ">", "x", "-", "^", "v", "<", ">"];

// `text` as this terminal shows it: the same width either way.
fn shown_text(model: const Model&, text: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    if !model.plain_glyphs { out.append(text); return out; }
    var at = 0;
    while at < text.len {
        var swapped = false;
        for g, i in FANCY_GLYPHS {
            if at + g.len <= text.len && text[at..at + g.len] == g {
                out.append(PLAIN_GLYPHS[i]);
                at += g.len;
                swapped = true;
                break;
            }
        }
        if !swapped { out.push(text[at]); at += 1; }
    }
    return out;
}

// A chip with `label` at column `x` of row `y`, padded by a space each side; its zone is registered. Returns its
// width. Nothing is drawn where it would pass `limit` (the column after the last it may use).
fn chip(model: const Model&, frame: loon::Frame&, zones: pointer::Zones&, x: i32, y: i32, label: const u8[:], id: i64,
        arg: i64 = 0, enabled: bool = true, lit: bool = false, accepts: i32 = pointer::CLICK) -> i32 {
    let width = chip_width(label);
    let style = chip_style(model, id, arg, enabled, lit);
    let area = loon::Rect { x, y, width, 1 };
    loon::fill(frame, area, style);
    loon::text(frame, area, x + 1, y, shown_text(model, label)[..], style);
    if enabled { pointer::add(zones, id, arg, area, accepts); }
    return width;
}

fn chip_width(label: const u8[:]) -> i32 { return loon::text_width(label) as i32 + 2; }

// The same chip drawn by a panel, its zone going through the panel's context.
fn panel_chip(model: const Model&, frame: loon::Frame&, ctx: PanelContext, x: i32, y: i32, label: const u8[:], id: i64,
              arg: i64 = 0, enabled: bool = true, lit: bool = false, accepts: i32 = pointer::CLICK) -> i32 {
    if ctx.zones.len == 0 {
        var none = pointer::Zones { .. };
        return chip(model, frame, none, x, y, label, id, arg, enabled, lit, accepts);
    }
    let zones .= ctx.zones[0];
    return chip(model, frame, zones, x, y, label, id, arg, enabled, lit, accepts);
}

// ---- Where an event comes from in the code ----
//
// Engines name an event's pattern by its label line, not the characters that made it, so a click on a step, a note or
// an events row finds the event's word in its pattern's lines: its sound, or its note by name; the n-th event with that
// word in the frame goes to the n-th place the word is written (wrapping), which is right for a mini-notation sequence
// such as "bd sd bd". Packed as line << 20 | column (0-based) for a zone's argument; -1 when the pattern is unknown.

let SPOT_SHIFT = 20;

fn source_spot(line: i64, column: i64) -> i64 { return (line << SPOT_SHIFT) | column; }
fn spot_line(spot: i64) -> i64 { return spot >> SPOT_SHIFT; }
fn spot_column(spot: i64) -> i64 { return spot & ((1 << SPOT_SHIFT) - 1); }

fn detail_word_char(c: u8) -> bool {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '#' || c == '_';
}

// Where whole word `word` (any case) is written for the `nth` time in lines first..last (1-based), wrapping; -1, -1 when
// it is not.
fn detail_find_word(model: const Model&, session: i64, first: i64, last: i64, word: const u8[:], nth: i64) -> i64, i64 {
    if word.len == 0 { return -1, -1; }
    var want = nth;
    var count = 0;
    var first_line:   i64 = -1;
    var first_column: i64 = -1;
    for pass in 2 {
        for line in first..last + 1 {
            let text = session_line(model, session, line - 1);
            var at = 0;
            while at + word.len <= text.len {
                var same = true;
                for k in word.len {
                    var a = text[at + k];
                    var b = word[k];
                    if a >= 'A' && a <= 'Z' { a += 32; }
                    if b >= 'A' && b <= 'Z' { b += 32; }
                    if a != b { same = false; break; }
                }
                let before = at == 0 || !detail_word_char(text[at - 1]);
                let after = at + word.len >= text.len || !detail_word_char(text[at + word.len]);
                if same && before && after {
                    if first_line < 0 { first_line = line - 1; first_column = at; }
                    if pass == 1 && count == want { return line - 1, at; }
                    if pass == 0 { count += 1; }
                }
                at += 1;
            }
        }
        if count == 0 { return -1, -1; }
        want = want % count;
        count = 0;
    }
    return first_line, first_column;
}

// The spot of event `index` of session `session`'s frame.
fn event_spot(model: const Model&, session: i64, index: i64) -> i64 {
    let s = model.sessions[session];
    let events = s.frame.events;
    if index < 0 || index >= events.len { return -1; }
    let e = events[index];
    let owner = owner_pattern(s, e.pattern_line);
    if owner < 0 { return -1; }
    let p = s.patterns[owner];
    var nth = 0;
    for k in index {
        let o = events[k];
        if o.pattern_line == e.pattern_line && o.sound[..] == e.sound[..] && o.has_note == e.has_note
           && (!e.has_note || floor(o.note + 0.5) == floor(e.note + 0.5)) { nth += 1; }
    }
    var name: u8[>..] = [];
    if e.has_note { note_name(name, e.note); }
    var line, column = detail_find_word(model, session, p.span.first_line, p.span.last_line, name[..], nth);
    if line < 0 { line, column = detail_find_word(model, session, p.span.first_line, p.span.last_line, e.sound[..], nth); }
    if line < 0 { return source_spot(p.span.first_line - 1, 0); }
    return source_spot(line, column);
}
