namespace orpheo;

import loon;
import math;
import std;

// Session state that is not a reaction to one message: finding a document's patterns and keeping their identities,
// taking in telemetry, per-pattern panel overrides, and which layout a level shows.

// Rescans session `index`'s text for patterns. A pattern keeps its id (and with it its solo state, traits and
// pinned panels) across edits: first by its label name, then by its label line's text, then, for a pattern whose
// label line was edited, by the nearest unclaimed old pattern.
fn refresh_patterns(model: Model&, index: i64) {
    var spans: PatternSpan[..MAX_PATTERNS] = [];
    var text:  u8[>..]                     = [];
    session_text(model, index, text);
    let total = scan_patterns(model.sessions[index].caps.dialect, text[..], spans);
    let s .= model.sessions[index];
    let old = s.patterns;
    var taken: bool[MAX_PATTERNS] = [false; MAX_PATTERNS];
    var owner: i64[MAX_PATTERNS]  = [-1; MAX_PATTERNS];
    for j in spans.len {
        if spans[j].name.len == 0 { continue; }
        for k in old.len {
            if !taken[k] && old[k].span.name[..] == spans[j].name[..] { taken[k] = true; owner[j] = k; break; }
        }
    }
    for j in spans.len {
        if owner[j] >= 0 { continue; }
        for k in old.len {
            if !taken[k] && old[k].span.key == spans[j].key && old[k].span.name[..] == spans[j].name[..] {
                taken[k] = true;
                owner[j] = k;
                break;
            }
        }
    }
    for j in spans.len {
        if owner[j] >= 0 { continue; }
        var best = -1;
        for k in old.len {
            if taken[k] { continue; }
            if best < 0 || abs(old[k].span.first_line - spans[j].first_line) < abs(old[best].span.first_line - spans[j].first_line) {
                best = k;
            }
        }
        if best >= 0 { taken[best] = true; owner[j] = best; }
    }
    s.patterns.clear();
    for j in spans.len {
        var p = if owner[j] >= 0 { old[owner[j]] } else { Pattern { .. } };
        if owner[j] < 0 {
            p.id = s.next_id;
            s.next_id += 1;
            p.eval_line = 0;
        }
        p.span = spans[j];
        p.display.clear();
        if spans[j].name.len > 0 { p.display.append(spans[j].name[..]); }
        else { format(p.display, "$", j + 1); }
        s.patterns.push(p);
    }
    s.pattern_total = total;
    if pattern_index(s, s.focus_pattern) < 0 {
        s.focus_pattern = if s.patterns.len > 0 { s.patterns[0].id } else { 0 };
    }
}

// Focuses the pattern holding the caret, when there is one.
fn follow_caret(model: Model&) {
    if model.current < 0 { return; }
    if model.sessions[model.current].editor < 0 { return; }
    let line = current_code(model).caret.line + 1;
    let s .= model.sessions[model.current];
    for p in s.patterns {
        if line >= p.span.first_line && line <= p.span.last_line { s.focus_pattern = p.id; return; }
    }
}

// Takes in the telemetry frame just written into session `index`: traits, activity and the chart histories.
fn observe_frame(model: Model&, index: i64) {
    let s .= model.sessions[index];
    s.frames += 1;
    let f = s.frame;
    if f.running { s.trait_clock = f.cycle; }
    for &p in s.patterns { p.traits.sounding = 0; }
    for e in f.events {
        for &p in s.patterns {
            if p.eval_line <= 0 || p.eval_line != e.pattern_line { continue; }
            trait_observe(p.traits, e, s.trait_clock);
            if e.start <= f.cycle && f.cycle < e.end { p.traits.sounding += 1; }
        }
    }
    for &p in s.patterns {
        let target = if p.traits.sounding > 0 && f.running { 1.0 } else { 0.0 };
        p.traits.activity = max(target, p.traits.activity * 0.8);
    }
    // The bars follow the spectrum by the time between frames, so they fall and hold the same at any frame rate.
    let dt = if s.last_frame_ns > 0 && f.time_ns > s.last_frame_ns { (f.time_ns - s.last_frame_ns) / 1000000000.0 } else { 0.033 };
    s.last_frame_ns = f.time_ns;
    let n = clamp(f.band_count as i64, 0, MAX_BANDS);
    charts::bar_levels_step(s.bars[..n], f.bands[..n], dt);
    if f.running { charts::heat_ring_push(s.history_ring, s.history[..], f.bands[..n]); }
    s.loudness[s.loudness_next] = (f.rms[0] + f.rms[1]) / 2.0;
    s.loudness_next = (s.loudness_next + 1) % LOUDNESS_POINTS;
    s.loudness_count = min(s.loudness_count + 1, LOUDNESS_POINTS);
    observe_tap(s, dt);
}

// Follows the focused pattern's tap: its latest values, smoothed bars and loudness history.
fn observe_tap(s: Session&, dt: f64) {
    if s.tap_pattern != s.focus_pattern {
        s.tap_pattern = s.focus_pattern;
        for &b in s.tap_bars { b = charts::BarLevel { .. }; }
        s.tap_loudness_next = 0;
        s.tap_loudness_count = 0;
    }
    s.tap_found = false;
    s.tap = PatternTap { .. };
    let p = pattern_index(s, s.focus_pattern);
    if p < 0 || !s.caps.telemetry.pattern_audio { return; }
    let line = s.patterns[p].eval_line;
    if line > 0 {
        for t in s.frame.taps {
            if t.pattern_line == line {
                s.tap = t;
                s.tap_found = true;
            }
        }
    }
    // A pattern with no tap in this frame (muted, silenced by a solo, not evaluated yet) reads as silence.
    let n = clamp(s.frame.band_count as i64, 0, MAX_BANDS);
    charts::bar_levels_step(s.tap_bars[..n], s.tap.bands[..n], dt);
    s.tap_loudness[s.tap_loudness_next] = s.tap.rms;
    s.tap_loudness_next = (s.tap_loudness_next + 1) % LOUDNESS_POINTS;
    s.tap_loudness_count = min(s.tap_loudness_count + 1, LOUDNESS_POINTS);
}

// The traits of the focused pattern of the current session.
fn focused_traits(model: const Model&) -> TraitSet {
    let i = focused_pattern(model);
    if i < 0 { return TraitSet { .. }; }
    let s = model.sessions[model.current];
    return trait_set(s.patterns[i].traits, s.trait_clock);
}

// What an override is keyed by: a named pattern's name, else its label line, so it survives edits elsewhere.
fn override_key(span: const PatternSpan&) -> u64 { return if span.name.len > 0 { hash(span.name[..]) } else { span.key }; }

// Pins or hides a panel for one pattern of the current session; `clear` removes the override.
fn set_override(model: Model&, pattern: i64, panel: PanelKind, pinned: bool, clear: bool = false) {
    if model.current < 0 || pattern < 0 { return; }
    let s .= model.sessions[model.current];
    if pattern >= s.patterns.len { return; }
    let key = override_key(s.patterns[pattern].span);
    for i in s.overrides.len {
        if s.overrides[i].pattern_key == key && s.overrides[i].panel == panel {
            if clear { remove_at(s.overrides, i); } else { s.overrides[i].pinned = pinned; }
            return;
        }
    }
    if !clear && s.overrides.len < MAX_OVERRIDES { s.overrides.push(PanelOverride { key, panel, pinned }); }
}

fn clear_overrides(model: Model&, pattern: i64) {
    if model.current < 0 || pattern < 0 { return; }
    let s .= model.sessions[model.current];
    if pattern >= s.patterns.len { return; }
    let key = override_key(s.patterns[pattern].span);
    var i = 0;
    while i < s.overrides.len {
        if s.overrides[i].pattern_key == key { remove_at(s.overrides, i); } else { i += 1; }
    }
}

// The panels the current view may show, as a mask of `panel_bit`s. At the Pattern level, pinned panels whose data the
// engine has are added and hidden ones removed.
fn view_panels(model: const Model&) -> u64 {
    let caps = view_caps(model).telemetry;
    let traits = focused_traits(model);
    var mask = applicable_panels(model.level, caps, traits);
    // What the engine could show for any pattern: traits all present.
    let possible = applicable_panels(model.level, caps, TraitSet { events: true, pitched: true, named: true,
                                                                   varying: [true; PARAM_COUNT] });
    let p = focused_pattern(model);
    // The configuration's rules by trait, then its hidden panels.
    if model.level == Level.Pattern && p >= 0 {
        for rule in model.config.rules {
            let holds = match rule.when {
                Always => true, Events => traits.events, Pitched => traits.pitched, Named => traits.named,
                Varying => any_varying(traits),
            };
            if holds { mask = (mask | (rule.show & possible)) & ~rule.hide; }
        }
    }
    for settings in model.config.panels { if settings.hidden { mask &= ~panel_bit(settings.kind); } }
    if model.level == Level.Pattern && p >= 0 {
        let s = model.sessions[model.current];
        // A muted pattern plays nothing: only the code and the clock, unless the user pinned more.
        if s.patterns[p].span.muted {
            mask &= panel_bit(PanelKind.Editor) | panel_bit(PanelKind.Log) | panel_bit(PanelKind.Tempo) | panel_bit(PanelKind.BeatBar);
        }
        let key = override_key(s.patterns[p].span);
        for o in s.overrides {
            if o.pattern_key != key { continue; }
            if o.pinned { mask |= panel_bit(o.panel) & possible; } else { mask &= ~panel_bit(o.panel); }
        }
    }
    return mask;
}

// The layout the current level shows.
// Why the automatic Pattern layout shows nothing but the code for the focused pattern, and what to do about it; empty
// when it shows more, or when there is nothing to explain.
fn pattern_view_note(model: const Model&, out: u8[>..]&) {
    if model.level != Level.Pattern || model.arranging || editing_config(model) { return; }
    let p = focused_pattern(model);
    if p < 0 { return; }
    let layout = view_layout(model);
    if !layout.automatic { return; }
    for node in layout.nodes {
        if !is_leaf(node) { continue; }
        let kind = leaf_panel(node);
        if kind != PanelKind.Editor && kind != PanelKind.Log && kind != PanelKind.Tempo && kind != PanelKind.BeatBar { return; }
    }
    let s = model.sessions[model.current];
    let pattern = s.patterns[p];
    // The keys named are the user's.
    let keys = config_bindings(model.config);
    fn key(command: Command, context: KeyContext = KeyContext.Any) -> u8[>..] { return key_of(model, command, context); }
    var soloed = -1;
    for i in s.patterns.len { if s.patterns[i].soloed { soloed = i; } }
    if pattern.span.muted {
        format(out, "This pattern is muted: its label starts with _, so it plays nothing and there is nothing to draw. ",
               key(Command.Mute, KeyContext.Browsing)[..], " unmutes it (", key(Command.Mute, KeyContext.Editing)[..],
               " while editing), and the panels for its sound come back.");
    } else if soloed >= 0 && soloed != p {
        format(out, "This pattern is silent while ", s.patterns[soloed].display[..], " is soloed. ", key(Command.Solo, KeyContext.Browsing)[..], " on that pattern ends the solo.");
    } else if s.status != EngineStatus.Running {
        format(out, "The ", s.caps.name[..], " engine is not running, so nothing is heard or drawn. ",
               key(Command.ToggleEngine)[..], " starts it.");
    } else if !s.caps.telemetry.events {
        format(out, "The ", s.caps.name[..], " engine does not report its events, so there is nothing to draw for one pattern.");
    } else if !focused_traits(model).events {
        format(out, "Nothing has played from this pattern yet. ", key(Command.Evaluate)[..], " evaluates it (",
               key(Command.EvaluateDocument)[..], " the whole file); ",
               "the panels for what it plays appear once it sounds.");
    }
}

fn view_layout(model: const Model&) -> Layout {
    // A configuration file shows only itself and the log.
    if editing_config(model) && model.level != Level.Workspace && !model.arranging { return preset_file_plain(); }
    // Before any file is open the Workspace level is a launcher: the list of pattern files, and nothing to meter yet.
    // A configured start layout, or the user's own mission layout, is respected.
    if model.level == Level.Workspace && model.sessions.len == 0 && !model.arranging && model.layouts[0] == 0
       && config_start(model.config, Level.Workspace).len == 0 && !config_overrides(model.config, "mission") {
        return preset_launcher();
    }
    let index = model.layouts[match model.level { Workspace => 0, File => 1, Pattern => 2 }];
    let slot = match model.level { Workspace => 0, File => 1, Pattern => 2 };
    var layout = if model.arranging { model.arrange } else if model.edited_on[slot] { model.edited[slot] }
                 else { config_layout(model.config, model.level, index) };
    if !layout.automatic {
        detail_default_options(model, layout);
        return layout;
    }
    let p = focused_pattern(model);
    var lines = 3;
    var varying = TraitSet { .. }.varying;
    if p >= 0 {
        let s = model.sessions[model.current];
        lines = s.patterns[p].span.last_line - s.patterns[p].span.first_line + 1;
        let traits = focused_traits(model);
        varying = traits.varying;
        // A pinned parameter curve shows every parameter seen, varying or not.
        for o in s.overrides {
            if o.pattern_key == override_key(s.patterns[p].span) && o.pinned && o.panel == PanelKind.ParameterCurve {
                for k in PARAM_COUNT { if s.patterns[p].traits.seen[k] { varying[k] = true; } }
            }
        }
    }
    var automatic = automatic_layout(view_panels(model), varying[..], lines, layout.id[..] == "focus");
    detail_default_options(model, automatic);
    return automatic;
}

// Leaves a layout gives no option get their panel's configured one.
fn detail_default_options(model: const Model&, layout: Layout&) {
    if model.config.panels.len == 0 { return; }
    for &node in layout.nodes {
        if !is_leaf(node) || node.option.len > 0 { continue; }
        let settings = config_panel(model.config, leaf_panel(node));
        node.option.append(settings.option[..]);
    }
}

// The area panels get: the terminal less the breadcrumb line at the top and the key hint line at the bottom.
// Without boxes, a column of margin at each side.
fn view_area(model: const Model&) -> loon::Rect {
    let w = model.size.width;
    let h = model.size.height;
    if boxed(model) { return loon::Rect { 0, 1, w, max(0, h - 2) }; }
    return loon::Rect { 1, 1, max(0, w - 2), max(0, h - 2) };
}

// Solves the current view: its layout, else the level's plain layout. False when not even that fits.
// At the File level the code comes first: in the first built-in layout (Stage), panels other than the code and the top strip are left
// out, lowest on screen first, until the code is as tall as the view less 8 rows (up to 18) and as wide as its
// longest line with the gutter and pattern meters (up to 72 columns; from 100 columns on, at most three fifths of the
// view). So a 120x30 terminal shows the code, one column of visuals and the top strip, and an 80x24 one the code
// whole with a thin level strip (`preset_stage_narrow`).
fn solve_view(model: const Model&, out: Placement&) -> bool {
    let area = view_area(model);
    // A panel zoomed to the whole view (a double click on it, or the status message for the log).
    if model.zoomed != PanelKind.Editor && !model.arranging && area.width > 0 && area.height > 0 {
        out.leaves.clear();
        var leaf = Placed { panel: model.zoomed, rect: area, .. };
        if model.zoomed == PanelKind.Log { leaf.option.append("all"); }
        out.leaves.push(leaf);
        return true;
    }
    var mask = view_panels(model);
    let layout = view_layout(model);
    let slot = match model.level { Workspace => 0, File => 1, Pattern => 2 };
    let code_first = model.level == Level.File && !model.arranging && !model.edited_on[slot]
                     && detail_preset_index(Level.File, layout.id[..]) == 0 && !config_overrides(model.config, layout.id[..]);
    if !solve_layout(layout, area, mask, out) {
        let plain = plain_layout(model.level);
        return solve_layout(plain, area, mask, out);
    }
    if !code_first { return true; }
    // The width the code wants: its longest line, the gutter and the pattern meters, up to 72 columns.
    var code_width: i32 = 40;
    if has_open_file(model) && model.sessions[model.current].editor >= 0 {
        let editor .= current_view(model);
        for line in loon::code_line_count(editor) {
            code_width = max(code_width, min(72, loon::text_width(loon::code_line(editor, line)) as i32 + 6 + PATTERN_METER + 2));
        }
    }
    for attempt in MAX_NODES {
        let editor = placed_index(out, PanelKind.Editor);
        if editor < 0 { return true; }
        let r = out.leaves[editor].rect;
        if r.height >= min(18, area.height - 8) && r.width >= min(code_width, if area.width >= 100 { area.width * 3 / 5 } else { area.width - 2 }) { return true; }
        var victim = -1;
        for i in out.leaves.len {
            let kind = out.leaves[i].panel;
            if kind == PanelKind.Editor || kind == PanelKind.Tempo || kind == PanelKind.BeatBar { continue; }
            // The lowest on screen goes first (the row under the code, then what is under the visual beside it),
            // and of those the least important.
            if victim < 0 { victim = i; continue; }
            let a = out.leaves[i].rect;
            let b = out.leaves[victim].rect;
            if a.y > b.y || (a.y == b.y && panel_info(kind).priority < panel_info(out.leaves[victim].panel).priority) { victim = i; }
        }
        if victim < 0 { return true; }
        // The last visual does not go: on a small terminal a thin level strip stays under the top strip, so the
        // screen never looks dead while playing.
        var charts = 0;
        for leaf in out.leaves { if panel_info(leaf.panel).chart { charts += 1; } }
        if charts <= 1 && panel_info(out.leaves[victim].panel).chart {
            var narrow = Placement { .. };
            let thin = preset_stage_narrow();
            if solve_layout(thin, area, view_panels(model), narrow) { out = narrow; }
            return true;
        }
        var trial = Placement { .. };
        let without = mask & ~panel_bit(out.leaves[victim].panel);
        if !solve_layout(layout, area, without, trial) { return true; }
        mask = without;
        out = trial;
    }
    return true;
}

// The visible sessions: every open one at the Workspace level, else the current one.
fn session_visible(model: const Model&, index: i64) -> bool {
    return model.level == Level.Workspace || index == model.current;
}

// True while a visible session is playing, so the screen animates.
fn animating(model: const Model&) -> bool {
    for i in model.sessions.len {
        let s = model.sessions[i];
        if session_visible(model, i) && s.status == EngineStatus.Running && s.frame.running { return true; }
    }
    return false;
}
