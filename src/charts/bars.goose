namespace charts;

import loon;
import math;
import std;

// Vertical bars at eighth-of-a-cell height resolution, coloured by absolute height: a cell's colour is the scale at
// the height of that cell, so a tall bar shows the whole gradient and a short one only its low end.
struct Bars {
    scale: ColorScale = ColorScale { .. },
    // The scale positions at the baseline and at full height.
    low:  f64 = 0.0,
    high: f64 = 1.0,
    // Empty columns after each bar, used only when every bar gets at least two columns.
    gap: i32 = 1,
    // The fewest columns a bar takes with its gap: values are merged (by their largest) into fewer bars to keep it.
    // 2 or more leaves a gap between every two bars.
    pitch: i64 = 1,
    // Colour each bar by its own value (the whole bar one colour, louder brighter) instead of by height.
    by_value: bool = false,
    // Colour of the peak-hold caps.
    peak:   loon::Color = loon::Color.Rgb { 0xe7, 0xe5, 0xe4 },
    ground: loon::Style = ground_style(),
}

// The columns of slot `slot`: one or more per bar when there are fewer bars than columns (minus the gap), one per
// column otherwise.
// With two or more columns each, every slot is equally wide and the columns left over widen some of the gaps; with
// fewer, slots have no gap and some are a column wider, so the row stays solid.
fn detail_slot_columns(slots: i64, width: i64, slot: i64, gap: i64) -> i64, i64 {
    let first = slot * width / slots;
    let span = width / slots;
    if span < 2 { return first, (slot + 1) * width / slots; }
    return first, first + span - min(gap, span - 1);
}

fn detail_bars<T, P>(frame: loon::Frame&, area: loon::Rect, values: const T[:], peaks: const P[:], options: Bars,
                    mirrored: bool) {
    let box = detail_box(frame, area);
    loon::fill(frame, box, options.ground);
    if box.width == 0 || box.height == 0 || values.len == 0 { return; }
    let width: i64 = box.width;
    let slots = max(1, min(values.len, width / clamp(options.pitch, 1, width)));
    for slot in slots {
        let first, last = detail_bucket(values.len, slots, slot);
        let value = detail_bucket_max(values, first, last, 0.0, 1.0);
        let peak = if peaks.len == values.len { detail_bucket_peak(peaks, first, last) } else { 0.0 };
        let left, right = detail_slot_columns(slots, width, slot, max(options.gap, 0));
        for column in left..right {
            if mirrored { detail_mirrored_column(frame, box, box.x + column, value, peak, options); }
            else { detail_bar_column(frame, box, box.x + column, value, peak, options); }
        }
    }
}

fn detail_height_color(options: Bars, position: f64) -> loon::Color {
    return scale_color(options.scale, options.low + (options.high - options.low) * position);
}

// A cell's colour: by its height, or with `by_value` by the bar's value.
fn detail_cell_color(options: Bars, position: f64, value: f64) -> loon::Color {
    return detail_height_color(options, if options.by_value { value } else { position });
}

// One column of an upright bar. Heights are counted in eighths of a cell from the box's top edge.
fn detail_bar_column(frame: loon::Frame&, box: loon::Rect, x: i64, value: f64, peak: f64, options: Bars) {
    let rows: i64 = box.height;
    let total = rows * 8;
    let height = (value * total + 0.5) as! i64;
    let top = total - height;
    for row in rows {
        let start = top - row * 8;
        if start >= 8 { continue; }
        let middle = (row * 8 * 2 + max(start, 0) + 8) as f64 / 2.0;
        let color = detail_cell_color(options, (total - middle) / total, value);
        detail_column_span(frame, x, box.y + row, start, 8, color, options.ground);
    }
    let held = (peak * total + 0.5) as! i64;
    if held <= height || held == 0 { return; }
    let edge = total - held;
    let row = edge / 8;
    if height > 0 && row == top / 8 { return; }
    detail_paint_cell(frame, x, box.y + row, detail_mark_glyph(edge - row * 8),
                      loon::Style { fg: options.peak, bg: options.ground.bg, .. });
}

// One column of a bar mirrored about the middle of the box: half the value above the axis, half below.
fn detail_mirrored_column(frame: loon::Frame&, box: loon::Rect, x: i64, value: f64, peak: f64, options: Bars) {
    let rows: i64 = box.height;
    let half = rows * 4;
    let reach = (value * half + 0.5) as! i64;
    for row in rows {
        let start = half - reach - row * 8;
        let end = half + reach - row * 8;
        if end <= 0 || start >= 8 { continue; }
        let middle = (row * 8 * 2 + max(start, 0) + min(end, 8)) as f64 / 2.0;
        let color = detail_cell_color(options, abs(middle - half) / half, value);
        detail_column_span(frame, x, box.y + row, start, end, color, options.ground);
    }
    let held = (peak * half + 0.5) as! i64;
    if held <= reach || held == 0 { return; }
    let style = loon::Style { fg: options.peak, bg: options.ground.bg, .. };
    let upper = half - held;
    if reach == 0 || upper / 8 != (half - reach) / 8 {
        detail_paint_cell(frame, x, box.y + upper / 8, detail_mark_glyph(upper % 8), style);
    }
    let lower = half + held - 1;
    if reach == 0 || lower / 8 != (half + reach - 1) / 8 {
        detail_paint_cell(frame, x, box.y + lower / 8, detail_mark_glyph(lower % 8), style);
    }
}

// Upright bars of `values` in 0..1, with optional peak-hold caps from `peaks` (same length as `values`, or empty
// for none). More values than columns are downsampled by their maximum; fewer spread over the width.
fn bars<T>(frame: loon::Frame&, area: loon::Rect, values: const T[:], peaks: const T[:], options: Bars = Bars { .. }) {
    detail_bars(frame, area, values, peaks, options, false);
}

// Bars centred on the middle of the area, reaching up and down by half the value each.
fn mirrored_bars<T>(frame: loon::Frame&, area: loon::Rect, values: const T[:], peaks: const T[:],
                 options: Bars = Bars { .. }) {
    detail_bars(frame, area, values, peaks, options, true);
}

// How displayed levels follow their input over time.
struct BarMotion {
    // Seconds for a rising or falling level to cover about 63% of the way to its input; 0 jumps at once.
    rise: f64 = 0.0,
    fall: f64 = 0.12,
    // Seconds a peak stays put before it falls, and how fast it then falls, in full heights per second.
    hold: f64 = 0.8,
    drop: f64 = 0.6,
}

// One smoothed level with its held peak. A plain value, so an array of them can live anywhere the caller keeps state
// (a fixed array per channel, an element of a larger record); `bar_levels_step` advances them and `level_bars` draws
// them with no copy.
struct BarLevel {
    level: f64 = 0.0,
    peak:  f64 = 0.0,
    held:  f64 = 0.0,
}

fn detail_bar_follow(bar: BarLevel&, input: f64, step: f64, motion: BarMotion) {
    let target = detail_clean(input, 0.0, 1.0);
    let level = bar.level;
    let lag = if target > level { motion.rise } else { motion.fall };
    bar.level = if !(lag > 0.0) { target } else { level + (target - level) * (1.0 - exp(-step / lag)) };
    let now = bar.level;
    if now >= bar.peak {
        bar.peak = now;
        bar.held = 0.0;
    } else {
        bar.held += step;
        if bar.held > detail_clean(motion.hold, 0.0, 3600.0) {
            bar.peak = max(now, bar.peak - detail_clean(motion.drop, 0.0, 1000.0) * step);
        }
    }
}

// Advance the first `min(levels.len, input.len)` levels by `dt` seconds towards `input` (f32 or f64 values).
fn bar_levels_step<T>(levels: BarLevel[:], input: const T[:], dt: f64, motion: BarMotion = BarMotion { .. }) {
    let step = detail_clean(dt, 0.0, 1.0);
    for i in min(levels.len, input.len) { detail_bar_follow(levels[i], input[i], step, motion); }
}

// Upright bars of smoothed levels with their peaks as caps.
fn level_bars(frame: loon::Frame&, area: loon::Rect, levels: const BarLevel[:], options: Bars = Bars { .. }) {
    detail_bars(frame, area, levels, levels, options, false);
}

// Smoothed levels with peak hold in growable arrays, one entry per input value, for a caller that owns the state as a
// local. Draw `levels` with `peaks` as the caps.
root struct BarState {
    levels: f64[>..] = [],
    peaks:  f64[>..] = [],
    held:   f64[>..] = [],
}

// Advance by `dt` seconds towards `input`. A change in the number of inputs starts over from the input.
fn bar_state_step(state: BarState&, input: const f64[:], dt: f64, motion: BarMotion = BarMotion { .. }) {
    if state.levels.len != input.len {
        state.levels.clear();
        state.peaks.clear();
        state.held.clear();
        for value in input {
            state.levels.push(detail_clean(value, 0.0, 1.0));
            state.peaks.push(detail_clean(value, 0.0, 1.0));
            state.held.push(0.0);
        }
        return;
    }
    let step = detail_clean(dt, 0.0, 1.0);
    for i in input.len {
        var bar = BarLevel { state.levels[i], state.peaks[i], state.held[i] };
        detail_bar_follow(bar, input[i], step, motion);
        state.levels[i] = bar.level;
        state.peaks[i] = bar.peak;
        state.held[i] = bar.held;
    }
}
