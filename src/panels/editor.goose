namespace orpheo;

import loon;
import std;

// The code: the current file at the File level, only the focused pattern's lines at the Pattern level. A gutter shows
// line numbers and marks per pattern (● playing, ○ muted, S soloed, E an evaluation error on the line); the tokens the
// engine reports as sounding are highlighted. Lines do not wrap; the view follows the caret.
//
// LIBRARY GAP (Loon): `loon::editor_draw` has no gutter, no styled ranges and wraps long lines, so the text is drawn
// here and the editor widget only edits. Loon's code-editor widget (in progress) has gutter marks and style spans.

fn detail_text_mark(model: const Model&, s: const Session&, line: i64) -> const u8[:], loon::Style {
    let theme = model.theme;
    if s.error_line == line && line > 0 { return "E", style_keyword(theme); }
    for p in s.patterns {
        if line < p.span.first_line || line > p.span.last_line { continue; }
        if line == p.span.first_line {
            if p.soloed { return "S", style_accent(theme); }
            if p.span.muted { return "○", style_dim(theme); }
            if p.traits.activity > 0.05 {
                return "●", loon::Style { fg: signal_color(theme, 0.5 + 0.5 * p.traits.activity), bg: color(theme.ground), .. };
            }
            return "·", style_dim(theme);
        }
        return "│", style_border(theme);
    }
    return " ", style_dim(theme);
}

// Colours the string literals and the pattern label of one drawn line, by column.
fn detail_line_styles(frame: loon::Frame&, clip: loon::Rect, x0: i64, y: i32, line: const u8[:], theme: const Theme&,
                      label: bool) {
    var quote: u8 = 0;
    var start = 0;
    var i = 0;
    while i < line.len {
        let c = line[i];
        if quote == 0 && c == '/' && i + 1 < line.len && line[i + 1] == '/' {
            let x = x0 + loon::text_width(line[..i]);
            loon::style_area(frame, loon::intersect(clip, loon::Rect { x as i32, y, (loon::text_width(line[i..])) as i32, 1 }),
                             loon::StylePatch { fg: loon::ColorChange.Set { color(theme.dim) }, italic: loon::Toggle.On, .. });
            return;
        }
        if quote == 0 && (c == '"' || c == '\'' || c == '`') { quote = c; start = i; }
        else if quote != 0 && c == '\\' { i += 1; }
        else if quote != 0 && c == quote {
            let x = x0 + loon::text_width(line[..start]);
            let w = loon::text_width(line[start..i + 1]);
            loon::style_area(frame, loon::intersect(clip, loon::Rect { x as i32, y, w as i32, 1 }),
                             loon::StylePatch { fg: loon::ColorChange.Set { color(theme.string) }, .. });
            quote = 0;
        }
        i += 1;
    }
    if label {
        let trimmed = trim_start(line);
        let colon = find(trimmed, ":");
        if colon >= 0 {
            let at = line.len - trimmed.len;
            let x = x0 + loon::text_width(line[..at]);
            loon::style_area(frame, loon::intersect(clip, loon::Rect { x as i32, y, (colon + 1) as i32, 1 }),
                             loon::StylePatch { fg: loon::ColorChange.Set { color(theme.keyword) }, bold: loon::Toggle.On, .. });
        }
    }
}

fn panel_editor(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if !has_open_file(model) {
        put(frame, body, 0, "No file open. Choose one at the Workspace level and press Enter, or press Ctrl+N.", style_dim(theme));
        return;
    }
    let s = model.sessions[model.current];
    let text = buffer_text(model.buffer);
    let caret = buffer_caret(model.buffer);
    let total = line_count(text);
    var first = 1;
    var last = total;
    if model.level == Level.Pattern && ctx.pattern >= 0 {
        first = s.patterns[ctx.pattern].span.first_line;
        last = s.patterns[ctx.pattern].span.last_line;
    }
    let caret_line = line_number(text, caret);
    let digits = str(last).len;
    let gutter = digits + 3;
    let rows = body.height as i64;
    let code = loon::Rect { body.x + gutter as i32, body.y, max(0, body.width - gutter as i32), body.height };
    // The first line shown: the range's first, moved down just enough to show the caret.
    var top = first;
    if caret_line >= first && caret_line <= last && caret_line - first >= rows { top = caret_line - rows + 1; }
    let caret_column = loon::text_width(text[line_start(text, caret)..caret]);
    let shift = max(0, caret_column - code.width + 1);
    // Byte offset of line `top`.
    var at = 0;
    var line = 1;
    while line < top && at < text.len {
        if text[at] == '\n' { line += 1; }
        at += 1;
    }
    let sounding = s.frame.running && s.status == EngineStatus.Running;
    for row in rows {
        let number = top + row;
        if number > last || at > text.len { break; }
        let end = line_end(text, at);
        let content = text[at..end];
        let y = body.y + row as i32;
        var in_focus = false;
        if model.level == Level.File {
            for p in s.patterns {
                if p.id == s.focus_pattern && number >= p.span.first_line && number <= p.span.last_line { in_focus = true; }
            }
        }
        var label: u8[>..] = [];
        format_int(label, number, 10, digits);
        loon::text(frame, body, body.x, y, label[..], if in_focus { style_accent(theme) } else { style_dim(theme) });
        let mark, mark_style = detail_text_mark(model, s, number);
        loon::text(frame, body, body.x + digits as i32 + 1, y, mark, mark_style);
        let x0: i64 = code.x - shift;
        loon::text(frame, code, x0 as i32, y, content, style_text(theme));
        var is_label = false;
        for p in s.patterns { if p.span.first_line == number { is_label = true; } }
        detail_line_styles(frame, code, x0, y, content, theme, is_label);
        if sounding {
            for r in s.frame.ranges {
                if r.line != number || r.start < 0 || r.end > content.len || r.start >= r.end { continue; }
                let x = x0 + loon::text_width(content[..r.start]);
                let w = loon::text_width(content[r.start..r.end]);
                loon::style_area(frame, loon::intersect(code, loon::Rect { x as i32, y, w as i32, 1 }),
                                 loon::StylePatch { fg: loon::ColorChange.Set { color(theme.sounding_fg) },
                                                    bg: loon::ColorChange.Set { color(theme.sounding_bg) }, .. });
            }
        }
        if number == caret_line && ctx.focused {
            loon::set_cursor(frame, (x0 + caret_column) as i32, y);
        }
        at = end + 1;
    }
}
