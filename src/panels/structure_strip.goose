namespace orpheo;

import loon;
import math;
import std;

// The shape of the pattern over the next cycles: one row per pattern (one at the Pattern level), each event a block
// coloured by pattern, with the playhead. A compact view of what plays where.

fn panel_structure_strip(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let f = s.frame;
    let base = floor(f.cycle);
    var rows = 0;
    var row_of: i64[MAX_PATTERNS] = [-1; MAX_PATTERNS];
    for i in s.patterns.len {
        if ctx.pattern >= 0 && i != ctx.pattern { continue; }
        if s.patterns[i].span.muted { continue; }
        row_of[i] = rows;
        rows += 1;
    }
    if rows == 0 { panel_note(frame, body, theme, "every pattern is muted"); return; }
    var blocks: charts::GridBlock[..MAX_EVENTS] = [];
    for e in f.events {
        let owner = owner_pattern(s, e.pattern_line);
        if owner < 0 || row_of[owner] < 0 { continue; }
        blocks.push(charts::GridBlock { start: e.start - base, length: e.end - e.start, row: row_of[owner],
                                         color: pattern_color(theme, owner) });
    }
    let label_width: i32 = 8;
    for i in s.patterns.len {
        if row_of[i] < 0 { continue; }
        let y = (row_of[i] * body.height) / rows;
        put(frame, body, y, s.patterns[i].display[..], style_dim(theme));
    }
    let grid = loon::Rect { body.x + label_width, body.y, max(0, body.width - label_width), body.height };
    charts::blocks(frame, grid, blocks[..], if f.running { f.cycle - base } else { -1.0 },
                   charts::BlockGrid { start: 0.0, span: 2.0, rows: rows, every: 0.25, ground: style_text(theme), .. });
}
