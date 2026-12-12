namespace orpheo;

import std;

// Short text that lives inline in the model: a file name, a log line, a status string. Longer text is clipped at a
// character boundary, never split inside a UTF-8 sequence.
let LINE_BYTES = 256;
type Line = u8[..256];

// Appends as much of `text` as fits.
fn put(line: Line&, text: const u8[:]) {
    var end = min(text.len, LINE_BYTES - line.len);
    // Step back over continuation bytes so a clipped line stays valid UTF-8.
    if end < text.len { while end > 0 && (text[end] & 0xc0) == 0x80 { end -= 1; } }
    line.append(text[..end]);
}

// Replaces the contents of `line` with as much of `text` as fits.
fn set(line: Line&, text: const u8[:]) {
    line.clear();
    put(line, text);
}

fn line_of(text: const u8[:]) -> Line {
    var line: Line = [];
    put(line, text);
    return line;
}
