namespace orpheo;

import loon;
import math;
import std;

// The events in the engine's window, one per line: when (in cycles from the start of the current cycle, which the
// first row names), which pattern, what it plays and its named parameters. The ones sounding now are marked ▶ and
// drawn in the accent colour; where none is, a "now" row stands between the events before and after the playhead.

fn panel_events_table(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let f = s.frame;
    let base = floor(f.cycle);
    var title: u8[>..] = [];
    format(title, "cycle ", base as! i64, " · times in cycles from its start · ▶ now");
    put(frame, body, 0, title[..], style_dim(theme));
    put(frame, body, 1, "  start end   pattern  plays    params", style_dim(theme));
    var row = 2;
    var sounding = false;
    for e in f.events {
        if panel_event(ctx, e) && f.running && e.start <= f.cycle && f.cycle < e.end { sounding = true; }
    }
    var placed = sounding || !f.running;
    for e in f.events {
        if row >= body.height { break; }
        if !panel_event(ctx, e) { continue; }
        if !placed && e.start > f.cycle {
            var mark: u8[>..] = [];
            format(mark, "▶ ", fixed_text(f.cycle - base, 2)[..], " now");
            put(frame, body, row, mark[..], style_accent(theme));
            row += 1;
            placed = true;
            if row >= body.height { break; }
        }
        let now = f.running && e.start <= f.cycle && f.cycle < e.end;
        var line: u8[>..] = [];
        line.append(if now { "▶ " } else { "  " });
        let start = fixed_text(e.start - base, 2);
        let end = fixed_text(e.end - base, 2);
        format(line, start[..]);
        pad_with(line, start.len, 6);
        format(line, end[..]);
        pad_with(line, end.len, 6);
        let owner = owner_pattern(s, e.pattern_line);
        let name = if owner >= 0 { s.patterns[owner].display[..] } else { "?" };
        line.append(name);
        pad_with(line, name.len, 9);
        var plays: u8[>..] = [];
        event_label(plays, e);
        line.append(plays[..]);
        pad_with(line, plays.len, 9);
        for p in e.params { format(line, param_name(p.param), "=", fixed_text(p.value, 2)[..], " "); }
        put(frame, body, row, line[..], if now { style_accent(theme) } else { style_text(theme) });
        row += 1;
    }
    if row == 2 { put(frame, body, 2, "  no events in this window", style_dim(theme)); row += 1; }
    // After the last event: the playhead is past every event shown.
    if !placed && row < body.height {
        var mark: u8[>..] = [];
        format(mark, "▶ ", fixed_text(f.cycle - base, 2)[..], " now");
        put(frame, body, row, mark[..], style_accent(theme));
    }
}
