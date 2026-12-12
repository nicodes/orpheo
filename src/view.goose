namespace orpheo;

import loon;
import std;

// The screen. PLACEHOLDER: the look is still to be chosen, so this is the plainest layout that shows every part, and
// all layout and styling live in this file alone. It reads the model and never changes it.
//
//     status line
//     files | editor
//     log
//     key help, or the open question

let MIN_WIDTH = 40;
let MIN_HEIGHT = 10;

fn detail_plain() -> loon::Style { return loon::Style { .. }; }
fn detail_strong() -> loon::Style { return loon::Style { bold: true, .. }; }
fn detail_bar() -> loon::Style { return loon::Style { reverse: true, .. }; }
fn detail_faint() -> loon::Style { return loon::Style { dim: true, .. }; }

fn detail_title(frame: loon::Frame&, area: loon::Rect, title: const u8[:], focused: bool) {
    let label = if focused { str("[", title, "]") } else { str(" ", title, " ") };
    loon::text(frame, area, area.x, area.y, label[..], if focused { detail_strong() } else { detail_faint() });
}

fn detail_status(model: const Model&, frame: loon::Frame&, area: loon::Rect) {
    loon::fill(frame, area, detail_bar());
    // Most important first: a narrow terminal or a long path cuts the end off.
    var line: u8[>..] = [];
    line.append(" Orpheo | ");
    if has_open_file(model) { format(line, model.open_name[..], if model.dirty { " (modified)" } else { "" }); }
    else { line.append("no file"); }
    format(line, " | engine ", model.caps.name[..], ": ", status_name(model.status));
    if model.tempo > 0.0 { format(line, " | ", model.tempo, " bpm"); }
    format(line, " | ", model.workspace[..]);
    if model.version.len > 0 { format(line, " | ", model.version[..]); }
    loon::text(frame, area, area.x, area.y, line[..], detail_bar());
}

fn detail_files(model: const Model&, frame: loon::Frame&, area: loon::Rect) {
    let focused = model.focus == Focus.Files && model.dialog == Dialog.None;
    detail_title(frame, area, "Files", focused);
    let rows = (area.height - 1) as i64;
    if model.files.len == 0 {
        loon::text(frame, area, area.x, area.y + 1, " (none)", detail_faint());
        return;
    }
    // Keep the selection in view.
    let first = max(0, model.selected - rows + 1);
    for row in rows {
        let i = first + row;
        if i >= model.files.len { break; }
        let selected = i == model.selected;
        let name = model.files[i].name[..];
        let label = str(if selected { ">" } else { " " }, if i == model.open { "*" } else { " " }, name);
        let style = if selected && focused { detail_bar() } else if i == model.open { detail_strong() } else { detail_plain() };
        loon::text(frame, area, area.x, area.y + 1 + row as i32, label[..], style);
    }
}

fn detail_editor(model: const Model&, frame: loon::Frame&, area: loon::Rect) {
    let focused = model.focus == Focus.Editor && model.dialog == Dialog.None;
    let title = if has_open_file(model) { str("Editor: ", model.open_name[..]) } else { str("Editor") };
    detail_title(frame, area, title[..], focused);
    let body = loon::Rect { area.x, area.y + 1, area.width, area.height - 1 };
    if !has_open_file(model) {
        loon::text(frame, body, body.x, body.y, "No file open. Select one and press Enter, or press Ctrl+N.", detail_faint());
        return;
    }
    buffer_draw(frame, body, model.buffer, focused);
}

fn detail_log(model: const Model&, frame: loon::Frame&, area: loon::Rect) {
    let focused = model.focus == Focus.Log && model.dialog == Dialog.None;
    let rows = (area.height - 1) as i64;
    // Scrolled all the way back, the oldest page still fills the pane.
    let scroll = max(0, min(model.log_scroll, model.log.len - rows));
    let title = if scroll > 0 { str("Log (", scroll, " newer below)") } else { str("Log") };
    detail_title(frame, area, title[..], focused);
    let last = model.log.len - 1 - scroll;
    let first = max(0, last - rows + 1);
    for i in first..last + 1 {
        let entry = model.log[i];
        let prefix = match entry.level { Info => "  ", Warning => "! ", Error => "E " };
        let style = match entry.level { Info => detail_plain(), Warning => detail_strong(), Error => detail_strong() };
        let line = str(prefix, entry.text[..]);
        loon::text(frame, area, area.x, area.y + 1 + (i - first) as i32, line[..], style);
    }
}

fn detail_bottom(model: const Model&, frame: loon::Frame&, area: loon::Rect) {
    match model.dialog {
        None => {
            var x = area.x;
            for help in KEY_HELP {
                let greyed = help.command == Command.Tempo && !model.caps.tempo;
                let part = str(help.keys, " ", help.label, "  ");
                loon::text(frame, area, x, area.y, part[..], if greyed { detail_faint() } else { detail_plain() });
                x += part.len as i32;
            }
        },
        Unsaved => {
            let question = str("Unsaved changes in ", model.open_name[..], ". Save first? y: save  n: discard  Esc: cancel");
            loon::text(frame, area, area.x, area.y, question[..], detail_strong());
        },
        NewFile, Tempo => {
            let label = if model.dialog == Dialog.NewFile { "New file name: " } else { "Tempo (bpm): " };
            loon::text(frame, area, area.x, area.y, label, detail_strong());
            let width = loon::text_width(label) as i32;
            field_draw(frame, loon::Rect { area.x + width, area.y, max(1, area.width - width), 1 }, model.prompt);
        },
    }
}

fn paint(model: const Model&, frame: loon::Frame&) {
    let area = frame.area;
    loon::hide_cursor(frame);
    if area.width < MIN_WIDTH || area.height < MIN_HEIGHT {
        loon::text(frame, area, area.x, area.y, str("Orpheo needs at least ", MIN_WIDTH, "x", MIN_HEIGHT)[..]);
        return;
    }
    let log_height = clamp(area.height / 4, 4, 12);
    let middle_height = area.height - 2 - log_height;
    let files_width = clamp(area.width / 4, 14, 30);
    detail_status(model, frame, loon::Rect { area.x, area.y, area.width, 1 });
    detail_files(model, frame, loon::Rect { area.x, area.y + 1, files_width, middle_height });
    for row in middle_height { loon::text(frame, area, area.x + files_width, area.y + 1 + row, "|", detail_faint()); }
    detail_editor(model, frame, loon::Rect { area.x + files_width + 2, area.y + 1, area.width - files_width - 2, middle_height });
    detail_log(model, frame, loon::Rect { area.x, area.y + 1 + middle_height, area.width, log_height });
    detail_bottom(model, frame, loon::Rect { area.x, area.y + area.height - 1, area.width, 1 });
}
