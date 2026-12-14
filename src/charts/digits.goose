namespace charts;

import loon;
import math;
import std;

// Large numerals from a 3 by 5 pixel font: five rows tall in whole cells (each font pixel two cells wide, so the
// figures keep their shape) when the area has five rows, three rows tall in half-cell pixels when it has three or
// four, and plain bold text below that. A small unit label follows in normal text on the bottom row.
struct Digits {
    color: loon::Color = loon::Color.Rgb { 0xf8, 0xa2, 0x1c },
    // Put the figures and unit against the area's right edge instead of its left.
    right:  bool        = false,
    unit:   loon::Style = loon::Style { fg: loon::Color.Rgb { 0x9a, 0x94, 0x8e }, bg: loon::Color.Rgb { 0x0b, 0x0b, 0x0c }, .. },
    ground: loon::Style = ground_style(),
}

// Rows of each glyph, top first, three bits each with the leftmost pixel in the highest bit.
struct DigitGlyph {
    char:  u8,
    width: i64,
    rows:  u8[5],
}

const DIGIT_FONT: DigitGlyph[15] = [
    DigitGlyph { '0', 3, [7, 5, 5, 5, 7] },
    DigitGlyph { '1', 3, [2, 6, 2, 2, 7] },
    DigitGlyph { '2', 3, [7, 1, 7, 4, 7] },
    DigitGlyph { '3', 3, [7, 1, 7, 1, 7] },
    DigitGlyph { '4', 3, [5, 5, 7, 1, 1] },
    DigitGlyph { '5', 3, [7, 4, 7, 1, 7] },
    DigitGlyph { '6', 3, [7, 4, 7, 5, 7] },
    DigitGlyph { '7', 3, [7, 1, 1, 1, 1] },
    DigitGlyph { '8', 3, [7, 5, 7, 5, 7] },
    DigitGlyph { '9', 3, [7, 5, 7, 1, 7] },
    DigitGlyph { '.', 1, [0, 0, 0, 0, 1] },
    DigitGlyph { ':', 1, [0, 1, 0, 1, 0] },
    DigitGlyph { '-', 3, [0, 0, 7, 0, 0] },
    DigitGlyph { '+', 3, [0, 2, 7, 2, 0] },
    DigitGlyph { ' ', 2, [0, 0, 0, 0, 0] },
];

// The glyph for a byte; anything the font lacks is drawn as a space.
fn detail_digit_glyph(char: u8) -> DigitGlyph {
    for glyph in DIGIT_FONT { if glyph.char == char { return glyph; } }
    return DIGIT_FONT[DIGIT_FONT.len - 1];
}

// Width in font pixels, with one pixel between glyphs.
fn detail_digits_width(text: const u8[:]) -> i64 {
    var width: i64 = 0;
    for char, i in text { width += detail_digit_glyph(char).width + (if i > 0 { 1 } else { 0 }); }
    return width;
}

// The size the figures get in `area`: 2 is five rows of whole cells two wide per font pixel, 1 is three rows of
// half-cell pixels, 0 is plain text; and the columns the figures and unit then take (the unit only when it fits).
fn digits_layout(area: loon::Rect, text: const u8[:], unit: const u8[:]) -> i64, i64 {
    let width:  i64 = max(0, area.width);
    let height: i64 = max(0, area.height);
    let pixels = detail_digits_width(text);
    var size = 0;
    if height >= 5 && pixels * 2 <= width { size = 2; }
    else if height >= 3 && pixels <= width { size = 1; }
    var used = if size == 0 { min(loon::text_width(text), width) } else { pixels * size };
    if unit.len > 0 && used + 1 + loon::text_width(unit) <= width { used += 1 + loon::text_width(unit); }
    return size, used;
}

// True when `text` fits `area` as large figures (not as plain text) and the unit fits beside them.
fn digits_fit(area: loon::Rect, text: const u8[:], unit: const u8[:]) -> bool {
    let size, used = digits_layout(area, text, unit);
    return size > 0 && (unit.len == 0 || used > detail_digits_width(text) * size);
}

// Draw `text` (digits, '.', ':', '-', '+' and spaces) at the area's top left (top right with `options.right`), then
// `unit`. Returns the number of columns used.
fn digits(frame: loon::Frame&, area: loon::Rect, text: const u8[:], unit: const u8[:], options: Digits = Digits { .. }) -> i64 {
    let box = detail_box(frame, area);
    loon::fill(frame, box, options.ground);
    if box.width == 0 || box.height == 0 { return 0; }
    let pixels = detail_digits_width(text);
    let size, total = digits_layout(box, text, unit);
    let left: i64 = if options.right { box.x + box.width - total } else { box.x };
    var used:   i64 = 0;
    var bottom: i64 = 0;
    if size == 0 {
        loon::text(frame, box, left as i32, box.y, text, loon::Style { fg: options.color, bg: options.ground.bg, bold: true, .. });
        used = min(loon::text_width(text), box.width);
    } else {
        // Written as block glyphs in the foreground colour rather than through a Loon surface, whose solid cells are
        // spaces with a background colour that vanish on a monochrome terminal.
        let ink = loon::Style { fg: options.color, bg: options.ground.bg, .. };
        var x: i64 = 0;
        for char in text {
            let glyph = detail_digit_glyph(char);
            for column in glyph.width {
                let shift = glyph.width - 1 - column;
                if size == 2 {
                    for row in 5 {
                        if (glyph.rows[row] >> shift) & 1 != 0 {
                            detail_paint_cell(frame, left + (x + column) * 2, box.y + row, "█", ink);
                            detail_paint_cell(frame, left + (x + column) * 2 + 1, box.y + row, "█", ink);
                        }
                    }
                } else {
                    // Font rows 0..4 sit one half-cell down, in half-cell rows 1..5 of three cells.
                    for cell in 3 {
                        let upper = cell * 2 - 1;
                        let top = upper >= 0 && (glyph.rows[upper] >> shift) & 1 != 0;
                        let bottom = (glyph.rows[upper + 1] >> shift) & 1 != 0;
                        if top || bottom {
                            detail_paint_cell(frame, left + x + column, box.y + cell,
                                              if top && bottom { "█" } else if top { "▀" } else { "▄" }, ink);
                        }
                    }
                }
            }
            x += glyph.width + 1;
        }
        used = pixels * size;
        bottom = if size == 2 { 4 } else { 2 };
    }
    // The unit goes beside the figures only when it fits whole.
    if unit.len > 0 && used + 1 + loon::text_width(unit) <= box.width {
        loon::text(frame, box, (left + used + 1) as i32, (box.y + bottom) as i32, unit, options.unit);
        used += 1 + loon::text_width(unit);
    }
    return used;
}
