// The reducer and the effect host, driven headlessly: whole journeys without a terminal.
import orpheo from "..";
import loon from "nicodes/loon@v0.4.0";
import .support;
import os;
import std;

let FIRST = "s(\"bd sd\")\n\nnote(\"c e g\")\n.slow(2)\n";

fn starts_and_opens() {
    let directory = check::scratch("reducer-open");
    check::write(directory, "a.strudel", FIRST);
    check::write(directory, "b.tidal", "d1 $ s \"bd\"\n");
    check::write(directory, ".hidden", "x");
    var buffer = orpheo::Buffer { .. };
    var prompt = orpheo::Buffer { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { buffer: buffer, prompt: prompt, .. };
    orpheo::start(model, directory[..], orpheo::engine_caps(host.engine));
    // start only asks; nothing has happened yet.
    assert(model.effects.len == 2 && model.files.len == 0);
    orpheo::settle(model, host);
    assert(model.files.len == 2 && model.files[0].name == "a.strudel" && model.files[1].name == "b.tidal");
    assert(model.status == orpheo::EngineStatus.Running && starts_with(model.version[..], "null"));
    assert(model.focus == orpheo::Focus.Files && !orpheo::has_open_file(model));

    // Typing in the editor before a file is open does nothing; evaluating says why.
    check::press(model, host, check::key(loon_terminal::KeyCode.Tab));
    assert(model.focus == orpheo::Focus.Editor);
    check::press(model, host, check::char('x'));
    assert(orpheo::buffer_text(model.buffer).len == 0 && !model.dirty);
    check::press(model, host, check::ctrl('j'));
    assert(check::log_has(model, "open a file"));

    // Shift+Tab goes back to the file list; Down, Up and Enter open the first file.
    check::press(model, host, check::key(loon_terminal::KeyCode.Tab, 0, false, false, true));
    assert(model.focus == orpheo::Focus.Files);
    check::press(model, host, check::key(loon_terminal::KeyCode.Down));
    assert(model.selected == 1);
    check::press(model, host, check::key(loon_terminal::KeyCode.Down));
    assert(model.selected == 1);
    check::press(model, host, check::key(loon_terminal::KeyCode.Up));
    check::press(model, host, check::enter());
    assert(model.open == 0 && model.open_name == "a.strudel" && model.focus == orpheo::Focus.Editor);
    assert(orpheo::buffer_text(model.buffer) == FIRST && !model.dirty);
}

fn fixture_open(name: const u8[:], model: orpheo::Model&, host: orpheo::Host&) {
    orpheo::start(model, name, orpheo::engine_caps(host.engine));
    orpheo::settle(model, host);
    check::press(model, host, check::enter());
    assert(model.open == 0);
}

fn edits_evaluate_and_save() {
    let directory = check::scratch("reducer-edit");
    check::write(directory, "a.strudel", FIRST);
    var buffer = orpheo::Buffer { .. };
    var prompt = orpheo::Buffer { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { buffer: buffer, prompt: prompt, .. };
    fixture_open(directory[..], model, host);

    check::type_text(model, host, "x");
    assert(model.dirty);
    // Deleting the edit again leaves nothing unsaved.
    check::press(model, host, check::key(loon_terminal::KeyCode.Backspace));
    assert(!model.dirty);
    check::type_text(model, host, "x");

    // Ctrl+Enter sends the engine's unit (the null engine's is a block) as an effect; nothing runs until settle.
    orpheo::update(model, orpheo::Msg.Terminal { check::key(loon_terminal::KeyCode.Enter, 0, true) });
    assert(model.effects.len == 1);
    match model.effects[0] {
        Engine e => {
            assert(e.request == orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Block, 1, 1 });
            assert(model.effect_text[e.at..e.at + e.len] == "xs(\"bd sd\")");
        },
        _ => { assert(false); },
    }
    orpheo::settle(model, host);
    assert(model.effects.len == 0 && check::log_has(model, "eval #1 block lines 1-1"));

    // On a blank line there is no block.
    check::press(model, host, check::key(loon_terminal::KeyCode.Down));
    check::press(model, host, check::key(loon_terminal::KeyCode.Enter, 0, true));
    assert(check::log_has(model, "nothing to evaluate"));

    // F5 always sends the whole document.
    check::press(model, host, check::function(5));
    assert(check::log_has(model, "eval #2 document lines 1-4"));

    // An engine whose unit is the document gets the whole document from Ctrl+Enter too.
    model.caps.unit = orpheo::EvalUnit.Document;
    check::press(model, host, check::key(loon_terminal::KeyCode.Enter, 0, true));
    assert(check::log_has(model, "eval #3 document lines 1-4"));
    model.caps.unit = orpheo::EvalUnit.Block;

    orpheo::update(model, orpheo::Msg.Terminal { check::ctrl('.') });
    assert(model.effects.len == 1 && model.effects[0] == orpheo::Effect.Engine { orpheo::EngineRequest.Hush, 0, 0 });
    orpheo::settle(model, host);

    // An evaluation error is mapped to the open file's line.
    orpheo::update(model, orpheo::Msg.Engine { orpheo::EngineEvent.EvalError { 3, 3 } }, "unknown function");
    assert(check::log_has(model, "a.strudel:3: unknown function"));

    check::press(model, host, check::ctrl('s'));
    assert(!model.dirty && check::log_has(model, "saved a.strudel"));
    let disk = check::read(directory, "a.strudel");
    assert(disk[..] == str("x", FIRST)[..]);
}

fn unsaved_changes() {
    let directory = check::scratch("reducer-unsaved");
    check::write(directory, "a.strudel", FIRST);
    check::write(directory, "b.strudel", "b\n");
    var buffer = orpheo::Buffer { .. };
    var prompt = orpheo::Buffer { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { buffer: buffer, prompt: prompt, .. };
    fixture_open(directory[..], model, host);
    check::type_text(model, host, "1");

    // Quit asks; Escape cancels.
    check::press(model, host, check::ctrl('q'));
    assert(model.dialog == orpheo::Dialog.Unsaved && !model.quit);
    check::press(model, host, check::escape());
    assert(model.dialog == orpheo::Dialog.None && !model.quit && model.dirty);

    // Opening another file asks; n discards and opens it.
    model.focus = orpheo::Focus.Files;
    check::press(model, host, check::key(loon_terminal::KeyCode.Down));
    check::press(model, host, check::enter());
    assert(model.dialog == orpheo::Dialog.Unsaved && model.open == 0);
    check::press(model, host, check::char('n'));
    assert(model.open == 1 && orpheo::buffer_text(model.buffer) == "b\n" && !model.dirty);
    assert(check::read(directory, "a.strudel")[..] == FIRST);

    // Ctrl+C asks too; y saves, then quits.
    check::type_text(model, host, "2");
    check::press(model, host, loon_terminal::Event.Interrupt { loon_terminal::Interruption.Interrupt });
    assert(model.dialog == orpheo::Dialog.Unsaved);
    check::press(model, host, check::char('y'));
    assert(model.quit && check::read(directory, "b.strudel")[..] == "2b\n");

    // A hang-up cannot wait for an answer.
    model.quit = false;
    check::type_text(model, host, "3");
    check::press(model, host, loon_terminal::Event.Interrupt { loon_terminal::Interruption.Hangup });
    assert(model.quit);

    // Without changes, quitting does not ask.
    model.quit = false;
    model.dirty = false;
    check::press(model, host, check::ctrl('q'));
    assert(model.quit && model.dialog == orpheo::Dialog.None);
}

fn new_file_and_tempo() {
    let directory = check::scratch("reducer-new");
    check::write(directory, "a.strudel", FIRST);
    var buffer = orpheo::Buffer { .. };
    var prompt = orpheo::Buffer { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { buffer: buffer, prompt: prompt, .. };
    fixture_open(directory[..], model, host);
    check::type_text(model, host, "q");

    check::press(model, host, check::ctrl('n'));
    assert(model.dialog == orpheo::Dialog.NewFile);
    check::type_text(model, host, "../x");
    check::press(model, host, check::enter());
    assert(model.dialog == orpheo::Dialog.NewFile && check::log_has(model, "may not start with a dot"));
    for i in 4 { check::press(model, host, check::key(loon_terminal::KeyCode.Backspace)); }
    check::type_text(model, host, "a.strudel");
    check::press(model, host, check::enter());
    assert(check::log_has(model, "already exists"));
    for i in 9 { check::press(model, host, check::key(loon_terminal::KeyCode.Backspace)); }
    check::type_text(model, host, "c.strudel");
    // The open file has unsaved changes, so the new file waits for an answer.
    check::press(model, host, check::enter());
    assert(model.dialog == orpheo::Dialog.Unsaved);
    check::press(model, host, check::char('y'));
    assert(check::read(directory, "a.strudel")[..] == str("q", FIRST)[..]);
    assert(model.files.len == 2 && model.open_name == "c.strudel" && orpheo::buffer_text(model.buffer).len == 0);
    assert(file_exists(str(directory, "/c.strudel")));

    check::press(model, host, check::ctrl('t'));
    assert(model.dialog == orpheo::Dialog.Tempo);
    check::type_text(model, host, "fast");
    check::press(model, host, check::enter());
    assert(model.dialog == orpheo::Dialog.Tempo && check::log_has(model, "positive number"));
    check::press(model, host, check::escape());
    check::press(model, host, check::ctrl('t'));
    check::type_text(model, host, "128");
    check::press(model, host, check::enter());
    assert(model.dialog == orpheo::Dialog.None && model.tempo == 128.0);

    // An engine that cannot set a tempo is not asked.
    model.caps.tempo = false;
    check::press(model, host, check::ctrl('t'));
    assert(model.dialog == orpheo::Dialog.None && check::log_has(model, "cannot set a tempo"));

    check::press(model, host, check::function(2));
    assert(model.status == orpheo::EngineStatus.Stopped);
    check::press(model, host, check::function(2));
    assert(model.status == orpheo::EngineStatus.Running);
}

fn log_and_view() {
    let directory = check::scratch("reducer-view");
    check::write(directory, "a.strudel", FIRST);
    var buffer = orpheo::Buffer { .. };
    var prompt = orpheo::Buffer { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { buffer: buffer, prompt: prompt, .. };
    fixture_open(directory[..], model, host);
    for i in 1200 { orpheo::log(model, orpheo::LogLevel.Info, str("line ", i)); }
    assert(model.log.len == orpheo::MAX_LOG);
    model.focus = orpheo::Focus.Log;
    check::press(model, host, check::key(loon_terminal::KeyCode.Up));
    check::press(model, host, check::key(loon_terminal::KeyCode.Up));
    assert(model.log_scroll == 2);
    // A new line keeps the view where it was.
    orpheo::log(model, orpheo::LogLevel.Info, "newest");
    assert(model.log_scroll == 3);
    check::press(model, host, check::key(loon_terminal::KeyCode.End));
    assert(model.log_scroll == 0);

    var frame = loon::Frame { .. };
    var text: u8[>..] = [];
    for size in [loon::TerminalSize { 80, 24 }, loon::TerminalSize { 40, 10 }, loon::TerminalSize { 200, 60 }] {
        orpheo::update(model, orpheo::Msg.Terminal { loon_terminal::Event.Resize { size } });
        assert(loon::begin(frame, size.width, size.height));
        orpheo::paint(model, frame);
        loon::snapshot(frame, text);
        assert(find(text[..], "a.strudel") >= 0 && find(text[..], "newest") >= 0 && find(text[..], "C-q quit") >= 0);
    }
    assert(loon::begin(frame, 30, 8));
    orpheo::paint(model, frame);
    loon::snapshot(frame, text);
    assert(find(text[..], "needs at least") >= 0);
}

fn main() {
    starts_and_opens();
    edits_evaluate_and_save();
    unsaved_changes();
    new_file_and_tempo();
    log_and_view();
    print("reducer: ok");
}
