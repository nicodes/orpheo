namespace orpheo;

// The panels Orpheo ships. Each declares, as data, the levels it works at, the telemetry it needs, the traits a pattern
// must have for it at the Pattern level, its smallest useful size and its priority. A panel's text identifier is what
// a user writes in a layout, so it never changes once released. Users arrange these panels; a new kind of panel is
// Goose code added here and in src/panels/.

// The three zoom levels: every file, one file, one pattern of a file.
enum Level { Workspace, File, Pattern }

fn level_name(level: Level) -> const u8[:] {
    return match level { Workspace => "workspace", File => "file", Pattern => "pattern" };
}

enum PanelKind {
    Editor, Log, FileTiles, PatternStrips, Tempo, BeatBar, Spectrum, MirroredSpectrum, Spectrogram, Scope, Waveform,
    StereoField, LevelMeters, LoudnessHistory, PianoRoll, StepGrid, StructureStrip, ParameterCurve, EventsTable,
    CycleRadar, EngineHealth,
}

// Levels as a mask.
let AT_WORKSPACE = 1;
let AT_FILE = 2;
let AT_PATTERN = 4;

fn level_bit(level: Level) -> i64 { return match level { Workspace => AT_WORKSPACE, File => AT_FILE, Pattern => AT_PATTERN }; }

// Pattern traits a panel needs at the Pattern level, as a mask.
let NEEDS_EVENTS = 1;
let NEEDS_PITCH = 2;
let NEEDS_NAMED = 4;
let NEEDS_VARYING = 8;

// Where the automatic Pattern layout puts a panel.
enum AutoColumn { Main, Side, Top, None }

struct PanelInfo {
    kind:   PanelKind,
    id:     const u8[:],
    title:  const u8[:],
    levels: i64,
    needs:  TelemetryCaps = TelemetryCaps { .. },
    traits: i64           = 0,
    min_w:  i32           = 12,
    min_h:  i32           = 3,
    // Higher stays longer when space runs out, and comes first in the automatic layout.
    priority: i32        = 50,
    chart:    bool       = false,
    column:   AutoColumn = AutoColumn.None,
    // Drawn under a label line naming it (when panels have no borders); the code and the top strip have none.
    labelled: bool = true,
}

let PANELS = [
    PanelInfo { kind: PanelKind.Editor, id: "editor", title: "Code", levels: AT_FILE | AT_PATTERN, min_w: 20,
                min_h: 3, priority: 100, column: AutoColumn.Main, labelled: false },
    PanelInfo { kind: PanelKind.Log, id: "log", title: "Log", levels: AT_WORKSPACE | AT_FILE | AT_PATTERN, min_w: 20,
                min_h: 3, priority: 60 },
    PanelInfo { kind: PanelKind.FileTiles, id: "file-tiles", title: "Files", levels: AT_WORKSPACE, min_w: 24, min_h: 5,
                priority: 100 },
    PanelInfo { kind: PanelKind.PatternStrips, id: "pattern-strips", title: "Patterns", levels: AT_FILE, min_w: 24,
                min_h: 3, priority: 80 },
    PanelInfo { kind: PanelKind.Tempo, id: "tempo", title: "Tempo", levels: AT_WORKSPACE | AT_FILE | AT_PATTERN,
                needs: TelemetryCaps { clock: true, .. }, min_w: 16, min_h: 3, priority: 70, column: AutoColumn.Top,
                labelled: false },
    PanelInfo { kind: PanelKind.BeatBar, id: "beat-bar", title: "Beat", levels: AT_FILE | AT_PATTERN,
                needs: TelemetryCaps { clock: true, .. }, min_w: 12, min_h: 3, priority: 40, column: AutoColumn.Top,
                labelled: false },
    PanelInfo { kind: PanelKind.Spectrum, id: "spectrum", title: "Spectrum", levels: AT_FILE | AT_PATTERN,
                needs: TelemetryCaps { spectrum: true, .. }, traits: NEEDS_EVENTS, min_w: 16, min_h: 5, priority: 55,
                chart: true, column: AutoColumn.Side },
    PanelInfo { kind: PanelKind.MirroredSpectrum, id: "mirrored-spectrum", title: "Spectrum", levels: AT_FILE,
                needs: TelemetryCaps { spectrum: true, .. }, min_w: 16, min_h: 5, priority: 45, chart: true },
    PanelInfo { kind: PanelKind.Spectrogram, id: "spectrogram", title: "Spectrogram", levels: AT_FILE,
                needs: TelemetryCaps { spectrum: true, .. }, min_w: 16, min_h: 6, priority: 50, chart: true },
    PanelInfo { kind: PanelKind.Scope, id: "scope", title: "Scope", levels: AT_FILE | AT_PATTERN,
                needs: TelemetryCaps { waveform: true, .. }, traits: NEEDS_EVENTS, min_w: 16, min_h: 4, priority: 45,
                chart: true, column: AutoColumn.Side },
    PanelInfo { kind: PanelKind.Waveform, id: "waveform", title: "Waveform", levels: AT_FILE,
                needs: TelemetryCaps { waveform: true, .. }, min_w: 16, min_h: 4, priority: 45, chart: true },
    PanelInfo { kind: PanelKind.StereoField, id: "stereo-field", title: "Stereo", levels: AT_FILE,
                needs: TelemetryCaps { waveform: true, stereo: true, .. }, min_w: 12, min_h: 5, priority: 30,
                chart: true },
    PanelInfo { kind: PanelKind.LevelMeters, id: "level-meters", title: "Level",
                levels: AT_WORKSPACE | AT_FILE | AT_PATTERN, needs: TelemetryCaps { levels: true, .. },
                traits: NEEDS_EVENTS, min_w: 12, min_h: 3, priority: 50, chart: true, column: AutoColumn.Side },
    PanelInfo { kind: PanelKind.LoudnessHistory, id: "loudness-history", title: "Loudness",
                levels: AT_WORKSPACE | AT_FILE | AT_PATTERN, needs: TelemetryCaps { levels: true, .. },
                traits: NEEDS_EVENTS, min_w: 16, min_h: 4, priority: 40, chart: true, column: AutoColumn.Side },
    PanelInfo { kind: PanelKind.PianoRoll, id: "piano-roll", title: "Piano roll", levels: AT_FILE | AT_PATTERN,
                needs: TelemetryCaps { events: true, pitch: true, .. }, traits: NEEDS_PITCH, min_w: 20, min_h: 5,
                priority: 75, chart: true, column: AutoColumn.Main },
    PanelInfo { kind: PanelKind.StepGrid, id: "step-grid", title: "Steps", levels: AT_FILE | AT_PATTERN,
                needs: TelemetryCaps { events: true, sounds: true, .. }, traits: NEEDS_NAMED, min_w: 20, min_h: 4,
                priority: 75, chart: true, column: AutoColumn.Main },
    PanelInfo { kind: PanelKind.StructureStrip, id: "structure-strip", title: "Structure", levels: AT_PATTERN,
                needs: TelemetryCaps { events: true, .. }, traits: NEEDS_EVENTS, min_w: 20, min_h: 3, priority: 85,
                column: AutoColumn.Main },
    PanelInfo { kind: PanelKind.ParameterCurve, id: "parameter-curve", title: "Parameter", levels: AT_FILE | AT_PATTERN,
                needs: TelemetryCaps { events: true, params: true, .. }, traits: NEEDS_VARYING, min_w: 20, min_h: 4,
                priority: 65, chart: true, column: AutoColumn.Side },
    PanelInfo { kind: PanelKind.EventsTable, id: "events-table", title: "Events", levels: AT_FILE | AT_PATTERN,
                needs: TelemetryCaps { events: true, .. }, traits: NEEDS_EVENTS, min_w: 24, min_h: 4, priority: 58,
                column: AutoColumn.Side },
    PanelInfo { kind: PanelKind.CycleRadar, id: "cycle-radar", title: "Cycle", levels: AT_WORKSPACE | AT_FILE,
                needs: TelemetryCaps { clock: true, events: true, .. }, min_w: 16, min_h: 7, priority: 45, chart: true },
    PanelInfo { kind: PanelKind.EngineHealth, id: "engine-health", title: "Engine", levels: AT_WORKSPACE | AT_FILE,
                needs: TelemetryCaps { health: true, .. }, min_w: 20, min_h: 4, priority: 35 },
];

fn panel_info(kind: PanelKind) -> PanelInfo {
    for p in PANELS { if p.kind == kind { return p; } }
    return PANELS[0];
}

// The panel a text identifier names, as a layout file writes it.
fn panel_from_id(id: const u8[:]) -> PanelKind, bool {
    for p in PANELS { if p.id == id { return p.kind, true; } }
    return PanelKind.Editor, false;
}

fn panel_bit(kind: PanelKind) -> u64 {
    var i = 0;
    for p in PANELS {
        if p.kind == kind { return (1 as u64) << i; }
        i += 1;
    }
    return 0;
}

// True when every part of telemetry `need` names is in `have`.
fn caps_cover(have: TelemetryCaps, need: TelemetryCaps) -> bool {
    return (!need.clock || have.clock) && (!need.levels || have.levels) && (!need.stereo || have.stereo)
        && (!need.spectrum || have.spectrum) && (!need.waveform || have.waveform) && (!need.ranges || have.ranges)
        && (!need.events || have.events) && (!need.pitch || have.pitch) && (!need.sounds || have.sounds)
        && (!need.params || have.params) && (!need.health || have.health)
        && (!need.pattern_audio || have.pattern_audio);
}

// Whether a panel applies: at `level`, for an engine with `caps`, and at the Pattern level for a pattern with
// `traits`. Outside the Pattern level traits are ignored.
fn panel_applies(kind: PanelKind, level: Level, caps: TelemetryCaps, traits: TraitSet) -> bool {
    let info = panel_info(kind);
    if (info.levels & level_bit(level)) == 0 { return false; }
    if !caps_cover(caps, info.needs) { return false; }
    if level != Level.Pattern { return true; }
    let t = info.traits;
    if (t & NEEDS_EVENTS) != 0 && !traits.events { return false; }
    if (t & NEEDS_PITCH) != 0 && !traits.pitched { return false; }
    if (t & NEEDS_NAMED) != 0 && !traits.named { return false; }
    if (t & NEEDS_VARYING) != 0 && !any_varying(traits) { return false; }
    return true;
}

// Every panel that applies, as a mask of `panel_bit`s.
fn applicable_panels(level: Level, caps: TelemetryCaps, traits: TraitSet) -> u64 {
    var mask: u64 = 0;
    for p in PANELS { if panel_applies(p.kind, level, caps, traits) { mask |= panel_bit(p.kind); } }
    return mask;
}
