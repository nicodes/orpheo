namespace orpheo;

import loon;
import std;

// The screen. It reads the model and never changes it. The breadcrumb and status line is at the top, the key hints
// (or the open question) at the bottom, and between them the level's layout, solved for the terminal's size, with
// each panel drawn by `draw_panel`. Panels live in src/panels/, one file each.

let MIN_WIDTH = 40;
let MIN_HEIGHT = 10;

// The one dispatch from a panel kind to its drawing.
fn draw_panel(kind: PanelKind, model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    match kind {
        Editor => { panel_editor(model, frame, body, ctx); },
        Log => { panel_log(model, frame, body, ctx); },
        FileTiles => { panel_file_tiles(model, frame, body, ctx); },
        PatternStrips => { panel_pattern_strips(model, frame, body, ctx); },
        Tempo => { panel_tempo(model, frame, body, ctx); },
        BeatBar => { panel_beat_bar(model, frame, body, ctx); },
        Spectrum => { panel_spectrum(model, frame, body, ctx); },
        MirroredSpectrum => { panel_mirrored_spectrum(model, frame, body, ctx); },
        Spectrogram => { panel_spectrogram(model, frame, body, ctx); },
        Scope => { panel_scope(model, frame, body, ctx); },
        Waveform => { panel_waveform(model, frame, body, ctx); },
        StereoField => { panel_stereo_field(model, frame, body, ctx); },
        LevelMeters => { panel_level_meters(model, frame, body, ctx); },
        LoudnessHistory => { panel_loudness_history(model, frame, body, ctx); },
        PianoRoll => { panel_piano_roll(model, frame, body, ctx); },
        StepGrid => { panel_step_grid(model, frame, body, ctx); },
        StructureStrip => { panel_structure_strip(model, frame, body, ctx); },
        ParameterCurve => { panel_parameter_curve(model, frame, body, ctx); },
        EventsTable => { panel_events_table(model, frame, body, ctx); },
        CycleRadar => { panel_cycle_radar(model, frame, body, ctx); },
        EngineHealth => { panel_engine_health(model, frame, body, ctx); },
    }
}

fn detail_title(model: const Model&, placed: Placed, out: u8[>..]&) {
    let info = panel_info(placed.panel);
    match placed.panel {
        Editor => {
            out.append(info.title);
            if has_open_file(model) {
                format(out, ": ", open_name(model));
                let p = focused_pattern(model);
                if model.level == Level.Pattern && p >= 0 {
                    format(out, " › ", model.sessions[model.current].patterns[p].display[..]);
                }
            }
        },
        EventsTable => {
            out.append(info.title);
            events_title(model, panel_session(model), placed.rect.height as i64 - 2, out);
        },
        ParameterCurve => { format(out, info.title, " ", if placed.option.len > 0 { placed.option[..] } else { "" }); },
        Log => {
            out.append(info.title);
            if placed.option[..] == "all" || model.level == Level.Workspace { out.append(" · every file"); }
        },
        Spectrum, Scope, LevelMeters, LoudnessHistory => {
            out.append(info.title);
            panel_sound_title(model, out);
        },
        PatternStrips => { format(out, info.title, " · ", pattern_strips_caption()); },
        _ => { out.append(info.title); },
    }
}

// ---- The top line ----
//
// At the left, where you are: "Workspace › listen.strudel › bass", the current level bright and the others dim, then
// the keys that go in and out (while the keys are not in the code) and, at the Pattern level, which pattern of how many
// and its mute or solo. In the layout mode, ARRANGING and the layout's name. At the right, in words, what the sound is
// doing: "● playing · 120 bpm", "silent", "stopped". The layout's name shows only in the layout mode.

// Where the parts of the breadcrumb are, for drawing and for clicks: each part's first column and the column after
// it, -1 when the part is not there.
let detail_MODIFIED = " (modified)";

struct Crumbs {
    workspace: i32 = -1, workspace_end: i32 = -1,
    file:      i32 = -1, file_end: i32 = -1,
    pattern:   i32 = -1, pattern_end: i32 = -1,
    end:       i32 = 0,
}

fn crumbs(model: const Model&, x0: i32 = 1) -> Crumbs {
    var c = Crumbs { .. };
    var x = x0;
    c.workspace = x;
    x += loon::text_width("Workspace") as i32;
    c.workspace_end = x;
    if model.level != Level.Workspace && has_open_file(model) {
        let s = model.sessions[model.current];
        x += 3;
        c.file = x;
        x += loon::text_width(s.name[..]) as i32;
        c.file_end = x;
        if s.dirty { x += loon::text_width(detail_MODIFIED) as i32; }
        let p = focused_pattern(model);
        if model.level == Level.Pattern && p >= 0 {
            x += 3;
            c.pattern = x;
            x += loon::text_width(s.patterns[p].display[..]) as i32;
            c.pattern_end = x;
        }
    }
    c.end = x;
    return c;
}

// What the sound is doing, in words, longest first: the forms the top line chooses from.
fn detail_sound_state(model: const Model&, long: u8[>..]&, short: u8[>..]&) -> bool {
    if model.level == Level.Workspace {
        var playing = 0;
        for s in model.sessions { if s.status == EngineStatus.Running && s.frame.running { playing += 1; } }
        if model.sessions.len == 0 { return false; }
        if playing == 0 { long.append("nothing playing"); short.append("silent"); return false; }
        format(long, "● ", playing, " playing");
        format(short, "● ", playing);
        return true;
    }
    if !has_open_file(model) { return false; }
    let s = model.sessions[model.current];
    if s.part >= 0 { long.append("configuration file"); short.append("config"); return false; }
    let cps = session_cps(s);
    var tempo: u8[>..] = [];
    if cps > 0.0 { format(tempo, " · ", bpm_text(cps * 240.0)[..], " bpm"); }
    match s.status {
        Running => {
            if s.frame.running {
                format(long, "● playing", tempo[..]);
                short.append("● playing");
                return true;
            }
            long.append("○ silent");
            short.append("○ silent");
        },
        Starting => { long.append("starting the engine…"); short.append("starting"); },
        Failed => { long.append("the engine failed · see the log"); short.append("failed"); },
        Stopped => {
            long.append("stopped");
            short.append("stopped");
        },
    }
    return false;
}

fn detail_top_line(model: const Model&, frame: loon::Frame&, area: loon::Rect, zones: pointer::Zones&) {
    let theme = model.theme;
    loon::fill(frame, area, style_text(theme));
    let c = crumbs(model, area.x + 1);
    let level = model.level;
    fn at(x: i32, text: const u8[:], style: loon::Style) { loon::text(frame, area, x, area.y, shown_text(model, text)[..], style); }
    let bright = style_accent(theme);
    // Each part of the breadcrumb above the current level is a button back to it.
    fn crumb(x: i32, end: i32, text: const u8[:], arg: i64, current: bool) {
        var style = if current { bright } else { style_dim(theme) };
        if !current {
            pointer::add(zones, T_CRUMB, arg, loon::Rect { x, area.y, end - x, 1 });
            if hovered(model, T_CRUMB, arg) { style = loon::Style { fg: color(theme.text), bg: color(theme.selection), .. }; }
        }
        at(x, text, style);
    }
    crumb(c.workspace, c.workspace_end, "Workspace", 0, level == Level.Workspace);
    if c.file >= 0 {
        let s = model.sessions[model.current];
        at(c.workspace_end, " › ", style_dim(theme));
        crumb(c.file, c.file_end, s.name[..], 1, level == Level.File);
        if s.dirty { at(c.file_end, detail_MODIFIED, style_dim(theme)); }
        if c.pattern >= 0 {
            at(c.pattern - 3, " › ", style_dim(theme));
            at(c.pattern, s.patterns[focused_pattern(model)].display[..], bright);
        }
    }
    var x = c.end + 2;
    // At the right, the controls, laid out from the right edge: the command list, the layout, the engine, hush, play.
    // Where they do not all fit, the layout chip goes first, then the engine's long words.
    let right_edge = area.x + area.width - 1;
    let file = has_open_file(model) && level != Level.Workspace && model.sessions[model.current].part < 0;
    var long:  u8[>..] = [];
    var short: u8[>..] = [];
    let playing = detail_sound_state(model, long, short);
    let layout_name = view_layout(model).name;
    var play_label: u8[..16] = [];
    play_label.append(if file && model.sessions[model.current].frame.running { "▶ Update" } else { "▶ Play" });
    // In the layout mode the line is about the layout: no transport.
    var show_play = file && !model.arranging;
    var show_hush = (file || model.sessions.len > 0) && !model.arranging;
    // The layout mode keeps room for its word after the breadcrumb.
    var reserve: i32 = if model.arranging { loon::text_width("ARRANGING") as i32 + 2 } else { 0 };
    // At the Pattern level, which pattern of how many keeps its room too.
    if level == Level.Pattern && !model.arranging && has_open_file(model) && area.width >= 80 { reserve = loon::text_width("pattern 99 of 99") as i32 + 2; }
    let room = right_edge - c.end - 1 - reserve;
    var state: u8[>..] = copy(long);
    var show_layout = !model.arranging;
    // Where they do not all fit beside the breadcrumb: the layout goes first, then the engine's long words, hush and play (the
    // hints name their keys), then the engine; the command list stays.
    fn needed(play: bool, hush: bool, words: const u8[:], layout: bool) -> i32 {
        var n = chip_width("Menu");
        if play { n += chip_width(play_label[..]) + 1; }
        if hush { n += chip_width("■ Hush") + 1; }
        if words.len > 0 { n += chip_width(words) + 1; }
        if layout { n += chip_width(layout_name[..]) + 1; }
        return n;
    }
    if needed(show_play, show_hush, state[..], show_layout) > room { show_layout = false; }
    if needed(show_play, show_hush, state[..], show_layout) > room { state = copy(short); }
    if needed(show_play, show_hush, state[..], show_layout) > room { show_hush = false; }
    if needed(show_play, show_hush, state[..], show_layout) > room { show_play = false; }
    if needed(show_play, show_hush, state[..], show_layout) > room { state.clear(); }
    var cx = right_edge + 1 - chip_width("Menu");
    chip(model, frame, zones, cx, area.y, "Menu", T_MENU);
    if show_layout {
        cx -= chip_width(layout_name[..]) + 1;
        chip(model, frame, zones, cx, area.y, layout_name[..], T_LAYOUT, 0, true, false, pointer::CLICK | pointer::WHEEL);
    }
    if state.len > 0 {
        cx -= chip_width(state[..]) + 1;
        if file { chip(model, frame, zones, cx, area.y, state[..], T_ENGINE, 0, true, playing); }
        else { at(cx + 1, state[..], if playing { bright } else { style_dim(theme) }); }
    }
    if show_hush {
        cx -= chip_width("■ Hush") + 1;
        chip(model, frame, zones, cx, area.y, "■ Hush", T_HUSH);
    }
    if show_play {
        cx -= chip_width(play_label[..]) + 1;
        chip(model, frame, zones, cx, area.y, play_label[..], T_PLAY, 0, true, true);
    }
    // After the breadcrumb, in the room left: the mode, or where you are among the patterns (with chips to step), and
    // the keys in and out.
    let limit = cx - 2;
    var after: u8[>..] = [];
    var after_style = style_dim(theme);
    if model.arranging {
        format(after, "ARRANGING ", view_layout(model).name[..], if model.arrange_changed { " (changed, not saved)" } else { "" });
        after_style = bright;
    } else {
        let p = focused_pattern(model);
        if level == Level.Pattern && p >= 0 {
            let s = model.sessions[model.current];
            var where: u8[>..] = [];
            format(where, "pattern ", p + 1, " of ", s.patterns.len);
            if s.patterns[p].soloed { where.append(" · solo"); }
            if s.patterns[p].span.muted { where.append(" · muted"); }
            let need = chip_width("‹") + 1 + loon::text_width(where[..]) as i32 + 1 + chip_width("›");
            if x + need <= limit {
                x += chip(model, frame, zones, x, area.y, "‹", T_PREVIOUS, 0, s.patterns.len > 1) + 1;
                at(x, where[..], style_dim(theme));
                x += loon::text_width(where[..]) as i32 + 1;
                x += chip(model, frame, zones, x, area.y, "›", T_NEXT, 0, s.patterns.len > 1) + 2;
            } else {
                after.append(where[..]);
            }
        }
        if !editing(model) && model.dialog == Dialog.None && level == Level.Pattern {
            let out = key_of(model, Command.ZoomOut, KeyContext.Browsing);
            if after.len > 0 { after.append("   "); }
            // At the Workspace level the selected row and the hints already say what Enter does.
            // The File level's breadcrumb and pattern rows already zoom out and in; the Pattern level says how back.
            if level == Level.Pattern { format(after, out[..], " ‹"); }
        }
    }
    if after.len > 0 && limit - x > 3 {
        let fitted = fit_text(after[..], limit - x);
        at(x, fitted[..], after_style);
    }
}

// ---- The bottom line ----
//
// At the left the newest log line, as one quiet status line (errors red, warnings orange); at the right at most four
// key hints for where you are, then "F1 help". Hints are clickable.

struct Hint { keys: u8[..32] = [], label: u8[..48] = [], greyed: bool = false, command: Command = Command.None }

let MAX_HINTS = 40;
let MAX_LINE_HINTS = 5;

fn detail_hint(out: Hint[..MAX_HINTS]&, keys: const u8[:], label: const u8[:], greyed: bool = false, command: Command = Command.None) {
    if out.len >= MAX_HINTS || keys.len == 0 { return; }
    var h = Hint { greyed: greyed, command: command, .. };
    h.keys.append(keys[..min(keys.len, 32)]);
    h.label.append(label[..min(label.len, 48)]);
    out.push(h);
}

fn detail_hint_width(h: const Hint&) -> i64 { return loon::text_width(h.keys[..]) + 1 + loon::text_width(h.label[..]); }

// The hints of the bottom line for where you are: up to four from `KEY_HELP`, then help.
fn line_hints(model: const Model&, out: Hint[..MAX_HINTS]&) {
    out.clear();
    let typing = editing(model);
    let bit = level_bit(model.level);
    let config = editing_config(model) && model.level != Level.Workspace;
    let keys = config_bindings(model.config);
    // The launcher: moving through the list comes first.
    if model.level == Level.Workspace && model.sessions.len == 0 && model.files.len > 1 { detail_hint(out, "↑↓", "choose"); }
    for help in KEY_HELP {
        if out.len >= MAX_LINE_HINTS - 1 { break; }
        if (help.levels & bit) == 0 { continue; }
        if config && (engine_command(help.command) || help.command == Command.ZoomIn) { continue; }
        if help.context == KeyContext.Editing && !typing { continue; }
        if help.context == KeyContext.Browsing && typing { continue; }
        if model.level == Level.Workspace && help.command == Command.ZoomIn && model.files.len == 0 { continue; }
        let text = hint_keys(keys, help, model.keys);
        var label = help.label;
        if config && help.command == Command.Save { label = "save and apply"; }
        if help.command == Command.ZoomOut { label = if model.level == Level.Pattern { "file" } else { "workspace" }; }
        detail_hint(out, text[..], label, false, help.command);
    }
    let help_key = key_of(model, Command.Help);
    detail_hint(out, help_key[..], "help", false, Command.Help);
}

// Where each hint of `hints` starts on a line `width` wide, right-aligned with two columns between; hints that do not
// The columns the status text keeps on the left of the bottom line: half the line for four seconds after a new
// message, so it can be read; then enough for the mode and a short message, so an 80-column line names play, hush,
// how to leave the code and help.
let FRESH_MESSAGE_NS: i64 = 4000000000;

// When the newest line the bottom line can show (not a debug line) was added, or -1.
fn newest_message_when(model: const Model&) -> i64 {
    var k = model.log.len - 1;
    while k >= 0 && (model.log[k].level == LogLevel.Debug || (model.log[k].instruction && !model.arranging)) { k -= 1; }
    return if k >= 0 { model.log[k].when } else { -1 };
}

fn hint_room(model: const Model&, width: i32) -> i32 {
    let when = newest_message_when(model);
    let fresh = when >= 0 && model.now - when < FRESH_MESSAGE_NS;
    return if fresh { min(48, width / 2) } else { min(48, width / 3) };
}

// fit before `min_left` are left out from the end, keeping the last (help). -1 for a hint left out.
fn hint_columns(hints: const Hint[:], x0: i32, width: i32, min_left: i32, out: i32[..MAX_HINTS]&) {
    out.clear();
    for h in hints { out.push(-1); }
    if hints.len == 0 { return; }
    let last = hints.len - 1;
    // How many of the hints before help fit.
    var keep = last;
    var total: i64 = 0;
    loop {
        total = detail_hint_width(hints[last]);
        for j in keep { total += detail_hint_width(hints[j]) + 2; }
        if x0 + width - 1 - total >= x0 + min_left || keep <= 1 { break; }
        keep -= 1;
    }
    var at: i64 = x0 + width - 1 - total;
    for j in keep {
        out[j] = at as i32;
        at += detail_hint_width(hints[j]) + 2;
    }
    out[last] = at as i32;
}

// A hint is a button too: on a raised ground, brighter under the pointer, inverted while held (`id` -1: not a button).
fn detail_draw_hint(model: const Model&, frame: loon::Frame&, area: loon::Rect, h: const Hint&, at: i64, id: i64 = -1, arg: i64 = 0) {
    let theme = model.theme;
    var key_style = if h.greyed { style_dim(theme) } else { style_accent(theme) };
    var label_style = style_dim(theme);
    if id >= 0 {
        let ground = chip_style(model, id, arg);
        key_style.bg = ground.bg;
        label_style.bg = ground.bg;
        if pointer::is_pressed(model.pointer, id, arg) { key_style.fg = ground.fg; label_style.fg = ground.fg; }
        else if hovered(model, id, arg) { label_style.fg = color(theme.text); }
        loon::fill(frame, loon::Rect { at as i32, area.y, detail_hint_width(h) as i32, 1 }, label_style);
    }
    loon::text(frame, area, at as i32, area.y, shown_text(model, h.keys[..])[..], key_style);
    loon::text(frame, area, (at + loon::text_width(h.keys[..]) + 1) as i32, area.y, h.label[..], label_style);
}

fn detail_status_line(model: const Model&, frame: loon::Frame&, area: loon::Rect, zones: pointer::Zones&) {
    let theme = model.theme;
    var hints: Hint[..MAX_HINTS] = [];
    line_hints(model, hints);
    var columns: i32[..MAX_HINTS] = [];
    hint_columns(hints[..], area.x, area.width, hint_room(model, area.width), columns);
    var first: i32 = area.x + area.width;
    for i in hints.len {
        if columns[i] < 0 { continue; }
        pointer::add(zones, T_HINT, i, loon::Rect { columns[i], area.y, detail_hint_width(hints[i]) as i32, 1 });
        detail_draw_hint(model, frame, area, hints[i], columns[i], T_HINT, i);
        first = min(first, columns[i]);
    }
    // Where the keys go, at the left: EDIT while they go to the code, CONTROL while they go to the panels.
    var x = area.x + 1;
    let badge = mode_badge(model);
    if badge.len > 0 {
        let style = if editing(model) { loon::Style { fg: color(theme.ground), bg: color(theme.accent), .. } }
                    else { loon::Style { fg: color(theme.ground), bg: color(theme.text), .. } };
        let held = pointer::is_pressed(model.pointer, T_BADGE);
        let lit = loon::Style { fg: if held { style.bg } else { style.fg }, bg: if held { style.fg } else { style.bg }, .. };
        loon::text(frame, area, x, area.y, badge, lit);
        pointer::add(zones, T_BADGE, 0, loon::Rect { x, area.y, loon::text_width(badge) as i32, 1 });
        x += loon::text_width(badge) as i32 + 2;
    }
    // The newest log line of what is shown, in the room left; a click on it shows the log.
    let status = loon::Rect { x, area.y, first - x - 2, 1 };
    pointer::add(zones, T_STATUS, 0, status);
    detail_newest_log(model, frame, status);
    if hovered(model, T_STATUS) { loon::style_area(frame, status, loon::StylePatch { bg: loon::ColorChange.Set { color(theme.unlit) }, .. }); }
}

// The mode badge of the bottom line, empty where there is no code (the Workspace level).
fn mode_badge(model: const Model&) -> const u8[:] {
    if model.level == Level.Workspace || !has_open_file(model) || model.arranging { return ""; }
    return if editing(model) { " EDIT " } else { " CONTROL " };
}

// Faded towards the ground: the code while the keys are at the controls, so it is plain where they go.
fn detail_fade(frame: loon::Frame&, area: loon::Rect, theme: const Theme&) {
    for y in area.y..area.y + area.height {
        for x in area.x..area.x + area.width {
            let cell, ok = loon::cell_at(frame, x, y);
            if !ok { continue; }
            // A copy: the glyph lives in the frame that put_cell writes.
            var glyph: u8[..16] = [];
            let shown = loon::glyph_at(frame, x, y);
            if shown.len == 0 || shown.len > 16 || shown == " " { continue; }
            glyph.append(shown);
            var style = cell.style;
            style.fg = charts::mix(style.fg, theme.ground, 0.45);
            loon::put_cell(frame, x, y, glyph[..], style);
        }
    }
}

// The newest log line about what is shown, cut to `area`: errors red, warnings orange, the rest dim.
fn detail_newest_log(model: const Model&, frame: loon::Frame&, area: loon::Rect) {
    let theme = model.theme;
    if area.width < 8 { return; }
    // A warning or an error outlasts the next two plain lines, so "configuration read" does not hide the mistake
    // just said.
    let shown = panel_session(model);
    var i: i64 = -1;
    var seen = 0;
    var k = model.log.len - 1;
    while k >= 0 && seen < 3 {
        let e = model.log[k];
        // Debug lines (how Orpheo decided something) stay in the log panel.
        let over = e.instruction && !model.arranging;
        if e.level != LogLevel.Debug && !over && (e.session < 0 || e.session == shown || model.level == Level.Workspace) {
            if i < 0 { i = k; }
            if e.level != LogLevel.Info { i = k; break; }
            seen += 1;
        }
        k -= 1;
    }
    if i < 0 { return; }
    let entry = model.log[i];
    let fitted = fit_text(log_line(model, entry), area.width);
    let style = match entry.level { Error => style_keyword(theme), Warning => style_accent(theme), Info => style_dim(theme),
                        Debug => style_dim(theme) };
    loon::text(frame, area, area.x, area.y, fitted[..], style);
}

// Draws a hint line: the hints in order, most important first, and `last` (if any) pinned at the right. When they
// do not all fit they are split into pages, in order, and a "more" hint names the key that turns the page
// (`MoreKeys`) and which page this is.
fn detail_draw_hints(model: const Model&, frame: loon::Frame&, area: loon::Rect, hints: const Hint[:], last: const Hint[:]) {
    let theme = model.theme;
    let left: i64 = area.x + 1;
    var right: i64 = area.x + area.width - 1;
    // `right` is the column after the last one a hint may use; pinned hints keep the same two-column gap as the rest.
    if last.len > 0 { right -= detail_hint_width(last[0]) + 2; }
    var all = 0;
    for h in hints { all += detail_hint_width(h) + 2; }
    let fits = all - 2 <= right - left;
    // The "more" hint and its room, when paging.
    var more = Hint { .. };
    if !fits {
        let typing = editing(model);
        more.keys.append(if typing { "F1" } else { "?" });
        right -= loon::text_width(more.keys[..]) + 1 + loon::text_width(if area.width >= 60 { "more 9/9" } else { "9/9" }) + 2;
    }
    // Pages: the hints in order, a new page where the next does not fit.
    var starts: i64[..MAX_HINTS] = [];
    var x = left;
    for i in hints.len {
        let w = detail_hint_width(hints[i]);
        if starts.len == 0 || (x + w > right && x > left) {
            starts.push(i);
            x = left;
        }
        x += w + 2;
    }
    let pages = max(1, starts.len);
    let page = model.hint_page % pages;
    let first = if starts.len > 0 { starts[page] } else { 0 };
    let end = if page + 1 < starts.len { starts[page + 1] } else { hints.len };
    x = left;
    fn draw(h: const Hint&, at: i64) -> i64 {
        loon::text(frame, area, at as i32, area.y, h.keys[..], if h.greyed { style_dim(theme) } else { style_accent(theme) });
        let after = at + loon::text_width(h.keys[..]) + 1;
        loon::text(frame, area, after as i32, area.y, h.label[..], style_dim(theme));
        return at + detail_hint_width(h) + 2;
    }
    for i in first..end {
        if x + detail_hint_width(hints[i]) > right { break; }
        x = draw(hints[i], x);
    }
    var at: i64 = area.x + area.width - 1;
    if last.len > 0 {
        at -= detail_hint_width(last[0]);
        draw(last[0], at);
        at -= 2;
    }
    if !fits && more.keys.len > 0 {
        var label: u8[>..] = [];
        format(label, if area.width >= 60 { "more " } else { "" }, page + 1, "/", pages);
        more.label.append(label[..]);
        at -= detail_hint_width(more);
        draw(more, at);
    }
}

fn detail_hints(model: const Model&, frame: loon::Frame&, area: loon::Rect, zones: pointer::Zones&) {
    let theme = model.theme;
    loon::fill(frame, area, style_text(theme));
    match model.dialog {
        None => {
            if model.arranging {
                detail_arrange_hints(model, frame, area);
                return;
            }
            detail_status_line(model, frame, area, zones);
        },
        Unsaved => {
            var question: u8[>..] = [];
            let count = any_dirty(model);
            format(question, "Unsaved changes in ");
            var first = true;
            for s in model.sessions {
                if !s.dirty { continue; }
                if !first { question.append(", "); }
                question.append(s.name[..]);
                first = false;
            }
            format(question, ". Save ", if count > 1 { "them" } else { "it" }, " first? y: save  n: discard  Esc: cancel");
            // The answers as buttons at the right.
            var x = area.x + area.width - 1 - chip_width("Cancel");
            chip(model, frame, zones, x, area.y, "Cancel", T_CANCEL);
            x -= chip_width("Discard") + 1;
            chip(model, frame, zones, x, area.y, "Discard", T_DISCARD);
            x -= chip_width("Save") + 1;
            chip(model, frame, zones, x, area.y, "Save", T_OK, 0, true, true);
            loon::text(frame, loon::Rect { area.x, area.y, x - area.x - 1, 1 }, area.x, area.y, fit_text(question[..], x - area.x - 1)[..], style_accent(theme));
        },
        Help => {
            loon::text(frame, area, area.x + 1, area.y, "Type to filter · ↑↓ choose · Enter runs it · Esc closes", style_dim(theme));
        },
        NewFile, Tempo, Find, Picker, SaveLayout => {
            let label = match model.dialog {
                NewFile => "New file name: ",
                Tempo => "Tempo (bpm): ",
                Picker => "Panel (type to filter, Up/Down, Enter takes it, Esc cancels): ",
                SaveLayout => "Save the layout as (Enter saves, Esc cancels): ",
                _ => "Find (Enter next, Up previous, Esc done): ",
            };
            loon::text(frame, area, area.x, area.y, label, style_accent(theme));
            let width = loon::text_width(label) as i32;
            // The field, and after it what the log last said (a refused name says why there).
            let field_width = max(1, min(area.width - width, 24));
            field_draw(frame, loon::Rect { area.x + width, area.y, field_width, 1 }, model.prompt, style_text(theme));
            // OK and Cancel at the right (not for the find and picker lines, which have more keys than two answers).
            var right = area.x + area.width;
            // A new message (a refused name says why) has the room first on a narrow line, for four seconds.
            let when = newest_message_when(model);
            let fresh = when >= 0 && model.now - when < FRESH_MESSAGE_NS && area.width < 100;
            if (model.dialog == Dialog.NewFile || model.dialog == Dialog.Tempo || model.dialog == Dialog.SaveLayout) && !fresh {
                right -= 1 + chip_width("Cancel");
                chip(model, frame, zones, right, area.y, "Cancel", T_CANCEL);
                right -= 1 + chip_width("OK");
                chip(model, frame, zones, right, area.y, "OK", T_OK, 0, true, true);
            }
            let rest = right - (area.x + width + field_width + 2) - 1;
            if rest >= 12 { detail_newest_log(model, frame, loon::Rect { area.x + width + field_width + 2, area.y, rest, 1 }); }
        },
    }
}

// The layout mode's keys, most used first; they page when they do not fit (? or F1).
let detail_ARRANGE_HINTS = [
    "←↑↓→", "select", "Enter", "panel", "r/b", "split right/below", "+/-", "size", "d", "remove", "s", "save",
    "t", "start here", "u", "undo", "h/p", "hide/pin", "S-←→", "swap", "m", "move", "f", "fixed", "a", "outer", "Esc", "done",
];

fn detail_arrange_hints(model: const Model&, frame: loon::Frame&, area: loon::Rect) {
    var hints: Hint[..MAX_HINTS] = [];
    let n = detail_ARRANGE_HINTS.len;
    var i = 0;
    while i + 1 < n - 2 {
        let keys = detail_ARRANGE_HINTS[i];
        // Hiding and pinning are for one pattern: the hint says so at the other levels, where d removes a panel.
        let label = if keys == "h/p" && model.level != Level.Pattern { "hide/pin: Pattern level" } else { detail_ARRANGE_HINTS[i + 1] };
        detail_hint(hints, keys, label);
        i += 2;
    }
    // Esc done is always shown, at the right.
    var last: Hint[..MAX_HINTS] = [];
    detail_hint(last, detail_ARRANGE_HINTS[n - 2], detail_ARRANGE_HINTS[n - 1]);
    detail_draw_hints(model, frame, area, hints[..], last[..]);
}

// The panel picker, over the middle of the screen: every panel the filter matches, those that cannot go here greyed
// with the reason.
fn detail_picker(model: const Model&, frame: loon::Frame&, area: loon::Rect) {
    let theme = model.theme;
    var entries: PickEntry[..MAX_NODES] = [];
    picker_entries(model, entries);
    let width = min(area.width - 4, 76);
    let height = min(area.height - 2, entries.len as i32 + 2);
    if width < 20 || height < 3 { return; }
    let box = loon::Rect { area.x + (area.width - width) / 2, area.y + (area.height - height) / 2, width, max(3, height) };
    var title: u8[>..] = [];
    format(title, if model.pick_for == PickFor.NewCell { "Panel for the new cell" } else { "Panel for this cell" });
    if field_text(model.prompt).len > 0 { format(title, " · \"", field_text(model.prompt), "\""); }
    let body = loon::draw_block(frame, box,
        loon::Block { style: style_text(theme), border: loon::Border { style: style_accent(theme), kind: loon::BorderKind.Double, .. }, .. },
        [loon::Title { text: title[..], style: style_accent(theme), .. }]);
    if entries.len == 0 {
        loon::text(frame, body, body.x + 1, body.y, "no panel matches", style_dim(theme));
        return;
    }
    // WORKAROUND (Loon): `loon::list` has selection and scrolling but no items that cannot be chosen, with a reason;
    // Orpheo greys those itself and keeps them below the others.
    var texts: u8[>..]          = [];
    var at:    i64[..MAX_NODES] = [];
    var len:   i64[..MAX_NODES] = [];
    for e in entries {
        at.push(texts.len);
        let info = panel_info(e.kind);
        format(texts, info.title, " (", info.id, ")");
        if e.reason.len > 0 { format(texts, " · ", e.reason[..]); }
        len.push(texts.len - at[at.len - 1]);
    }
    var items: loon::ListItem[..MAX_NODES] = [];
    for k in entries.len {
        let e = entries[k];
        var patch = loon::StylePatch { .. };
        if !e.usable { patch = loon::StylePatch { fg: loon::ColorChange.Set { color(theme.dim) }, .. }; }
        items.push(loon::ListItem { text: texts[at[k]..at[k] + len[k]], style: patch, .. });
    }
    var state = loon::ListState { selected: clamp(model.pick_selected, 0, entries.len - 1), .. };
    loon::list(frame, body, items[..], state, loon::ListOptions { style: style_text(theme), marker: "› ", .. });
}

// True when panels are drawn in boxes: in the layout mode (where the cells' outlines are the point), or when the
// configuration asks for them (`[look] borders`).
fn boxed(model: const Model&) -> bool { return model.arranging || model.config.borders; }

// A panel without a box: its label line (dim, the accent when focused; the panel's own words at the right), then its
// content. Panels are set apart by one blank column or row, taken from the right and bottom of a cell that has a
// neighbour there.
// The cell of a panel without its gaps (a blank column at its right and row at its bottom where it has a neighbour).
fn detail_cell(area: loon::Rect, placed: Placed) -> loon::Rect {
    var r = placed.rect;
    if r.x + r.width < area.x + area.width { r.width -= 1; }
    if r.y + r.height < area.y + area.height { r.height -= 1; }
    return r;
}

// The column between the code and what is to its right: a drag there sizes the code (see `detail_divider_drag`); a
// line shows it under the pointer.
fn detail_divider(model: const Model&, frame: loon::Frame&, view: loon::Rect, placement: const Placement&,
                  zones: pointer::Zones&) {
    let editor = placed_index(placement, PanelKind.Editor);
    if editor < 0 { return; }
    let r = placement.leaves[editor].rect;
    let x = r.x + r.width - 1;
    if x >= view.x + view.width - 1 { return; }
    var beside = false;
    for leaf in placement.leaves { if loon::contains(leaf.rect, x + 1, r.y) { beside = true; } }
    if !beside { return; }
    let gap = loon::Rect { x, r.y, 1, r.height };
    pointer::add(zones, T_DIVIDER, 0, gap, pointer::CLICK | pointer::DRAG);
    let pressed = pointer::is_pressed(model.pointer, T_DIVIDER);
    if pressed || hovered(model, T_DIVIDER) {
        let theme = model.theme;
        let style = loon::Style { fg: color(if pressed { theme.accent } else { theme.dim }), bg: color(theme.ground), .. };
        for row in r.height { loon::text(frame, gap, x, r.y + row, "│", style); }
    }
}

// The layout mode with the mouse: a panel's title row drags onto another's to swap them; × removes the panel; the
// selected panel has split chips. Borders drag as before (`arrange_mouse`).
fn detail_arrange_controls(model: const Model&, frame: loon::Frame&, view: loon::Rect, placement: const Placement&,
                           zones: pointer::Zones&) {
    for placed in placement.leaves {
        let cell = detail_cell(view, placed);
        if cell.width < 8 || cell.height < 2 { continue; }
        let title = loon::Rect { cell.x, cell.y, cell.width, 1 };
        pointer::add(zones, T_ARRANGE_TITLE, placed.node, title, pointer::CLICK | pointer::DRAG);
        // Where a dragged title would land.
        let held = pointer::captured(model.pointer);
        if held.id == T_ARRANGE_TITLE && held.arg != placed.node && model.pointer.dragging
           && loon::contains(title, model.pointer.x, model.pointer.y) {
            loon::style_area(frame, title, loon::StylePatch { bg: loon::ColorChange.Set { color(model.theme.selection) }, .. });
        }
        var x = cell.x + cell.width - chip_width("×");
        chip(model, frame, zones, x, cell.y, "×", T_ARRANGE_REMOVE, placed.node, placed.node > 0);
        if placed.node != model.arrange_cell || cell.width < 34 { continue; }
        x -= chip_width("split ↓") + 1;
        chip(model, frame, zones, x, cell.y, "split ↓", T_ARRANGE_SPLIT, 1);
        x -= chip_width("split →") + 1;
        chip(model, frame, zones, x, cell.y, "split →", T_ARRANGE_SPLIT, 0);
    }
}

// Where a placed panel's content is drawn: inside its box, or below its label line.
fn panel_body(model: const Model&, placed: Placed) -> loon::Rect {
    if boxed(model) {
        let r = placed.rect;
        return loon::Rect { r.x + 1, r.y + 1, max(0, r.width - 2), max(0, r.height - 2) };
    }
    let r = detail_cell(view_area(model), placed);
    if !detail_labelled(model, placed.panel) { return r; }
    return loon::Rect { r.x, r.y + 1, r.width, max(0, r.height - 1) };
}

// The launcher (the file list before any file is open) has its own head instead of a label.
fn detail_labelled(model: const Model&, kind: PanelKind) -> bool {
    if kind == PanelKind.FileTiles && model.sessions.len == 0 { return false; }
    return panel_info(kind).labelled;
}

fn detail_open_panel(model: const Model&, frame: loon::Frame&, area: loon::Rect, placed: Placed, focused: bool) -> loon::Rect {
    let theme = model.theme;
    let r = detail_cell(area, placed);
    if !detail_labelled(model, placed.panel) { return r; }
    var title: u8[>..] = [];
    detail_title(model, placed, title);
    // The name in capitals at the left, what follows " · " at the right.
    var cut = find(title[..], " · ");
    if cut < 0 { cut = title.len; }
    var name: u8[>..] = [];
    for c in title[..cut] { name.push(if c >= 'a' && c <= 'z' { c - 32 } else { c }); }
    let label_style = if focused { style_accent(theme) } else { style_dim(theme) };
    let line = loon::Rect { r.x, r.y, r.width, 1 };
    if focused { name.append(" ◂"); }
    loon::text(frame, line, r.x, r.y, name[..], label_style);
    let used = loon::text_width(name[..]) as i32 + 2;
    if cut < title.len && r.width - used > 6 {
        let rest = fit_text(title[cut + 4..], r.width - used);
        loon::text(frame, line, r.x + r.width - loon::text_width(rest[..]) as i32, r.y, rest[..], style_dim(theme));
    }
    return loon::Rect { r.x, r.y + 1, r.width, max(0, r.height - 1) };
}

// Draws the screen, and keeps the zones the mouse can act on (controls.goose) for the reports that follow.
fn paint(model: Model&, frame: loon::Frame&) {
    var zones = model.zones;
    pointer::clear(zones);
    detail_paint(model, frame, zones);
    model.zones = zones;
}

fn detail_paint(model: const Model&, frame: loon::Frame&, zones: pointer::Zones&) {
    let area = frame.area;
    let theme = model.theme;
    loon::hide_cursor(frame);
    loon::fill(frame, area, style_text(theme));
    if area.width < MIN_WIDTH || area.height < MIN_HEIGHT {
        loon::text(frame, area, area.x, area.y, str("Orpheo needs at least ", MIN_WIDTH, "x", MIN_HEIGHT)[..], style_text(theme));
        return;
    }
    detail_top_line(model, frame, loon::Rect { area.x, area.y, area.width, 1 }, zones);
    detail_hints(model, frame, loon::Rect { area.x, area.y + area.height - 1, area.width, 1 }, zones);
    var placement = Placement { .. };
    if !solve_view(model, placement) {
        loon::text(frame, area, area.x + 1, area.y + 2, "The terminal is too small for this level's panels.", style_dim(theme));
        return;
    }
    let view = view_area(model);
    let session = panel_session(model);
    let p = focused_pattern(model);
    let shown = view_layout(model);
    let boxes = boxed(model);
    // The one panel that says how to start the sound: the largest chart shown.
    var cue_panel = PanelKind.Editor;
    var cue_area: i64 = 0;
    var cue_rect = loon::Rect { .. };
    for placed in placement.leaves {
        if !panel_info(placed.panel).chart { continue; }
        let size: i64 = placed.rect.width * placed.rect.height;
        if size > cue_area { cue_area = size; cue_panel = placed.panel; cue_rect = placed.rect; }
    }
    // Before the sound starts the charts have nothing to show: without borders they lose their labels, and the cue
    // sits in the middle of the whole column of empty charts, so the column reads as one quiet space.
    var key: u8[>..] = [];
    var words = "";
    var cue_key: u8[>..] = [];
    if session >= 0 && !boxes && !model.arranging && model.dialog != Dialog.Help && model.level != Level.Workspace {
        let s = model.sessions[session];
        if s.part < 0 && (s.status == EngineStatus.Stopped || s.status == EngineStatus.Failed) { key = key_of(model, Command.ToggleEngine); words = "starts the engine"; }
        else if s.part < 0 && s.status == EngineStatus.Running && never_played(s) {
            // The Play button first: it plays the whole file, as the key does.
            key = shown_text(model, "Click ▶ Play,");
            words = "or press";
            cue_key = key_of(model, Command.EvaluateDocument);
        }
    }
    let asleep = words.len > 0 && cue_area > 0;
    var column = cue_rect;
    if asleep {
        for placed in placement.leaves {
            let r = placed.rect;
            if !panel_info(placed.panel).chart || r.x >= cue_rect.x + cue_rect.width || r.x + r.width <= cue_rect.x { continue; }
            let top = min(column.y, r.y);
            let bottom = max(column.y + column.height, r.y + r.height);
            column = loon::Rect { column.x, top, column.width, bottom - top };
        }
    }
    for placed in placement.leaves {
        // In the layout mode the selected cell is outlined instead of the focused panel.
        let inside = model.arranging && placed.node >= model.arrange_cell
                     && (placed.node) < subtree_end(shown, model.arrange_cell);
        let marked = model.arranging && placed.node == model.arrange_mark;
        let focused = if model.arranging { inside } else { placed.panel == model.focus && model.dialog == Dialog.None };
        var ctx = PanelContext { panel: placed.panel, option: placed.option, focused: focused, session: session,
                                 cue: cue_area > 0 && placed.panel == cue_panel, .. };
        ctx.zones.push(&zones);
        // The panel's ground: a click focuses it, a double click zooms it; the code takes the editor's own gestures.
        if !model.arranging {
            let cell = detail_cell(view, placed);
            let editor = placed.panel == PanelKind.Editor && model.level != Level.Workspace && has_open_file(model);
            if editor { pointer::add(zones, T_EDITOR, 0, cell, pointer::ALL); }
            else { pointer::add(zones, T_PANEL, panel_index(placed.panel), cell, pointer::CLICK | pointer::WHEEL); }
        }
        if model.level == Level.Pattern && p >= 0 {
            ctx.pattern = p;
            ctx.pattern_line = model.sessions[model.current].patterns[p].eval_line as i32;
            // A pattern never evaluated has no events yet; name it by a line no event has.
            if ctx.pattern_line == 0 { ctx.pattern_line = -1; }
        }
        if asleep && panel_info(placed.panel).chart {
            ctx.cue = false;
            draw_panel(placed.panel, model, frame, detail_cell(view, placed), ctx);
            continue;
        }
        if !boxes {
            let body = detail_open_panel(model, frame, view, placed, focused && placed.panel != PanelKind.Editor);
            draw_panel(placed.panel, model, frame, body, ctx);
            if placed.panel == PanelKind.Editor && !editing(model) && model.dialog == Dialog.None && model.level != Level.Workspace {
                detail_fade(frame, body, theme);
            }
            continue;
        }
        var title: u8[>..] = [];
        if focused { title.push('['); }
        detail_title(model, placed, title);
        if marked { title.append(" · to move"); }
        if model.arranging { detail_size_title(shown, placed.node, title); }
        if focused { title.push(']'); }
        let border = if focused || marked { style_accent(theme) } else { style_border(theme) };
        let title_style = if focused { style_accent(theme) } else { style_dim(theme) };
        let body = loon::draw_block(frame, placed.rect,
            loon::Block { style: style_text(theme), border: loon::Border { style: border, kind: loon::BorderKind.Rounded, .. }, .. },
            [loon::Title { text: title[..], style: title_style, .. }]);
        draw_panel(placed.panel, model, frame, body, ctx);
    }
    if asleep { panel_cue(frame, detail_cell(view, Placed { rect: column, .. }), theme, key[..], words, cue_key[..]); }
    if !model.arranging && !boxes { detail_divider(model, frame, view, placement, zones); }
    if model.arranging && model.dialog == Dialog.None { detail_arrange_controls(model, frame, view, placement, zones); }
    if model.arranging && model.dialog == Dialog.Picker { detail_picker(model, frame, area); }
    if model.dialog == Dialog.Help { detail_help(model, frame, area, zones); }
    if model.layout_menu { detail_layout_menu(model, frame, area, zones); }
}

// The help list (F1) over the middle of the screen: every action the filter matches, what it does and its keys.
fn detail_help(model: const Model&, frame: loon::Frame&, area: loon::Rect, zones: pointer::Zones&) {
    let theme = model.theme;
    var entries: i64[..MAX_HELP] = [];
    help_entries(model, entries);
    let width = min(area.width - 4, 84);
    // A margin row, the title, the filter, a blank row, the entries, a margin row.
    // With the mouse on, one more row says how to select text the terminal's way.
    let mouse_row: i32 = if model.config.mouse { 1 } else { 0 };
    let height = min(area.height - 3, max(1, entries.len) as i32 + 5 + mouse_row);
    if width < 30 || height < 6 { return; }
    let box = loon::Rect { area.x + (area.width - width) / 2, area.y + 1, width, height };
    // A click outside closes the list; the wheel anywhere over it moves through it.
    pointer::add(zones, T_BACKDROP, 0, area, pointer::CLICK | pointer::WHEEL);
    pointer::add(zones, T_HELP_ROW, -1, box, pointer::CLICK | pointer::WHEEL);
    loon::fill(frame, box, loon::Style { fg: color(theme.text), bg: color(theme.unlit), .. });
    let inner = loon::Rect { box.x + 2, box.y + 1, box.width - 4, box.height - 2 };
    let panel_style = loon::Style { fg: color(theme.dim), bg: color(theme.unlit), .. };
    var head: u8[>..] = [];
    format(head, "COMMANDS · every action and its key");
    let filter = field_text(model.prompt);
    loon::text(frame, inner, inner.x, inner.y, head[..], loon::Style { fg: color(theme.accent), bg: color(theme.unlit), .. });
    var query: u8[>..] = [];
    format(query, "› ", filter, "▏");
    loon::text(frame, inner, inner.x, inner.y + 1, query[..], loon::Style { fg: color(theme.text), bg: color(theme.unlit), .. });
    if entries.len == 0 {
        loon::text(frame, inner, inner.x, inner.y + 3, "no action matches", panel_style);
        return;
    }
    if mouse_row > 0 {
        loon::text(frame, inner, inner.x, inner.y + inner.height - 1,
                   fit_text("Click a row to run it · Shift+drag selects text the terminal's way", inner.width)[..], panel_style);
    }
    let rows = max(1, inner.height - 3 - mouse_row);
    let selected = clamp(model.help_selected, 0, entries.len - 1);
    let first = max(0, selected - rows + 1);
    for k in rows {
        let i = first + k;
        if i >= entries.len { break; }
        let action = ACTIONS[entries[i]];
        let key_width: i32 = 24;
        let keys = help_keys(model, action.command, 2, key_width);
        let y = inner.y + 3 + k;
        let chosen = i == selected || hovered(model, T_HELP_ROW, i);
        let bg = if chosen { theme.selection } else { theme.unlit };
        let row = loon::Rect { inner.x - 1, y, inner.width + 2, 1 };
        pointer::add(zones, T_HELP_ROW, i, row, pointer::CLICK | pointer::WHEEL);
        loon::fill(frame, row, loon::Style { fg: color(theme.text), bg: color(bg), .. });
        let about = fit_text(action.about, inner.width - key_width - 2);
        loon::text(frame, inner, inner.x, y, about[..], loon::Style { fg: color(if chosen { theme.text } else { theme.dim }), bg: color(bg), .. });
        var shown_keys = keys;
        if keys.len == 0 { shown_keys.append("no key"); }
        loon::text(frame, inner, inner.x + inner.width - loon::text_width(shown_keys[..]) as i32, y, shown_keys[..],
                   loon::Style { fg: color(if keys.len > 0 { theme.accent } else { theme.dim }), bg: color(bg), .. });
    }
}

// In the layout mode a title also gives the cell's size: " · w2" for a weight, " · 5 cells" for a fixed size.
fn detail_size_title(layout: const Layout&, node: i64, out: u8[>..]&) {
    if node <= 0 || node >= layout.nodes.len { return; }
    match layout.nodes[node].size { Weight w => { format(out, " · w", w.weight); }, Cells c => { format(out, " · ", c.cells, " cells"); } }
}

// The layout menu (the layout chip on the top line): the level's layouts, the one in use marked, under the chip at the
// right. A click picks one; a click outside closes it.
fn detail_layout_menu(model: const Model&, frame: loon::Frame&, area: loon::Rect, zones: pointer::Zones&) {
    let theme = model.theme;
    let count = config_layout_count(model.config, model.level);
    let current = model.layouts[detail_level_slot(model.level)];
    var width: i32 = 12;
    for i in count { width = max(width, loon::text_width(config_layout(model.config, model.level, i).name[..]) as i32 + 6); }
    width = min(width, area.width - 2);
    let height = min(count as i32 + 2, area.height - 3);
    let box = loon::Rect { area.x + area.width - width - 4, area.y + 1, width, height };
    pointer::add(zones, T_BACKDROP, 0, area, pointer::CLICK | pointer::WHEEL);
    pointer::add(zones, T_LAYOUT_ROW, -1, box, pointer::CLICK | pointer::WHEEL);
    loon::fill(frame, box, loon::Style { fg: color(theme.text), bg: color(theme.unlit), .. });
    for i in min(count, height - 2) {
        let y = box.y + 1 + i as! i32;
        let row = loon::Rect { box.x, y, box.width, 1 };
        let lit = hovered(model, T_LAYOUT_ROW, i);
        let bg = if lit { theme.selection } else { theme.unlit };
        loon::fill(frame, row, loon::Style { fg: color(theme.text), bg: color(bg), .. });
        let name = config_layout(model.config, model.level, i).name;
        let style = loon::Style { fg: color(if i == current { theme.accent } else { theme.text }), bg: color(bg), .. };
        let mark: u8[>..] = if i == current { shown_text(model, "●") } else { " " };
        loon::text(frame, row, box.x + 1, y, mark[..], style);
        loon::text(frame, row, box.x + 3, y, fit_text(name[..], box.width - 4)[..], style);
        pointer::add(zones, T_LAYOUT_ROW, i, row, pointer::CLICK | pointer::WHEEL);
    }
}
