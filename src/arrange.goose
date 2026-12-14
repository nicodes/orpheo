namespace orpheo;

import loon;
import std;

// The layout mode: the user rearranges the current level's layout in the app. F4 enters and leaves it. The mode
// works on a copy of the layout shown (`Model.arrange`); every change goes through the reducer, can be undone, and
// stays in use for the level when the mode is left, until it is saved (s) as a named layout or F3 moves on. Saved
// layouts go to `layouts.toml`, a file Orpheo owns next to the user's configuration file; the user's own file is never
// rewritten, so its comments are never lost.
//
// A cell is a node of the layout tree: usually a panel, or with `a` the split around it. An automatic Pattern layout
// stays automatic until the first change to its tree, which turns it into a fixed tree of what it showed.

let MAX_UNDO = 24;
let LAYOUTS_FILE = "layouts.toml";

// What the panel picker chooses for: the selected cell, or a new cell beside it (which goes again if the picker is
// cancelled).
enum PickFor { Cell, NewCell }

// One step of undo: the working layout, the cell, and the current pattern's pins and hides.
struct ArrangeStep {
    layout:    Layout                         = Layout { .. },
    cell:      i64                            = 0,
    session:   i64                            = -1,
    overrides: PanelOverride[..MAX_OVERRIDES] = [],
}

// What the mode shows about a cell: its rectangle (the leaves of its subtree that are placed, together), or none.
fn arrange_rect(placement: const Placement&, layout: const Layout&, cell: i64) -> loon::Rect, bool {
    if cell < 0 || cell >= layout.nodes.len { return loon::Rect { .. }, false; }
    let end = subtree_end(layout, cell);
    var found = false;
    var x0: i32 = 0;
    var y0: i32 = 0;
    var x1: i32 = 0;
    var y1: i32 = 0;
    for p in placement.leaves {
        if p.node < cell || p.node >= end { continue; }
        let r = p.rect;
        if !found {
            x0 = r.x; y0 = r.y; x1 = r.x + r.width; y1 = r.y + r.height;
            found = true;
        } else {
            x0 = min(x0, r.x); y0 = min(y0, r.y); x1 = max(x1, r.x + r.width); y1 = max(y1, r.y + r.height);
        }
    }
    return loon::Rect { x0, y0, x1 - x0, y1 - y0 }, found;
}

// The placed leaf of `cell`'s subtree (the cell itself when it is a placed leaf), or -1.
fn detail_placed_in(placement: const Placement&, layout: const Layout&, cell: i64) -> i64 {
    if cell < 0 || cell >= layout.nodes.len { return -1; }
    let end = subtree_end(layout, cell);
    for i in placement.leaves.len {
        let n = placement.leaves[i].node;
        if n >= cell && n < end { return i; }
    }
    return -1;
}

// Enters the layout mode on the layout shown.
fn arrange_enter(model: Model&) {
    let slot = detail_level_slot(model.level);
    model.arrange = if model.edited_on[slot] { model.edited[slot] } else { config_layout(model.config, model.level, model.layouts[slot]) };
    model.arranging = true;
    model.arrange_changed = model.edited_on[slot];
    model.arrange_undo.clear();
    model.arrange_mark = -1;
    model.arrange_drag = -1;
    model.arrange_cell = 0;
    var placement = Placement { .. };
    if solve_view(model, placement) && placement.leaves.len > 0 {
        model.arrange_cell = placement.leaves[0].node;
        for p in placement.leaves { if p.panel == model.focus { model.arrange_cell = p.node; break; } }
    }
    log_add(model, LogLevel.Info, "layout mode: arrows select a cell, r and b split it, Enter chooses its panel, s saves, F4 or Esc leaves");
    if model.log.len > 0 { model.log[model.log.len - 1].instruction = true; }
}

// Leaves the layout mode. A changed layout stays in use for this level until it is saved or F3 moves on.
fn arrange_leave(model: Model&) {
    if !model.arranging { return; }
    let slot = detail_level_slot(model.level);
    model.arranging = false;
    model.arrange_drag = -1;
    model.arrange_mark = -1;
    if model.arrange_changed {
        model.edited[slot] = model.arrange;
        model.edited_on[slot] = true;
        log_add(model, LogLevel.Info, "the changed layout stays in use until F3; F4 then s saves it");
    }
    var placement = Placement { .. };
    if solve_view(model, placement) {
        let shown = view_layout(model);
        let i = detail_placed_in(placement, shown, model.arrange_cell);
        if i >= 0 { model.focus = placement.leaves[i].panel; }
    }
    detail_fix_focus(model, model.focus);
}

// Saves an undo step, and turns an automatic layout into the fixed tree it shows, before a change to the tree.
fn detail_arrange_step(model: Model&, tree: bool) {
    var step = ArrangeStep { layout: model.arrange, cell: model.arrange_cell, session: model.current, .. };
    if model.current >= 0 { step.overrides = model.sessions[model.current].overrides; }
    if model.arrange_undo.len >= MAX_UNDO { remove_at(model.arrange_undo, 0); }
    model.arrange_undo.push(step);
    model.arrange_changed = true;
    if tree && model.arrange.automatic {
        let shown = view_layout(model);
        let id = model.arrange.id;
        let name = model.arrange.name;
        model.arrange = shown;
        model.arrange.automatic = false;
        model.arrange.id = id;
        model.arrange.name = name;
    }
}

fn arrange_undo(model: Model&) {
    if model.arrange_undo.len == 0 {
        log_add(model, LogLevel.Info, "nothing to undo in the layout");
        return;
    }
    let step = model.arrange_undo.pop();
    model.arrange = step.layout;
    model.arrange_cell = step.cell;
    if step.session >= 0 && step.session == model.current { model.sessions[model.current].overrides = step.overrides; }
    if model.arrange_undo.len == 0 {
        let slot = detail_level_slot(model.level);
        model.arrange_changed = model.edited_on[slot];
    }
    detail_arrange_settle(model);
}

// Keeps the selected cell on a node that is shown.
fn detail_arrange_settle(model: Model&) {
    var placement = Placement { .. };
    if !solve_view(model, placement) || placement.leaves.len == 0 { return; }
    let layout = view_layout(model);
    model.arrange_cell = clamp(model.arrange_cell, 0, layout.nodes.len - 1);
    if detail_placed_in(placement, layout, model.arrange_cell) >= 0 { return; }
    // The nearest shown leaf by node order.
    var best = placement.leaves[0].node as i64;
    for p in placement.leaves { if abs(p.node - model.arrange_cell) < abs(best - model.arrange_cell) { best = p.node; } }
    model.arrange_cell = best;
}

// The shown leaf nearest the selected cell in a direction (dx, dy), as a node index, or -1.
// WORKAROUND (Loon): Loon has no focus ring or spatial focus movement between areas of a screen, so Orpheo moves the
// selection itself, from the placed rectangles.
fn detail_arrange_neighbour(model: const Model&, dx: i32, dy: i32) -> i64 {
    var placement = Placement { .. };
    if !solve_view(model, placement) { return -1; }
    let layout = view_layout(model);
    let from, found = arrange_rect(placement, layout, model.arrange_cell);
    if !found { return -1; }
    let cx = from.x * 2 + from.width;
    let cy = from.y * 2 + from.height;
    var best = -1;
    var best_score: i64 = 0;
    for p in placement.leaves {
        let r = p.rect;
        if p.node >= model.arrange_cell && (p.node) < subtree_end(layout, model.arrange_cell) { continue; }
        // Entirely on that side of the cell.
        let beyond = if dx > 0 { r.x >= from.x + from.width } else if dx < 0 { r.x + r.width <= from.x }
                     else if dy > 0 { r.y >= from.y + from.height } else { r.y + r.height <= from.y };
        if !beyond { continue; }
        let px = r.x * 2 + r.width;
        let py = r.y * 2 + r.height;
        let along = if dx != 0 { abs(px - cx) } else { abs(py - cy) };
        let across = if dx != 0 { abs(py - cy) } else { abs(px - cx) };
        let score = (along + across * 2) as i64;
        if best < 0 || score < best_score { best = p.node; best_score = score; }
    }
    return best;
}

fn arrange_select(model: Model&, dx: i32, dy: i32) {
    let next = detail_arrange_neighbour(model, dx, dy);
    if next >= 0 { model.arrange_cell = next; }
}

// Tab order: the shown leaves, in order.
fn arrange_cycle(model: Model&, forward: bool) {
    var placement = Placement { .. };
    if !solve_view(model, placement) || placement.leaves.len == 0 { return; }
    let count = placement.leaves.len;
    var at = -1;
    for i in count { if placement.leaves[i].node == model.arrange_cell { at = i; } }
    at = if at < 0 { 0 } else if forward { (at + 1) % count } else { (at + count - 1) % count };
    model.arrange_cell = placement.leaves[at].node;
}

// Selects the split around the cell; on a split, Enter goes back to its first shown leaf.
fn arrange_outward(model: Model&) {
    let layout = view_layout(model);
    let p = parent_of(layout, model.arrange_cell);
    if p < 0 { log_add(model, LogLevel.Info, "this cell is the whole layout"); return; }
    model.arrange_cell = p;
}

fn arrange_inward(model: Model&) {
    var placement = Placement { .. };
    if !solve_view(model, placement) { return; }
    let shown = view_layout(model);
    let i = detail_placed_in(placement, shown, model.arrange_cell);
    if i >= 0 { model.arrange_cell = placement.leaves[i].node; }
}

fn detail_cell_is_leaf(model: const Model&) -> bool {
    let layout = view_layout(model);
    return model.arrange_cell >= 0 && model.arrange_cell < layout.nodes.len && is_leaf(layout.nodes[model.arrange_cell]);
}

// Splits the cell: a new cell beside it, to the right (`Row`) or below (`Column`), whose panel the picker chooses.
fn arrange_split(model: Model&, axis: SplitAxis) {
    detail_arrange_step(model, true);
    let at = model.arrange_cell;
    let p = parent_of(model.arrange, at);
    let same = p >= 0 && split_axis(model.arrange.nodes[p]) == axis;
    let end = subtree_end(model.arrange, at);
    if !layout_insert(model.arrange, at, PanelKind.Log, axis, true) {
        model.arrange_undo.pop();
        log_add(model, LogLevel.Warning, "the layout is full (40 cells and splits at most)");
        return;
    }
    model.arrange_cell = if same { end } else { end + 1 };
    detail_open_picker(model, PickFor.NewCell);
}

fn detail_open_picker(model: Model&, purpose: PickFor) {
    model.pick_for = purpose;
    model.pick_selected = 0;
    field_set(model.prompt, "");
    model.dialog = Dialog.Picker;
}

fn arrange_choose(model: Model&) {
    if !detail_cell_is_leaf(model) {
        arrange_inward(model);
        return;
    }
    detail_open_picker(model, PickFor.Cell);
}

// Why a panel cannot be chosen here (empty when it can), and whether it may be chosen all the same: a panel that only
// waits for a trait of the pattern shows once the pattern has it.
fn panel_reason(model: const Model&, kind: PanelKind, out: u8[>..]&) -> bool {
    let info = panel_info(kind);
    if (info.levels & level_bit(model.level)) == 0 {
        format(out, "only at the");
        var first = true;
        for level in [Level.Workspace, Level.File, Level.Pattern] {
            if (info.levels & level_bit(level)) == 0 { continue; }
            format(out, if first { " " } else { " and " }, level_name(level));
            first = false;
        }
        out.append(" level");
        return false;
    }
    let caps = view_caps(model);
    if !caps_cover(caps.telemetry, info.needs) {
        format(out, "the ", if caps.name.len > 0 { caps.name[..] } else { "current" }, " engine does not report what it needs");
        return false;
    }
    if config_panel(model.config, kind).hidden {
        out.append("hidden in the configuration");
        return false;
    }
    if model.level == Level.Pattern {
        let traits = focused_traits(model);
        let t = info.traits;
        if (t & NEEDS_PITCH) != 0 && !traits.pitched { out.append("shows when the pattern plays notes"); return true; }
        if (t & NEEDS_NAMED) != 0 && !traits.named { out.append("shows when the pattern plays named sounds"); return true; }
        if (t & NEEDS_VARYING) != 0 && !any_varying(traits) { out.append("shows when a parameter moves"); return true; }
        if (t & NEEDS_EVENTS) != 0 && !traits.events { out.append("shows when the pattern plays"); return true; }
    }
    return true;
}

// The picker's entries for the filter typed: panels that can be chosen first (those that apply now before those that
// wait for a trait), then the others with their reason.
struct PickEntry {
    kind:   PanelKind = PanelKind.Editor,
    usable: bool      = false,
    reason: u8[..80]  = [],
}

fn picker_entries(model: const Model&, out: PickEntry[..MAX_NODES]&) {
    out.clear();
    let filter = field_text(model.prompt);
    var waiting: PickEntry[..MAX_NODES] = [];
    var refused: PickEntry[..MAX_NODES] = [];
    for p in PANELS {
        if filter.len > 0 && !detail_contains_folded(p.id, filter) && !detail_contains_folded(p.title, filter) { continue; }
        var reason: u8[>..] = [];
        let usable = panel_reason(model, p.kind, reason);
        var entry = PickEntry { kind: p.kind, usable: usable, .. };
        entry.reason.append(reason[..min(reason.len, 80)]);
        if usable && reason.len == 0 { out.push(entry); } else if usable { waiting.push(entry); } else { refused.push(entry); }
    }
    for e in waiting { out.push(e); }
    for e in refused { out.push(e); }
}

fn detail_fold_byte(c: u8) -> u8 { return if c >= 'A' && c <= 'Z' { c + 32 } else { c }; }

fn detail_contains_folded(text: const u8[:], part: const u8[:]) -> bool {
    if part.len > text.len { return false; }
    for i in text.len - part.len + 1 {
        var all = true;
        for k in part.len { if detail_fold_byte(text[i + k]) != detail_fold_byte(part[k]) { all = false; break; } }
        if all { return true; }
    }
    return false;
}

// A key in the picker: typing filters, Up and Down choose, Enter takes a panel, Esc cancels.
fn picker_key(model: Model&, event: loon_terminal::Event, key: loon_terminal::Key, payload: const u8[:]) {
    var entries: PickEntry[..MAX_NODES] = [];
    picker_entries(model, entries);
    match key.code {
        Escape => {
            model.dialog = Dialog.None;
            // A new cell whose panel was never chosen goes again.
            if model.pick_for == PickFor.NewCell { arrange_undo(model); }
            return;
        },
        Up => { model.pick_selected = max(0, model.pick_selected - 1); return; },
        Down => { model.pick_selected = min(max(0, entries.len - 1), model.pick_selected + 1); return; },
        PageUp => { model.pick_selected = max(0, model.pick_selected - 8); return; },
        PageDown => { model.pick_selected = min(max(0, entries.len - 1), model.pick_selected + 8); return; },
        Enter => {
            if entries.len == 0 { return; }
            let e = entries[clamp(model.pick_selected, 0, entries.len - 1)];
            if !e.usable {
                log_add(model, LogLevel.Warning, str(panel_info(e.kind).title, " cannot go here: ", e.reason[..]));
                return;
            }
            if model.pick_for == PickFor.Cell { detail_arrange_step(model, true); }
            let at = model.arrange_cell;
            if at >= 0 && at < model.arrange.nodes.len && is_leaf(model.arrange.nodes[at]) {
                model.arrange.nodes[at].kind = NodeKind.Leaf { e.kind };
                model.arrange.nodes[at].option.clear();
            }
            model.dialog = Dialog.None;
            if e.reason.len > 0 { log_add(model, LogLevel.Info, str(panel_info(e.kind).title, ": ", e.reason[..])); }
            detail_arrange_settle(model);
            return;
        },
        _ => {},
    }
    if field_handle(model.prompt, event, payload) { model.pick_selected = 0; }
}

// Grows (+1) or shrinks (-1) the cell: its weight, or its fixed cells.
fn arrange_resize(model: Model&, delta: i32) {
    if model.arrange_cell <= 0 { log_add(model, LogLevel.Info, "the whole layout has no size to change; select a cell inside it"); return; }
    detail_arrange_step(model, true);
    let size = model.arrange.nodes[model.arrange_cell].size;
    let next = match size { Weight w => weight(clamp(w.weight + delta, 1, 1000)), Cells c => cells(clamp(c.cells + delta, 1, 1000)) };
    layout_resize(model.arrange, model.arrange_cell, next);
}

// Switches the cell between a weight and a fixed size (the cells it has now).
fn arrange_fixed(model: Model&) {
    if model.arrange_cell <= 0 { return; }
    var placement = Placement { .. };
    if !solve_view(model, placement) { return; }
    let layout = view_layout(model);
    let rect, found = arrange_rect(placement, layout, model.arrange_cell);
    let p = parent_of(layout, model.arrange_cell);
    detail_arrange_step(model, true);
    let along = if p >= 0 && split_axis(model.arrange.nodes[p]) == SplitAxis.Row { rect.width } else { rect.height };
    let size = model.arrange.nodes[model.arrange_cell].size;
    match size {
        Weight => { layout_resize(model.arrange, model.arrange_cell, cells(if found { max(1, along) } else { 5 })); },
        Cells => { layout_resize(model.arrange, model.arrange_cell, weight(1)); },
    }
}

// Swaps the cell's panel with the neighbour's in a direction; the selection goes with the panel.
fn arrange_swap(model: Model&, dx: i32, dy: i32) {
    if !detail_cell_is_leaf(model) { log_add(model, LogLevel.Info, "select a panel to swap it"); return; }
    let other = detail_arrange_neighbour(model, dx, dy);
    if other < 0 { return; }
    detail_arrange_step(model, true);
    layout_swap(model.arrange, model.arrange_cell, other);
    model.arrange_cell = other;
}

// Marks the cell to move, or moves the marked cell beside this one (after it, along the split it is in).
fn arrange_move(model: Model&) {
    if !detail_cell_is_leaf(model) { log_add(model, LogLevel.Info, "select a panel to move it"); return; }
    if model.arrange_mark < 0 || model.arrange_mark == model.arrange_cell {
        model.arrange_mark = if model.arrange_mark == model.arrange_cell { -1 } else { model.arrange_cell };
        if model.arrange_mark >= 0 { log_add(model, LogLevel.Info, "select where it goes and press m again; Esc cancels"); }
        return;
    }
    detail_arrange_step(model, true);
    let mark = model.arrange_mark;
    let target = model.arrange_cell;
    model.arrange_mark = -1;
    if mark >= model.arrange.nodes.len || !is_leaf(model.arrange.nodes[mark]) { return; }
    let moving = model.arrange.nodes[mark];
    let p = parent_of(model.arrange, target);
    let axis = if p >= 0 { split_axis(model.arrange.nodes[p]) } else { SplitAxis.Row };
    let end = subtree_end(model.arrange, target);
    let same = p >= 0;
    for &n in model.arrange.nodes { n.tag = 0; }
    model.arrange.nodes[mark].tag = 1;
    if !layout_insert(model.arrange, target, leaf_panel(moving), axis, true, moving.size) {
        arrange_undo(model);
        log_add(model, LogLevel.Warning, "the layout is full (40 cells and splits at most)");
        return;
    }
    let added = if same { end } else { end + 1 };
    model.arrange.nodes[added].option = moving.option;
    model.arrange.nodes[added].tag = 2;
    for i in model.arrange.nodes.len {
        if model.arrange.nodes[i].tag == 1 { layout_remove(model.arrange, i); break; }
    }
    for i in model.arrange.nodes.len {
        if model.arrange.nodes[i].tag == 2 { model.arrange_cell = i; }
        model.arrange.nodes[i].tag = 0;
    }
}

fn arrange_remove(model: Model&) {
    if model.arrange_cell <= 0 {
        log_add(model, LogLevel.Info, "a layout keeps at least one panel");
        return;
    }
    detail_arrange_step(model, true);
    layout_remove(model.arrange, model.arrange_cell);
    model.arrange_mark = -1;
    detail_arrange_settle(model);
}

// Hides (`pinned` false) or pins the cell's panel for the focused pattern, or takes that back.
fn arrange_override(model: Model&, pinned: bool) {
    if model.level != Level.Pattern || focused_pattern(model) < 0 {
        log_add(model, LogLevel.Info, "hiding and pinning are for one pattern, at the Pattern level; d removes the cell here");
        return;
    }
    if !detail_cell_is_leaf(model) { log_add(model, LogLevel.Info, "select a panel to hide or pin it"); return; }
    let kind = leaf_panel(view_layout(model).nodes[model.arrange_cell]);
    if kind == PanelKind.Editor && !pinned { log_add(model, LogLevel.Info, "the code panel cannot be hidden"); return; }
    detail_arrange_step(model, false);
    let p = focused_pattern(model);
    let s = model.sessions[model.current];
    var already = false;
    for o in s.overrides {
        if o.pattern_key == override_key(s.patterns[p].span) && o.panel == kind && o.pinned == pinned { already = true; }
    }
    set_override(model, p, kind, pinned, already);
    let what = if already { if pinned { "unpinned " } else { "showed " } } else { if pinned { "pinned " } else { "hid " } };
    log_add(model, LogLevel.Info, str(what, panel_info(kind).title, " for this pattern"));
    detail_arrange_settle(model);
}

// Loads the level's next layout into the mode, as F3 does outside it.
fn arrange_next(model: Model&) {
    detail_arrange_step(model, false);
    let slot = detail_level_slot(model.level);
    model.edited_on[slot] = false;
    model.layouts[slot] = (model.layouts[slot] + 1) % config_layout_count(model.config, model.level);
    model.arrange = config_layout(model.config, model.level, model.layouts[slot]);
    log_add(model, LogLevel.Info, str("layout: ", model.arrange.name[..]));
    detail_arrange_settle(model);
}

fn arrange_save_prompt(model: Model&) {
    if model.config_path.len == 0 {
        log_add(model, LogLevel.Warning, "no configuration folder: set XDG_CONFIG_HOME or HOME, or start with --config PATH");
        return;
    }
    field_set(model.prompt, model.arrange.name[..]);
    model.dialog = Dialog.SaveLayout;
}

// The id a name saves under: lower case, letters, digits and dashes.
fn layout_id_of(name: const u8[:], out: u8[..24]&) {
    out.clear();
    var dash = false;
    for c in name {
        if out.len >= 24 { break; }
        if ascii::is_alnum(c) {
            if dash && out.len > 0 { out.push('-'); }
            dash = false;
            if out.len < 24 { out.push(detail_fold_byte(c)); }
        } else {
            dash = true;
        }
    }
}

// The folder of the user's configuration file, and the file Orpheo saves layouts to in it.
fn layouts_path(model: const Model&) -> u8[>..] {
    var path: u8[>..] = [];
    var end = model.config_path.len;
    while end > 0 && model.config_path[end - 1] != '/' && model.config_path[end - 1] != '\\' { end -= 1; }
    path.append(model.config_path[..end]);
    path.append(LAYOUTS_FILE);
    return path;
}

// The path of configuration file `part` (0 the user's, 1 Orpheo's layouts file, 2 the workspace's); empty when the
// user's configuration has no place.
fn config_file_path(model: const Model&, part: i32) -> u8[>..] {
    if part == 0 { return copy(model.config_path); }
    if part == 1 { return if model.config_path.len > 0 { layouts_path(model) } else { [] }; }
    return join_path(model.workspace[..], WORKSPACE_CONFIG_FILE);
}

// Writes Orpheo's own layouts file again: the layouts and start layouts chosen in layout mode.
fn detail_write_owned(model: Model&) {
    var text: u8[>..] = [];
    format(text, "# Layouts saved in Orpheo's layout mode (F4, then s), and the start layouts chosen there (t).\n",
           "# Orpheo rewrites this file whenever one is, so comments written here are not kept: write your own layouts\n",
           "# in config.toml, next to this file, which Orpheo never rewrites. Orpheo reads this file after config.toml,\n",
           "# and the workspace's orpheo.toml after it; a layout here replaces one of config.toml with the same id and\n",
           "# level, and a start layout here replaces config.toml's.\n");
    var any_start = false;
    for id in model.owned_start { if id.len > 0 { any_start = true; } }
    if any_start {
        text.append("\n[start]\n");
        for level in [Level.Workspace, Level.File, Level.Pattern] {
            let id = model.owned_start[detail_level_slot(level)];
            if id.len == 0 { continue; }
            format(text, level_name(level), " = ");
            toml::write_string(text, id[..]);
            text.push('\n');
        }
    }
    for l in model.owned {
        text.push('\n');
        layout_format(text, l);
    }
    let at = model.effect_text.len;
    model.effect_text.append(text[..]);
    model.effects.push(Effect.WriteLayouts { at, text.len });
}

// Makes the layout being arranged the one its level starts in ("start here"), kept in Orpheo's own layouts file. A
// changed layout is saved first, since a start layout is named by its id.
fn arrange_start_here(model: Model&) {
    if model.arrange_changed {
        log_add(model, LogLevel.Warning, "save the layout first (s): Orpheo starts in a layout by its id");
        return;
    }
    if model.config_path.len == 0 {
        log_add(model, LogLevel.Warning, "there is no place for Orpheo's layouts file: none of the configuration folders is set");
        return;
    }
    let slot = detail_level_slot(model.level);
    model.owned_start[slot].clear();
    model.owned_start[slot].append(model.arrange.id[..]);
    config_set_start(model.config, model.level, model.arrange.id[..]);
    detail_write_owned(model);
    model.start_written = true;
    log_add(model, LogLevel.Info, str("the ", level_name(model.level), " level now starts in '", model.arrange.name[..], "'"));
}

// Saves the working layout as `name`: into Orpheo's own layouts file (every layout saved so far, rewritten), and into
// the configuration in use, where the level then shows it.
fn arrange_save(model: Model&, name: const u8[:]) {
    var id: u8[..24] = [];
    layout_id_of(name, id);
    if id.len == 0 {
        log_add(model, LogLevel.Warning, "a layout's name needs a letter or a digit");
        return;
    }
    var layout = model.arrange;
    layout.id = id;
    layout.name.clear();
    layout.name.append(name[..min(name.len, 24)]);
    layout.level = model.level;
    var replaced = false;
    for i in model.owned.len {
        if model.owned[i].level == layout.level && model.owned[i].id[..] == id[..] {
            model.owned[i] = layout;
            replaced = true;
        }
    }
    if !replaced {
        if model.owned.len >= MAX_USER_LAYOUTS {
            log_add(model, LogLevel.Warning, "layouts.toml holds 16 layouts at most; save over one of them");
            return;
        }
        model.owned.push(layout);
    }
    detail_write_owned(model);
    // In use at once: the configuration gets the layout, and the level shows it.
    config_put_layout(model.config, layout);
    let slot = detail_level_slot(model.level);
    let index = config_layout_index(model.config, model.level, id[..]);
    if index >= 0 { model.layouts[slot] = index; }
    model.edited_on[slot] = false;
    model.arrange = layout;
    model.arrange_changed = false;
    model.arrange_undo.clear();
}

// Mouse: a click selects the cell under it; pressing on the border between two cells and dragging moves that border.
// WORKAROUND (Loon): Loon's split layouts report no borders to hit-test and no drag of a divider, so the border is
// found from the edges of the placed panels (each draws its own frame) and the drag rewrites the split's weights.
fn arrange_mouse(model: Model&, mouse: loon_terminal::Mouse) {
    var placement = Placement { .. };
    if !solve_view(model, placement) { return; }
    let layout = view_layout(model);
    let left = mouse.button == loon_terminal::MouseButton.Left;
    if mouse.action == loon_terminal::MouseAction.Release { model.arrange_drag = -1; return; }
    if mouse.action == loon_terminal::MouseAction.Move && left && model.arrange_drag >= 0 {
        detail_drag_to(model, placement, layout, if model.arrange_drag_row { mouse.x } else { mouse.y });
        return;
    }
    if mouse.action != loon_terminal::MouseAction.Press || !left { return; }
    var under = -1;
    for i in placement.leaves.len { if loon::contains(placement.leaves[i].rect, mouse.x, mouse.y) { under = i; } }
    if under < 0 { return; }
    let r = placement.leaves[under].rect;
    model.arrange_cell = placement.leaves[under].node;
    // On an edge: the border with the leaf beyond it.
    for row in [true, false] {
        let on_far = if row { mouse.x == r.x + r.width - 1 } else { mouse.y == r.y + r.height - 1 };
        let on_near = if row { mouse.x == r.x } else { mouse.y == r.y };
        if !on_far && !on_near { continue; }
        // The leaf on the other side of that edge.
        let probe_x = if row { if on_far { r.x + r.width } else { r.x - 1 } } else { mouse.x };
        let probe_y = if row { mouse.y } else { if on_far { r.y + r.height } else { r.y - 1 } };
        var other = -1;
        for i in placement.leaves.len { if loon::contains(placement.leaves[i].rect, probe_x, probe_y) { other = i; } }
        if other < 0 { continue; }
        let a: i64 = if on_far { placement.leaves[under].node } else { placement.leaves[other].node };
        let b: i64 = if on_far { placement.leaves[other].node } else { placement.leaves[under].node };
        // The split both are in, along this direction, and its two children that meet at the border.
        var s = parent_of(layout, a);
        while s >= 0 && !(b > s && b < subtree_end(layout, s)) { s = parent_of(layout, s); }
        if s < 0 || split_axis(layout.nodes[s]) != (if row { SplitAxis.Row } else { SplitAxis.Column }) { continue; }
        var child = a;
        while parent_of(layout, child) != s { child = parent_of(layout, child); }
        model.arrange_drag = s;
        model.arrange_drag_child = child;
        model.arrange_drag_row = row;
        detail_arrange_step(model, true);
        return;
    }
}

// Moves the border after child `arrange_drag_child` of split `arrange_drag` to `position`: every weighted child of the
// split takes its current length as its weight, so only the two beside the border change.
fn detail_drag_to(model: Model&, placement: const Placement&, layout: const Layout&, position: i32) {
    let s = model.arrange_drag;
    if s < 0 || s >= model.arrange.nodes.len || model.arrange.automatic { return; }
    let row = model.arrange_drag_row;
    var kids: i64[..MAX_NODES] = [];
    for j in s + 1..subtree_end(model.arrange, s) { if model.arrange.nodes[j].depth == model.arrange.nodes[s].depth + 1 { kids.push(j); } }
    var at = -1;
    for k in kids.len { if kids[k] == model.arrange_drag_child { at = k; } }
    if at < 0 { return; }
    // The next child that is shown.
    var next = -1;
    for k in at + 1..kids.len {
        let _r, shown = arrange_rect(placement, layout, kids[k]);
        if shown { next = k; break; }
    }
    if next < 0 { return; }
    let ra, a_shown = arrange_rect(placement, layout, kids[at]);
    let rb, _b_shown = arrange_rect(placement, layout, kids[next]);
    if !a_shown { return; }
    let start = if row { ra.x } else { ra.y };
    let total = if row { rb.x + rb.width - ra.x } else { rb.y + rb.height - ra.y };
    let first:  i64 = clamp(position - start + 1, 3, max(3, total - 3));
    let second: i64 = max(1, total - first);
    for k in kids.len {
        let j = kids[k];
        let r, shown = arrange_rect(placement, layout, j);
        let length = if row { r.width } else { r.height };
        let wanted = if k == at { first } else if k == next { second } else { length as i64 };
        match model.arrange.nodes[j].size {
            Weight => { if shown || k == at || k == next { model.arrange.nodes[j].size = weight(clamp(wanted, 1, 1000) as i32); } },
            Cells => { if k == at || k == next { model.arrange.nodes[j].size = cells(clamp(wanted, 1, 1000) as i32); } },
        }
    }
}

// A key in the layout mode. True when the mode took it.
fn arrange_key(model: Model&, key: loon_terminal::Key) -> bool {
    let shift = key.modifiers.shift;
    match key.code {
        Escape => {
            if model.arrange_mark >= 0 { model.arrange_mark = -1; return true; }
            arrange_leave(model);
            return true;
        },
        Function => {
            if key.number == 4 { arrange_leave(model); return true; }
            if key.number == 3 { arrange_next(model); return true; }
            if key.number == 1 { model.hint_page += 1; return true; }
            return false;
        },
        Left => { if shift { arrange_swap(model, -1, 0); } else { arrange_select(model, -1, 0); } return true; },
        Right => { if shift { arrange_swap(model, 1, 0); } else { arrange_select(model, 1, 0); } return true; },
        Up => { if shift { arrange_swap(model, 0, -1); } else { arrange_select(model, 0, -1); } return true; },
        Down => { if shift { arrange_swap(model, 0, 1); } else { arrange_select(model, 0, 1); } return true; },
        Tab => { arrange_cycle(model, !shift); return true; },
        Enter => { arrange_choose(model); return true; },
        Delete => { arrange_remove(model); return true; },
        Character => {
            if key.modifiers.control {
                if key.scalar == 'z' { arrange_undo(model); return true; }
                return false;
            }
            if key.modifiers.alt { return false; }
            let c = key.scalar;
            if c == 'r' { arrange_split(model, SplitAxis.Row); }
            else if c == 'b' { arrange_split(model, SplitAxis.Column); }
            else if c == 'c' { arrange_choose(model); }
            else if c == '+' || c == '=' { arrange_resize(model, 1); }
            else if c == '-' { arrange_resize(model, -1); }
            else if c == 'f' { arrange_fixed(model); }
            else if c == 'm' { arrange_move(model); }
            else if c == 'd' { arrange_remove(model); }
            else if c == 'h' { arrange_override(model, false); }
            else if c == 'p' { arrange_override(model, true); }
            else if c == 'a' { arrange_outward(model); }
            else if c == 'u' { arrange_undo(model); }
            else if c == 's' { arrange_save_prompt(model); }
            else if c == 't' { arrange_start_here(model); }
            else if c == '?' { model.hint_page += 1; }
            else if c == 'q' { return false; }
            return true;
        },
        _ => {},
    }
    return false;
}
