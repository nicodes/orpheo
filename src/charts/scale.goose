namespace charts;

import loon;
import std;

// The default look, in one place: a near-black ground and a signal scale from deep purple through magenta and red
// to bright orange and pale yellow. Every painter's options default to these; pass other values for another look.
let GROUND = 0x0b0b0c;
let BORDER = 0x292524;
let TEXT = 0xe7e5e4;
// Dim text: 6.6:1 on the ground, 5.8:1 on the unlit panels and 5.1:1 on a border-coloured band, in true colour and
// after 256-colour conversion (#949494); never under the 4.5:1 that small text needs.
let DIM = 0x9a948e;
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

// The same scale on a 256-colour terminal: SIGNAL_STOPS sampled at 32 even steps and converted together by Loon's
// `palette_ramp` (through `loon::color_scale`), so the bands climb steadily in lightness and never swing hue back and
// forth; 13 bands from the palette's greys 234 and 235 through 53, 89, 125, 161, 167, 202, 208, 214, 215, 221 to
// 222. Kept as a table so a frame never runs the conversion; tests/charts.goose checks it against Loon's own result.
let SIGNAL_RAMP_STEPS = 32;
const SIGNAL_RAMP_256: loon::Color[32] = [
    loon::Color.Indexed { 234 }, loon::Color.Indexed { 234 }, loon::Color.Indexed { 235 },
    loon::Color.Indexed { 235 }, loon::Color.Indexed { 53 }, loon::Color.Indexed { 53 }, loon::Color.Indexed { 53 },
    loon::Color.Indexed { 53 }, loon::Color.Indexed { 53 }, loon::Color.Indexed { 89 }, loon::Color.Indexed { 89 },
    loon::Color.Indexed { 89 }, loon::Color.Indexed { 125 }, loon::Color.Indexed { 125 },
    loon::Color.Indexed { 125 }, loon::Color.Indexed { 125 }, loon::Color.Indexed { 161 },
    loon::Color.Indexed { 167 }, loon::Color.Indexed { 167 }, loon::Color.Indexed { 167 },
    loon::Color.Indexed { 167 }, loon::Color.Indexed { 202 }, loon::Color.Indexed { 202 },
    loon::Color.Indexed { 208 }, loon::Color.Indexed { 208 }, loon::Color.Indexed { 208 },
    loon::Color.Indexed { 214 }, loon::Color.Indexed { 215 }, loon::Color.Indexed { 215 },
    loon::Color.Indexed { 221 }, loon::Color.Indexed { 222 }, loon::Color.Indexed { 222 },
];

// A colour scale: stops at positions in 0..1, sampled with straight interpolation between neighbouring stops; or, when
// `ramp` is given, its colours, already converted for the terminal (in even steps, the first for 0 and the last for
// 1); or, when `stepped`, the nearest stop's own colour (for 16 colours, where an interpolated colour would land on an
// unrelated palette entry).
struct ColorScale {
    stops:   const loon::GradientStop[:] = SIGNAL_STOPS[..],
    stepped: bool                        = false,
    ramp:    const loon::Color[:]        = SIGNAL_RAMP_256[..0],
}

// The colour at `position`; NaN and positions below 0 give the first stop, positions above 1 the last.
// A scale with no usable stop gives the terminal's default colour.
fn scale_color(scale: ColorScale, position: f64) -> loon::Color {
    if scale.ramp.len > 0 {
        let at = detail_clean(position, 0.0, 1.0);
        return scale.ramp[clamp((at * (scale.ramp.len - 1) + 0.5) as! i64, 0, scale.ramp.len - 1)];
    }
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
