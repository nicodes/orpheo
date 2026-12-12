namespace orpheo;

import loon;
import std;

// The master spectrum as bars, low frequencies at the left, with falling peak marks.

fn detail_bands(s: const Session&, values: f64[:], peaks: f64[:]) -> i64 {
    let n = to_f64(s.frame.bands[..], s.frame.band_count, values);
    to_f64(s.peaks[..], s.frame.band_count, peaks);
    return n;
}

fn panel_spectrum(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    if !panel_has_data(model, frame, body, ctx) { return; }
    var values: f64[MAX_BANDS] = [0.0; MAX_BANDS];
    var peaks:  f64[MAX_BANDS] = [0.0; MAX_BANDS];
    let n = detail_bands(model.sessions[ctx.session], values[..], peaks[..]);
    charts::bars(frame, body, values[..n], peaks[..n],
                 charts::Bars { scale: scale(model.theme), peak: color(model.theme.text), ground: style_text(model.theme), .. });
}
