namespace orpheo;

import loon;
import std;

// The master output's latest samples as a trace about the centre line.

fn panel_scope(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    var samples: f64[MAX_SAMPLES] = [0.0; MAX_SAMPLES];
    let n = to_f64(s.frame.samples[..], s.frame.sample_count, samples[..]);
    charts::trace(frame, body, samples[..n], charts::Trace { color: color(model.theme.accent), axis: color(model.theme.border),
                                                            ground: style_text(model.theme), .. });
}
