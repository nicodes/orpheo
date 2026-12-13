namespace orpheo;

import loon;
import std;

// Loudness over the last frames as a filled area, newest at the right. At the Workspace level, every open file's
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
        charts::area_history(frame, body, values[LOUDNESS_POINTS - count..],
                             charts::AreaHistory { ground: style_text(theme), graded: true, scale: scale(theme), low: 0.17, high: 0.9, .. });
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
    charts::area_history(frame, body, values[LOUDNESS_POINTS - count..],
                         charts::AreaHistory { ground: style_text(theme), graded: true, scale: scale(theme), low: 0.17, high: 0.9, .. });
}
