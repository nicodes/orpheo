// The layout mode, headlessly through the reducer: selecting, splitting with the picker, resizing, swapping, moving,
// removing, hiding and pinning, undo, dragging a border, saving to Orpheo's own layouts file, and leaving with or
// without saving.
import orpheo from "..";
import loon from "nicodes/loon@092f44da10272b4559e34f7d2a803e5a7bbef0f7";
import .support;
import os;
import std;

let PATTERNS = "setcps(0.5)\n\n$: s(\"bd sd\")\n\nbass: note(\"c2 e2 g2\")\n  .lpf(sine.range(200, 900))\n";

fn shows(model: orpheo::Model&, text: const u8[:]) -> bool {
    let screen = check::screen(model, 160, 45);
    return check::shown(screen[..], text);
}

fn kind_at(model: const orpheo::Model&, node: i64) -> orpheo::PanelKind { return orpheo::leaf_panel(model.arrange.nodes[node]); }

fn shift(code: loon_terminal::KeyCode) -> loon_terminal::Event { return check::key(code, 0, false, false, true); }

fn mouse(x: i32, y: i32, action: loon_terminal::MouseAction) -> loon_terminal::Event {
    return loon_terminal::Event.Mouse { loon_terminal::Mouse { x, y, action, loon_terminal::MouseButton.Left, .. } };
}

fn weight_of(model: const orpheo::Model&, node: i64) -> i32 {
    return match model.arrange.nodes[node].size { Weight w => w.weight, Cells => -1 };
}

fn main() {
    let home = check::scratch("arrange-config");
    let config = str(home[..], "/config.toml");
    let directory = check::scratch("arrange");
    check::write(directory, "a.strudel", PATTERNS);
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    model.config_path.append(config[..]);
    orpheo::start(model, directory, orpheo::null_caps());
    orpheo::settle(model, host);
    model.selected = 0;
    check::press(model, host, check::enter());
    check::press(model, host, check::function(5));
    var now: i64 = 1000000000;
    fn play(frames: i64) {
        for i in frames {
            now += 33333333;
            orpheo::tick(model, host, now);
        }
    }
    play(40);
    // The File level starts in Stage; F3 goes on to Deck, the layout these checks rearrange.
    assert(model.level == orpheo::Level.File && orpheo::view_layout(model).id[..] == "stage");
    check::press(model, host, check::function(3));
    assert(orpheo::view_layout(model).id[..] == "deck");
    let text_before = check::text(model);

    // F4 enters on the focused panel, the code.
    check::press(model, host, check::function(4));
    assert(model.arranging && kind_at(model, model.arrange_cell) == orpheo::PanelKind.Editor);
    assert(shows(model, "ARRANGING Deck") && shows(model, "Esc done") && shows(model, "[Code"));
    // Keys belong to the mode: typing does not reach the editor.
    check::press(model, host, check::char('x'));
    assert(check::text(model)[..] == text_before[..]);
    // Arrows select by place, Tab in order.
    check::press(model, host, check::right());
    let right = kind_at(model, model.arrange_cell);
    assert(right == orpheo::PanelKind.PatternStrips || right == orpheo::PanelKind.Spectrum || right == orpheo::PanelKind.Log);
    check::press(model, host, check::left());
    assert(kind_at(model, model.arrange_cell) == orpheo::PanelKind.Editor || kind_at(model, model.arrange_cell) == orpheo::PanelKind.PianoRoll);
    check::press(model, host, check::up());
    let top = kind_at(model, model.arrange_cell);
    assert(top == orpheo::PanelKind.Tempo || top == orpheo::PanelKind.BeatBar || top == orpheo::PanelKind.LevelMeters);
    model.arrange_cell = orpheo::find_leaf(model.arrange, orpheo::PanelKind.Editor);
    let editor = model.arrange_cell;

    // r splits the code to the right; the picker chooses the new cell's panel, filtered by what is typed.
    let nodes = model.arrange.nodes.len;
    check::press(model, host, check::char('r'));
    assert(model.dialog == orpheo::Dialog.Picker && model.pick_for == orpheo::PickFor.NewCell);
    assert(shows(model, "Panel for the new cell"));
    check::type_text(model, host, "sco");
    var entries: orpheo::PickEntry[..orpheo::MAX_NODES] = [];
    orpheo::picker_entries(model, entries);
    assert(entries.len >= 1 && entries[0].kind == orpheo::PanelKind.Scope && entries[0].usable);
    check::press(model, host, check::enter());
    assert(model.dialog == orpheo::Dialog.None && model.arrange.nodes.len == nodes + 2);
    assert(orpheo::split_axis(model.arrange.nodes[editor]) == orpheo::SplitAxis.Row);
    assert(kind_at(model, editor + 1) == orpheo::PanelKind.Editor && kind_at(model, editor + 2) == orpheo::PanelKind.Scope);
    assert(model.arrange_cell == editor + 2 && model.arrange_changed);
    assert(shows(model, "Scope") && shows(model, "(changed, not saved)"));
    // A panel that cannot go here is listed with its reason, and refused.
    check::press(model, host, check::char('c'));
    check::type_text(model, host, "structure");
    orpheo::picker_entries(model, entries);
    assert(entries.len == 1 && !entries[0].usable && entries[0].reason[..] == "only at the pattern level");
    assert(shows(model, "Structure (structure-strip) · only at the pattern level"));
    check::press(model, host, check::enter());
    assert(check::log_has(model, "Structure cannot go here: only at the pattern level"));
    check::press(model, host, check::escape());
    assert(model.dialog == orpheo::Dialog.None && kind_at(model, model.arrange_cell) == orpheo::PanelKind.Scope);
    // Cancelling the picker of a new cell takes the cell away again.
    check::press(model, host, check::char('b'));
    check::press(model, host, check::escape());
    assert(model.arrange.nodes.len == nodes + 2 && kind_at(model, model.arrange_cell) == orpheo::PanelKind.Scope);

    // Size: a weight up and down (never below 1), then fixed cells and back.
    let scope = model.arrange_cell;
    check::press(model, host, check::char('+'));
    assert(weight_of(model, scope) == 2 && shows(model, "Scope · w2"));
    check::press(model, host, check::char('-'));
    check::press(model, host, check::char('-'));
    assert(weight_of(model, scope) == 1);
    check::press(model, host, check::char('f'));
    assert(weight_of(model, scope) == -1 && shows(model, " cells]"));
    check::press(model, host, check::char('f'));
    assert(weight_of(model, scope) == 1);

    // Shift+Left swaps the scope with the code; the selection goes with it.
    check::press(model, host, shift(loon_terminal::KeyCode.Left));
    assert(kind_at(model, editor + 1) == orpheo::PanelKind.Scope && kind_at(model, editor + 2) == orpheo::PanelKind.Editor);
    assert(model.arrange_cell == editor + 1);

    // m marks the scope, m on the log moves it there (after the log, in the log's column).
    check::press(model, host, check::char('m'));
    assert(model.arrange_mark == editor + 1 && shows(model, "to move"));
    model.arrange_cell = orpheo::find_leaf(model.arrange, orpheo::PanelKind.Log);
    check::press(model, host, check::char('m'));
    let moved = orpheo::find_leaf(model.arrange, orpheo::PanelKind.Scope);
    let log = orpheo::find_leaf(model.arrange, orpheo::PanelKind.Log);
    assert(model.arrange_mark == -1 && moved == log + 1 && model.arrange_cell == moved);
    assert(orpheo::parent_of(model.arrange, moved) == orpheo::parent_of(model.arrange, log));
    assert(orpheo::layout_valid(model.arrange));
    // The code's split had one child left, so it went and the code took its place.
    assert(orpheo::is_leaf(model.arrange.nodes[editor]) && kind_at(model, editor) == orpheo::PanelKind.Editor);

    // d removes a cell; the root stays; u undoes, step by step.
    check::press(model, host, check::char('d'));
    assert(orpheo::find_leaf(model.arrange, orpheo::PanelKind.Scope) < 0);
    let selected = model.arrange_cell;
    model.arrange_cell = 0;
    check::press(model, host, check::char('d'));
    assert(check::log_has(model, "a layout keeps at least one panel"));
    model.arrange_cell = selected;
    check::press(model, host, check::char('u'));
    assert(orpheo::find_leaf(model.arrange, orpheo::PanelKind.Scope) == moved);
    check::press(model, host, check::ctrl('z'));
    assert(orpheo::find_leaf(model.arrange, orpheo::PanelKind.Scope) == editor + 1);
    // a selects the split around the cell; Enter goes back in.
    model.arrange_cell = orpheo::find_leaf(model.arrange, orpheo::PanelKind.Log);
    check::press(model, host, check::char('a'));
    assert(!orpheo::is_leaf(model.arrange.nodes[model.arrange_cell]));
    check::press(model, host, check::enter());
    assert(orpheo::is_leaf(model.arrange.nodes[model.arrange_cell]));

    // Dragging the border between the left and the right columns with the mouse.
    var placement = orpheo::Placement { .. };
    assert(orpheo::solve_view(model, placement));
    let left_column = orpheo::parent_of(model.arrange, orpheo::find_leaf(model.arrange, orpheo::PanelKind.PianoRoll));
    let right_column = orpheo::parent_of(model.arrange, orpheo::find_leaf(model.arrange, orpheo::PanelKind.Log));
    // The piano roll's right edge is the border between the two columns.
    let roll = placement.leaves[orpheo::placed_index(placement, orpheo::PanelKind.PianoRoll)].rect;
    let border = roll.x + roll.width - 1;
    check::press(model, host, mouse(border, roll.y + 1, loon_terminal::MouseAction.Press));
    assert(model.arrange_drag >= 0 && kind_at(model, model.arrange_cell) == orpheo::PanelKind.PianoRoll);
    check::press(model, host, mouse(border - 20, roll.y + 1, loon_terminal::MouseAction.Move));
    check::press(model, host, mouse(border - 20, roll.y + 1, loon_terminal::MouseAction.Release));
    assert(model.arrange_drag == -1);
    assert(orpheo::solve_view(model, placement));
    let after = placement.leaves[orpheo::placed_index(placement, orpheo::PanelKind.PianoRoll)].rect;
    if after.x + after.width - 1 != border - 20 { print(str("drag: ", border, " -> ", after.x + after.width - 1, "\n")[..]); }
    assert(after.x + after.width - 1 == border - 20);
    assert(weight_of(model, left_column) > 0 && weight_of(model, right_column) > weight_of(model, left_column));
    // One undo takes the whole drag back.
    check::press(model, host, check::char('u'));
    assert(orpheo::solve_view(model, placement));
    assert(placement.leaves[orpheo::placed_index(placement, orpheo::PanelKind.PianoRoll)].rect.x + roll.width - 1 == border);

    // s saves under a name, to Orpheo's own file next to config.toml, and the level shows it.
    check::press(model, host, check::char('s'));
    assert(model.dialog == orpheo::Dialog.SaveLayout && orpheo::field_text(model.prompt) == "Deck");
    orpheo::field_set(model.prompt, "My mix");
    check::press(model, host, check::enter());
    let saved = check::read(home, "layouts.toml");
    assert(check::has(saved[..], "id = \"my-mix\"\nname = \"My mix\"\nlevel = \"file\"\n"));
    assert(check::has(saved[..], "{ panel = \"scope\", weight = 1 }"));
    assert(check::has(saved[..], "Orpheo rewrites this file"));
    assert(!file_exists(config[..]));
    assert(check::log_has(model, "saved layout 'My mix' (id my-mix) to "));
    assert(check::log_has(model, "your config.toml is not touched"));
    assert(!model.arrange_changed && shows(model, "ARRANGING My mix") && !shows(model, "not saved"));
    check::press(model, host, check::escape());
    assert(!model.arranging && orpheo::view_layout(model).id[..] == "my-mix" && !model.edited_on[1]);
    // It reads back, and is kept apart as Orpheo's own.
    orpheo::config_poll(model, host);
    assert(model.owned.len == 1 && orpheo::view_layout(model).id[..] == "my-mix");
    // A second save keeps the first in the file.
    check::press(model, host, check::function(4));
    model.arrange_cell = orpheo::find_leaf(model.arrange, orpheo::PanelKind.Scope);
    check::press(model, host, check::char('d'));
    check::press(model, host, check::char('s'));
    orpheo::field_set(model.prompt, "Live!");
    check::press(model, host, check::enter());
    let both = check::read(home, "layouts.toml");
    assert(check::has(both[..], "id = \"my-mix\"") && check::has(both[..], "id = \"live\"\nname = \"Live!\""));
    check::press(model, host, check::escape());

    // Leaving with changes not saved keeps them in use until F3, which drops them.
    check::press(model, host, check::function(4));
    model.arrange_cell = orpheo::find_leaf(model.arrange, orpheo::PanelKind.Log);
    check::press(model, host, check::char('+'));
    check::press(model, host, check::escape());
    assert(model.edited_on[1] && shows(model, "stays in use until F3"));
    check::press(model, host, check::function(3));
    assert(!model.edited_on[1] && check::log_has(model, "the unsaved changes to the layout were dropped"));
    // Round to Deck again (past Stage, the first).
    check::press(model, host, check::function(3));
    assert(orpheo::view_layout(model).id[..] == "deck");

    // t makes the layout being arranged the level's start layout, once it is saved; the hint line names the key.
    check::press(model, host, check::function(4));
    model.arrange_cell = orpheo::find_leaf(model.arrange, orpheo::PanelKind.Log);
    check::press(model, host, check::char('+'));
    check::press(model, host, check::char('t'));
    assert(check::log_has(model, "save the layout first (s)"));
    check::press(model, host, check::char('u'));
    assert(!model.arrange_changed && shows(model, "start here"));
    let wide = check::screen(model, 220, 45);
    assert(check::has(wide[..], "hide/pin: Pattern level"));
    // At 80 columns the hints page: the first page has the most used, ? turns to the next, and Esc done stays.
    fn bottom(width: i32, height: i32) -> u8[>..] {
        let screen = check::screen(model, width, height);
        var at = screen.len - 1;
        while at > 0 && screen[at - 1] != '\n' { at -= 1; }
        var out: u8[>..] = [];
        out.append(screen[at..]);
        return out;
    }
    let page1 = bottom(80, 24);
    assert(check::has(page1[..], "select") && check::has(page1[..], "? more 1/") && check::has(page1[..], "Esc done"));
    assert(!check::has(page1[..], "outer"));
    var seen_outer = false;
    for i in 4 {
        check::press(model, host, check::char('?'));
        let page = bottom(80, 24);
        assert(check::has(page[..], "Esc done"));
        if check::has(page[..], "a outer") { seen_outer = true; }
    }
    assert(seen_outer);
    // Leaving the mode starts the next hint line at its first page.
    check::press(model, host, check::escape());
    check::press(model, host, check::function(4));
    assert(model.hint_page == 0);
    check::press(model, host, check::char('t'));
    assert(check::log_has(model, "the file level now starts in 'Deck'"));
    assert(check::log_has(model, "saved the start layouts to "));
    let started = check::read(home, "layouts.toml");
    assert(check::has(started[..], "[start]\nfile = \"deck\"\n") && check::has(started[..], "id = \"my-mix\""));
    check::press(model, host, check::escape());

    // A fresh start reads both saved layouts.
    var code2 = orpheo::CodeBuffer { .. };
    var prompt2 = orpheo::Field { .. };
    var host2 = orpheo::Host { .. };
    var fresh = orpheo::Model { prompt: prompt2, .. };
    fresh.editors.push(&code2);
    fresh.config_path.append(config[..]);
    orpheo::start(fresh, directory, orpheo::null_caps());
    orpheo::settle(fresh, host2);
    assert(fresh.owned.len == 2);
    assert(orpheo::config_layout_index(fresh.config, orpheo::Level.File, "my-mix") >= 0);
    assert(orpheo::config_layout_index(fresh.config, orpheo::Level.File, "live") >= 0);
    // And starts the File level in the layout chosen with t.
    assert(orpheo::config_start(fresh.config, orpheo::Level.File) == "deck");

    // The Pattern level's automatic layout: h hides a panel for this pattern, p pins it back, u undoes; a change to
    // the tree makes it a fixed tree.
    check::press(model, host, check::right());
    check::press(model, host, check::enter());
    assert(model.level == orpheo::Level.Pattern);
    play(40);
    check::press(model, host, check::function(4));
    assert(model.arrange.automatic);
    let shown = orpheo::view_layout(model);
    var victim = -1;
    for i in shown.nodes.len {
        if orpheo::is_leaf(shown.nodes[i]) && orpheo::leaf_panel(shown.nodes[i]) == orpheo::PanelKind.PianoRoll { victim = i; }
    }
    assert(victim >= 0);
    model.arrange_cell = victim;
    check::press(model, host, check::char('h'));
    assert((orpheo::view_panels(model) & orpheo::panel_bit(orpheo::PanelKind.PianoRoll)) == 0);
    assert(check::log_has(model, "hid Piano roll for this pattern") && model.arrange.automatic);
    check::press(model, host, check::char('u'));
    assert((orpheo::view_panels(model) & orpheo::panel_bit(orpheo::PanelKind.PianoRoll)) != 0);
    model.arrange_cell = victim;
    check::press(model, host, check::char('d'));
    assert(!model.arrange.automatic && orpheo::find_leaf(model.arrange, orpheo::PanelKind.PianoRoll) < 0);
    check::press(model, host, check::char('u'));
    assert(model.arrange.automatic);
    // Hiding is for one pattern: at the File level it says so.
    check::press(model, host, check::escape());
    check::press(model, host, check::escape());
    assert(model.level == orpheo::Level.File);
    check::press(model, host, check::function(4));
    check::press(model, host, check::char('h'));
    assert(check::log_has(model, "hiding and pinning are for one pattern"));
    // The mode at a small terminal: the solver drops what does not fit, as always, and the way out is shown.
    let small = check::screen(model, 80, 24);
    assert(check::has(small[..], "Esc done") && check::has(small[..], "ARRANGING"));
    check::press(model, host, check::function(4));
    assert(!model.arranging);

    // Without a configuration folder, saving says how to get one.
    model.config_path.clear();
    check::press(model, host, check::function(4));
    check::press(model, host, check::char('s'));
    assert(model.dialog == orpheo::Dialog.None && check::log_has(model, "no configuration folder"));
    print("arrange: ok\n");
}
