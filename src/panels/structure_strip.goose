namespace orpheo;

import loon;
import math;
import std;

// The steps of the next two cycles as a row of cells (mockup H): one group of cells per step, as wide as the step
// lasts, with the step's note or sound in it and the cycle position it starts at under it; the step sounding now is
// lit. One lane per pattern at the File level, the focused pattern alone at the Pattern level.

let STRUCTURE_CYCLES = 2.0;

fn detail_step_cells(model: const Model&, frame: loon::Frame&, lane: loon::Rect, event: const TelemetryEvent&, base: f64,
                     cycle: f64, color_index: i64) -> loon::Rect {
    let theme = model.theme;
    let width: f64 = lane.width;
    let from = (((event.start - base) / STRUCTURE_CYCLES) * width + 0.5) as! i64;
    let to = (((event.end - base) / STRUCTURE_CYCLES) * width + 0.5) as! i64;
    let left = clamp(from, 0, lane.width);
    let right = clamp(max(to, from + 1), 0, lane.width);
    if right <= left { return loon::Rect { .. }; }
    let lit = event.start <= cycle && cycle < event.end;
    let fill = if lit { signal_color(theme, 0.66) } else { color(theme.unlit) };
    let ink = if lit { color(theme.ground) } else { color(theme.text) };
    // Without colour the lit step is shown in reverse video.
    let flip = lit && look_by_glyph(theme);
    let group = loon::Rect { lane.x + left as i32, lane.y, (right - left) as i32, lane.height };
    loon::fill(frame, group, loon::Style { fg: ink, bg: fill, reverse: flip, .. });
    // A bar at the left edge of each step, in the pattern's colour, keeps neighbours apart.
    let edge = loon::Style { fg: if lit { color(theme.ground) } else { pattern_color(theme, color_index) }, bg: fill, reverse: flip, .. };
    for row in lane.height { loon::text(frame, group, group.x, group.y + row, "▎", edge); }
    var label: u8[>..] = [];
    event_label(label, event);
    loon::text(frame, group, group.x + 1, group.y, label[..], loon::Style { fg: ink, bg: fill, bold: true, reverse: flip, .. });
    if lane.height >= 2 {
        var at: u8[>..] = [];
        format_flt(at, event.start, 2);
        loon::text(frame, group, group.x + 1, group.y + 1, at[..],
                   loon::Style { fg: if lit { color(theme.ground) } else { color(theme.dim) }, bg: fill, reverse: flip, .. });
    }
    return group;
}

fn panel_structure_strip(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let f = s.frame;
    let base = floor(f.cycle);
    var lanes = 0;
    var lane_of: i64[MAX_PATTERNS] = [-1; MAX_PATTERNS];
    for i in s.patterns.len {
        if ctx.pattern >= 0 && i != ctx.pattern { continue; }
        if s.patterns[i].span.muted { continue; }
        lane_of[i] = lanes;
        lanes += 1;
    }
    if lanes == 0 { panel_note(frame, body, theme, if ctx.pattern >= 0 { "this pattern is muted" } else { "every pattern is muted" }); return; }
    // Two rows a lane (the step and its position) where there is room, one otherwise.
    let lane_height = clamp(body.height / lanes, 1, 2);
    let gutter: i32 = if lanes > 1 { 6 } else { 0 };
    let grid = loon::Rect { body.x + gutter, body.y, max(0, body.width - gutter), body.height };
    for i in s.patterns.len {
        let lane = lane_of[i];
        if lane < 0 || (lane + 1) * lane_height > body.height { continue; }
        let y = body.y + (lane * lane_height) as i32;
        if gutter > 0 { loon::text(frame, loon::Rect { body.x, y, gutter - 1, 1 }, body.x, y, s.patterns[i].display[..], style_dim(theme)); }
        let row = loon::Rect { grid.x, y, grid.width, lane_height as i32 };
        for e, k in f.events {
            if owner_pattern(s, e.pattern_line) != i { continue; }
            if e.end <= base || e.start >= base + STRUCTURE_CYCLES { continue; }
            let cells = detail_step_cells(model, frame, row, e, base, f.cycle, i);
            // A click on a step puts the caret on it in the code.
            if ctx.session == model.current { zone(ctx, T_ELEMENT, event_spot(model, ctx.session, k), cells); }
        }
    }
}
