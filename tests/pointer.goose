// The pointer: zones, capture, click counts, a release outside, stacking, the wheel and terminals without motion.
import orpheo from "..";
import loon from "nicodes/loon@v0.7.1";
import std;

let MS: i64 = 1000000;

fn mouse(x: i32, y: i32, action: loon_terminal::MouseAction, button: loon_terminal::MouseButton = loon_terminal::MouseButton.Left,
         shift: bool = false) -> loon_terminal::Mouse {
    return loon_terminal::Mouse { x, y, action, button, loon_terminal::Modifiers { shift: shift, .. } };
}

fn press(p: pointer::Pointer&, z: const pointer::Zones&, x: i32, y: i32, now: i64) -> pointer::Action {
    return pointer::event(p, z, mouse(x, y, loon_terminal::MouseAction.Press), now);
}

fn release(p: pointer::Pointer&, z: const pointer::Zones&, x: i32, y: i32, now: i64) -> pointer::Action {
    return pointer::event(p, z, mouse(x, y, loon_terminal::MouseAction.Release), now);
}

fn click_count(a: pointer::Action, id: i64) -> i32 {
    return match a { Click c => if c.zone.id == id { c.count } else { -1 }, _ => 0 };
}

fn zones_and_stacking() {
    var z = pointer::Zones { .. };
    pointer::add(z, 1, 0, loon::Rect { 0, 0, 10, 5 }, pointer::ALL);
    pointer::add(z, 2, 7, loon::Rect { 2, 1, 3, 1 });
    pointer::add(z, 3, 0, loon::Rect { 0, 0, 0, 4 });
    assert(z.items.len == 2);
    // The later zone lies on top; outside it the one below answers; outside both, none.
    assert(pointer::at(z, 3, 1).id == 2 && pointer::at(z, 3, 1).arg == 7);
    assert(pointer::at(z, 6, 1).id == 1 && pointer::at(z, 20, 1).id == -1);
    // Asking only for the wheel skips the click-only zone on top.
    assert(pointer::at(z, 3, 1, pointer::WHEEL).id == 1);
    pointer::clear(z);
    assert(z.items.len == 0);
}

fn clicks_and_counts() {
    var z = pointer::Zones { .. };
    pointer::add(z, 1, 0, loon::Rect { 0, 0, 10, 1 });
    pointer::add(z, 2, 0, loon::Rect { 0, 2, 10, 1 });
    var p = pointer::Pointer { .. };
    match press(p, z, 1, 0, 0) { Press a => { assert(a.zone.id == 1); }, _ => { assert(false); } }
    assert(pointer::is_pressed(p, 1));
    assert(click_count(release(p, z, 1, 0, 10 * MS), 1) == 1);
    assert(!pointer::is_pressed(p, 1));
    // A second and third click soon after, near the first: a double and a triple click; a fourth starts over.
    press(p, z, 2, 0, 100 * MS);
    assert(click_count(release(p, z, 2, 0, 110 * MS), 1) == 2);
    press(p, z, 2, 0, 200 * MS);
    assert(click_count(release(p, z, 2, 0, 210 * MS), 1) == 3);
    press(p, z, 2, 0, 300 * MS);
    assert(click_count(release(p, z, 2, 0, 310 * MS), 1) == 1);
    // Too late, too far, or on another zone: a single click again.
    press(p, z, 2, 0, 2000 * MS);
    assert(click_count(release(p, z, 2, 0, 2010 * MS), 1) == 1);
    press(p, z, 6, 0, 2100 * MS);
    assert(click_count(release(p, z, 6, 0, 2110 * MS), 1) == 1);
    press(p, z, 6, 2, 2200 * MS);
    assert(click_count(release(p, z, 6, 2, 2210 * MS), 2) == 1);
    // The right button clicks too, and says so.
    pointer::event(p, z, mouse(1, 0, loon_terminal::MouseAction.Press, loon_terminal::MouseButton.Right), 5000 * MS);
    match pointer::event(p, z, mouse(1, 0, loon_terminal::MouseAction.Release, loon_terminal::MouseButton.None), 5010 * MS) {
        Click c => { assert(c.button == loon_terminal::MouseButton.Right); },
        _ => { assert(false); },
    }
}

fn capture_and_release_outside() {
    var z = pointer::Zones { .. };
    pointer::add(z, 1, 0, loon::Rect { 0, 0, 4, 1 });
    pointer::add(z, 2, 0, loon::Rect { 0, 2, 10, 1 }, pointer::CLICK | pointer::DRAG);
    var p = pointer::Pointer { .. };
    // Pressed on 1, released on 2: no click on either.
    press(p, z, 1, 0, 0);
    match release(p, z, 1, 2, MS) { Cancel c => { assert(c.zone.id == 1); }, _ => { assert(false); } }
    // Pressed on 1, moved off and back, released on it: still a click (moves of a zone without drags do nothing).
    press(p, z, 1, 0, 10 * MS);
    match pointer::event(p, z, mouse(8, 0, loon_terminal::MouseAction.Move), 11 * MS) { None => {}, _ => { assert(false); } }
    assert(click_count(release(p, z, 2, 0, 12 * MS), 1) >= 1);
    // A drag: starts on the first move to another cell, keeps going to the pressed zone off it, drops on release.
    press(p, z, 2, 2, 100 * MS);
    match pointer::event(p, z, mouse(2, 2, loon_terminal::MouseAction.Move), 101 * MS) { None => {}, _ => { assert(false); } }
    match pointer::event(p, z, mouse(4, 2, loon_terminal::MouseAction.Move), 102 * MS) { DragStart d => { assert(d.zone.id == 2 && d.x == 4); }, _ => { assert(false); } }
    match pointer::event(p, z, mouse(30, 9, loon_terminal::MouseAction.Move), 103 * MS) {
        Drag d => { assert(d.zone.id == 2 && d.dx == 28 && d.dy == 7); },
        _ => { assert(false); },
    }
    match release(p, z, 1, 0, 104 * MS) { Drop d => { assert(d.zone.id == 2 && d.target.id == 1); }, _ => { assert(false); } }
    assert(!p.dragging && pointer::captured(p).id == -1);
    // A release with nothing pressed (the press went to the terminal) is nothing.
    match release(p, z, 1, 0, 200 * MS) { None => {}, _ => { assert(false); } }
}

fn hover_and_wheel() {
    var z = pointer::Zones { .. };
    pointer::add(z, 1, 0, loon::Rect { 0, 0, 4, 1 });
    pointer::add(z, 2, 0, loon::Rect { 0, 2, 10, 3 }, pointer::WHEEL);
    var p = pointer::Pointer { .. };
    assert(!p.motion);
    let none = loon_terminal::MouseButton.None;
    match pointer::event(p, z, mouse(1, 0, loon_terminal::MouseAction.Move, none), 0) { Hover h => { assert(h.zone.id == 1); }, _ => { assert(false); } }
    assert(p.motion && pointer::is_hovered(p, 1));
    // Moving within the zone says nothing; leaving it for nothing says so once.
    match pointer::event(p, z, mouse(2, 0, loon_terminal::MouseAction.Move, none), 1) { None => {}, _ => { assert(false); } }
    match pointer::event(p, z, mouse(20, 9, loon_terminal::MouseAction.Move, none), 2) { Hover h => { assert(h.zone.id == -1); }, _ => { assert(false); } }
    match pointer::event(p, z, mouse(21, 9, loon_terminal::MouseAction.Move, none), 3) { None => {}, _ => { assert(false); } }
    // The wheel goes to the zone under it that takes it, with its direction and Shift.
    match pointer::event(p, z, mouse(3, 3, loon_terminal::MouseAction.Scroll, loon_terminal::MouseButton.WheelUp, true), 4) {
        Wheel w => { assert(w.zone.id == 2 && w.delta == -1 && w.modifiers.shift && !w.horizontal); },
        _ => { assert(false); },
    }
    match pointer::event(p, z, mouse(3, 3, loon_terminal::MouseAction.Scroll, loon_terminal::MouseButton.WheelDown), 5) {
        Wheel w => { assert(w.delta == 1); },
        _ => { assert(false); },
    }
    match pointer::event(p, z, mouse(1, 0, loon_terminal::MouseAction.Scroll, loon_terminal::MouseButton.WheelDown), 6) { None => {}, _ => { assert(false); } }
}

// A terminal that reports buttons only (no motion): no hover until a press, and clicks work all the same.
fn buttons_only() {
    var z = pointer::Zones { .. };
    pointer::add(z, 1, 0, loon::Rect { 0, 0, 4, 1 });
    var p = pointer::Pointer { .. };
    assert(!pointer::is_hovered(p, 1));
    press(p, z, 1, 0, 0);
    assert(click_count(release(p, z, 1, 0, MS), 1) == 1);
    assert(!p.motion);
}

fn main() {
    zones_and_stacking();
    clicks_and_counts();
    capture_and_release_outside();
    hover_and_wheel();
    buttons_only();
    print("pointer: ok");
}
