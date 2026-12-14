// The look under every colour profile, checked headlessly with Loon's own colour conversion: what a user would notice
// on a true-colour, 256-colour, 16-colour or monochrome terminal while a file plays.
import orpheo from "..";
import loon from "nicodes/loon@v0.7.1";
import .support;
import math;
import os;
import std;

let PATTERNS = "setcps(0.5)\n\n$: s(\"bd sd\")\n\nbass: note(\"c2 e2 g2\").s(\"saw\")\n  .lpf(sine.range(300, 2000).slow(4))\n\n$: s(\"hh*4\")\n";

let PROFILES = [loon::ColorProfile.TrueColor, loon::ColorProfile.Ansi256, loon::ColorProfile.Ansi16, loon::ColorProfile.Monochrome];

fn profile_name(profile: loon::ColorProfile) -> const u8[:] {
    return match profile { TrueColor => "true colour", Ansi256 => "256 colours", Ansi16 => "16 colours", Monochrome => "monochrome" };
}

// CIE lightness 0..100 of what a terminal shows for a converted colour (a palette entry at its standard RGB).
fn lightness(color: loon::Color) -> f64 {
    let p = loon::pixel_of(color);
    fn linear(channel: u8) -> f64 {
        let c = channel / 255.0;
        return if c <= 0.04045 { c / 12.92 } else { pow((c + 0.055) / 1.055, 2.4) };
    }
    let y = 0.2126 * linear(p.red) + 0.7152 * linear(p.green) + 0.0722 * linear(p.blue);
    return if y > 216.0 / 24389.0 { 116.0 * pow(y, 1.0 / 3.0) - 16.0 } else { y * 24389.0 / 27.0 };
}

// The brightness tier of a 16-colour entry, the only order that holds in every terminal theme: black, the normal
// colours and dark grey, the bright colours and light grey, white.
fn tier(color: loon::Color) -> i64 {
    return match color {
        Indexed value => if value.index == 0 { 0 } else if value.index == 15 { 3 }
                         else if value.index == 7 || (value.index >= 9 && value.index <= 14) { 2 } else { 1 },
        _ => -1,
    };
}

// A printable character that is text (a label, code, a number), not a block or line glyph.
fn is_text(glyph: const u8[:]) -> bool {
    if glyph.len != 1 { return false; }
    let c = glyph[0];
    return c > 32 && c < 127;
}

fn start(model: orpheo::Model&, host: orpheo::Host&, now: i64&) {
    let directory = check::scratch("look");
    check::write(directory, "patterns.strudel", PATTERNS);
    orpheo::start(model, directory, orpheo::null_caps());
    orpheo::settle(model, host);
    model.selected = 0;
    check::press(model, host, check::enter());
    check::press(model, host, check::function(5));
    check::press(model, host, check::escape());
    for i in 45 {
        now += 33333333;
        orpheo::tick(model, host, now);
    }
}

fn paint(model: orpheo::Model&, frame: loon::Frame&, profile: loon::ColorProfile, width: i32, height: i32) {
    model.theme = orpheo::theme_for(profile);
    orpheo::update(model, orpheo::Msg.Terminal { loon_terminal::Event.Resize { loon::TerminalSize { width, height } } });
    assert(loon::begin(frame, width, height));
    orpheo::paint(model, frame);
}

// Every text cell has its text and background on different colours after conversion, so no label disappears into
// its ground. (Monochrome sends no colours: text is the terminal's own foreground on its background.)
fn labels_readable(frame: const loon::Frame&, profile: loon::ColorProfile, screen: const u8[:]) {
    if profile == loon::ColorProfile.Monochrome { return; }
    var lost = 0;
    var first: u8[>..] = [];
    for y in frame.area.height {
        for x in frame.area.width {
            let glyph = loon::glyph_at(frame, x, y);
            if !is_text(glyph) { continue; }
            let cell, _ = loon::cell_at(frame, x, y);
            let fg, bg = loon::colors_for_profile(cell.style.fg, cell.style.bg, profile);
            if fg == bg {
                if lost == 0 { format(first, "'", glyph, "' at ", x, ",", y); }
                lost += 1;
            }
        }
    }
    if lost > 0 { print(screen, " in ", profile_name(profile), ": ", lost, " text cells on their own colour, first ", first[..]); }
    assert(lost == 0);
}

// Cells inside a panel that show something without colour: a non-blank glyph or reverse video.
fn visible_cells(frame: const loon::Frame&, model: const orpheo::Model&, panel: orpheo::PanelKind) -> i64 {
    var placement = orpheo::Placement { .. };
    assert(orpheo::solve_view(model, placement));
    let i = orpheo::placed_index(placement, panel);
    assert(i >= 0);
    let r = orpheo::panel_body(model, placement.leaves[i]);
    var count = 0;
    // Inside the border or below the label.
    for y in r.y..r.y + r.height {
        for x in r.x..r.x + r.width {
            let glyph = loon::glyph_at(frame, x, y);
            let cell, _ = loon::cell_at(frame, x, y);
            if cell.style.reverse || (glyph != " " && !is_text(glyph)) { count += 1; }
        }
    }
    return count;
}

// The rectangle a placed panel draws in: inside its border, or below its label.
fn panel_inside(model: const orpheo::Model&, panel: orpheo::PanelKind) -> loon::Rect {
    var placement = orpheo::Placement { .. };
    assert(orpheo::solve_view(model, placement));
    let i = orpheo::placed_index(placement, panel);
    assert(i >= 0);
    return orpheo::panel_body(model, placement.leaves[i]);
}

// True when the panel shows at least two different glyphs (blank cells left out).
fn mixed_glyphs(frame: const loon::Frame&, inside: loon::Rect) -> bool {
    var first_x: i32 = -1;
    var first_y: i32 = -1;
    for y in inside.y..inside.y + inside.height {
        for x in inside.x..inside.x + inside.width {
            let glyph = loon::glyph_at(frame, x, y);
            if glyph == " " { continue; }
            if first_x < 0 { first_x = x; first_y = y; }
            else if glyph != loon::glyph_at(frame, first_x, first_y) { return true; }
        }
    }
    return false;
}

// Cells of a panel that stand out from its ground on this terminal: reverse video, or a background that converts to
// a different colour than the ground's.
fn marked_cells(frame: const loon::Frame&, inside: loon::Rect, theme: const orpheo::Theme&) -> i64 {
    let ground = loon::color_for_profile(orpheo::color(theme.ground), theme.profile);
    var count = 0;
    for y in inside.y..inside.y + inside.height {
        for x in inside.x..inside.x + inside.width {
            let cell, _ = loon::cell_at(frame, x, y);
            let _fg, bg = loon::colors_for_profile(cell.style.fg, cell.style.bg, theme.profile);
            if cell.style.reverse || bg != ground { count += 1; }
        }
    }
    return count;
}

// The editor's highlights (selection, evaluation flash, sounding words) stand apart from the ground in every profile.
fn highlights_show(theme: orpheo::Theme) {
    let ground = loon::color_for_profile(orpheo::color(theme.ground), theme.profile);
    for patch in [orpheo::highlight_patch(theme, theme.selection), orpheo::highlight_patch(theme, theme.flash),
                  orpheo::sounding_patch(theme)] {
        var apart = patch.reverse == loon::Toggle.On;
        match patch.bg { Set change => { apart = apart || loon::color_for_profile(change.color, theme.profile) != ground; }, _ => {} }
        assert(apart);
    }
}

// The signal scale gets brighter from low to high after conversion: by lightness in 256 colours, and by tier in 16
// colours. Loon documents that no nearest-colour mapping is monotone on every gradient; on this scale the one step
// back is 0.9 L*, around level 0.6, where #de4a38 goes to entry 167 (#d75f5f) and #ea5a2f to 166 (#d75f00): too small
// to see, so 1 L* is allowed.
fn scale_monotone(theme: const orpheo::Theme&) {
    for profile in [loon::ColorProfile.Ansi256, loon::ColorProfile.Ansi16] {
        var last_light = -1.0;
        var last_tier = -1;
        for step in 101 {
            let color = loon::color_for_profile(orpheo::signal_color(theme, step / 100.0), profile);
            if profile == loon::ColorProfile.Ansi256 {
                let l = lightness(color);
                assert(l >= last_light - 1.0);
                last_light = max(last_light, l);
            } else {
                let t = tier(color);
                assert(t >= 0 && t >= last_tier);
                last_tier = t;
            }
        }
    }
}

// In 16 colours the borders and unlit elements keep off the ground's black, and six patterns keep six colours, also
// when drawn through Loon's pixel surface (a palette entry is a pixel at its standard RGB, converted back).
fn sixteen_colours() {
    let theme = orpheo::theme_for(loon::ColorProfile.Ansi16);
    assert(orpheo::shows_on_ground(theme, theme.border) && orpheo::shows_on_ground(theme, theme.unlit));
    for i in 6 {
        let a = orpheo::pattern_color(theme, i);
        let through = loon::color_for_profile(loon::pixel_color(loon::pixel_of(a)), loon::ColorProfile.Ansi16);
        assert(through == loon::color_for_profile(a, loon::ColorProfile.Ansi16));
        for j in i {
            assert(loon::color_for_profile(orpheo::pattern_color(theme, j), loon::ColorProfile.Ansi16)
                   != loon::color_for_profile(a, loon::ColorProfile.Ansi16));
        }
    }
    // The other profiles keep the approved theme.
    let full = orpheo::theme_for(loon::ColorProfile.Ansi256);
    assert(full.border == orpheo::Theme { .. }.border && full.unlit == orpheo::Theme { .. }.unlit);
}

// The layout mode under a profile: the selected cell stands out from the others (by colour, or by its bracketed title
// without colour), the hint line and the picker are readable, and the picker's refused panels read apart from the
// others (by colour, or by their reason without colour).
fn layout_mode(model: orpheo::Model&, host: orpheo::Host&, frame: loon::Frame&, profile: loon::ColorProfile, width: i32,
               height: i32) {
    model.level = orpheo::Level.File;
    model.layouts[1] = 0;
    check::press(model, host, check::function(4));
    assert(model.arranging);
    paint(model, frame, profile, width, height);
    labels_readable(frame, profile, "layout mode");
    var placement = orpheo::Placement { .. };
    assert(orpheo::solve_view(model, placement));
    let shown = orpheo::view_layout(model);
    let selected, found = orpheo::arrange_rect(placement, shown, model.arrange_cell);
    assert(found);
    var other = loon::Rect { .. };
    for p in placement.leaves { if p.node != model.arrange_cell { other = p.rect; } }
    let a, _ = loon::cell_at(frame, selected.x, selected.y);
    let b, _ = loon::cell_at(frame, other.x, other.y);
    let fa, _ba = loon::colors_for_profile(a.style.fg, a.style.bg, profile);
    let fb, _bb = loon::colors_for_profile(b.style.fg, b.style.bg, profile);
    if profile == loon::ColorProfile.Monochrome { assert(loon::glyph_at(frame, selected.x + 1, selected.y) == "["); }
    else { assert(fa != fb); }
    // Splitting opens the picker over the screen.
    check::press(model, host, check::char('r'));
    check::type_text(model, host, "s");
    paint(model, frame, profile, width, height);
    labels_readable(frame, profile, "picker");
    var entries: orpheo::PickEntry[..orpheo::MAX_NODES] = [];
    orpheo::picker_entries(model, entries);
    var usable = -1;
    var refused = -1;
    for i in entries.len {
        if entries[i].usable && entries[i].reason.len == 0 && usable < 0 { usable = i; }
        if !entries[i].usable && refused < 0 { refused = i; }
    }
    assert(usable >= 0 && refused >= 0);
    let screen = check::screen(model, width, height);
    assert(check::has(screen[..], entries[refused].reason[..min(entries[refused].reason.len, 20)]) || height < 30);
    check::press(model, host, check::escape());
    check::press(model, host, check::escape());
    assert(!model.arranging && !model.edited_on[1]);
}

// The Pattern level of a muted pattern says why it shows only the code, and how to unmute it.
fn muted_note(model: orpheo::Model&, host: orpheo::Host&, frame: loon::Frame&, profile: loon::ColorProfile, width: i32,
              height: i32, now: i64&) {
    model.level = orpheo::Level.Pattern;
    model.layouts[2] = 0;
    model.sessions[0].focus_pattern = model.sessions[0].patterns[1].id;
    check::press(model, host, check::char('m'));
    assert(model.sessions[0].patterns[1].span.muted);
    // Once what it played has passed.
    for i in 200 {
        now += 33333333;
        orpheo::tick(model, host, now);
    }
    paint(model, frame, profile, width, height);
    labels_readable(frame, profile, "muted pattern");
    let screen = check::screen(model, width, height);
    assert(check::has(screen[..], "This pattern is muted") && check::has(screen[..], "unmutes it"));
    check::press(model, host, check::char('m'));
    assert(!model.sessions[0].patterns[1].span.muted);
}

// The workspace's orpheo.toml in the editor: only the code and the log, a mistake marked with its message.
fn config_session(model: orpheo::Model&, host: orpheo::Host&, frame: loon::Frame&, profile: loon::ColorProfile, width: i32,
                  height: i32) {
    model.level = orpheo::Level.File;
    check::press(model, host, check::function(6));
    assert(orpheo::editing_config(model) && orpheo::open_name(model) == "orpheo.toml");
    loon::code_load(orpheo::current_code(model), "[workspace]\nshape = 1\n");
    check::press(model, host, check::ctrl('s'));
    assert(model.sessions[model.current].problems.len == 1);
    paint(model, frame, profile, width, height);
    labels_readable(frame, profile, "configuration");
    let screen = check::screen(model, width, height);
    assert(check::has(screen[..], "◂ unknown workspace setting"));
    assert(check::has(screen[..], "saved orpheo.toml") && !check::has(screen[..], "eval"));
    // Back to the pattern file.
    loon::code_load(orpheo::current_code(model), "");
    check::press(model, host, check::ctrl('s'));
    orpheo::switch_session(model, 0);
    model.level = orpheo::Level.File;
}

fn row_of(frame: const loon::Frame&, y: i32) -> u8[>..] {
    var out: u8[>..] = [];
    for x in frame.area.width { out.append(loon::glyph_at(frame, x, y)); }
    return out;
}

// What the events table shows at each height: its rows go to events first, and the panel's title names the cycle.
//   1 row      one event; the title has the cycle and the playhead
//   2-4 rows   the header, then events; the title has the cycle and the playhead
//   5+ rows    a legend row, the header, then events (and a "now" row where nothing sounds); the title has the cycle
// Rows wider than the panel end in an ellipsis.
fn events_heights(model: orpheo::Model&, frame: loon::Frame&) {
    let ctx = orpheo::PanelContext { panel: orpheo::PanelKind.EventsTable, session: 0, .. };
    fn is_event(row: const u8[:]) -> bool {
        return check::has(row, ".") && !check::has(row, "start end") && !check::has(row, "no events") && !check::has(row, " now");
    }
    for height in 1..8 {
        assert(loon::begin(frame, 72, height as i32));
        orpheo::panel_events_table(model, frame, loon::Rect { 0, 0, 72, height as i32 }, ctx);
        let top = row_of(frame, 0);
        var title: u8[>..] = [];
        orpheo::events_title(model, 0, height, title);
        assert(check::has(title[..], " · cycle ") && check::has(title[..], ", now ") == (height < 5));
        if height == 1 {
            assert(is_event(top[..]));
        } else if height < 5 {
            assert(check::has(top[..], "start end") && !check::has(top[..], "cycle"));
            assert(is_event(row_of(frame, 1)[..]));
        } else {
            assert(check::has(top[..], "times in cycles from the cycle's start"));
            assert(check::has(row_of(frame, 1)[..], "start end"));
            // In time order: each start ("d.dd") no earlier than the one above.
            var events = 0;
            var last = -1;
            for y in 2..height {
                let row = row_of(frame, y as i32);
                if !is_event(row[..]) { continue; }
                events += 1;
                let text = trim(row[..]);
                let from = text[(if starts_with(text, "▶") { 4 } else { 0 })..];
                let cut = find(from, " ");
                let start = if cut > 0 { from[..cut] } else { from };
                assert(start.len == 4 && start[1] == '.');
                let value = (start[0] - '0') as i64 * 100 + (start[2] - '0') as i64 * 10 + (start[3] - '0');
                assert(value >= last);
                last = value;
            }
            assert(events >= 1);
        }
    }
    // Narrow: the legend is cut with an ellipsis, not mid-word.
    assert(loon::begin(frame, 30, 6));
    orpheo::panel_events_table(model, frame, loon::Rect { 0, 0, 30, 6 }, ctx);
    assert(check::has(row_of(frame, 0)[..], "…"));
}

fn main() {
    // A 256-colour theme carries Loon's converted signal ramp; the others interpolate or step their stops.
    assert(orpheo::theme_for(loon::ColorProfile.Ansi256).ramp.len == charts::SIGNAL_RAMP_STEPS);
    assert(orpheo::theme_for(loon::ColorProfile.TrueColor).ramp.len == 0 && orpheo::theme_for(loon::ColorProfile.Ansi16).ramp.len == 0);
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    var now: i64 = 1000000000;
    start(model, host, now);
    scale_monotone(model.theme);
    var events_frame = loon::Frame { .. };
    events_heights(model, events_frame);
    sixteen_colours();
    var frame = loon::Frame { .. };
    for size in [[160, 45], [80, 24]] {
        let width = size[0] as i32;
        let height = size[1] as i32;
        for profile in PROFILES {
            // File, deck: tempo, beat, levels, code, piano roll, strips, spectrum, log.
            model.level = orpheo::Level.File;
            model.layouts[1] = 1;
            paint(model, frame, profile, width, height);
            labels_readable(frame, profile, "deck");
            highlights_show(model.theme);
            // The words sounding now stand out in the code, and the current beat from the others.
            assert(marked_cells(frame, panel_inside(model, orpheo::PanelKind.Editor), model.theme) > 0);
            let beats = panel_inside(model, orpheo::PanelKind.BeatBar);
            let lights = loon::Rect { beats.x, beats.y, beats.width, min(2, beats.height) };
            assert(mixed_glyphs(frame, lights) || profile != loon::ColorProfile.Monochrome);
            assert(visible_cells(frame, model, orpheo::PanelKind.LevelMeters) > 0);
            assert(visible_cells(frame, model, orpheo::PanelKind.BeatBar) > 0);
            assert(visible_cells(frame, model, orpheo::PanelKind.PatternStrips) > 0);
            if width >= 160 { assert(visible_cells(frame, model, orpheo::PanelKind.Spectrum) > 0); }
            // File, stage (the first): big tempo, spectrogram, waveform, spectrum, stereo field; at 80 columns the code
            // keeps the room and the visuals go.
            model.layouts[1] = 0;
            paint(model, frame, profile, width, height);
            labels_readable(frame, profile, "stage");
            if width >= 160 { assert(visible_cells(frame, model, orpheo::PanelKind.Spectrogram) > 0); }
            if width >= 160 { assert(visible_cells(frame, model, orpheo::PanelKind.Spectrum) > 0); }
            // Pattern: bass (notes) and the first drums pattern (step lanes, the structure strip).
            model.level = orpheo::Level.Pattern;
            model.layouts[2] = 0;
            model.sessions[0].focus_pattern = model.sessions[0].patterns[1].id;
            paint(model, frame, profile, width, height);
            labels_readable(frame, profile, "pattern bass");
            model.sessions[0].focus_pattern = model.sessions[0].patterns[0].id;
            paint(model, frame, profile, width, height);
            labels_readable(frame, profile, "pattern drums");
            assert(visible_cells(frame, model, orpheo::PanelKind.StepGrid) > 0);
            assert(visible_cells(frame, model, orpheo::PanelKind.StructureStrip) > 0);
            // The step sounding now is marked without colour too.
            if profile == loon::ColorProfile.Monochrome {
                assert(marked_cells(frame, panel_inside(model, orpheo::PanelKind.StructureStrip), model.theme) > 0);
            }
            // Workspace: the tiles.
            model.level = orpheo::Level.Workspace;
            model.layouts[0] = 0;
            paint(model, frame, profile, width, height);
            labels_readable(frame, profile, "workspace");
            layout_mode(model, host, frame, profile, width, height);
            muted_note(model, host, frame, profile, width, height, now);
            config_session(model, host, frame, profile, width, height);
        }
    }
    print("look: ok");
}
