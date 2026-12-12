namespace orpheo;

import loon;
import std;

// The master output's latest samples as a trace about the centre line.

fn panel_scope(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let samples = s.frame.samples[..clamp(s.frame.sample_count as i64, 0, MAX_SAMPLES)];
    charts::trace(frame, body, samples, charts::Trace { color: color(model.theme.accent), axis: color(model.theme.border),
                                                            ground: style_text(model.theme), .. });
}
