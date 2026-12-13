namespace orpheo;

import loon;
import math;
import std;

// Where the sound sits between the speakers: each sounding event as a point, left to right by its pan, up by its
// gain, coloured by pattern; the master balance as a brighter point at the bottom.

fn panel_stereo_field(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let f = s.frame;
    let theme = model.theme;
    var points: charts::ScatterPoint[..MAX_EVENTS + 1] = [];
    for e in f.events {
        if !panel_event(ctx, e) { continue; }
        let pan, has_pan = param_value(e, Param.Pan);
        let gain, has_gain = param_value(e, Param.Gain);
        let x = if has_pan { pan * 2.0 - 1.0 } else { 0.0 };
        // Spread the events of one moment a little so they do not sit on one pixel.
        let y = (if has_gain { min(1.0, gain) } else { 0.8 }) * 2.0 - 1.0 - fract(e.start) * 0.3;
        points.push(charts::ScatterPoint { x, y, pattern_color(theme, owner_pattern(s, e.pattern_line)) });
    }
    let total = f.rms[0] + f.rms[1];
    if total > 0.0001 {
        points.push(charts::ScatterPoint { (f.rms[1] - f.rms[0]) / total, -0.95, color(theme.highlight) });
    }
    // Half-block pixels: big enough to see as points, two to a cell row.
    charts::scatter(frame, body, points[..], charts::Scatter { axis: color(theme.unlit), mode: loon::SurfaceMode.HalfBlock,
                                                               ground: style_text(theme), .. });
}
