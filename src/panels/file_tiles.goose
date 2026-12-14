namespace orpheo;

import loon;
import math;
import std;

// One tile per file of the workspace, in a grid that fills the panel (mockup G): the file's name and state, its
// engine and tempo, a live spectrum, its patterns with their mute and solo state, and its last log line. A file not
// opened yet says how to open it. Enter opens the selected tile; the arrows move between tiles.

let TILE_MIN_WIDTH = 22;
let TILE_MIN_HEIGHT = 6;

// The grid the tiles take in `body`: columns, rows shown at once, and each tile's size. The columns are chosen so the
// tiles come closest to three cells wide per row (about square on screen), within the smallest useful size.
fn tile_grid(body: loon::Rect, count: i64) -> i64, i64, i64, i64 {
    let width:  i64 = max(1, body.width);
    let height: i64 = max(1, body.height);
    let files = max(1, count);
    let most = max(1, min(files, width / TILE_MIN_WIDTH));
    var best = 1;
    var best_score = 1.0e18;
    for c in 1..most + 1 {
        let rows = (files + c - 1) / c;
        let w = width / c;
        let h = max(1, height / rows);
        // Rows that cannot all show at the smallest height scroll; that costs more than a less square tile.
        let crowded = if h < TILE_MIN_HEIGHT { 1000.0 * (TILE_MIN_HEIGHT - h) } else { 0.0 };
        let score = abs(log(w / (3.0 * h))) + crowded;
        if score < best_score { best_score = score; best = c; }
    }
    let rows = (files + best - 1) / best;
    let shown = max(1, min(rows, height / TILE_MIN_HEIGHT));
    let tile_height = if rows <= shown { height / rows } else { height / shown };
    return best, shown, width / best, max(1, tile_height);
}

// The newest log line of a session, debug lines aside, or "".
fn detail_last_log(model: const Model&, session: i64) -> const u8[:], LogLevel {
    var i = model.log.len - 1;
    while i >= 0 {
        if model.log[i].session == session && model.log[i].level != LogLevel.Debug {
            return log_line(model, model.log[i]), model.log[i].level;
        }
        i -= 1;
    }
    return "", LogLevel.Info;
}

fn detail_tile(model: const Model&, frame: loon::Frame&, box: loon::Rect, file: i64, selected: bool) {
    let theme = model.theme;
    let name = model.files[file].name;
    let session = session_index(model, name[..]);
    let border = if selected { style_accent(theme) } else { style_border(theme) };
    var title: u8[>..] = [];
    format(title, file + 1, " ", name[..]);
    let inner = loon::draw_block(frame, box,
        loon::Block { style: style_text(theme), border: loon::Border { style: border, kind: loon::BorderKind.Rounded, .. }, .. },
        [loon::Title { text: title[..], style: if selected { style_accent(theme) } else { style_text(theme) }, .. }]);
    if inner.height <= 0 { return; }
    if session < 0 {
        put(frame, inner, 0, "not open", style_dim(theme));
        // The longest hint that fits whole.
        let hints = if selected { ["Enter opens it and starts its engine", "Enter opens it", "Enter: open"] }
                    else { ["select it and press Enter to open", "select, then Enter", "Enter: open"] };
        for hint in hints {
            if loon::text_width(hint) <= inner.width { put(frame, inner, 1, hint, style_dim(theme)); break; }
        }
        return;
    }
    let s = model.sessions[session];
    // Row 0: the state at the left, the engine at the right.
    let playing = s.status == EngineStatus.Running && s.frame.running;
    var state: u8[>..] = [];
    let state_style = match s.status {
        Running => if playing { style_accent(theme) } else { style_text(theme) },
        Failed => style_keyword(theme),
        _ => style_dim(theme),
    };
    format(state, if playing { "● playing" } else if s.status == EngineStatus.Running { "○ silent" }
                  else if s.status == EngineStatus.Failed { "■ failed" } else { status_name(s.status) });
    if s.dirty { state.append(" · modified"); }
    put(frame, inner, 0, state[..], state_style);
    // Row 1: engine, tempo and the cycle.
    var engine: u8[>..] = [];
    engine.append(s.caps.name[..]);
    let cps = session_cps(s);
    if cps > 0.0 { format(engine, " · ", bpm_text(cps * 240.0)[..], " bpm"); }
    // The cycle only when it fits whole.
    if playing {
        var cycle: u8[>..] = [];
        format(cycle, " · cycle ", fixed_text(s.frame.cycle, 2)[..]);
        if loon::text_width(engine[..]) + loon::text_width(cycle[..]) <= inner.width { engine.append(cycle[..]); }
    }
    if inner.height >= 2 { put(frame, inner, 1, engine[..], style_dim(theme)); }
    // The last two rows: patterns, then the last log line; the spectrum takes what is left between.
    let log_row = inner.height - 1;
    let patterns_row = inner.height - 2;
    if inner.height >= 4 {
        var x = 0;
        for p, i in s.patterns {
            var label: u8[>..] = [];
            label.append(p.display[..]);
            let mark = if p.soloed { " S" } else if p.span.muted { " m" } else if p.traits.activity > 0.05 { " ●" } else { " ·" };
            let width = loon::text_width(label[..]) + 2;
            if x + width > inner.width { break; }
            let style = if p.span.muted { style_dim(theme) } else { style_text(theme) };
            put(frame, inner, patterns_row, label[..], style, x);
            let mark_style = if p.soloed { style_accent(theme) }
                             else if p.traits.activity > 0.05 && !p.span.muted {
                loon::Style { fg: pattern_color(theme, i), bg: color(theme.ground), .. }
            } else { style_dim(theme) };
            put(frame, inner, patterns_row, mark, mark_style, x + width - 2);
            x += width + 1;
        }
        if s.patterns.len == 0 { put(frame, inner, patterns_row, "no patterns", style_dim(theme)); }
    }
    if inner.height >= 3 {
        let line, level = detail_last_log(model, session);
        // The newest log line, cut with an ellipsis to the tile's width.
        let fitted = fit_text(line, inner.width);
        put(frame, inner, log_row, fitted[..], if level == LogLevel.Error { style_keyword(theme) } else { style_dim(theme) });
    }
    if inner.height >= 5 {
        let spark = loon::Rect { inner.x, inner.y + 2, inner.width, inner.height - 4 };
        if playing && s.frames > 0 {
            let n = clamp(s.frame.band_count as i64, 0, MAX_BANDS);
            charts::level_bars(frame, spark, s.bars[..n], charts::Bars { scale: scale(theme), gap: 0, peak: color(theme.dim),
                                                                          ground: style_text(theme), .. });
        } else {
            panel_note(frame, spark, theme, if s.status == EngineStatus.Running { "silent" } else { "no signal" });
        }
    }
}

fn panel_file_tiles(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if model.files.len == 0 {
        // Which files count as patterns, so a folder of other files is not a mystery.
        var text: u8[>..] = [];
        let new_file = command_key(config_bindings(model.config), Command.NewFile);
        if model.config.workspace_all {
            format(text, "No files here yet. Press ", new_file[..], " to create one.");
        } else {
            text.append("No pattern files here yet (");
            if model.config.extensions.len == 0 {
                for e, i in DEFAULT_EXTENSIONS { format(text, if i > 0 { ", " } else { "" }, e); }
            } else {
                for e, i in model.config.extensions { format(text, if i > 0 { ", " } else { "" }, e.text[..]); }
            }
            format(text, "; [workspace] in the configuration, F6, lists others). Press ", new_file[..], " to create one.");
        }
        put_wrapped(frame, body, 0, text[..], style_dim(theme));
        return;
    }
    let columns, rows_shown, width, height = tile_grid(body, model.files.len);
    // Scroll by rows so the selected tile shows.
    let selected_row = model.selected / columns;
    let first_row = max(0, selected_row - rows_shown + 1);
    for file in model.files.len {
        let row = file / columns - first_row;
        if row < 0 || row >= rows_shown { continue; }
        let column = file % columns;
        let box = loon::Rect { body.x + (column * width) as i32, body.y + (row * height) as i32, width as i32, height as i32 };
        detail_tile(model, frame, box, file, file == model.selected && model.level == Level.Workspace);
    }
}
