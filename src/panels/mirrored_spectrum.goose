namespace orpheo;

import loon;
import std;

// The master spectrum mirrored about the middle line, for a stage view.

fn panel_mirrored_spectrum(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    if !panel_has_data(model, frame, body, ctx) { return; }
    var values: f64[MAX_BANDS] = [0.0; MAX_BANDS];
    var peaks:  f64[MAX_BANDS] = [0.0; MAX_BANDS];
    let n = detail_bands(model.sessions[ctx.session], values[..], peaks[..]);
    charts::mirrored_bars(frame, body, values[..n], peaks[..n],
                          charts::Bars { scale: scale(model.theme), gap: 0, peak: color(model.theme.text),
                                         ground: style_text(model.theme), .. });
}
