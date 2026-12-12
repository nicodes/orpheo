namespace orpheo;

import loon;
import std;

// Left and right levels: RMS as the bar, peak as the mark, on a decibel scale from -60 dB.

fn detail_meter_position(level: f64) -> f64 { return clamp((decibels(level) + 60.0) / 60.0, 0.0, 1.0); }

fn panel_level_meters(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let theme = model.theme;
    let channels = ["L", "R"];
    let rows = max(1, body.height / 2);
    for side in 2 {
        let y = body.y + (side * rows) as i32;
        if y >= body.y + body.height { break; }
        loon::text(frame, body, body.x, y, channels[side], style_dim(theme));
        var db: u8[>..] = [];
        format(db, fixed_text(decibels(s.frame.peak[side]), 0)[..], " dB");
        let label_width: i32 = 8;
        let bar = loon::Rect { body.x + 2, y, max(0, body.width - 2 - label_width), min(rows, body.y + body.height - y) };
        charts::meter(frame, bar, detail_meter_position(s.frame.rms[side]), detail_meter_position(s.frame.peak[side]),
                      charts::Meter { scale: scale(theme), track: color(theme.unlit), peak: color(theme.text), ground: style_text(theme), .. });
        loon::text(frame, body, body.x + body.width - label_width + 1, y, db[..], style_dim(theme));
    }
}
