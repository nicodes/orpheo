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
        ParameterCurve => { format(out, info.title, " ", if placed.option.len > 0 { placed.option[..] } else { "" }); },
        Log => {
            out.append(info.title);
            if placed.option[..] == "all" || model.level == Level.Workspace { out.append(" · every file"); }
        },
        Spectrum, Scope, LevelMeters, LoudnessHistory => {
            out.append(info.title);
            panel_sound_title(model, out);
        },
        _ => { out.append(info.title); },
    }
}

fn detail_breadcrumb(model: const Model&, frame: loon::Frame&, area: loon::Rect) {
    let theme = model.theme;
    loon::fill(frame, area, style_text(theme));
    var x = area.x;
    fn part(text: const u8[:], style: loon::Style) {
        loon::text(frame, area, x, area.y, text, style);
        x += loon::text_width(text) as i32;
    }
    part(" ORPHEO ", style_bar(theme));
    part(" ", style_text(theme));
    // The workspace by its folder's name; the full path is what Orpheo was started with.
    var folder = model.workspace[..];
    while folder.len > 1 && (folder[folder.len - 1] == '/' || folder[folder.len - 1] == '\\') { folder = folder[..folder.len - 1]; }
    var cut = 0;
    for i in folder.len { if (folder[i] == '/' || folder[i] == '\\') && i + 1 < folder.len { cut = i + 1; } }
    folder = folder[cut..];
    part(folder, style_dim(theme));
    if model.level != Level.Workspace && has_open_file(model) {
        let s = model.sessions[model.current];
        part(" › ", style_dim(theme));
        part(s.name[..], if model.level == Level.File { style_accent(theme) } else { style_text(theme) });
        if s.dirty { part(" (modified)", style_dim(theme)); }
        let p = focused_pattern(model);
        if model.level == Level.Pattern && p >= 0 {
            part(" › ", style_dim(theme));
            part(s.patterns[p].display[..], style_accent(theme));
            var info: u8[>..] = [];
            format(info, "  pattern ", p + 1, "/", s.patterns.len);
            if s.patterns[p].span.muted { info.append(" · muted"); }
            if s.patterns[p].soloed { info.append(" · solo"); }
            format(info, " · lines ", s.patterns[p].span.first_line, "-", s.patterns[p].span.last_line);
            part(info[..], style_dim(theme));
        }
    } else {
        var count: u8[>..] = [];
        var playing = 0;
        for s in model.sessions { if s.status == EngineStatus.Running && s.frame.running { playing += 1; } }
        format(count, "  ", model.files.len, " files · ", model.sessions.len, " open · ", playing, " playing");
        part(count[..], style_dim(theme));
    }
    // In the layout mode, the mode and the layout come first: the engine is shown only where it still fits.
    let slot = match model.level { Workspace => 0, File => 1, Pattern => 2 };
    let changed = if model.arranging { model.arrange_changed } else { model.edited_on[slot] };
    let layout = str(if model.arranging { "  ARRANGING " } else { "  layout: " }, view_layout(model).name[..],
                     if changed { " (changed, not saved)" } else { "" });
    if model.arranging {
        let room = area.x + area.width - x;
        if loon::text_width(layout[..]) as i32 <= room { part(layout[..], style_accent(theme)); }
        else { part("  ARRANGING", style_accent(theme)); }
    }
    // The engine of what is shown, at the right; then the layout shown (which F3 cycles), only where both fit.
    var right: u8[>..] = [];
    let i = panel_session(model);
    if i >= 0 && model.sessions[i].part >= 0 {
        right.append("configuration file · no engine ");
    } else if i >= 0 {
        let s = model.sessions[i];
        format(right, "engine ", s.caps.name[..], ": ", status_name(s.status));
        if s.status == EngineStatus.Running { right.append(if s.frame.running { ", playing" } else { ", silent" }); }
        let cps = session_cps(s);
        if cps > 0.0 { format(right, " · ", bpm_text(cps * 240.0)[..], " bpm"); }
        right.push(' ');
    }
    let width = loon::text_width(right[..]) as i32;
    let fits = x + width + 2 <= area.x + area.width;
    if fits && right.len > 0 { loon::text(frame, area, area.x + area.width - width, area.y, right[..], style_dim(theme)); }
    if !model.arranging && x + loon::text_width(layout[..]) as i32 + (if fits { width + 2 } else { 0 }) <= area.x + area.width {
        part(layout[..], style_dim(theme));
    }
}

fn detail_hints(model: const Model&, frame: loon::Frame&, area: loon::Rect) {
    let theme = model.theme;
    loon::fill(frame, area, style_text(theme));
    match model.dialog {
        None => {
            if model.arranging {
                detail_arrange_hints(model, frame, area);
                return;
            }
            let typing = editing(model);
            let bit = level_bit(model.level);
            var x = area.x + 1;
            let config = editing_config(model) && model.level != Level.Workspace;
            for help in KEY_HELP {
                if (help.levels & bit) == 0 { continue; }
                if config && (engine_command(help.command) || (help.command == Command.ZoomIn && model.level == Level.File)) { continue; }
                if help.context == KeyContext.Editing && !typing { continue; }
                if help.context == KeyContext.Browsing && typing { continue; }
                let greyed = help.command == Command.Tempo && has_open_file(model) && !model.sessions[model.current].caps.tempo;
                // The user's keys when the configuration bound the command; no hint when it left it none.
                let keys = hint_keys(config_bindings(model.config), model.config.rebound, help);
                if keys.len == 0 { continue; }
                var label: u8[>..] = [];
                label.append(if config && help.command == Command.Save { "save and apply" } else { help.label });
                // A hint is shown whole or not at all; a later, shorter one may still fit.
                let width = (loon::text_width(keys[..]) + 1 + loon::text_width(label[..])) as i32;
                if x + width > area.x + area.width - 1 { continue; }
                loon::text(frame, area, x, area.y, keys[..], if greyed { style_dim(theme) } else { style_accent(theme) });
                x += loon::text_width(keys[..]) as i32 + 1;
                loon::text(frame, area, x, area.y, label[..], style_dim(theme));
                x += loon::text_width(label[..]) as i32 + 2;
            }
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
            loon::text(frame, area, area.x, area.y, question[..], style_accent(theme));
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
            field_draw(frame, loon::Rect { area.x + width, area.y, max(1, area.width - width), 1 }, model.prompt, style_text(theme));
        },
    }
}

// The layout mode's keys, as many as fit, most used first.
let detail_ARRANGE_HINTS = [
    "←↑↓→", "select", "Enter", "panel", "r/b", "split right/below", "+/-", "size", "d", "remove", "s", "save",
    "t", "start here", "u", "undo", "h/p", "hide/pin", "S-←→", "swap", "m", "move", "f", "fixed", "a", "outer", "Esc", "done",
];

fn detail_arrange_hints(model: const Model&, frame: loon::Frame&, area: loon::Rect) {
    let theme = model.theme;
    var x = area.x + 1;
    // The last pair (Esc done) is always shown: it goes first at the far right.
    let n = detail_ARRANGE_HINTS.len;
    let last = (loon::text_width(detail_ARRANGE_HINTS[n - 2]) + 1 + loon::text_width(detail_ARRANGE_HINTS[n - 1])) as i32;
    let right = area.x + area.width - 1 - last;
    var i = 0;
    while i + 1 < n - 2 {
        let keys = detail_ARRANGE_HINTS[i];
        // Hiding and pinning are for one pattern: the hint says so at the other levels, where d removes a panel.
        let label = if keys == "h/p" && model.level != Level.Pattern { "hide/pin: Pattern level" } else { detail_ARRANGE_HINTS[i + 1] };
        let width = (loon::text_width(keys) + 1 + loon::text_width(label)) as i32;
        if x + width <= right - 1 {
            loon::text(frame, area, x, area.y, keys, style_accent(theme));
            loon::text(frame, area, x + loon::text_width(keys) as i32 + 1, area.y, label, style_dim(theme));
            x += width + 2;
        }
        i += 2;
    }
    loon::text(frame, area, right, area.y, detail_ARRANGE_HINTS[n - 2], style_accent(theme));
    loon::text(frame, area, right + loon::text_width(detail_ARRANGE_HINTS[n - 2]) as i32 + 1, area.y,
               detail_ARRANGE_HINTS[n - 1], style_dim(theme));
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

fn paint(model: const Model&, frame: loon::Frame&) {
    let area = frame.area;
    let theme = model.theme;
    loon::hide_cursor(frame);
    loon::fill(frame, area, style_text(theme));
    if area.width < MIN_WIDTH || area.height < MIN_HEIGHT {
        loon::text(frame, area, area.x, area.y, str("Orpheo needs at least ", MIN_WIDTH, "x", MIN_HEIGHT)[..], style_text(theme));
        return;
    }
    detail_breadcrumb(model, frame, loon::Rect { area.x, area.y, area.width, 1 });
    detail_hints(model, frame, loon::Rect { area.x, area.y + area.height - 1, area.width, 1 });
    var placement = Placement { .. };
    if !solve_view(model, placement) {
        loon::text(frame, area, area.x + 1, area.y + 2, "The terminal is too small for this level's panels.", style_dim(theme));
        return;
    }
    let session = panel_session(model);
    let p = focused_pattern(model);
    let shown = view_layout(model);
    for placed in placement.leaves {
        // In the layout mode the selected cell is outlined instead of the focused panel.
        let inside = model.arranging && placed.node >= model.arrange_cell
                     && (placed.node) < subtree_end(shown, model.arrange_cell);
        let marked = model.arranging && placed.node == model.arrange_mark;
        let focused = if model.arranging { inside } else { placed.panel == model.focus && model.dialog == Dialog.None };
        var ctx = PanelContext { panel: placed.panel, option: placed.option, focused: focused, session: session, .. };
        if model.level == Level.Pattern && p >= 0 {
            ctx.pattern = p;
            ctx.pattern_line = model.sessions[model.current].patterns[p].eval_line as i32;
            // A pattern never evaluated has no events yet; name it by a line no event has.
            if ctx.pattern_line == 0 { ctx.pattern_line = -1; }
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
    if model.arranging && model.dialog == Dialog.Picker { detail_picker(model, frame, area); }
}

// In the layout mode a title also gives the cell's size: " · w2" for a weight, " · 5 cells" for a fixed size.
fn detail_size_title(layout: const Layout&, node: i64, out: u8[>..]&) {
    if node <= 0 || node >= layout.nodes.len { return; }
    match layout.nodes[node].size { Weight w => { format(out, " · w", w.weight); }, Cells c => { format(out, " · ", c.cells, " cells"); } }
}
