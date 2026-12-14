// Boundaries: Orpheo reads and writes only plain files directly inside the workspace folder, never through a path in
// a name, never over an existing file when creating one, and never a name Windows would treat as a device.
import orpheo from "..";
import loon from "nicodes/loon@092f44da10272b4559e34f7d2a803e5a7bbef0f7";
import .support;
import os;
import std;

fn names() {
    for good in ["a.strudel", "Beat 01.tidal", "x", "über.scd", "a.b.c"] { assert(orpheo::valid_name(good)); }
    let bad = ["", ".", "..", "../x", "..\\x", "a/b", "a\\b", "/etc/passwd", "C:\\x", "C:x", ".hidden", "a\x00b",
               "a\nb", "a\x7fb", "x.", "x ", "CON", "con.strudel", "Nul", "COM1.txt", "lpt9", "a<b", "a>b", "a|b",
               "a?b", "a*b", "a\"b"];
    for name in bad { assert(!orpheo::valid_name(name)); }
    // Reserved only as a whole stem.
    assert(orpheo::valid_name("console.strudel") && orpheo::valid_name("com10") && orpheo::valid_name("comx"));
    var long: u8[>..] = [];
    long.resize(orpheo::MAX_NAME_BYTES + 1, 'a');
    assert(!orpheo::valid_name(long[..]));
}

fn file_operations_stay_inside() {
    let directory = check::scratch("security");
    let outside = check::scratch("security-outside");
    check::write(outside, "victim.strudel", "keep");
    check::write(directory, "a.strudel", "a");
    var text: u8[>..] = [];
    let path = "../security-outside/victim.strudel";
    var ok, problem = orpheo::read_pattern(directory[..], path, text);
    assert(!ok && text.len == 0);
    ok, problem = orpheo::save_pattern(directory[..], path, "overwritten");
    assert(!ok);
    ok, problem = orpheo::create_pattern(directory[..], "../security-outside/new.strudel");
    assert(!ok && !file_exists(str(outside, "/new.strudel")));
    assert(check::read(outside, "victim.strudel")[..] == "keep");

    // Creating never replaces a file or a folder.
    ok, problem = orpheo::create_pattern(directory[..], "a.strudel");
    assert(!ok && problem == "a file with that name already exists" && check::read(directory, "a.strudel")[..] == "a");
    assert(make_dir(str(directory, "/folder")));
    ok, problem = orpheo::create_pattern(directory[..], "folder");
    assert(!ok && is_dir(str(directory, "/folder")));
    assert(delete_dir(str(directory, "/folder")));

    // A folder is never listed or opened as a pattern.
    assert(make_dir(str(directory, "/sub.strudel")));
    var listed: u8[>..] = [];
    assert(orpheo::list_patterns(directory[..], listed) && listed[..] == "a.strudel\n");
    ok, problem = orpheo::read_pattern(directory[..], "sub.strudel", text);
    assert(!ok);
    assert(delete_dir(str(directory, "/sub.strudel")));
}

fn reducer_refuses_unsafe_names() {
    let directory = check::scratch("security-reducer");
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    orpheo::start(model, directory[..], orpheo::null_caps());
    orpheo::settle(model, host);
    check::press(model, host, check::ctrl('n'));
    // A name pasted with a path in it is refused before any effect is asked for.
    orpheo::update(model, orpheo::Msg.Terminal { loon_terminal::Event.Paste }, "../../evil.strudel");
    orpheo::update(model, orpheo::Msg.Terminal { check::enter() });
    assert(model.effects.len == 0 && model.dialog == orpheo::Dialog.NewFile);
    assert(!file_exists(".artifacts/evil.strudel"));
}

fn main() {
    names();
    file_operations_stay_inside();
    reducer_refuses_unsafe_names();
    print("security: ok");
}
