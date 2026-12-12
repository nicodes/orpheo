namespace charts;

import loon;
import math;
import std;

// A horizontal level bar, coloured along its length from the scale, with eighth-of-a-cell resolution and a peak
// tick. Every row of the area shows the same bar, so it works at one row high.
struct Meter {
    scale: ColorScale = ColorScale { .. },
    low:   f64        = 0.0,
    high:  f64        = 1.0,
    // The unlit part of the bar, drawn as its background.
    track:  loon::Color = loon::Color.Rgb { 0x29, 0x25, 0x24 },
    peak:   loon::Color = loon::Color.Rgb { 0xe7, 0xe5, 0xe4 },
    ground: loon::Style = ground_style(),
}

// `level` and `peak` in 0..1; a peak of NaN, or not above the level, draws no tick.
fn meter(frame: loon::Frame&, area: loon::Rect, level: f64, peak: f64, options: Meter = Meter { .. }) {
    let box = detail_box(frame, area);
    loon::fill(frame, box, loon::Style { fg: options.ground.fg, bg: options.track, .. });
    if box.width == 0 || box.height == 0 { return; }
    let width: i64 = box.width;
    let eighths = (detail_clean(level, 0.0, 1.0) * width * 8 + 0.5) as! i64;
    let tick = if peak >= 0.0 { detail_clean(peak, 0.0, 1.0) } else { -1.0 };
    let tick_column = if tick * width * 8 > eighths { min(width - 1, (tick * width) as! i64) } else { -1 };
    for column in width {
        let lit = clamp(eighths - column * 8, 0, 8);
        let position = if width == 1 { 0.0 } else { column / ((width - 1) as f64) };
        let color = scale_color(options.scale, options.low + (options.high - options.low) * position);
        let x = box.x + column;
        for row in box.height {
            if column == tick_column && lit < 8 {
                detail_paint_cell(frame, x, box.y + row, if lit == 0 { "▕" } else { "▐" },
                                  loon::Style { fg: options.peak, bg: if lit == 0 { options.track } else { color }, .. });
            } else if lit > 0 {
                detail_paint_cell(frame, x, box.y + row, LEFT_EIGHTHS[lit], loon::Style { fg: color, bg: options.track, .. });
            }
        }
    }
}

// Lights in a row, such as beat lights or a 16-step bar: each segment is lit from the scale at its level, or shows
// the unlit colour at a level of 0 or NaN.
struct Segments {
    scale: ColorScale  = ColorScale { .. },
    unlit: loon::Color = loon::Color.Rgb { 0x1c, 0x19, 0x17 },
    // Empty columns after each segment, used only when every segment gets at least two columns.
    gap:    i32         = 1,
    ground: loon::Style = ground_style(),
    // Shade the glyph by level as well (░ off, ▒ low, ▓ high, █ full), for a terminal that shows no colour.
    shades: bool = false,
}

fn detail_shade(level: f64) -> const u8[:] {
    return if !(level > 0.0) { "░" } else if level < 0.5 { "▒" } else if level < 1.0 { "▓" } else { "█" };
}

// `levels` in 0..1, one per segment. More segments than columns keep each column's brightest.
fn segments<T>(frame: loon::Frame&, area: loon::Rect, levels: const T[:], options: Segments = Segments { .. }) {
    let box = detail_box(frame, area);
    loon::fill(frame, box, options.ground);
    if box.width == 0 || box.height == 0 || levels.len == 0 { return; }
    let width: i64 = box.width;
    let slots = min(levels.len, width);
    for slot in slots {
        let first, last = detail_bucket(levels.len, slots, slot);
        let level = detail_bucket_max(levels, first, last, 0.0, 1.0);
        let color = if level > 0.0 { scale_color(options.scale, level) } else { options.unlit };
        let left, right = detail_slot_columns(slots, width, slot, max(options.gap, 0));
        for column in left..right {
            for row in box.height {
                detail_paint_cell(frame, box.x + column, box.y + row, if options.shades { detail_shade(level) } else { "█" },
                                  loon::Style { fg: color, bg: options.ground.bg, .. });
            }
        }
    }
}
