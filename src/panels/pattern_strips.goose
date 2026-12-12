namespace orpheo;

import loon;
import std;

// One strip per pattern of the file: its name and state, an activity light, and a lane of the steps it plays in the
// current cycle. The focused pattern is marked; Up and Down move it while the strips have the focus.

fn panel_pattern_strips(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if ctx.session < 0 { put(frame, body, 0, "No file open.", style_dim(theme)); return; }
    let s = model.sessions[ctx.session];
    if s.patterns.len == 0 {
        put(frame, body, 0, "No patterns: start a line with $: or name: to make one.", style_dim(theme));
        return;
    }
    let name_width: i32 = 12;
    let first = max(0, pattern_index(s, s.focus_pattern) - body.height + 1);
    let cycle = s.frame.cycle;
    let base = floor(cycle);
    for row in body.height as i64 {
        let i = first + row;
        if i >= s.patterns.len { break; }
        let p = s.patterns[i];
        let focused = p.id == s.focus_pattern;
        let y = body.y + row as i32;
        let light = if p.span.muted { "○" } else if p.traits.activity > 0.05 { "●" } else { "·" };
        let light_style = if p.traits.activity > 0.05 && !p.span.muted {
            loon::Style { fg: signal_color(theme, 0.5 + 0.5 * p.traits.activity), bg: color(theme.ground), .. }
        } else { style_dim(theme) };
        put(frame, body, row, if focused { "›" } else { " " }, style_accent(theme));
        put(frame, body, row, light, light_style, 1);
        var label: u8[>..] = [];
        label.append(p.display[..]);
        if p.soloed { label.append(" S"); }
        if p.span.muted { label.append(" M"); }
        put(frame, body, row, label[..], if focused { style_accent(theme) } else if p.span.muted { style_dim(theme) } else { style_text(theme) }, 3);
        let lane = loon::Rect { body.x + name_width + 3, y, max(0, body.width - name_width - 3), 1 };
        if lane.width <= 0 { continue; }
        var blocks: charts::GridBlock[..MAX_EVENTS] = [];
        if s.status == EngineStatus.Running && s.frame.running && p.eval_line > 0 {
            for e in s.frame.events {
                if e.pattern_line != p.eval_line || e.start >= base + 1.0 || e.end <= base { continue; }
                blocks.push(charts::GridBlock { start: e.start - base, length: e.end - e.start, row: 0,
                                                 color: pattern_color(theme, i) });
            }
        }
        charts::blocks(frame, lane, blocks[..], if s.frame.running { cycle - base } else { -1.0 },
                       charts::BlockGrid { start: 0.0, span: 1.0, rows: 1, every: 0.25, ground: style_text(theme), .. });
    }
}
