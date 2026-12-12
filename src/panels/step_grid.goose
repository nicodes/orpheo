namespace orpheo;

import loon;
import math;
import std;

// The named sounds of the current cycle as a drum-machine grid: one lane per sound, a block per hit. A lane is at most
// three rows tall, and its blocks sit on its middle row, so a three-sound pattern reads as three tidy lanes however
// tall the panel is; the lanes are centred in the panel.

let MAX_LANES = 8;
let MAX_LANE_ROWS = 3;

fn panel_step_grid(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let f = s.frame;
    var lanes: u8[..SOUND_BYTES][..MAX_LANES] = [];
    let base = floor(f.cycle);
    var hits: charts::GridBlock[..MAX_EVENTS] = [];
    for e in f.events {
        if !panel_event(ctx, e) || e.sound.len == 0 || e.has_note { continue; }
        if e.start >= base + 1.0 || e.end <= base { continue; }
        var lane = -1;
        for i in lanes.len { if lanes[i][..] == e.sound[..] { lane = i; } }
        if lane < 0 && lanes.len < MAX_LANES { lanes.push(e.sound); lane = lanes.len - 1; }
        if lane < 0 { continue; }
        hits.push(charts::GridBlock { start: e.start - base, length: max(0.02, (e.end - e.start) * 0.8), row: lane,
                                       color: pattern_color(theme, owner_pattern(s, e.pattern_line)) });
    }
    if lanes.len == 0 { panel_note(frame, body, theme, "no named sounds this cycle"); return; }
    let lane_rows = clamp(body.height / lanes.len, 1, MAX_LANE_ROWS);
    let rows = lane_rows * lanes.len;
    // One grid row per cell row; each hit goes on its lane's middle row.
    var blocks: charts::GridBlock[..MAX_EVENTS] = [];
    for h in hits { blocks.push(charts::GridBlock { h.start, h.length, h.row * lane_rows + lane_rows / 2, h.color }); }
    var labels: u8[>..] = [];
    for row in rows {
        if row > 0 { labels.push('\n'); }
        if row % lane_rows == lane_rows / 2 { labels.append(lanes[row / lane_rows][..]); }
    }
    let top = body.y + ((body.height - rows) / 2) as i32;
    let grid = loon::Rect { body.x, top, body.width, rows as i32 };
    charts::blocks(frame, grid, blocks[..], if f.running { f.cycle - base } else { -1.0 },
                   charts::BlockGrid { start: 0.0, span: 1.0, rows: rows, every: 0.25, grid: color(theme.unlit),
                                       playhead: color(theme.accent), ground: style_text(theme), labels: labels[..],
                                       label_width: 6, label: style_dim(theme), .. });
}
