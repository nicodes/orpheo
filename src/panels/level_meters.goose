namespace orpheo;

import loon;
import std;

// Left and right levels: RMS as the bar, peak as the mark, on a decibel scale from -60 dB. At the Pattern level, when the
// engine taps each pattern, one meter of the focused pattern's own level.

fn detail_meter_position(level: f64) -> f64 { return clamp((decibels(level) + 60.0) / 60.0, 0.0, 1.0); }

fn panel_level_meters(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let theme = model.theme;
    if panel_pattern_sound(model, ctx) {
        if !panel_pattern_audible(model, frame, body, ctx) { return; }
        detail_meter_row(frame, body, body.y + (body.height - 1) / 2, 1, "P", s.tap.rms, s.tap.peak, theme);
        return;
    }
    let channels = ["L", "R"];
    let rows = max(1, body.height / 2);
    for side in 2 {
        let y = body.y + (side * rows) as i32;
        if y >= body.y + body.height { break; }
        // One row a channel, in the middle of its share: a thin bar reads as a meter, a tall one as a box.
        detail_meter_row(frame, body, y + (rows - 1) / 2, 1, channels[side], s.frame.rms[side],
                         s.frame.peak[side], theme);
    }
}

fn detail_meter_row(frame: loon::Frame&, body: loon::Rect, y: i32, rows: i64, name: const u8[:], rms: f64, peak: f64,
                    theme: const Theme&) {
    loon::text(frame, body, body.x, y, name, style_dim(theme));
    var db: u8[>..] = [];
    format(db, fixed_text(decibels(peak), 0)[..], " dB");
    let label_width: i32 = 8;
    let bar = loon::Rect { body.x + 2, y, max(0, body.width - 2 - label_width), rows as i32 };
    charts::meter(frame, bar, detail_meter_position(rms), detail_meter_position(peak),
                  charts::Meter { scale: scale(theme), low: QUIET_FLOOR, track: color(theme.unlit), peak: color(theme.text), ground: style_text(theme), .. });
    loon::text(frame, body, body.x + body.width - label_width + 1, y, db[..], style_dim(theme));
}
