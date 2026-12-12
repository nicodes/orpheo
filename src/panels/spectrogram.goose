namespace orpheo;

import loon;
import std;

// The spectrum over time: one column per frame, newest at the right, low frequencies at the bottom.
//
// The history lives in the session as a fixed ring (`Session.history`), because `charts::HeatMap` is a root struct and
// cannot be an element of the sessions array; it is copied into a HeatMap to draw.

fn panel_spectrogram(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let rows = max(1, s.frame.band_count);
    var map = charts::HeatMap { .. };
    if !charts::heat_begin(map, rows, HISTORY_COLUMNS) { return; }
    var column: f64[MAX_BANDS] = [0.0; MAX_BANDS];
    let count = s.history_count;
    for age in count {
        let slot = ((s.history_next - count + age) % HISTORY_COLUMNS + HISTORY_COLUMNS) % HISTORY_COLUMNS;
        // Row 0 of a heat map column is drawn at the top: put the highest band there.
        for b in rows { column[b] = s.history[slot * MAX_BANDS + (rows - 1 - b)]; }
        charts::heat_push(map, column[..rows]);
    }
    charts::heat_map(frame, body, map, charts::Heat { scale: scale(model.theme), cutoff: 0.08, ground: style_text(model.theme), .. });
}
