namespace orpheo;

import loon;
import math;
import std;

// The cycle's sixteen steps on one calm row, in four beats set apart by a space, each the same mark: faint for steps
// still to come, dim for the steps already played this cycle, bright for the step sounding now. Under it, where there is a row, which beat it is. The tempo's figures and the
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
        // One mark for every step; only its brightness says coming (faint), played (dim) or now (bright).
        // Without colour (monochrome) brightness cannot show, so there the step now is a block and coming steps thin.
        let glyph = if !look_by_glyph(theme) { "━" } else if running && i == lit { "█" } else if running && i < lit { "━" } else { "─" };
        let ink = if running && i == lit { color(theme.highlight) }
                  else if running && i < lit { color(theme.dim) }
                  else { charts::mix(color(theme.dim), theme.ground, 0.65) };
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
