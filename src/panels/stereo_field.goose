namespace orpheo;

import loon;
import math;
import std;

// Where the sound sits between the speakers, as a goniometer's dot field in braille: each sample a dot, across by the
// difference of the two sides and up by their sum, so a sound in the middle stands as an upright line, one to the left
// or right leans that way, and a wide one spreads. Where the engine taps each pattern, each pattern's own samples are
// placed by its pan, in its colour; otherwise the mix's samples by the balance of its two channels. A faint upright
// line marks the middle.

fn panel_stereo_field(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let f = s.frame;
    let theme = model.theme;
    var points: charts::ScatterPoint[..MAX_TAPS * MAX_SAMPLES + MAX_SAMPLES] = [];
    // The dots before scaling, then the scale that brings the loudest near the edge.
    var largest = 0.0;
    fn place(samples: const f32[:], pan: f64, ink: loon::Color) {
        let angle = clamp(pan, 0.0, 1.0) * PI / 2.0;
        let left = cos(angle);
        let right = sin(angle);
        for v in samples {
            let sample: f64 = v;
            let l = sample * left;
            let r = sample * right;
            let x = r - l;
            let y = l + r;
            largest = max(largest, max(abs(x), abs(y)));
            points.push(charts::ScatterPoint { x, y, ink });
        }
    }
    var tapped = false;
    if s.caps.telemetry.pattern_audio {
        for tap in f.taps {
            let owner = owner_pattern(s, tap.pattern_line);
            if owner < 0 { continue; }
            if model.level == Level.Pattern && ctx.pattern >= 0 && owner != ctx.pattern { continue; }
            // The pattern's pan from its latest event, the middle when it has none.
            var pan = 0.5;
            for e in f.events {
                if e.pattern_line != tap.pattern_line { continue; }
                let value, has = param_value(e, Param.Pan);
                if has { pan = value; }
            }
            place(tap.samples[..], pan, pattern_color(theme, owner));
            tapped = true;
        }
    }
    if !tapped {
        let total = f.rms[0] + f.rms[1];
        let balance = if total > 0.0001 { (f.rms[1] - f.rms[0]) / total } else { 0.0 };
        place(f.samples[..clamp(f.sample_count as i64, 0, MAX_SAMPLES)], (balance + 1.0) / 2.0, color(theme.accent));
    }
    let gain = if largest > 0.0 { clamp(0.9 / largest, 1.0, 8.0) } else { 1.0 };
    for &p in points {
        p.x *= gain;
        p.y *= gain;
    }
    charts::scatter(frame, body, points[..], charts::Scatter { axis: color(theme.border), mode: loon::SurfaceMode.Braille,
                                                               ground: style_text(theme), .. });
}
