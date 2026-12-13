namespace orpheo;

import loon;
import math;
import std;

// The beats of the current cycle as lights, the current one lit, with the cycle's progress as text under them.

let BEATS = 4;
let SUBDIVISIONS = 4;

fn panel_beat_bar(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if ctx.session < 0 { panel_note(frame, body, theme, "no file open"); return; }
    let s = model.sessions[ctx.session];
    let running = s.status == EngineStatus.Running && s.frame.running;
    let phase = if running { fract(s.frame.cycle) } else { 0.0 };
    var levels: f64[BEATS * SUBDIVISIONS] = [0.0; BEATS * SUBDIVISIONS];
    let lit = (phase * BEATS * SUBDIVISIONS) as! i64;
    for i in BEATS * SUBDIVISIONS {
        let on_beat = i % SUBDIVISIONS == 0;
        levels[i] = if !running { 0.0 } else if i == lit { 1.0 } else if i < lit { if on_beat { 0.55 } else { 0.3 } }
                    else { 0.0 };
    }
    let lights = loon::Rect { body.x, body.y, body.width, min(2, body.height) };
    charts::segments(frame, lights, levels[..], charts::Segments { scale: scale(theme), unlit: color(theme.unlit), gap: 1,
                                                                    ground: style_text(theme), shades: look_by_glyph(theme) });
    if body.height >= 3 {
        var text: u8[>..] = [];
        if running { format(text, "beat ", lit / SUBDIVISIONS + 1, " of ", BEATS, " · ", (phase * 100.0) as! i64, "%"); }
        else if s.status == EngineStatus.Running {
            // The engine is up but its clock is not going: nothing was evaluated yet, or it was hushed. The longest
            // form that fits.
            let key = command_key(config_bindings(model.config), Command.Evaluate);
            let long = str("not playing · ", key[..], " plays the code");
            let short = str(key[..], " plays");
            text.append(if loon::text_width(long[..]) <= body.width { long[..] } else if loon::text_width(short[..]) <= body.width { short[..] } else { "silent" });
        } else {
            let key = command_key(config_bindings(model.config), Command.ToggleEngine);
            let long = str("engine ", status_name(s.status), " · ", key[..], " starts it");
            text.append(if loon::text_width(long[..]) <= body.width { long[..] } else { status_name(s.status) });
        }
        put(frame, body, body.height - 1, text[..], style_dim(theme));
    }
}
