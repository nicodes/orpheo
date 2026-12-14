namespace charts;

import loon;
import math;
import std;

// A line through samples in -1..1, +1 at the top, drawn on a Loon pixel surface.
struct Trace {
    color: loon::Color = loon::Color.Rgb { 0xf8, 0xa2, 0x1c },
    // The zero line, drawn as text behind the trace; the default colour draws none.
    axis:   loon::Color       = loon::Color.Rgb { 0x29, 0x25, 0x24 },
    mode:   loon::SurfaceMode = loon::SurfaceMode.Braille,
    ground: loon::Style       = ground_style(),
    // Samples are multiplied by this before drawing (see `auto_gain`).
    gain: f64 = 1.0,
}

fn detail_sample_y(sample: f64, pixels: i64) -> i32 {
    return detail_pixel_of((1.0 - detail_clean(sample, -1.0, 1.0)) / 2.0, pixels) as i32;
}

// A gain that brings quiet samples up to fill most of a chart's height: the largest magnitude reaches `reach`, at most
// `most` times louder (so silence stays flat instead of showing its noise).
fn auto_gain<T>(samples: const T[:], reach: f64 = 0.9, most: f64 = 8.0) -> f64 {
    var largest = 0.0;
    for v in samples { largest = max(largest, abs(detail_clean(detail_value(v), -1.0, 1.0))); }
    if !(largest > 0.0) { return 1.0; }
    return clamp(reach / largest, 1.0, most);
}

// More samples than pixel columns draw each column's range, joined to the next column, as an oscilloscope does;
// fewer are spread over the width and joined by straight lines. One sample is a flat line.
//
// The colour may be RGB or a palette entry; `Color.Default` draws nothing.
fn trace<T>(frame: loon::Frame&, area: loon::Rect, samples: const T[:], options: Trace = Trace { .. }) {
    let box = detail_box(frame, area);
    loon::fill(frame, box, options.ground);
    if box.width == 0 || box.height == 0 { return; }
    if options.axis != loon::Color.Default {
        let y = box.y + box.height / 2;
        let line = loon::Style { fg: options.axis, bg: options.ground.bg, .. };
        for column in box.width { detail_paint_cell(frame, box.x + column, y, "─", line); }
    }
    if samples.len == 0 { return; }
    var surface = loon::Surface { .. };
    let width, height = loon::surface_size_for(box, options.mode);
    if !loon::surface_begin(surface, width, height) { return; }
    let ink = loon::pixel_of(options.color);
    let columns: i64 = width;
    if samples.len == 1 {
        let y = detail_sample_y(detail_value(samples[0]) * options.gain, height);
        loon::surface_line(surface, 0, y, width - 1, y, ink);
    } else if samples.len <= columns {
        var previous_x: i32 = 0;
        var previous_y = detail_sample_y(detail_value(samples[0]) * options.gain, height);
        for i in 1..samples.len {
            let x = detail_pixel_of(i / ((samples.len - 1) as f64), width) as i32;
            let y = detail_sample_y(detail_value(samples[i]) * options.gain, height);
            loon::surface_line(surface, previous_x, previous_y, x, y, ink);
            previous_x = x;
            previous_y = y;
        }
    } else {
        var previous_y: i32 = 0;
        for column in width {
            let first, last = detail_bucket(samples.len, columns, column);
            var low = 1.0;
            var high = -1.0;
            for i in first..last {
                let sample = detail_clean(detail_value(samples[i]) * options.gain, -1.0, 1.0);
                low = min(low, sample);
                high = max(high, sample);
            }
            loon::surface_line(surface, column, detail_sample_y(high, height), column, detail_sample_y(low, height), ink);
            if column > 0 { loon::surface_line(surface, column - 1, previous_y, column, detail_sample_y(detail_value(samples[first]) * options.gain, height), ink); }
            previous_y = detail_sample_y(detail_value(samples[last - 1]) * options.gain, height);
        }
    }
    loon::render_surface(frame, box, surface, options.mode, true);
}

// A filled envelope mirrored about the middle row: each column shows the largest magnitude of its samples.
struct Envelope {
    fill:     loon::Color = loon::Color.Rgb { 0xee, 0x5f, 0x2c },
    edge:     loon::Color = loon::Color.Rgb { 0xf8, 0xa2, 0x1c },
    playhead: loon::Color = loon::Color.Rgb { 0xfd, 0xe6, 0x8a },
    ground:   loon::Style = ground_style(),
    // Samples are multiplied by this before drawing (see `auto_gain`).
    gain: f64 = 1.0,
}

// Samples in -1..1 as an envelope, with a playhead column at `playhead` in 0..1 of the width (NaN or a value
// outside 0..1 draws none). The outermost cell of each half uses the edge colour, the rest the fill colour.
fn envelope<T>(frame: loon::Frame&, area: loon::Rect, samples: const T[:], playhead: f64,
            options: Envelope = Envelope { .. }) {
    let box = detail_box(frame, area);
    loon::fill(frame, box, options.ground);
    if box.width == 0 || box.height == 0 { return; }
    let width: i64 = box.width;
    let rows:  i64 = box.height;
    let half = rows * 4;
    let head = if playhead >= 0.0 && playhead <= 1.0 { detail_pixel_of(playhead, width) } else { -1 };
    for column in width {
        var reach: i64 = 0;
        if samples.len > 0 {
            let first, last = detail_bucket(samples.len, width, column);
            var largest = 0.0;
            for i in first..last { largest = max(largest, abs(detail_clean(detail_value(samples[i]) * options.gain, -1.0, 1.0))); }
            reach = (largest * half + 0.5) as! i64;
        }
        let x = box.x + column;
        let marked = column == head;
        for row in rows {
            let start = half - reach - row * 8;
            let end = half + reach - row * 8;
            if end <= 0 || start >= 8 || end <= start {
                if marked { detail_paint_cell(frame, x, box.y + row, "│", loon::Style { fg: options.playhead, bg: options.ground.bg, .. }); }
                continue;
            }
            let outer = row == (half - reach) / 8 || row == (half + reach - 1) / 8;
            let color = if marked { options.playhead } else if outer { options.edge } else { options.fill };
            detail_column_span(frame, x, box.y + row, start, end, color, options.ground);
        }
    }
}

// A waveform in braille dots: each pixel column filled from its samples' lowest to highest value, coloured by how
// loud it is on a scale (quiet columns dark, loud ones bright), over a thin centre line where the sound is silent.
struct Wave {
    scale: ColorScale = ColorScale { .. },
    // The scale positions of silence and of full scale.
    low:      f64               = 0.2,
    high:     f64               = 1.0,
    axis:     loon::Color       = loon::Color.Rgb { 0x29, 0x25, 0x24 },
    playhead: loon::Color       = loon::Color.Rgb { 0xfd, 0xe6, 0x8a },
    mode:     loon::SurfaceMode = loon::SurfaceMode.Braille,
    ground:   loon::Style       = ground_style(),
    // Samples are multiplied by this before drawing (see `auto_gain`).
    gain: f64 = 1.0,
}

// Samples in -1..1, with the column at `playhead` (0..1 of the width; NaN or outside draws none) in the playhead's
// colour.
fn wave<T>(frame: loon::Frame&, area: loon::Rect, samples: const T[:], playhead: f64, options: Wave = Wave { .. }) {
    let box = detail_box(frame, area);
    loon::fill(frame, box, options.ground);
    if box.width == 0 || box.height == 0 { return; }
    var surface = loon::Surface { .. };
    let width, height = loon::surface_size_for(box, options.mode);
    if !loon::surface_begin(surface, width, height) { return; }
    let middle = height / 2;
    let head = if playhead >= 0.0 && playhead <= 1.0 { detail_pixel_of(playhead, width) } else { -1 };
    let axis = loon::pixel_of(options.axis);
    for column in width {
        var low = 0.0;
        var high = 0.0;
        if samples.len > 0 {
            let first, last = detail_bucket(samples.len, width, column);
            for i in first..last {
                let sample = detail_clean(detail_value(samples[i]) * options.gain, -1.0, 1.0);
                low = min(low, sample);
                high = max(high, sample);
            }
        }
        let top = detail_sample_y(high, height);
        let bottom = detail_sample_y(low, height);
        let loud = max(abs(low), high);
        if column == head {
            loon::surface_line(surface, column, 0, column, height - 1, loon::pixel_of(options.playhead));
            continue;
        }
        if bottom - top < 1 && loud < 0.02 {
            loon::surface_set(surface, column, middle, axis);
            continue;
        }
        let ink = loon::pixel_of(scale_color(options.scale, options.low + (options.high - options.low) * loud));
        loon::surface_line(surface, column, top, column, max(top, bottom), ink);
    }
    loon::render_surface(frame, box, surface, options.mode, false);
}
