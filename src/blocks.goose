namespace orpheo;

// Finding what to evaluate in a document. Byte offsets index the text; line numbers are 1-based.

// A run of text: bytes [start, end) on lines first_line..last_line.
struct Span {
    start:      i64  = 0,
    end:        i64  = 0,
    first_line: i64  = 0,
    last_line:  i64  = 0,
    found:      bool = false,
}

fn line_start(text: const u8[:], at: i64) -> i64 {
    var start = clamp(at, 0, text.len);
    while start > 0 && text[start - 1] != '\n' { start -= 1; }
    return start;
}

fn line_end(text: const u8[:], at: i64) -> i64 {
    var end = clamp(at, 0, text.len);
    while end < text.len && text[end] != '\n' { end += 1; }
    return end;
}

// The 1-based number of the line holding byte `at`.
fn line_number(text: const u8[:], at: i64) -> i64 {
    var number = 1;
    for i in clamp(at, 0, text.len) { if text[i] == '\n' { number += 1; } }
    return number;
}

fn line_count(text: const u8[:]) -> i64 { return line_number(text, text.len); }

fn detail_blank(text: const u8[:], start: i64, end: i64) -> bool {
    for i in start..end {
        let c = text[i];
        if c != ' ' && c != '\t' && c != '\r' { return false; }
    }
    return true;
}

// The block at the caret: the run of non-blank lines around the caret's line. Not found when that line is blank.
fn block_at(text: const u8[:], caret: i64) -> Span {
    var start = line_start(text, caret);
    var end = line_end(text, caret);
    if detail_blank(text, start, end) { return Span { .. }; }
    while start > 0 {
        let previous = line_start(text, start - 1);
        if detail_blank(text, previous, start - 1) { break; }
        start = previous;
    }
    while end < text.len {
        let next = line_end(text, end + 1);
        if detail_blank(text, end + 1, next) { break; }
        end = next;
    }
    let first = line_number(text, start);
    return Span { start, end, first, first + line_number(text[start..end], end - start) - 1, true };
}

// The whole document as one span. A final line break does not start another line.
fn whole_document(text: const u8[:]) -> Span {
    let ends_line = text.len > 0 && text[text.len - 1] == '\n';
    return Span { 0, text.len, 1, line_count(text) - (if ends_line { 1 } else { 0 }), true };
}
