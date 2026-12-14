namespace orpheo;

import loon;
import std;

// The spectrum over time: one column per frame, newest at the right, low frequencies at the bottom, drawn straight
// from the session's ring (`Session.history_ring` over `Session.history`).

fn panel_spectrogram(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    charts::heat_ring(frame, body, s.history_ring, s.history[..],
                      charts::Heat { scale: scale(model.theme), low: QUIET_FLOOR, cutoff: 0.1, curve: 1.7, ground: style_text(model.theme), .. });
}
