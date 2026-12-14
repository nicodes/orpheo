namespace orpheo;

import loon;
import std;

// The pattern editor is Loon's code editor, one per open file. Nothing outside this file and the editor panel names the
// widget's internals; the reducer works through the functions here.
//
// LIBRARY GAP (Goose): a `loon::CodeEditor` is a root struct, and a root struct can be owned only by a local or a
// global declaration, never by an array element (Goose spec §3.4; "constant arrays of owners" is an open item). So the
// application owns a fixed pool of editors (`MAX_EDITORS`) and the model holds references to them (`Model.editors`).
// Every open file gets one while there are enough; past that, the least recently used file gives its editor up: its
// text and caret are parked in `Model.docs`, and only its undo history is lost.
type CodeBuffer = loon::CodeEditor;

// A one-line text field for prompts: a new file's name, a tempo, a search.
type Field = loon::Editor;

let MAX_EDITORS = 8;

// Decoration groups in an editor.
let FLASH_DECORATION: i32 = 1;
let ERROR_DECORATION: i32 = 2;
// A configuration file's problems: one group each, from this one up, so each follows its own line through edits.
let PROBLEM_DECORATION: i32 = 10;
let FLASH_MS = 350;

// How the editor behaves for a session: the dialect's comment prefix, the theme's colours, and the search in progress.
fn code_options(model: const Model&, session: i64, focused: bool) -> loon::CodeEditorOptions {
    let theme = model.theme;
    let dialect = if session >= 0 { model.sessions[session].caps.dialect } else { Dialect.Plain };
    return loon::CodeEditorOptions {
        tab_width:       4,
        soft_tabs:       true,
        line_numbers:    true,
        marks:           true,
        focused:         focused,
        max_bytes:       MAX_PATTERN_BYTES,
        comment_prefix:  comment_prefix(dialect),
        search:          if model.dialog == Dialog.Find { field_text(model.prompt) } else { "" },
        search_case:     false,
        style:           style_text(theme),
        gutter_style:    style_dim(theme),
        gutter_current:  loon::StylePatch { fg: loon::ColorChange.Set { color(theme.text) }, .. },
        selection:       highlight_patch(theme, theme.selection),
        match_style:     loon::StylePatch { bg: loon::ColorChange.Set { color(theme.border) }, underline: loon::Toggle.On, .. },
        bracket_style:   loon::StylePatch { fg: loon::ColorChange.Set { color(theme.accent) }, bold: loon::Toggle.On, .. },
        scrollbar_style: loon::Scrollbar { track: "│", style: style_border(theme), thumb_style: style_dim(theme), .. },
        ..
    };
}

// The editor of session `session`, which must have one (`attach_editor`).
fn session_code(model: Model&, session: i64) -> CodeBuffer& { return model.editors[model.sessions[session].editor]; }

// The editor of the current session, to change or to read. Only call these when a file is open.
fn current_code(model: Model&) -> CodeBuffer& { return model.editors[model.sessions[model.current].editor]; }
fn current_view(model: const Model&) -> const CodeBuffer& { return model.editors[model.sessions[model.current].editor]; }

// A session's text, replacing `out`: from its editor, or where it is parked.
fn session_text(model: const Model&, session: i64, out: u8[>..]&) {
    let s = model.sessions[session];
    if s.editor >= 0 { loon::code_text(model.editors[s.editor], out); }
    else {
        out.clear();
        out.append(model.docs[s.doc_at..s.doc_at + s.doc_len]);
    }
}

// Line `line` (0-based) of a session's text, without its line ending; "" past the end.
fn session_line(model: const Model&, session: i64, line: i64) -> const u8[:] {
    let s = model.sessions[session];
    if s.editor >= 0 { return loon::code_line(model.editors[s.editor], line); }
    let text = model.docs[s.doc_at..s.doc_at + s.doc_len];
    var number = 0;
    var start = 0;
    while number < line {
        let next = find(text[start..], "\n");
        if next < 0 { return ""; }
        start += next + 1;
        number += 1;
    }
    var end = line_end(text, start);
    if end > start && text[end - 1] == '\r' { end -= 1; }
    return text[start..end];
}

// The byte offset in `text` (as `code_text` gives it) of an editor position, and back.
fn offset_of(text: const u8[:], position: loon::CodePosition) -> i64 {
    var line = 0;
    var at = 0;
    while line < position.line && at < text.len {
        let next = find(text[at..], "\n");
        if next < 0 { return text.len; }
        at += next + 1;
        line += 1;
    }
    return min(at + max(0, position.column), line_end(text, at));
}

fn position_of(text: const u8[:], offset: i64) -> loon::CodePosition {
    let at = clamp(offset, 0, text.len);
    let start = line_start(text, at);
    return loon::CodePosition { line_number(text, at) - 1, at - start };
}

// Which editor slots are taken.
fn detail_slot_owner(model: const Model&, slot: i64) -> i64 {
    for i in model.sessions.len { if model.sessions[i].editor == slot { return i; } }
    return -1;
}

// Gives session `session` an editor, taking one from the least recently used other session when every editor is busy,
// and loads its parked text into it. Does nothing when it has one.
fn attach_editor(model: Model&, session: i64) {
    model.use_count += 1;
    model.sessions[session].used = model.use_count;
    if model.sessions[session].editor >= 0 || model.editors.len == 0 { return; }
    var slot = -1;
    for k in model.editors.len { if slot < 0 && detail_slot_owner(model, k) < 0 { slot = k; } }
    if slot < 0 {
        var victim = -1;
        for i in model.sessions.len {
            let s = model.sessions[i];
            if i == session || s.editor < 0 { continue; }
            if victim < 0 || s.used < model.sessions[victim].used { victim = i; }
        }
        slot = model.sessions[victim].editor;
        // Park the victim's text and caret; its undo history goes with the editor.
        var text: u8[>..] = [];
        loon::code_text(model.editors[slot], text);
        model.sessions[victim].caret = model.editors[slot].caret;
        model.sessions[victim].editor = -1;
        detail_doc_store(model, victim, text[..]);
    }
    let s = model.sessions[session];
    var text: u8[>..] = [];
    text.append(model.docs[s.doc_at..s.doc_at + s.doc_len]);
    detail_doc_store(model, session, "");
    model.sessions[session].editor = slot;
    let editor .= model.editors[slot];
    loon::code_load(editor, text[..]);
    loon::code_set_caret(editor, s.caret);
    // An error mark outlives the editor change.
    if s.error_line > 0 { detail_mark_error(model, session); }
    if s.problems.len > 0 { mark_problems(model, session); }
}

// Marks the lines of a configuration session's problems in its editor.
fn mark_problems(model: Model&, session: i64) {
    let s = model.sessions[session];
    if s.editor < 0 { return; }
    let editor .= model.editors[s.editor];
    for i in MAX_PROBLEMS { loon::code_clear_decorations(editor, PROBLEM_DECORATION + i as i32); }
    for i in s.problems.len {
        let line = s.problems[i].line - 1;
        if line < 0 || line >= loon::code_line_count(editor) { continue; }
        loon::code_decorate(editor, loon::CodePosition { line, 0 }, loon::CodePosition { line, loon::code_line(editor, line).len },
                            loon::StylePatch { underline: loon::Toggle.On, .. }, PROBLEM_DECORATION + i as i32, 0, model.now);
    }
}

// The line (1-based) problem `index` of a session is on now, following edits.
fn problem_line_now(model: const Model&, session: i64, index: i64) -> i64 {
    let s = model.sessions[session];
    if s.editor >= 0 {
        for d in loon::code_decorations(model.editors[s.editor]) {
            if d.id == PROBLEM_DECORATION + index as i32 { return d.from.line + 1; }
        }
    }
    return s.problems[index].line;
}

// Marks the line of the session's error in its editor.
fn detail_mark_error(model: Model&, session: i64) {
    let s = model.sessions[session];
    if s.editor < 0 { return; }
    let editor .= model.editors[s.editor];
    loon::code_clear_decorations(editor, ERROR_DECORATION);
    if s.error_line <= 0 { return; }
    let line = s.error_line - 1;
    loon::code_decorate(editor, loon::CodePosition { line, 0 }, loon::CodePosition { line, loon::code_line(editor, line).len },
                        loon::StylePatch { fg: loon::ColorChange.Set { color(model.theme.keyword) }, underline: loon::Toggle.On, .. },
                        ERROR_DECORATION, 0, model.now);
}

// The line (1-based) the session's error mark is on now, following edits; 0 for none.
fn error_line_now(model: const Model&, session: i64) -> i64 {
    let s = model.sessions[session];
    if s.error_line <= 0 { return 0; }
    if s.editor < 0 { return s.error_line; }
    for d in loon::code_decorations(model.editors[s.editor]) {
        if d.id == ERROR_DECORATION { return d.from.line + 1; }
    }
    return s.error_line;
}

// Flashes lines first..last (1-based) of the current editor: what was just sent to the engine.
fn flash_lines(model: Model&, first: i64, last: i64) {
    if model.current < 0 || model.sessions[model.current].editor < 0 { return; }
    let editor .= current_code(model);
    loon::code_clear_decorations(editor, FLASH_DECORATION);
    let end = max(first, last) - 1;
    loon::code_decorate(editor, loon::CodePosition { first - 1, 0 }, loon::CodePosition { end, loon::code_line(editor, end).len },
                        highlight_patch(model.theme, model.theme.flash), FLASH_DECORATION,
                        FLASH_MS, model.now);
}

// The earliest time (the caller's clock) a timed decoration of a visible editor ends, or -1: the loop wakes then to
// redraw without it. A new message's time on the bottom line (`hint_room`) counts as one.
fn decoration_deadline(model: const Model&) -> i64 {
    var next = -1;
    if model.log.len > 0 {
        let fresh = model.log[model.log.len - 1].when + FRESH_MESSAGE_NS;
        if fresh > model.now { next = fresh; }
    }
    if model.current < 0 || model.sessions[model.current].editor < 0 { return next; }
    for d in loon::code_decorations(current_view(model)) {
        if d.expires != 0 && (next < 0 || d.expires < next) { next = d.expires; }
    }
    return next;
}

// The prompt field.
fn field_set(field: Field&, text: const u8[:]) {
    loon::editor_set(field, text, loon::EditorOptions { max_bytes: MAX_NAME_BYTES, .. });
}

fn field_text(field: const Field&) -> const u8[:] { return field.value[..]; }

fn field_handle(field: Field&, event: loon_terminal::Event, payload: const u8[:]) -> bool {
    return loon::editor_handle(field, event, payload, loon::EditorOptions { max_bytes: MAX_NAME_BYTES, .. });
}

fn field_draw(frame: loon::Frame&, area: loon::Rect, field: const Field&, style: loon::Style = loon::Style { .. }) {
    loon::editor_draw(frame, area, field, loon::EditorOptions { max_bytes: MAX_NAME_BYTES, style: style, .. });
}

// What the editor last copied, for the application to put on the terminal's clipboard.
fn copied_text(model: const Model&) -> const u8[:] {
    if model.current < 0 || model.sessions[model.current].editor < 0 { return ""; }
    return loon::code_clipboard(current_view(model));
}

// Says where a copy went: the terminal's clipboard, or only Orpheo's own (Ctrl+V still pastes it).
fn report_copy(model: Model&, bytes: i64, terminal: bool) {
    let text: u8[>..] = if terminal { str("copied ", bytes, " bytes to the clipboard") }
                        else { str("copied ", bytes, " bytes (this terminal does not take clipboard writes; Ctrl+V pastes them here)") };
    log_add(model, LogLevel.Info, text[..]);
}
