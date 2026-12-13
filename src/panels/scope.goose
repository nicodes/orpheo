namespace orpheo;

import loon;
import std;

// The latest samples as a trace about the centre line: the whole mix, or at the Pattern level the focused pattern's
// own when the engine taps each pattern.

fn panel_scope(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let own = panel_pattern_sound(model, ctx);
    if own && !panel_pattern_audible(model, frame, body, ctx) { return; }
    let samples = if own { s.tap.samples[..] } else { s.frame.samples[..clamp(s.frame.sample_count as i64, 0, MAX_SAMPLES)] };
    // Quiet sound is brought up to fill the height, so its shape shows; the zero line is barely there.
    charts::trace(frame, body, samples, charts::Trace { color: color(model.theme.accent), axis: color(model.theme.unlit),
                                                        ground: style_text(model.theme), gain: charts::auto_gain(samples), .. });
}
