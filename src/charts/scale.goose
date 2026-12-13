namespace charts;

import loon;
import std;

// The default look, in one place: a near-black ground and a signal scale from deep purple through magenta and red
// to bright orange and pale yellow. Every painter's options default to these; pass other values for another look.
let GROUND = 0x0b0b0c;
let BORDER = 0x292524;
let TEXT = 0xe7e5e4;
let DIM = 0x8a8580;
let ACCENT = 0xf8a21c;
let HIGHLIGHT = 0xfde68a;
// The colour a lit element shows when it is off: beat lights, unlit steps, empty polar dots.
let UNLIT = 0x1c1917;

const SIGNAL_STOPS: loon::GradientStop[7] = [
    loon::GradientStop { 0.0, 0x1b1030 },
    loon::GradientStop { 1.0 / 6.0, 0x45125a },
    loon::GradientStop { 2.0 / 6.0, 0x86195d },
    loon::GradientStop { 3.0 / 6.0, 0xc62a4a },
    loon::GradientStop { 4.0 / 6.0, 0xee5f2c },
    loon::GradientStop { 5.0 / 6.0, 0xf8a21c },
    loon::GradientStop { 1.0, 0xfde68a },
];

// The same scale for a 256-colour terminal: each stop is an exact entry of the xterm palette (234, 53, 89, 161, 202,
// 214, 222), so a stepped scale (below) shows only these and never the in-between cube colours a smooth gradient lands
// on.
const SIGNAL_STOPS_256: loon::GradientStop[7] = [
    loon::GradientStop { 0.0, 0x1c1c1c },
    loon::GradientStop { 1.0 / 6.0, 0x5f005f },
    loon::GradientStop { 2.0 / 6.0, 0x87005f },
    loon::GradientStop { 3.0 / 6.0, 0xd7005f },
    loon::GradientStop { 4.0 / 6.0, 0xff5f00 },
    loon::GradientStop { 5.0 / 6.0, 0xffaf00 },
    loon::GradientStop { 1.0, 0xffd787 },
];

// A colour scale: stops at positions in 0..1, sampled with straight interpolation between neighbouring stops, or, when
// `stepped`, as the nearest stop's own colour (for terminals with few colours, where an interpolated colour would land
// on an unrelated palette entry).
struct ColorScale {
    stops:   const loon::GradientStop[:] = SIGNAL_STOPS[..],
    stepped: bool                        = false,
}

// The colour at `position`; NaN and positions below 0 give the first stop, positions above 1 the last.
// A scale with no usable stop gives the terminal's default colour.
fn scale_color(scale: ColorScale, position: f64) -> loon::Color {
    if scale.stepped && scale.stops.len > 0 {
        let at = detail_clean(position, 0.0, 1.0);
        var best = 0;
        for i in scale.stops.len {
            if abs(scale.stops[i].position - at) < abs(scale.stops[best].position - at) { best = i; }
        }
        return loon::rgb(scale.stops[best].color);
    }
    return loon::gradient_color(scale.stops, position, loon::Color.Default);
}

// `color` moved `amount` (0..1) of the way towards `toward`. Palette entries are kept as they are: a terminal with a
// palette has no colour between two of its entries.
fn mix(color: loon::Color, toward: u32, amount: f64) -> loon::Color {
    let t = detail_clean(amount, 0.0, 1.0);
    return match color {
        Rgb c => {
            let red:      f64 = c.red;
            let green:    f64 = c.green;
            let blue:     f64 = c.blue;
            let to_red:   f64 = (toward >> 16) & 255;
            let to_green: f64 = (toward >> 8) & 255;
            let to_blue:  f64 = toward & 255;
            let r = red + (to_red - red) * t;
            let g = green + (to_green - green) * t;
            let b = blue + (to_blue - blue) * t;
            loon::Color.Rgb { (r + 0.5) as! u8, (g + 0.5) as! u8, (b + 0.5) as! u8 }
        },
        _ => color,
    };
}

fn ground_style() -> loon::Style { return loon::Style { fg: loon::rgb(TEXT), bg: loon::rgb(GROUND), .. }; }
