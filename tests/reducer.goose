// The reducer and the effect host, driven headlessly: whole journeys without a terminal.
import orpheo from "..";
import loon from "nicodes/loon@v0.7.1";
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
    check::write(directory, "b.js", "s(\"hh\")\n");
    // Not patterns by default: other extensions, and none.
    check::write(directory, "c.tidal", "d1 $ s \"bd\"\n");
    check::write(directory, "notes.txt", "n");
    check::write(directory, "README", "r");
    check::write(directory, ".hidden", "x");
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    orpheo::start(model, directory[..], orpheo::null_caps());
    // start only asks; nothing has happened yet, and no engine starts before a file is opened.
    assert(model.effects.len == 2 && model.files.len == 0);
    orpheo::settle(model, host);
    assert(model.files.len == 2 && model.files[0].name == "a.strudel" && model.files[1].name == "b.js");
    assert(model.sessions.len == 0 && host.engines.len == 0 && !orpheo::has_open_file(model));
    assert(model.level == orpheo::Level.Workspace && model.focus == orpheo::PanelKind.FileTiles);

    // Typing does nothing at the Workspace level; evaluating says why.
    check::press(model, host, check::char('x'));
    assert(check::text(model)[..].len == 0);
    check::press(model, host, check::ctrl('j'));
    assert(check::log_has(model, "open a file"));

    // Before a file is open the Workspace level is the launcher: the file list alone, so Tab has nowhere to go.
    check::press(model, host, check::tab());
    assert(model.focus == orpheo::PanelKind.FileTiles);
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

    // At 80 columns the bottom line keeps to a few hints in plain words, the last always help; F1 opens the help list
    // (every action and its key), typing filters it, Esc closes it, and Enter runs the chosen action.
    fn bottom() -> u8[>..] {
        let screen = check::screen(model, 80, 24);
        var at = screen.len - 1;
        while at > 0 && screen[at - 1] != '\n' { at -= 1; }
        var out: u8[>..] = [];
        out.append(screen[at..]);
        return out;
    }
    let first = bottom();
    assert(check::has(first[..], "Ctrl+Enter play") && check::has(first[..], "F1 help"));
    check::press(model, host, check::function(1));
    assert(model.dialog == orpheo::Dialog.Help);
    let listed = check::screen(model, 80, 40);
    assert(check::has(listed[..], "Ctrl+Q") && check::has(listed[..], "F6") && check::has(listed[..], "F4"));
    for c in "quit" { check::press(model, host, check::char(c)); }
    let filtered = check::screen(model, 80, 24);
    assert(check::has(filtered[..], "Ctrl+Q") && !check::has(filtered[..], "F6"));
    check::press(model, host, check::escape());
    assert(model.dialog == orpheo::Dialog.None && model.level == orpheo::Level.File);
    // Outside the code, ? opens it too; Enter runs the chosen action (here: save the file).
    check::press(model, host, check::escape());
    assert(check::has(bottom()[..], "F1 help"));
    check::press(model, host, check::char('?'));
    assert(model.dialog == orpheo::Dialog.Help);
    for c in "save the" { check::press(model, host, check::char(c)); }
    check::press(model, host, check::enter());
    assert(model.dialog == orpheo::Dialog.None);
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

    // Leave the editor, then Enter zooms into the focused pattern; its code has the keys, and Esc leaves it for the
    // panels beside it.
    check::press(model, host, check::escape());
    check::press(model, host, check::enter());
    assert(model.level == orpheo::Level.Pattern && model.focus == orpheo::PanelKind.Editor && orpheo::editing(model));
    check::press(model, host, check::escape());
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
    // Before a file is open the Workspace level is the launcher: the list, the selected file and what Enter does.
    let shown1 = check::screen(model, 160, 45);
    assert(check::has(shown1[..], "› a.strudel") && check::has(shown1[..], "Enter opens it") && !check::has(shown1[..], "CYCLE"));
    open_tile(model, host, 0);
    check::press(model, host, check::escape());
    check::press(model, host, check::escape());
    assert(model.level == orpheo::Level.Workspace);
    let shown2 = check::screen(model, 160, 45);
    assert(check::has(shown2[..], "FILES") && check::has(shown2[..], "CYCLE") && check::has(shown2[..], "ENGINE"));
    // F3 cycles the Workspace layouts: mission control, then plain, then back.
    check::press(model, host, check::function(3));
    let shown3 = check::screen(model, 160, 45);
    assert(model.layouts[0] == 1 && !check::has(shown3[..], "CYCLE"));
    check::press(model, host, check::function(3));
    assert(model.layouts[0] == 0);
    open_tile(model, host, 0);
    // Stage (the code, the clock across the top, the spectrogram beside the code), deck, plain, each remembered per
    // level.
    // Before anything plays the charts are one quiet column: no labels, one cue in its middle.
    let quiet = check::screen(model, 160, 45);
    assert(!check::has(quiet[..], "SPECTROGRAM") && !check::has(quiet[..], "WAVEFORM") && check::has(quiet[..], "Click ▶ Play, or press"));
    check::press(model, host, check::function(5));
    let shown4 = check::screen(model, 160, 45);
    assert(!check::has(shown4[..], "Click ▶ Play, or press") && check::has(shown4[..], "SPECTROGRAM") && check::has(shown4[..], "WAVEFORM") && !check::has(shown4[..], "STEREO") && !check::has(shown4[..], "PIANO ROLL"));
    check::press(model, host, check::function(3));
    let shown5 = check::screen(model, 160, 45);
    assert(model.layouts[1] == 1 && check::has(shown5[..], "PIANO ROLL") && check::has(shown5[..], "PATTERNS"));
    check::press(model, host, check::function(3));
    let shown6 = check::screen(model, 160, 45);
    assert(model.layouts[1] == 2 && !check::has(shown6[..], "PIANO ROLL") && check::has(shown6[..], "LOG"));
    check::press(model, host, check::function(3));
    assert(model.layouts[1] == 0 && model.layouts[0] == 0);
    // Tab visits every shown panel once and comes back; the focused one's label is lit and marked. In the editor Tab indents, so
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
    var label: u8[>..] = [];
    for c in orpheo::panel_info(model.focus).title { label.push(if c >= 'a' && c <= 'z' { c - 32 } else { c }); }
    assert(check::has(shown7[..], str(label[..], " ◂")[..]));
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
    check::type_text(model, host, "c");
    // A name without an extension gets the workspace's default one. The new file opens as a session of its own; a keeps its unsaved change.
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
                // The most important hint always shows, whole: opening, playing in the code, editing at the controls.
                let first = if level == orpheo::Level.Workspace { "Enter open" } else if orpheo::editing(model) { "Ctrl+Enter play" }
                            else { "E edit code" };
                assert(check::has(text[..], "Workspace") && check::has(text[..], first));
                if level != orpheo::Level.Workspace { assert(check::has(text[..], "a.strudel")); }
            }
        }
    }
    // Playing at the File level: every pattern strip lane shows its blocks as glyphs (not only as a background
    // colour), and the tempo from setcps(0.5) reads 120 bpm.
    model.level = orpheo::Level.File;
    model.layouts[1] = 1;
    let deck = check::screen(model, 160, 45);
    var lanes = 0;
    each_split(deck[..], '\n') {
        let at = find(it, "PATTERNS");
        let right = if at >= 0 { "" } else { it };
        for name in ["$1 ", "bass ", "$3 "] {
            let lane = find(right, name);
            if lane >= 0 && find(right[lane..], "█") >= 0 { lanes += 1; }
        }
    };
    assert(lanes >= 3);
    assert(check::has(deck[..], "120 bpm") && !check::has(deck[..], "120.0"));
    // The top line (see `detail_top_line`): where you are at the left, the controls and what the sound is doing at the
    // right, never the engine's name. At 60, 80, 100 and 120 columns, on every level, outside and in the layout mode;
    // the longer words where there is room.
    for level in [orpheo::Level.Workspace, orpheo::Level.File, orpheo::Level.Pattern] {
        model.level = level;
        for arranging in [false, true] {
            if arranging { check::press(model, host, check::function(4)); }
            assert(model.arranging == arranging);
            for width in [60, 80, 100, 120] {
                let screen = check::screen(model, width as i32, 30);
                let top = screen[..find(screen[..], "\n")];
                assert(check::has(top, "Workspace") && check::has(top, "playing") && check::has(top, "ARRANG") == arranging);
                assert(!check::has(top, "layout:") && !check::has(top, "engine") && !check::has(top, "null"));
                if level != orpheo::Level.Workspace { assert(check::has(top, "a.strudel")); }
                assert(check::has(top, "Menu"));
                if level != orpheo::Level.Workspace && width >= 80 && !arranging { assert(check::has(top, "▶ ")); }
                if width >= 100 {
                    if arranging { assert(check::has(top, str("ARRANGING ", orpheo::view_layout(model).name[..])[..])); }
                    if level == orpheo::Level.Workspace { assert(check::has(top, "● 1 playing")); }
                    else { assert(check::has(top, "playing · 120 bpm")); }
                    if level == orpheo::Level.Pattern && !arranging { assert(check::has(top, "pattern ") && check::has(top, " of 3")); }
                }
            }
            if arranging { check::press(model, host, check::escape()); }
        }
    }
    // The word Menu takes two cells more than the glyph did: 48 columns keep the state beside it.
    let narrower = check::screen(model, 48, 24);
    assert(check::has(narrower[..], "playing") && !check::has(narrower[..], "null"));
    let tiny = check::screen(model, 30, 8);
    assert(check::has(tiny[..], "needs at least"));
}

// The code editor: exact bytes, real editing keys, mute with the caret kept, flash, error mark, the Pattern-level
// range, colours and the editor pool.
fn code_editor() {
    let directory = check::scratch("reducer-code");
    // CRLF, a tab and no final line break: saved back byte for byte after an edit and its undo.
    let crlf = "$: s(\"bd\")\r\n\tbass: note(\"c\")\r\n// end";
    check::write(directory, "a.strudel", crlf);
    check::write(directory, "b.strudel", PATTERNS);
    check::write(directory, "c.strudel", FIRST);
    var code = orpheo::CodeBuffer { .. };
    var spare = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    model.editors.push(&spare);
    begin(directory[..], model, host);
    open_tile(model, host, 0);
    assert(check::text(model)[..] == crlf && !model.sessions[0].dirty);
    assert(model.sessions[0].patterns.len == 2 && model.sessions[0].patterns[1].display[..] == "bass");
    check::press(model, host, check::char('x'));
    assert(model.sessions[0].dirty && check::text(model)[..] == str("x", crlf)[..]);
    check::press(model, host, check::ctrl('z'));
    assert(!model.sessions[0].dirty && check::text(model)[..] == crlf);
    check::press(model, host, check::ctrl('y'));
    assert(check::text(model)[..] == str("x", crlf)[..]);
    check::press(model, host, check::key(loon_terminal::KeyCode.Backspace));
    // Enter keeps the document's CRLF; save writes exactly the bytes.
    check::press(model, host, check::key(loon_terminal::KeyCode.End, 0, true));
    check::press(model, host, check::enter());
    check::press(model, host, check::ctrl('s'));
    assert(check::read(directory, "a.strudel")[..] == str(crlf, "\r\n")[..] && !model.sessions[0].dirty);

    // Selection with Shift, Tab indents it, Shift+Tab takes it back; Ctrl+/ comments with the dialect's prefix.
    check::press(model, host, check::key(loon_terminal::KeyCode.Home, 0, true));
    check::press(model, host, check::key(loon_terminal::KeyCode.Down, 0, false, false, true));
    assert(loon::code_has_selection(orpheo::current_code(model)));
    check::press(model, host, check::tab());
    assert(starts_with(check::text(model)[..], "    $: s("));
    check::press(model, host, check::key(loon_terminal::KeyCode.Tab, 0, false, false, true));
    assert(starts_with(check::text(model)[..], "$: s("));
    check::press(model, host, check::ctrl('/'));
    assert(starts_with(check::text(model)[..], "// $: s("));
    check::press(model, host, check::ctrl('/'));
    assert(starts_with(check::text(model)[..], "$: s("));
    // Esc clears the selection first, then leaves the editor.
    check::press(model, host, check::escape());
    assert(!loon::code_has_selection(orpheo::current_code(model)) && model.focus == orpheo::PanelKind.Editor);
    // A bracketed paste goes in as text; Ctrl+C with a selection copies instead of asking to quit.
    orpheo::update(model, orpheo::Msg.Terminal { loon_terminal::Event.Paste }, "a\tb");
    assert(find(check::text(model)[..], "a\tb") >= 0);
    loon::code_select(orpheo::current_code(model), loon::CodePosition { 0, 0 }, loon::CodePosition { 0, 2 });
    orpheo::update(model, orpheo::Msg.Terminal { loon_terminal::Event.Interrupt { loon_terminal::Interruption.Interrupt } });
    assert(model.copied && orpheo::copied_text(model) == "$:" && model.dialog == orpheo::Dialog.None);
    model.copied = false;
    orpheo::report_copy(model, 2, false);
    assert(check::log_has(model, "Ctrl+V pastes"));
    // Ctrl+F finds; Enter goes to the next match; Esc closes the prompt.
    check::press(model, host, check::ctrl('f'));
    assert(model.dialog == orpheo::Dialog.Find);
    check::type_text(model, host, "note");
    let found = orpheo::current_code(model);
    assert(loon::code_has_selection(found) && found.caret.line == 1);
    check::press(model, host, check::escape());
    assert(model.dialog == orpheo::Dialog.None);

    // Evaluating flashes the lines sent; an engine error marks its line and keeps the message.
    check::press(model, host, check::key(loon_terminal::KeyCode.Home, 0, true));
    model.now = 1000;
    check::press(model, host, check::ctrl('j'));
    var flashes = 0;
    for d in loon::code_decorations(orpheo::current_code(model)) {
        if d.id == orpheo::FLASH_DECORATION { flashes += 1; assert(d.expires == 1000 + orpheo::FLASH_MS * 1000000); }
    }
    assert(flashes == 1 && orpheo::decoration_deadline(model) == 1000 + orpheo::FLASH_MS * 1000000);
    orpheo::update(model, orpheo::Msg.Engine { 0, orpheo::EngineEvent.EvalError { 2, 2 } }, "sound not found");
    assert(orpheo::error_line_now(model, 0) == 2 && model.sessions[0].error_text[..] == "sound not found");
    // The mark moves with the text, and the screen shows it with its message.
    check::press(model, host, check::enter());
    assert(orpheo::error_line_now(model, 0) == 3);
    let shown = check::screen(model, 160, 45);
    assert(check::has(shown[..], "◂ sound not found"));
    // Evaluating again clears it.
    check::press(model, host, check::function(5));
    assert(orpheo::error_line_now(model, 0) == 0);

    // A second file gets the other editor; a third takes the least recently used one, whose text is parked intact
    // and comes back (only its undo history is lost).
    let saved_a = check::text(model);
    check::press(model, host, check::escape());
    check::press(model, host, check::escape());
    open_tile(model, host, 1);
    assert(model.sessions[1].editor >= 0 && model.sessions[0].editor >= 0);
    check::press(model, host, check::escape());
    check::press(model, host, check::escape());
    open_tile(model, host, 2);
    assert(model.sessions[0].editor < 0 && model.sessions[2].editor >= 0 && check::text(model)[..] == FIRST);
    assert(check::session_text(model, 0)[..] == saved_a[..]);
    check::press(model, host, check::escape());
    check::press(model, host, check::escape());
    open_tile(model, host, 0);
    assert(model.sessions[0].editor >= 0 && check::text(model)[..] == saved_a[..] && model.sessions[1].editor < 0);

    // Mute rewrites the marker as an edit with the caret kept on its character; undo takes it back.
    check::press(model, host, check::escape());
    check::press(model, host, check::escape());
    open_tile(model, host, 1);
    // PATTERNS: the bass label is line 5; put the caret on its 'b' + 2.
    loon::code_set_caret(orpheo::current_code(model), loon::CodePosition { 4, 2 });
    check::press(model, host, check::alt('2'));
    assert(find(check::text(model)[..], "\n_bass:") >= 0);
    let caret = orpheo::current_code(model).caret;
    assert(caret.line == 4 && caret.column == 3);
    check::press(model, host, check::ctrl('z'));
    assert(check::text(model)[..] == PATTERNS);

    // Pattern level: the code panel shows only the pattern's lines and the caret stays inside them.
    check::press(model, host, check::escape());
    assert(orpheo::focused_pattern(model) == 1);
    check::press(model, host, check::enter());
    assert(model.level == orpheo::Level.Pattern && model.focus == orpheo::PanelKind.Editor);
    let first, last = orpheo::pattern_view_lines(model);
    assert(first == 5 && last == 7);
    for i in 6 { check::press(model, host, check::up()); }
    assert(orpheo::current_code(model).caret.line == 4);
    for i in 6 { check::press(model, host, check::down()); }
    assert(orpheo::current_code(model).caret.line == 6);
    let pattern_screen = check::screen(model, 160, 45);
    assert(check::has(pattern_screen[..], "bass: note") && !check::has(pattern_screen[..], "hh*4"));
    // Typing there edits the real document.
    check::press(model, host, check::up());
    check::press(model, host, check::key(loon_terminal::KeyCode.End));
    check::type_text(model, host, ".gain(1)");
    assert(find(check::text(model)[..], "900)).gain(1)\n") >= 0);
}

// The token scan behind the colours: strings with mini-notation stay strings, labels, methods, numbers, comments.
fn syntax_tokens() {
    var state = orpheo::ScanState { .. };
    var tokens: orpheo::Token[>..] = [];
    let line = "_$: note(\"<c e>*2\").lpf(800) // hi";
    orpheo::lex_line(orpheo::Dialect.Strudel, state, line, tokens);
    fn kind_at(at: i64) -> orpheo::TokenKind, bool {
        for t in tokens { if at >= t.start && at < t.end { return t.kind, true; } }
        return orpheo::TokenKind.Comment, false;
    }
    var kind, ok = kind_at(0);
    assert(ok && kind == orpheo::TokenKind.Label);
    kind, ok = kind_at(find(line, "<c"));
    assert(ok && kind == orpheo::TokenKind.String);
    kind, ok = kind_at(find(line, "lpf"));
    assert(ok && kind == orpheo::TokenKind.Method);
    kind, ok = kind_at(find(line, "800"));
    assert(ok && kind == orpheo::TokenKind.Number);
    kind, ok = kind_at(find(line, "hi"));
    assert(ok && kind == orpheo::TokenKind.Comment);
    kind, ok = kind_at(find(line, "note"));
    assert(!ok);
    // A backtick string and a block comment carry over to the next line.
    tokens.clear();
    orpheo::lex_line(orpheo::Dialect.Strudel, state, "const x = `a", tokens);
    assert(tokens[0].kind == orpheo::TokenKind.Keyword);
    tokens.clear();
    orpheo::lex_line(orpheo::Dialect.Strudel, state, "b` /* c", tokens);
    assert(tokens[0].kind == orpheo::TokenKind.String && tokens[0].end == 2 && tokens[1].kind == orpheo::TokenKind.Comment);
    tokens.clear();
    orpheo::lex_line(orpheo::Dialect.Strudel, state, "d */ 1", tokens);
    assert(tokens[0].kind == orpheo::TokenKind.Comment && tokens[1].kind == orpheo::TokenKind.Number);
}

// True when the screen at 160 by 45 shows `text`.
fn shows(model: orpheo::Model&, text: const u8[:]) -> bool {
    let screen = check::screen(model, 160, 45);
    return check::shown(screen[..], text);
}

// The sum of a pattern's smoothed bars: what its spectrum panel shows.
fn tap_energy(model: const orpheo::Model&) -> f64 {
    var sum = 0.0;
    for b in model.sessions[0].tap_bars { sum += b.level; }
    return sum;
}

// At the Pattern level the sound panels show the focused pattern's own sound when the engine taps each pattern, and the
// whole mix otherwise, and say which in their titles. Muted and silenced patterns say why they are silent.
fn pattern_sound() {
    let directory = check::scratch("reducer-pattern-sound");
    check::write(directory, "a.strudel", PATTERNS);
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    begin(directory[..], model, host);
    open_tile(model, host, 0);
    check::press(model, host, check::function(5));
    var now: i64 = 1000000000;
    fn play(frames: i64) {
        for i in frames {
            now += 33333333;
            orpheo::tick(model, host, now);
        }
    }
    play(10);
    // The File level's sound panels are the mix, as always.
    model.level = orpheo::Level.File;
    assert(shows(model, "Spectrum") && !shows(model, "Spectrum · pattern") && !shows(model, "Spectrum · whole mix"));
    // Into bass at the Pattern level.
    check::press(model, host, check::escape());
    check::press(model, host, check::right());
    check::press(model, host, check::enter());
    assert(model.level == orpheo::Level.Pattern && orpheo::focused_pattern(model) == 1);
    // The code has the keys; Esc leaves it for the panels, where the arrows step through the patterns.
    check::press(model, host, check::escape());
    play(30);
    let s = model.sessions[0];
    assert(s.tap_found && s.tap.pattern_line == s.patterns[1].eval_line && s.tap.rms > 0.0);
    assert(shows(model, "Spectrum · pattern bass") && shows(model, "Level · pattern bass"));
    // The focus layout keeps three small panels: the scope is not one of them.
    assert(!shows(model, "Scope · pattern bass") && shows(model, "P "));
    let bass = tap_energy(model);
    // Another pattern, other sound: the history starts over and the bars follow the drums.
    check::press(model, host, check::left());
    play(30);
    assert(model.sessions[0].tap.pattern_line == model.sessions[0].patterns[0].eval_line);
    let drums = tap_energy(model);
    assert(abs(drums - bass) > 0.5);
    // Muted: the automatic layout keeps only the code and the clock, and says why and how to unmute.
    check::press(model, host, check::right());
    check::press(model, host, check::char('m'));
    play(5);
    assert(!shows(model, "Spectrum · pattern bass") && shows(model, "This pattern is muted") && shows(model, "M unmutes it"));
    // A pinned panel still shows, and says it has no sound of its own.
    orpheo::set_override(model, orpheo::focused_pattern(model), orpheo::PanelKind.Spectrum, true);
    assert(shows(model, "muted: no sound of its own"));
    orpheo::clear_overrides(model, orpheo::focused_pattern(model));
    check::press(model, host, check::char('m'));
    play(5);
    // Another pattern soloed: this one is silent while it is.
    check::press(model, host, check::left());
    check::press(model, host, check::char('s'));
    check::press(model, host, check::right());
    play(5);
    assert(shows(model, "silent while $1 is soloed"));
    // The soloed pattern itself plays, and shows its own sound.
    check::press(model, host, check::left());
    play(30);
    assert(model.sessions[0].tap_found && shows(model, "Spectrum · pattern $1"));
    check::press(model, host, check::char('s'));
    play(5);
    // An engine that cannot tap patterns: the panels show the whole mix and say so.
    model.sessions[0].caps.telemetry.pattern_audio = false;
    play(2);
    assert(shows(model, "Spectrum · whole mix") && !model.sessions[0].tap_found);
    // A frame as the Strudel engine writes it, with a tap per pattern: the focused pattern's tap is read.
    model.sessions[0].caps = orpheo::strudel_caps();
    var f = model.sessions[0].frame;
    f.taps.clear();
    for p, i in model.sessions[0].patterns {
        var tap = orpheo::PatternTap { pattern_line: p.eval_line as i32, peak: 0.1 * (i + 1), rms: 0.05 * (i + 1), .. };
        for b in orpheo::MAX_BANDS { tap.bands[b] = if b == i * 5 { 0.9 } else { 0.0 }; }
        f.taps.push(tap);
    }
    model.sessions[0].frame = f;
    orpheo::observe_frame(model, 0);
    assert(model.sessions[0].tap_found && model.sessions[0].tap.rms == 0.05 && model.sessions[0].tap.bands[0] == 0.9);
    check::press(model, host, check::right());
    model.sessions[0].frame = f;
    orpheo::observe_frame(model, 0);
    assert(model.sessions[0].tap.rms == 0.1 && model.sessions[0].tap.bands[5] == 0.9);
    assert(shows(model, "Level · pattern bass"));
}

// The files the workspace lists: the default extensions, then the configuration's own, then all.
fn workspace_extensions() {
    let directory = check::scratch("reducer-extensions");
    let home = check::scratch("reducer-extensions-config");
    for name in ["a.strudel", "B.STR", "c.js", "d.mjs", "e.tidal", "notes.txt", "orpheo.toml", "Makefile"] {
        check::write(directory, name, if name == "orpheo.toml" { "" } else { "x\n" });
    }
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    model.config_path.append(str(home, "/config.toml")[..]);
    begin(directory[..], model, host);
    fn names() -> u8[>..] {
        var out: u8[>..] = [];
        for f in model.files { format(out, f.name[..], " "); }
        return out;
    }
    assert(names()[..] == "B.STR a.strudel c.js ");
    check::write(directory, "orpheo.toml", "[workspace]\nextensions = [\".tidal\", \".strudel\"]\n");
    orpheo::config_poll(model, host);
    assert(names()[..] == "a.strudel e.tidal ");
    // A new file named without an extension gets the first one.
    check::press(model, host, check::ctrl('n'));
    check::type_text(model, host, "beat\n");
    assert(file_exists(str(directory, "/beat.tidal")) && orpheo::open_name(model) == "beat.tidal");
    check::write(directory, "orpheo.toml", "[workspace]\nall = true\n");
    orpheo::config_poll(model, host);
    assert(names()[..] == "B.STR Makefile a.strudel beat.tidal c.js d.mjs e.tidal notes.txt ");
    check::write(directory, "orpheo.toml", "[workspace]\nextensions = [\"strudel\"]\nsize = 1\n");
    orpheo::config_poll(model, host);
    assert(check::log_has(model, "orpheo.toml:2: an extension is a string such as"));
    assert(check::log_has(model, "orpheo.toml:3: unknown workspace setting 'size'"));
    assert(names()[..] == "B.STR a.strudel c.js ");
}

// The configuration files, edited in Orpheo: no engine, save applies, mistakes marked on their lines.
fn config_editing() {
    let directory = check::scratch("reducer-config-edit");
    // The folder the save makes, from an earlier run, emptied first.
    delete_file(".artifacts/unit/reducer-config-edit-home/orpheo/config.toml");
    let home = check::scratch("reducer-config-edit-home");
    check::write(directory, "a.strudel", "$: s(\"bd\")\n");
    var code = orpheo::CodeBuffer { .. };
    var code2 = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    model.editors.push(&code2);
    let user = str(home, "/orpheo/config.toml");
    model.config_path.append(user[..]);
    begin(directory[..], model, host);
    // F6 opens the user's file, not there yet: it starts from the defaults, unsaved, and is written only on save.
    check::press(model, host, check::function(6));
    assert(orpheo::editing_config(model) && orpheo::open_name(model) == "config.toml" && model.level == orpheo::Level.File);
    assert(model.sessions[model.current].dirty && !file_exists(user[..]));
    assert(check::has(check::text(model)[..], "[workspace]"));
    // Nothing in it is played.
    check::press(model, host, check::key(loon_terminal::KeyCode.Enter, 0, true));
    assert(check::log_has(model, "config.toml is a configuration file, not patterns"));
    assert(model.sessions[model.current].status == orpheo::EngineStatus.Stopped);
    // Save writes it, creating its folder, and applies it; its mistakes go on their lines.
    loon::code_load(orpheo::current_code(model), "[workspace]\nall = true\n\n[colour]\nx = 1\n");
    check::press(model, host, check::ctrl('s'));
    assert(file_exists(user[..]) && !model.sessions[model.current].dirty && model.config.workspace_all);
    let s = model.sessions[model.current];
    assert(s.problems.len == 1 && s.problems[0].line == 4 && check::has(s.problems[0].text[..], "colour"));
    let screen = check::screen(model, 100, 24);
    assert(check::has(screen[..], "◂ unknown") && check::has(screen[..], "save and apply") && !check::has(screen[..], "eval"));
    assert(check::has(screen[..], "configuration file") && !check::has(screen[..], "playing"));
    // Fixed and saved again, the mark goes.
    loon::code_load(orpheo::current_code(model), "[workspace]\nall = true\n");
    check::press(model, host, check::ctrl('s'));
    assert(model.sessions[model.current].problems.len == 0);
    // F6 again: the workspace's orpheo.toml, then back to the open config.toml.
    check::press(model, host, check::function(6));
    assert(orpheo::open_name(model) == "orpheo.toml" && model.sessions.len == 2);
    assert(check::has(check::text(model)[..], "[workspace]"));
    check::press(model, host, check::function(6));
    assert(orpheo::open_name(model) == "config.toml" && model.sessions.len == 2);
    // Ctrl+N there makes a pattern file in the workspace and leaves the configuration for it, which stays open.
    check::press(model, host, check::ctrl('n'));
    check::type_text(model, host, "beat\n");
    assert(!orpheo::editing_config(model) && orpheo::open_name(model) == "beat.strudel" && model.sessions.len == 3);
    assert(model.sessions[model.current].status == orpheo::EngineStatus.Running && file_exists(str(directory, "/beat.strudel")));
    assert(!model.sessions[0].dirty && model.sessions[0].part == 0);
    check::press(model, host, check::function(6));
    assert(orpheo::open_name(model) == "config.toml" && model.sessions.len == 3);
    // Paths in later log lines are short: the home folder as ~, a long path as its last two parts.
    model.home.clear();
    model.home.append("/home/u");
    assert(orpheo::display_path(model, "/home/u/.config/orpheo/config.toml")[..] == "~/.config/orpheo/config.toml");
    assert(orpheo::display_path(model, "/var/folders/h1/3fttc54x7z3g2knkcdc1ckch0000gn/T/x/orpheo/config.toml")[..]
           == "…/orpheo/config.toml");
    assert(orpheo::display_path(model, "/etc/orpheo.toml")[..] == "/etc/orpheo.toml");
    // A pattern file still opens as one; its engine starts.
    check::press(model, host, check::escape());
    check::press(model, host, check::escape());
    assert(model.level == orpheo::Level.Workspace);
    open_tile(model, host, 0);
    assert(!orpheo::editing_config(model) && orpheo::open_name(model) == "a.strudel"
           && model.sessions[model.current].status == orpheo::EngineStatus.Running);
}

fn click(model: orpheo::Model&, host: orpheo::Host&, x: i32, y: i32) {
    check::press(model, host, loon_terminal::Event.Mouse { loon_terminal::Mouse { x, y, loon_terminal::MouseAction.Press,
                                                                                    loon_terminal::MouseButton.Left, .. } });
    check::press(model, host, loon_terminal::Event.Mouse { loon_terminal::Mouse { x, y, loon_terminal::MouseAction.Release,
                                                                                    loon_terminal::MouseButton.Left, .. } });
}

// The row of the screen holding `text`, or -1.
fn row_with(screen: const u8[:], text: const u8[:]) -> i32 {
    var row:   i32 = 0;
    var found: i32 = -1;
    each_split(screen, '\n') {
        if found < 0 && find(it, text) >= 0 { found = row; }
        row += 1;
    };
    return found;
}

fn mouse_at(model: orpheo::Model&, host: orpheo::Host&, x: i32, y: i32, action: loon_terminal::MouseAction,
            button: loon_terminal::MouseButton = loon_terminal::MouseButton.Left, shift: bool = false) {
    check::press(model, host, loon_terminal::Event.Mouse { loon_terminal::Mouse { x, y, action, button,
                                                                                    loon_terminal::Modifiers { shift: shift, .. } } });
}

// Where `text` first shows on the screen painted at `width` by `height` (its display column and row), from row `from`
// on; -1, -1 when it does not.
fn spot(model: orpheo::Model&, width: i32, height: i32, text: const u8[:], from: i32 = 0) -> i32, i32 {
    let screen = check::screen(model, width, height);
    var row: i32 = 0;
    var x:   i32 = -1;
    var y:   i32 = -1;
    each_split(screen[..], '\n') {
        let at = find(it, text);
        if y < 0 && row >= from && at >= 0 { x = loon::text_width(it[..at]) as i32; y = row; }
        row += 1;
    };
    return x, y;
}

// Where the `nth` newline from the end of `text` starts (so text[it..] is the last nth - 1 lines and a newline).
fn find_last(text: const u8[:], needle: const u8[:], nth: i64) -> i64 {
    var seen = 0;
    var k = text.len - needle.len;
    while k >= 0 {
        if text[k..k + needle.len] == needle { seen += 1; if seen == nth { return k; } }
        k -= 1;
    }
    return 0;
}

// Paints at 120 by 30 (as the app does after every event), then clicks at x, y.
fn tap(model: orpheo::Model&, host: orpheo::Host&, x: i32, y: i32) {
    check::screen(model, 120, 30);
    click(model, host, x, y);
}

// Paints at 120 by 30, then clicks the middle of `text`; the clock moves on so clicks apart are not a double click.
fn click_on(model: orpheo::Model&, host: orpheo::Host&, text: const u8[:], from: i32 = 0, w: i32 = 120, h: i32 = 30) {
    let x, y = spot(model, w, h, text, from);
    if y < 0 { print("not on the screen: ", text, "\n", check::screen(model, w, h)[..]); }
    assert(y >= 0);
    model.now += 1000000000;
    click(model, host, x + loon::text_width(text) as i32 / 2, y);
}

fn wheel_on(model: orpheo::Model&, host: orpheo::Host&, text: const u8[:], down: bool, shift: bool = false) {
    let x, y = spot(model, 120, 30, text);
    assert(y >= 0);
    mouse_at(model, host, x, y, loon_terminal::MouseAction.Scroll,
             if down { loon_terminal::MouseButton.WheelDown } else { loon_terminal::MouseButton.WheelUp }, shift);
}

// The area of the first zone `id` (with `arg`, unless any) the paint at 160 by 45 registered; empty when none.
fn zone_of(model: orpheo::Model&, id: i64, arg: i64 = -999, w: i32 = 160, h: i32 = 45) -> loon::Rect {
    check::screen(model, w, h);
    for z in model.zones.items { if z.id == id && (arg == -999 || z.arg == arg) { return z.area; } }
    return loon::Rect { .. };
}

fn click_zone(model: orpheo::Model&, host: orpheo::Host&, id: i64, arg: i64 = -999) {
    let r = zone_of(model, id, arg);
    if r.width == 0 { print("no zone ", id, " ", arg, "\n", check::screen(model, 160, 45)[..]); }
    assert(r.width > 0);
    model.now += 1000000000;
    click(model, host, r.x + r.width / 2, r.y);
}

// Round 4, the rest: pattern lines in the code, steps and events, the events' wheel, the divider and the layout mode.
fn mouse_panels() {
    let directory = check::scratch("reducer-mouse-panels");
    check::write(directory, "a.strudel", PATTERNS);
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    begin(directory[..], model, host);
    open_tile(model, host, 0);
    check::press(model, host, check::function(5));
    var now: i64 = 1000000000;
    for i in 40 { now += 33000000; orpheo::tick(model, host, now); }
    assert(model.sessions[0].frame.running);
    // The gutter mark of a pattern's first line mutes it, and again unmutes it.
    click_zone(model, host, orpheo::T_MUTE, 1);
    assert(model.sessions[0].patterns[1].span.muted);
    click_zone(model, host, orpheo::T_MUTE, 1);
    assert(!model.sessions[0].patterns[1].span.muted);
    // The picked pattern's line has ▶, S and › chips without any motion reports (a terminal that sends buttons only):
    // ▶ plays that pattern alone, S solos it, › goes into it.
    assert(!model.pointer.motion);
    assert(zone_of(model, orpheo::T_PLAY_ROW, 1).width > 0 && zone_of(model, orpheo::T_SOLO, 1).width > 0
           && zone_of(model, orpheo::T_INTO, 1).width > 0);
    let evals = model.log.len;
    click_zone(model, host, orpheo::T_PLAY_ROW, 1);
    orpheo::settle(model, host);
    var one = false;
    for i in evals..model.log.len { if find(orpheo::log_line(model, model.log[i]), "eval #") >= 0 && find(orpheo::log_line(model, model.log[i]), "document") < 0 { one = true; } }
    assert(one);
    assert(orpheo::focused_pattern(model) == 1);
    click_zone(model, host, orpheo::T_SOLO, 1);
    assert(model.sessions[0].patterns[1].soloed);
    click_zone(model, host, orpheo::T_SOLO, 1);
    assert(!model.sessions[0].patterns[1].soloed);
    // Another pattern's chips show under the pointer only (motion reports).
    assert(zone_of(model, orpheo::T_SOLO, 2).width == 0);
    let line2 = zone_of(model, orpheo::T_MUTE, 2);
    check::press(model, host, loon_terminal::Event.Mouse { loon_terminal::Mouse { line2.x + 20, line2.y, loon_terminal::MouseAction.Move,
                                                                                   loon_terminal::MouseButton.None, .. } });
    assert(zone_of(model, orpheo::T_SOLO, 2).width > 0);
    click_zone(model, host, orpheo::T_INTO, 1);
    assert(model.level == orpheo::Level.Pattern && orpheo::focused_pattern(model) == 1);
    for i in 10 { now += 33000000; orpheo::tick(model, host, now); }
    // A click on a step, a note or an event selects what played it in the code, and the keys go to the code.
    click_zone(model, host, orpheo::T_ELEMENT);
    assert(orpheo::editing(model));
    let picked = orpheo::current_code(model);
    assert(loon::code_has_selection(picked));
    var chosen: u8[>..] = [];
    loon::code_selected_text(picked, chosen);
    assert(chosen[..] == "c2" || chosen[..] == "e2" || chosen[..] == "g2");
    // The events' wheel moves the list.
    let table = zone_of(model, orpheo::T_PANEL, orpheo::panel_index(orpheo::PanelKind.EventsTable));
    if table.width > 0 {
        check::press(model, host, loon_terminal::Event.Mouse { loon_terminal::Mouse { table.x + 2, table.y + 2, loon_terminal::MouseAction.Scroll,
                                                                                       loon_terminal::MouseButton.WheelDown, .. } });
        assert(model.events_scroll == 1);
    }
    click_zone(model, host, orpheo::T_CRUMB, 1);
    assert(model.level == orpheo::Level.File);
    // The divider beside the code drags to size it; the size stays in this level's layout.
    let divider = zone_of(model, orpheo::T_DIVIDER);
    assert(divider.width == 1);
    var before = orpheo::Placement { .. };
    model.size = loon::TerminalSize { 160, 45 };
    orpheo::solve_view(model, before);
    let wide = before.leaves[orpheo::placed_index(before, orpheo::PanelKind.Editor)].rect.width;
    model.now += 1000000000;
    mouse_at(model, host, divider.x, divider.y + 2, loon_terminal::MouseAction.Press);
    mouse_at(model, host, divider.x - 6, divider.y + 2, loon_terminal::MouseAction.Move);
    mouse_at(model, host, divider.x - 12, divider.y + 2, loon_terminal::MouseAction.Move);
    mouse_at(model, host, divider.x - 12, divider.y + 2, loon_terminal::MouseAction.Release);
    var after = orpheo::Placement { .. };
    orpheo::solve_view(model, after);
    let narrow = after.leaves[orpheo::placed_index(after, orpheo::PanelKind.Editor)].rect.width;
    assert(model.edited_on[1] && narrow < wide && abs(narrow - (wide - 12)) <= 1);
    // The layout mode: × removes a panel, a title dragged onto another swaps them, a split chip asks for a panel.
    check::press(model, host, check::function(4));
    assert(model.arranging);
    let count = model.arrange.nodes.len;
    var victim: i64 = -1;
    check::screen(model, 160, 45);
    for z in model.zones.items { if z.id == orpheo::T_ARRANGE_REMOVE && z.arg > 0 && victim < 0 { victim = z.arg; } }
    assert(victim > 0);
    click_zone(model, host, orpheo::T_ARRANGE_REMOVE, victim);
    assert(model.arrange.nodes.len < count);
    var titles: loon::Rect[..8] = [];
    var nodes:  i64[..8]        = [];
    check::screen(model, 160, 45);
    for z in model.zones.items { if z.id == orpheo::T_ARRANGE_TITLE && titles.len < 2 { titles.push(z.area); nodes.push(z.arg); } }
    assert(titles.len == 2);
    let first_panel = orpheo::leaf_panel(model.arrange.nodes[nodes[0]]);
    let second_panel = orpheo::leaf_panel(model.arrange.nodes[nodes[1]]);
    assert(first_panel != second_panel);
    model.now += 1000000000;
    mouse_at(model, host, titles[0].x + 2, titles[0].y, loon_terminal::MouseAction.Press);
    mouse_at(model, host, titles[1].x + 2, titles[1].y, loon_terminal::MouseAction.Move);
    mouse_at(model, host, titles[1].x + 2, titles[1].y, loon_terminal::MouseAction.Release);
    assert(orpheo::leaf_panel(model.arrange.nodes[nodes[0]]) == second_panel
           && orpheo::leaf_panel(model.arrange.nodes[nodes[1]]) == first_panel);
    click_zone(model, host, orpheo::T_ARRANGE_SPLIT, 0);
    assert(model.dialog == orpheo::Dialog.Picker);
    check::press(model, host, check::escape());
}

// Round 4: everything a newcomer needs, with the mouse alone (see controls.goose and `detail_mouse`).
fn mouse_controls() {
    let directory = check::scratch("reducer-mouse");
    check::write(directory, "a.strudel", PATTERNS);
    check::write(directory, "b.strudel", FIRST);
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    begin(directory[..], model, host);
    // The launcher: a click picks a row, a click on the picked row opens it; the wheel moves the pick; a button for a
    // new file, whose prompt has OK and Cancel buttons.
    click_on(model, host, "b.strudel");
    assert(model.selected == 1 && model.level == orpheo::Level.Workspace);
    wheel_on(model, host, "b.strudel", false);
    assert(model.selected == 0);
    click_on(model, host, "+ New file");
    assert(model.dialog == orpheo::Dialog.NewFile);
    click_on(model, host, "Cancel", 20);
    assert(model.dialog == orpheo::Dialog.None);
    // Hover: motion with no button lights the row under it.
    let hx, hy = spot(model, 120, 30, "b.strudel");
    mouse_at(model, host, hx, hy, loon_terminal::MouseAction.Move, loon_terminal::MouseButton.None);
    assert(model.pointer.motion && orpheo::hovered(model, orpheo::T_FILE, 1));
    // A double click opens a row that was not picked.
    model.now += 1000000000;
    tap(model, host, hx, hy);
    tap(model, host, hx, hy);
    assert(model.level == orpheo::Level.File && orpheo::open_name(model) == "b.strudel");
    // The breadcrumb's Workspace goes back; then open a.strudel by clicks.
    click_on(model, host, "Workspace");
    assert(model.level == orpheo::Level.Workspace);
    click_on(model, host, "a.strudel", 2);
    click_on(model, host, "a.strudel", 2);
    assert(model.level == orpheo::Level.File && orpheo::open_name(model) == "a.strudel");
    // Play and Hush on the top line.
    var before = model.log.len;
    click_on(model, host, "▶ Play");
    orpheo::settle(model, host);
    // Play plays the whole file, wherever the caret is (here on line 1, setcps).
    var played = false;
    for i in before..model.log.len { if find(orpheo::log_line(model, model.log[i]), "eval #") >= 0 && find(orpheo::log_line(model, model.log[i]), "document") >= 0 { played = true; } }
    assert(played);
    click_on(model, host, "■ Hush");
    assert(check::log_has(model, "hush"));
    // The engine's chip stops and starts it.
    click_on(model, host, "○ silent");
    orpheo::settle(model, host);
    assert(model.sessions[model.current].status != orpheo::EngineStatus.Running);
    click_on(model, host, "stopped");
    orpheo::settle(model, host);
    assert(model.sessions[model.current].status == orpheo::EngineStatus.Running);
    // The layout's chip opens a menu of layouts; a click on one puts it; the wheel on the chip cycles.
    let first_layout = model.layouts[1];
    let name = orpheo::view_layout(model).name;
    click_on(model, host, name[..]);
    assert(model.layout_menu);
    let other = orpheo::config_layout(model.config, orpheo::Level.File, (first_layout + 1) % orpheo::level_layout_count(orpheo::Level.File)).name;
    click_on(model, host, other[..], 1);
    assert(!model.layout_menu && model.layouts[1] == (first_layout + 1) % orpheo::level_layout_count(orpheo::Level.File));
    let now_name = orpheo::view_layout(model).name;
    wheel_on(model, host, now_name[..], false);
    assert(model.layouts[1] == first_layout);
    // A click outside the menu closes it.
    click_on(model, host, name[..]);
    assert(model.layout_menu);
    model.now += 1000000000;
    tap(model, host, 2, 20);
    assert(!model.layout_menu);
    // Menu opens the command list; a click on a row runs it; a click outside closes it.
    click_on(model, host, "Menu");
    assert(model.dialog == orpheo::Dialog.Help);
    let list = check::screen(model, 120, 30);
    assert(check::has(list[..], "Shift+drag selects text"));
    click_on(model, host, "Next layout");
    assert(model.dialog == orpheo::Dialog.None && model.layouts[1] != first_layout);
    click_on(model, host, "Menu");
    model.now += 1000000000;
    tap(model, host, 0, 15);
    assert(model.dialog == orpheo::Dialog.None);
    model.layouts[1] = first_layout;
    // The bottom line: the badge toggles the mode; a hint runs its action.
    assert(orpheo::editing(model));
    click_on(model, host, " EDIT ", 25);
    assert(!orpheo::editing(model));
    click_on(model, host, "E edit code", 25);
    assert(orpheo::editing(model));
    // A press on a panel outside the code focuses it (CONTROL); a double click zooms it, and back.
    let px, py = spot(model, 120, 30, "SPECTROGRAM");
    assert(py > 0);
    model.now += 1000000000;
    mouse_at(model, host, px, py + 1, loon_terminal::MouseAction.Press);
    assert(model.focus == orpheo::PanelKind.Spectrogram && !orpheo::editing(model));
    mouse_at(model, host, px, py + 1, loon_terminal::MouseAction.Release);
    tap(model, host, px, py + 1);
    assert(model.zoomed == orpheo::PanelKind.Spectrogram);
    var placement = orpheo::Placement { .. };
    assert(orpheo::solve_view(model, placement) && placement.leaves.len == 1);
    model.now += 1000000000;
    tap(model, host, px, py + 1);
    tap(model, host, px, py + 1);
    assert(model.zoomed == orpheo::PanelKind.Editor);
    // A click in the code places the caret there and enters EDIT.
    let cx, cy = spot(model, 120, 30, "bass");
    model.now += 1000000000;
    tap(model, host, cx, cy);
    assert(orpheo::editing(model));
    // A pattern's row picks it; a click on the picked one (bass, where the caret is) goes into it; the breadcrumb
    // comes back.
    model.layouts[1] = (first_layout + 1) % orpheo::level_layout_count(orpheo::Level.File);
    click_on(model, host, "$3  ", 2);
    assert(model.level == orpheo::Level.File);
    click_on(model, host, "bass  ", 2);
    assert(model.level == orpheo::Level.File);
    click_on(model, host, "bass  ", 2);
    assert(model.level == orpheo::Level.Pattern);
    let at = orpheo::focused_pattern(model);
    let nx, ny = spot(model, 120, 30, " of 3  ›");
    assert(ny == 0);
    model.now += 1000000000;
    tap(model, host, nx + 7, ny);
    assert(orpheo::focused_pattern(model) != at);
    click_on(model, host, "‹", 0);
    assert(orpheo::focused_pattern(model) == at);
    click_on(model, host, "a.strudel");
    assert(model.level == orpheo::Level.File);
    // The tempo prompt's buttons: Cancel closes it, OK sets it.
    check::press(model, host, check::ctrl('t'));
    assert(model.dialog == orpheo::Dialog.Tempo && model.level == orpheo::Level.File);
    click_on(model, host, "Cancel", 29);
    assert(model.dialog == orpheo::Dialog.None);
    check::press(model, host, check::ctrl('t'));
    check::type_text(model, host, "90");
    click_on(model, host, "OK", 29);
    orpheo::settle(model, host);
    assert(model.dialog == orpheo::Dialog.None && check::log_has(model, "tempo 90.0 bpm"));
    // The wheel over the tempo: up raises it by one, Shift by ten; − and + beside it, one.
    wheel_on(model, host, "bpm", false);
    orpheo::settle(model, host);
    assert(check::log_has(model, "tempo 91.0 bpm"));
    wheel_on(model, host, "bpm", false, true);
    orpheo::settle(model, host);
    assert(check::log_has(model, "tempo 101.0 bpm"));
    wheel_on(model, host, "bpm", true);
    orpheo::settle(model, host);
    assert(check::log_has(model, "tempo 100.0 bpm"));
    let mx, my = spot(model, 120, 30, "−");
    assert(my > 0);
    model.now += 1000000000;
    tap(model, host, mx + 4, my);
    orpheo::settle(model, host);
    assert(find(orpheo::log_line(model, model.log[model.log.len - 1]), "tempo 101.0 bpm") >= 0);
    click_on(model, host, "−");
    orpheo::settle(model, host);
    assert(find(orpheo::log_line(model, model.log[model.log.len - 1]), "tempo 100.0 bpm") >= 0);
    // The tempo's figures open its prompt.
    click_on(model, host, "bpm");
    assert(model.dialog == orpheo::Dialog.Tempo);
    check::press(model, host, check::escape());
    // At the File level in CONTROL the top line has no Esc/Enter words after the breadcrumb.
    if orpheo::editing(model) { check::press(model, host, check::escape()); }
    assert(model.level == orpheo::Level.File && !orpheo::editing(model));
    let control_top = check::screen(model, 120, 30);
    assert(!check::has(control_top[..find(control_top[..], "\n")], "Esc") && !check::has(control_top[..find(control_top[..], "\n")], "Enter"));
    // The layout mode's instruction leaves the bottom line with the mode.
    check::press(model, host, check::function(4));
    assert(check::log_has(model, "layout mode: arrows"));
    check::press(model, host, check::escape());
    let after_mode = check::screen(model, 120, 30);
    assert(!model.arranging && !check::has(after_mode[find_last(after_mode[..], "\n", 2)..], "layout mode: arrows"));
    // Where the controls' glyphs may not show (the Linux console), they take ASCII forms of the same width.
    model.plain_glyphs = true;
    let plain = check::screen(model, 120, 30);
    let plain_top = plain[..find(plain[..], "\n")];
    assert(check::has(plain_top, "> Play") && check::has(plain_top, "# Hush") && check::has(plain_top, "Workspace > a.strudel"));
    assert(!check::has(plain_top, "▶") && !check::has(plain_top, "■") && !check::has(plain_top, "›"));
    model.plain_glyphs = false;
    if !orpheo::editing(model) { check::press(model, host, check::char('e')); }
    // The status message opens the log over the whole view; Esc puts it back.
    orpheo::log_add(model, orpheo::LogLevel.Info, "a message for the mouse");
    click_on(model, host, "a message for the mouse", 29);
    assert(model.zoomed == orpheo::PanelKind.Log);
    check::press(model, host, check::escape());
    assert(model.zoomed == orpheo::PanelKind.Editor);
    // Quitting with unsaved changes: Cancel, then Discard, as buttons.
    check::press(model, host, check::char('e'));
    check::type_text(model, host, "// changed\n");
    check::press(model, host, check::ctrl('q'));
    assert(model.dialog == orpheo::Dialog.Unsaved);
    click_on(model, host, "Cancel", 29);
    assert(model.dialog == orpheo::Dialog.None && !model.quit);
    check::press(model, host, check::ctrl('q'));
    click_on(model, host, "Discard", 29);
    assert(model.quit);
}

// Round 2: the launcher's preview, the command list on Ctrl+K while typing, the EDIT and CONTROL modes, the keys the
// terminal delivers, clickable pattern rows, and the thin level strip of a small Stage.
fn modes_keys_and_launcher() {
    let directory = check::scratch("reducer-modes");
    check::write(directory, "a.strudel", PATTERNS);
    check::write(directory, "b.strudel", FIRST);
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    begin(directory[..], model, host);
    // The launcher: the name, the state (engine and workspace), and the selected file's patterns beside the list;
    // what Enter does is said by the selected row and the hints only.
    let launcher = check::screen(model, 120, 30);
    assert(check::has(launcher[..], "O R P H E O") && check::has(launcher[..], "Null · 2 pattern files in "));
    assert(check::has(launcher[..], "↑↓ choose") && check::has(launcher[..], "Enter opens it"));
    assert(find(launcher[..find(launcher[..], "\n")], "opens") < 0 && !check::has(launcher[..], "starts its sound"));
    assert(check::has(launcher[..], "A.STRUDEL") && check::has(launcher[..], "3 patterns: $, bass, $"));
    check::press(model, host, check::down());
    let second = check::screen(model, 120, 30);
    assert(check::has(second[..], "B.STRUDEL") && check::has(second[..], "no patterns yet"));
    check::press(model, host, check::up());
    open_tile(model, host, 0);
    // In the code: EDIT, and how to leave it; Ctrl+K lists every action, the most used first.
    let screen0 = check::screen(model, 120, 30);
    assert(check::has(screen0[..], " EDIT ") && check::has(screen0[..], "Esc controls"));
    // At 80 columns, once the newest message has been up for four seconds, the hints name how to leave the code.
    model.now += 5000000000;
    // A debug line neither takes the bottom line nor its room.
    orpheo::log_add(model, orpheo::LogLevel.Debug, "walked the cache folder");
    let small = check::screen(model, 80, 24);
    assert(!check::has(small[..], "walked the cache folder"));
    assert(check::has(small[..], "Esc controls"));
    check::press(model, host, check::ctrl('k'));
    assert(model.dialog == orpheo::Dialog.Help);
    let screen1 = check::screen(model, 120, 40);
    assert(check::has(screen1[..], "Play the pattern at the caret") && find(screen1[..], "Play the whole file") < find(screen1[..], "Next layout"));
    check::press(model, host, check::escape());
    // At the controls: CONTROL, E goes back to the code.
    check::press(model, host, check::escape());
    let screen2 = check::screen(model, 120, 30);
    assert(!orpheo::editing(model) && check::has(screen2[..], " CONTROL ") && check::has(screen2[..], "E edit code"));
    check::press(model, host, check::char('e'));
    assert(orpheo::editing(model));
    // A terminal without Ctrl+Enter or Ctrl+punctuation: the hints name keys that arrive.
    model.keys = orpheo::KeyDelivery { ctrl_enter: false, ctrl_punctuation: false, alt_enter: true };
    let screen3 = check::screen(model, 120, 30);
    assert(check::has(screen3[..], "Alt+Enter play") && check::has(screen3[..], "Alt+H hush"));
    // Windows Terminal keeps Alt+Enter: Ctrl+J then.
    model.keys = orpheo::KeyDelivery { ctrl_enter: false, ctrl_punctuation: false, alt_enter: false };
    let screen4 = check::screen(model, 120, 30);
    assert(check::has(screen4[..], "Ctrl+J play"));
    check::press(model, host, check::alt('h'));
    assert(check::log_has(model, "hush"));
    // Windows Terminal before its reply settles what arrives: F-keys for play and hush, and F7 plays.
    model.keys = orpheo::KeyDelivery { ctrl_enter: false, ctrl_punctuation: false, alt_enter: false, function_first: true };
    let screen5w = check::screen(model, 120, 30);
    assert(check::has(screen5w[..], "F7 play") && check::has(screen5w[..], "F8 hush"));
    // The command list: at most two keys an action, the delivered ones first, never cut.
    check::press(model, host, check::function(1));
    let list = check::screen(model, 120, 40);
    assert(check::has(list[..], "F7 or Ctrl+J") && check::has(list[..], "F8 or Alt+H") && !check::has(list[..], "…"));
    check::press(model, host, check::escape());
    let before = model.log.len;
    check::press(model, host, check::function(7));
    orpheo::settle(model, host);
    var played = false;
    for i in before..model.log.len { if find(orpheo::log_line(model, model.log[i]), "eval #") >= 0 { played = true; } }
    assert(played);
    model.keys = orpheo::KeyDelivery { .. };
    // A click on a pattern's row focuses it; a second click goes into it.
    check::press(model, host, check::function(3));
    let screen5 = check::screen(model, 160, 45);
    let row = row_with(screen5[..], "bass  ");
    let strips = row_with(screen5[..], "PATTERNS");
    assert(row > strips && strips > 0);
    var x: i32 = 0;
    var r: i32 = 0;
    each_split(screen5[..], '\n') {
        if r == row { x = find(it, "bass  ") as i32; }
        r += 1;
    };
    tap(model, host, x, row);
    let s = model.sessions[0];
    assert(s.patterns[orpheo::pattern_index(s, s.focus_pattern)].display[..] == "bass");
    tap(model, host, x, row);
    assert(model.level == orpheo::Level.Pattern);
    check::press(model, host, check::escape());
    check::press(model, host, check::escape());
    check::press(model, host, check::function(3));
    check::press(model, host, check::function(3));
    // A small Stage keeps the code whole (here a long line) and a thin level strip.
    check::press(model, host, check::char('e'));
    check::type_text(model, host, "// a long line that does not fit beside the visuals of a small terminal\n");
    check::press(model, host, check::function(5));
    var now: i64 = 0;
    for i in 10 { now += 33000000; orpheo::tick(model, host, now); }
    assert(orpheo::view_layout(model).id[..] == "stage");
    var placement = orpheo::Placement { .. };
    model.size = loon::TerminalSize { 80, 24 };
    assert(orpheo::solve_view(model, placement));
    assert(orpheo::placed_index(placement, orpheo::PanelKind.LevelMeters) >= 0
           && orpheo::placed_index(placement, orpheo::PanelKind.Spectrogram) < 0);
}

fn main() {
    starts_and_opens();
    modes_keys_and_launcher();
    workspace_extensions();
    config_editing();
    syntax_tokens();
    code_editor();
    edits_evaluate_and_save();
    several_sessions();
    levels();
    mute_and_solo();
    telemetry_and_traits();
    pattern_sound();
    layouts_and_focus();
    new_file_and_tempo();
    log_and_view();
    mouse_controls();
    mouse_panels();
    print("reducer: ok");
}
