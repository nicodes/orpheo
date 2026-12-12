namespace charts;

import loon;
import math;
import std;

// One dot on a ring: ring 0 is the outermost; `turn` is the angle in turns, 0 at the top, growing clockwise.
struct PolarDot {
    ring:  i64,
    turn:  f64,
    color: loon::Color,
}

// Concentric rings of dots and a rotating hand, kept round by correcting for the cell's aspect ratio.
struct Polar {
    rings: i64 = 3,
    // Radii of the outermost and innermost rings, as fractions of the largest circle that fits.
    outer: f64 = 0.92,
    inner: f64 = 0.45,
    // A cell's height divided by its width; 2 suits most terminal fonts.
    aspect: f64 = 2.0,
    // Dot size in half-block pixels (one cell wide, half a cell tall); 0 picks one from the radius.
    dot:       i64               = 0,
    hand:      loon::Color       = loon::Color.Rgb { 0xf8, 0xa2, 0x1c },
    hand_mode: loon::SurfaceMode = loon::SurfaceMode.Braille,
    ground:    loon::Style       = ground_style(),
}

fn detail_polar_radius(options: Polar, ring: i64) -> f64 {
    let outer = detail_clean(options.outer, 0.0, 1.0);
    if options.rings <= 1 { return outer; }
    let inner = detail_clean(options.inner, 0.0, 1.0);
    return outer + (inner - outer) * ring / (options.rings - 1);
}

// Dots on rings, and a hand at `hand` turns (NaN draws none). Geometry is in cell widths: the area is `width` wide
// and `height * aspect` tall. Dots on rings outside 0..rings and dots at NaN angles are not drawn. Colours must be
// RGB: Loon's surface treats default and palette colours as transparent.
fn polar(frame: loon::Frame&, area: loon::Rect, dots: const PolarDot[:], hand: f64, options: Polar = Polar { .. }) {
    let box = detail_box(frame, area);
    loon::fill(frame, box, options.ground);
    if box.width == 0 || box.height == 0 { return; }
    let aspect = detail_clean(options.aspect, 0.25, 4.0);
    let wide: f64 = box.width;
    let tall = box.height * aspect;
    let radius = min(wide, tall) / 2.0;
    let center_x = wide / 2.0;
    let center_y = tall / 2.0;
    if is_finite(hand) {
        var surface = loon::Surface { .. };
        let pixels_wide, pixels_high = loon::surface_size_for(box, options.hand_mode);
        if loon::surface_begin(surface, pixels_wide, pixels_high) {
            // Pixels per cell width across and down.
            let across = pixels_wide / wide;
            let down = pixels_high / tall;
            let angle = fract(hand) * TAU - PI / 2.0;
            let reach = radius * detail_clean(options.outer, 0.0, 1.0);
            let x0 = (center_x * across) as! i32;
            let y0 = (center_y * down) as! i32;
            let x1 = ((center_x + cos(angle) * reach) * across) as! i32;
            let y1 = ((center_y + sin(angle) * reach) * down) as! i32;
            loon::surface_line(surface, x0, y0, x1, y1, loon::pixel_of(options.hand));
            loon::render_surface(frame, box, surface, options.hand_mode);
        }
    }
    if dots.len == 0 { return; }
    var surface = loon::Surface { .. };
    let pixels_wide, pixels_high = loon::surface_size_for(box, loon::SurfaceMode.HalfBlock);
    if !loon::surface_begin(surface, pixels_wide, pixels_high) { return; }
    let down = pixels_high / tall;
    let size = if options.dot > 0 { min(options.dot, 64) } else { clamp((radius * 0.08 + 0.5) as! i64, 1, 3) };
    for dot in dots {
        if dot.ring < 0 || dot.ring >= options.rings || !is_finite(dot.turn) { continue; }
        let angle = fract(dot.turn) * TAU - PI / 2.0;
        let r = radius * detail_polar_radius(options, dot.ring);
        let x = (center_x + cos(angle) * r) - size / 2.0;
        let y = (center_y + sin(angle) * r) * down - size / 2.0;
        loon::surface_fill_rect(surface, loon::Rect { (x + 0.5) as! i32, (y + 0.5) as! i32, size as i32, size as i32 },
                                loon::pixel_of(dot.color));
    }
    loon::render_surface(frame, box, surface, loon::SurfaceMode.HalfBlock);
}
