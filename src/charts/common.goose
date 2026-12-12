namespace charts;

import loon;
import math;
import std;

// Shared pieces of the painters. Every painter draws only inside the part of its area that lies in the frame, and
// lays its picture out in that part; nothing here allocates per cell.

// Glyphs for a cell filled from its bottom edge, by eighths.
const LOWER_EIGHTHS = [" ", "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█"];
// Glyphs for a cell filled from its left edge, by eighths.
const LEFT_EIGHTHS = [" ", "▏", "▎", "▍", "▌", "▋", "▊", "▉", "█"];

// The drawable part of an area: inside the frame, never negative.
fn detail_box(frame: const loon::Frame&, area: loon::Rect) -> loon::Rect { return loon::intersect(frame.area, area); }

// A value made safe to draw: NaN becomes `low`, everything else is clamped to low..high.
fn detail_clean(value: f64, low: f64, high: f64) -> f64 {
    if !(value >= low) { return low; }
    if value > high { return high; }
    return value;
}

// Slot `slot` of `slots` over `count` inputs: the inputs from `first` up to `last` (exclusive). Several inputs share
// a slot when there are more inputs than slots; one input spreads over several slots when there are fewer.
fn detail_bucket(count: i64, slots: i64, slot: i64) -> i64, i64 {
    if count <= 0 || slots <= 0 { return 0, 0; }
    let first = slot * count / slots;
    let last = max(first + 1, (slot + 1) * count / slots);
    return min(first, count - 1), min(last, count);
}

// The largest clean value of an input bucket, so downsampling keeps peaks.
fn detail_bucket_max(values: const f64[:], first: i64, last: i64, low: f64, high: f64) -> f64 {
    var best = low;
    for i in first..last { best = max(best, detail_clean(values[i], low, high)); }
    return best;
}

// One cell, when it lies in the frame. WORKAROUND (Loon gap: no public single-cell write): loon::text decodes the
// glyph and clips on every call; it is the only public way to put one glyph in one cell.
fn detail_paint_cell(frame: loon::Frame&, x: i64, y: i64, glyph: const u8[:], style: loon::Style) {
    if x < frame.area.x || y < frame.area.y || x >= (frame.area.x as i64) + frame.area.width
        || y >= (frame.area.y as i64) + frame.area.height { return; }
    loon::text(frame, loon::Rect { x as i32, y as i32, 1, 1 }, x as i32, y as i32, glyph, style);
}

// Fill the part of one cell between `top` and `bottom`, counted in eighths of the cell from its top edge, with
// `color` over the ground. A part touching the bottom edge uses a lower block; a part touching the top edge uses
// the lower block of the rest in reverse video, so it needs no colour of the ground; a part touching neither edge
// (only the middle row of an odd-height mirrored chart) snaps to a whole cell when it covers at least half of it
// and to a thin centre line otherwise.
fn detail_column_span(frame: loon::Frame&, x: i64, y: i64, top: i64, bottom: i64, color: loon::Color,
                      ground: loon::Style) {
    let from = clamp(top, 0, 8);
    let to = clamp(bottom, 0, 8);
    if to <= from { return; }
    let fill = loon::Style { fg: color, bg: ground.bg, .. };
    if from == 0 && to == 8 { detail_paint_cell(frame, x, y, "█", fill); }
    else if to == 8 { detail_paint_cell(frame, x, y, LOWER_EIGHTHS[8 - from], fill); }
    else if from == 0 { detail_paint_cell(frame, x, y, LOWER_EIGHTHS[8 - to], loon::Style { fg: color, bg: ground.bg, reverse: true, .. }); }
    else if to - from >= 4 { detail_paint_cell(frame, x, y, "█", fill); }
    else { detail_paint_cell(frame, x, y, "─", fill); }
}

// A thin horizontal mark at `eighth` (0 at the cell's top edge, 7 at its bottom eighth).
fn detail_mark_glyph(eighth: i64) -> const u8[:] {
    if eighth <= 1 { return "▔"; }
    if eighth >= 6 { return "▁"; }
    return "─";
}

// Pixel coordinates are clamped before converting, so NaN and huge values never reach an integer cast.
fn detail_pixel_of(value: f64, pixels: i64) -> i64 {
    let at = detail_clean(value, 0.0, 1.0) * (max(pixels, 1) - 1) + 0.5;
    return clamp(at as! i64, 0, max(pixels, 1) - 1);
}
