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
            // In the layout mode the mode's name comes before this detail.
            let keep = if model.arranging { loon::text_width("  ARRANGING") as i32 } else { 0 };
            if !model.arranging || x + loon::text_width(info[..]) as i32 + keep <= area.x + area.width { part(info[..], style_dim(theme)); }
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
    // Shorter forms where the whole one does not fit: the state is the part kept last.
    var right: u8[>..] = [];
    let i = panel_session(model);
    if i >= 0 {
        let s = model.sessions[i];
        let state = if s.status == EngineStatus.Running { if s.frame.running { "playing" } else { "silent" } } else { status_name(s.status) };
        var tempo: u8[>..] = [];
        let cps = session_cps(s);
        if cps > 0.0 { format(tempo, " · ", bpm_text(cps * 240.0)[..], " bpm"); }
        var forms: u8[>..]  = [];
        var ends:  i64[..3] = [];
        if s.part >= 0 {
            forms.append("configuration file · no engine ");
            ends.push(forms.len);
            forms.append("no engine ");
            ends.push(forms.len);
        } else {
            format(forms, "engine ", s.caps.name[..], ": ", status_name(s.status));
            if s.status == EngineStatus.Running { format(forms, ", ", state); }
            format(forms, tempo[..], " ");
            ends.push(forms.len);
            format(forms, s.caps.name[..], ": ", state, tempo[..], " ");
            ends.push(forms.len);
            format(forms, state, " ");
            ends.push(forms.len);
        }
        // The whole form wins over the layout's name, which shows only where it still fits beside it. Where the whole
        // form does not fit, the layout's name comes first and the longest shorter form that fits beside it follows
        // (alone, when the name does not fit either).
        let room = area.x + area.width - x - 2;
        let beside = if model.arranging { 0 } else { loon::text_width(layout[..]) as i32 };
        let whole = forms[..ends[0]];
        if loon::text_width(whole) as i32 <= room {
            right.append(whole);
        } else {
            let left = if beside <= room + 2 { room - beside } else { room };
            var from = ends[0];
            for k in 1..ends.len {
                let form = forms[from..ends[k]];
                if loon::text_width(form) as i32 <= left {
                    right.append(form);
                    break;
                }
                from = ends[k];
            }
        }
    }
    let width = loon::text_width(right[..]) as i32;
    let fits = x + width + 2 <= area.x + area.width;
    if fits && right.len > 0 { loon::text(frame, area, area.x + area.width - width, area.y, right[..], style_dim(theme)); }
    if !model.arranging && x + loon::text_width(layout[..]) as i32 + (if fits { width + 2 } else { 0 }) <= area.x + area.width {
        part(layout[..], style_dim(theme));
    }
}

// One hint of a key hint line: its keys, what they do, and whether the action is unavailable here (greyed).
struct Hint { keys: u8[..32] = [], label: u8[..48] = [], greyed: bool = false }

let MAX_HINTS = 40;

fn detail_hint(out: Hint[..MAX_HINTS]&, keys: const u8[:], label: const u8[:], greyed: bool = false) {
    if out.len >= MAX_HINTS || keys.len == 0 { return; }
    var h = Hint { greyed: greyed, .. };
    h.keys.append(keys[..min(keys.len, 32)]);
    h.label.append(label[..min(label.len, 48)]);
    out.push(h);
}

fn detail_hint_width(h: const Hint&) -> i64 { return loon::text_width(h.keys[..]) + 1 + loon::text_width(h.label[..]); }

// Draws a hint line: the hints in order, most important first, and `last` (if any) pinned at the right. When they
// do not all fit they are split into pages, in order, and a "more" hint names the key that turns the page
// (`MoreKeys`) and which page this is.
fn detail_draw_hints(model: const Model&, frame: loon::Frame&, area: loon::Rect, hints: const Hint[:], last: const Hint[:]) {
    let theme = model.theme;
    let left: i64 = area.x + 1;
    var right: i64 = area.x + area.width - 1;
    if last.len > 0 { right -= detail_hint_width(last[0]) + 1; }
    var all = 0;
    for h in hints { all += detail_hint_width(h) + 2; }
    let fits = all - 2 <= right - left;
    // The "more" hint and its room, when paging.
    var more = Hint { .. };
    if !fits {
        let typing = editing(model);
        let key = command_key(config_bindings(model.config), Command.MoreKeys, if typing { KeyContext.Editing } else { KeyContext.Browsing });
        more.keys.append(key[..min(key.len, 32)]);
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
            var hints: Hint[..MAX_HINTS] = [];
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
                detail_hint(hints, keys[..], if config && help.command == Command.Save { "save and apply" } else { help.label }, greyed);
            }
            detail_draw_hints(model, frame, area, hints[..], []);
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
