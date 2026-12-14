// The chart painters, headlessly: exact cells and colours on small frames, the edge cases every painter must
// survive, and that nothing is ever written outside the area a painter is given.
import charts from "../src/charts";
import loon from "nicodes/loon@v0.7.1";
import math;
import std;

const SENTINEL = loon::Style { fg: loon::Color.Rgb { 0x12, 0x34, 0x56 }, bg: loon::Color.Rgb { 0x65, 0x43, 0x21 }, .. };

// A frame whose every cell holds a marker, so writes outside an area show.
fn mark(frame: loon::Frame&, width: i32, height: i32) {
    assert(loon::begin(frame, width, height));
    assert(loon::fill(frame, frame.area, "x", SENTINEL));
}

fn glyph(frame: const loon::Frame&, x: i32, y: i32) -> const u8[:] { return loon::glyph_at(frame, x, y); }

fn style(frame: const loon::Frame&, x: i32, y: i32) -> loon::Style {
    let cell, found = loon::cell_at(frame, x, y);
    assert(found);
    return cell.style;
}

fn fg(frame: const loon::Frame&, x: i32, y: i32) -> loon::Color { return style(frame, x, y).fg; }

fn signal(position: f64) -> loon::Color { return charts::scale_color(charts::ColorScale { .. }, position); }

let GROUND: loon::Color = loon::rgb(0x0b0b0c);

// Every cell outside `area` still holds the marker.
fn untouched_outside(frame: const loon::Frame&, area: loon::Rect) -> bool {
    for y in frame.area.height {
        for x in frame.area.width {
            if loon::contains(area, x, y) { continue; }
            if glyph(frame, x, y) != "x" || style(frame, x, y) != SENTINEL { return false; }
        }
    }
    return true;
}

fn scale() {
    let scale = charts::ColorScale { .. };
    assert(charts::scale_color(scale, 0.0) == loon::rgb(0x1b1030));
    assert(charts::scale_color(scale, 0.5) == loon::rgb(0xc62a4a));
    assert(charts::scale_color(scale, 1.0) == loon::rgb(0xfde68a));
    // Halfway between the first two stops, rounded per channel.
    assert(charts::scale_color(scale, 1.0 / 12.0) == loon::rgb(0x301145));
    assert(charts::scale_color(scale, NAN) == loon::rgb(0x1b1030));
    assert(charts::scale_color(scale, -3.0) == loon::rgb(0x1b1030));
    assert(charts::scale_color(scale, INF) == loon::rgb(0xfde68a));
    let none: loon::GradientStop[0] = [];
    assert(charts::scale_color(charts::ColorScale { none }, 0.5) == loon::Color.Default);
    assert(charts::ground_style().bg == GROUND);
}

fn bars() {
    var frame = loon::Frame { .. };
    mark(frame, 6, 3);
    let area = loon::Rect { 1, 0, 4, 2 };
    charts::bars(frame, area, [1.0, 0.5, 0.25, 0.0625], []);
    // Heights in eighths of 16: 16, 8, 4 and 1. Each cell takes the scale at the middle of its filled part.
    assert(glyph(frame, 1, 0) == "█" && fg(frame, 1, 0) == signal(0.75));
    assert(glyph(frame, 1, 1) == "█" && fg(frame, 1, 1) == signal(0.25));
    assert(glyph(frame, 2, 0) == " " && style(frame, 2, 0).bg == GROUND);
    assert(glyph(frame, 2, 1) == "█" && fg(frame, 2, 1) == signal(0.25));
    assert(glyph(frame, 3, 0) == " " && glyph(frame, 3, 1) == "▄" && fg(frame, 3, 1) == signal(0.125));
    assert(glyph(frame, 4, 1) == "▁" && fg(frame, 4, 1) == signal(1.0 / 32.0));
    assert(style(frame, 4, 1).bg == GROUND && !style(frame, 4, 1).reverse);
    assert(untouched_outside(frame, area));

    // A peak above the bar draws a cap at its height; one at or below it draws none.
    mark(frame, 3, 2);
    charts::bars(frame, loon::Rect { 0, 0, 3, 2 }, [0.25, 0.25, 0.5], [0.75, 0.25, 1.0]);
    assert(glyph(frame, 0, 0) == "─" && fg(frame, 0, 0) == loon::rgb(0xe7e5e4));
    assert(glyph(frame, 1, 0) == " ");
    assert(glyph(frame, 2, 0) == "▔" && glyph(frame, 2, 1) == "█");
    // Caps need one peak per value.
    mark(frame, 1, 2);
    charts::bars(frame, frame.area, [0.25], [0.75, 0.75]);
    assert(glyph(frame, 0, 0) == " ");

    // The low and high positions narrow the part of the scale used.
    mark(frame, 1, 1);
    charts::bars(frame, frame.area, [1.0], [], charts::Bars { low: 0.5, high: 0.5, .. });
    assert(fg(frame, 0, 0) == signal(0.5));
}

fn bar_layout() {
    // More values than columns: each column shows the largest of its values.
    var frame = loon::Frame { .. };
    mark(frame, 3, 1);
    charts::bars(frame, frame.area, [0.1, 1.0, 0.0, 0.0, 0.5, 0.2], []);
    assert(glyph(frame, 0, 0) == "█" && glyph(frame, 1, 0) == " " && glyph(frame, 2, 0) == "▄");
    // Fewer: equal bars with a gap when each gets two columns or more.
    mark(frame, 6, 1);
    charts::bars(frame, frame.area, [1.0, 1.0], []);
    assert(glyph(frame, 0, 0) == "█" && glyph(frame, 1, 0) == "█" && glyph(frame, 2, 0) == " ");
    assert(glyph(frame, 3, 0) == "█" && glyph(frame, 4, 0) == "█" && glyph(frame, 5, 0) == " ");
    // Between one and two columns each: no gaps, some bars a column wider.
    mark(frame, 6, 1);
    charts::bars(frame, frame.area, [1.0, 0.0, 1.0, 0.0], []);
    assert(glyph(frame, 0, 0) == "█" && glyph(frame, 1, 0) == " " && glyph(frame, 2, 0) == " ");
    assert(glyph(frame, 3, 0) == "█" && glyph(frame, 4, 0) == " " && glyph(frame, 5, 0) == " ");
    // No gap asked for.
    mark(frame, 4, 1);
    charts::bars(frame, frame.area, [1.0, 1.0], [], charts::Bars { gap: 0, .. });
    for x in 4 as i32 { assert(glyph(frame, x, 0) == "█"); }
}

fn mirrored() {
    var frame = loon::Frame { .. };
    mark(frame, 1, 2);
    charts::mirrored_bars(frame, frame.area, [0.5], []);
    // Half a row above the axis and half a row below it: the lower half of the top row, and the upper half of the
    // bottom row drawn as the lower half in reverse video.
    assert(glyph(frame, 0, 0) == "▄" && !style(frame, 0, 0).reverse && fg(frame, 0, 0) == signal(0.25));
    assert(glyph(frame, 0, 1) == "▄" && style(frame, 0, 1).reverse && fg(frame, 0, 1) == signal(0.25));
    // On an odd height the middle row holds the axis: a whole cell from half its height, a line below that.
    mark(frame, 2, 1);
    charts::mirrored_bars(frame, frame.area, [0.5, 0.25], []);
    assert(glyph(frame, 0, 0) == "█" && glyph(frame, 1, 0) == "─");
    // Peaks cap both ends.
    mark(frame, 1, 4);
    charts::mirrored_bars(frame, frame.area, [0.25], [1.0]);
    assert(glyph(frame, 0, 0) == "▔" && glyph(frame, 0, 3) == "▁");
    assert(glyph(frame, 0, 1) == "▄" && glyph(frame, 0, 2) == "▄" && style(frame, 0, 2).reverse);
}

fn bar_state() {
    var state = charts::BarState { .. };
    let still = charts::BarMotion { fall: 0.0, hold: 0.5, .. };
    charts::bar_state_step(state, [1.0, NAN], 0.1, still);
    // The first input is taken as is, NaN as 0.
    assert(state.levels[0] == 1.0 && state.peaks[0] == 1.0 && state.levels[1] == 0.0);
    charts::bar_state_step(state, [0.0, 2.0], 0.1, still);
    assert(state.levels[0] == 0.0 && state.peaks[0] == 1.0 && state.levels[1] == 1.0 && state.peaks[1] == 1.0);
    // Held for 0.6 seconds, past the hold: the peak falls at 0.6 heights a second for the step.
    charts::bar_state_step(state, [0.0, 1.0], 0.5, still);
    assert(abs(state.peaks[0] - 0.7) < 1.0e-9);
    // A NaN or negative step changes nothing.
    charts::bar_state_step(state, [0.0, 1.0], NAN, still);
    charts::bar_state_step(state, [0.0, 1.0], -1.0, still);
    assert(abs(state.peaks[0] - 0.7) < 1.0e-9);
    // Smoothing: one time constant covers 1 - 1/e of the way.
    charts::bar_state_step(state, [1.0], 0.1);
    charts::bar_state_step(state, [0.0], 0.12);
    assert(state.levels.len == 1 && abs(state.levels[0] - exp(-1.0)) < 1.0e-9);
    charts::bar_state_step(state, [], 0.1);
    assert(state.levels.len == 0 && state.peaks.len == 0);
}

fn trace() {
    var frame = loon::Frame { .. };
    mark(frame, 2, 2);
    charts::trace(frame, frame.area, [0.0, 0.0]);
    // A flat line on the top dot row of the lower cells; the zero line sits behind it.
    assert(glyph(frame, 0, 1) == "⠉" && glyph(frame, 1, 1) == "⠉" && fg(frame, 0, 1) == loon::rgb(0xf8a21c));
    assert(glyph(frame, 0, 0) == " " && style(frame, 0, 0).bg == GROUND);
    mark(frame, 3, 2);
    let none: f64[>..] = [];
    charts::trace(frame, frame.area, none[..], charts::Trace { axis: loon::Color.Default, .. });
    for x in 3 as i32 { assert(glyph(frame, x, 1) == " "); }
    charts::trace(frame, frame.area, none[..]);
    assert(glyph(frame, 0, 1) == "─");
    // NaN is drawn as 0, out of range at the edge: a line from the top-left pixel to the bottom-right one.
    mark(frame, 1, 1);
    charts::trace(frame, frame.area, [NAN, 1.0, -9.0], charts::Trace { axis: loon::Color.Default, .. });
    assert(glyph(frame, 0, 0) != " ");
    mark(frame, 2, 1);
    charts::trace(frame, frame.area, [1.0, -1.0], charts::Trace { axis: loon::Color.Default, .. });
    // Four pixels across, four down: the diagonal from the top left to the bottom right.
    assert(glyph(frame, 0, 0) == "⠑" && glyph(frame, 1, 0) == "⢄");
}

fn envelope() {
    var frame = loon::Frame { .. };
    mark(frame, 1, 4);
    charts::envelope(frame, frame.area, [1.0], NAN);
    let edge = loon::rgb(0xf8a21c);
    let fill = loon::rgb(0xee5f2c);
    assert(glyph(frame, 0, 0) == "█" && fg(frame, 0, 0) == edge && fg(frame, 0, 1) == fill);
    assert(fg(frame, 0, 2) == fill && fg(frame, 0, 3) == edge);
    mark(frame, 1, 2);
    charts::envelope(frame, frame.area, [0.5, -0.5], NAN);
    assert(glyph(frame, 0, 0) == "▄" && glyph(frame, 0, 1) == "▄" && style(frame, 0, 1).reverse);
    // The playhead column takes its colour, and marks the empty cells too.
    mark(frame, 3, 2);
    charts::envelope(frame, frame.area, [0.0, 0.0, 0.0], 0.5);
    assert(glyph(frame, 1, 0) == "│" && fg(frame, 1, 0) == loon::rgb(0xfde68a) && glyph(frame, 0, 0) == " ");
    mark(frame, 3, 2);
    charts::envelope(frame, frame.area, [1.0], 2.0);
    for x in 3 as i32 { assert(fg(frame, x, 0) == edge); }
}

fn heat() {
    var map = charts::HeatMap { .. };
    assert(!charts::heat_begin(map, 0, 4) && !charts::heat_begin(map, 4, -1) && !charts::heat_begin(map, 4194304, 2));
    charts::heat_push(map, [1.0]);
    assert(map.count == 0);
    assert(charts::heat_begin(map, 2, 3));
    charts::heat_push(map, [0.0, 1.0]);
    charts::heat_push(map, [1.0, NAN]);
    assert(charts::heat_value(map, 0, 0) == 1.0 && charts::heat_value(map, 0, 1) == 0.0);
    assert(charts::heat_value(map, 1, 1) == 1.0 && charts::heat_value(map, 2, 0) == 0.0);
    assert(charts::heat_value(map, -1, 0) == 0.0 && charts::heat_value(map, 0, 5) == 0.0);
    // Four values to two bands keep the larger of each pair; one value spreads to both.
    charts::heat_push(map, [0.0, 0.25, 0.5, 0.0]);
    assert(charts::heat_value(map, 0, 0) == 0.25 && charts::heat_value(map, 0, 1) == 0.5);
    charts::heat_push(map, [0.75]);
    assert(map.count == 3 && charts::heat_value(map, 0, 0) == 0.75 && charts::heat_value(map, 0, 1) == 0.75);
    assert(charts::heat_value(map, 2, 0) == 1.0);

    // Newest at the right; each cell is two pixels, band 1 on top. Columns without data keep the ground.
    var small = charts::HeatMap { .. };
    assert(charts::heat_begin(small, 2, 8));
    charts::heat_push(small, [1.0, 0.0]);
    charts::heat_push(small, [0.0, 0.5]);
    var frame = loon::Frame { .. };
    mark(frame, 3, 1);
    charts::heat_map(frame, frame.area, small);
    assert(glyph(frame, 0, 0) == " " && style(frame, 0, 0).bg == GROUND);
    assert(glyph(frame, 1, 0) == "▄" && fg(frame, 1, 0) == signal(1.0) && style(frame, 1, 0).bg == GROUND);
    assert(glyph(frame, 2, 0) == "▀" && fg(frame, 2, 0) == signal(0.5));
    // The cutoff hides the low values.
    charts::heat_map(frame, frame.area, small, charts::Heat { cutoff: 0.5, .. });
    assert(glyph(frame, 2, 0) == " " && glyph(frame, 1, 0) == "▄");
}

fn meter() {
    var frame = loon::Frame { .. };
    mark(frame, 6, 2);
    let area = loon::Rect { 1, 1, 4, 1 };
    charts::meter(frame, area, 0.53, NAN);
    let track = loon::rgb(0x292524);
    // 17 eighths of 32: two whole cells and an eighth, coloured along the length.
    assert(glyph(frame, 1, 1) == "█" && fg(frame, 1, 1) == signal(0.0) && style(frame, 1, 1).bg == track);
    assert(glyph(frame, 2, 1) == "█" && fg(frame, 2, 1) == signal(1.0 / 3.0));
    assert(glyph(frame, 3, 1) == "▏" && fg(frame, 3, 1) == signal(2.0 / 3.0));
    assert(glyph(frame, 4, 1) == " " && style(frame, 4, 1).bg == track);
    assert(untouched_outside(frame, area));
    charts::meter(frame, area, 0.25, 0.9);
    assert(glyph(frame, 4, 1) == "▕" && fg(frame, 4, 1) == loon::rgb(0xe7e5e4));
    // A peak at the level draws no tick.
    charts::meter(frame, area, 0.25, 0.25);
    assert(glyph(frame, 2, 1) == " " && glyph(frame, 4, 1) == " ");
    // Taller areas repeat the bar on every row.
    mark(frame, 2, 2);
    charts::meter(frame, frame.area, 1.0, NAN);
    assert(glyph(frame, 1, 0) == "█" && glyph(frame, 1, 1) == "█");
}

fn segments() {
    var frame = loon::Frame { .. };
    mark(frame, 8, 1);
    charts::segments(frame, frame.area, [1.0, 0.0, 0.5, NAN]);
    assert(glyph(frame, 0, 0) == "█" && fg(frame, 0, 0) == signal(1.0) && glyph(frame, 1, 0) == " ");
    assert(fg(frame, 2, 0) == loon::rgb(0x1c1917) && fg(frame, 4, 0) == signal(0.5) && fg(frame, 6, 0) == loon::rgb(0x1c1917));
    // Sixteen segments in eight columns keep the brightest of each pair.
    mark(frame, 8, 1);
    var levels: f64[>..] = [];
    for i in 16 { levels.push(if i == 3 { 1.0 } else { 0.0 }); }
    charts::segments(frame, frame.area, levels);
    assert(fg(frame, 1, 0) == signal(1.0) && fg(frame, 0, 0) == loon::rgb(0x1c1917) && glyph(frame, 1, 0) == "█");
    // With shades the glyph tells the levels apart without colour.
    mark(frame, 4, 1);
    charts::segments(frame, frame.area, [0.0, 0.3, 0.7, 1.0], charts::Segments { gap: 0, shades: true, .. });
    assert(glyph(frame, 0, 0) == "░" && glyph(frame, 1, 0) == "▒" && glyph(frame, 2, 0) == "▓" && glyph(frame, 3, 0) == "█");
}

fn blocks() {
    let red = loon::rgb(0xff0000);
    let options = charts::BlockGrid { span: 1.0, rows: 2, every: 0.0, .. };
    var frame = loon::Frame { .. };
    mark(frame, 8, 2);
    charts::blocks(frame, frame.area, [charts::GridBlock { 0.0, 0.5, 0, red }], NAN, options);
    // Pixels 0..3 of row 0 less the right gap: three solid cells, drawn as full blocks (text and background both the
    // block's colour) so they show without colour; row 0 is the top cell's two half-cell pixels.
    for x in 3 as i32 { assert(glyph(frame, x, 0) == "█" && fg(frame, x, 0) == red && style(frame, x, 0).bg == red); }
    assert(style(frame, 3, 0).bg == GROUND && style(frame, 0, 1).bg == GROUND);
    // Rows split into half cells when there are more rows than cell rows.
    mark(frame, 4, 1);
    charts::blocks(frame, frame.area, [charts::GridBlock { 0.5, 0.5, 1, red }], NAN, options);
    assert(glyph(frame, 2, 0) == "▄" && fg(frame, 2, 0) == red && glyph(frame, 3, 0) == " ");
    // Grid lines are thin marks in empty cells only; the playhead too, stopping at blocks.
    mark(frame, 8, 2);
    let gridded = charts::BlockGrid { span: 1.0, rows: 2, every: 0.5, .. };
    charts::blocks(frame, frame.area, [], 0.25, gridded);
    let grid = loon::rgb(0x1c1917);
    assert(glyph(frame, 0, 0) == "▏" && fg(frame, 0, 0) == grid && glyph(frame, 4, 1) == "▏" && style(frame, 0, 0).bg == GROUND);
    assert(glyph(frame, 1, 0) == " ");
    assert(glyph(frame, 2, 0) == "▏" && glyph(frame, 2, 1) == "▏" && fg(frame, 2, 0) == loon::rgb(0xf8a21c));
    mark(frame, 8, 2);
    charts::blocks(frame, frame.area, [charts::GridBlock { 0.0, 1.0, 0, red }], NAN, gridded);
    assert(glyph(frame, 4, 0) == "█" && glyph(frame, 4, 1) == "▏");
    mark(frame, 8, 2);
    charts::blocks(frame, frame.area, [charts::GridBlock { 0.0, 0.75, 0, red }], 0.25, gridded);
    assert(glyph(frame, 2, 0) == "█" && fg(frame, 2, 0) == red && glyph(frame, 2, 1) == "▏" && fg(frame, 2, 1) == loon::rgb(0xf8a21c));
    // Blocks outside the window or the rows, or with no length, are not drawn; a window far from 0 still ends.
    mark(frame, 8, 2);
    charts::blocks(frame, frame.area, [charts::GridBlock { 2.0, 1.0, 0, red }, charts::GridBlock { -2.0, 1.0, 0, red },
                                       charts::GridBlock { 0.0, 1.0, 2, red }, charts::GridBlock { 0.0, 1.0, -1, red },
                                       charts::GridBlock { 0.0, 0.0, 0, red }, charts::GridBlock { NAN, 1.0, 0, red },
                                       charts::GridBlock { 0.0, INF, 0, red }], NAN, options);
    for x in 7 as i32 { assert(glyph(frame, x, 0) == "█" && fg(frame, x, 0) == red); }
    charts::blocks(frame, frame.area, [], 1.0e18, charts::BlockGrid { start: 1.0e18, span: 4.0, every: 0.25, .. });
}

fn polar() {
    let white = loon::rgb(0xffffff);
    var frame = loon::Frame { .. };
    mark(frame, 20, 10);
    let dots = [charts::PolarDot { 0, 0.0, white }, charts::PolarDot { 0, 0.25, white }, charts::PolarDot { 0, 0.5, white },
                charts::PolarDot { 3, 0.0, white }, charts::PolarDot { 0, NAN, white }];
    charts::polar(frame, frame.area, dots, NAN);
    // A circle of radius 9.2 cell widths about the middle, with cells two widths tall: top, right and bottom dots.
    assert(glyph(frame, 10, 0) == "▀" && fg(frame, 10, 0) == white);
    assert(glyph(frame, 19, 5) == "▀" && glyph(frame, 10, 9) == "▄");
    var dotted = 0;
    for y in 10 as i32 { for x in 20 as i32 { if glyph(frame, x, y) != " " { dotted += 1; } } }
    assert(dotted == 3);
    // The hand points from the middle towards the angle given.
    charts::polar(frame, frame.area, [], 0.25);
    assert(glyph(frame, 15, 5) != " " && glyph(frame, 5, 5) == " " && fg(frame, 15, 5) == loon::rgb(0xf8a21c));
}

fn scatter() {
    let ink = loon::rgb(0xee5f2c);
    var frame = loon::Frame { .. };
    mark(frame, 3, 1);
    charts::scatter(frame, frame.area, [charts::ScatterPoint { 0.0, 0.0, ink }, charts::ScatterPoint { NAN, 0.0, ink },
                                        charts::ScatterPoint { 5.0, -5.0, ink }]);
    assert(glyph(frame, 1, 0) == "⠠" && fg(frame, 1, 0) == ink);
    assert(glyph(frame, 2, 0) == "⢀" && glyph(frame, 0, 0) == " ");
    mark(frame, 3, 2);
    charts::scatter(frame, frame.area, []);
    assert(glyph(frame, 1, 0) == "│" && glyph(frame, 1, 1) == "│" && fg(frame, 1, 0) == loon::rgb(0x292524));
}

fn history() {
    let line = loon::rgb(0xf8a21c);
    let fill = loon::rgb(0x45125a);
    var frame = loon::Frame { .. };
    mark(frame, 2, 1);
    charts::area_history(frame, frame.area, [0.5, 1.0]);
    assert(glyph(frame, 0, 0) == "▄" && fg(frame, 0, 0) == line && glyph(frame, 1, 0) == "█");
    mark(frame, 2, 2);
    charts::area_history(frame, frame.area, [1.0]);
    assert(fg(frame, 0, 0) == line && fg(frame, 1, 1) == fill && glyph(frame, 1, 1) == "█");
    mark(frame, 1, 2);
    charts::area_history(frame, frame.area, [0.25, 0.0, NAN, 0.0]);
    assert(glyph(frame, 0, 1) == "▄" && glyph(frame, 0, 0) == " ");

    mark(frame, 4, 1);
    charts::spark(frame, frame.area, [0.0, 1.0, NAN, 0.5]);
    assert(glyph(frame, 0, 0) == " " && glyph(frame, 1, 0) == "█" && glyph(frame, 2, 0) == " " && glyph(frame, 3, 0) == "▄");
    mark(frame, 2, 1);
    charts::spark(frame, frame.area, [0.0, 0.0, 1.0, 0.0]);
    assert(glyph(frame, 0, 0) == " " && glyph(frame, 1, 0) == "█");
}

fn digits() {
    var frame = loon::Frame { .. };
    mark(frame, 10, 3);
    let used = charts::digits(frame, frame.area, "1", "bpm");
    // Half-cell figures: the 1's top row sits in the lower half of the first cell row.
    assert(glyph(frame, 1, 0) == "▄" && glyph(frame, 0, 0) == " " && glyph(frame, 0, 1) == "▀");
    assert(glyph(frame, 1, 1) == "█" && glyph(frame, 0, 2) == "▄" && fg(frame, 1, 1) == loon::rgb(0xf8a21c));
    assert(used == 7 && glyph(frame, 4, 2) == "b" && glyph(frame, 6, 2) == "m" && fg(frame, 4, 2) == loon::rgb(0x9a948e));
    // Five rows: whole cells, each font pixel two cells wide.
    mark(frame, 12, 5);
    assert(charts::digits(frame, frame.area, "1", "") == 6);
    assert(glyph(frame, 2, 0) == "█" && glyph(frame, 3, 0) == "█" && glyph(frame, 0, 0) == " " && glyph(frame, 0, 4) == "█");
    // Too narrow for the large figures: the half-cell ones.
    mark(frame, 7, 5);
    assert(charts::digits(frame, frame.area, "11", "") == 7 && glyph(frame, 1, 1) == "█");
    // Too low for either: bold text.
    mark(frame, 8, 2);
    assert(charts::digits(frame, frame.area, "4.5", "x") == 5);
    assert(glyph(frame, 0, 0) == "4" && style(frame, 0, 0).bold && glyph(frame, 4, 0) == "x");
    // Characters the font lacks are spaces.
    mark(frame, 10, 3);
    charts::digits(frame, frame.area, "a", "");
    for x in 10 as i32 { assert(glyph(frame, x, 1) == " "); }
}

// Every painter with one set of data in one area of a marked frame; the checks run on what is left outside it.
fn paint_all(frame: loon::Frame&, area: loon::Rect, values: const f64[:], samples: const f64[:], map: const charts::HeatMap&,
             which: i64) {
    let red = loon::rgb(0xff0000);
    var blocks: charts::GridBlock[>..]    = [];
    var dots:   charts::PolarDot[>..]     = [];
    var points: charts::ScatterPoint[>..] = [];
    for value, i in values {
        blocks.push(charts::GridBlock { value * 4.0, value, i % 14, red });
        dots.push(charts::PolarDot { i % 4, value, red });
        points.push(charts::ScatterPoint { value, -value, red });
    }
    let first = if values.len > 0 { values[0] } else { NAN };
    match which {
        0 => { charts::bars(frame, area, values, values); },
        1 => { charts::mirrored_bars(frame, area, values, values); },
        2 => { charts::trace(frame, area, samples); },
        3 => { charts::envelope(frame, area, samples, first); },
        4 => { charts::heat_map(frame, area, map); },
        5 => { charts::meter(frame, area, first, first); },
        6 => { charts::segments(frame, area, values); },
        7 => { charts::blocks(frame, area, blocks, first, charts::BlockGrid { span: 4.0, rows: 14, every: 0.5, .. }); },
        8 => { charts::polar(frame, area, dots, first, charts::Polar { rings: 4, .. }); },
        9 => { charts::scatter(frame, area, points); },
        10 => { charts::area_history(frame, area, values); },
        11 => { charts::spark(frame, area, values); },
        _ => { charts::digits(frame, area, "12:34.5-+ ?", "unit"); },
    }
}

let PAINTERS = 13;

// Empty and tiny areas, areas half off the frame, NaN, infinities and values far out of range, more data than
// columns and less: nothing may crash or draw outside.
fn edge_cases() {
    let areas = [loon::Rect { 2, 2, 0, 0 }, loon::Rect { 2, 2, 1, 1 }, loon::Rect { 2, 2, 1, 5 }, loon::Rect { 2, 2, 7, 1 },
                 loon::Rect { 2, 1, 5, 4 }, loon::Rect { -3, -2, 6, 5 }, loon::Rect { 9, 6, 10, 10 },
                 loon::Rect { 2, 2, -4, -4 }, loon::Rect { -100000, -100000, 200000, 200000 },
                 loon::Rect { 2147483000, 2147483000, 640, 640 }];
    var many: f64[>..] = [];
    for i in 5000 { many.push(sin(i * 0.37)); }
    var wild: f64[>..] = [];
    for value in [NAN, INF, -INF, -5.0, 5.0, 0.5, 1.0e300, -1.0e300, 0.0] { wild.push(value); }
    var map = charts::HeatMap { .. };
    assert(charts::heat_begin(map, 5, 40));
    for i in 50 { charts::heat_push(map, wild); }
    let empty_map = charts::HeatMap { .. };
    for area in areas {
        for which in PAINTERS {
            for set in 5 {
                var frame = loon::Frame { .. };
                mark(frame, 12, 8);
                if set == 0 { paint_all(frame, area, [], [], empty_map, which); }
                else if set == 1 { paint_all(frame, area, wild, wild, map, which); }
                else if set == 2 { paint_all(frame, area, many, many, map, which); }
                else if set == 3 { paint_all(frame, area, [0.5], [0.5], map, which); }
                else { paint_all(frame, area, [1.0, 0.0, 0.5], [1.0, 0.0, 0.5], map, which); }
                assert(untouched_outside(frame, loon::intersect(frame.area, area)));
            }
        }
    }
    // An empty frame takes any area.
    var frame = loon::Frame { .. };
    assert(loon::begin(frame, 0, 0));
    for which in PAINTERS { paint_all(frame, loon::Rect { 0, 0, 5, 5 }, wild, wild, map, which); }
}

// The plain-value forms that can live in arrays of records: smoothed levels, a heat ring in caller storage of f32,
// right-aligned figures and the fit question, and row labels beside blocks.
fn record_forms() {
    var levels: charts::BarLevel[4] = [charts::BarLevel { .. }; 4];
    let input: f32[4] = [1.0, 0.5, 0.0, 0.25];
    let still = charts::BarMotion { fall: 0.0, hold: 0.5, .. };
    charts::bar_levels_step(levels[..], input[..], 0.1, still);
    assert(levels[0].level == 1.0 && levels[0].peak == 1.0 && levels[1].level == 0.5);
    let quiet: f32[4] = [0.0, 0.0, 0.0, 0.0];
    charts::bar_levels_step(levels[..], quiet[..], 0.6, still);
    assert(levels[0].level == 0.0 && abs(levels[0].peak - 0.64) < 1.0e-9);
    var frame = loon::Frame { .. };
    mark(frame, 4, 2);
    charts::level_bars(frame, frame.area, levels[..2], charts::Bars { gap: 0, .. });
    // No level left, the held peak as a cap near the top.
    assert(glyph(frame, 0, 0) == "▁" && glyph(frame, 0, 1) == " ");

    var ring = charts::HeatRing { .. };
    var storage: f32[6] = [0.0; 6];
    assert(!charts::heat_ring_begin(ring, 0, 3) && charts::heat_ring_begin(ring, 2, 3));
    let column: f32[2] = [0.25, 1.0];
    charts::heat_ring_push(ring, storage[..], column[..]);
    assert(ring.count == 1 && charts::heat_ring_value(ring, storage[..], 0, 1) == 1.0);
    // Storage too short: nothing happens.
    var short: f32[2] = [0.0; 2];
    var other = ring;
    charts::heat_ring_push(other, short[..], column[..]);
    assert(other.count == 1);
    mark(frame, 4, 2);
    charts::heat_ring(frame, frame.area, ring, storage[..]);
    assert(glyph(frame, 3, 0) == "█" && glyph(frame, 0, 0) == " ");

    mark(frame, 12, 3);
    let used = charts::digits(frame, frame.area, "1", "x", charts::Digits { right: true, .. });
    assert(used == 5 && glyph(frame, 11, 2) == "x" && glyph(frame, 0, 1) == " ");
    assert(charts::digits_fit(loon::Rect { 0, 0, 16, 3 }, "120", "bpm"));
    assert(!charts::digits_fit(loon::Rect { 0, 0, 16, 3 }, "120.5", "cps"));
    assert(!charts::digits_fit(loon::Rect { 0, 0, 40, 2 }, "1", ""));

    mark(frame, 10, 4);
    charts::blocks(frame, frame.area, [charts::GridBlock { 0.0, 1.0, 1, loon::rgb(0xff0000) }], NAN,
                   charts::BlockGrid { rows: 2, every: 0.0, labels: "bd\nhh", label_width: 3, .. });
    assert(glyph(frame, 0, 0) == "b" && glyph(frame, 0, 2) == "h" && glyph(frame, 3, 2) == "█" && glyph(frame, 3, 0) == " ");
}

// The 256-colour ramp is Loon's: the signal stops sampled in even steps and converted together by `palette_ramp`,
// so the bands only climb; on a scale with a ramp a position picks its step.
fn ramp_256() {
    var converted = loon::ColorScale { .. };
    loon::color_scale(converted, charts::SIGNAL_STOPS[..], loon::ColorProfile.Ansi256, charts::SIGNAL_RAMP_STEPS);
    assert(converted.colors.len == charts::SIGNAL_RAMP_STEPS);
    var bands = 0;
    for c, i in converted.colors {
        if i == 0 || c != converted.colors[i - 1] { bands += 1; }
    }
    assert(bands >= 10);
    let scale = charts::ColorScale { ramp: converted.colors[..], .. };
    assert(charts::scale_color(scale, 0.0) == converted.colors[0]);
    assert(charts::scale_color(scale, 1.0) == converted.colors[charts::SIGNAL_RAMP_STEPS - 1]);
    assert(charts::scale_color(scale, NAN) == converted.colors[0]);
}

// The waveform: a column per pixel pair coloured by loudness, the centre line where silent, the playhead's column.
fn wave() {
    var frame = loon::Frame { .. };
    mark(frame, 8, 3);
    charts::wave(frame, frame.area, [0.0, 0.0, 0.0, 0.0], NAN);
    // Silence: only the centre line, in the axis colour, on the middle row.
    for x in 0..8 as i32 { assert(glyph(frame, x, 0) == " " && glyph(frame, x, 1) != " " && glyph(frame, x, 2) == " "); }
    mark(frame, 8, 3);
    var full: f64[64] = [0.0; 64];
    for i in 64 { full[i] = if i % 2 == 0 { 1.0 } else { -1.0 }; }
    charts::wave(frame, frame.area, full[..], 0.5);
    // Full scale, both ways in every column: every row has dots.
    for y in 0..3 as i32 { assert(glyph(frame, 1, y) != " "); }
    mark(frame, 1, 1);
    let none: f64[0] = [];
    charts::wave(frame, frame.area, none[..], 2.0);
}

fn main() {
    ramp_256();
    wave();
    scale();
    bars();
    bar_layout();
    mirrored();
    bar_state();
    trace();
    envelope();
    heat();
    meter();
    segments();
    blocks();
    polar();
    scatter();
    history();
    digits();
    record_forms();
    edge_cases();
    print("charts: ok");
}
