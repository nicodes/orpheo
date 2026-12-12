namespace orpheo;

import loon;
import std;

// The engine of each open file at the Workspace level, or of the current file: its name and version, state, round
// trip time and memory.

fn detail_health_line(model: const Model&, s: const Session&, out: u8[>..]&) {
    format(out, s.caps.name[..], " ", status_name(s.status));
    if s.status == EngineStatus.Running && s.frames > 0 {
        format(out, " · rtt ", fixed_text(s.frame.rtt_ms, 2)[..], " ms · ", fixed_text(s.frame.memory_mb, 1)[..], " MB");
    }
}

fn panel_engine_health(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if model.level == Level.Workspace {
        if model.sessions.len == 0 { put(frame, body, 0, "No engines: open a file to start one.", style_dim(theme)); return; }
        for i in model.sessions.len {
            if i >= body.height { break; }
            let s = model.sessions[i];
            var line: u8[>..] = [];
            format(line, s.name[..], ": ");
            detail_health_line(model, s, line);
            put(frame, body, i, line[..], if s.status == EngineStatus.Running { style_text(theme) } else { style_dim(theme) });
        }
        return;
    }
    if ctx.session < 0 { panel_note(frame, body, theme, "no file open"); return; }
    let s = model.sessions[ctx.session];
    var line: u8[>..] = [];
    detail_health_line(model, s, line);
    put(frame, body, 0, line[..], style_text(theme));
    put(frame, body, 1, s.version[..], style_dim(theme));
}
