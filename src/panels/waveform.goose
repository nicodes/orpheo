namespace orpheo;

import loon;
import math;
import std;

// The latest samples as a filled envelope, with a playhead at the position in the cycle.

fn panel_waveform(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    var samples: f64[MAX_SAMPLES] = [0.0; MAX_SAMPLES];
    let n = to_f64(s.frame.samples[..], s.frame.sample_count, samples[..]);
    let theme = model.theme;
    charts::envelope(frame, body, samples[..n], if s.frame.running { fract(s.frame.cycle) } else { -1.0 },
                     charts::Envelope { fill: signal_color(theme, 0.55), edge: color(theme.accent), playhead: color(theme.highlight),
                                        ground: style_text(theme) });
}
