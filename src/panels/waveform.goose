namespace orpheo;

import loon;
import math;
import std;

// The latest samples as a filled envelope at eighth-of-a-cell resolution, brought up to fill the height, with a
// playhead at the position in the cycle.

fn panel_waveform(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let samples = s.frame.samples[..clamp(s.frame.sample_count as i64, 0, MAX_SAMPLES)];
    let theme = model.theme;
    charts::envelope(frame, body, samples, if s.frame.running { fract(s.frame.cycle) } else { -1.0 },
                     charts::Envelope { fill: signal_color(theme, 4.0 / 6.0), edge: color(theme.accent), playhead: color(theme.highlight),
                                        ground: style_text(theme), gain: charts::auto_gain(samples) });
}
