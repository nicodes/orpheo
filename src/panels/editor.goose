namespace orpheo;

import loon;
import std;

// The code, in Loon's code editor: the current file at the File level, only the focused pattern's lines at the Pattern
// level. The gutter has line numbers and a mark per pattern line (● playing, ○ muted, S soloed, E the line of an
// evaluation error, │ the rest of a pattern, brighter for the focused one). Syntax colours come from the dialect's
// token scan (dialect.goose), for the visible lines only; the tokens the engine reports as sounding are highlighted
// over them; the editor draws the selection, search matches, the matching bracket and the flash of an evaluation on
// top. An error's message is written after the end of its line.

fn detail_token_patch(theme: const Theme&, kind: TokenKind) -> loon::StylePatch {
    return match kind {
        String => loon::StylePatch { fg: loon::ColorChange.Set { color(theme.string) }, .. },
        Number => loon::StylePatch { fg: loon::ColorChange.Set { color(theme.number) }, .. },
        Comment => loon::StylePatch { fg: loon::ColorChange.Set { color(theme.dim) }, italic: loon::Toggle.On, .. },
        Keyword => loon::StylePatch { fg: loon::ColorChange.Set { color(theme.keyword) }, .. },
        Label => loon::StylePatch { fg: loon::ColorChange.Set { color(theme.accent) }, bold: loon::Toggle.On, .. },
        Method => loon::StylePatch { fg: loon::ColorChange.Set { color(theme.method) }, .. },
    };
}

fn detail_fg(theme: const Theme&, hex: u32) -> loon::StylePatch { return loon::StylePatch { fg: loon::ColorChange.Set { color(hex) }, .. }; }

// The gutter mark of 1-based line `line`, if any.
fn detail_code_mark(model: const Model&, session: i64, line: i64, error_line: i64, problem: bool) -> loon::CodeMark, bool {
    let theme = model.theme;
    let s = model.sessions[session];
    let index = line - 1;
    if error_line == line || problem {
        return loon::CodeMark { line: index, glyph: "E", style: loon::StylePatch { fg: loon::ColorChange.Set { color(theme.keyword) },
                                                                                   bold: loon::Toggle.On, .. } }, true;
    }
    for p in s.patterns {
        if line < p.span.first_line || line > p.span.last_line { continue; }
        let focused = p.id == s.focus_pattern && model.level == Level.File;
        if line == p.span.first_line {
            if p.soloed { return loon::CodeMark { line: index, glyph: "S", style: detail_fg(theme, theme.accent) }, true; }
            if p.span.muted { return loon::CodeMark { line: index, glyph: "○", style: detail_fg(theme, theme.dim) }, true; }
            if p.traits.activity > 0.05 {
                return loon::CodeMark { line: index, glyph: "●",
                                        style: loon::StylePatch { fg: loon::ColorChange.Set { signal_color(theme, 0.5 + 0.5 * p.traits.activity) }, .. } }, true;
            }
            return loon::CodeMark { line: index, glyph: "·", style: detail_fg(theme, if focused { theme.accent } else { theme.dim }) }, true;
        }
        return loon::CodeMark { line: index, glyph: "│", style: detail_fg(theme, if focused { theme.accent } else { theme.border }) }, true;
    }
    return loon::CodeMark { line: index, .. }, false;
}

fn panel_editor(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if !has_open_file(model) || model.sessions[model.current].editor < 0 {
        put(frame, body, 0, "No file open. Choose one at the Workspace level and press Enter, or press Ctrl+N.", style_dim(theme));
        return;
    }
    let session = model.current;
    let s = model.sessions[session];
    // The model is const, but the editor's scroll position and laid-out rows are view state the widget keeps itself.
    let editor .= model.editors[s.editor];
    var options = code_options(model, session, ctx.focused && (editing(model) || model.dialog == Dialog.Find));
    var area = body;
    var range_first = 0;
    var range_last = 0;
    if model.level == Level.Pattern && ctx.pattern >= 0 {
        // WORKAROUND (Loon): `CodeEditor` has no view restricted to a range of lines, so the panel draws the editor
        // only as tall as the pattern's lines and scrolls it so that its first shown line is inside them.
        range_first, range_last = pattern_view_lines(model);
        area.height = min(body.height as i64, range_last - range_first + 1) as i32;
    }
    // A scrollbar only when there is something to scroll.
    options.scrollbar = range_first == 0 && loon::code_line_count(editor) > area.height;
    var first, end = loon::code_visible_lines(editor, area, options);
    if range_first > 0 {
        let rows = area.height as i64;
        let top = clamp(first, range_first - 1, max(range_first - 1, range_last - rows));
        if top != first {
            loon::code_scroll_to(editor, top);
            first, end = loon::code_visible_lines(editor, area, options);
        }
    }
    // Colours: the token scan from the top of the document (cheap), keeping only the visible lines' tokens.
    var spans:  loon::CodeSpan[>..] = [];
    var marks:  loon::CodeMark[>..] = [];
    var tokens: Token[>..]          = [];
    var state = ScanState { .. };
    let dialect = s.caps.dialect;
    for line in first { lex_skip(state, loon::code_line(editor, line)); }
    let sounding = s.frame.running && s.status == EngineStatus.Running;
    let error_line = error_line_now(model, session);
    // A configuration file's problems, on the lines they follow now.
    var problem_lines: i64[..MAX_PROBLEMS] = [];
    for i in s.problems.len { problem_lines.push(problem_line_now(model, session, i)); }
    for line in first..end {
        let content = loon::code_line(editor, line);
        tokens.clear();
        lex_line(dialect, state, content, tokens);
        for t in tokens { spans.push(loon::CodeSpan { line, t.start, t.end, detail_token_patch(theme, t.kind) }); }
        if sounding {
            for r in s.frame.ranges {
                if r.line != line + 1 || r.start < 0 || r.start >= r.end || r.start >= content.len { continue; }
                spans.push(loon::CodeSpan { line, r.start, min(r.end as i64, content.len), sounding_patch(theme) });
            }
        }
        var problem = false;
        for p in problem_lines { if p == line + 1 { problem = true; } }
        let mark, has_mark = detail_code_mark(model, session, line + 1, error_line, problem);
        if has_mark { marks.push(mark); }
    }
    loon::code_draw(frame, area, editor, options, spans[..], marks[..], model.now);
    detail_pattern_meters(model, frame, editor, first, end);
    if !editor.wrap { detail_pattern_controls(model, frame, editor, first, end, ctx); }
    // Under the pattern's lines, why there is nothing else to see for it, when the automatic layout has nothing more.
    if range_first > 0 && body.height - area.height >= 3 {
        var note: u8[>..] = [];
        pattern_view_note(model, note);
        if note.len > 0 {
            var rest = body;
            rest.y = area.y + area.height + 1;
            rest.height = body.height - area.height - 1;
            put_wrapped(frame, rest, 0, note[..], style_dim(theme), 2);
        }
    }
    // The error's message after the end of its line, where there is room; a configuration file's problems the same way.
    if error_line > 0 && s.error_text.len > 0 { detail_line_message(model, frame, editor, first, end, error_line, s.error_text[..]); }
    for i in problem_lines.len { detail_line_message(model, frame, editor, first, end, problem_lines[i], s.problems[i].text[..]); }
}

// A small level meter at the end of each pattern's first line (mockup F), where the line leaves room for it: how
// loud the pattern is now, in the signal colours; nothing for a muted pattern or one that is quiet.
let PATTERN_METER = 10;

fn detail_pattern_meters(model: const Model&, frame: loon::Frame&, editor: const loon::CodeEditor&, first: i64, end: i64) {
    let theme = model.theme;
    let s = model.sessions[model.current];
    if editor.wrap || !(s.status == EngineStatus.Running && s.frame.running) { return; }
    let view = editor.view;
    let x = view.x + view.width - PATTERN_METER - 1;
    for p in s.patterns {
        let line = p.span.first_line - 1;
        if line < first || line >= end || p.span.muted { continue; }
        // Its own peak from the engine's tap for it, on a 48 dB scale; how busy it is where the engine has no taps.
        var level = clamp(p.traits.activity, 0.0, 1.0);
        if s.caps.telemetry.pattern_audio {
            level = 0.0;
            for tap in s.frame.taps {
                if tap.pattern_line == p.eval_line as i32 { level = clamp((decibels(tap.peak) + 48.0) / 48.0, 0.0, 1.0) as f32; }
            }
        }
        if level < 0.02 { continue; }
        let width = loon::code_display_column(editor, loon::CodePosition { line, loon::code_line(editor, line).len });
        if view.x + width - editor.scroll_x + 3 > x { continue; }
        let y = view.y + (line - editor.scroll_line);
        charts::meter(frame, loon::Rect { x, y as i32, PATTERN_METER, 1 }, level, -1.0,
                      charts::Meter { scale: scale(theme), track: color(theme.ground), peak: color(theme.text), ground: style_text(theme), .. });
    }
}

// The mouse on a pattern's first line: its gutter mark mutes it; ▶ plays it alone, S solos it and › goes into it,
// chips at the end of the line shown on the picked pattern and on the line under the pointer (over the meter where the
// line is long); the meter goes into it too.
fn detail_pattern_controls(model: const Model&, frame: loon::Frame&, editor: const loon::CodeEditor&, first: i64, end: i64,
                           ctx: PanelContext) {
    if ctx.zones.len == 0 { return; }
    let s = model.sessions[model.current];
    let view = editor.view;
    let gutter = editor.gutter;
    let meter_x = view.x + view.width - PATTERN_METER - 1;
    for p, i in s.patterns {
        let line = p.span.first_line - 1;
        if line < first || line >= end { continue; }
        let y = (view.y + (line - editor.scroll_line)) as i32;
        if y < view.y || y >= view.y + view.height { continue; }
        if gutter.width > 0 { zone(ctx, T_MUTE, i, loon::Rect { gutter.x, y, gutter.width, 1 }); }
        if model.level != Level.File { continue; }
        zone(ctx, T_INTO, i, loon::Rect { meter_x, y, PATTERN_METER, 1 });
        let picked = p.id == s.focus_pattern;
        let under = model.pointer.motion && model.pointer.y == y && loon::contains(view, model.pointer.x, model.pointer.y);
        if !picked && !under { continue; }
        let width = loon::code_display_column(editor, loon::CodePosition { line, loon::code_line(editor, line).len });
        let ends = view.x + width - editor.scroll_x + 2;
        // Before the meter where the line leaves room, else over it.
        var x = meter_x - 1 - chip_width("▶") - 1 - chip_width("S") - 1 - chip_width("›");
        if ends > x { x = meter_x; }
        if ends > x { continue; }
        // Over the meter, its cells between the chips are cleared.
        if x == meter_x { loon::fill(frame, loon::Rect { x, y, view.x + view.width - x, 1 }, style_text(model.theme)); }
        x += panel_chip(model, frame, ctx, x, y, "▶", T_PLAY_ROW, i) + 1;
        x += panel_chip(model, frame, ctx, x, y, "S", T_SOLO, i, true, p.soloed) + 1;
        panel_chip(model, frame, ctx, x, y, "›", T_INTO, i);
    }
}

fn detail_line_message(model: const Model&, frame: loon::Frame&, editor: const loon::CodeEditor&, first: i64, end: i64,
                       at_line: i64, text: const u8[:]) {
    let theme = model.theme;
    if at_line - 1 >= first && at_line - 1 < end && !editor.wrap {
        let line = at_line - 1;
        let width = loon::code_display_column(editor, loon::CodePosition { line, loon::code_line(editor, line).len });
        let view = editor.view;
        let x = view.x + width - editor.scroll_x + 2;
        let y = view.y + (line - editor.scroll_line);
        if x < view.x + view.width - 4 && y >= view.y && y < view.y + view.height {
            var message: u8[>..] = [];
            format(message, "◂ ", text);
            loon::text(frame, view, x as i32, y as i32, message[..], style_keyword(theme));
        }
    }
}
