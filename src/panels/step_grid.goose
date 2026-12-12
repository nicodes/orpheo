namespace orpheo;

import loon;
import math;
import std;

// The named sounds of the current cycle as a drum-machine grid: one lane per sound, a block per hit.

let MAX_LANES = 8;

fn panel_step_grid(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let f = s.frame;
    var lanes: u8[..SOUND_BYTES][..MAX_LANES] = [];
    let base = floor(f.cycle);
    var blocks: charts::GridBlock[..MAX_EVENTS] = [];
    for e in f.events {
        if !panel_event(ctx, e) || e.sound.len == 0 || e.has_note { continue; }
        if e.start >= base + 1.0 || e.end <= base { continue; }
        var lane = -1;
        for i in lanes.len { if lanes[i][..] == e.sound[..] { lane = i; } }
        if lane < 0 && lanes.len < MAX_LANES { lanes.push(e.sound); lane = lanes.len - 1; }
        if lane < 0 { continue; }
        blocks.push(charts::GridBlock { start: e.start - base, length: max(0.02, (e.end - e.start) * 0.8), row: lane,
                                         color: pattern_color(theme, owner_pattern(s, e.pattern_line)) });
    }
    if lanes.len == 0 { panel_note(frame, body, theme, "no named sounds this cycle"); return; }
    let label_width: i32 = 6;
    let lane_height = max(1, body.height / lanes.len);
    for i in lanes.len { put(frame, body, i * lane_height, lanes[i][..], style_dim(theme)); }
    let grid = loon::Rect { body.x + label_width, body.y, max(0, body.width - label_width),
                            min(body.height, (lane_height * lanes.len) as i32) };
    charts::blocks(frame, grid, blocks[..], if f.running { f.cycle - base } else { -1.0 },
                   charts::BlockGrid { start: 0.0, span: 1.0, rows: lanes.len, every: 0.25, grid: color(theme.unlit),
                                       playhead: color(theme.accent), ground: style_text(theme), .. });
}
