// The reducer and the effect host, driven headlessly: whole journeys without a terminal.
import orpheo from "..";
import loon from "nicodes/loon@v0.5.0";
import .support;
import os;
import std;

let FIRST = "s(\"bd sd\")\n\nnote(\"c e g\")\n.slow(2)\n";
let PATTERNS = "setcps(0.5)\n\n$: s(\"bd sd\")\n\nbass: note(\"c2 e2 g2\")\n  .lpf(sine.range(200, 900))\n\n$: s(\"hh*4\")\n";

fn begin(directory: const u8[:], model: orpheo::Model&, host: orpheo::Host&) {
    orpheo::start(model, directory, orpheo::null_caps());
    orpheo::settle(model, host);
}

// Opens the file at tile `index` from the Workspace level.
fn open_tile(model: orpheo::Model&, host: orpheo::Host&, index: i64) {
    model.selected = index;
    check::press(model, host, check::enter());
}

fn starts_and_opens() {
    let directory = check::scratch("reducer-open");
    check::write(directory, "a.strudel", FIRST);
    check::write(directory, "b.tidal", "d1 $ s \"bd\"\n");
    check::write(directory, ".hidden", "x");
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    orpheo::start(model, directory[..], orpheo::null_caps());
    // start only asks; nothing has happened yet, and no engine starts before a file is opened.
    assert(model.effects.len == 1 && model.files.len == 0);
    orpheo::settle(model, host);
    assert(model.files.len == 2 && model.files[0].name == "a.strudel" && model.files[1].name == "b.tidal");
    assert(model.sessions.len == 0 && host.engines.len == 0 && !orpheo::has_open_file(model));
    assert(model.level == orpheo::Level.Workspace && model.focus == orpheo::PanelKind.FileTiles);

    // Typing does nothing at the Workspace level; evaluating says why.
    check::press(model, host, check::char('x'));
    assert(check::text(model)[..].len == 0);
    check::press(model, host, check::ctrl('j'));
    assert(check::log_has(model, "open a file"));

    // Tab moves the focus through the panels shown, and back.
    check::press(model, host, check::tab());
    assert(model.focus != orpheo::PanelKind.FileTiles);
    check::press(model, host, check::key(loon_terminal::KeyCode.Tab, 0, false, false, true));
    assert(model.focus == orpheo::PanelKind.FileTiles);

    // Down, Up and Enter on the tiles open the first file at the File level, with its engine.
    check::press(model, host, check::down());
    assert(model.selected == 1);
    check::press(model, host, check::down());
    assert(model.selected == 1);
    check::press(model, host, check::up());
    check::press(model, host, check::enter());
    assert(model.sessions.len == 1 && model.current == 0 && orpheo::open_name(model) == "a.strudel");
    assert(model.level == orpheo::Level.File && model.focus == orpheo::PanelKind.Editor);
    assert(check::text(model)[..] == FIRST && !model.sessions[0].dirty);
    assert(model.sessions[0].status == orpheo::EngineStatus.Running && starts_with(model.sessions[0].version[..], "null"));
    assert(host.engines.len == 1);
}

fn edits_evaluate_and_save() {
    let directory = check::scratch("reducer-edit");
    check::write(directory, "a.strudel", FIRST);
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    begin(directory[..], model, host);
    open_tile(model, host, 0);

    check::type_text(model, host, "x");
    assert(model.sessions[0].dirty);
    // Deleting the edit again leaves nothing unsaved.
    check::press(model, host, check::key(loon_terminal::KeyCode.Backspace));
    assert(!model.sessions[0].dirty);
    check::type_text(model, host, "x");

    // Ctrl+Enter sends the engine's unit (the null engine's is a block) as an effect; nothing runs until settle.
    orpheo::update(model, orpheo::Msg.Terminal { check::key(loon_terminal::KeyCode.Enter, 0, true) });
    assert(model.effects.len == 1);
    match model.effects[0] {
        Engine e => {
            assert(e.session == 0 && e.request == orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Block, 1, 1 });
            assert(model.effect_text[e.at..e.at + e.len] == "xs(\"bd sd\")");
        },
        _ => { assert(false); },
    }
    orpheo::settle(model, host);
    assert(model.effects.len == 0 && check::log_has(model, "eval #1 block lines 1-1"));

    // On a blank line there is no block.
    check::press(model, host, check::down());
    check::press(model, host, check::key(loon_terminal::KeyCode.Enter, 0, true));
    assert(check::log_has(model, "nothing to evaluate"));

    // F5 always sends the whole document.
    check::press(model, host, check::function(5));
    assert(check::log_has(model, "eval #2 document lines 1-4"));

    // An engine whose unit is the document gets the whole document from Ctrl+Enter too.
    model.sessions[0].caps.unit = orpheo::EvalUnit.Document;
    check::press(model, host, check::key(loon_terminal::KeyCode.Enter, 0, true));
    assert(check::log_has(model, "eval #3 document lines 1-4"));
    model.sessions[0].caps.unit = orpheo::EvalUnit.Block;

    orpheo::update(model, orpheo::Msg.Terminal { check::ctrl('.') });
    assert(model.effects.len == 1 && model.effects[0] == orpheo::Effect.Engine { 0, orpheo::EngineRequest.Hush, 0, 0 });
    orpheo::settle(model, host);

    // An evaluation error is mapped to its file's line.
    orpheo::update(model, orpheo::Msg.Engine { 0, orpheo::EngineEvent.EvalError { 3, 3 } }, "unknown function");
    assert(check::log_has(model, "a.strudel:3: unknown function") && model.sessions[0].error_line == 3);

    check::press(model, host, check::ctrl('s'));
    assert(!model.sessions[0].dirty && check::log_has(model, "saved a.strudel"));
    assert(check::read(directory, "a.strudel")[..] == str("x", FIRST)[..]);
}

// Several files open at once, each with its own text, caret, engine and state.
fn several_sessions() {
    let directory = check::scratch("reducer-sessions");
    check::write(directory, "a.strudel", FIRST);
    check::write(directory, "b.strudel", "b\n");
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    begin(directory[..], model, host);
    open_tile(model, host, 0);
    check::type_text(model, host, "12");
    check::press(model, host, check::function(5));

    // Escape leaves the editor, Escape again goes back to the files; a is still open and still has its edit.
    check::press(model, host, check::escape());
    assert(model.level == orpheo::Level.File && model.focus != orpheo::PanelKind.Editor);
    check::press(model, host, check::escape());
    assert(model.level == orpheo::Level.Workspace && model.selected == 0 && model.focus == orpheo::PanelKind.FileTiles);
    check::press(model, host, check::down());
    check::press(model, host, check::enter());
    assert(model.sessions.len == 2 && model.current == 1 && check::text(model)[..] == "b\n");
    assert(host.engines.len == 2 && model.sessions[1].status == orpheo::EngineStatus.Running);
    // Both engines run; a's was evaluated, b's not.
    assert(model.sessions[0].dirty && !model.sessions[1].dirty);
    assert(check::session_text(model, 0)[..] == str("12", FIRST)[..]);
    check::type_text(model, host, "3");

    // Back to a: its text and caret come back, and opening it again does not start a second engine.
    model.level = orpheo::Level.Workspace;
    model.focus = orpheo::PanelKind.FileTiles;
    open_tile(model, host, 0);
    assert(model.sessions.len == 2 && model.current == 0 && check::text(model)[..] == str("12", FIRST)[..]);
    assert(check::caret(model) == 2 && check::session_text(model, 1)[..] == "3b\n");
    // Each session's log lines are its own.
    var a_lines = 0;
    var b_lines = 0;
    for entry in model.log { if entry.session == 0 { a_lines += 1; } else if entry.session == 1 { b_lines += 1; } }
    assert(a_lines > 0 && b_lines > 0);
    // Stopping one engine leaves the other.
    check::press(model, host, check::function(2));
    assert(model.sessions[0].status == orpheo::EngineStatus.Stopped && model.sessions[1].status == orpheo::EngineStatus.Running);

    // Quit asks about both; Escape cancels, y saves both and quits.
    check::press(model, host, check::ctrl('q'));
    assert(model.dialog == orpheo::Dialog.Unsaved && !model.quit);
    let shown1 = check::screen(model, 120, 30);
    assert(check::has(shown1[..], "a.strudel, b.strudel"));
    check::press(model, host, check::escape());
    assert(model.dialog == orpheo::Dialog.None && !model.quit);
    check::press(model, host, loon_terminal::Event.Interrupt { loon_terminal::Interruption.Interrupt });
    assert(model.dialog == orpheo::Dialog.Unsaved);
    check::press(model, host, check::char('y'));
    assert(model.quit && check::read(directory, "a.strudel")[..] == str("12", FIRST)[..]);
    assert(check::read(directory, "b.strudel")[..] == "3b\n");

    // A hang-up cannot wait for an answer.
    model.quit = false;
    check::type_text(model, host, "z");
    check::press(model, host, loon_terminal::Event.Interrupt { loon_terminal::Interruption.Hangup });
    assert(model.quit);
    // n discards.
    model.quit = false;
    check::press(model, host, check::ctrl('q'));
    check::press(model, host, check::char('n'));
    assert(model.quit && check::read(directory, "a.strudel")[..] == str("12", FIRST)[..]);
}

// Workspace, File and Pattern levels: Enter zooms in, Escape out, the focused pattern follows.
fn levels() {
    let directory = check::scratch("reducer-levels");
    check::write(directory, "a.strudel", PATTERNS);
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    begin(directory[..], model, host);
    open_tile(model, host, 0);
    let s = model.sessions[0];
    assert(s.patterns.len == 3 && s.patterns[0].display[..] == "$1" && s.patterns[1].display[..] == "bass");
    assert(s.patterns[2].display[..] == "$3" && s.focus_pattern == s.patterns[0].id);
    // Enter in the editor is a line break, not a zoom.
    check::press(model, host, check::enter());
    assert(model.level == orpheo::Level.File && check::text(model)[..][0] == '\n');
    check::press(model, host, check::key(loon_terminal::KeyCode.Backspace));
    // The caret moving into a pattern focuses it.
    for i in 5 { check::press(model, host, check::down()); }
    assert(orpheo::focused_pattern(model) == 1);

    // Leave the editor, then Enter zooms into the focused pattern; the focus goes to a panel beside the code.
    check::press(model, host, check::escape());
    check::press(model, host, check::enter());
    assert(model.level == orpheo::Level.Pattern && model.focus != orpheo::PanelKind.Editor);
    // Right and Left step through the patterns, with the caret.
    check::press(model, host, check::right());
    assert(orpheo::focused_pattern(model) == 2);
    assert(orpheo::line_number(check::text(model)[..], check::caret(model)) == 8);
    check::press(model, host, check::right());
    assert(orpheo::focused_pattern(model) == 2);
    check::press(model, host, check::left());
    check::press(model, host, check::left());
    assert(orpheo::focused_pattern(model) == 0);
    // Enter at the Pattern level edits the pattern; Escape leaves the editor, Escape zooms out.
    check::press(model, host, check::enter());
    assert(model.level == orpheo::Level.Pattern && model.focus == orpheo::PanelKind.Editor);
    check::press(model, host, check::escape());
    assert(model.level == orpheo::Level.Pattern && model.focus != orpheo::PanelKind.Editor);
    check::press(model, host, check::escape());
    assert(model.level == orpheo::Level.File);
    check::press(model, host, check::escape());
    assert(model.level == orpheo::Level.Workspace);
    check::press(model, host, check::escape());
    assert(model.level == orpheo::Level.Workspace && !model.quit);

    // A file without patterns has nothing to zoom into.
    check::write(directory, "plain.strudel", "note(\"c\")\n");
    model.effects.push(orpheo::Effect.Rescan);
    orpheo::settle(model, host);
    open_tile(model, host, orpheo::file_index(model, "plain.strudel"));
    check::press(model, host, check::escape());
    check::press(model, host, check::enter());
    assert(model.level == orpheo::Level.File && check::log_has(model, "no patterns"));
}

// Mute rewrites the marker in the text and evaluates again; solo changes only what is sent.
fn mute_and_solo() {
    let directory = check::scratch("reducer-mute");
    check::write(directory, "a.strudel", PATTERNS);
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    begin(directory[..], model, host);
    open_tile(model, host, 0);
    check::press(model, host, check::escape());
    check::press(model, host, check::right());
    assert(orpheo::focused_pattern(model) == 1);
    // m mutes bass: the source gets its marker, the file is modified, and the document is evaluated.
    check::press(model, host, check::char('m'));
    assert(find(check::text(model)[..], "\n_bass:") >= 0 && model.sessions[0].dirty);
    assert(model.sessions[0].patterns[1].span.muted && check::log_has(model, "mute bass"));
    assert(check::log_has(model, "eval #1 document"));
    check::press(model, host, check::char('M'));
    assert(check::text(model)[..] == PATTERNS && !model.sessions[0].dirty);
    // Alt+3 mutes the third pattern from inside the editor too.
    model.focus = orpheo::PanelKind.Editor;
    check::press(model, host, check::alt('3'));
    assert(find(check::text(model)[..], "\n_$: s(\"hh*4\")") >= 0);
    check::press(model, host, check::alt('3'));
    assert(check::text(model)[..] == PATTERNS);
    check::press(model, host, check::escape());

    // s solos bass: the text stays, what is sent mutes the others.
    orpheo::update(model, orpheo::Msg.Terminal { check::char('s') });
    var sent: u8[>..] = [];
    for e in model.effects {
        match e { Engine x => { sent.append(model.effect_text[x.at..x.at + x.len]); }, _ => {} }
    }
    orpheo::settle(model, host);
    assert(check::text(model)[..] == PATTERNS && model.sessions[0].patterns[1].soloed);
    assert(find(sent[..], "_$: s(\"bd sd\")") >= 0 && find(sent[..], "\nbass:") >= 0 && find(sent[..], "_$: s(\"hh*4\")") >= 0);
    // Solo stays with the pattern through edits, and applies to later evaluations.
    model.focus = orpheo::PanelKind.Editor;
    check::type_text(model, host, "// x\n");
    assert(model.sessions[0].patterns[1].soloed);
    orpheo::update(model, orpheo::Msg.Terminal { check::function(5) });
    var later: u8[>..] = [];
    for e in model.effects { match e { Engine x => { later.append(model.effect_text[x.at..x.at + x.len]); }, _ => {} } }
    orpheo::settle(model, host);
    assert(find(later[..], "_$: s(\"bd sd\")") >= 0);
    // Alt+S unsolos; evaluation sends the text as it is.
    check::press(model, host, check::alt('s'));
    assert(!model.sessions[0].patterns[1].soloed && check::log_has(model, "unsolo bass"));
}

// Telemetry: the tick pulls frames for visible sessions, traits follow the events, and the screen only animates
// while something visible plays.
fn telemetry_and_traits() {
    let directory = check::scratch("reducer-telemetry");
    check::write(directory, "a.strudel", PATTERNS);
    check::write(directory, "b.strudel", "$: s(\"bd\")\n");
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    begin(directory[..], model, host);
    open_tile(model, host, 0);
    var now: i64 = 1000000000;
    orpheo::tick(model, host, now);
    assert(model.sessions[0].frames == 1 && !orpheo::animating(model));
    check::press(model, host, check::function(5));
    for i in 40 {
        now += 33000000;
        orpheo::tick(model, host, now);
    }
    assert(orpheo::animating(model) && model.sessions[0].frame.running);
    let bass = model.sessions[0].patterns[1];
    let set = orpheo::trait_set(bass.traits, model.sessions[0].trait_clock);
    assert(set.events && set.pitched && !set.named && set.varying[orpheo::param_index(orpheo::Param.Lpf)]);
    let drums = orpheo::trait_set(model.sessions[0].patterns[0].traits, model.sessions[0].trait_clock);
    assert(drums.named && !drums.pitched && !orpheo::any_varying(drums));
    // At the Pattern level of bass the panels follow its traits.
    check::press(model, host, check::escape());
    check::press(model, host, check::right());
    check::press(model, host, check::enter());
    let mask = orpheo::view_panels(model);
    assert((mask & orpheo::panel_bit(orpheo::PanelKind.PianoRoll)) != 0);
    assert((mask & orpheo::panel_bit(orpheo::PanelKind.StepGrid)) == 0);
    assert((mask & orpheo::panel_bit(orpheo::PanelKind.ParameterCurve)) != 0);
    var placement = orpheo::Placement { .. };
    orpheo::update(model, orpheo::Msg.Terminal { loon_terminal::Event.Resize { loon::TerminalSize { 160, 45 } } });
    assert(orpheo::solve_view(model, placement) && orpheo::placed_index(placement, orpheo::PanelKind.PianoRoll) >= 0);
    // Hiding a panel for this pattern takes it out; U brings it back; a pin forces the step grid in.
    model.focus = orpheo::PanelKind.PianoRoll;
    check::press(model, host, check::char('h'));
    assert((orpheo::view_panels(model) & orpheo::panel_bit(orpheo::PanelKind.PianoRoll)) == 0);
    assert(model.sessions[0].overrides.len == 1 && model.focus != orpheo::PanelKind.PianoRoll);
    check::press(model, host, check::char('u'));
    assert((orpheo::view_panels(model) & orpheo::panel_bit(orpheo::PanelKind.PianoRoll)) != 0);
    orpheo::set_override(model, 1, orpheo::PanelKind.StepGrid, true);
    assert((orpheo::view_panels(model) & orpheo::panel_bit(orpheo::PanelKind.StepGrid)) != 0);
    orpheo::set_override(model, 1, orpheo::PanelKind.StepGrid, true, true);
    assert(model.sessions[0].overrides.len == 0);
    // Muting bass: the traits hold for a while, then lapse, so the panels do not flicker.
    check::press(model, host, check::char('m'));
    for i in 20 { now += 33000000; orpheo::tick(model, host, now); }
    assert(orpheo::focused_traits(model).pitched);
    for i in 600 { now += 33000000; orpheo::tick(model, host, now); }
    assert(!orpheo::focused_traits(model).pitched);
    // Hush: the frame says silent, so the loop stops animating.
    check::press(model, host, check::ctrl('.'));
    orpheo::tick(model, host, now + 33000000);
    assert(!orpheo::animating(model));
    // A session that is not visible is not pulled.
    check::press(model, host, check::function(5));
    orpheo::tick(model, host, now + 66000000);
    assert(orpheo::animating(model));
    check::press(model, host, check::escape());
    check::press(model, host, check::escape());
    open_tile(model, host, 1);
    let frames = model.sessions[0].frames;
    orpheo::tick(model, host, now + 99000000);
    assert(model.sessions[0].frames == frames && !orpheo::animating(model));
    // At the Workspace level every open session is pulled.
    check::press(model, host, check::escape());
    check::press(model, host, check::escape());
    orpheo::tick(model, host, now + 132000000);
    assert(model.sessions[0].frames == frames + 1 && orpheo::animating(model));
}

fn layouts_and_focus() {
    let directory = check::scratch("reducer-layouts");
    check::write(directory, "a.strudel", PATTERNS);
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    begin(directory[..], model, host);
    let shown2 = check::screen(model, 160, 45);
    assert(check::has(shown2[..], "Files") && check::has(shown2[..], "Cycle") && check::has(shown2[..], "Engine"));
    // F3 cycles the Workspace layouts: mission control, then plain, then back.
    check::press(model, host, check::function(3));
    let shown3 = check::screen(model, 160, 45);
    assert(model.layouts[0] == 1 && !check::has(shown3[..], "Cycle") && check::has(shown3[..], "layout: Plain"));
    check::press(model, host, check::function(3));
    assert(model.layouts[0] == 0);
    open_tile(model, host, 0);
    let shown4 = check::screen(model, 160, 45);
    assert(check::has(shown4[..], "Code: a.strudel") && check::has(shown4[..], "Piano roll") && check::has(shown4[..], "Patterns"));
    // Deck, stage, plain, each remembered per level.
    check::press(model, host, check::function(3));
    let shown5 = check::screen(model, 160, 45);
    assert(model.layouts[1] == 1 && check::has(shown5[..], "Spectrogram") && check::has(shown5[..], "Stereo"));
    check::press(model, host, check::function(3));
    let shown6 = check::screen(model, 160, 45);
    assert(model.layouts[1] == 2 && !check::has(shown6[..], "Piano roll") && check::has(shown6[..], "Log"));
    check::press(model, host, check::function(3));
    assert(model.layouts[1] == 0 && model.layouts[0] == 0);
    // Tab visits every shown panel once and comes back; the focused one is bracketed. In the editor Tab indents, so
    // Esc leaves it first.
    check::press(model, host, check::escape());
    assert(model.focus != orpheo::PanelKind.Editor);
    var placement = orpheo::Placement { .. };
    assert(orpheo::solve_view(model, placement));
    let start = model.focus;
    // Tab reaches the editor within one round, where it then indents.
    var reached = false;
    for i in placement.leaves.len {
        check::press(model, host, check::tab());
        if model.focus == orpheo::PanelKind.Editor { reached = true; break; }
        assert(model.focus != start);
    }
    assert(reached);
    check::press(model, host, check::escape());
    let shown7 = check::screen(model, 160, 45);
    assert(check::has(shown7[..], str("[", orpheo::panel_info(model.focus).title)[..]));
    // A panel that no longer fits after a resize gives up the focus.
    model.focus = orpheo::PanelKind.Scope;
    let shown8 = check::screen(model, 40, 10);
    assert(model.focus != orpheo::PanelKind.Scope);
}

fn new_file_and_tempo() {
    let directory = check::scratch("reducer-new");
    check::write(directory, "a.strudel", FIRST);
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    begin(directory[..], model, host);
    open_tile(model, host, 0);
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
    // The new file opens as a session of its own; a keeps its unsaved change.
    check::press(model, host, check::enter());
    assert(model.dialog == orpheo::Dialog.None && model.files.len == 2 && orpheo::open_name(model) == "c.strudel");
    assert(check::text(model)[..].len == 0 && file_exists(str(directory, "/c.strudel")));
    assert(model.sessions.len == 2 && model.sessions[0].dirty && check::session_text(model, 0)[..] == str("q", FIRST)[..]);

    check::press(model, host, check::ctrl('t'));
    assert(model.dialog == orpheo::Dialog.Tempo);
    check::type_text(model, host, "fast");
    check::press(model, host, check::enter());
    assert(model.dialog == orpheo::Dialog.Tempo && check::log_has(model, "positive number"));
    check::press(model, host, check::escape());
    check::press(model, host, check::ctrl('t'));
    check::type_text(model, host, "128");
    check::press(model, host, check::enter());
    assert(model.dialog == orpheo::Dialog.None && model.sessions[1].tempo == 128.0 && model.sessions[0].tempo == 120.0);

    // An engine that cannot set a tempo is not asked.
    model.sessions[1].caps.tempo = false;
    check::press(model, host, check::ctrl('t'));
    assert(model.dialog == orpheo::Dialog.None && check::log_has(model, "cannot set a tempo"));

    check::press(model, host, check::function(2));
    assert(model.sessions[1].status == orpheo::EngineStatus.Stopped);
    check::press(model, host, check::function(2));
    assert(model.sessions[1].status == orpheo::EngineStatus.Running);
}

fn log_and_view() {
    let directory = check::scratch("reducer-view");
    check::write(directory, "a.strudel", PATTERNS);
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    begin(directory[..], model, host);
    open_tile(model, host, 0);
    for i in 1200 { orpheo::log_add(model, orpheo::LogLevel.Info, str("line ", i)); }
    assert(model.log.len == orpheo::MAX_LOG);
    // A long line is kept far past the old 256 bytes.
    var long: u8[>..] = [];
    for i in 100 { long.append("0123456789"); }
    orpheo::log_add(model, orpheo::LogLevel.Info, long[..], 0);
    assert(orpheo::log_line(model, model.log[model.log.len - 1]) == long[..]);
    model.focus = orpheo::PanelKind.Log;
    model.level = orpheo::Level.File;
    check::press(model, host, check::up());
    check::press(model, host, check::up());
    assert(model.log_scroll == 2);
    // A new line keeps the view where it was.
    orpheo::log_add(model, orpheo::LogLevel.Info, "newest");
    assert(model.log_scroll == 3);
    check::press(model, host, check::key(loon_terminal::KeyCode.End));
    assert(model.log_scroll == 0);

    check::press(model, host, check::function(5));
    var now: i64 = 0;
    for i in 10 { now += 33000000; orpheo::tick(model, host, now); }
    for size in [loon::TerminalSize { 160, 45 }, loon::TerminalSize { 80, 24 }, loon::TerminalSize { 40, 10 },
                 loon::TerminalSize { 200, 60 }] {
        for level in [orpheo::Level.Workspace, orpheo::Level.File, orpheo::Level.Pattern] {
            model.level = level;
            for layout in 3 {
                model.layouts[0] = layout % orpheo::level_layout_count(orpheo::Level.Workspace);
                model.layouts[1] = layout % orpheo::level_layout_count(orpheo::Level.File);
                model.layouts[2] = layout % orpheo::level_layout_count(orpheo::Level.Pattern);
                let text = check::screen(model, size.width, size.height);
                // The most important hint always shows, whole.
                assert(check::has(text[..], "ORPHEO")
                       && check::has(text[..], if level == orpheo::Level.Workspace { "Enter open" } else { "C-Enter eval" }));
                if level != orpheo::Level.Workspace { assert(check::has(text[..], "a.strudel")); }
            }
        }
    }
    let tiny = check::screen(model, 30, 8);
    assert(check::has(tiny[..], "needs at least"));
}

fn main() {
    starts_and_opens();
    edits_evaluate_and_save();
    several_sessions();
    levels();
    mute_and_solo();
    telemetry_and_traits();
    layouts_and_focus();
    new_file_and_tempo();
    log_and_view();
    print("reducer: ok");
}
