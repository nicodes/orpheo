namespace orpheo;

import loon;
import math;
import std;

// The pitched events of the next two cycles on a piano roll: time across, pitch up, coloured by pattern, with the
// playhead. The pitch range fits the notes shown, with the lowest note's name at the bottom left.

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
        blocks.push(charts::GridBlock { start: e.start - base, length: max(0.02, e.end - e.start), row: clamp(row, 0, rows - 1),
                                         color: pattern_color(theme, owner_pattern(s, e.pattern_line)) });
    }
    let gutter: i32 = 4;
    var name: u8[>..] = [];
    note_name(name, bottom as f32);
    put(frame, body, body.height - 1, name[..], style_dim(theme));
    var top: u8[>..] = [];
    note_name(top, (bottom + span - 1.0) as f32);
    put(frame, body, 0, top[..], style_dim(theme));
    let grid = loon::Rect { body.x + gutter, body.y, max(0, body.width - gutter), body.height };
    charts::blocks(frame, grid, blocks[..], if f.running { f.cycle - base } else { -1.0 },
                   charts::BlockGrid { start: 0.0, span: 2.0, rows: rows, every: 0.25, grid: color(theme.unlit),
                                       playhead: color(theme.accent), ground: style_text(theme), .. });
}
