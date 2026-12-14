// The pieces under the screens: finding patterns, mute and solo, the null engine's signal, traits, which panels
// apply, and layouts (their tree, their file form and the solver).
import orpheo from "..";
import loon from "nicodes/loon@092f44da10272b4559e34f7d2a803e5a7bbef0f7";
import .support;
import os;
import std;

fn scan(text: const u8[:], out: orpheo::PatternSpan[..orpheo::MAX_PATTERNS]&) -> i64 {
    return orpheo::scan_patterns(orpheo::Dialect.Strudel, text, out);
}

fn scanner_labels() {
    var p: orpheo::PatternSpan[..orpheo::MAX_PATTERNS] = [];
    let text = "setcps(0.5)\n\n$: s(\"bd sd\")\n  .gain(0.8)\n\n_$: s(\"hh*8\")\nbass: note(\"c2\")\n// a comment\n\n_lead: n(\"0\")\n";
    assert(scan(text, p) == 4);
    assert(p[0].first_line == 3 && p[0].last_line == 4 && !p[0].muted && p[0].name.len == 0);
    assert(text[p[0].start..p[0].end] == "$: s(\"bd sd\")\n  .gain(0.8)");
    assert(p[1].first_line == 6 && p[1].last_line == 6 && p[1].muted && text[p[1].label_at] == '_');
    // A pattern runs to the next label; a trailing comment and blank line are not part of it.
    assert(p[2].name[..] == "bass" && p[2].first_line == 7 && p[2].last_line == 7 && !p[2].muted);
    assert(p[3].name[..] == "lead" && p[3].muted && p[3].first_line == 10);
    // Plain dialect: no patterns.
    assert(orpheo::scan_patterns(orpheo::Dialect.Plain, text, p) == 0 && p.len == 0);
    // A blank line inside a chain continued with `.` does not end the pattern; one before other code does.
    assert(scan("$: s(\"bd\")\n\n  .fast(2)\n\nsetcps(1)\n", p) == 1 && p[0].last_line == 3);
    assert(orpheo::pattern_at_line(p[..], 2) == 0 && orpheo::pattern_at_line(p[..], 5) == -1);
    // Indented labels count; an empty document has none.
    assert(scan("  $: s(\"bd\")", p) == 1 && p[0].label_at == 2);
    assert(scan("", p) == 0);
}

// JavaScript that looks like labels and is not.
fn scanner_awkward_javascript() {
    var p: orpheo::PatternSpan[..orpheo::MAX_PATTERNS] = [];
    // Object keys inside braces, a ternary's branch, switch labels, a `::` and labels inside strings and comments.
    let text = str("const o = {\n  bass: 1,\n  lead: 2,\n}\n",
                   "let x = flag ?\n  bass: 2\n",
                   "switch (k) {\ncase 1: break\ndefault: break\n}\n",
                   "a::b\n",
                   "let s = `\n$: not a pattern\n`\n",
                   "/*\n$: s(\"bd\")\n*/\n",
                   "// $: s(\"bd\")\n",
                   "\"$: s('bd')\"\n");
    assert(scan(text, p) == 0);
    // Strings with colons and brackets do not confuse what follows.
    assert(scan("$: s(\"bd:3 [sd sd]\")\nkeys: note(\"{c e}\")\n", p) == 2 && p[1].name[..] == "keys");
    // A name too long to keep is not a label.
    assert(scan("abcdefghijklmnopqrstuvwxyz: 1\n", p) == 0);
    // More patterns than are kept are still counted.
    var many: u8[>..] = [];
    for i in orpheo::MAX_PATTERNS + 3 { many.append("$: s(\"bd\")\n"); }
    assert(scan(many[..], p) == orpheo::MAX_PATTERNS + 3 && p.len == orpheo::MAX_PATTERNS);
}

// Identity across edits: a session's patterns keep their ids when lines move, labels are renamed or muted.
fn pattern_identity() {
    let directory = check::scratch("core-identity");
    var code = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { .. };
    var model = orpheo::Model { prompt: prompt, .. };
    model.editors.push(&code);
    let caps = orpheo::null_caps();
    orpheo::start(model, directory[..], caps);
    orpheo::settle(model, host);
    model.sessions.push(orpheo::Session { caps: caps, .. });
    orpheo::switch_session(model, 0);
    fn set(text: const u8[:]) {
        loon::code_load(orpheo::current_code(model), text);
        orpheo::refresh_patterns(model, 0);
    }
    fn id_of(display: const u8[:]) -> i32 {
        for p in model.sessions[0].patterns { if p.display[..] == display { return p.id; } }
        return -1;
    }
    set("$: s(\"bd\")\nbass: note(\"c\")\n$: s(\"hh\")\n");
    let first = id_of("$1");
    let bass = id_of("bass");
    let third = id_of("$3");
    assert(first > 0 && bass > 0 && third > 0 && first != bass && bass != third);
    // Lines inserted above move every pattern; the ids stay.
    set("setcps(1)\n\n$: s(\"bd\")\nbass: note(\"c\")\n$: s(\"hh\")\n");
    assert(id_of("$1") == first && id_of("bass") == bass && id_of("$3") == third);
    assert(model.sessions[0].patterns[1].span.first_line == 4);
    // Editing a pattern's label line keeps it (nearest unclaimed); a named one keeps its id by name.
    set("setcps(1)\n\n$: s(\"bd sd\")\nbass: note(\"c e\")\n$: s(\"hh\")\n");
    assert(id_of("$1") == first && id_of("bass") == bass && id_of("$3") == third);
    // Muting changes the text but not the identity.
    set("setcps(1)\n\n$: s(\"bd sd\")\n_bass: note(\"c e\")\n$: s(\"hh\")\n");
    assert(id_of("bass") == bass && model.sessions[0].patterns[1].span.muted);
    // Removing the first pattern renumbers the display names; the third keeps its id.
    set("bass: note(\"c e\")\n$: s(\"hh\")\n");
    assert(id_of("bass") == bass && id_of("$2") == third);
    // A new pattern gets a new id.
    set("bass: note(\"c e\")\n$: s(\"hh\")\nlead: n(\"0\")\n");
    assert(id_of("lead") > third && id_of("lead") != first);
}

fn mute_and_solo_text() {
    var p: orpheo::PatternSpan[..orpheo::MAX_PATTERNS] = [];
    let text = "$: s(\"bd\")\n  bass: note(\"c\")\n_$: s(\"hh\")\n";
    assert(scan(text, p) == 3);
    var out: u8[>..] = [];
    var at, delta = orpheo::toggle_mute(text, p[1], out);
    assert(out[..] == "$: s(\"bd\")\n  _bass: note(\"c\")\n_$: s(\"hh\")\n" && at == p[1].label_at && delta == 1);
    out.clear();
    at, delta = orpheo::toggle_mute(text, p[2], out);
    assert(out[..] == "$: s(\"bd\")\n  bass: note(\"c\")\n$: s(\"hh\")\n" && delta == -1);
    // Muting twice gives the text back.
    var again: u8[>..]                                     = [];
    var q:     orpheo::PatternSpan[..orpheo::MAX_PATTERNS] = [];
    scan(out[..], q);
    orpheo::toggle_mute(out[..], q[2], again);
    assert(again[..] == text);

    // Solo: the others that play are muted in the copy; already muted ones and the soloed one are left alone.
    out.clear();
    orpheo::solo_copy(text, p[..], [false, true, false], out);
    assert(out[..] == "_$: s(\"bd\")\n  bass: note(\"c\")\n_$: s(\"hh\")\n");
    out.clear();
    orpheo::solo_copy(text, p[..], [true, true, false], out);
    assert(out[..] == text);
    out.clear();
    orpheo::solo_copy(text, p[..], [false, false, false], out);
    assert(out[..] == text);
}

fn telemetry_at(host: orpheo::EngineHost&, seconds: f64, frame: orpheo::TelemetryFrame&) -> bool {
    return orpheo::engine_telemetry(host, 0, (seconds * 1000000000.0) as! i64, frame);
}

fn evaluate(host: orpheo::EngineHost&, text: const u8[:]) {
    var out:   orpheo::EngineMessage[>..<] = [];
    var texts: u8[>..<]                    = [];
    let whole = orpheo::whole_document(text);
    orpheo::engine_send(host, 0, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Document, whole.first_line, whole.last_line },
                        text, out, texts);
}

fn null_engine_signal() {
    let text = "$: s(\"bd ~ sd hh\").pan(0.25)\nbass: note(\"c2 e2 g2\").s(\"saw\")\n  .lpf(sine.range(200, 2000))\n_$: s(\"cp\")\n";
    var a = orpheo::EngineHost { .. };
    var b = orpheo::EngineHost { .. };
    var frame = orpheo::TelemetryFrame { .. };
    var other = orpheo::TelemetryFrame { .. };
    // A stopped engine has no frames.
    assert(!telemetry_at(a, 0.0, frame));
    var out:   orpheo::EngineMessage[>..<] = [];
    var texts: u8[>..<]                    = [];
    orpheo::engine_send(a, 0, orpheo::EngineRequest.Start, "", out, texts);
    orpheo::engine_send(b, 0, orpheo::EngineRequest.Start, "", out, texts);
    // Running but nothing evaluated: a frame, silent.
    assert(telemetry_at(a, 0.0, frame) && !frame.running && frame.events.len == 0 && frame.peak[0] == 0.0);
    telemetry_at(b, 0.0, frame);
    evaluate(a, text);
    evaluate(b, text);
    // The same time gives the same frame, in two engines.
    assert(telemetry_at(a, 1.3, frame) && telemetry_at(b, 1.3, other));
    assert(frame.running && frame.cps == 0.5 && abs(frame.cycle - 0.65) < 0.000001);
    assert(frame.events.len == other.events.len && frame.ranges.len == other.ranges.len);
    for i in orpheo::MAX_BANDS { assert(frame.bands[i] == other.bands[i]); }
    for i in orpheo::MAX_SAMPLES { assert(frame.samples[i] == other.samples[i]); }
    assert(frame.rms[0] == other.rms[0] && frame.peak[1] == other.peak[1]);
    // Events of two cycles: 3 sounding steps of the first pattern and 3 notes of bass per cycle; the muted one is silent.
    var drums = 0;
    var notes = 0;
    var lpf_low = 1e9;
    var lpf_high = -1e9;
    for e in frame.events {
        assert(e.start >= 0.0 && e.end <= 2.0 && e.start < e.end);
        if e.pattern_line == 1 {
            drums += 1;
            assert(!e.has_note && e.sound.len > 0);
            let pan, found = check_param(e, orpheo::Param.Pan);
            assert(found && pan == 0.25);
        } else {
            assert(e.pattern_line == 2 && e.has_note && e.sound[..] == "saw");
            notes += 1;
            let lpf, found = check_param(e, orpheo::Param.Lpf);
            assert(found && lpf >= 200.0 && lpf <= 2000.0);
            lpf_low = min(lpf_low, lpf);
            lpf_high = max(lpf_high, lpf);
        }
    }
    assert(drums == 6 && notes == 6 && lpf_high > lpf_low);
    // Note names: c2 is MIDI 36.
    var c2 = false;
    for e in frame.events { if e.has_note && e.note == 36.0 { c2 = true; } }
    assert(c2);
    // Sounding ranges point at the words in the text.
    assert(frame.ranges.len > 0);
    for r in frame.ranges {
        let line_start = if r.line == 1 { 0 } else { orpheo::line_start(text, find(text, "bass")) };
        assert(r.line == 1 || r.line == 2);
        let word = text[line_start + r.start..line_start + r.end];
        assert(word == "bd" || word == "sd" || word == "hh" || word == "c2" || word == "e2" || word == "g2" || word == "saw");
    }
    // Spectrum, waveform and levels are in range and not silent.
    var loudest = 0.0;
    for i in orpheo::MAX_BANDS { assert(frame.bands[i] >= 0.0 && frame.bands[i] <= 1.0); loudest = max(loudest, frame.bands[i]); }
    for i in orpheo::MAX_SAMPLES { assert(frame.samples[i] >= -1.0 && frame.samples[i] <= 1.0); }
    assert(loudest > 0.1 && frame.rms[0] > 0.0 && frame.peak[0] >= frame.rms[0]);
    // Panned left, the first pattern makes the left channel louder than the right while only it sounds.
    // A later time moves the clock; the cycle follows the tempo.
    assert(telemetry_at(a, 3.3, frame) && abs(frame.cycle - 1.65) < 0.000001);
    // Hush silences until the next evaluation.
    orpheo::engine_send(a, 0, orpheo::EngineRequest.Hush, "", out, texts);
    assert(telemetry_at(a, 3.4, frame) && !frame.running && frame.events.len == 0 && frame.rms[0] == 0.0);
    evaluate(a, text);
    assert(telemetry_at(a, 3.5, frame) && frame.running);
    // Muting everything is silence too.
    evaluate(a, "_$: s(\"bd\")\n");
    assert(telemetry_at(a, 3.6, frame) && !frame.running);
    // A text without labels is one pattern.
    evaluate(a, "note(\"c e g\")\n");
    assert(telemetry_at(a, 3.7, frame) && frame.running && frame.events.len == 6);
    // Stopping ends the frames.
    orpheo::engine_send(a, 0, orpheo::EngineRequest.Stop, "", out, texts);
    assert(!telemetry_at(a, 3.8, frame));
}

fn check_param(event: const orpheo::TelemetryEvent&, param: orpheo::Param) -> f64, bool {
    for p in event.params { if p.param == param { return p.value, true; } }
    return 0.0, false;
}

fn traits() {
    var t = orpheo::Traits { .. };
    var set = orpheo::trait_set(t, 0.0);
    assert(!set.events && !set.pitched && !set.named && !orpheo::any_varying(set));
    var e = orpheo::TelemetryEvent { has_note: true, note: 48.0, .. };
    e.sound.append("piano");
    e.params.push(orpheo::ParamValue { orpheo::Param.Lpf, 400.0 });
    orpheo::trait_observe(t, e, 1.0);
    set = orpheo::trait_set(t, 1.0);
    assert(set.events && set.pitched && !set.named && !orpheo::any_varying(set));
    // The same value again does not vary; another does.
    orpheo::trait_observe(t, e, 1.5);
    assert(!orpheo::any_varying(orpheo::trait_set(t, 1.5)));
    e.params[0].value = 800.0;
    orpheo::trait_observe(t, e, 2.0);
    set = orpheo::trait_set(t, 2.0);
    assert(set.varying[orpheo::param_index(orpheo::Param.Lpf)] && !set.varying[orpheo::param_index(orpheo::Param.Gain)]);
    // Traits hold through quiet cycles, so panels do not flicker, then lapse.
    assert(orpheo::trait_set(t, 2.0 + orpheo::TRAIT_HOLD - 0.1).pitched);
    assert(!orpheo::trait_set(t, 2.0 + orpheo::TRAIT_HOLD + 0.1).pitched);
    // A named sound without pitch.
    var d = orpheo::TelemetryEvent { .. };
    d.sound.append("bd");
    orpheo::trait_observe(t, d, 3.0);
    assert(orpheo::trait_set(t, 3.0).named && t.sounds.len == 2 && t.sounds[1][..] == "bd");
}

fn applicability() {
    let all = orpheo::null_caps().telemetry;
    let none = orpheo::TelemetryCaps { .. };
    let no_traits = orpheo::TraitSet { .. };
    fn applies(kind: orpheo::PanelKind, level: orpheo::Level, caps: orpheo::TelemetryCaps, set: orpheo::TraitSet) -> bool {
        return orpheo::panel_applies(kind, level, caps, set);
    }
    // Levels.
    assert(applies(orpheo::PanelKind.FileTiles, orpheo::Level.Workspace, all, no_traits));
    assert(!applies(orpheo::PanelKind.FileTiles, orpheo::Level.File, all, no_traits));
    assert(!applies(orpheo::PanelKind.Editor, orpheo::Level.Workspace, all, no_traits));
    assert(applies(orpheo::PanelKind.StructureStrip, orpheo::Level.Pattern, all, orpheo::TraitSet { events: true, .. }));
    // An engine without telemetry gets only the text panels.
    assert(applies(orpheo::PanelKind.Editor, orpheo::Level.File, none, no_traits));
    assert(applies(orpheo::PanelKind.Log, orpheo::Level.File, none, no_traits));
    assert(!applies(orpheo::PanelKind.Spectrum, orpheo::Level.File, none, no_traits));
    assert(!applies(orpheo::PanelKind.Tempo, orpheo::Level.File, none, no_traits));
    // At the Pattern level the traits decide.
    let pitched = orpheo::TraitSet { events: true, pitched: true, .. };
    assert(applies(orpheo::PanelKind.PianoRoll, orpheo::Level.Pattern, all, pitched));
    assert(!applies(orpheo::PanelKind.StepGrid, orpheo::Level.Pattern, all, pitched));
    assert(!applies(orpheo::PanelKind.ParameterCurve, orpheo::Level.Pattern, all, pitched));
    var varying = pitched;
    varying.varying[0] = true;
    assert(applies(orpheo::PanelKind.ParameterCurve, orpheo::Level.Pattern, all, varying));
    // The sound panels apply to any pattern with events: they show its own sound when the engine taps each pattern, and
    // the whole mix (saying so in the title) when it does not.
    assert(applies(orpheo::PanelKind.Spectrum, orpheo::Level.Pattern, all, pitched));
    assert(applies(orpheo::PanelKind.LoudnessHistory, orpheo::Level.Pattern, all, pitched));
    assert(!applies(orpheo::PanelKind.Scope, orpheo::Level.Pattern, all, orpheo::TraitSet { .. }));
    // Identifiers are stable and unique, and name their panel back.
    for p in orpheo::PANELS {
        let kind, found = orpheo::panel_from_id(p.id);
        assert(found && kind == p.kind && orpheo::panel_info(p.kind).id == p.id);
    }
    let unknown, found = orpheo::panel_from_id("nope");
    assert(!found);
}

fn layout_tree() {
    var l = orpheo::new_layout("t", "Test", orpheo::Level.File);
    orpheo::add_split(l, 0, orpheo::SplitAxis.Column);
    orpheo::add_leaf(l, 1, orpheo::PanelKind.Editor, orpheo::weight(3));
    orpheo::add_leaf(l, 1, orpheo::PanelKind.Log, orpheo::cells(5), "all");
    assert(orpheo::layout_valid(l) && orpheo::child_count(l, 0) == 2);
    // Insert beside along the split's own axis: a sibling.
    assert(orpheo::layout_insert(l, 1, orpheo::PanelKind.Scope, orpheo::SplitAxis.Column));
    assert(orpheo::layout_valid(l) && orpheo::child_count(l, 0) == 3 && orpheo::leaf_panel(l.nodes[2]) == orpheo::PanelKind.Scope);
    // Across it: the leaf is wrapped in a new row split that keeps its size.
    assert(orpheo::layout_insert(l, 1, orpheo::PanelKind.Spectrum, orpheo::SplitAxis.Row));
    assert(orpheo::layout_valid(l) && !orpheo::is_leaf(l.nodes[1]) && orpheo::child_count(l, 1) == 2);
    assert(l.nodes[1].size == orpheo::weight(3) && orpheo::leaf_panel(l.nodes[3]) == orpheo::PanelKind.Spectrum);
    // Swap shows the panels in each other's places.
    let editor = orpheo::find_leaf(l, orpheo::PanelKind.Editor);
    let log = orpheo::find_leaf(l, orpheo::PanelKind.Log, "all");
    assert(orpheo::layout_swap(l, editor, log));
    assert(orpheo::leaf_panel(l.nodes[editor]) == orpheo::PanelKind.Log && l.nodes[editor].option[..] == "all");
    assert(orpheo::layout_swap(l, editor, log));
    assert(!orpheo::layout_swap(l, 0, log));
    // Resizing; nothing below one.
    assert(orpheo::layout_resize(l, log, orpheo::cells(7)) && l.nodes[log].size == orpheo::cells(7));
    assert(!orpheo::layout_resize(l, log, orpheo::weight(0)));
    // Removing the spectrum leaves its split with one child, which takes the split's place and size.
    assert(orpheo::layout_remove(l, orpheo::find_leaf(l, orpheo::PanelKind.Spectrum)));
    assert(orpheo::layout_valid(l) && orpheo::is_leaf(l.nodes[1]) && l.nodes[1].size == orpheo::weight(3));
    assert(!orpheo::layout_remove(l, 0));
    // The configuration form.
    var text: u8[>..] = [];
    orpheo::layout_format(text, l);
    assert(text[..] == str("[[layout]]\nid = \"t\"\nname = \"Test\"\nlevel = \"file\"\n",
                          "root = { column = [\n  { panel = \"editor\", weight = 3 },\n  { panel = \"scope\", weight = 1 },\n",
                          "  { panel = \"log\", option = \"all\", cells = 7 }\n], weight = 1 }\n")[..]);
    // Every preset is well formed and names only panels of its level.
    for level in [orpheo::Level.Workspace, orpheo::Level.File, orpheo::Level.Pattern] {
        for i in orpheo::level_layout_count(level) {
            let preset = orpheo::level_layout(level, i);
            if preset.automatic { continue; }
            assert(orpheo::layout_valid(preset) && preset.level == level);
            for node in preset.nodes {
                if orpheo::is_leaf(node) {
                    assert((orpheo::panel_info(orpheo::leaf_panel(node)).levels & orpheo::level_bit(level)) != 0);
                }
            }
        }
    }
}

fn solver() {
    let everything: u64 = 0xffffffffffffffff;
    var placed = orpheo::Placement { .. };
    var l = orpheo::new_layout("t", "Test", orpheo::Level.File);
    orpheo::add_split(l, 0, orpheo::SplitAxis.Row);
    orpheo::add_leaf(l, 1, orpheo::PanelKind.Editor, orpheo::weight(2));
    orpheo::add_leaf(l, 1, orpheo::PanelKind.Log, orpheo::weight(1));
    orpheo::add_leaf(l, 1, orpheo::PanelKind.Tempo, orpheo::cells(20));
    // Weights share what the fixed leaf leaves, in proportion, and the leaves tile the area.
    assert(orpheo::solve_layout(l, loon::Rect { 0, 0, 110, 20 }, everything, placed));
    assert(placed.leaves.len == 3);
    assert(placed.leaves[0].rect == loon::Rect { 0, 0, 60, 20 });
    assert(placed.leaves[1].rect == loon::Rect { 60, 0, 30, 20 });
    assert(placed.leaves[2].rect == loon::Rect { 90, 0, 20, 20 });
    // A panel that does not apply is dropped and the space closes up.
    let no_log = everything & ~orpheo::panel_bit(orpheo::PanelKind.Log);
    assert(orpheo::solve_layout(l, loon::Rect { 0, 0, 110, 20 }, no_log, placed));
    assert(placed.leaves.len == 2 && placed.leaves[0].rect.width == 90 && placed.leaves[1].rect.x == 90);
    // A weighted leaf is not squeezed below its smallest size: the editor (20) keeps 20 of 50, the log takes the rest.
    assert(orpheo::solve_layout(l, loon::Rect { 0, 0, 62, 20 }, everything, placed));
    assert(placed.leaves.len == 3 && placed.leaves[0].rect.width >= 20 && placed.leaves[1].rect.width >= 20);
    // Too narrow for all three: the lowest priority (log, 60, below tempo's 70) goes first.
    assert(orpheo::solve_layout(l, loon::Rect { 0, 0, 50, 20 }, everything, placed));
    assert(placed.leaves.len == 2 && orpheo::placed_index(placed, orpheo::PanelKind.Log) < 0);
    assert(placed.leaves[0].rect.width == 30 && placed.leaves[1].rect.width == 20);
    // Too short for a panel: dropped. Too small for any: false.
    assert(orpheo::solve_layout(l, loon::Rect { 0, 0, 110, 2 }, everything, placed) == false);
    assert(!orpheo::solve_layout(l, loon::Rect { 0, 0, 0, 0 }, everything, placed));
    assert(!orpheo::solve_layout(l, loon::Rect { 0, 0, 10, 3 }, everything, placed));
    assert(!orpheo::solve_layout(l, loon::Rect { 0, 0, 110, 20 }, 0, placed));
    // A fixed leaf smaller than its panel's minimum is dropped rather than drawn cut.
    var m = orpheo::new_layout("m", "Min", orpheo::Level.File);
    orpheo::add_split(m, 0, orpheo::SplitAxis.Column);
    orpheo::add_leaf(m, 1, orpheo::PanelKind.Editor);
    orpheo::add_leaf(m, 1, orpheo::PanelKind.Spectrum, orpheo::cells(2));
    assert(orpheo::solve_layout(m, loon::Rect { 0, 0, 40, 20 }, everything, placed));
    assert(placed.leaves.len == 1 && placed.leaves[0].rect.height == 20);
    // Nested splits, solved at every preset of every level, at the sizes the journeys use: leaves stay inside the
    // area, do not overlap and meet their minimums.
    for size in [loon::Rect { 0, 1, 160, 43 }, loon::Rect { 0, 1, 80, 22 }, loon::Rect { 0, 1, 40, 8 }] {
        for level in [orpheo::Level.Workspace, orpheo::Level.File] {
            for i in orpheo::level_layout_count(level) {
                let preset = orpheo::level_layout(level, i);
                if !orpheo::solve_layout(preset, size, everything, placed) { continue; }
                for a in placed.leaves.len {
                    let r = placed.leaves[a].rect;
                    let info = orpheo::panel_info(placed.leaves[a].panel);
                    assert(r.width >= info.min_w && r.height >= info.min_h);
                    assert(r.x >= size.x && r.y >= size.y && r.x + r.width <= size.x + size.width
                           && r.y + r.height <= size.y + size.height);
                    for b in a + 1..placed.leaves.len {
                        let o = placed.leaves[b].rect;
                        assert(r.x + r.width <= o.x || o.x + o.width <= r.x || r.y + r.height <= o.y || o.y + o.height <= r.y);
                    }
                }
            }
        }
        // The plain layouts always fit at the smallest screen Orpheo draws.
        let plain = orpheo::plain_layout(orpheo::Level.File);
        assert(orpheo::solve_layout(plain, size, everything, placed));
    }
}

fn automatic() {
    var varying: bool[orpheo::PARAM_COUNT] = [false; orpheo::PARAM_COUNT];
    let pitched = orpheo::TraitSet { events: true, pitched: true, .. };
    var mask = orpheo::applicable_panels(orpheo::Level.Pattern, orpheo::null_caps().telemetry, pitched);
    var l = orpheo::automatic_layout(mask, varying[..], 2);
    assert(orpheo::layout_valid(l) && l.automatic);
    assert(orpheo::find_leaf(l, orpheo::PanelKind.PianoRoll) >= 0 && orpheo::find_leaf(l, orpheo::PanelKind.StepGrid) < 0);
    assert(orpheo::find_leaf(l, orpheo::PanelKind.ParameterCurve) < 0);
    // One curve per varying parameter, named by its option.
    varying[orpheo::param_index(orpheo::Param.Lpf)] = true;
    varying[orpheo::param_index(orpheo::Param.Pan)] = true;
    var set = pitched;
    set.varying = varying;
    mask = orpheo::applicable_panels(orpheo::Level.Pattern, orpheo::null_caps().telemetry, set);
    l = orpheo::automatic_layout(mask, varying[..], 2);
    assert(orpheo::find_leaf(l, orpheo::PanelKind.ParameterCurve, "lpf") >= 0);
    assert(orpheo::find_leaf(l, orpheo::PanelKind.ParameterCurve, "pan") >= 0);
    // The editor alone still makes a valid tree.
    l = orpheo::automatic_layout(orpheo::panel_bit(orpheo::PanelKind.Editor), varying[..], 2);
    assert(orpheo::layout_valid(l) && orpheo::find_leaf(l, orpheo::PanelKind.Editor) >= 0);
    var placed = orpheo::Placement { .. };
    assert(orpheo::solve_layout(l, loon::Rect { 0, 1, 80, 22 }, orpheo::panel_bit(orpheo::PanelKind.Editor), placed));
}

fn main() {
    scanner_labels();
    scanner_awkward_javascript();
    pattern_identity();
    mute_and_solo_text();
    null_engine_signal();
    traits();
    applicability();
    layout_tree();
    solver();
    automatic();
    print("core: ok");
}
