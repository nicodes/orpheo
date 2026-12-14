namespace orpheo;

import loon;
import std;

// Loudness over the last frames as a filled area, newest at the right, each column coloured by its own loudness. The
// height follows the range shown (at least a quarter of the meter's), so a steady loop still shows its rise and fall. At the Workspace level, every open file's
// latest loudness is summed, so the chart is of the whole room; at the Pattern level, when the engine taps each pattern,
// it is the focused pattern's own (Session.tap_loudness, started when the pattern was focused).

fn panel_loudness_history(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    var values: f64[LOUDNESS_POINTS] = [0.0; LOUDNESS_POINTS];
    var count = 0;
    var any = false;
    if panel_pattern_sound(model, ctx) {
        if !panel_has_data(model, frame, body, ctx) || !panel_pattern_audible(model, frame, body, ctx) { return; }
        let s = model.sessions[ctx.session];
        count = s.tap_loudness_count;
        for k in count {
            let slot = ((s.tap_loudness_next - count + k) % LOUDNESS_POINTS + LOUDNESS_POINTS) % LOUDNESS_POINTS;
            values[LOUDNESS_POINTS - count + k] = detail_meter_position(s.tap_loudness[slot]);
        }
        detail_loudness_area(frame, body, theme, values[LOUDNESS_POINTS - count..]);
        return;
    }
    for i in model.sessions.len {
        let s = model.sessions[i];
        if model.level != Level.Workspace && i != ctx.session { continue; }
        if s.loudness_count == 0 { continue; }
        any = true;
        count = max(count, s.loudness_count);
        for k in s.loudness_count {
            let slot = ((s.loudness_next - s.loudness_count + k) % LOUDNESS_POINTS + LOUDNESS_POINTS) % LOUDNESS_POINTS;
            let at = LOUDNESS_POINTS - s.loudness_count + k;
            values[at] += detail_meter_position(s.loudness[slot]);
        }
    }
    if !any { panel_note(frame, body, theme, "no signal yet"); return; }
    for &v in values { if v > 1.0 { v = 1.0; } }
    detail_loudness_area(frame, body, theme, values[LOUDNESS_POINTS - count..]);
}

fn detail_loudness_area(frame: loon::Frame&, body: loon::Rect, theme: const Theme&, values: f64[:]) {
    var low = 1.0;
    var high = 0.0;
    for v in values { low = min(low, v); high = max(high, v); }
    if values.len == 0 || !(high >= low) { return; }
    // The range shown: the values' own, widened to a quarter of the meter, a little room above and below.
    let span = max(0.25, high - low);
    let floor_at = max(0.0, (low + high) / 2.0 - span / 2.0 - 0.04);
    let top = floor_at + span + 0.08;
    var shown: f64[LOUDNESS_POINTS] = [0.0; LOUDNESS_POINTS];
    for v, i in values { shown[i] = clamp((v - floor_at) / (top - floor_at), 0.0, 1.0); }
    charts::area_history(frame, body, shown[..values.len],
                         charts::AreaHistory { ground: style_text(theme), graded: true, scale: scale(theme), low: 0.17, high: 0.95,
                                               by_value: true, .. });
}
