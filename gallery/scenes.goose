namespace gallery;

import loon;
import charts;
import math;
import std;

// The chart gallery's two screens, animated from deterministic synthetic data. The generators are the ones the
// approved mockups use (mockup E for the first screen, F for the second, G for the radar and loudness history),
// with the mockups' 140 ms tick as the time unit. Everything here is headless: time is passed in.

let TICK_SECONDS = 0.14;
let SCREENS = 2;

// Which painter a timing belongs to, for the headless measurements.
let PAINTERS = ["bars", "mirrored bars", "trace", "envelope", "heat map", "meter", "segments", "blocks", "polar",
                "scatter", "area history", "digits", "sparkline", "panels and text"];
let BARS = 0;
let MIRRORED = 1;
let TRACE = 2;
let ENVELOPE = 3;
let HEAT = 4;
let METER = 5;
let SEGMENTS = 6;
let BLOCKS = 7;
let POLAR = 8;
let SCATTER = 9;
let HISTORY = 10;
let DIGITS = 11;
let SPARK = 12;
let CHROME = 13;

var timing = false;
var painter_ns:    i64[14] = [0; 14];
var painter_calls: i64[14] = [0; 14];

fn timed<Body: fn()>(which: i64) {
    if !timing { Body(); return; }
    let start = clock_ns();
    Body();
    painter_ns[which] += clock_ns() - start;
    painter_calls[which] += 1;
}

fn reset_timings() {
    for i in painter_ns.len {
        painter_ns[i] = 0;
        painter_calls[i] = 0;
    }
}

struct Scene {
    spectrum: charts::BarState&,
    stage:    charts::BarState&,
    levels:   charts::BarState&,
    heat:     charts::HeatMap&,
    seconds:  f64 = 0.0,
    // The last whole tick whose spectrogram column was pushed.
    pushed: i64 = 0,
    screen: i64 = 0,
}

fn ticks(scene: const Scene&) -> f64 { return scene.seconds / TICK_SECONDS; }

fn even(t: f64) -> bool { return (floor(t) as! i64) % 2 == 0; }

// Mockup E's spectrum, 54 bands.
fn deck_spectrum(t: f64, out: f64[>..]&) {
    out.clear();
    let kick = if even(t) { 1.0 } else { 0.35 };
    for i in 54 {
        var v = 0.82 - 0.5 * (i / 54.0) + 0.17 * sin(i * 0.9 + t * 0.7) + 0.11 * sin(i * 0.37 - t * 0.45);
        if i < 7 { v += 0.22 * kick; }
        out.push(clamp(v, 0.06, 1.0));
    }
}

// Mockup F's spectrum, 58 bands, drawn mirrored.
fn stage_spectrum(t: f64, out: f64[>..]&) {
    out.clear();
    for i in 58 {
        var v = 0.85 - 0.5 * (i / 58.0) + 0.16 * sin(i * 0.8 + t * 0.7) + 0.1 * sin(i * 0.33 - t * 0.5);
        if i < 7 && even(t) { v += 0.2; }
        out.push(clamp(v, 0.06, 0.999));
    }
}

// Mockup F's spectrogram column at whole tick `time`, 16 bands from the lowest up.
fn spectrogram_column(time: i64, out: f64[>..]&) {
    out.clear();
    for b in 16 {
        var v = (0.92 - b / 16.0 * 0.72) * (0.55 + 0.45 * sin(time * 0.55 + b * 0.6)) + 0.1 * sin(time * 1.3 + b * 2.1);
        if time % 4 == 0 && b < 4 { v += 0.3; }
        out.push(v);
    }
}

// The mockups' level: a * (0.62 + 0.38 |sin(t k)|).
fn level(t: f64, a: f64, k: f64) -> f64 { return a * (0.62 + 0.38 * abs(sin(t * k))); }

fn levels_now(t: f64, out: f64[>..]&) {
    out.clear();
    for value in [level(t, 0.92, 0.8), level(t, 0.88, 0.95), level(t, 0.95, 0.9), level(t, 0.8, 0.5), 0.0,
                  level(t, 0.45, 1.3)] {
        out.push(value);
    }
}

// Advance the animation by `dt` seconds: smoothing, peak hold and the spectrogram's ring.
fn step(scene: Scene&, dt: f64) {
    scene.seconds += clamp(dt, 0.0, 1.0);
    let t = ticks(scene);
    var values: f64[>..] = [];
    deck_spectrum(t, values);
    charts::bar_state_step(scene.spectrum, values, dt);
    stage_spectrum(t, values);
    charts::bar_state_step(scene.stage, values, dt, charts::BarMotion { fall: 0.08, hold: 0.4, .. });
    levels_now(t, values);
    charts::bar_state_step(scene.levels, values, dt, charts::BarMotion { fall: 0.2, hold: 1.0, drop: 0.4, .. });
    let now = floor(t) as! i64;
    while scene.pushed < now {
        scene.pushed += 1;
        spectrogram_column(scene.pushed, values);
        charts::heat_push(scene.heat, values);
    }
}

fn make_scene(spectrum: charts::BarState&, stage: charts::BarState&, levels: charts::BarState&,
              heat: charts::HeatMap&) -> Scene {
    assert(charts::heat_begin(heat, 16, 256));
    var values: f64[>..] = [];
    // Start with a full spectrogram, as if it had been running.
    for time in -255..1 {
        spectrogram_column(time, values);
        charts::heat_push(heat, values);
    }
    var scene = Scene { spectrum: spectrum, stage: stage, levels: levels, heat: heat, .. };
    step(scene, 0.0);
    return scene;
}

// Colours of the gallery's own chrome.
fn ground() -> loon::Style { return charts::ground_style(); }
fn dim() -> loon::Style { return loon::Style { fg: loon::rgb(charts::DIM), bg: loon::rgb(charts::GROUND), .. }; }
fn label() -> loon::Style { return loon::Style { fg: loon::rgb(charts::DIM), bg: loon::rgb(charts::GROUND), bold: true, .. }; }
fn accent() -> loon::Style { return loon::Style { fg: loon::rgb(charts::ACCENT), bg: loon::rgb(charts::GROUND), bold: true, .. }; }

fn panel(frame: loon::Frame&, area: loon::Rect, title: const u8[:], note: const u8[:] = "") -> loon::Rect {
    var inside = loon::Rect { .. };
    timed(CHROME) {
        inside = loon::draw_block(frame, area, loon::Block {
            style: ground(), border: loon::Border { style: loon::Style { fg: loon::rgb(charts::BORDER), bg: loon::rgb(charts::GROUND), .. }, .. },
        }, [loon::Title { text: title, style: label(), .. }, loon::Title { text: note, align: loon::Align.Right, style: dim(), .. }]);
    };
    return inside;
}

// Cut `size` rows off the top (or columns off the left) of an area; sizes are clamped to the area.
fn take_top(area: loon::Rect, size: i64) -> loon::Rect, loon::Rect {
    let top = clamp(size, 0, max(area.height, 0)) as i32;
    return loon::Rect { area.x, area.y, area.width, top }, loon::Rect { area.x, area.y + top, area.width, max(area.height, 0) - top };
}

fn take_left(area: loon::Rect, size: i64) -> loon::Rect, loon::Rect {
    let left = clamp(size, 0, max(area.width, 0)) as i32;
    return loon::Rect { area.x, area.y, left, area.height }, loon::Rect { area.x + left, area.y, max(area.width, 0) - left, area.height };
}

fn take_bottom(area: loon::Rect, size: i64) -> loon::Rect, loon::Rect {
    let rest, bottom = take_top(area, max(area.height, 0) - clamp(size, 0, max(area.height, 0)));
    return bottom, rest;
}

fn take_right(area: loon::Rect, size: i64) -> loon::Rect, loon::Rect {
    let rest, right = take_left(area, max(area.width, 0) - clamp(size, 0, max(area.width, 0)));
    return right, rest;
}

fn signal(position: f64) -> loon::Color { return charts::scale_color(charts::ColorScale { .. }, position); }

fn tempo_header(frame: loon::Frame&, area: loon::Rect, scene: const Scene&) -> loon::Rect {
    let t = ticks(scene);
    var used: i64 = 0;
    var rest = area;
    timed(DIGITS) {
        used = charts::digits(frame, rest, "128", "cpm");
    };
    let _, after = take_left(rest, used + 3);
    rest = after;
    let cycle = 41.0 + floor(t) / 16.0;
    var text: u8[>..] = [];
    format(text, floor(cycle) as! i64, ".", ((cycle - floor(cycle)) * 100.0 + 0.5) as! i64);
    timed(DIGITS) {
        used = charts::digits(frame, rest, text, "cycle", charts::Digits { color: loon::rgb(charts::TEXT), .. });
    };
    let _, remaining = take_left(rest, used + 3);
    return remaining;
}

// Mockup E: spectrum with peak hold, per-lane meters and step lanes, scope, piano roll; the cycle radar and loudness
// history of mockup G stand where E has its editor.
fn paint_deck(scene: const Scene&, frame: loon::Frame&) {
    let t = ticks(scene);
    let screen = frame.area;
    timed(CHROME) { loon::fill(frame, screen, ground()); };
    let header_rows = if screen.height >= 40 { 5 } else { 3 };
    let header, below = take_top(screen, header_rows);
    let footer, body = take_bottom(below, 1);
    var rest = tempo_header(frame, header, scene);

    // Four beat lights, then the two output meters, then a status line.
    let beats_area, after_beats = take_left(rest, 14);
    let beat = (floor(t / 2.0) as! i64) % 4;
    var lights: f64[>..] = [];
    for i in 4 { lights.push(if i == beat { if i == 0 { 1.0 } else { 0.7 } } else { 0.0 }); }
    timed(SEGMENTS) { charts::segments(frame, loon::Rect { beats_area.x, beats_area.y, beats_area.width - 2, min(2, beats_area.height) }, lights); };
    let meters_area, status = take_left(after_beats, clamp((after_beats.width - 16) as i64, 8, 34));
    for side in 2 {
        let row = loon::Rect { meters_area.x, meters_area.y + side as i32, meters_area.width, 1 };
        if row.y >= meters_area.y + meters_area.height { break; }
        let name, meter = take_left(row, 2);
        timed(CHROME) { loon::text(frame, name, name.x, name.y, if side == 0 { "L" } else { "R" }, dim()); };
        timed(METER) { charts::meter(frame, meter, scene.levels.levels[side], scene.levels.peaks[side]); };
    }
    timed(CHROME) {
        loon::text(frame, status, status.x + 2, status.y, "● engine 1.4.0", loon::Style { fg: loon::rgb(charts::ACCENT), bg: loon::rgb(charts::GROUND), .. });
        loon::text(frame, status, status.x + 2, status.y + 1, "-6.2 dB peak", dim());
    };

    let right, left = take_right(body, max(30, body.width * 2 / 5));
    // Left: radar and loudness on top, the piano roll below.
    let roll_area, top_left = take_bottom(left, max(6, left.height * 9 / 20));
    let radar_box, history_box = take_left(top_left, min(top_left.width / 2, max(20, top_left.height * 2 + 10)));
    let radar = panel(frame, radar_box, " CYCLE RADAR ");
    let cur = (floor(t) as! i64) % 16;
    let patterns = ["x.x.x.x.x.x.x.x.", "x...x...x...x...", "....x.......x.x."];
    let ring_colors = [loon::rgb(0xf8a21c), loon::rgb(0xee5f2c), loon::rgb(0xc62a4a)];
    var dots: charts::PolarDot[>..] = [];
    for ring in 3 {
        for step_index in 16 {
            let hit = patterns[ring][step_index] == 'x';
            let color = if hit { if step_index == cur { loon::rgb(charts::HIGHLIGHT) } else { ring_colors[ring] } } else { loon::rgb(charts::BORDER) };
            dots.push(charts::PolarDot { ring, step_index / 16.0, color });
        }
    }
    timed(POLAR) { charts::polar(frame, radar, dots, (t % 16.0) / 16.0); };
    let loudness = panel(frame, history_box, " LOUDNESS ", " last 60 s ");
    let spark_area, history_area = take_bottom(loudness, if loudness.height >= 8 { 2 } else { 0 });
    var history: f64[>..] = [];
    for i in 61 {
        let y = 34.0 - 16.0 * sin((i + t) * 0.21) - 9.0 * sin((i + t) * 0.53) - 4.0 * sin((i + t) * 1.1);
        history.push(1.0 - y / 70.0);
    }
    timed(HISTORY) { charts::area_history(frame, history_area, history); };
    var spark: f64[>..] = [];
    for i in 48 { spark.push(0.5 + 0.28 * sin((i + t) * 0.4) + 0.14 * sin((i + t) * 1.08)); }
    timed(SPARK) { charts::spark(frame, spark_area, spark, loon::Style { fg: loon::rgb(charts::DIM), bg: loon::rgb(charts::GROUND), .. }); };

    let roll = panel(frame, roll_area, " PIANO ROLL ", " 2 cycles ");
    var notes: charts::GridBlock[>..] = [];
    let bass = [10, 10, 7, 12, 10, 10, 7, 12];
    for i in 8 { notes.push(charts::GridBlock { i * 4.0, 3.0, bass[i] - 2, loon::rgb(0xee5f2c) }); }
    for i in 8 { notes.push(charts::GridBlock { i * 4.0, 1.0, 13, loon::rgb(0xc62a4a) }); }
    for i in 4 { notes.push(charts::GridBlock { i * 8.0 + 4.0, 1.0, 12, loon::rgb(0xc62a4a) }); }
    let keys = [[0, 4, 4], [4, 2, 2], [6, 2, 1], [8, 4, 3], [14, 2, 0]];
    for key in keys {
        notes.push(charts::GridBlock { key[0], key[1], key[2], loon::rgb(0x45125a) });
        notes.push(charts::GridBlock { key[0] + 16.0, key[1], key[2], loon::rgb(0x45125a) });
    }
    timed(BLOCKS) { charts::blocks(frame, roll, notes, t % 32.0, charts::BlockGrid { span: 32.0, rows: 14, every: 4.0, .. }); };

    // Right: spectrum, lanes, scope.
    let spectrum_box, right_rest = take_top(right, max(6, right.height * 2 / 5));
    let spectrum = panel(frame, spectrum_box, " SPECTRUM ", " peak hold ");
    timed(BARS) { charts::bars(frame, spectrum, scene.spectrum.levels, scene.spectrum.peaks); };
    let lane_rows = if right_rest.height >= 18 { 2 } else { 1 };
    let lanes_box, scope_box = take_top(right_rest, 4 * lane_rows + 2);
    let lanes = panel(frame, lanes_box, " LANES ");
    let lane_patterns = ["x.x.x.x.x.x.x.x.", "x...x...x...x...", "x.xx..x.x.xx...x", "....x.......x.x."];
    let names = ["1 low", "2 bass", "3 keys", "4 rim"];
    for lane in 4 {
        let row = loon::Rect { lanes.x, lanes.y + (lane * lane_rows) as i32, lanes.width, lane_rows as i32 };
        let row_box = loon::intersect(row, lanes);
        if row_box.height == 0 { break; }
        let name_box, meter_and_steps = take_left(row_box, 8);
        timed(CHROME) { loon::text(frame, name_box, name_box.x, name_box.y, names[lane], if lane == 2 { dim() } else { ground() }); };
        let meter_box, steps_box = take_left(meter_and_steps, meter_and_steps.width / 3);
        let index = 2 + lane;
        timed(METER) { charts::meter(frame, loon::Rect { meter_box.x, meter_box.y, max(0, meter_box.width - 1), 1 }, scene.levels.levels[index], scene.levels.peaks[index]); };
        var steps: charts::GridBlock[>..] = [];
        for step_index in 16 {
            if lane_patterns[lane][step_index] != 'x' { continue; }
            steps.push(charts::GridBlock { step_index, 1.0, 0, if lane == 2 { loon::rgb(0x45125a) } else { signal(0.62 + lane * 0.1) } });
        }
        timed(BLOCKS) { charts::blocks(frame, loon::Rect { steps_box.x, steps_box.y, steps_box.width, 1 }, steps, t % 16.0,
                                       charts::BlockGrid { span: 16.0, rows: 1, every: 4.0, .. }); };
    }
    let scope = panel(frame, scope_box, " SCOPE ", " 20 ms ");
    var samples: f64[>..] = [];
    for k in 385 {
        let i = k / 4.0;
        samples.push((24.0 * sin(i * 0.22 + t * 0.9) + 9.0 * sin(i * 0.71 + t * 1.7)) * (0.65 + 0.35 * sin(t * 0.3)) / 42.0);
    }
    timed(TRACE) { charts::trace(frame, scope, samples); };
    footer_line(frame, footer, scene);
}

// Mockup F: spectrogram, waveform with playhead, mirrored spectrum, stereo field, 16 beat lights and level strips.
fn paint_stage(scene: const Scene&, frame: loon::Frame&) {
    let t = ticks(scene);
    let screen = frame.area;
    timed(CHROME) { loon::fill(frame, screen, ground()); };
    let header_rows = if screen.height >= 40 { 5 } else { 3 };
    let header, below = take_top(screen, header_rows);
    let footer, body = take_bottom(below, 1);
    let rest = tempo_header(frame, header, scene);
    let cur = (floor(t) as! i64) % 16;
    var lights: f64[>..] = [];
    for i in 16 { lights.push(if i <= cur { if i % 4 == 0 { 5.0 / 6.0 } else { 0.5 } } else { 0.0 }); }
    timed(SEGMENTS) { charts::segments(frame, loon::Rect { rest.x, rest.y, rest.width, 1 }, lights); };

    let bottom, top = take_bottom(body, max(6, body.height * 2 / 5));
    let spectrogram_box, levels_box = take_right(top, max(24, top.width * 2 / 5));
    let spectrogram = panel(frame, spectrogram_box, " SPECTROGRAM ", " time → ");
    timed(HEAT) { charts::heat_map(frame, spectrogram, scene.heat, charts::Heat { cutoff: 0.125, .. }); };
    let loudness_box, levels_top = take_bottom(levels_box, if levels_box.height >= 16 { levels_box.height / 2 } else { 0 });
    let levels = panel(frame, levels_top, " LEVELS ");
    if loudness_box.height > 0 {
        let loudness = panel(frame, loudness_box, " LOUDNESS ", " last 60 s ");
        var history: f64[>..] = [];
        for i in 121 {
            let y = 34.0 - 16.0 * sin((i / 2.0 + t) * 0.21) - 9.0 * sin((i / 2.0 + t) * 0.53) - 4.0 * sin((i / 2.0 + t) * 1.1);
            history.push(1.0 - y / 70.0);
        }
        timed(HISTORY) { charts::area_history(frame, loudness, history); };
    }
    let names = ["1 low", "2 bass", "3 keys", "4 rim"];
    for lane in 4 {
        let y = levels.y + (lane * 2) as i32;
        if y >= levels.y + levels.height { break; }
        let row = loon::Rect { levels.x, y, levels.width, 1 };
        let name_box, meter_box = take_left(row, 8);
        timed(CHROME) { loon::text(frame, name_box, name_box.x, name_box.y, names[lane], if lane == 2 { dim() } else { ground() }); };
        timed(METER) { charts::meter(frame, loon::Rect { meter_box.x, meter_box.y, min(meter_box.width, 40), 1 }, scene.levels.levels[2 + lane], scene.levels.peaks[2 + lane]); };
        let spark_row = loon::intersect(loon::Rect { levels.x + 8, y + 1, min(meter_box.width, 40), 1 }, levels);
        var history: f64[>..] = [];
        for i in 40 { history.push(level(t - (40 - i) * 0.5, 0.95 - lane * 0.15, 0.9 + lane * 0.2)); }
        timed(SPARK) { charts::spark(frame, spark_row, history, dim()); };
    }

    let scatter_box, bottom_rest = take_right(bottom, max(14, bottom.width / 7));
    let mirrored_box, wave_box = take_right(bottom_rest, max(24, bottom_rest.width * 2 / 5));
    let wave = panel(frame, wave_box, " WAVEFORM ", " last cycle ");
    var samples: f64[>..] = [];
    for k in 401 {
        let i = k / 4.0;
        let a = 6.0 + 54.0 * abs(sin(i * 0.19 + 1.0)) * (0.45 + 0.55 * abs(sin(i * 0.045 + 0.4)));
        samples.push(if k % 2 == 0 { a / 65.0 } else { -a / 65.0 });
    }
    timed(ENVELOPE) { charts::envelope(frame, wave, samples, (t % 32.0) / 32.0); };
    let mirrored = panel(frame, mirrored_box, " SPECTRUM ");
    timed(MIRRORED) { charts::mirrored_bars(frame, mirrored, scene.stage.levels, scene.stage.peaks, charts::Bars { low: 0.42, gap: 0, .. }); };
    let field = panel(frame, scatter_box, " STEREO ");
    var points: charts::ScatterPoint[>..] = [];
    for i in 44 {
        let l = sin(i * 0.41 + t * 0.9);
        let r = sin(i * 0.41 + t * 0.9 + 0.55 + 0.3 * sin(t * 0.2));
        points.push(charts::ScatterPoint { (l - r) * 0.7, (l + r) * 0.44, if i % 3 == 0 { loon::rgb(charts::HIGHLIGHT) } else { loon::rgb(0xee5f2c) } });
    }
    timed(SCATTER) { charts::scatter(frame, field, points); };
    footer_line(frame, footer, scene);
}

fn footer_line(frame: loon::Frame&, area: loon::Rect, scene: const Scene&) {
    timed(CHROME) {
        let hint = loon::Style { fg: loon::rgb(charts::ACCENT), bg: loon::rgb(charts::GROUND), bold: true, .. };
        loon::text(frame, area, area.x + 1, area.y, "Tab", hint);
        loon::text(frame, area, area.x + 5, area.y, if scene.screen == 0 { "next screen (2: stage)" } else { "next screen (1: deck)" }, dim());
        loon::text(frame, area, area.x + 30, area.y, "q", hint);
        loon::text(frame, area, area.x + 32, area.y, "quit", dim());
        loon::text(frame, area, area.x + 39, area.y, "chart gallery · synthetic data", dim());
    };
}

fn paint(scene: const Scene&, frame: loon::Frame&) {
    loon::hide_cursor(frame);
    if scene.screen == 0 { paint_deck(scene, frame); } else { paint_stage(scene, frame); }
}
