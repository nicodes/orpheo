namespace orpheo;

import loon;
import math;
import std;

// The events in the engine's window in time order, one per line: when (in cycles from the start of the current cycle), which
// pattern, what it plays and its named parameters. The ones sounding now are marked ▶ and drawn in the accent colour.
// The panel's title names the cycle ("Events · cycle 2"), and below 5 rows also the playhead (", now 0.42"): the
// title costs no row and is never cut by the columns (see `events_title`). The rows go to events first; by the body's
// height:
//   5 rows or more  a legend row, the column header, the events, and a "now" row between the events before and after
//                   the playhead when none is sounding;
//   2 to 4 rows     the header, then the events;
//   1 row           one event.
// Every row is cut to the width with an ellipsis.

// The words the panel's title adds: the cycle shown, and where the body has no room for a "now" row, the playhead.
fn events_title(model: const Model&, session: i64, body_height: i64, out: u8[>..]&) {
    if session < 0 { return; }
    let s = model.sessions[session];
    if s.part >= 0 || s.status != EngineStatus.Running || s.frames == 0 { return; }
    let base = floor(s.frame.cycle);
    format(out, " · cycle ", base as! i64);
    if body_height < 5 { format(out, ", now ", fixed_text(s.frame.cycle - base, 2)[..]); }
}

fn panel_events_table(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let f = s.frame;
    let base = floor(f.cycle);
    let width: i64 = body.width;
    let titled = body.height >= 5;
    let headed = body.height >= 2;
    fn row_text(row: i64, text: const u8[:], style: loon::Style) {
        let fitted = fit_text(text, width);
        put(frame, body, row, fitted[..], style);
    }
    var row = 0;
    if titled {
        var title: u8[>..] = [];
        title.append("times in cycles from the cycle's start · ▶ now");
        row_text(0, title[..], style_dim(theme));
        row = 1;
    }
    if headed {
        var header: u8[>..] = [];
        header.append("  start end   pattern  plays    params");
        row_text(row, header[..], style_dim(theme));
        row += 1;
    }
    let first_event_row = row;
    var sounding = false;
    for e in f.events {
        if panel_event(ctx, e) && f.running && e.start <= f.cycle && f.cycle < e.end { sounding = true; }
    }
    // The "now" row only where there is room for it; otherwise the panel's title says where the playhead is.
    var placed = sounding || !f.running || !titled;
    fn now_row() {
        var mark: u8[>..] = [];
        format(mark, "▶ ", fixed_text(f.cycle - base, 2)[..], " now");
        row_text(row, mark[..], style_accent(theme));
        row += 1;
        placed = true;
    }
    // The events in time order, and from where they are listed: the first sounding one (or the first after the
    // playhead) kept in view, a third of the way down.
    var order: i64[>..] = [];
    for e, i in f.events {
        if !panel_event(ctx, e) { continue; }
        var at = order.len;
        order.push(i);
        while at > 0 && f.events[order[at - 1]].start > e.start {
            order[at] = order[at - 1];
            at -= 1;
        }
        order[at] = i;
    }
    var focus = order.len;
    for k in order.len {
        let e = f.events[order[k]];
        if e.end > f.cycle || e.start > f.cycle { focus = k; break; }
    }
    let rows: i64 = body.height - row - (if placed { 0 } else { 1 });
    // The wheel moves the list from there (see `events_scroll`).
    let skip = clamp(focus - rows / 3 + model.events_scroll, 0, max(0, order.len - rows));
    for k in order.len - skip {
        let e = f.events[order[skip + k]];
        if row >= body.height { break; }
        if !placed && e.start > f.cycle {
            now_row();
            if row >= body.height { break; }
        }
        let now = f.running && e.start <= f.cycle && f.cycle < e.end;
        // The times and parameters dim, the pattern and what it plays in full; the sounding event in the accent.
        var times: u8[>..] = [];
        times.append(if now { "▶ " } else { "  " });
        let start = fixed_text(e.start - base, 2);
        let end = fixed_text(e.end - base, 2);
        format(times, start[..]);
        pad_with(times, start.len, 6);
        format(times, end[..]);
        pad_with(times, end.len, 6);
        var middle: u8[>..] = [];
        let owner = owner_pattern(s, e.pattern_line);
        let name = if owner >= 0 { s.patterns[owner].display[..] } else { "?" };
        middle.append(name);
        pad_with(middle, name.len, 9);
        var plays: u8[>..] = [];
        event_label(plays, e);
        middle.append(plays[..]);
        pad_with(middle, plays.len, 9);
        var params: u8[>..] = [];
        for p in e.params { format(params, param_name(p.param), "=", fixed_text(p.value, 2)[..], " "); }
        let quiet = if now { style_accent(theme) } else { style_dim(theme) };
        let loud = if now { style_accent(theme) } else { style_text(theme) };
        var x = detail_events_part(frame, body, row, 0, times[..], quiet);
        x = detail_events_part(frame, body, row, x, middle[..], loud);
        detail_events_part(frame, body, row, x, params[..], quiet);
        // A click puts the caret on what played it.
        if ctx.session == model.current { zone(ctx, T_ELEMENT, event_spot(model, ctx.session, order[skip + k]), loon::Rect { body.x, body.y + row as i32, body.width, 1 }); }
        row += 1;
    }
    if row == first_event_row {
        if row < body.height { row_text(row, "  no events in this window", style_dim(theme)); }
        row += 1;
    }
    // After the last event: the playhead is past every event shown.
    if !placed && row < body.height { now_row(); }
}

// One part of a row from column `x`, in its own style, cut with an ellipsis where the width ends; the column after it
// (past the width once cut).
fn detail_events_part(frame: loon::Frame&, body: loon::Rect, row: i64, x: i64, part: const u8[:], style: loon::Style) -> i64 {
    let width: i64 = body.width;
    let room = width - x;
    if room <= 0 || part.len == 0 { return x; }
    let shown = loon::text_width(part);
    if shown <= room {
        put(frame, body, row, part, style, x);
        return x + shown;
    }
    let fitted = fit_text(part, room);
    put(frame, body, row, fitted[..], style, x);
    return width + 1;
}
