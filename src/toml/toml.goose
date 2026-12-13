namespace toml;

import std;

// A reader for a strict subset of TOML 1.0, for configuration files, and a few helpers to write it. Nothing here knows
// about any application; it could live in a library of its own.
//
// Read: comments; bare, quoted and dotted keys; tables (`[a.b]`); arrays of tables (`[[a]]`); basic strings with the
// escapes \b \t \n \f \r \" \\ \uXXXX \UXXXXXXXX; literal strings; decimal integers and floats (with `_` between
// digits, exponents, and `inf` and `nan`); booleans; arrays, which may span lines and hold comments; inline tables,
// whose arrays may span lines. Refused with a clear error: multi-line strings, dates and times, and integers written in
// hexadecimal, octal or binary. The first error stops the reading and names its line and what was expected.
//
// The document is a tree of values in one array (`Document.values`); value 0 is the root table. A table's or an
// array's children are a linked list (`first`, `next`) in the order they were written; strings and keys live in
// `Document.text`. Every value records the line it was written on, so a reader of the tree can report its own errors
// (an unknown key, a value out of range) against the file.

enum Kind { Table, Array, String, Integer, Float, Boolean }

struct Value {
    kind:   Kind = Kind.Table,
    parent: i64  = -1,
    // Children, in order: the first and last, and this value's next sibling.
    first: i64 = -1,
    last:  i64 = -1,
    next:  i64 = -1,
    count: i64 = 0,
    // The key of a table member (in `Document.text`); array elements have none.
    key_at:  i64 = 0,
    key_len: i64 = 0,
    // A string's text (in `Document.text`).
    text_at:  i64  = 0,
    text_len: i64  = 0,
    integer:  i64  = 0,
    float:    f64  = 0.0,
    boolean:  bool = false,
    line:     i64  = 0,
    // A table named by its own header, which cannot be named again; a table or array written inline, which nothing may
    // add to; an array made by `[[...]]` headers.
    defined:   bool = false,
    inline:    bool = false,
    of_tables: bool = false,
}

root struct Document {
    values: Value[>..] = [],
    text:   u8[>..]    = [],
    // The first error, and its line (1-based); empty when the text was read whole.
    error:      u8[>..] = [],
    error_line: i64     = 0,
}

// The root table.
let ROOT = 0;

// Nesting deeper than this (arrays and inline tables within each other) is refused, so a hostile file cannot exhaust
// the stack.
let MAX_DEPTH = 64;

struct detail_Reader {
    at:    i64 = 0,
    line:  i64 = 1,
    depth: i64 = 0,
}

// Reads `input` into `doc`, replacing what it held. False on the first error, with `doc.error` and `doc.error_line`
// set; the values read before it stay.
fn parse(doc: Document&, input: const u8[:]) -> bool {
    doc.values.clear();
    doc.text.clear();
    doc.error.clear();
    doc.error_line = 0;
    doc.values.push(Value { defined: true, line: 1, .. });
    var r = detail_Reader { .. };
    var table = ROOT;
    while r.at < input.len {
        detail_blank(input, r);
        if r.at >= input.len { break; }
        let c = input[r.at];
        if c == '#' || c == '\n' || c == '\r' {
            if !detail_line_end(doc, input, r) { return false; }
            continue;
        }
        if c == '[' {
            let found, ok = detail_header(doc, input, r);
            if !ok { return false; }
            table = found;
        } else {
            if !detail_key_value(doc, input, r, table) { return false; }
        }
        detail_blank(input, r);
        if !detail_line_end(doc, input, r) { return false; }
    }
    return true;
}

// The child of table `table` named `key`, or -1 (also when `table` is no table).
fn get(doc: const Document&, table: i64, key: const u8[:]) -> i64 {
    if table < 0 || table >= doc.values.len || doc.values[table].kind != Kind.Table { return -1; }
    var c = doc.values[table].first;
    while c >= 0 {
        if key_of(doc, c) == key { return c; }
        c = doc.values[c].next;
    }
    return -1;
}

fn key_of(doc: const Document&, i: i64) -> const u8[:] {
    let v = doc.values[i];
    return doc.text[v.key_at..v.key_at + v.key_len];
}

// A string value's text ("" for other kinds).
fn string_of(doc: const Document&, i: i64) -> const u8[:] {
    let v = doc.values[i];
    if v.kind != Kind.String { return ""; }
    return doc.text[v.text_at..v.text_at + v.text_len];
}

// A number as a float: an integer converts.
fn number_of(doc: const Document&, i: i64) -> f64, bool {
    let v = doc.values[i];
    return match v.kind { Integer => v.integer, Float => v.float, _ => 0.0 }, v.kind == Kind.Integer || v.kind == Kind.Float;
}

fn kind_name(kind: Kind) -> const u8[:] {
    return match kind {
        Table => "a table", Array => "an array", String => "a string", Integer => "an integer", Float => "a float",
        Boolean => "a boolean",
    };
}

// Writes `text` as a basic string, quoted and escaped.
fn write_string(out: u8[>..]&, text: const u8[:]) {
    out.push('"');
    for c in text {
        if c == '"' { out.append("\\\""); }
        else if c == '\\' { out.append("\\\\"); }
        else if c == '\n' { out.append("\\n"); }
        else if c == '\t' { out.append("\\t"); }
        else if c == '\r' { out.append("\\r"); }
        else if c < 0x20 || c == 0x7f {
            let digits = "0123456789ABCDEF";
            let high = (c >> 4) as i64;
            let low = (c & 15) as i64;
            out.append("\\u00");
            out.push(digits[high]);
            out.push(digits[low]);
        }
        else { out.push(c); }
    }
    out.push('"');
}

// Writes a key: bare when it can be, quoted otherwise.
fn write_key(out: u8[>..]&, key: const u8[:]) {
    var bare = key.len > 0;
    for c in key { if !detail_bare(c) { bare = false; } }
    if bare { out.append(key); } else { write_string(out, key); }
}

fn detail_bare(c: u8) -> bool { return ascii::is_alnum(c) || c == '_' || c == '-'; }

fn detail_fail(doc: Document&, r: const detail_Reader&, message: const u8[:]) -> bool {
    if doc.error.len == 0 {
        doc.error.append(message);
        doc.error_line = r.line;
    }
    return false;
}

// Spaces and tabs.
fn detail_blank(input: const u8[:], r: detail_Reader&) {
    while r.at < input.len && (input[r.at] == ' ' || input[r.at] == '\t') { r.at += 1; }
}

// A comment, if any, then the end of the line (or of the text).
fn detail_line_end(doc: Document&, input: const u8[:], r: detail_Reader&) -> bool {
    if r.at < input.len && input[r.at] == '#' {
        while r.at < input.len && input[r.at] != '\n' {
            let c = input[r.at];
            if (c < 0x20 && c != '\t' && c != '\r') || c == 0x7f { return detail_fail(doc, r, "a control character in a comment"); }
            r.at += 1;
        }
    }
    if r.at >= input.len { return true; }
    if input[r.at] == '\r' && r.at + 1 < input.len && input[r.at + 1] == '\n' { r.at += 1; }
    if input[r.at] != '\n' {
        var message: u8[>..] = [];
        format(message, "expected the end of the line, found ", detail_found(input, r.at)[..]);
        return detail_fail(doc, r, message[..]);
    }
    r.at += 1;
    r.line += 1;
    return true;
}

// Blank space, line breaks and comments between the elements of an array.
fn detail_space(doc: Document&, input: const u8[:], r: detail_Reader&) -> bool {
    loop {
        detail_blank(input, r);
        if r.at >= input.len { return true; }
        let c = input[r.at];
        if c == '#' || c == '\n' || c == '\r' {
            if !detail_line_end(doc, input, r) { return false; }
            continue;
        }
        return true;
    }
    return true;
}

// A short description of what is at `at`, for an error.
fn detail_found(input: const u8[:], at: i64) -> u8[>..] {
    var out: u8[>..] = [];
    if at >= input.len { out.append("the end of the file"); return out; }
    let c = input[at];
    if c == '\n' || c == '\r' { out.append("the end of the line"); return out; }
    out.push('\'');
    var end = at + 1;
    while end < input.len && (input[end] & 0xc0) == 0x80 { end += 1; }
    out.append(input[at..end]);
    out.push('\'');
    return out;
}

fn detail_add(doc: Document&, parent: i64, value: Value) -> i64 {
    var v = value;
    v.parent = parent;
    let i = doc.values.len;
    doc.values.push(v);
    let p = doc.values[parent];
    if p.last >= 0 { doc.values[p.last].next = i; } else { doc.values[parent].first = i; }
    doc.values[parent].last = i;
    doc.values[parent].count += 1;
    return i;
}

// One key part, bare or quoted, appended to `doc.text`; its place there.
fn detail_key_part(doc: Document&, input: const u8[:], r: detail_Reader&) -> i64, i64, bool {
    let at = doc.text.len;
    if r.at < input.len && (input[r.at] == '"' || input[r.at] == '\'') {
        if !detail_string(doc, input, r) { return 0, 0, false; }
        return at, doc.text.len - at, true;
    }
    let start = r.at;
    while r.at < input.len && detail_bare(input[r.at]) { r.at += 1; }
    if r.at == start {
        var message: u8[>..] = [];
        format(message, "expected a key, found ", detail_found(input, r.at)[..]);
        return 0, 0, detail_fail(doc, r, message[..]);
    }
    doc.text.append(input[start..r.at]);
    return at, doc.text.len - at, true;
}

// The child of `table` with the key at doc.text[at..at+len], or -1.
fn detail_member(doc: const Document&, table: i64, at: i64, len: i64) -> i64 {
    return get(doc, table, doc.text[at..at + len]);
}

// `[a.b]` or `[[a.b]]`: the table that the following keys go into.
fn detail_header(doc: Document&, input: const u8[:], r: detail_Reader&) -> i64, bool {
    r.at += 1;
    let array = r.at < input.len && input[r.at] == '[';
    if array { r.at += 1; }
    var table = ROOT;
    loop {
        detail_blank(input, r);
        let at, len, ok = detail_key_part(doc, input, r);
        if !ok { return -1, false; }
        detail_blank(input, r);
        let last = r.at >= input.len || input[r.at] != '.';
        var child = detail_member(doc, table, at, len);
        // The text of the key is kept only by a new value.
        if child >= 0 { doc.text.resize(at); }
        if last {
            if array {
                if child < 0 {
                    child = detail_add(doc, table, Value { kind: Kind.Array, key_at: at, key_len: len, line: r.line, of_tables: true, .. });
                } else if doc.values[child].kind != Kind.Array || !doc.values[child].of_tables {
                    return -1, detail_fail(doc, r, "this key already holds a value that is not an array of tables");
                }
                table = detail_add(doc, child, Value { kind: Kind.Table, line: r.line, defined: true, .. });
            } else {
                if child < 0 {
                    child = detail_add(doc, table, Value { kind: Kind.Table, key_at: at, key_len: len, line: r.line, defined: true, .. });
                } else if doc.values[child].kind != Kind.Table || doc.values[child].inline {
                    return -1, detail_fail(doc, r, "this key already holds a value that is not a table");
                } else if doc.values[child].defined {
                    return -1, detail_fail(doc, r, "this table is already defined");
                }
                doc.values[child].defined = true;
                table = child;
            }
            break;
        }
        r.at += 1;
        if child < 0 {
            child = detail_add(doc, table, Value { kind: Kind.Table, key_at: at, key_len: len, line: r.line, .. });
        } else if doc.values[child].kind == Kind.Array && doc.values[child].of_tables {
            child = doc.values[child].last;
        } else if doc.values[child].kind != Kind.Table || doc.values[child].inline {
            return -1, detail_fail(doc, r, "this key already holds a value that is not a table");
        }
        table = child;
    }
    let closing = if array { "]]" } else { "]" };
    if r.at + closing.len > input.len || input[r.at..r.at + closing.len] != closing {
        var message: u8[>..] = [];
        format(message, "expected '", closing, "' to end the table header, found ", detail_found(input, r.at)[..]);
        return -1, detail_fail(doc, r, message[..]);
    }
    r.at += closing.len;
    return table, true;
}

// `key = value`, the key possibly dotted, into `table`.
recursive fn detail_key_value(doc: Document&, input: const u8[:], r: detail_Reader&, table: i64) -> bool {
    var into = table;
    loop {
        let at, len, ok = detail_key_part(doc, input, r);
        if !ok { return false; }
        detail_blank(input, r);
        var child = detail_member(doc, into, at, len);
        if r.at < input.len && input[r.at] == '.' {
            r.at += 1;
            detail_blank(input, r);
            if child >= 0 { doc.text.resize(at); }
            if child < 0 {
                child = detail_add(doc, into, Value { kind: Kind.Table, key_at: at, key_len: len, line: r.line, .. });
            } else if doc.values[child].kind != Kind.Table || doc.values[child].inline || doc.values[child].defined {
                return detail_fail(doc, r, "this key already holds a value that is not a table");
            }
            into = child;
            continue;
        }
        if child >= 0 {
            var message: u8[>..] = [];
            format(message, "the key '", doc.text[at..at + len], "' is already defined");
            return detail_fail(doc, r, message[..]);
        }
        if r.at >= input.len || input[r.at] != '=' {
            var message: u8[>..] = [];
            format(message, "expected '=' after the key, found ", detail_found(input, r.at)[..]);
            return detail_fail(doc, r, message[..]);
        }
        r.at += 1;
        detail_blank(input, r);
        return detail_value(doc, input, r, into, at, len);
    }
    return false;
}

// One value, added to `parent` (with the key at doc.text[key_at..], or none for an array element).
recursive fn detail_value(doc: Document&, input: const u8[:], r: detail_Reader&, parent: i64, key_at: i64, key_len: i64) -> bool {
    if r.at >= input.len || input[r.at] == '\n' || input[r.at] == '\r' || input[r.at] == '#' {
        return detail_fail(doc, r, "expected a value");
    }
    let line = r.line;
    let c = input[r.at];
    if c == '"' || c == '\'' {
        if r.at + 2 < input.len && input[r.at + 1] == c && input[r.at + 2] == c {
            return detail_fail(doc, r, "multi-line strings are not supported");
        }
        let at = doc.text.len;
        if !detail_string(doc, input, r) { return false; }
        detail_add(doc, parent, Value { kind: Kind.String, key_at: key_at, key_len: key_len, text_at: at,
                                        text_len: doc.text.len - at, line: line, .. });
        return true;
    }
    if c == '[' || c == '{' {
        if r.depth >= MAX_DEPTH { return detail_fail(doc, r, "arrays and inline tables are nested too deeply"); }
        r.depth += 1;
        defer { r.depth -= 1; }
        r.at += 1;
        if c == '[' {
            let array = detail_add(doc, parent, Value { kind: Kind.Array, key_at: key_at, key_len: key_len, line: line,
                                                         inline: true, .. });
            loop {
                if !detail_space(doc, input, r) { return false; }
                if r.at < input.len && input[r.at] == ']' { r.at += 1; return true; }
                if !detail_value(doc, input, r, array, 0, 0) { return false; }
                if !detail_space(doc, input, r) { return false; }
                if r.at < input.len && input[r.at] == ',' { r.at += 1; continue; }
                if r.at < input.len && input[r.at] == ']' { r.at += 1; return true; }
                var message: u8[>..] = [];
                format(message, "expected ',' or ']' in the array, found ", detail_found(input, r.at)[..]);
                return detail_fail(doc, r, message[..]);
            }
        }
        let table = detail_add(doc, parent, Value { kind: Kind.Table, key_at: key_at, key_len: key_len, line: line,
                                                     defined: true, inline: true, .. });
        detail_blank(input, r);
        if r.at < input.len && input[r.at] == '}' { r.at += 1; return true; }
        loop {
            detail_blank(input, r);
            // Members of an inline table are added to it while it is open, so dotted keys may reach into it.
            doc.values[table].inline = false;
            let ok = detail_key_value(doc, input, r, table);
            doc.values[table].inline = true;
            if !ok { return false; }
            detail_blank(input, r);
            if r.at < input.len && input[r.at] == ',' { r.at += 1; continue; }
            if r.at < input.len && input[r.at] == '}' { r.at += 1; return true; }
            var message: u8[>..] = [];
            format(message, "expected ',' or '}' in the inline table, found ", detail_found(input, r.at)[..]);
            return detail_fail(doc, r, message[..]);
        }
    }
    // A bare word: a boolean or a number.
    let start = r.at;
    while r.at < input.len && (ascii::is_alnum(input[r.at]) || input[r.at] == '+' || input[r.at] == '-'
                               || input[r.at] == '.' || input[r.at] == '_' || input[r.at] == ':') { r.at += 1; }
    let word = input[start..r.at];
    if word == "true" || word == "false" {
        detail_add(doc, parent, Value { kind: Kind.Boolean, key_at: key_at, key_len: key_len, boolean: word == "true", line: line, .. });
        return true;
    }
    var v = Value { key_at: key_at, key_len: key_len, line: line, .. };
    if !detail_number(doc, r, word, v) { return false; }
    detail_add(doc, parent, v);
    return true;
}

fn detail_number(doc: Document&, r: const detail_Reader&, word: const u8[:], v: Value&) -> bool {
    if word.len == 0 {
        return detail_fail(doc, r, "expected a value: a string, number, boolean, array or inline table");
    }
    var body = word;
    var negative = false;
    if body[0] == '+' || body[0] == '-' {
        negative = body[0] == '-';
        body = body[1..];
    }
    if body == "inf" || body == "nan" {
        let value, ok = parse_flt(word);
        v.kind = Kind.Float;
        v.float = value;
        return ok;
    }
    if body.len >= 2 && body[0] == '0' && (body[1] == 'x' || body[1] == 'o' || body[1] == 'b') {
        return detail_fail(doc, r, "only decimal numbers are supported");
    }
    for c in body {
        if c == ':' || (c == '-' && body.len >= 8) {
            return detail_fail(doc, r, "dates and times are not supported");
        }
    }
    // Digits with single underscores between them; a fraction and an exponent make a float.
    var digits: u8[>..] = [];
    var float = false;
    var previous: u8 = 0;
    var i = 0;
    var whole_digits = 0;
    var in_whole = true;
    while i < body.len {
        let c = body[i];
        if ascii::is_digit(c) {
            digits.push(c);
            if in_whole { whole_digits += 1; }
        } else if c == '_' {
            if !ascii::is_digit(previous) || i + 1 >= body.len || !ascii::is_digit(body[i + 1]) {
                return detail_fail(doc, r, "an underscore in a number must be between digits");
            }
        } else if c == '.' {
            if float || !ascii::is_digit(previous) || i + 1 >= body.len || !ascii::is_digit(body[i + 1]) {
                return detail_fail(doc, r, "a decimal point must have digits on both sides");
            }
            float = true;
            in_whole = false;
            digits.push(c);
        } else if c == 'e' || c == 'E' {
            if !ascii::is_digit(previous) { return detail_fail(doc, r, "an exponent must follow digits"); }
            float = true;
            in_whole = false;
            digits.push('e');
            if i + 1 < body.len && (body[i + 1] == '+' || body[i + 1] == '-') {
                i += 1;
                digits.push(body[i]);
            }
            if i + 1 >= body.len || !ascii::is_digit(body[i + 1]) { return detail_fail(doc, r, "an exponent needs digits"); }
        } else {
            var message: u8[>..] = [];
            format(message, "'", word, "' is not a value (a string needs quotes)");
            return detail_fail(doc, r, message[..]);
        }
        previous = c;
        i += 1;
    }
    if whole_digits == 0 { return detail_fail(doc, r, "a number must start with a digit"); }
    if whole_digits > 1 && body[0] == '0' { return detail_fail(doc, r, "a number must not start with a zero"); }
    var text: u8[>..] = [];
    if negative { text.push('-'); }
    text.append(digits[..]);
    if float {
        let value, ok = parse_flt(text[..]);
        if !ok { return detail_fail(doc, r, "this number cannot be read"); }
        v.kind = Kind.Float;
        v.float = value;
        return true;
    }
    let value, ok = parse_int(text[..]);
    if !ok { return detail_fail(doc, r, "this integer is too large"); }
    v.kind = Kind.Integer;
    v.integer = value;
    return true;
}

// A basic or literal string on one line, appended to `doc.text` without its quotes, escapes resolved.
fn detail_string(doc: Document&, input: const u8[:], r: detail_Reader&) -> bool {
    let quote = input[r.at];
    r.at += 1;
    while r.at < input.len {
        let c = input[r.at];
        if c == quote {
            r.at += 1;
            return true;
        }
        if c == '\n' || c == '\r' { return detail_fail(doc, r, "a string must end on its line"); }
        if (c < 0x20 && c != '\t') || c == 0x7f { return detail_fail(doc, r, "a control character in a string (write it as an escape)"); }
        if c == '\\' && quote == '"' {
            if r.at + 1 >= input.len { break; }
            let e = input[r.at + 1];
            r.at += 2;
            if e == 'b' { doc.text.push(8); }
            else if e == 't' { doc.text.push('\t'); }
            else if e == 'n' { doc.text.push('\n'); }
            else if e == 'f' { doc.text.push(12); }
            else if e == 'r' { doc.text.push('\r'); }
            else if e == '"' { doc.text.push('"'); }
            else if e == '\\' { doc.text.push('\\'); }
            else if e == 'u' || e == 'U' {
                let count = if e == 'u' { 4 } else { 8 };
                if r.at + count > input.len { return detail_fail(doc, r, "a \\u escape needs its hexadecimal digits"); }
                var code: i64 = 0;
                for k in count {
                    let h = input[r.at + k];
                    let digit = if ascii::is_digit(h) { (h - '0') as i64 }
                                else if h >= 'a' && h <= 'f' { (h - 'a' + 10) as i64 }
                                else if h >= 'A' && h <= 'F' { (h - 'A' + 10) as i64 } else { -1 };
                    if digit < 0 { return detail_fail(doc, r, "a \\u escape needs its hexadecimal digits"); }
                    code = code * 16 + digit;
                }
                r.at += count;
                if code > 0x10ffff || (code >= 0xd800 && code <= 0xdfff) {
                    return detail_fail(doc, r, "a \\u escape must name a Unicode scalar value");
                }
                detail_utf8(doc.text, code);
            }
            else { return detail_fail(doc, r, "an unknown escape in a string"); }
            continue;
        }
        doc.text.push(c);
        r.at += 1;
    }
    return detail_fail(doc, r, "a string must end on its line");
}

fn detail_utf8(out: u8[>..]&, code: i64) {
    if code < 0x80 { out.push(code as u8); }
    else if code < 0x800 {
        out.push((0xc0 | (code >> 6)) as u8);
        out.push((0x80 | (code & 0x3f)) as u8);
    } else if code < 0x10000 {
        out.push((0xe0 | (code >> 12)) as u8);
        out.push((0x80 | ((code >> 6) & 0x3f)) as u8);
        out.push((0x80 | (code & 0x3f)) as u8);
    } else {
        out.push((0xf0 | (code >> 18)) as u8);
        out.push((0x80 | ((code >> 12) & 0x3f)) as u8);
        out.push((0x80 | ((code >> 6) & 0x3f)) as u8);
        out.push((0x80 | (code & 0x3f)) as u8);
    }
}
