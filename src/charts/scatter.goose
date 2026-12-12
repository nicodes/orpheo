namespace charts;

import loon;
import math;
import std;

// A point of a scatter chart, both coordinates in -1..1 (+1 at the right and at the top).
struct ScatterPoint {
    x:     f64,
    y:     f64,
    color: loon::Color,
}

struct Scatter {
    // The vertical centre line, drawn as text behind the points; the default colour draws none.
    axis:   loon::Color       = loon::Color.Rgb { 0x29, 0x25, 0x24 },
    mode:   loon::SurfaceMode = loon::SurfaceMode.Braille,
    ground: loon::Style       = ground_style(),
}

// Points one pixel each; coordinates outside -1..1 are held at the edge and NaN points are not drawn. Where several
// points share a cell, the cell shows their average colour (Braille cells hold one colour). Colours must be RGB:
// Loon's surface treats default and palette colours as transparent.
fn scatter(frame: loon::Frame&, area: loon::Rect, points: const ScatterPoint[:], options: Scatter = Scatter { .. }) {
    let box = detail_box(frame, area);
    loon::fill(frame, box, options.ground);
    if box.width == 0 || box.height == 0 { return; }
    if options.axis != loon::Color.Default {
        let x = box.x + box.width / 2;
        let line = loon::Style { fg: options.axis, bg: options.ground.bg, .. };
        for row in box.height { detail_paint_cell(frame, x, box.y + row, "│", line); }
    }
    if points.len == 0 { return; }
    var surface = loon::Surface { .. };
    let width, height = loon::surface_size_for(box, options.mode);
    if !loon::surface_begin(surface, width, height) { return; }
    for point in points {
        if is_nan(point.x) || is_nan(point.y) { continue; }
        let x = detail_pixel_of((point.x + 1.0) / 2.0, width) as i32;
        let y = detail_pixel_of((1.0 - point.y) / 2.0, height) as i32;
        loon::surface_draw(surface, x, y, loon::pixel_of(point.color));
    }
    loon::render_surface(frame, box, surface, options.mode);
}
