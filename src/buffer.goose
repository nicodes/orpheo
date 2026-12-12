namespace orpheo;

import loon;
import std;

// The pattern editor, behind one small wrapper so the widget can be replaced in this file alone. It is Loon's
// multi-line `Editor` today. Nothing outside this file names the widget or its options.
type Buffer = loon::Editor;

fn detail_buffer_options(focused: bool) -> loon::EditorOptions {
    return loon::EditorOptions { multiline: true, max_bytes: MAX_PATTERN_BYTES, focused: focused, .. };
}

// What the editor can hold of `text`. LIBRARY GAP (Loon): `loon::Editor` drops tabs and other control characters and
// turns "\r\n" into two line breaks when text is inserted, so text is normalised first: CRLF and CR become LF and a
// tab becomes four spaces. Returns true when that changed anything, so the caller can say so.
fn normalise_text(text: const u8[:], out: u8[>..]&) -> bool {
    var changed = false;
    var i = 0;
    while i < text.len {
        let c = text[i];
        if c == '\r' {
            out.push('\n');
            if i + 1 < text.len && text[i + 1] == '\n' { i += 1; }
            changed = true;
        } else if c == '\t' {
            out.append("    ");
            changed = true;
        } else {
            out.push(c);
        }
        i += 1;
    }
    return changed;
}

// Replaces the whole text and puts the caret at the start. Returns true when the text had to be normalised.
fn buffer_set(buffer: Buffer&, text: const u8[:]) -> bool {
    var clean: u8[>..] = [];
    let changed = normalise_text(text, clean);
    loon::editor_set(buffer, clean[..], detail_buffer_options(true));
    buffer.caret = 0;
    // Anything else the editor still refused (other control characters) also counts as a change.
    return changed || buffer.value[..] != clean[..];
}

// Replaces the whole text and puts the caret at byte `caret` (clamped). Several sessions share the one editor, so
// switching between them, and rewriting a mute marker, puts the text back with its caret. Returns true when the text
// had to be normalised.
fn buffer_replace(buffer: Buffer&, text: const u8[:], caret: i64) -> bool {
    let changed = buffer_set(buffer, text);
    buffer.caret = clamp(caret, 0, buffer.value.len);
    return changed;
}

fn buffer_set_caret(buffer: Buffer&, caret: i64) { buffer.caret = clamp(caret, 0, buffer.value.len); }

fn buffer_text(buffer: const Buffer&) -> const u8[:] { return buffer.value[..]; }

fn buffer_caret(buffer: const Buffer&) -> i64 { return clamp(buffer.caret, 0, buffer.value.len); }

// Passes a terminal event to the editor. True when the editor used it (an edit or a caret move).
fn buffer_handle(buffer: Buffer&, event: loon_terminal::Event, payload: const u8[:]) -> bool {
    return loon::editor_handle(buffer, event, payload, detail_buffer_options(true));
}

fn buffer_draw(frame: loon::Frame&, area: loon::Rect, buffer: const Buffer&, focused: bool) {
    loon::editor_draw(frame, area, buffer, detail_buffer_options(focused));
}

// A one-line text field for prompts (a new file's name, a tempo), on the same widget.
fn field_set(field: Buffer&, text: const u8[:]) {
    loon::editor_set(field, text, loon::EditorOptions { max_bytes: MAX_NAME_BYTES, .. });
}

fn field_handle(field: Buffer&, event: loon_terminal::Event, payload: const u8[:]) -> bool {
    return loon::editor_handle(field, event, payload, loon::EditorOptions { max_bytes: MAX_NAME_BYTES, .. });
}

fn field_draw(frame: loon::Frame&, area: loon::Rect, field: const Buffer&) {
    loon::editor_draw(frame, area, field, loon::EditorOptions { max_bytes: MAX_NAME_BYTES, .. });
}
