// What the app's screens cost while a file plays: the null engine plays a three-pattern file, and each screen is
// painted, diffed and encoded as terminal output in every colour profile for `frames` frames at 30 frames a second,
// as the live loop would. Not a test (it reads the clock): tools/measure_app.py builds it optimized and runs it.
//
//     goose run tools/measure_app.goose -- [frames]
import orpheo from "..";
import loon from "nicodes/loon@092f44da10272b4559e34f7d2a803e5a7bbef0f7";
import os;
import std;

let PATTERNS = "setcps(0.5)\n\n$: s(\"bd sd\")\n\nbass: note(\"c2 e2 g2\").s(\"saw\")\n  .lpf(sine.range(300, 2000).slow(4))\n\n$: s(\"hh*4\")\n";

fn key(code: loon_terminal::KeyCode, number: i32 = 0) -> loon_terminal::Event {
    return loon_terminal::Event.Key { loon_terminal::Key { code: code, number: number, .. } };
}

fn press(model: orpheo::Model&, host: orpheo::Host&, event: loon_terminal::Event) {
    orpheo::update(model, orpheo::Msg.Terminal { event });
    orpheo::settle(model, host);
}

fn fixed(value: f64, digits: i64) -> u8[>..] {
    var out: u8[>..] = [];
    format_flt(out, value, digits);
    return out;
}

// One screen: the level and layout are already set on the model.
fn measure(model: orpheo::Model&, host: orpheo::Host&, now: i64&, name: const u8[:], width: i32, height: i32, frames: i64) {
    orpheo::update(model, orpheo::Msg.Terminal { loon_terminal::Event.Resize { loon::TerminalSize { width, height } } });
    var frame = loon::Frame { .. };
    var display = loon::Frame { .. };
    var changed: loon::Point[>..] = [];
    var bytes:   u8[>..]          = [];
    let area = loon::Rect { 0, 0, width, height };
    let profiles = [loon::ColorProfile.TrueColor, loon::ColorProfile.Ansi256, loon::ColorProfile.Ansi16,
                    loon::ColorProfile.Monochrome];
    var sizes:     i64[4] = [0; 4];
    var encode_ns: i64[4] = [0; 4];
    var paint_ns:  i64    = 0;
    var cells:     i64    = 0;
    var full:      i64    = 0;
    for i in frames + 1 {
        now += 33333333;
        orpheo::tick(model, host, now);
        let start = clock_ns();
        assert(loon::begin(frame, width, height));
        orpheo::paint(model, frame);
        let painted = clock_ns();
        loon::diff(display, frame, changed);
        for profile, p in profiles {
            let before = clock_ns();
            assert(loon::encode_frame(display, frame, area, loon::ViewportMode.Fullscreen, bytes, false, profile));
            if i > 0 {
                encode_ns[p] += clock_ns() - before;
                sizes[p] += bytes.len;
            }
        }
        assert(loon::encode_frame(display, frame, area, loon::ViewportMode.Fullscreen, bytes, true, loon::ColorProfile.TrueColor));
        if i > 0 {
            paint_ns += painted - start;
            cells += changed.len;
            full += bytes.len;
        }
        loon::present(display, frame, changed);
    }
    let n = max(frames, 1);
    var line: u8[>..] = [];
    format(line, width, "x", height, " ", name, ": paint ", fixed((paint_ns / n) / 1000000.0, 3)[..], " ms, changed ",
           cells / n, " of ", (width as i64) * height, " cells; bytes a frame (encode ms):");
    let names = ["truecolor", "256", "16", "mono"];
    for p in 4 { format(line, " ", names[p], " ", sizes[p] / n, " (", fixed((encode_ns[p] / n) / 1000000.0, 3)[..], ")"); }
    format(line, "; full repaint ", full / n, "\n");
    write_stdout(line);
}

fn main() {
    let arguments = args();
    var frames: i64 = 300;
    if arguments.len >= 2 {
        let value, ok = parse_int(arguments[1]);
        if ok && value > 0 { frames = value; }
    }
    // A fresh workspace under .artifacts (run from the repository root).
    let directory = ".artifacts/measure/workspace";
    assert(make_dir(".artifacts") && make_dir(".artifacts/measure") && make_dir(directory));
    assert(write_file(str(directory, "/patterns.strudel"), PATTERNS));
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    orpheo::start(model, directory, orpheo::null_caps());
    orpheo::settle(model, host);
    model.selected = 0;
    press(model, host, key(loon_terminal::KeyCode.Enter));
    press(model, host, key(loon_terminal::KeyCode.Function, 5));
    press(model, host, key(loon_terminal::KeyCode.Escape));
    var now: i64 = 1000000000;
    for size in [[160, 45], [80, 24]] {
        let width = size[0] as i32;
        let height = size[1] as i32;
        model.level = orpheo::Level.File;
        model.layouts[1] = 0;
        measure(model, host, now, "file deck   ", width, height, frames);
        model.layouts[1] = 1;
        measure(model, host, now, "file stage  ", width, height, frames);
        model.level = orpheo::Level.Pattern;
        model.sessions[0].focus_pattern = model.sessions[0].patterns[1].id;
        model.layouts[2] = 0;
        measure(model, host, now, "pattern bass", width, height, frames);
        model.level = orpheo::Level.Workspace;
        model.layouts[0] = 0;
        measure(model, host, now, "workspace   ", width, height, frames);
    }
}
