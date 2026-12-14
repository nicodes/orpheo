// The configuration file: the built-in configuration printed and read back, a complete example, every kind of
// mistake noted with its file and line, the workspace file over the user's, and the reducer putting it all in use.
import orpheo from "..";
import loon from "nicodes/loon@v0.7.1";
import .support;
import os;
import std;

// The example in the README and in notes (nicodes/orpheo/interface.md); keep the three the same.
let EXAMPLE = str(
    "# Start the File level in my own layout.\n",
    "[start]\n",
    "file = \"mixing\"\n",
    "\n",
    "[[layout]]\n",
    "id = \"mixing\"\n",
    "name = \"Mixing\"\n",
    "level = \"file\"\n",
    "root = { column = [\n",
    "  { panel = \"tempo\", cells = 3 },\n",
    "  { row = [\n",
    "    { panel = \"editor\", weight = 3 },\n",
    "    { column = [ { panel = \"spectrum\", weight = 2 }, { panel = \"level-meters\", cells = 4 } ], weight = 2 },\n",
    "  ], weight = 1 },\n",
    "  { panel = \"log\", option = \"all\", cells = 6 },\n",
    "] }\n",
    "\n",
    "# Never show the spectrogram.\n",
    "[panel.spectrogram]\n",
    "hidden = true\n",
    "\n",
    "# A pitched pattern also gets the step grid, and no events table.\n",
    "[[rule]]\n",
    "when = \"pitched\"\n",
    "show = [\"step-grid\"]\n",
    "hide = [\"events-table\"]\n",
    "\n",
    "[theme]\n",
    "accent = \"#38bdf8\"\n",
    "signal = [\"#0b1d3a\", \"#1d4ed8\", \"#38bdf8\", \"#e0f2fe\"]\n");

let PATTERNS = "setcps(0.5)\n\n$: s(\"bd sd\")\n\nbass: note(\"c2 e2 g2\")\n  .lpf(sine.range(200, 900))\n";

fn formatted(layout: const orpheo::Layout&) -> u8[>..] {
    var out: u8[>..] = [];
    orpheo::layout_format(out, layout);
    return out;
}

fn has(text: const u8[:], part: const u8[:]) -> bool { return check::has(text, part); }

// The built-in configuration, printed, reads back with nothing to say and gives the built-in configuration.
fn round_trip() {
    var text: u8[>..] = [];
    orpheo::config_print(text);
    var config = orpheo::Config { .. };
    var notes: u8[>..] = [];
    assert(orpheo::config_read(config, text[..], "printed.toml", notes));
    if notes.len > 0 { print(notes[..]); }
    assert(notes.len == 0);
    let builtin = orpheo::Config { .. };
    for level in [orpheo::Level.Workspace, orpheo::Level.File, orpheo::Level.Pattern] {
        assert(orpheo::config_layout_count(config, level) == orpheo::level_layout_count(level));
        for i in orpheo::level_layout_count(level) {
            let read = orpheo::config_layout(config, level, i);
            let preset = orpheo::level_layout(level, i);
            assert(formatted(read)[..] == formatted(preset)[..]);
            assert(read.name[..] == preset.name[..] && read.automatic == preset.automatic);
        }
        assert(orpheo::config_layout_index(config, level, orpheo::config_start(config, level)) == 0);
    }
    assert(config.theme.ground == builtin.theme.ground && config.theme.accent == builtin.theme.accent);
    assert(config.theme.unlit == builtin.theme.unlit && config.theme.flash == builtin.theme.flash);
    for i in 7 {
        assert(config.theme.signal[i].color == builtin.theme.signal[i].color);
        assert(abs(config.theme.signal[i].position - builtin.theme.signal[i].position) < 1e-12);
    }
    assert(config.panels.len == 0 && config.rules.len == 0);
    // The mouse: on by default, printed with what it does, and off when the file says so.
    assert(config.mouse && has(text[..], "[mouse]\nenabled = true\n") && has(text[..], "Shift with the mouse"));
    var off = orpheo::Config { .. };
    var off_notes: u8[>..] = [];
    assert(orpheo::config_read(off, "[mouse]\nenabled = false\n", "mouse.toml", off_notes) && off_notes.len == 0 && !off.mouse);
    assert(orpheo::config_read(off, "[mouse]\nenabled = \"yes\"\nwheel = 1\n", "mouse.toml", off_notes));
    assert(has(off_notes[..], "mouse.toml:2") && has(off_notes[..], "mouse.toml:3"));
    // Printing what was read gives the same file.
    assert(has(text[..], "[start]\nworkspace = \"mission\"\nfile = \"stage\"\npattern = \"focus\"\n"));
    // The keys printed read back as the built-in bindings, in their order.
    assert(has(text[..], "[keys]\nevaluate = [\"Ctrl+Enter\", \"Alt+Enter\", \"Ctrl+J\", \"F7\"]    # Play the pattern at the caret"));
    assert(has(text[..], "mute = [\"m\", \"Alt+M\"]"));
    let keys = orpheo::config_bindings(config);
    var same = 0;
    for b in orpheo::BINDINGS {
        for k in keys {
            if k.command == b.command && k.code == b.code && k.scalar == b.scalar && k.number == b.number
               && k.control == b.control && k.alt == b.alt && k.shift == b.shift && k.context == b.context { same += 1; break; }
        }
    }
    assert(keys.len == orpheo::BINDINGS.len && same == keys.len);
}

// The README's second example: other extensions, and a key.
let EXAMPLE_KEYS = str(
    "# List Tidal files too, and evaluate with Ctrl+E.\n",
    "[workspace]\n",
    "extensions = [\".strudel\", \".tidal\"]\n",
    "\n",
    "[keys]\n",
    "evaluate = [\"Ctrl+E\", \"Alt+Enter\"]\n");

fn example() {
    var config = orpheo::Config { .. };
    var notes: u8[>..] = [];
    assert(orpheo::config_read(config, EXAMPLE_KEYS[..], "config.toml", notes) && notes.len == 0);
    assert(orpheo::config_lists(config, "a.TIDAL") && !orpheo::config_lists(config, "a.js"));
    assert(orpheo::config_default_extension(config) == ".strudel");
    config = orpheo::Config { .. };
    assert(orpheo::config_read(config, EXAMPLE[..], "config.toml", notes));
    if notes.len > 0 { print(notes[..]); }
    assert(notes.len == 0);
    assert(config.start_file[..] == "mixing" && config.start_workspace.len == 0);
    assert(orpheo::config_layout_count(config, orpheo::Level.File) == orpheo::level_layout_count(orpheo::Level.File) + 1);
    let at = orpheo::config_layout_index(config, orpheo::Level.File, "mixing");
    assert(at == orpheo::level_layout_count(orpheo::Level.File));
    let mixing = orpheo::config_layout(config, orpheo::Level.File, at);
    assert(mixing.name[..] == "Mixing" && orpheo::layout_valid(mixing));
    assert(formatted(mixing)[..] == str(
        "[[layout]]\nid = \"mixing\"\nname = \"Mixing\"\nlevel = \"file\"\nroot = { column = [\n",
        "  { panel = \"tempo\", cells = 3 },\n",
        "  { row = [\n",
        "    { panel = \"editor\", weight = 3 },\n",
        "    { column = [\n",
        "      { panel = \"spectrum\", weight = 2 },\n",
        "      { panel = \"level-meters\", cells = 4 }\n",
        "    ], weight = 2 }\n",
        "  ], weight = 1 },\n",
        "  { panel = \"log\", option = \"all\", cells = 6 }\n",
        "], weight = 1 }\n")[..]);
    assert(orpheo::config_panel(config, orpheo::PanelKind.Spectrogram).hidden);
    assert(!orpheo::config_panel(config, orpheo::PanelKind.Spectrum).hidden);
    assert(config.rules.len == 1 && config.rules[0].when == orpheo::RuleWhen.Pitched);
    assert(config.rules[0].show == orpheo::panel_bit(orpheo::PanelKind.StepGrid));
    assert(config.rules[0].hide == orpheo::panel_bit(orpheo::PanelKind.EventsTable));
    assert(config.theme.accent == 0x38bdf8 && config.theme.ground == orpheo::Theme { .. }.ground);
    assert(config.theme.signal[0].color == 0x0b1d3a && config.theme.signal[3].color == 0xe0f2fe);
    assert(config.theme.signal[3].position == 1.0 && config.theme.signal[6].color == 0xe0f2fe);
    assert(abs(config.theme.signal[1].position - 1.0 / 3.0) < 1e-12);
    // A layout given back as its configuration form reads back the same.
    var again = orpheo::Config { .. };
    assert(orpheo::config_read(again, formatted(mixing)[..], "saved.toml", notes) && notes.len == 0);
    let reread = orpheo::config_layout(again, orpheo::Level.File, at);
    assert(formatted(reread)[..] == formatted(mixing)[..]);
}

fn mistakes() {
    var config = orpheo::Config { .. };
    var notes: u8[>..] = [];
    let text = str(
        "colour = 1\n",                                                    // 1 unknown setting
        "[start]\n",
        "file = 3\n",                                                      // 3 not a string
        "galaxy = \"x\"\n",                                                // 4 unknown level
        "[[layout]]\n",
        "id = \"a\"\n",
        "level = \"file\"\n",
        "root = { row = [ { panel = \"nope\" }, { panel = \"file-tiles\" }, { panel = \"log\", weight = 0 } ] }\n", // 8
        "shape = 1\n",                                                     // 9 unknown layout key
        "[[layout]]\n",
        "level = \"file\"\n",                                              // 10 no id
        "[[layout]]\n",
        "id = \"b\"\n",
        "level = \"file\"\n",
        "root = { row = [ { panel = \"nope\" } ] }\n",                    // 15 nothing left
        "[panel.log]\n",
        "hidden = \"yes\"\n",                                              // 17
        "colour = 1\n",                                                    // 18
        "[panel.editor]\n",
        "hidden = true\n",                                                 // 20 cannot hide the code
        "[panel.mystery]\n",                                               // 21 unknown panel
        "[[rule]]\n",
        "when = \"loud\"\n",                                               // 23
        "[theme]\n",
        "accent = \"orange\"\n",                                           // 25
        "signal = [\"#000000\"]\n",                                        // 26
        "glow = \"#ffffff\"\n",                                            // 27
        "[keys]\n",                                                        // 28
        "quit = \"C-q\"\n");
    assert(orpheo::config_read(config, text[..], "/home/u/.config/orpheo/config.toml", notes));
    let at = "/home/u/.config/orpheo/config.toml:";
    fn expect(part: const u8[:]) {
        let expected = str(at, part);
        if !has(notes[..], expected[..]) {
            print(str("missing: ", expected[..], "\nnotes:\n", notes[..], "\n")[..]);
            assert(false);
        }
    }
    expect("1: unknown setting 'colour' is ignored");
    expect("3: a start layout is a layout's id, as a string; it is ignored");
    expect("4: start takes workspace, file and pattern");
    expect("8: unknown panel 'nope' is left out");
    expect("8: the file-tiles panel does not work at the file level; it is left out");
    expect("8: a weight is a whole number from 1 to 1000; 1 is used");
    expect("9: unknown layout key 'shape' is ignored");
    expect("10: a layout needs an id (a string); this layout is ignored");
    expect("15: this layout has no panel left to show; it is ignored");
    expect("17: hidden is true or false; it is ignored");
    expect("18: unknown panel setting 'colour' is ignored");
    expect("20: the code panel cannot be hidden");
    expect("21: unknown panel 'mystery' is ignored");
    expect("23: when is \"always\"");
    expect("25: a colour is a string \"#rrggbb\"; it is ignored");
    expect("26: signal is an array of 2 to 7 colours");
    expect("27: unknown theme colour 'glow' is ignored");
    expect("29: 'C-q': unknown key name");
    expect("29: quit keeps its keys");
    // What was right is kept: layout a with the log alone.
    assert(orpheo::config_layout_count(config, orpheo::Level.File) == orpheo::level_layout_count(orpheo::Level.File) + 1);
    let a = orpheo::config_layout(config, orpheo::Level.File, orpheo::config_layout_index(config, orpheo::Level.File, "a"));
    assert(a.nodes.len == 2 && orpheo::leaf_panel(a.nodes[1]) == orpheo::PanelKind.Log);
    assert(orpheo::config_layout_index(config, orpheo::Level.File, "b") < 0);
    assert(!orpheo::config_panel(config, orpheo::PanelKind.Editor).hidden);
    assert(config.rules.len == 0 && config.theme.accent == orpheo::Theme { .. }.accent);
    // A file that is not TOML is ignored whole, and says where it broke.
    var kept = orpheo::Config { .. };
    kept.start_file.append("stage");
    notes.clear();
    assert(!orpheo::config_read(kept, "[start]\nfile = \"plain\"\nwhen = 1979-05-27\n", "w.toml", notes));
    assert(notes[..] == "w.toml:3: dates and times are not supported; the file is ignored\n");
    assert(kept.start_file[..] == "stage");
}

// The workspace's file over the user's: a layout with the same id replaces the user's; a start layout overrides.
fn layers() {
    var config = orpheo::Config { .. };
    var notes: u8[>..] = [];
    assert(orpheo::config_read(config, EXAMPLE[..], "user.toml", notes));
    let local = str("[start]\nfile = \"stage\"\n[[layout]]\nid = \"mixing\"\nlevel = \"file\"\n",
                    "root = { panel = \"editor\" }\n[[layout]]\nid = \"deck\"\nname = \"My deck\"\nlevel = \"file\"\n",
                    "root = { row = [ { panel = \"editor\" }, { panel = \"log\" } ] }\n");
    assert(orpheo::config_read(config, local[..], "orpheo.toml", notes) && notes.len == 0);
    assert(config.start_file[..] == "stage");
    let count = orpheo::config_layout_count(config, orpheo::Level.File);
    assert(count == orpheo::level_layout_count(orpheo::Level.File) + 1);
    let mixing = orpheo::config_layout(config, orpheo::Level.File, count - 1);
    assert(mixing.id[..] == "mixing" && mixing.nodes.len == 1);
    // The deck preset is replaced in its place (after Stage).
    let deck = orpheo::config_layout(config, orpheo::Level.File, 1);
    assert(deck.name[..] == "My deck" && deck.nodes.len == 3);
    assert(orpheo::config_theme(config, loon::ColorProfile.TrueColor).accent == 0x38bdf8);
}

fn shows(model: orpheo::Model&, text: const u8[:]) -> bool {
    let screen = check::screen(model, 160, 45);
    return check::shown(screen[..], text);
}

// The reducer: start layouts, F3 through the user's layouts, hidden panels, rules and the theme; a broken file
// changes nothing; Ctrl+R and a changed file read again.
fn in_use() {
    let home = check::scratch("config-in-use-user");
    let user = str(home[..], "/config.toml");
    let workspace = check::scratch("config-in-use");
    check::write(workspace[..], "a.strudel", PATTERNS);
    assert(write_file(user[..], EXAMPLE[..]));
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    model.config_path.append(user[..]);
    orpheo::start(model, workspace[..], orpheo::null_caps());
    orpheo::settle(model, host);
    assert(model.config_loaded && model.theme.accent == 0x38bdf8);
    assert(!check::log_has(model, "config.toml:"));
    model.selected = 0;
    check::press(model, host, check::enter());
    // The File level starts in the user's layout.
    assert(model.level == orpheo::Level.File);
    assert(orpheo::view_layout(model).id[..] == "mixing");
    assert(shows(model, "Log · every file"));
    // F3 goes on to the presets and back.
    check::press(model, host, check::escape());
    for i in orpheo::level_layout_count(orpheo::Level.File) {
        check::press(model, host, check::function(3));
        assert(orpheo::view_layout(model).id[..] == orpheo::level_layout(orpheo::Level.File, i).id[..]);
    }
    check::press(model, host, check::function(3));
    assert(orpheo::view_layout(model).id[..] == "mixing");
    // At the Pattern level, bass (pitched) gets the step grid by the rule, and no events table.
    check::press(model, host, check::function(5));
    var now: i64 = 1000000000;
    fn play(frames: i64) {
        for i in frames {
            now += 33333333;
            orpheo::tick(model, host, now);
        }
    }
    play(40);
    check::press(model, host, check::right());
    check::press(model, host, check::enter());
    assert(model.level == orpheo::Level.Pattern);
    play(40);
    let mask = orpheo::view_panels(model);
    assert((mask & orpheo::panel_bit(orpheo::PanelKind.StepGrid)) != 0);
    assert((mask & orpheo::panel_bit(orpheo::PanelKind.EventsTable)) == 0);
    assert((mask & orpheo::panel_bit(orpheo::PanelKind.PianoRoll)) != 0);
    // A broken file: noted with its line, and the configuration in use stays.
    assert(write_file(user[..], "[theme\n"));
    orpheo::config_poll(model, host);
    assert(check::log_has(model, "config.toml:1: expected ']'"));
    assert(model.theme.accent == orpheo::Theme { .. }.accent);
    // The broken file is ignored whole: the built-in configuration is in use, the level keeps a layout it has.
    assert((orpheo::view_panels(model) & orpheo::panel_bit(orpheo::PanelKind.EventsTable)) != 0);
    // A workspace file and Ctrl+R.
    assert(write_file(user[..], EXAMPLE[..]));
    check::write(workspace[..], "orpheo.toml", "[panel.step-grid]\nhidden = true\nsize = 3\n");
    check::press(model, host, check::ctrl('r'));
    assert(check::log_has(model, "configuration read"));
    assert(check::log_has(model, "orpheo.toml:3: unknown panel setting 'size'"));
    assert((orpheo::view_panels(model) & orpheo::panel_bit(orpheo::PanelKind.StepGrid)) == 0);
    assert(model.theme.accent == 0x38bdf8);
    // Polling without a change reads nothing.
    let entries = model.log.len;
    orpheo::config_poll(model, host);
    assert(model.log.len == entries);
}

fn key_of(text: const u8[:]) -> orpheo::Binding, const u8[:] {
    var b = orpheo::Binding { command: orpheo::Command.None, code: loon_terminal::KeyCode.Character };
    let problem = orpheo::parse_key(text, b);
    return b, problem;
}

fn press(code: loon_terminal::KeyCode, scalar: i64 = 0, control: bool = false, alt: bool = false, shift: bool = false,
         number: i32 = 0) -> loon_terminal::Key {
    return loon_terminal::Key { code, scalar, number, loon_terminal::Modifiers { shift, alt, control, false } };
}

// [keys]: key names, actions, conflicts with their lines, and the hint line.
fn keys() {
    var b, problem = key_of("Ctrl+S");
    assert(problem.len == 0 && b.control && b.code == loon_terminal::KeyCode.Character && b.scalar == 's');
    b, problem = key_of("ctrl+shift+enter");
    assert(problem.len == 0 && b.control && b.shift && b.code == loon_terminal::KeyCode.Enter);
    b, problem = key_of("Ctrl++");
    assert(problem.len == 0 && b.control && b.scalar == '+');
    b, problem = key_of("F12");
    assert(problem.len == 0 && b.code == loon_terminal::KeyCode.Function && b.number == 12);
    b, problem = key_of("Alt+PgDn");
    assert(problem.len == 0 && b.alt && b.code == loon_terminal::KeyCode.PageDown);
    for bad in ["", "Hyper+S", "F13", "Ctrl+Banana", "Shift+m", "Ctrl+"] {
        b, problem = key_of(bad);
        assert(problem.len > 0);
    }
    for name in ["Ctrl+Enter", "Alt+M", "F5", "Shift+Tab", "Ctrl+.", "m", "Space", "Left"] {
        b, problem = key_of(name);
        var back: u8[>..] = [];
        orpheo::key_name(b, back);
        assert(problem.len == 0 && back[..] == name);
    }

    var config = orpheo::Config { .. };
    var notes: u8[>..] = [];
    let text = str("[keys]\n",
                   "evaluate = \"Ctrl+E\"\n",               // 2
                   "save = [\"Ctrl+W\", \"F9\"]\n",           // 3
                   "hush = \"Ctrl+W\"\n",                   // 4: taken from save
                   "find = \"F3\"\n",                       // 5: F3 was next-layout
                   "quit = \"q\"\n",                        // 6: plain key for an action that works while typing
                   "mute = [\"x\", \"Alt+X\"]\n",             // 7
                   "solo = \"Ctrl+Nope\"\n",                // 8: unknown key, solo keeps its keys
                   "dance = \"F11\"\n",                     // 9
                   "tempo = []\n",                          // 10
                   "new-file = \"Ctrl+Z\"\n");               // 11: the editor's undo
    assert(orpheo::config_read(config, text[..], "config.toml", notes));
    assert(has(notes[..], "config.toml:4: Ctrl+W is also save (line 3); it is hush now\n"));
    assert(has(notes[..], "config.toml:5: F3 was next-layout by default; it is find now\n"));
    assert(has(notes[..], "config.toml:6: q cannot be quit: it works while typing"));
    assert(has(notes[..], "config.toml:8: 'Ctrl+Nope': unknown key name"));
    assert(has(notes[..], "config.toml:8: solo keeps its keys"));
    assert(has(notes[..], "config.toml:9: unknown action 'dance'"));
    assert(has(notes[..], "config.toml:10: tempo has no key now"));
    assert(has(notes[..], "config.toml:11: Ctrl+Z is the editor's own key"));
    let bindings = orpheo::config_bindings(config);
    assert(orpheo::command_in(bindings, press(loon_terminal::KeyCode.Character, 'e', true), true) == orpheo::Command.Evaluate);
    assert(orpheo::command_in(bindings, press(loon_terminal::KeyCode.Enter, 0, true), true) == orpheo::Command.None);
    assert(orpheo::command_in(bindings, press(loon_terminal::KeyCode.Character, 'w', true)) == orpheo::Command.Hush);
    assert(orpheo::command_in(bindings, press(loon_terminal::KeyCode.Function, 0, false, false, false, 9)) == orpheo::Command.Save);
    assert(orpheo::command_in(bindings, press(loon_terminal::KeyCode.Function, 0, false, false, false, 3)) == orpheo::Command.Find);
    assert(orpheo::command_in(bindings, press(loon_terminal::KeyCode.Character, 'q', true)) == orpheo::Command.None);
    // A plain key of an action outside the editor works only outside it; with Alt everywhere.
    assert(orpheo::command_in(bindings, press(loon_terminal::KeyCode.Character, 'x'), false) == orpheo::Command.Mute);
    assert(orpheo::command_in(bindings, press(loon_terminal::KeyCode.Character, 'x'), true) == orpheo::Command.None);
    assert(orpheo::command_in(bindings, press(loon_terminal::KeyCode.Character, 'x', false, true), true) == orpheo::Command.Mute);
    assert(orpheo::command_in(bindings, press(loon_terminal::KeyCode.Character, 's'), false) == orpheo::Command.Solo);
    // A workspace file binds over the user's.
    notes.clear();
    assert(orpheo::config_read(config, "[keys]\nevaluate = \"F8\"\n", "orpheo.toml", notes) && notes.len == 0);
    assert(orpheo::command_in(orpheo::config_bindings(config), press(loon_terminal::KeyCode.Character, 'e', true), true)
           == orpheo::Command.None);

    // In use: the hint line names the user's keys, and the keys work.
    let home = check::scratch("config-keys-user");
    let user = str(home[..], "/config.toml");
    let workspace = check::scratch("config-keys");
    check::write(workspace[..], "a.strudel", PATTERNS);
    assert(write_file(user[..], "[keys]\nevaluate = \"Ctrl+E\"\nmute = [\"x\", \"Alt+X\"]\nsave = \"F9\"\n"));
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    model.config_path.append(user[..]);
    orpheo::start(model, workspace[..], orpheo::null_caps());
    orpheo::settle(model, host);
    model.selected = 0;
    check::press(model, host, check::enter());
    assert(model.level == orpheo::Level.File && orpheo::editing(model));
    assert(shows(model, "Ctrl+E play") && shows(model, "F9 save") && !shows(model, "Ctrl+Enter"));
    // The help list names them too.
    check::press(model, host, check::function(1));
    assert(shows(model, "X or Alt+X") && shows(model, "Ctrl+E"));
    check::press(model, host, check::escape());
    check::press(model, host, check::escape());
    assert(shows(model, "X mute"));
    check::press(model, host, check::char('x'));
    assert(check::log_has(model, "mute"));
}

fn main() {
    round_trip();
    keys();
    example();
    mistakes();
    layers();
    in_use();
    print("config: ok\n");
}
