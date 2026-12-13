// Helpers shared by the unit programs: key events as the terminal would decode them, and a scratch workspace.
namespace check;

import loon;
import orpheo;
import os;
import std;

fn key(code: loon_terminal::KeyCode, scalar: i64 = 0, control: bool = false, alt: bool = false, shift: bool = false,
       number: i32 = 0) -> loon_terminal::Event {
    return loon_terminal::Event.Key { loon_terminal::Key { code: code, scalar: scalar, number: number,
        modifiers: loon_terminal::Modifiers { shift: shift, alt: alt, control: control, .. }, .. } };
}

fn char(c: i64) -> loon_terminal::Event { return key(loon_terminal::KeyCode.Character, c); }
fn ctrl(c: i64) -> loon_terminal::Event { return key(loon_terminal::KeyCode.Character, c, true); }
fn enter() -> loon_terminal::Event { return key(loon_terminal::KeyCode.Enter); }
fn escape() -> loon_terminal::Event { return key(loon_terminal::KeyCode.Escape); }
fn function(n: i32) -> loon_terminal::Event { return key(loon_terminal::KeyCode.Function, 0, false, false, false, n); }

fn press(model: orpheo::Model&, host: orpheo::Host&, event: loon_terminal::Event) {
    orpheo::update(model, orpheo::Msg.Terminal { event });
    orpheo::settle(model, host);
}

fn type_text(model: orpheo::Model&, host: orpheo::Host&, text: const u8[:]) {
    for c in text { press(model, host, if c == '\n' { enter() } else { char(c) }); }
}

fn log_has(model: const orpheo::Model&, text: const u8[:]) -> bool {
    for entry in model.log { if find(orpheo::log_line(model, entry), text) >= 0 { return true; } }
    return false;
}

fn alt(c: i64) -> loon_terminal::Event { return key(loon_terminal::KeyCode.Character, c, false, true); }
fn tab() -> loon_terminal::Event { return key(loon_terminal::KeyCode.Tab); }
fn right() -> loon_terminal::Event { return key(loon_terminal::KeyCode.Right); }
fn left() -> loon_terminal::Event { return key(loon_terminal::KeyCode.Left); }
fn down() -> loon_terminal::Event { return key(loon_terminal::KeyCode.Down); }
fn up() -> loon_terminal::Event { return key(loon_terminal::KeyCode.Up); }

// The screen's text after painting the model at a size.
fn screen(model: orpheo::Model&, width: i32, height: i32) -> u8[>..] {
    orpheo::update(model, orpheo::Msg.Terminal { loon_terminal::Event.Resize { loon::TerminalSize { width, height } } });
    var frame = loon::Frame { .. };
    assert(loon::begin(frame, width, height));
    orpheo::paint(model, frame);
    var text: u8[>..] = [];
    loon::snapshot(frame, text);
    return text;
}

fn has(text: const u8[:], part: const u8[:]) -> bool { return find(text, part) >= 0; }

// A panel's title as the screen shows it without borders: "Spectrum · pattern bass" is a label line with SPECTRUM at
// the left and "pattern bass" at the right; "Spectrum" alone is a label line with SPECTRUM.
fn labelled(screen: const u8[:], title: const u8[:]) -> bool {
    var cut = find(title, " · ");
    let name_end = if cut < 0 { title.len } else { cut };
    var name: u8[>..] = [];
    for c in title[..name_end] { name.push(if c >= 'a' && c <= 'z' { c - 32 } else { c }); }
    let detail = if cut < 0 { "" } else { title[cut + 4..] };
    var found = false;
    each_split(screen, '\n') {
        let at = find(it, name[..]);
        if at >= 0 && find(it[at + name.len..], detail) >= 0 { found = true; }
    };
    return found;
}

// Shown on screen, as text or as a panel's label.
fn shown(screen: const u8[:], text: const u8[:]) -> bool { return has(screen, text) || labelled(screen, text); }

// A fresh, empty folder under .artifacts (the tests run from the repository root).
fn scratch(name: const u8[:]) -> u8[>..] {
    assert(make_dir(".artifacts"));
    assert(make_dir(".artifacts/unit"));
    let path = str(".artifacts/unit/", name);
    if is_dir(path) {
        var entries: u8[>..] = [];
        assert(list_dir(path, entries));
        each_split(entries[..], '\n') {
            if it.len > 0 {
                let inner = str(path, "/", it);
                if is_dir(inner) { assert(delete_dir(inner)); } else { assert(delete_file(inner)); }
            }
        };
    } else {
        assert(make_dir(path));
    }
    return path;
}

fn write(directory: const u8[:], name: const u8[:], text: const u8[:]) {
    assert(write_file(str(directory, "/", name), text));
}

fn read(directory: const u8[:], name: const u8[:]) -> u8[>..] {
    var text: u8[>..] = [];
    assert(read_file(str(directory, "/", name), text));
    return text;
}

// The current file's text, and its caret as a byte offset into it.
fn text(model: orpheo::Model&) -> u8[>..] {
    var out: u8[>..] = [];
    if orpheo::has_open_file(model) { orpheo::session_text(model, model.current, out); }
    return out;
}

fn session_text(model: orpheo::Model&, session: i64) -> u8[>..] {
    var out: u8[>..] = [];
    orpheo::session_text(model, session, out);
    return out;
}

fn caret(model: orpheo::Model&) -> i64 {
    let whole = text(model);
    return orpheo::offset_of(whole[..], orpheo::current_code(model).caret);
}
