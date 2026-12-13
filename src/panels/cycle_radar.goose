namespace orpheo;

import loon;
import math;
import std;

// The cycle as a clock face: one faint dotted ring per playing file at the Workspace level (one per pattern
// otherwise), a dot in the file's or pattern's colour per event at its place in the cycle, and the hand at the current
// position.

fn panel_cycle_radar(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    var dots: charts::PolarDot[..256] = [];
    var hand = -1.0;
    var rings = 1;
    if model.level == Level.Workspace {
        var ring = 0;
        for i in model.sessions.len {
            let s = model.sessions[i];
            if s.status != EngineStatus.Running || !s.frame.running { continue; }
            if hand < 0.0 { hand = fract(s.frame.cycle); }
            let base = floor(s.frame.cycle);
            for e in s.frame.events {
                if e.start >= base + 1.0 || dots.len >= 256 { continue; }
                dots.push(charts::PolarDot { ring, fract(e.start), pattern_color(theme, i) });
            }
            ring += 1;
        }
        rings = max(1, ring);
        if ring == 0 { panel_note(frame, body, theme, "nothing playing"); return; }
    } else {
        if !panel_has_data(model, frame, body, ctx) { return; }
        let s = model.sessions[ctx.session];
        hand = if s.frame.running { fract(s.frame.cycle) } else { -1.0 };
        let base = floor(s.frame.cycle);
        rings = max(1, s.patterns.len);
        for e in s.frame.events {
            if e.start >= base + 1.0 || dots.len >= 256 || !panel_event(ctx, e) { continue; }
            let owner = owner_pattern(s, e.pattern_line);
            dots.push(charts::PolarDot { max(0, owner), fract(e.start), pattern_color(theme, owner) });
        }
    }
    // Each ring as a faint dotted circle first, so the face reads as a clock before many events have played; the
    // events' dots are drawn over it.
    var face: charts::PolarDot[..256] = [];
    let marks = 24;
    for ring in rings {
        for k in marks {
            if face.len < 256 - dots.len { face.push(charts::PolarDot { ring, k / (marks as f64), color(theme.border) }); }
        }
    }
    for d in dots { face.push(d); }
    charts::polar(frame, body, face[..], if hand >= 0.0 { hand } else { 0.0 / 0.0 },
                  charts::Polar { rings: rings, hand: color(theme.accent), ground: style_text(theme), .. });
}
