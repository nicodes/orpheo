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

// A chip with `label` at column `x` of row `y`, padded by a space each side; its zone is registered. Returns its
// width. Nothing is drawn where it would pass `limit` (the column after the last it may use).
fn chip(model: const Model&, frame: loon::Frame&, zones: pointer::Zones&, x: i32, y: i32, label: const u8[:], id: i64,
        arg: i64 = 0, enabled: bool = true, lit: bool = false, accepts: i32 = pointer::CLICK) -> i32 {
    let width = chip_width(label);
    let style = chip_style(model, id, arg, enabled, lit);
    let area = loon::Rect { x, y, width, 1 };
    loon::fill(frame, area, style);
    loon::text(frame, area, x + 1, y, label, style);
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
