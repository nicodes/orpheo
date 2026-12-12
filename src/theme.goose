namespace orpheo;

import loon;

// The look, held as data so a user can change it later (a theme table in the configuration file). The default is the
// owner-approved theme: a near-black ground and a signal scale from deep purple through magenta and red to bright
// orange and pale yellow. Louder always reads as brighter and more orange. Loon degrades true colour to the
// terminal's palette when it has less.
//
// The defaults are the chart painters' own constants (src/charts/scale.goose); the panels pass this record's colours
// to the painters, so a changed theme reaches every chart.
struct Theme {
    ground: u32 = charts::GROUND,
    border: u32 = charts::BORDER,
    text:   u32 = charts::TEXT,
    dim:    u32 = charts::DIM,
    // Tempo, playhead, focus and key hints.
    accent:    u32 = charts::ACCENT,
    highlight: u32 = charts::HIGHLIGHT,
    // Keywords and errors in text; the deeper reds of the scale are too dark to read as text.
    keyword:     u32 = 0xfb7185,
    string:      u32 = 0xfde68a,
    sounding_bg: u32 = 0x7c2d12,
    sounding_fg: u32 = 0xffedd5,
    // Code: numbers and method names (from the signal scale's bright end), the selection, and the flash over what was
    // just evaluated.
    number:    u32 = 0xf8a21c,
    method:    u32 = 0xee5f2c,
    selection: u32 = 0x44403c,
    flash:     u32 = 0x45125a,
    // An element that is off: an unlit beat, an empty step.
    unlit: u32 = charts::UNLIT,
    // The signal scale, low to high, as the chart painters take it.
    signal: loon::GradientStop[7] = charts::SIGNAL_STOPS,
}

fn color(hex: u32) -> loon::Color { return loon::rgb(hex); }

fn style_text(theme: const Theme&) -> loon::Style { return loon::Style { fg: color(theme.text), bg: color(theme.ground), .. }; }
fn style_dim(theme: const Theme&) -> loon::Style { return loon::Style { fg: color(theme.dim), bg: color(theme.ground), .. }; }
fn style_accent(theme: const Theme&) -> loon::Style {
    return loon::Style { fg: color(theme.accent), bg: color(theme.ground), bold: true, .. };
}
fn style_keyword(theme: const Theme&) -> loon::Style { return loon::Style { fg: color(theme.keyword), bg: color(theme.ground), .. }; }
fn style_string(theme: const Theme&) -> loon::Style { return loon::Style { fg: color(theme.string), bg: color(theme.ground), .. }; }
fn style_border(theme: const Theme&) -> loon::Style { return loon::Style { fg: color(theme.border), bg: color(theme.ground), .. }; }
fn style_sounding(theme: const Theme&) -> loon::Style {
    return loon::Style { fg: color(theme.sounding_fg), bg: color(theme.sounding_bg), .. };
}
fn style_bar(theme: const Theme&) -> loon::Style { return loon::Style { fg: color(theme.ground), bg: color(theme.accent), bold: true, .. }; }

fn scale(theme: const Theme&) -> charts::ColorScale { return charts::ColorScale { stops: theme.signal[..] }; }

// The colour of a level 0..1 on the signal scale.
fn signal_color(theme: const Theme&, level: f64) -> loon::Color { return charts::scale_color(scale(theme), level); }

fn ground_of(theme: const Theme&) -> loon::Style { return style_text(theme); }
