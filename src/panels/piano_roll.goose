namespace orpheo;

import loon;
import math;
import std;

// The pitched events of this cycle and the next on a piano roll: time across, pitch up, in the colour of their pattern,
// with the playhead. What sounds now is bright, what already played this cycle is in the pattern's colour, and the
// coming notes are dimmed, so the eye follows the playhead. The pitch range fits the notes shown, with the highest and
// lowest note's names at the left.

// The colour of an event by when it is: sounding, played, or still to come.
fn detail_roll_color(theme: const Theme&, base: loon::Color, sounding: bool, coming: bool) -> loon::Color {
    if theme.stepped {
        // Few colours: whole stops of the scale instead of mixes, which would land on unrelated palette entries.
        if sounding { return color(theme.highlight); }
        if coming { return signal_color(theme, 2.0 / 6.0); }
        return base;
    }
    if sounding { return charts::mix(base, theme.highlight, 0.6); }
    if coming { return charts::mix(base, theme.ground, 0.62); }
    return charts::mix(base, theme.ground, 0.15);
}

fn panel_piano_roll(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let f = s.frame;
    var low = 1000.0;
    var high = -1000.0;
    for e in f.events {
        if !panel_event(ctx, e) || !e.has_note { continue; }
        low = min(low, floor(e.note));
        high = max(high, floor(e.note));
    }
    if high < low { panel_note(frame, body, theme, "no pitched events"); return; }
    // At least an octave, centred on what plays.
    let span = max(12.0, high - low + 1.0);
    let bottom = floor((low + high) / 2.0 - span / 2.0 + 0.5);
    let rows = (span as! i64);
    let base = floor(f.cycle);
    var blocks: charts::GridBlock[..MAX_EVENTS] = [];
    for e in f.events {
        if !panel_event(ctx, e) || !e.has_note { continue; }
        let row = rows - 1 - ((floor(e.note) - bottom) as! i64);
        let sounding = f.running && e.start <= f.cycle && f.cycle < e.end;
        let coming = !f.running || e.start > f.cycle;
        let tint = detail_roll_color(theme, pattern_color(theme, owner_pattern(s, e.pattern_line)), sounding, coming);
        blocks.push(charts::GridBlock { start: e.start - base, length: max(0.02, e.end - e.start), row: clamp(row, 0, rows - 1),
                                         color: tint });
    }
    let gutter: i32 = 4;
    var name: u8[>..] = [];
    note_name(name, bottom as f32);
    put(frame, body, body.height - 1, name[..], style_dim(theme));
    var top: u8[>..] = [];
    note_name(top, (bottom + span - 1.0) as f32);
    put(frame, body, 0, top[..], style_dim(theme));
    let grid = loon::Rect { body.x + gutter, body.y, max(0, body.width - gutter), body.height };
    // A click on a note puts the caret on it in the code: each block's cells, as `charts::blocks` places them.
    if ctx.session == model.current && grid.width > 0 && grid.height > 0 {
        for e, k in f.events {
            if !panel_event(ctx, e) || !e.has_note { continue; }
            let row = clamp(rows - 1 - ((floor(e.note) - bottom) as! i64), 0, rows - 1);
            let left = (((e.start - base) / 2.0) * grid.width) as! i64;
            let right = max(left + 1, (((e.end - base) / 2.0) * grid.width + 0.5) as! i64);
            let top = row * grid.height / rows;
            let bottom_row = max(top + 1, (row + 1) * grid.height / rows);
            let from = clamp(left, 0, grid.width);
            let to = clamp(right, 0, grid.width);
            if to <= from { continue; }
            zone(ctx, T_ELEMENT, event_spot(model, ctx.session, k),
                 loon::Rect { grid.x + from as! i32, grid.y + top as! i32, (to - from) as! i32, (bottom_row - top) as! i32 });
        }
    }
    charts::blocks(frame, grid, blocks[..], if f.running { f.cycle - base } else { -1.0 },
                   charts::BlockGrid { start: 0.0, span: 2.0, rows: rows, every: 0.25, grid: color(theme.unlit),
                                       playhead: color(theme.accent), ground: style_text(theme), .. });
}
