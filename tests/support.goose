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
    for entry in model.log { if find(entry.text[..], text) >= 0 { return true; } }
    return false;
}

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
