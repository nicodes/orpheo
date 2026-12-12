namespace orpheo;

import loon;
import std;

// The master spectrum as bars, low frequencies at the left, smoothed with falling peak marks (Session.bars).

fn panel_spectrum(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let n = clamp(s.frame.band_count as i64, 0, MAX_BANDS);
    charts::level_bars(frame, body, s.bars[..n],
                       charts::Bars { scale: scale(model.theme), peak: color(model.theme.text), ground: style_text(model.theme), .. });
}
