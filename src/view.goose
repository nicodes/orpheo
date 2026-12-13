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
    // The engine of what is shown, at the right; then the layout shown (which F3 cycles), only where both fit.
    var right: u8[>..] = [];
    let i = panel_session(model);
    if i >= 0 {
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
    let layout = str("  layout: ", view_layout(model).name[..]);
    if x + loon::text_width(layout[..]) as i32 + (if fits { width + 2 } else { 0 }) <= area.x + area.width {
        part(layout[..], style_dim(theme));
    }
}

fn detail_hints(model: const Model&, frame: loon::Frame&, area: loon::Rect) {
    let theme = model.theme;
    loon::fill(frame, area, style_text(theme));
    match model.dialog {
        None => {
            let typing = editing(model);
            let bit = level_bit(model.level);
            var x = area.x + 1;
            for help in KEY_HELP {
                if (help.levels & bit) == 0 { continue; }
                if help.context == KeyContext.Editing && !typing { continue; }
                if help.context == KeyContext.Browsing && typing { continue; }
                let greyed = help.command == Command.Tempo && has_open_file(model) && !model.sessions[model.current].caps.tempo;
                var label: u8[>..] = [];
                label.append(help.label);
                // A hint is shown whole or not at all; a later, shorter one may still fit.
                let width = (loon::text_width(help.keys) + 1 + loon::text_width(label[..])) as i32;
                if x + width > area.x + area.width - 1 { continue; }
                loon::text(frame, area, x, area.y, help.keys, if greyed { style_dim(theme) } else { style_accent(theme) });
                x += loon::text_width(help.keys) as i32 + 1;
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
        NewFile, Tempo, Find => {
            let label = match model.dialog {
                NewFile => "New file name: ",
                Tempo => "Tempo (bpm): ",
                _ => "Find (Enter next, Up previous, Esc done): ",
            };
            loon::text(frame, area, area.x, area.y, label, style_accent(theme));
            let width = loon::text_width(label) as i32;
            field_draw(frame, loon::Rect { area.x + width, area.y, max(1, area.width - width), 1 }, model.prompt);
        },
    }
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
    for placed in placement.leaves {
        let focused = placed.panel == model.focus && model.dialog == Dialog.None;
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
        if focused { title.push(']'); }
        let border = if focused { style_accent(theme) } else { style_border(theme) };
        let title_style = if focused { style_accent(theme) } else { style_dim(theme) };
        let body = loon::draw_block(frame, placed.rect,
            loon::Block { style: style_text(theme), border: loon::Border { style: border, kind: loon::BorderKind.Rounded, .. }, .. },
            [loon::Title { text: title[..], style: title_style, .. }]);
        draw_panel(placed.panel, model, frame, body, ctx);
    }
}
