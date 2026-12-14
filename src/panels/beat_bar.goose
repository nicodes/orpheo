namespace orpheo;

import loon;
import math;
import std;

// The cycle's sixteen steps on one calm row, in four beats set apart by a space: steps still to come as faint lines,
// the steps already played this cycle in the low end of the signal scale (a beat's first step a little brighter), the
// step sounding now as a bright block. Under it, where there is a row, which beat it is. The tempo's figures and the
// state on the top line lead; this only keeps time.

let BEATS = 4;
let SUBDIVISIONS = 4;

fn panel_beat_bar(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if ctx.session < 0 { panel_note(frame, body, theme, "no file open"); return; }
    let s = model.sessions[ctx.session];
    let running = s.status == EngineStatus.Running && s.frame.running;
    let phase = if running { fract(s.frame.cycle) } else { 0.0 };
    let steps = BEATS * SUBDIVISIONS;
    let lit = (phase * steps) as! i64;
    // The row: in the middle of a three-row strip (level with the tempo's figures), else the first.
    let row = if body.height >= 3 { 1 } else { 0 };
    // Each step's width: the row less a space between beats, shared evenly, at most four columns a step.
    let width: i64 = body.width;
    let span = clamp((width - (BEATS - 1)) / steps, 1, 4);
    let ground = theme.ground;
    for i in steps {
        let beat = i / SUBDIVISIONS;
        let x = beat * (SUBDIVISIONS * span + 1) + (i % SUBDIVISIONS) * span;
        if x + span > width { break; }
        let on_beat = i % SUBDIVISIONS == 0;
        var glyph = "─";
        var fg = if on_beat { theme.dim } else { theme.border };
        var ink = color(fg);
        if running && i == lit {
            glyph = "█";
            ink = color(theme.highlight);
        } else if running && i < lit {
            glyph = "━";
            ink = signal_color(theme, if on_beat { 0.42 } else { 0.3 });
        }
        var cell: u8[>..] = [];
        // A step one column narrower than its share, so the steps read as separate.
        let drawn = if span >= 3 { span - 1 } else { span };
        for k in drawn { cell.append(glyph); }
        put(frame, body, row, cell[..], loon::Style { fg: ink, bg: color(ground), .. }, x);
    }
    if body.height >= 2 {
        var text: u8[>..] = [];
        if running { format(text, "beat ", lit / SUBDIVISIONS + 1, " of ", BEATS); }
        // Silent: the top line and the largest chart say which key plays it.
        else { text.append(if s.status == EngineStatus.Running { "silent" } else { status_name(s.status) }); }
        put(frame, body, row + 1, text[..], style_dim(theme));
    }
}
