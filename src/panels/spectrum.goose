namespace orpheo;

import loon;
import std;

// The spectrum as bars with a column of space between them, each bar one colour by its own level (louder brighter),
// low frequencies at the left, smoothed with quiet falling peak marks: the whole mix (Session.bars), or
// at the Pattern level the focused pattern's own (Session.tap_bars) when the engine taps each pattern.

fn panel_spectrum(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let own = panel_pattern_sound(model, ctx);
    if own && !panel_pattern_audible(model, frame, body, ctx) { return; }
    let n = clamp(s.frame.band_count as i64, 0, MAX_BANDS);
    charts::level_bars(frame, body, if own { s.tap_bars[..n] } else { s.bars[..n] },
                       charts::Bars { scale: scale(model.theme), low: 0.17, pitch: 2, by_value: true, peak: color(model.theme.mark),
                                     ground: style_text(model.theme), .. });
}
