namespace orpheo;

import loon;
import math;
import std;

// One named parameter over the next two cycles (the leaf's option names it, as in "lpf"), from the events in the
// window: its value as a filled area scaled to the range seen (the lowest value still a thin band), with the range as
// text.

fn panel_parameter_curve(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if !panel_has_data(model, frame, body, ctx) { return; }
    let param, known = param_from_name(ctx.option[..]);
    if !known { panel_note(frame, body, theme, "no parameter named"); return; }
    let s = model.sessions[ctx.session];
    let f = s.frame;
    let base = floor(f.cycle);
    let columns = clamp(body.width as i64 * 2, 2, 256);
    var values: f64[256]  = [0.0; 256];
    var have:   bool[256] = [false; 256];
    var low = 1e30;
    var high = -1e30;
    for e in f.events {
        if !panel_event(ctx, e) { continue; }
        let value, found = param_value(e, param);
        if !found { continue; }
        low = min(low, value);
        high = max(high, value);
        let first = clamp(((e.start - base) / 2.0 * columns) as! i64, 0, columns - 1);
        let last = clamp(((e.end - base) / 2.0 * columns) as! i64, first + 1, columns);
        for c in first..last { values[c] = value; have[c] = true; }
    }
    if high < low { panel_note(frame, body, theme, "not in this window"); return; }
    // Hold the last value across the gaps between events.
    var last = values[0];
    for c in columns {
        if have[c] { last = values[c]; } else { values[c] = last; }
    }
    let range = max(high - low, abs(high) * 0.01 + 0.000001);
    for c in columns { values[c] = 0.1 + (values[c] - low) / range * 0.9; }
    var label: u8[>..] = [];
    format(label, fixed_text(low, 2)[..], " – ", fixed_text(high, 2)[..]);
    let plot = loon::Rect { body.x, body.y, body.width, max(0, body.height - 1) };
    charts::area_history(frame, plot, values[..columns],
                         charts::AreaHistory { ground: style_text(theme), graded: true, scale: scale(theme), low: 0.17, high: 0.9, .. });
    put(frame, body, body.height - 1, label[..], style_dim(theme));
}
