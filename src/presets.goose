namespace orpheo;

// The built-in layouts, written in the same form as a user's own (layout.goose). Each mirrors one of the approved
// mockups; a terminal is coarser than the mockups' pixels, so sizes are in cells and weights. The first layout of a
// level is the one it opens with; "plain" is what a level falls back to when the terminal is too small for the
// others.

// Panels have no boxes by default: a label line and a blank column or row between them (view.goose). The top strip
// is the tempo in big figures and the beat across the top, four rows with its gap.

// Workspace before any file is open: the list of pattern files, nothing else (view_layout picks it).
fn preset_launcher() -> Layout {
    var l = new_layout("launcher", "Launcher", Level.Workspace);
    add_leaf(l, 0, PanelKind.FileTiles);
    return l;
}

// Workspace, "mission control" (mockup G): the file tiles, and beside them the focused file's cycle radar and tempo,
// loudness history, engine health and the log of every file.
fn preset_mission() -> Layout {
    var l = new_layout("mission", "Mission control", Level.Workspace);
    add_split(l, 0, SplitAxis.Row);
    add_leaf(l, 1, PanelKind.FileTiles, weight(3));
    add_split(l, 1, SplitAxis.Column, weight(2));
    add_split(l, 2, SplitAxis.Row, cells(10));
    add_leaf(l, 3, PanelKind.CycleRadar, weight(3));
    add_leaf(l, 3, PanelKind.Tempo, weight(2));
    add_leaf(l, 2, PanelKind.LoudnessHistory, cells(7));
    add_leaf(l, 2, PanelKind.EngineHealth, cells(6));
    add_leaf(l, 2, PanelKind.Log, weight(1), "all");
    return l;
}

fn preset_workspace_plain() -> Layout {
    var l = new_layout("plain", "Plain", Level.Workspace);
    add_split(l, 0, SplitAxis.Column);
    add_leaf(l, 1, PanelKind.FileTiles, weight(3));
    add_leaf(l, 1, PanelKind.Log, weight(1), "all");
    return l;
}

// File, "stage" (mockup F), the File level's first layout: the tempo and the beat across the top; the code, the largest
// thing on screen, with the spectrogram beside it; the waveform, spectrum and stereo field below where there is room.
// The log is the status line at the bottom of the screen. The code comes first (`solve_view`): on a 120x30 terminal
// this is the top strip, the code and one column of visuals.
fn preset_stage() -> Layout {
    var l = new_layout("stage", "Stage", Level.File);
    add_split(l, 0, SplitAxis.Column);
    add_split(l, 1, SplitAxis.Row, cells(4));
    add_leaf(l, 2, PanelKind.Tempo, weight(2));
    add_leaf(l, 2, PanelKind.BeatBar, weight(3));
    add_split(l, 1, SplitAxis.Row, weight(3));
    add_leaf(l, 2, PanelKind.Editor, weight(3));
    add_split(l, 2, SplitAxis.Column, weight(2));
    add_leaf(l, 3, PanelKind.Spectrogram, weight(3));
    add_leaf(l, 3, PanelKind.LevelMeters, cells(4));
    add_split(l, 1, SplitAxis.Row, cells(10));
    add_leaf(l, 2, PanelKind.Waveform, weight(3));
    add_leaf(l, 2, PanelKind.Spectrum, weight(2));
    add_leaf(l, 2, PanelKind.StereoField, weight(1));
    return l;
}

// Stage on a small terminal (sessions.goose): the top strip, a thin level strip, then the code.
fn preset_stage_narrow() -> Layout {
    var l = new_layout("stage", "Stage", Level.File);
    add_split(l, 0, SplitAxis.Column);
    add_split(l, 1, SplitAxis.Row, cells(4));
    add_leaf(l, 2, PanelKind.Tempo, weight(2));
    add_leaf(l, 2, PanelKind.BeatBar, weight(3));
    add_leaf(l, 1, PanelKind.LevelMeters, cells(4));
    add_leaf(l, 1, PanelKind.Editor, weight(1));
    return l;
}

// File, "deck" (mockup E): tempo, beat and levels across the top; the code over a piano roll; the pattern strips,
// the spectrum and the log beside them.
fn preset_deck() -> Layout {
    var l = new_layout("deck", "Deck", Level.File);
    add_split(l, 0, SplitAxis.Column);
    add_split(l, 1, SplitAxis.Row, cells(4));
    add_leaf(l, 2, PanelKind.Tempo, weight(3));
    add_leaf(l, 2, PanelKind.BeatBar, weight(2));
    add_leaf(l, 2, PanelKind.LevelMeters, weight(3));
    add_split(l, 1, SplitAxis.Row, weight(1));
    add_split(l, 2, SplitAxis.Column, weight(3));
    add_leaf(l, 3, PanelKind.Editor, weight(2));
    add_leaf(l, 3, PanelKind.PianoRoll, weight(1));
    add_split(l, 2, SplitAxis.Column, weight(2));
    add_leaf(l, 3, PanelKind.PatternStrips, weight(2));
    add_leaf(l, 3, PanelKind.Spectrum, weight(2));
    add_leaf(l, 3, PanelKind.Log, weight(3));
    return l;
}

fn preset_file_plain() -> Layout {
    var l = new_layout("plain", "Plain", Level.File);
    add_split(l, 0, SplitAxis.Column);
    add_leaf(l, 1, PanelKind.Editor, weight(2));
    add_leaf(l, 1, PanelKind.Log, weight(1));
    return l;
}

// Pattern, "automatic": built from the panels that apply to the focused pattern; see `automatic_layout`.
// Pattern, "focus" (mockup H), the Pattern level's first layout: the tempo and beat across the top; the pattern's code
// and its structure; one large picture of what it plays (the piano roll for notes, the step grid for hits); at most
// three small panels beside it. Built for the focused pattern like the automatic layout (`automatic_layout`).
fn preset_focus() -> Layout {
    var l = new_layout("focus", "Focus", Level.Pattern);
    l.automatic = true;
    return l;
}

fn preset_automatic() -> Layout {
    var l = new_layout("automatic", "Automatic", Level.Pattern);
    l.automatic = true;
    return l;
}

fn preset_pattern_plain() -> Layout {
    var l = new_layout("plain", "Plain", Level.Pattern);
    add_split(l, 0, SplitAxis.Column);
    add_leaf(l, 1, PanelKind.Editor, weight(3));
    add_leaf(l, 1, PanelKind.Log, weight(1));
    return l;
}

// The layouts of a level, in the order the layout key cycles them.
fn level_layout_count(level: Level) -> i64 { return match level { Workspace => 2, File => 3, Pattern => 3 }; }

fn level_layout(level: Level, index: i64) -> Layout {
    let i = clamp(index, 0, level_layout_count(level) - 1);
    return match level {
        Workspace => if i == 0 { preset_mission() } else { preset_workspace_plain() },
        File => if i == 0 { preset_stage() } else if i == 1 { preset_deck() } else { preset_file_plain() },
        Pattern => if i == 0 { preset_focus() } else if i == 1 { preset_automatic() } else { preset_pattern_plain() },
    };
}

fn plain_layout(level: Level) -> Layout {
    return match level {
        Workspace => preset_workspace_plain(), File => preset_file_plain(), Pattern => preset_pattern_plain(),
    };
}

// The automatic Pattern layout: the applicable panels (`shown`, a mask of `panel_bit`s, with pins added and hidden
// panels taken out by the caller) in priority order. Tempo and beat go across the top; the code, then the main
// panels (structure, piano roll, step grid) on the left; one parameter curve per varying parameter, then the other
// side panels, on the right. `code_lines` is the pattern's length, so its code panel is no taller than it needs.
fn automatic_layout(shown: u64, varying: const bool[:], code_lines: i64, focus: bool = false) -> Layout {
    var l = if focus { preset_focus() } else { new_layout("automatic", "Automatic", Level.Pattern) };
    l.automatic = true;
    fn has(kind: PanelKind) -> bool { return (shown & panel_bit(kind)) != 0; }
    // Panels of a column, highest priority first.
    fn ordered(column: AutoColumn, out: PanelKind[..MAX_NODES]&) {
        out.clear();
        for p in PANELS {
            if p.column != column || !has(p.kind) || p.kind == PanelKind.Editor { continue; }
            var at = out.len;
            for k in out.len { if panel_info(out[k]).priority < p.priority { at = k; break; } }
            insert_at(out, at, p.kind);
        }
    }
    add_split(l, 0, SplitAxis.Column);
    if has(PanelKind.Tempo) || has(PanelKind.BeatBar) {
        add_split(l, 1, SplitAxis.Row, cells(4));
        if has(PanelKind.Tempo) { add_leaf(l, 2, PanelKind.Tempo, weight(1)); }
        if has(PanelKind.BeatBar) { add_leaf(l, 2, PanelKind.BeatBar, weight(3)); }
    }
    var main: PanelKind[..MAX_NODES] = [];
    var side: PanelKind[..MAX_NODES] = [];
    ordered(AutoColumn.Main, main);
    ordered(AutoColumn.Side, side);
    // Pinned panels with no column of their own go to the side.
    for p in PANELS {
        if p.column == AutoColumn.None && has(p.kind) && side.len < MAX_NODES { side.push(p.kind); }
    }
    if focus {
        // The structure strip and one large picture under the code; three small panels at most, no log.
        var large = PanelKind.Editor;
        for kind in main { if kind == PanelKind.PianoRoll || kind == PanelKind.StepGrid { large = kind; break; } }
        var kept: PanelKind[..MAX_NODES] = [];
        for kind in main {
            if kind == PanelKind.StructureStrip || kind == large { kept.push(kind); }
            else if large == PanelKind.Editor && kept.len == 0 { kept.push(kind); }
        }
        main = kept;
        // In the order of mockup H: the one varying parameter, the spectrum, the level, the events, then the rest.
        var small: PanelKind[..MAX_NODES] = [];
        var curves = 0;
        for p in PARAM_COUNT { if p < varying.len && varying[p] { curves += 1; } }
        for kind in [PanelKind.ParameterCurve, PanelKind.Spectrum, PanelKind.LevelMeters, PanelKind.EventsTable] {
            if small.len >= 3 { break; }
            var listed = false;
            for k in side { if k == kind { listed = true; } }
            if listed && (kind != PanelKind.ParameterCurve || curves > 0) { small.push(kind); }
        }
        for kind in side {
            if small.len >= 3 { break; }
            var taken = kind == PanelKind.Log || kind == PanelKind.ParameterCurve;
            for k in small { if k == kind { taken = true; } }
            if !taken { small.push(kind); }
        }
        side = small;
    }
    add_split(l, 1, SplitAxis.Row, weight(1));
    add_split(l, 2, SplitAxis.Column, weight(3));
    var weighted = false;
    for kind in main { if kind == PanelKind.PianoRoll || kind == PanelKind.StepGrid { weighted = true; } }
    if has(PanelKind.Editor) {
        add_leaf(l, 3, PanelKind.Editor, if weighted { cells(clamp(code_lines + 2, 3, 14) as i32) } else { weight(2) });
    }
    for kind in main {
        add_leaf(l, 3, kind, if kind == PanelKind.StructureStrip { cells(4) } else { weight(2) });
    }
    if side.len > 0 {
        add_split(l, 2, SplitAxis.Column, weight(2));
        for kind in side {
            if kind == PanelKind.ParameterCurve {
                var curves = 0;
                for p in PARAM_COUNT {
                    if focus && curves >= 1 { break; }
                    if p < varying.len && varying[p] { add_leaf(l, 3, kind, cells(6), param_name(param_at(p))); curves += 1; }
                }
            } else {
                add_leaf(l, 3, kind, if kind == PanelKind.LevelMeters { cells(4) } else { weight(1) });
            }
        }
    }
    // An empty side column (only curves, none varying) is removed so the tree stays well formed.
    var i = 0;
    while i < l.nodes.len {
        if !is_leaf(l.nodes[i]) && child_count(l, i) == 0 && i > 0 { layout_remove(l, i); i = 0; continue; }
        i += 1;
    }
    return l;
}
