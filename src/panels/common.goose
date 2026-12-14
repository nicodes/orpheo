namespace orpheo;

import loon;
import math;
import std;

// What every panel is given besides the model: which leaf it is, whether it has the focus, and whose data it shows.
struct PanelContext {
    panel:   PanelKind = PanelKind.Editor,
    option:  u8[..16]  = [],
    focused: bool      = false,
    // The session the panel shows (-1 for none), and at the Pattern level the focused pattern and the label line its
    // events are named by (0 for every pattern).
    session:      i64 = -1,
    pattern:      i64 = -1,
    pattern_line: i32 = 0,
    // This panel says what to press when the file has not played yet; the others shown stay empty (one cue a screen).
    cue: bool = false,
    // Where the panel registers what the mouse can act on (controls.goose); empty when nothing listens.
    zones: pointer::Zones&[..1] = [],
}

fn put(frame: loon::Frame&, body: loon::Rect, row: i64, text: const u8[:], style: loon::Style, column: i64 = 0) {
    if row < 0 || row >= body.height { return; }
    loon::text(frame, body, body.x + column as i32, body.y + row as i32, text, style);
}

fn fixed_text(value: f64, decimals: i64) -> u8[>..] {
    var out: u8[>..] = [];
    format_flt(out, value, decimals);
    return out;
}

// A message in the middle of a panel, for when it has nothing to draw.
fn panel_note(frame: loon::Frame&, body: loon::Rect, theme: const Theme&, text: const u8[:]) {
    // Cut with an ellipsis where the panel is narrower than the note.
    let fitted = fit_text(text, body.width);
    let width = loon::text_width(fitted[..]);
    put(frame, body, body.height / 2, fitted[..], style_dim(theme), max(0, (body.width - width) / 2));
}

// `text` in `body` from row `row` and column `column`, broken between words to the body's width.
fn put_wrapped(frame: loon::Frame&, body: loon::Rect, row: i64, text: const u8[:], style: loon::Style, column: i64 = 0) {
    if row >= body.height || column >= body.width { return; }
    let area = loon::Rect { body.x + column as i32, body.y + row as i32, body.width - column as i32, body.height - row as i32 };
    loon::paragraph(frame, area, text, loon::Paragraph { style: style, wrap: loon::Wrap.WordTrim, .. });
}

// `text` cut to `width` cells, ending in "…" when it was cut, at a character boundary.
// WORKAROUND (Loon): Loon's text and paragraph clip at the area's edge with no ellipsis, so a cut line looks whole;
// Orpheo cuts it itself.
fn fit_text(text: const u8[:], width: i64) -> u8[>..] {
    var out: u8[>..] = [];
    if width <= 0 { return out; }
    if loon::text_width(text) <= width {
        out.append(text);
        return out;
    }
    var end = 0;
    var next = 0;
    while next < text.len {
        next += 1;
        while next < text.len && (text[next] & 0xc0) == 0x80 { next += 1; }
        if loon::text_width(text[..next]) > width - 1 { break; }
        end = next;
    }
    out.append(text[..end]);
    // No space before the ellipsis.
    while out.len > 0 && out[out.len - 1] == ' ' { out.resize(out.len - 1); }
    out.append("…");
    return out;
}

// The session a panel shows: the selected file's at the Workspace level, the current one otherwise.
fn panel_session(model: const Model&) -> i64 {
    if model.level == Level.Workspace {
        if model.selected < 0 || model.selected >= model.files.len { return -1; }
        return session_index(model, model.files[model.selected].name[..]);
    }
    return model.current;
}

// True when the panel's session has a telemetry frame worth drawing.
fn panel_live(model: const Model&, ctx: PanelContext) -> bool {
    if ctx.session < 0 { return false; }
    let s = model.sessions[ctx.session];
    return s.status == EngineStatus.Running && s.frames > 0;
}

// True for a session nothing was ever played from: no pattern of it was evaluated and it is not playing.
fn never_played(s: const Session&) -> bool {
    if s.frame.running { return false; }
    for p in s.patterns { if p.eval_line > 0 { return false; } }
    return true;
}

// A cue in the middle of a panel saying which key brings it to life ("Ctrl+Enter plays this file"): the key in the
// accent, the words dim; cut to what fits.
fn panel_cue(frame: loon::Frame&, body: loon::Rect, theme: const Theme&, key: const u8[:], words: const u8[:],
             last: const u8[:] = "") {
    let tail = if last.len > 0 { 1 + loon::text_width(last) } else { 0 };
    let whole = loon::text_width(key) + 1 + loon::text_width(words) + tail;
    if whole > body.width {
        panel_note(frame, body, theme, key);
        return;
    }
    let x = max(0, (body.width - whole) / 2);
    let row = body.height / 2;
    put(frame, body, row, key, style_accent(theme), x);
    put(frame, body, row, words, style_dim(theme), x + loon::text_width(key) + 1);
    if last.len > 0 { put(frame, body, row, last, style_accent(theme), x + loon::text_width(key) + 1 + loon::text_width(words) + 1); }
}

// Draws the reason a panel has no data, and returns true when it has some. A file nothing was played from yet says
// how to play it, where its visuals will be.
fn panel_has_data(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) -> bool {
    if ctx.session < 0 { panel_note(frame, body, model.theme, "no file open"); return false; }
    let s = model.sessions[ctx.session];
    if s.part >= 0 { panel_note(frame, body, model.theme, "a configuration file makes no sound"); return false; }
    if s.status == EngineStatus.Starting { panel_note(frame, body, model.theme, "starting the engine…"); return false; }
    if s.status != EngineStatus.Running {
        let key = key_of(model, Command.ToggleEngine);
        if ctx.cue { panel_cue(frame, body, model.theme, key[..], "starts the engine"); }
        return false;
    }
    if never_played(s) {
        let key = key_of(model, Command.EvaluateDocument);
        if ctx.cue { panel_cue(frame, body, model.theme, shown_text(model, "Click ▶ Play,")[..], "or press", key[..]); }
        return false;
    }
    if s.frames == 0 { panel_note(frame, body, model.theme, "listening…"); return false; }
    return true;
}

// Whose sound a sound panel (spectrum, scope, level, loudness) shows: the whole mix, or at the Pattern level, when the
// engine taps each pattern, the focused pattern on its own.
fn panel_pattern_sound(model: const Model&, ctx: PanelContext) -> bool {
    if model.level != Level.Pattern || ctx.session < 0 || ctx.pattern < 0 { return false; }
    return model.sessions[ctx.session].caps.telemetry.pattern_audio;
}

// The title words saying whose sound a sound panel shows, at the Pattern level: "pattern bass" or "whole mix".
fn panel_sound_title(model: const Model&, out: u8[>..]&) {
    if model.level != Level.Pattern { return; }
    let p = focused_pattern(model);
    if p >= 0 && model.sessions[model.current].caps.telemetry.pattern_audio {
        format(out, " · pattern ", model.sessions[model.current].patterns[p].display[..]);
    } else {
        out.append(" · whole mix");
    }
}

// For a panel showing the focused pattern's own sound: false, with a note saying why, when the pattern has none to
// show (muted, silenced by another pattern's solo, not evaluated yet). Call after `panel_has_data`.
fn panel_pattern_audible(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) -> bool {
    let s = model.sessions[ctx.session];
    let p = s.patterns[ctx.pattern];
    if p.span.muted { panel_note(frame, body, model.theme, "muted: no sound of its own"); return false; }
    for other in s.patterns {
        if other.soloed && other.id != p.id {
            var why: u8[>..] = [];
            format(why, "silent while ", other.display[..], " is soloed");
            panel_note(frame, body, model.theme, why[..]);
            return false;
        }
    }
    if p.eval_line <= 0 { panel_note(frame, body, model.theme, "not evaluated yet"); return false; }
    if !s.tap_found && s.frame.running { panel_note(frame, body, model.theme, "no sound from this pattern now"); return false; }
    return true;
}

// True when an event belongs to what the panel shows.
fn panel_event(ctx: PanelContext, event: const TelemetryEvent&) -> bool {
    return ctx.pattern_line == 0 || event.pattern_line == ctx.pattern_line;
}

// The pattern (index) that owns events named by `pattern_line`, or -1.
fn owner_pattern(session: const Session&, pattern_line: i32) -> i64 {
    if pattern_line <= 0 { return -1; }
    for i in session.patterns.len { if session.patterns[i].eval_line == pattern_line { return i; } }
    return -1;
}

// A pattern's colour: six points of the signal scale, or in 16 colours (where those points fall on only three
// palette entries) six warm palette entries that stay apart: yellow, red, magenta and their normal forms.
fn pattern_color(theme: const Theme&, index: i64) -> loon::Color {
    let at = ((index % 6) + 6) % 6;
    if theme.profile == loon::ColorProfile.Ansi16 {
        let entries: u8[6] = [11, 9, 13, 3, 1, 5];
        return loon::Color.Indexed { entries[at] };
    }
    let stops = [0.95, 0.6, 0.8, 0.45, 1.0, 0.7];
    return signal_color(theme, stops[at]);
}

// The name of what an event plays: its note, else its sound.
fn event_label(out: u8[>..]&, event: const TelemetryEvent&) {
    if event.has_note { note_name(out, event.note); } else { out.append(event.sound[..]); }
}

fn param_value(event: const TelemetryEvent&, param: Param) -> f64, bool {
    for p in event.params { if p.param == param { return p.value, true; } }
    return 0.0, false;
}

// Appends spaces to `out` for a column `width` wide that already holds `used` bytes.
fn pad_with(out: u8[>..]&, used: i64, width: i64) { for i in max(0, width - used) { out.push(' '); } }
