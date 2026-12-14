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
    // Quiet marks over a chart: held peaks.
    mark: u32 = 0x57534e,
    // The signal scale, low to high, as the chart painters take it, and whether the terminal has few colours (256 or
    // 16), where mixing two colours would land on an unrelated palette entry. In 256 colours the scale is drawn from
    // `ramp`, the stops sampled in even steps and converted together by Loon's `palette_ramp` (`theme_for`), so the
    // bands climb steadily; in 16 from its stops only.
    signal:  loon::GradientStop[7]                    = charts::SIGNAL_STOPS,
    stepped: bool                                     = false,
    ramp:    loon::Color[..charts::SIGNAL_RAMP_STEPS] = [],
    // The terminal's colour profile, from the session. Loon converts every colour to it; panels read it only where a
    // fewer-colour terminal needs a different glyph or attribute to show the same thing (see `look_by_glyph`).
    profile: loon::ColorProfile = loon::ColorProfile.TrueColor,
}

// The theme for a terminal's colour profile. In 256 colours the signal scale is drawn from the ramp Loon converts as a
// whole (see `scale`); in 16 colours from its stops only. In 16 colours the border
// and unlit greys (#292524, #1c1917) would land on black, the ground's own entry, so panel borders, unlit beats and
// empty steps would vanish; there they take a grey that lands on dark grey instead.
fn theme_for(profile: loon::ColorProfile) -> Theme {
    var theme = Theme { profile: profile, .. };
    theme.stepped = profile == loon::ColorProfile.Ansi256 || profile == loon::ColorProfile.Ansi16;
    if profile == loon::ColorProfile.Ansi256 {
        var converted = loon::ColorScale { .. };
        loon::color_scale(converted, theme.signal[..], profile, charts::SIGNAL_RAMP_STEPS);
        for c in converted.colors { if theme.ramp.len < charts::SIGNAL_RAMP_STEPS { theme.ramp.push(c); } }
    }
    if profile == loon::ColorProfile.Ansi16 {
        if !shows_on_ground(theme, theme.border) { theme.border = 0x57534e; }
        if !shows_on_ground(theme, theme.unlit) { theme.unlit = 0x44403c; }
    }
    return theme;
}

// True where colour alone cannot carry a distinction, so a panel should add a glyph or attribute: monochrome.
fn look_by_glyph(theme: const Theme&) -> bool { return theme.profile == loon::ColorProfile.Monochrome; }

// True when a background of `hex` shows apart from the ground on this terminal (after Loon's conversion).
fn shows_on_ground(theme: const Theme&, hex: u32) -> bool {
    return loon::color_for_profile(color(hex), theme.profile) != loon::color_for_profile(color(theme.ground), theme.profile);
}

// A background highlight (selection, flash) that stays visible: the colour, plus reverse video where the colour would
// land on the ground's own (always in monochrome; in 16 colours for dark tints such as the flash's #45125a).
fn highlight_patch(theme: const Theme&, hex: u32) -> loon::StylePatch {
    if shows_on_ground(theme, hex) { return loon::StylePatch { bg: loon::ColorChange.Set { color(hex) }, .. }; }
    return loon::StylePatch { reverse: loon::Toggle.On, .. };
}

// Sounding words: pale text on dark orange, or reverse video where those do not show apart from the ground.
fn sounding_patch(theme: const Theme&) -> loon::StylePatch {
    if shows_on_ground(theme, theme.sounding_bg) {
        return loon::StylePatch { fg: loon::ColorChange.Set { color(theme.sounding_fg) },
                                  bg: loon::ColorChange.Set { color(theme.sounding_bg) }, .. };
    }
    return loon::StylePatch { reverse: loon::Toggle.On, .. };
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

fn scale(theme: const Theme&) -> charts::ColorScale {
    if theme.ramp.len > 0 { return charts::ColorScale { stops: theme.signal[..], ramp: theme.ramp[..], .. }; }
    return charts::ColorScale { stops: theme.signal[..], stepped: theme.stepped, .. };
}

// The colour of a level 0..1 on the signal scale.
fn signal_color(theme: const Theme&, level: f64) -> loon::Color { return charts::scale_color(scale(theme), level); }

fn ground_of(theme: const Theme&) -> loon::Style { return style_text(theme); }

// Where quiet starts on the signal scale for charts that colour whole areas (spectrogram, meters): above the scale's
// first steps, which in 256 colours are the palette's dark grey 234 and deep purple 53 and would read as holes in the picture.
let QUIET_FLOOR = 0.14;
