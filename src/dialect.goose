namespace orpheo;

import std;

// Finding patterns in a document. Where a pattern starts and how it is muted belong to the engine's language, so
// this is chosen by the engine's dialect (`EngineCaps.dialect`), never by general model code.
//
// Strudel (the only dialect with patterns so far). A line is a pattern's label when, outside any string, comment or
// bracket, its first text is
//
//     $:          an unnamed pattern            _$:     the same, muted
//     name:       a named pattern (`bass:`)     _name:  the same, muted
//
// where `name` is a JavaScript identifier followed directly by one colon. To keep ordinary JavaScript out, a named
// label also needs the previous line of code to have ended a statement: a line ending in an operator, a comma or an
// opening bracket (`cond ?` before `name: x`) continues an expression, and object keys are inside braces. `case` and
// `default` are never labels.
//
// A pattern runs from its label line to the line before the next label, and ends earlier at a blank line whose next
// line of code does not continue the chain (does not start with `.` and is not inside a bracket). Blank and
// comment-only lines at its end are not part of it.

let MAX_PATTERNS = 32;
let NAME_BYTES = 24;

struct PatternSpan {
    first_line: i64      = 0,        // 1-based: the label line
    last_line:  i64      = 0,        // 1-based: the last line of code
    start:      i64      = 0,        // bytes [start, end) of the document
    end:        i64      = 0,
    label_at:   i64      = 0,        // the byte of the label: its `_` when muted
    muted:      bool     = false,
    name:       u8[..24] = [],       // the label's name; empty for `$:`
    key:        u64      = 0,        // a hash of the label line without its mute marker
}

fn detail_ident_start(c: u8) -> bool { return ascii::is_alpha(c) || c == '_' || c == '$'; }
fn detail_ident(c: u8) -> bool { return ascii::is_alnum(c) || c == '_' || c == '$'; }
fn detail_space(c: u8) -> bool { return c == ' ' || c == '\t' || c == '\r'; }

// The label at the start of `line` (a line's bytes, without its line break): its offset in the line, whether it is
// muted and its name. False when the line is no label.
fn detail_label(line: const u8[:]) -> i64, bool, const u8[:], bool {
    var i = 0;
    while i < line.len && detail_space(line[i]) { i += 1; }
    let at = i;
    var muted = false;
    if i < line.len && line[i] == '_' && i + 1 < line.len && line[i + 1] == '$' {
        muted = true;
        i += 1;
    }
    if i + 1 < line.len && line[i] == '$' && line[i + 1] == ':' {
        if i + 2 < line.len && line[i + 2] == ':' { return 0, false, "", false; }
        return at, muted, "", true;
    }
    if i >= line.len || !detail_ident_start(line[i]) || line[i] == '$' { return 0, false, "", false; }
    var end = i;
    while end < line.len && detail_ident(line[end]) { end += 1; }
    if end >= line.len || line[end] != ':' || (end + 1 < line.len && line[end + 1] == ':') { return 0, false, "", false; }
    var name = line[i..end];
    if name[0] == '_' {
        muted = true;
        name = name[1..];
    }
    if name.len == 0 || name == "case" || name == "default" || name.len > NAME_BYTES { return 0, false, "", false; }
    return at, muted, name, true;
}

// True when a line of code ending in `c` leaves its statement open, so the next line continues it.
fn detail_continues(c: u8) -> bool {
    return c == '?' || c == ':' || c == ',' || c == '=' || c == '+' || c == '-' || c == '*' || c == '/' || c == '&'
        || c == '|' || c == '(' || c == '[' || c == '{' || c == '<' || c == '>' || c == '!' || c == '%' || c == '^'
        || c == '~' || c == '.';
}

fn detail_key(line: const u8[:], label_at: i64, muted: bool) -> u64 {
    let rest = if muted { line[label_at + 1..] } else { line[label_at..] };
    return hash(trim(rest));
}

// The lexical state carried from line to line: bracket depth, an open string or comment.
struct ScanState {
    depth:   i64  = 0,
    quote:   u8   = 0,       // '"', '\'' or '`' while inside a string
    comment: bool = false,   // inside /* */
    last:    u8   = ';',     // the last character of code, outside strings and comments
}

// Advances the state over one line, and says whether the line held code (anything outside comments).
fn detail_scan_line(state: ScanState&, line: const u8[:]) -> bool {
    var code = false;
    var i = 0;
    while i < line.len {
        let c = line[i];
        if state.comment {
            if c == '*' && i + 1 < line.len && line[i + 1] == '/' {
                state.comment = false;
                i += 2;
                continue;
            }
            i += 1;
            continue;
        }
        if state.quote != 0 {
            code = true;
            if c == '\\' { i += 2; continue; }
            if c == state.quote {
                state.quote = 0;
                state.last = c;
            }
            i += 1;
            continue;
        }
        if c == '/' && i + 1 < line.len && line[i + 1] == '/' { break; }
        if c == '/' && i + 1 < line.len && line[i + 1] == '*' {
            state.comment = true;
            i += 2;
            continue;
        }
        if detail_space(c) { i += 1; continue; }
        code = true;
        if c == '"' || c == '\'' || c == '`' { state.quote = c; }
        else if c == '(' || c == '[' || c == '{' { state.depth += 1; }
        else if c == ')' || c == ']' || c == '}' { state.depth = max(0, state.depth - 1); }
        state.last = c;
        i += 1;
    }
    // Quotes other than the backtick do not run past the end of a line.
    if state.quote == '"' || state.quote == '\'' { state.quote = 0; }
    return code;
}

// Finds the patterns of `text` in the given dialect. Returns how many there were in all, which may exceed what `out`
// holds (`MAX_PATTERNS`).
fn scan_patterns(dialect: Dialect, text: const u8[:], out: PatternSpan[..MAX_PATTERNS]&) -> i64 {
    out.clear();
    if dialect != Dialect.Strudel { return 0; }
    var total = 0;
    var state = ScanState { .. };
    var open = false;
    var current = PatternSpan { .. };
    var blank_pending = false;
    var number = 0;
    var start = 0;
    fn close() {
        if open {
            if out.len < MAX_PATTERNS { out.push(current); }
            total += 1;
            open = false;
        }
    }
    while start <= text.len {
        var end = start;
        while end < text.len && text[end] != '\n' { end += 1; }
        number += 1;
        let line = text[start..end];
        let at_top = state.depth == 0 && state.quote == 0 && !state.comment;
        let previous_last = state.last;
        var label = false;
        if at_top {
            let at, muted, name, found = detail_label(line);
            // A named label must start a statement; `$:` always does.
            if found && (name.len == 0 || !detail_continues(previous_last)) {
                label = true;
                close();
                current = PatternSpan { first_line: number, last_line: number, start: start, end: end,
                                        label_at: start + at, muted: muted, name: name,
                                        key: detail_key(line, at, muted) };
                open = true;
                blank_pending = false;
            }
        }
        let first = trim(line);
        let blank = first.len == 0;
        if open && !label {
            if blank {
                if at_top { blank_pending = true; }
            } else {
                let comment_only = starts_with(first, "//") || (starts_with(first, "/*") && !at_top);
                if blank_pending && at_top && first[0] != '.' && !comment_only {
                    close();
                } else if !comment_only {
                    current.last_line = number;
                    current.end = end;
                    blank_pending = false;
                }
            }
        }
        detail_scan_line(state, line);
        if end >= text.len { break; }
        start = end + 1;
    }
    close();
    return total;
}

// The index of the pattern holding 1-based `line`, or -1.
fn pattern_at_line(patterns: const PatternSpan[:], line: i64) -> i64 {
    for i in patterns.len { if line >= patterns[i].first_line && line <= patterns[i].last_line { return i; } }
    return -1;
}

// `text` with the mute marker of one pattern toggled: `_` inserted before its label, or removed. Strudel users mute
// this way by hand. Returns the byte where the change was made and +1 or -1.
fn toggle_mute(text: const u8[:], pattern: PatternSpan, out: u8[>..]&) -> i64, i64 {
    out.append(text[..pattern.label_at]);
    if pattern.muted {
        out.append(text[pattern.label_at + 1..]);
        return pattern.label_at, -1;
    }
    out.push('_');
    out.append(text[pattern.label_at..]);
    return pattern.label_at, 1;
}

// The text to evaluate when some patterns are soloed: a copy of `text` in which every pattern that is neither muted
// already nor soloed gets a mute marker. The user's own text is never changed. With nothing soloed it is `text`.
fn solo_copy(text: const u8[:], patterns: const PatternSpan[:], soloed: const bool[:], out: u8[>..]&) {
    var any = false;
    for s in soloed { if s { any = true; } }
    var from = 0;
    if any {
        for i in patterns.len {
            if patterns[i].muted || (i < soloed.len && soloed[i]) { continue; }
            out.append(text[from..patterns[i].label_at]);
            out.push('_');
            from = patterns[i].label_at;
        }
    }
    out.append(text[from..]);
}
