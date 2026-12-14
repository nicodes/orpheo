namespace orpheo;

import loon;
import std;

// The master spectrum mirrored about the middle line, for a stage view.

fn panel_mirrored_spectrum(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let n = clamp(s.frame.band_count as i64, 0, MAX_BANDS);
    charts::mirrored_bars(frame, body, s.bars[..n], s.bars[..n],
                          charts::Bars { scale: scale(model.theme), low: 0.17, gap: 0, by_value: true, peak: color(model.theme.mark),
                                         ground: style_text(model.theme), .. });
}
