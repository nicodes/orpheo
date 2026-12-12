namespace orpheo;

import loon;
import math;
import std;

// The events in the engine's window, one per line: when (in cycles from the start of the current cycle), which
// pattern, what it plays and its named parameters. The ones sounding now are marked.

fn panel_events_table(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if !panel_has_data(model, frame, body, ctx) { return; }
    let s = model.sessions[ctx.session];
    let f = s.frame;
    let base = floor(f.cycle);
    put(frame, body, 0, "  start end   pattern  plays    params", style_dim(theme));
    var row = 1;
    for e in f.events {
        if row >= body.height { break; }
        if !panel_event(ctx, e) { continue; }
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
    if row == 1 { put(frame, body, 1, "  no events in this window", style_dim(theme)); }
}
