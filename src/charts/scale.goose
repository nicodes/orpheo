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

// A colour scale: stops at positions in 0..1, sampled with straight interpolation between neighbouring stops.
struct ColorScale { stops: const loon::GradientStop[:] = SIGNAL_STOPS[..] }

// The colour at `position`; NaN and positions below 0 give the first stop, positions above 1 the last.
// A scale with no usable stop gives the terminal's default colour.
fn scale_color(scale: ColorScale, position: f64) -> loon::Color {
    return loon::gradient_color(scale.stops, position, loon::Color.Default);
}

fn ground_style() -> loon::Style { return loon::Style { fg: loon::rgb(TEXT), bg: loon::rgb(GROUND), .. }; }
