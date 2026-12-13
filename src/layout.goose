namespace orpheo;

import loon;
import std;

// A screen is a layout: a tree of row and column splits whose leaves are panels. A layout is plain data, in exactly
// the form a user's own layout takes in a configuration file (`layout_format` writes it), and the built-in presets
// (presets.goose) are written in it too.
//
// The tree is held in pre-order with a depth per node, like an indented outline: a split is followed by its
// children, each one level deeper, in order. That form needs no pointers, copies as one value, and maps one to one to
// the nested tables of the file:
//
//     root = { column = [ { panel = "tempo", cells = 3 }, { row = [ ... ], weight = 1 } ] }
//
// A child's size is its share of the split's length: a `weight` shares what fixed children leave, in proportion, and
// `cells` is a fixed number of rows (in a column) or columns (in a row). A leaf may carry one option, whose meaning is
// the panel's own: the parameter a parameter curve draws (`lpf`), or `all` for a log across every file.

let MAX_NODES = 40;
let OPTION_BYTES = 16;

enum SplitAxis { Row, Column }   // Row: children side by side, left to right. Column: stacked, top to bottom.

enum Size { Weight { weight: i32 }, Cells { cells: i32 } }

enum NodeKind { Split { axis: SplitAxis }, Leaf { panel: PanelKind } }

struct LayoutNode {
    depth:  i32      = 0,
    kind:   NodeKind = NodeKind.Leaf { PanelKind.Editor },
    size:   Size     = Size.Weight { 1 },
    option: u8[..16] = [],
    // A mark the layout mode puts on nodes while it moves one; never written to a file.
    tag: i32 = 0,
}

struct Layout {
    id:    u8[..24] = [],
    name:  u8[..24] = [],
    level: Level    = Level.File,
    // Generated from the applicable panels each time instead of read from `nodes` (the Pattern level's preset).
    automatic: bool                    = false,
    nodes:     LayoutNode[..MAX_NODES] = [],
}

fn weight(w: i32) -> Size { return Size.Weight { w }; }
fn cells(n: i32) -> Size { return Size.Cells { n }; }

fn new_layout(id: const u8[:], name: const u8[:], level: Level) -> Layout {
    var layout = Layout { level: level, .. };
    layout.id.append(id);
    layout.name.append(name);
    return layout;
}

// Appends a split or a leaf at `depth`, in pre-order. False when the layout is full.
fn add_split(layout: Layout&, depth: i32, axis: SplitAxis, size: Size = weight(1)) -> bool {
    if layout.nodes.len >= MAX_NODES { return false; }
    layout.nodes.push(LayoutNode { depth: depth, kind: NodeKind.Split { axis }, size: size, .. });
    return true;
}

fn add_leaf(layout: Layout&, depth: i32, panel: PanelKind, size: Size = weight(1), option: const u8[:] = "") -> bool {
    if layout.nodes.len >= MAX_NODES { return false; }
    var node = LayoutNode { depth: depth, kind: NodeKind.Leaf { panel }, size: size, .. };
    node.option.append(option[..min(option.len, OPTION_BYTES)]);
    layout.nodes.push(node);
    return true;
}

fn is_leaf(node: LayoutNode) -> bool { return match node.kind { Leaf => true, Split => false }; }

fn leaf_panel(node: LayoutNode) -> PanelKind { return match node.kind { Leaf l => l.panel, Split => PanelKind.Editor }; }

fn split_axis(node: LayoutNode) -> SplitAxis { return match node.kind { Split s => s.axis, Leaf => SplitAxis.Row }; }

// The index after the last node of `at`'s subtree.
fn subtree_end(layout: const Layout&, at: i64) -> i64 {
    var j = at + 1;
    while j < layout.nodes.len && layout.nodes[j].depth > layout.nodes[at].depth { j += 1; }
    return j;
}

// The split holding `at`, or -1 for the root.
fn parent_of(layout: const Layout&, at: i64) -> i64 {
    var k = at - 1;
    while k >= 0 {
        if layout.nodes[k].depth < layout.nodes[at].depth { return k; }
        k -= 1;
    }
    return -1;
}

fn child_count(layout: const Layout&, at: i64) -> i64 {
    var count = 0;
    let end = subtree_end(layout, at);
    for j in at + 1..end { if layout.nodes[j].depth == layout.nodes[at].depth + 1 { count += 1; } }
    return count;
}

// The index of the leaf showing `panel` (and `option`, when given), or -1.
fn find_leaf(layout: const Layout&, panel: PanelKind, option: const u8[:] = "") -> i64 {
    for i in layout.nodes.len {
        let node = layout.nodes[i];
        if is_leaf(node) && leaf_panel(node) == panel && (option.len == 0 || node.option[..] == option) { return i; }
    }
    return -1;
}

// True when the tree is well formed: one root at depth 0, every other node one level below a split.
fn layout_valid(layout: const Layout&) -> bool {
    if layout.nodes.len == 0 || layout.nodes[0].depth != 0 { return false; }
    for i in 1..layout.nodes.len {
        let p = parent_of(layout, i);
        if p < 0 || is_leaf(layout.nodes[p]) || layout.nodes[i].depth != layout.nodes[p].depth + 1 { return false; }
    }
    return true;
}

// The operations of the in-app layout mode. Each keeps the tree well formed and returns false when it cannot.

// Puts a new leaf beside node `at`, after it or before it along `axis`. When `at`'s split runs along another axis,
// `at` is wrapped in a new split of `axis` holding both.
fn layout_insert(layout: Layout&, at: i64, panel: PanelKind, axis: SplitAxis, after: bool = true,
                 size: Size = weight(1)) -> bool {
    if at < 0 || at >= layout.nodes.len { return false; }
    let p = parent_of(layout, at);
    let depth = layout.nodes[at].depth;
    var node = LayoutNode { depth: depth, kind: NodeKind.Leaf { panel }, size: size, .. };
    if p >= 0 && split_axis(layout.nodes[p]) == axis {
        if layout.nodes.len + 1 > MAX_NODES { return false; }
        insert_at(layout.nodes, if after { subtree_end(layout, at) } else { at }, node);
        return true;
    }
    if layout.nodes.len + 2 > MAX_NODES { return false; }
    let end = subtree_end(layout, at);
    for j in at..end { layout.nodes[j].depth += 1; }
    let wrapped_size = layout.nodes[at].size;
    layout.nodes[at].size = weight(1);
    insert_at(layout.nodes, at, LayoutNode { depth: depth, kind: NodeKind.Split { axis }, size: wrapped_size, .. });
    node.depth = depth + 1;
    insert_at(layout.nodes, if after { end + 1 } else { at + 1 }, node);
    return true;
}

// Removes node `at` and its subtree. A split left with one child is replaced by that child, which takes its size.
// The root cannot be removed.
fn layout_remove(layout: Layout&, at: i64) -> bool {
    if at <= 0 || at >= layout.nodes.len { return false; }
    let p = parent_of(layout, at);
    let end = subtree_end(layout, at);
    for k in end - at { remove_at(layout.nodes, at); }
    if child_count(layout, p) == 1 {
        let child = p + 1;
        let child_end = subtree_end(layout, child);
        layout.nodes[child].size = layout.nodes[p].size;
        for j in child..child_end { layout.nodes[j].depth -= 1; }
        remove_at(layout.nodes, p);
    }
    return true;
}

fn layout_resize(layout: Layout&, at: i64, size: Size) -> bool {
    if at <= 0 || at >= layout.nodes.len { return false; }
    let ok = match size { Weight w => w.weight > 0, Cells c => c.cells > 0 };
    if !ok { return false; }
    layout.nodes[at].size = size;
    return true;
}

// Swaps what two leaves show; their places and sizes stay.
fn layout_swap(layout: Layout&, a: i64, b: i64) -> bool {
    if a < 0 || b < 0 || a >= layout.nodes.len || b >= layout.nodes.len { return false; }
    if !is_leaf(layout.nodes[a]) || !is_leaf(layout.nodes[b]) { return false; }
    let kind = layout.nodes[a].kind;
    let option = layout.nodes[a].option;
    layout.nodes[a].kind = layout.nodes[b].kind;
    layout.nodes[a].option = layout.nodes[b].option;
    layout.nodes[b].kind = kind;
    layout.nodes[b].option = option;
    return true;
}

// Writes a layout in its configuration form: one TOML table, the tree as nested inline tables, one node a line.
fn layout_format(out: u8[>..]&, layout: const Layout&) {
    format(out, "[[layout]]\nid = ");
    toml::write_string(out, layout.id[..]);
    out.append("\nname = ");
    toml::write_string(out, layout.name[..]);
    format(out, "\nlevel = \"", level_name(layout.level), "\"\n");
    if layout.automatic {
        out.append("automatic = true\n");
        return;
    }
    out.append("root = ");
    // The splits still open, innermost last, with the size each writes when it closes.
    var open:       Size[..MAX_NODES] = [];
    var open_depth: i32[..MAX_NODES]  = [];
    fn size_text(size: Size) {
        match size { Weight w => { format(out, "weight = ", w.weight); }, Cells c => { format(out, "cells = ", c.cells); } }
    }
    fn indent(depth: i32) { for k in depth { out.append("  "); } }
    fn close_to(depth: i32) {
        while open_depth.len > 0 && open_depth[open_depth.len - 1] >= depth {
            let d = open_depth.pop();
            out.push('\n');
            indent(d);
            out.append("], ");
            size_text(open.pop());
            out.append(" }");
        }
    }
    for i in layout.nodes.len {
        let node = layout.nodes[i];
        close_to(node.depth);
        if i > 0 {
            if layout.nodes[i - 1].depth >= node.depth { out.push(','); }
            out.push('\n');
            indent(node.depth);
        }
        match node.kind {
            Split s => {
                format(out, "{ ", if s.axis == SplitAxis.Row { "row" } else { "column" }, " = [");
                open.push(node.size);
                open_depth.push(node.depth);
            },
            Leaf l => {
                format(out, "{ panel = \"", panel_info(l.panel).id, "\"");
                if node.option.len > 0 {
                    out.append(", option = ");
                    toml::write_string(out, node.option[..]);
                }
                out.append(", ");
                size_text(node.size);
                out.append(" }");
            },
        }
    }
    close_to(0);
    out.push('\n');
}

// Where each shown leaf of a solved layout goes.
struct Placed {
    node:   i32        = 0,
    panel:  PanelKind  = PanelKind.Editor,
    option: u8[..16]   = [],
    rect:   loon::Rect = loon::Rect { .. },
}

struct Placement {
    leaves: Placed[..MAX_NODES] = [],
}

fn placed_index(placement: const Placement&, panel: PanelKind) -> i64 {
    for i in placement.leaves.len { if placement.leaves[i].panel == panel { return i; } }
    return -1;
}

fn detail_along(rect: loon::Rect, axis: SplitAxis) -> i64 { return if axis == SplitAxis.Row { rect.width } else { rect.height }; }
fn detail_across(rect: loon::Rect, axis: SplitAxis) -> i64 { return if axis == SplitAxis.Row { rect.height } else { rect.width }; }

// Solves a layout for `area`. A leaf is shown when its panel is in `applicable` (a mask of `panel_bit`s) and it gets
// at least the panel's smallest size. Leaves that cannot are dropped and the space closes up: weighted neighbours
// take it. When a split's children do not all fit, the one with the lowest priority goes first (a split counts with
// its highest leaf, and needs only the room that leaf needs, since it can shed the rest). A weighted child never gets
// less than its smallest size while the others can give way. False when no leaf can be shown at all.
//
// LIBRARY GAP (Loon): `loon::split` shares weighted space without a minimum per track, and `loon::arrange`'s `Min`
// has a minimum but no weight, so this does its own arithmetic. A Loon split layout driven by a tree, with weights,
// fixed sizes, minimums and dropping, would replace this function.
fn solve_layout(layout: const Layout&, area: loon::Rect, applicable: u64, out: Placement&) -> bool {
    out.leaves.clear();
    let count = layout.nodes.len;
    if count == 0 || area.width <= 0 || area.height <= 0 { return false; }
    var dead: bool[MAX_NODES] = [false; MAX_NODES];
    // Leaves whose panel does not apply never show.
    for i in count {
        let node = layout.nodes[i];
        if is_leaf(node) && (panel_bit(leaf_panel(node)) & applicable) == 0 { dead[i] = true; }
    }
    var min_w:    i64[MAX_NODES]        = [0; MAX_NODES];
    var min_h:    i64[MAX_NODES]        = [0; MAX_NODES];
    var priority: i64[MAX_NODES]        = [0; MAX_NODES];
    var rects:    loon::Rect[MAX_NODES] = [loon::Rect { .. }; MAX_NODES];
    fn kill(at: i64) { for j in at..subtree_end(layout, at) { dead[j] = true; } }
    for attempt in count + 1 {
        // Bottom up: what each living node needs, and its priority. A split with no living child dies.
        var k = count - 1;
        while k >= 0 {
            let node = layout.nodes[k];
            if is_leaf(node) {
                let info = panel_info(leaf_panel(node));
                min_w[k] = info.min_w;
                min_h[k] = info.min_h;
                priority[k] = info.priority;
            } else if !dead[k] {
                // A split can shed children, so what it cannot do without is its most important child: that child's
                // smallest size (or its fixed cells) along the split, and across it.
                let axis = split_axis(node);
                var best = -1;
                var keep = -1;
                for j in k + 1..subtree_end(layout, k) {
                    if layout.nodes[j].depth != node.depth + 1 || dead[j] { continue; }
                    if priority[j] > best { best = priority[j]; keep = j; }
                }
                if keep < 0 {
                    dead[k] = true;
                } else {
                    let child_along = if axis == SplitAxis.Row { min_w[keep] } else { min_h[keep] };
                    let along = match layout.nodes[keep].size { Cells c => c.cells, Weight => child_along };
                    let across = if axis == SplitAxis.Row { min_h[keep] } else { min_w[keep] };
                    if axis == SplitAxis.Row { min_w[k] = along; min_h[k] = across; } else { min_w[k] = across; min_h[k] = along; }
                }
                priority[k] = best;
            }
            k -= 1;
        }
        if dead[0] { return false; }
        rects[0] = area;
        if area.width < min_w[0] || area.height < min_h[0] {
            if is_leaf(layout.nodes[0]) { return false; }
        }
        // Top down: share each living split among its living children.
        var again = false;
        for i in count {
            if again { break; }
            let node = layout.nodes[i];
            if dead[i] || is_leaf(node) { continue; }
            let axis = split_axis(node);
            let rect = rects[i];
            let length = detail_along(rect, axis);
            let breadth = detail_across(rect, axis);
            var kids: i64[..MAX_NODES] = [];
            for j in i + 1..subtree_end(layout, i) {
                if layout.nodes[j].depth == node.depth + 1 && !dead[j] { kids.push(j); }
            }
            // Drop a child that is too narrow across the split, a fixed child smaller than its panel, or, when the
            // children need more length than there is, the lowest priority child.
            var victim = -1;
            var need = 0;
            for j in kids {
                let child_along = if axis == SplitAxis.Row { min_w[j] } else { min_h[j] };
                let child_across = if axis == SplitAxis.Row { min_h[j] } else { min_w[j] };
                var fixed = false;
                var cells_given = 0;
                match layout.nodes[j].size { Cells c => { fixed = true; cells_given = c.cells; }, Weight => {} }
                need += if fixed { cells_given } else { child_along };
                let misfit = child_across > breadth || (fixed && cells_given < child_along);
                if misfit && (victim < 0 || priority[j] < priority[victim]) { victim = j; }
            }
            if victim < 0 && need > length {
                for j in kids { if victim < 0 || priority[j] < priority[victim] { victim = j; } }
            }
            if victim >= 0 {
                kill(victim);
                again = true;
                break;
            }
            // Fixed children take their cells; weighted ones share the rest by weight, never below their minimum.
            var sizes:   i64[MAX_NODES]  = [0; MAX_NODES];
            var clamped: bool[MAX_NODES] = [false; MAX_NODES];
            var room = length;
            for n in kids.len {
                match layout.nodes[kids[n]].size {
                    Cells c => { sizes[n] = c.cells; clamped[n] = true; room -= c.cells; },
                    Weight => {},
                }
            }
            loop {
                var total = 0;
                var left = room;
                for n in kids.len {
                    match layout.nodes[kids[n]].size {
                        Weight w => { if clamped[n] { left -= sizes[n]; } else { total += max(1, w.weight); } },
                        Cells => {},
                    }
                }
                if total == 0 { break; }
                var carry = 0;
                var changed = false;
                for n in kids.len {
                    match layout.nodes[kids[n]].size {
                        Weight w => {
                            if !clamped[n] {
                                let share = left * max(1, w.weight) + carry;
                                sizes[n] = share / total;
                                carry = share % total;
                            }
                        },
                        Cells => {},
                    }
                }
                for n in kids.len {
                    let j = kids[n];
                    let child_along = if axis == SplitAxis.Row { min_w[j] } else { min_h[j] };
                    if !clamped[n] && sizes[n] < child_along {
                        sizes[n] = child_along;
                        clamped[n] = true;
                        changed = true;
                    }
                }
                if !changed { break; }
            }
            var position: i64 = if axis == SplitAxis.Row { rect.x } else { rect.y };
            for n in kids.len {
                let size = max(0, sizes[n]);
                rects[kids[n]] = if axis == SplitAxis.Row {
                    loon::Rect { position as i32, rect.y, size as i32, rect.height }
                } else {
                    loon::Rect { rect.x, position as i32, rect.width, size as i32 }
                };
                position += size;
            }
        }
        if again { continue; }
        for i in count {
            let node = layout.nodes[i];
            if dead[i] || !is_leaf(node) { continue; }
            let r = rects[i];
            let info = panel_info(leaf_panel(node));
            if r.width < info.min_w || r.height < info.min_h { continue; }
            out.leaves.push(Placed { i as i32, leaf_panel(node), node.option, r });
        }
        return out.leaves.len > 0;
    }
    return false;
}
