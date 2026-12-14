namespace orpheo;

import loon;
import std;

// One strip per pattern of the file, a row each: a marker for the focused one, the pattern's name, its state in a word
// (playing, silent, muted, solo, or silent while another is soloed), and a lane showing the events it plays in the
// current cycle, left to right, with the playhead. A muted or silenced pattern's lane is dimmed. The caption
// (`pattern_strips_caption`) says what the lane is. Up and Down move the focus while the strips have it.

// What the lanes show, for the panel's label.
fn pattern_strips_caption() -> const u8[:] { return "this cycle's events · ▏ now"; }

// The pattern on the body's first row: the list scrolls to keep the focused one in view. A click on row r is pattern
// `first + r` (update.goose).
fn pattern_strips_first(s: const Session&, body: loon::Rect) -> i64 { return max(0, pattern_index(s, s.focus_pattern) - body.height + 1); }

fn panel_pattern_strips(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if ctx.session < 0 { put(frame, body, 0, "No file open.", style_dim(theme)); return; }
    let s = model.sessions[ctx.session];
    if s.patterns.len == 0 {
        put(frame, body, 0, "No patterns: start a line with $: or name: to make one.", style_dim(theme));
        return;
    }
    var name_width: i64 = 4;
    for p in s.patterns { name_width = max(name_width, loon::text_width(p.display[..])); }
    name_width = min(name_width, 12);
    let state_width: i64 = 8;
    let first = pattern_strips_first(s, body);
    let cycle = s.frame.cycle;
    let base = floor(cycle);
    let playing = s.status == EngineStatus.Running && s.frame.running;
    var soloing = false;
    for p in s.patterns { if p.soloed { soloing = true; } }
    for row in body.height as i64 {
        let i = first + row;
        if i >= s.patterns.len { break; }
        let p = s.patterns[i];
        let focused = p.id == s.focus_pattern;
        let y = body.y + row as i32;
        let silenced = p.span.muted || (soloing && !p.soloed);
        let sounding = playing && !silenced && p.traits.activity > 0.05;
        // The row picks the pattern (a second click goes into it).
        let line = loon::Rect { body.x, y, body.width, 1 };
        zone(ctx, T_PATTERN, i, line);
        if !focused && hovered(model, T_PATTERN, i) { loon::fill(frame, line, loon::Style { fg: color(theme.text), bg: color(theme.unlit), .. }); }
        put(frame, body, row, if focused { "›" } else { " " }, style_accent(theme));
        let name = fit_text(p.display[..], name_width);
        put(frame, body, row, name[..], if focused { style_accent(theme) } else if silenced { style_dim(theme) } else { style_text(theme) }, 2);
        // The state: a word, and the soloed one as a badge so it stands out whatever the terminal shows.
        let state_x = 2 + name_width + 2;
        if p.soloed {
            put(frame, body, row, " SOLO ", loon::Style { fg: color(theme.ground), bg: color(theme.accent), .. }, state_x);
        } else {
            let word = if p.span.muted { "muted" } else if soloing { "silent" } else if sounding { "playing" } else if playing { "resting" } else { "—" };
            let style = if sounding {
                loon::Style { fg: signal_color(theme, 0.5 + 0.5 * p.traits.activity), bg: color(theme.ground), .. }
            } else { style_dim(theme) };
            put(frame, body, row, word, style, state_x);
        }
        let lane_x = state_x + state_width;
        let lane = loon::Rect { body.x + lane_x as i32, y, max(0, body.width - lane_x as i32), 1 };
        if lane.width <= 0 { continue; }
        var blocks: charts::GridBlock[..MAX_EVENTS] = [];
        if playing && p.eval_line > 0 {
            let own = pattern_color(theme, i);
            for e in s.frame.events {
                if e.pattern_line != p.eval_line || e.start >= base + 1.0 || e.end <= base { continue; }
                let now = e.start <= cycle && cycle < e.end;
                var tint = own;
                if silenced { tint = color(theme.border); }
                else if now { tint = if theme.stepped { color(theme.highlight) } else { charts::mix(own, theme.highlight, 0.55) }; }
                blocks.push(charts::GridBlock { start: e.start - base, length: e.end - e.start, row: 0, color: tint });
            }
        }
        charts::blocks(frame, lane, blocks[..], if playing { cycle - base } else { -1.0 },
                       charts::BlockGrid { start: 0.0, span: 1.0, rows: 1, every: 0.25, grid: color(theme.unlit),
                                           playhead: color(theme.highlight), ground: style_text(theme), .. });
    }
}
