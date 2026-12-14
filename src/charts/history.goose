namespace charts;

import loon;
import math;
import std;

// A filled line chart of recent values, oldest at the left: solid columns at eighth-of-a-cell height resolution,
// the top cell of each column in the line colour and the rest in the fill colour.
struct AreaHistory {
    fill:   loon::Color = loon::Color.Rgb { 0x45, 0x12, 0x5a },
    line:   loon::Color = loon::Color.Rgb { 0xf8, 0xa2, 0x1c },
    ground: loon::Style = ground_style(),
    // When `graded`, every cell takes the scale's colour at its height (from `low` at the baseline to `high` at the
    // top) instead of `fill` and `line`, so the area reads as one smooth shape.
    graded: bool       = false,
    scale:  ColorScale = ColorScale { .. },
    low:    f64        = 0.0,
    high:   f64        = 1.0,
    // With `graded`, colour each column by its own value instead of each cell by its height: its top cell in the
    // value's colour and the area under it darker, so a louder moment reads as a brighter ridge.
    by_value: bool = false,
}

// `values` in 0..1. More values than columns keep each column's largest, so the whole window stays in view;
// fewer spread over the width.
fn area_history<T>(frame: loon::Frame&, area: loon::Rect, values: const T[:], options: AreaHistory = AreaHistory { .. }) {
    let box = detail_box(frame, area);
    loon::fill(frame, box, options.ground);
    if box.width == 0 || box.height == 0 || values.len == 0 { return; }
    let width: i64 = box.width;
    let rows:  i64 = box.height;
    let total = rows * 8;
    for column in width {
        let first, last = detail_bucket(values.len, width, column);
        let value = detail_bucket_max(values, first, last, 0.0, 1.0);
        let height = (value * total + 0.5) as! i64;
        if height == 0 { continue; }
        let top = total - height;
        for row in top / 8..rows {
            let color = if options.graded && options.by_value {
                // The top cell in the value's own colour, the area under it a darker step of it: a ridge over a shadow.
                let shade = if row == top / 8 { value } else { value * 0.5 };
                scale_color(options.scale, options.low + (options.high - options.low) * shade)
            } else if options.graded {
                scale_color(options.scale, options.low + (options.high - options.low) * (rows - row - 0.5) / rows)
            } else if row == top / 8 { options.line } else { options.fill };
            detail_column_span(frame, box.x + column, box.y + row, top - row * 8, 8, color, options.ground);
        }
    }
}

// A one-colour sparkline of values in 0..1 through Loon's own sparkline, which takes whole numbers and shows the
// first values that fit; this adapter scales to whole numbers and keeps each column's largest so the whole series
// fits. NaN values show as missing.
fn spark<T>(frame: loon::Frame&, area: loon::Rect, values: const T[:], style: loon::Style = ground_style()) {
    let box = detail_box(frame, area);
    if box.width == 0 || box.height == 0 { loon::fill(frame, box, style); return; }
    var bars: loon::SparkBar[>..] = [];
    let width: i64 = box.width;
    let slots = min(values.len, width);
    for slot in slots {
        let first, last = detail_bucket(values.len, slots, slot);
        var missing = true;
        for i in first..last { if !is_nan(values[i]) { missing = false; } }
        let value = detail_bucket_max(values, first, last, 0.0, 1.0);
        bars.push(loon::SparkBar { (value * 8000.0 + 0.5) as! u64, !missing, .. });
    }
    loon::sparkline(frame, box, bars, loon::Sparkline { style: style, maximum: 8000, .. });
}
