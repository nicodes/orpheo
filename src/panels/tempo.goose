namespace orpheo;

import loon;
import math;
import std;

// The tempo in big figures, in beats per minute (four beats to a cycle), with the same tempo in cycles per second and
// the cycle and beat beside or under them; plain text when there is no room. Both numbers come from one value, the
// engine's clock while it reports one and the tempo it last announced otherwise, so they always agree.

// The tempo of a session in cycles per second, or 0 when it has none.
fn session_cps(s: const Session&) -> f64 {
    if s.frame.cps > 0.0 { return s.frame.cps; }
    return if s.tempo > 0.0 { s.tempo / 240.0 } else { 0.0 };
}

// Beats per minute as figures: whole when whole, else to one decimal.
fn bpm_text(bpm: f64) -> u8[>..] {
    var out: u8[>..] = [];
    let rounded = floor(bpm + 0.5);
    if abs(bpm - rounded) < 0.05 { format_flt(out, rounded, 0); } else { format_flt(out, bpm, 1); }
    return out;
}

// The tempo in big figures in the accent, "bpm" after them, and beside them (or under them, when narrow) the cycle
// and beat and the rate in cycles a second.
fn panel_tempo(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if ctx.session < 0 { panel_note(frame, body, theme, "no file open"); return; }
    let s = model.sessions[ctx.session];
    let cps = session_cps(s);
    if !(cps > 0.0) {
        if s.status == EngineStatus.Running && never_played(s) { put(frame, body, body.height / 2, "no tempo yet", style_dim(theme)); }
        else { panel_note(frame, body, theme, "no tempo yet"); }
        return;
    }
    let figures = bpm_text(cps * 240.0);
    let running = s.frame.running;
    // The figures open the tempo prompt on a click; the wheel nudges the tempo (Shift by ten).
    zone(ctx, T_TEMPO, 0, body, pointer::CLICK | pointer::WHEEL);
    var detail: u8[>..] = [];
    var short:  u8[>..] = [];
    if running {
        let cycle = s.frame.cycle;
        let beat = (floor(fract(cycle) * 4.0) as i64) + 1;
        format(detail, "cycle ", floor(cycle) as i64, "  beat ", beat, "/4");
        format(short, "cycle ", floor(cycle) as i64, " · ", beat, "/4");
    } else {
        detail.append(if s.status == EngineStatus.Running { "silent" } else { status_name(s.status) });
        short.append(detail[..]);
    }
    var rate: u8[>..] = [];
    format(rate, fixed_text(cps, 3)[..], " cps");
    let options = charts::Digits { color: if running { color(theme.accent) } else { color(theme.dim) }, unit: style_dim(theme),
                                   ground: style_text(theme), .. };
    let detail_style = if running { style_text(theme) } else { style_dim(theme) };
    let wide = max(loon::text_width(detail[..]), loon::text_width(rate[..]));
    let beside = detail_figures_area(body, figures[..]);
    let _size, used = charts::digits_layout(beside, figures[..], "bpm");
    if used + 2 + wide <= body.width {
        charts::digits(frame, beside, figures[..], "bpm", options);
        put(frame, body, 0, detail[..], detail_style, used + 2);
        put(frame, body, 1, rate[..], style_dim(theme), used + 2);
        // − and + beside the figures, a beat a minute at a time.
        if body.height >= 3 && used + 2 + 8 <= body.width {
            let x = body.x + used as i32 + 2;
            let w = panel_chip(model, frame, ctx, x, body.y + 2, "−", T_TEMPO_DOWN);
            panel_chip(model, frame, ctx, x + w + 1, body.y + 2, "+", T_TEMPO_UP);
        }
        return;
    }
    if body.height < 2 {
        charts::digits(frame, beside, figures[..], "bpm", options);
        return;
    }
    let top = detail_figures_area(loon::Rect { body.x, body.y, body.width, body.height - 1 }, figures[..]);
    charts::digits(frame, top, figures[..], "bpm", options);
    let under = if loon::text_width(detail[..]) <= body.width { detail[..] } else { short[..] };
    put(frame, body, top.height, under, detail_style);
}

// The top of `area` the figures are drawn in: the largest figures that still have room for the unit beside them,
// one row of plain text when none do, so the number never shows without "bpm".
fn detail_figures_area(area: loon::Rect, figures: const u8[:]) -> loon::Rect {
    if charts::digits_fit(area, figures, "bpm") {
        let size, _used = charts::digits_layout(area, figures, "bpm");
        return loon::Rect { area.x, area.y, area.width, if size == 2 { 5 } else { 3 } };
    }
    if area.height >= 3 && charts::digits_fit(loon::Rect { area.x, area.y, area.width, 3 }, figures, "bpm") {
        return loon::Rect { area.x, area.y, area.width, 3 };
    }
    return loon::Rect { area.x, area.y, area.width, min(area.height, 1) };
}
