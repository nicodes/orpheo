namespace charts;

import loon;
import math;
import std;

// One rectangle on a time-by-row grid: it starts at `start` and lasts `length`, in the caller's time unit, on
// `row` (row 0 at the top).
struct GridBlock {
    start:  f64,
    length: f64,
    row:    i64,
    color:  loon::Color,
}

// A grid of rows over a window of time, such as a piano roll or step lanes.
struct BlockGrid {
    // The window of time shown: from `start`, `span` long.
    start: f64 = 0.0,
    span:  f64 = 1.0,
    rows:  i64 = 12,
    // A grid line every `every` time units from 0; 0 or less draws none.
    every:    f64               = 0.25,
    grid:     loon::Color       = loon::Color.Rgb { 0x1c, 0x19, 0x17 },
    playhead: loon::Color       = loon::Color.Rgb { 0xf8, 0xa2, 0x1c },
    mode:     loon::SurfaceMode = loon::SurfaceMode.HalfBlock,
    ground:   loon::Style       = ground_style(),
    // An optional gutter of row labels at the left, `label_width` columns wide: `labels` holds one label per row,
    // separated by line breaks, each written on the middle cell row of its row and cut to the gutter.
    labels:      const u8[:] = "",
    label_width: i32         = 0,
    label:       loon::Style = loon::Style { fg: loon::Color.Rgb { 0x9a, 0x94, 0x8e }, bg: loon::Color.Rgb { 0x0b, 0x0b, 0x0c }, .. },
}

// The surface pixel of time `time` in the window, unclamped (as a float, so far-away times stay exact).
fn detail_time_pixel(options: BlockGrid, time: f64, pixels: i64) -> f64 {
    return (time - options.start) / options.span * pixels;
}

// Blocks with their own colours, grid lines and a playhead at time `playhead` (NaN, or outside the window, draws
// none). Each block keeps one empty pixel at its right end and, when a row is at least three pixels tall, at its
// bottom, so neighbours stay apart. Blocks outside the window or on rows outside 0..rows are not drawn. A
// colour may be RGB or a palette entry; `Color.Default` draws nothing.
fn blocks(frame: loon::Frame&, area: loon::Rect, items: const GridBlock[:], playhead: f64,
          options: BlockGrid = BlockGrid { .. }) {
    var box = detail_box(frame, area);
    loon::fill(frame, box, options.ground);
    if options.label_width > 0 && options.labels.len > 0 && options.rows >= 1 && box.width > options.label_width {
        let gutter = loon::Rect { box.x, box.y, options.label_width, box.height };
        let cell_rows: i64 = box.height;
        var row = 0;
        each_split(options.labels, '\n') {
            if row < options.rows {
                // The middle of the row's band of cell rows.
                let top = row * cell_rows / options.rows;
                let bottom = max(top + 1, (row + 1) * cell_rows / options.rows);
                loon::text(frame, gutter, box.x, (box.y + (top + bottom - 1) / 2) as i32, it, options.label);
            }
            row += 1;
        };
        box = loon::Rect { box.x + options.label_width, box.y, box.width - options.label_width, box.height };
    }
    if box.width == 0 || box.height == 0 || !(options.span > 0.0) || !is_finite(options.start)
        || !is_finite(options.span) || options.rows < 1 { return; }
    let width: i64 = box.width;
    var surface = loon::Surface { .. };
    let pixels_wide, pixels_high = loon::surface_size_for(box, options.mode);
    if !loon::surface_begin(surface, pixels_wide, pixels_high) { return; }
    let rows = options.rows;
    let rows_high: i64 = pixels_high;
    for item in items {
        if item.row < 0 || item.row >= rows || !(item.length > 0.0) { continue; }
        let from = detail_time_pixel(options, item.start, pixels_wide);
        let to = detail_time_pixel(options, item.start + item.length, pixels_wide);
        if !(to > 0.0) || !(from < pixels_wide) { continue; }
        let left = max(0.0, floor(from + 0.5)) as! i64;
        var right = min(pixels_wide as f64, floor(to + 0.5)) as! i64;
        if right - left >= 2 { right -= 1; }
        if right <= left { right = left + 1; }
        let top = item.row * rows_high / rows;
        var bottom = (item.row + 1) * rows_high / rows;
        if bottom - top >= 3 { bottom -= 1; }
        if bottom <= top { continue; }
        loon::surface_fill_rect(surface, loon::Rect { left as i32, top as i32, (right - left) as i32, (bottom - top) as i32 },
                                loon::pixel_of(item.color));
    }
    // Solid cells as full blocks, so they show in monochrome and in text captures too.
    loon::render_surface(frame, box, surface, options.mode, true);
    // Grid lines as thin marks at the left of their column, only in cells no block covers, so they stay a quiet
    // guide and never read as bars.
    if options.every > 0.0 && options.span / options.every <= width {
        // Counted, not accumulated, so a window far from 0 still ends.
        let first = ceil(options.start / options.every);
        let line_style = loon::Style { fg: options.grid, bg: options.ground.bg, .. };
        for k in (options.span / options.every) as! i64 + 1 {
            let line = (first + k) * options.every;
            if !(line < options.start + options.span) { break; }
            let column = detail_clean(detail_time_pixel(options, line, width) + 0.5, 0.0, width) as! i64;
            if column >= width { continue; }
            for row in box.height {
                if loon::glyph_at(frame, (box.x + column) as i32, box.y + row) == " " { detail_paint_cell(frame, box.x + column, box.y + row, "▏", line_style); }
            }
        }
    }
    if playhead >= options.start && playhead <= options.start + options.span {
        let column = min(width - 1, detail_time_pixel(options, playhead, width) as! i64);
        for row in box.height {
            let cell, _ = loon::cell_at(frame, (box.x + column) as i32, box.y + row);
            // Over a solid block the line keeps the block's colour around it.
            let solid = loon::glyph_at(frame, (box.x + column) as i32, box.y + row) == "█";
            detail_paint_cell(frame, box.x + column, box.y + row, "▏",
                              loon::Style { fg: options.playhead, bg: if solid { cell.style.fg } else { cell.style.bg }, .. });
        }
    }
}
