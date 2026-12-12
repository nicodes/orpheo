namespace orpheo;

import loon;
import math;
import std;

// The tempo in big figures, with the cycle number and beat beside it, or as text when there is no room.

fn panel_tempo(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if ctx.session < 0 { panel_note(frame, body, theme, "no file open"); return; }
    let s = model.sessions[ctx.session];
    let bpm = if s.tempo > 0.0 { s.tempo } else { s.frame.cps * 240.0 };
    var figures: u8[>..] = [];
    format_flt(figures, bpm, 0);
    let used = charts::digits(frame, body, figures[..], "bpm",
                              charts::Digits { color: color(theme.text), unit: style_dim(theme), ground: style_text(theme) });
    var detail: u8[>..] = [];
    // The short form is cycle.beat, as a musician counts bars.
    var short: u8[>..] = [];
    if s.frame.running {
        let cycle = s.frame.cycle;
        let beat = (floor(fract(cycle) * 4.0) as i64) + 1;
        format(detail, "cycle ", floor(cycle) as i64, "  beat ", beat, "/4");
        format(short, floor(cycle) as i64, ".", beat);
    } else {
        detail.append(if s.status == EngineStatus.Running { "silent" } else { status_name(s.status) });
    }
    var cps: u8[>..] = [];
    format(cps, fixed_text(s.frame.cps, 3)[..], " cps");
    // Beside the figures when they leave room, else underneath.
    let x = used + 2;
    if x + loon::text_width(detail[..]) <= body.width {
        put(frame, body, 0, detail[..], if s.frame.running { style_accent(theme) } else { style_dim(theme) }, x);
        put(frame, body, 1, cps[..], style_dim(theme), x);
    } else if short.len > 0 && x + short.len <= body.width {
        put(frame, body, 0, short[..], style_accent(theme), x);
    } else if body.height >= 4 {
        put(frame, body, body.height - 1, detail[..], if s.frame.running { style_accent(theme) } else { style_dim(theme) });
    }
}
