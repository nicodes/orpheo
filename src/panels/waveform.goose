namespace orpheo;

import loon;
import math;
import std;

// The latest samples as a braille waveform, brought up to fill the height, each column coloured by its loudness on the
// signal scale over a thin centre line, with the playhead at the position in the cycle.

fn panel_waveform(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let samples = s.frame.samples[..clamp(s.frame.sample_count as i64, 0, MAX_SAMPLES)];
    let theme = model.theme;
    charts::wave(frame, body, samples, if s.frame.running { fract(s.frame.cycle) } else { -1.0 },
                 charts::Wave { scale: scale(theme), axis: color(theme.border), playhead: color(theme.highlight), ground: style_text(theme),
                                gain: charts::auto_gain(samples), .. });
}
