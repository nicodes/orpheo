namespace pointer;

// Hit regions and pointer gestures for a terminal interface, from raw mouse reports. Nothing here knows the
// application: a view registers zones while it paints (an id and an argument it chooses, an area, and what the zone
// takes), and `pointer_event` turns each mouse report and the time into one action on a zone. Sans-IO: the caller
// passes the clock and keeps both values. Written to move into Loon unchanged.
//
// Zones painted later lie on top. A press captures its zone: a drag that leaves it keeps going to it, and a release
// outside it is no click. Clicks on the same zone close together in time and place count up (double, triple). Hover
// needs motion reports (`MouseMode.Motion`); where only buttons arrive there is no hover, and clicks still work.

import loon;
import std;

// What a zone takes.
let CLICK = 1;
let DRAG = 2;
let WHEEL = 4;
let ALL = 7;

let MAX_ZONES = 512;

// Two clicks count as one double click when the second comes within this time and this many cells of the first.
let MULTI_CLICK_NS: i64 = 400000000;
let MULTI_CLICK_CELLS = 1;

struct Zone {
    id:      i64        = -1,
    arg:     i64        = 0,
    area:    loon::Rect = loon::Rect { .. },
    accepts: i32        = 0,
}

// The zones of one frame, in painting order.
struct Zones {
    items: Zone[..MAX_ZONES] = [],
}

fn clear(zones: Zones&) { zones.items.clear(); }

// Adds a zone; an empty area, or one past the limit, is left out.
fn add(zones: Zones&, id: i64, arg: i64, area: loon::Rect, accepts: i32 = CLICK) {
    if area.width <= 0 || area.height <= 0 || zones.items.len >= MAX_ZONES { return; }
    zones.items.push(Zone { id, arg, area, accepts });
}

// The topmost zone at a cell that takes any of `accepts`, or a zone with id -1.
fn at(zones: const Zones&, x: i32, y: i32, accepts: i32 = ALL) -> Zone {
    var k = zones.items.len - 1;
    while k >= 0 {
        let z = zones.items[k];
        if (z.accepts & accepts) != 0 && loon::contains(z.area, x, y) { return z; }
        k -= 1;
    }
    return Zone { .. };
}

fn same(a: Zone, b: Zone) -> bool { return a.id == b.id && a.arg == b.arg && a.id >= 0; }

// The pointer between reports: where it is, the zone under it, the press in progress and the last click.
struct Pointer {
    x: i32 = -1,
    y: i32 = -1,
    // A motion report without a button has arrived, so hover can be shown.
    motion:  bool = false,
    hovered: Zone = Zone { .. },
    // The zone the button went down on, held until it comes up.
    pressed:  Zone                       = Zone { .. },
    button:   loon_terminal::MouseButton = loon_terminal::MouseButton.None,
    press_x:  i32                        = 0,
    press_y:  i32                        = 0,
    dragging: bool                       = false,
    // The last click, for counting.
    clicked:    Zone = Zone { .. },
    clicked_at: i64  = 0,
    clicked_x:  i32  = 0,
    clicked_y:  i32  = 0,
    count:      i32  = 0,
}

// True while the zone is under the pointer (where motion arrives) or held down.
fn is_hovered(p: const Pointer&, id: i64, arg: i64 = 0) -> bool { return p.hovered.id == id && p.hovered.arg == arg && p.hovered.id >= 0; }
fn is_pressed(p: const Pointer&, id: i64, arg: i64 = 0) -> bool { return p.pressed.id == id && p.pressed.arg == arg && p.pressed.id >= 0; }

enum Action {
    None,
    // The zone under the pointer changed (id -1: none).
    Hover { zone: Zone },
    // A button went down on a zone.
    Press { zone: Zone, button: loon_terminal::MouseButton, modifiers: loon_terminal::Modifiers },
    // A button came up on the zone it went down on; `count` is 2 for a double click, 3 for a triple.
    Click { zone: Zone, count: i32, button: loon_terminal::MouseButton, modifiers: loon_terminal::Modifiers },
    // A press on a zone that takes drags moved to another cell.
    DragStart { zone: Zone, x: i32, y: i32 },
    Drag { zone: Zone, x: i32, y: i32, dx: i32, dy: i32 },
    // The button came up after a drag; `target` is the zone under the pointer then.
    Drop { zone: Zone, x: i32, y: i32, target: Zone },
    // One wheel step: `delta` -1 up (or left), 1 down (or right).
    Wheel { zone: Zone, delta: i32, horizontal: bool, modifiers: loon_terminal::Modifiers },
    // The button came up away from the zone it went down on: nothing happens.
    Cancel { zone: Zone },
}

// The action for one mouse report at time `now` (nanoseconds, any clock that only goes forward).
fn event(p: Pointer&, zones: const Zones&, mouse: loon_terminal::Mouse, now: i64) -> Action {
    let moved = mouse.x != p.x || mouse.y != p.y;
    p.x = mouse.x;
    p.y = mouse.y;
    // Presses, clicks and hover go to the topmost zone that takes clicks or drags; a wheel-only zone lets them through.
    let under = at(zones, mouse.x, mouse.y, CLICK | DRAG);
    match mouse.action {
        Press => {
            p.hovered = under;
            p.pressed = under;
            p.button = mouse.button;
            p.press_x = mouse.x;
            p.press_y = mouse.y;
            p.dragging = false;
            return Action.Press { under, mouse.button, mouse.modifiers };
        },
        Release => {
            let held = p.pressed;
            let was_dragging = p.dragging;
            let button = if p.button != loon_terminal::MouseButton.None { p.button } else { mouse.button };
            p.pressed = Zone { .. };
            p.button = loon_terminal::MouseButton.None;
            p.dragging = false;
            p.hovered = under;
            if held.id < 0 { return Action.None; }
            if was_dragging { return Action.Drop { held, mouse.x, mouse.y, under }; }
            if !same(held, under) { return Action.Cancel { held }; }
            let near = abs(mouse.x - p.clicked_x) <= MULTI_CLICK_CELLS && abs(mouse.y - p.clicked_y) <= MULTI_CLICK_CELLS;
            if same(held, p.clicked) && near && now - p.clicked_at <= MULTI_CLICK_NS && p.count < 3 { p.count += 1; }
            else { p.count = 1; }
            p.clicked = held;
            p.clicked_at = now;
            p.clicked_x = mouse.x;
            p.clicked_y = mouse.y;
            return Action.Click { held, p.count, button, mouse.modifiers };
        },
        Move => {
            let held = p.pressed;
            if held.id >= 0 && mouse.button != loon_terminal::MouseButton.None {
                if (held.accepts & DRAG) == 0 || !moved { return Action.None; }
                if !p.dragging {
                    p.dragging = true;
                    return Action.DragStart { held, mouse.x, mouse.y };
                }
                return Action.Drag { held, mouse.x, mouse.y, mouse.x - p.press_x, mouse.y - p.press_y };
            }
            if mouse.button == loon_terminal::MouseButton.None { p.motion = true; }
            if same(under, p.hovered) || (under.id < 0 && p.hovered.id < 0) { return Action.None; }
            p.hovered = under;
            return Action.Hover { under };
        },
        Scroll => {
            let wheel = at(zones, mouse.x, mouse.y, WHEEL);
            let horizontal = mouse.button == loon_terminal::MouseButton.WheelLeft || mouse.button == loon_terminal::MouseButton.WheelRight;
            let delta: i32 = if mouse.button == loon_terminal::MouseButton.WheelUp || mouse.button == loon_terminal::MouseButton.WheelLeft { -1 } else { 1 };
            if wheel.id < 0 { return Action.None; }
            return Action.Wheel { wheel, delta, horizontal, mouse.modifiers };
        },
    }
}

// The zone a press is held on, or -1: while it is held, its reports belong to it wherever the pointer goes.
fn captured(p: const Pointer&) -> Zone { return p.pressed; }
