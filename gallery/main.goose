import platform.loon;
import loon from "nicodes/loon@092f44da10272b4559e34f7d2a803e5a7bbef0f7";
import loon.terminal;
import charts from "../src/charts";
import .scenes;
import os;
import std;

// The chart gallery: every chart painter animated with deterministic synthetic data, on Loon's own loop and timers.
//
//     goose run gallery/main.goose                      the live gallery; Tab, 1 or 2 switch screens, q quits
//     goose run gallery/main.goose -- --headless [N]    render N frames of each screen at 160x45 and 80x24 in memory
//                                                       and print paint time, changed cells and output bytes
//     goose run gallery/main.goose -- --print S W H     print screen S (1 or 2) at W by H cells as plain text

const TICK_TIMER = 1;
const FRAME_MS = 33;

struct Model {
    scene: gallery::Scene&,
    last:  i64 = 0,
}

fn update(model: Model&, _context: loon_terminal::EventLoop&, event: loon_terminal::Event,
          _payload: const u8[:]) -> loon_terminal::LoopAction {
    match event {
        Tick tick => {
            if tick.id != TICK_TIMER { return loon_terminal::LoopAction.Wait; }
            let now = clock_ns();
            let dt = if model.last == 0 { 0.0 } else { (now - model.last) / 1.0e9 };
            model.last = now;
            gallery::step(model.scene, dt);
            return loon_terminal::LoopAction.Draw;
        },
        Key value => {
            let key = value.key;
            if key.action == loon_terminal::KeyAction.Release { return loon_terminal::LoopAction.Wait; }
            if key.code == loon_terminal::KeyCode.Escape || key.scalar == 'q' || (key.modifiers.control && key.scalar == 'c') {
                return loon_terminal::LoopAction.Quit;
            }
            if key.code == loon_terminal::KeyCode.Tab { model.scene.screen = (model.scene.screen + 1) % gallery::SCREENS; }
            else if key.scalar == '1' { model.scene.screen = 0; }
            else if key.scalar == '2' { model.scene.screen = 1; }
            return loon_terminal::LoopAction.Draw;
        },
        Resize _ => { return loon_terminal::LoopAction.Draw; },
        _ => {},
    }
    return loon_terminal::LoopAction.Wait;
}

fn paint(model: const Model&, frame: loon::Frame&) { gallery::paint(model.scene, frame); }

fn live() -> bool {
    var spectrum = charts::BarState { .. };
    var stage = charts::BarState { .. };
    var levels = charts::BarState { .. };
    var heat = charts::HeatMap { .. };
    var scene = gallery::make_scene(spectrum, stage, levels, heat);
    var model = Model { scene: scene, .. };
    return loon_terminal::run(loon_terminal::options()) { session =>
        var context = loon_terminal::EventLoop { .. };
        loon_terminal::set_timer(context, TICK_TIMER, FRAME_MS, true) && loon_terminal::run_loop(session, model, context, update, paint)
    };
}

fn milliseconds(ns: i64, count: i64) -> f64 { return ns / 1.0e6 / max(count, 1); }

fn fixed(value: f64, digits: i64) -> u8[>..] {
    var out: u8[>..] = [];
    format_flt(out, value, digits);
    return out;
}

// Render `frames` frames of one screen at one size, as the live loop would at 30 frames a second, and print what
// they cost. The first frame is a full paint and is left out of the per-frame averages.
fn measure(width: i32, height: i32, screen: i64, frames: i64) {
    var spectrum = charts::BarState { .. };
    var stage = charts::BarState { .. };
    var levels = charts::BarState { .. };
    var heat = charts::HeatMap { .. };
    var scene = gallery::make_scene(spectrum, stage, levels, heat);
    scene.screen = screen;
    var frame = loon::Frame { .. };
    var display = loon::Frame { .. };
    var changed: loon::Point[>..] = [];
    var bytes:   u8[>..]          = [];
    let area = loon::Rect { 0, 0, width, height };
    var paint_ns:      i64 = 0;
    var worst_ns:      i64 = 0;
    var diff_ns:       i64 = 0;
    var true_ns:       i64 = 0;
    var indexed_ns:    i64 = 0;
    var cells:         i64 = 0;
    var true_bytes:    i64 = 0;
    var indexed_bytes: i64 = 0;
    var glyph_bytes:   i64 = 0;
    var full_bytes:    i64 = 0;
    gallery::reset_timings();
    for i in frames + 1 {
        gallery::timing = i > 0;
        gallery::step(scene, 1.0 / 30.0);
        let start = clock_ns();
        assert(loon::begin(frame, width, height));
        gallery::paint(scene, frame);
        let painted = clock_ns();
        let damage = loon::diff(display, frame, changed);
        let diffed = clock_ns();
        assert(loon::encode_frame(display, frame, area, loon::ViewportMode.Fullscreen, bytes, false, loon::ColorProfile.TrueColor));
        let encoded = clock_ns();
        let true_size = bytes.len;
        assert(loon::encode_frame(display, frame, area, loon::ViewportMode.Fullscreen, bytes, false, loon::ColorProfile.Ansi256));
        let indexed = clock_ns();
        let indexed_size = bytes.len;
        // The cost of repainting everything, as after a resize or when every cell changes.
        assert(loon::encode_frame(display, frame, area, loon::ViewportMode.Fullscreen, bytes, true, loon::ColorProfile.TrueColor));
        if i > 0 {
            assert(!damage.full);
            paint_ns += painted - start;
            worst_ns = max(worst_ns, painted - start);
            diff_ns += diffed - painted;
            true_ns += encoded - diffed;
            indexed_ns += indexed - encoded;
            cells += changed.len;
            true_bytes += true_size;
            indexed_bytes += indexed_size;
            full_bytes += bytes.len;
            glyph_bytes += frame.glyphs.len;
        }
        loon::present(display, frame, changed);
    }
    gallery::timing = false;
    let total: i64 = (width as i64) * height;
    print(width, "x", height, " ", if screen == 0 { "deck " } else { "stage" }, ": paint ", fixed(milliseconds(paint_ns, frames), 3),
          " ms (worst ", fixed(milliseconds(worst_ns, 1), 3), "), diff ", fixed(milliseconds(diff_ns, frames), 3),
          " ms, changed ", cells / max(frames, 1), " of ", total, " cells, truecolor ", true_bytes / max(frames, 1),
          " bytes in ", fixed(milliseconds(true_ns, frames), 3), " ms, 256 colours ", indexed_bytes / max(frames, 1),
          " bytes in ", fixed(milliseconds(indexed_ns, frames), 3), " ms, full repaint ", full_bytes / max(frames, 1),
          " bytes, glyph store ", glyph_bytes / max(frames, 1), " bytes");
    var line: u8[>..] = [];
    for name, i in gallery::PAINTERS {
        if gallery::painter_calls[i] == 0 { continue; }
        format(line, "    ", name, " ", fixed(milliseconds(gallery::painter_ns[i], frames), 3), " ms/frame (",
               gallery::painter_calls[i] / max(frames, 1), " calls)\n");
    }
    write_stdout(line);
}

// Print one screen as plain text after two seconds of animation, for a quick look without a terminal.
fn print_screen(screen: i64, width: i32, height: i32) {
    var spectrum = charts::BarState { .. };
    var stage = charts::BarState { .. };
    var levels = charts::BarState { .. };
    var heat = charts::HeatMap { .. };
    var scene = gallery::make_scene(spectrum, stage, levels, heat);
    scene.screen = screen;
    for i in 60 { gallery::step(scene, 1.0 / 30.0); }
    var frame = loon::Frame { .. };
    assert(loon::begin(frame, width, height));
    gallery::paint(scene, frame);
    var out: u8[>..] = [];
    loon::snapshot(frame, out);
    write_stdout(out);
}

fn main() {
    let arguments = args();
    if arguments.len >= 2 && arguments[1] == "--headless" {
        var frames: i64 = 300;
        if arguments.len >= 3 {
            let value, valid = parse_int(arguments[2]);
            if !valid || value < 1 || value > 100000 {
                write_stderr("gallery: --headless takes a frame count from 1 to 100000\n");
                exit(2);
            }
            frames = value;
        }
        for size in [[160, 45], [80, 24]] {
            for screen in gallery::SCREENS { measure(size[0] as i32, size[1] as i32, screen, frames); }
        }
        return;
    }
    if arguments.len == 5 && arguments[1] == "--print" {
        let screen, valid_screen = parse_int(arguments[2]);
        let width, valid_width = parse_int(arguments[3]);
        let height, valid_height = parse_int(arguments[4]);
        if !valid_screen || !valid_width || !valid_height || screen < 1 || screen > gallery::SCREENS || width < 1
            || height < 1 || width > 1000 || height > 1000 {
            write_stderr("gallery: --print takes a screen (1 or 2), a width and a height\n");
            exit(2);
        }
        print_screen(screen - 1, width as i32, height as i32);
        return;
    }
    if arguments.len != 1 {
        write_stderr("usage: gallery [--headless [frames]]\n");
        exit(2);
    }
    if !live() { exit(1); }
}
