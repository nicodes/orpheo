namespace orpheo;

import loon;
import std;

// The whole state of the interface, headless: no terminal, no clock, no operating-system handle. `update` changes it
// and asks for work through `effects`; `settle` (host.goose) does that work and feeds the results back.
//
// A workspace holds files. Each opened file is a session with its own text in its own code editor, its own engine
// instance and its own state (status, patterns, telemetry, errors); several can play at once, and a file never opened
// costs nothing. The editors are a fixed pool the application owns (buffer.goose); a session that had to give its
// editor up keeps its text in `docs`, a byte arena, since a growable text cannot be an element of the sessions array.

// A question or prompt that takes the keyboard until it is answered.
enum Dialog { None, Unsaved, NewFile, Tempo, Find, Picker, SaveLayout, Help }

// What to do once the unsaved changes are saved or discarded.
enum After { Nothing, Quit }

// Work the reducer asks for. `Engine` text (what to evaluate) is `effect_text[at..at + len]`.
enum Effect {
    Rescan,
    // Opens the file named `target` as a new session.
    Load,
    Save { session: i64 },
    Create,
    // Reads the configuration files again; `forced` reads them even when they have not changed.
    ReadConfig { forced: bool },
    // Writes Orpheo's own layouts file (`layouts_path`) with the text at `effect_text[at..at + len]`.
    WriteLayouts { at: i64, len: i64 },
    // Opens a configuration file (`part` as in `Msg.ConfigFile`: 0 the user's, 2 the workspace's) as a session with
    // no engine.
    OpenConfig { part: i32 },
    Engine { session: i64, request: EngineRequest, at: i64, len: i64 },
    Quit,
    // Reads the start of the file named `preview_for`, for the launcher's preview.
    Preview,
}

// What comes back into the reducer. The text beside it is the event's payload: pasted text, file contents, the
// newline-separated file list, an error reason or an engine's message text.
enum Msg {
    Terminal { event: loon_terminal::Event },
    Engine { session: i64, message: EngineEvent },
    // A new telemetry frame was written into `sessions[session].frame`.
    Frame { session: i64 },
    Listed { ok: bool },
    Loaded { ok: bool },
    Saved { session: i64, ok: bool },
    Created { ok: bool },
    // A configuration file's text, in order: the user's (part 0), Orpheo's own layouts file next to it (1), then the
    // workspace's (2), which also carries the hash of all three texts.
    ConfigFile { part: i32, found: bool, hash: u64 },
    // Orpheo's layouts file was written, or why it was not.
    LayoutsWritten { ok: bool },
    // A configuration file to edit: its text when `found`, else a starting text; when not `ok`, why it cannot be.
    ConfigOpened { part: i32, ok: bool, found: bool },
    // The start of the file `preview_for` names (`Effect.Preview`).
    Previewed { ok: bool },
}

struct FileEntry { name: Line = [] }

// One log line, of one session (-1 for Orpheo's own), with its text at `log_text[at..at + len]`.
struct LogEntry {
    session: i64      = -1,
    level:   LogLevel = LogLevel.Info,
    at:      i64      = 0,
    len:     i64      = 0,
    // When it was added (`Model.now`).
    when: i64 = 0,
    // A mode's instruction (the layout mode's keys): off the bottom line once the mode ends.
    instruction: bool = false,
}

let MAX_LOG = 1000;
let MAX_LOG_LINE = 4096;

// A pattern of a session's document, with an identity that survives edits (`id`), a display name and its state.
struct Pattern {
    id:      i32         = 0,
    span:    PatternSpan = PatternSpan { .. },
    display: u8[..28]    = [],
    soloed:  bool        = false,
    // The label line when the document was last evaluated: what the engine's telemetry names the pattern by.
    eval_line: i64    = 0,
    traits:    Traits = Traits { .. },
}

let MAX_OVERRIDES = 32;

// A panel forced into or out of the automatic layout of one pattern. Keyed by the pattern's name, or for `$:` by its
// label line (`override_key`), so a workspace state file can hold it across runs: file name, pattern key, panel
// identifier, pinned or hidden.
struct PanelOverride {
    pattern_key: u64       = 0,
    panel:       PanelKind = PanelKind.Editor,
    pinned:      bool      = false,
}

let HISTORY_COLUMNS = 96;
let LOUDNESS_POINTS = 120;

// A mistake in a configuration file a session edits: its line (1-based) when last read, and what is wrong.
struct Problem { line: i64 = 0, text: Line = [] }

let MAX_PROBLEMS = 12;

struct Session {
    name: Line = [],
    // The configuration file this session edits (0 the user's config.toml, 2 the workspace's orpheo.toml), or -1 for
    // a pattern file. Such a session is a text file that is not a pattern: it has no engine, nothing in it is ever
    // sent to one, saving it applies it, and its mistakes are `problems`.
    part:     i32                     = -1,
    problems: Problem[..MAX_PROBLEMS] = [],
    caps:     EngineCaps              = EngineCaps { .. },
    status:   EngineStatus            = EngineStatus.Stopped,
    version:  Line                    = [],
    tempo:    f64                     = 0.0,
    dirty:    bool                    = false,
    // The text as last loaded or saved, by length and hash: enough to tell whether it changed.
    saved_hash: u64 = 0,
    saved_len:  i64 = 0,
    // The editor slot of `Model.editors` holding the text, or -1 while it is parked in `docs` with its caret; and when
    // the session last took the editor, to pick the one that gives its editor up.
    editor:   i64                     = -1,
    used:     i64                     = 0,
    doc_at:   i64                     = 0,
    doc_len:  i64                     = 0,
    caret:    loon::CodePosition      = loon::CodePosition { .. },
    patterns: Pattern[..MAX_PATTERNS] = [],
    // How many patterns the document has, which may exceed what is kept.
    pattern_total: i64 = 0,
    next_id:       i32 = 1,
    // The focused pattern, by id; 0 for none.
    focus_pattern: i32                            = 0,
    overrides:     PanelOverride[..MAX_OVERRIDES] = [],
    // The line (1-based) of the last evaluation error and its message; 0 for none.
    error_line: i64  = 0,
    error_text: Line = [],
    // Telemetry: the latest frame, and histories kept from frame to frame for the charts.
    frame:  TelemetryFrame = TelemetryFrame { .. },
    frames: i64            = 0,
    // The spectrum smoothed, with peak hold, and its recent history as a heat-map ring kept in `history`.
    bars:           charts::BarLevel[MAX_BANDS]      = [charts::BarLevel { .. }; MAX_BANDS],
    history:        f32[MAX_BANDS * HISTORY_COLUMNS] = [0.0; MAX_BANDS * HISTORY_COLUMNS],
    history_ring:   charts::HeatRing                 = charts::HeatRing { MAX_BANDS, HISTORY_COLUMNS, 0, 0 },
    last_frame_ns:  i64                              = 0,
    loudness:       f32[LOUDNESS_POINTS]             = [0.0; LOUDNESS_POINTS],
    loudness_next:  i64                              = 0,
    loudness_count: i64                              = 0,
    // The focused pattern's own sound, from the engine's tap for it (`TelemetryFrame.taps`): which pattern it follows
    // (by id), whether the latest frame had its tap, and its smoothed spectrum and loudness history. Started over when
    // the focus moves to another pattern.
    tap_pattern:        i32                         = 0,
    tap_found:          bool                        = false,
    tap:                PatternTap                  = PatternTap { .. },
    tap_bars:           charts::BarLevel[MAX_BANDS] = [charts::BarLevel { .. }; MAX_BANDS],
    tap_loudness:       f32[LOUDNESS_POINTS]        = [0.0; LOUDNESS_POINTS],
    tap_loudness_next:  i64                         = 0,
    tap_loudness_count: i64                         = 0,
    // The cycle the traits are judged at: the clock while playing, frozen while not.
    trait_clock: f64 = 0.0,
}

root struct Model {
    // The code editors, one per open file while they last (buffer.goose); the application owns them.
    editors:   CodeBuffer&[..MAX_EDITORS] = [],
    use_count: i64                        = 0,
    prompt:    Field&,
    workspace: u8[>..]         = [],
    files:     FileEntry[>..<] = [],
    // The file tile selected at the Workspace level.
    selected: i64           = 0,
    sessions: Session[>..<] = [],
    // The session in the editor, or -1.
    current: i64      = -1,
    docs:    u8[>..<] = [],
    // The file a Load or Create effect works on.
    target: Line  = [],
    level:  Level = Level.Workspace,
    // The focused panel; keys that only mean something in one panel go to it.
    focus: PanelKind = PanelKind.FileTiles,
    // The active layout of each level, by index into `level_layout`.
    layouts:       i64[3]         = [0, 0, 0],
    dialog:        Dialog         = Dialog.None,
    after:         After          = After.Nothing,
    saves_pending: i64            = 0,
    log:           LogEntry[>..<] = [],
    log_text:      u8[>..<]       = [],
    // How many lines the log is scrolled back from its newest line.
    log_scroll: i64 = 0,
    // The engine new sessions get.
    default_caps: EngineCaps         = EngineCaps { .. },
    theme:        Theme              = Theme { .. },
    effects:      Effect[>..<]       = [],
    effect_text:  u8[>..<]           = [],
    size:         loon::TerminalSize = loon::TerminalSize { 80, 24 },
    quit:         bool               = false,
    // The caller's clock as last given (`set_clock`, `tick`), for the editor's timed decorations and double clicks.
    now: i64 = 0,
    // The editor copied text that the application may put on the terminal's clipboard (`code_clipboard`).
    copied: bool = false,
    // The configuration in use (config.goose), the one being read, the user's file (empty for none), and the hash of
    // the texts last read, to tell when they change.
    config:      Config  = Config { .. },
    config_next: Config  = Config { .. },
    config_path: u8[>..] = [],
    // The user's home folder, to write paths under it as ~ (`display_path`); empty when unknown.
    home: u8[>..] = [],
    // The page of the layout mode's key hint line shown (? or F1 there), and what the line was for when it was chosen: a
    // different level, mode or focus starts at the first page again.
    hint_page:    i64 = 0,
    hint_context: i64 = 0,
    // The help list (F1): the selected entry among those its filter (the prompt) matches.
    help_selected: i64 = 0,
    // The workspace was listed at least once; and whether its first listing opens a lone pattern file (the app's
    // first start does; the reducer's checks start at the Workspace level).
    listed_once: bool = false,
    open_lone:   bool = false,
    // The launcher's preview: the file it is of, and its first lines.
    preview_for: Line     = [],
    preview:     u8[>..<] = [],
    // Which keys the terminal delivers (app/session.goose sets it from Loon's probe): hints name keys that arrive.
    keys: KeyDelivery = KeyDelivery { .. },
    // The mouse (pointer.goose): the zones the last paint registered, and the pointer between reports.
    zones:   pointer::Zones   = pointer::Zones { .. },
    pointer: pointer::Pointer = pointer::Pointer { .. },
    // The layout menu (the layout chip on the top line), and its row under the pointer.
    layout_menu: bool = false,
    // Controls draw ASCII forms of their glyphs (see `shown_text`).
    plain_glyphs: bool = false,
    // A panel zoomed to the whole view (a double click on it), or the editor for none.
    zoomed: PanelKind = PanelKind.Editor,
    // Rows the events table is scrolled from where it follows the playhead (the wheel over it).
    events_scroll: i64 = 0,
    // The notes of the last reading of config.toml and orpheo.toml, for the sessions that edit them.
    config_notes_user:  u8[>..] = [],
    config_notes_local: u8[>..] = [],
    config_hash:        u64     = 0,
    config_loaded:      bool    = false,
    // The layouts in Orpheo's own layouts file, which the layout mode rewrites when it saves.
    owned: Layout[..MAX_USER_LAYOUTS] = [],
    // The start layouts chosen in layout mode (t), by level slot, kept in Orpheo's own layouts file; empty for none.
    owned_start: u8[..24][3] = [[], [], []],
    // The last write of that file was for a start layout.
    start_written: bool = false,
    // The layout mode (arrange.goose): the working layout, the selected cell (a node of the layout shown), the cell
    // marked to move, undo, whether anything changed, a border being dragged, and the panel picker.
    arranging:          bool                    = false,
    arrange:            Layout                  = Layout { .. },
    arrange_cell:       i64                     = 0,
    arrange_mark:       i64                     = -1,
    arrange_undo:       ArrangeStep[..MAX_UNDO] = [],
    arrange_changed:    bool                    = false,
    arrange_drag:       i64                     = -1,
    arrange_drag_child: i64                     = -1,
    arrange_drag_row:   bool                    = true,
    pick_for:           PickFor                 = PickFor.Cell,
    pick_selected:      i64                     = 0,
    // A level's layout as changed in the layout mode and not saved, in use until F3.
    edited:    Layout[3] = [Layout { .. }, Layout { .. }, Layout { .. }],
    edited_on: bool[3]   = [false, false, false],
}

fn log_line(model: const Model&, entry: LogEntry) -> const u8[:] { return model.log_text[entry.at..entry.at + entry.len]; }

// Logs text for a session (-1 for Orpheo itself). Several lines become several entries.
fn log_add(model: Model&, level: LogLevel, text: const u8[:], session: i64 = -1) {
    each_split(text, '\n') {
        if model.log.len >= MAX_LOG {
            remove_at(model.log, 0);
            // The oldest text is dead; move the rest down once it is the larger part.
            let dead = model.log[0].at;
            if dead > 65536 && dead * 2 > model.log_text.len {
                let live = model.log_text.len - dead;
                model.log_text[..live].move_from(model.log_text[dead..]);
                model.log_text.resize(live);
                for &e in model.log { e.at -= dead; }
            }
        }
        var end = min(it.len, MAX_LOG_LINE);
        if end < it.len { while end > 0 && (it[end] & 0xc0) == 0x80 { end -= 1; } }
        let at = model.log_text.len;
        model.log_text.append(it[..end]);
        model.log.push(LogEntry { session, level, at, end, model.now });
        if model.log_scroll > 0 { model.log_scroll = min(model.log_scroll + 1, model.log.len - 1); }
    };
}

fn file_index(model: const Model&, name: const u8[:]) -> i64 {
    for i in model.files.len { if model.files[i].name == name { return i; } }
    return -1;
}

fn session_index(model: const Model&, name: const u8[:]) -> i64 {
    for i in model.sessions.len { if model.sessions[i].part < 0 && model.sessions[i].name == name { return i; } }
    return -1;
}

// A path as the log writes it: the home folder as ~, and (with `elide`, after the configuration's first reading has
// given it whole) a path still longer than 40 bytes as its last two parts after "…/".
fn display_path(model: const Model&, path: const u8[:], elide: bool = true) -> u8[>..] {
    var out: u8[>..] = [];
    let h = model.home.len;
    if h > 0 && path.len > h && path[..h] == model.home[..] && (path[h] == '/' || path[h] == '\\') {
        out.push('~');
        out.append(path[h..]);
    } else {
        out.append(path);
    }
    if !elide || out.len <= 40 { return out; }
    var seps = 0;
    var at = out.len;
    while at > 0 {
        if out[at - 1] == '/' || out[at - 1] == '\\' {
            seps += 1;
            if seps == 2 { break; }
        }
        at -= 1;
    }
    if at <= 1 { return out; }
    var tail: u8[>..] = [];
    tail.append(out[at - 1..]);
    out.clear();
    out.append("…");
    out.append(tail[..]);
    return out;
}

fn has_open_file(model: const Model&) -> bool { return model.current >= 0; }

// True when the current session edits a configuration file rather than patterns.
fn editing_config(model: const Model&) -> bool { return model.current >= 0 && model.sessions[model.current].part >= 0; }

fn open_name(model: const Model&) -> const u8[:] {
    return if model.current >= 0 { model.sessions[model.current].name[..] } else { "" };
}

fn text_hash(text: const u8[:]) -> u64 { return hash(text); }

fn refresh_dirty(model: Model&) {
    if model.current < 0 { return; }
    var text: u8[>..] = [];
    session_text(model, model.current, text);
    let s = model.sessions[model.current];
    model.sessions[model.current].dirty = text.len != s.saved_len || text_hash(text[..]) != s.saved_hash;
}

fn any_dirty(model: const Model&) -> i64 {
    var count = 0;
    for s in model.sessions { if s.dirty { count += 1; } }
    return count;
}

// Parks session `session`'s text in `docs`, replacing what it had there.
fn detail_doc_store(model: Model&, session: i64, text: const u8[:]) {
    let old_at = model.sessions[session].doc_at;
    let old_len = model.sessions[session].doc_len;
    if old_len > 0 {
        let tail = model.docs.len - old_at - old_len;
        model.docs[old_at..old_at + tail].move_from(model.docs[old_at + old_len..]);
        model.docs.resize(model.docs.len - old_len);
        for &s in model.sessions { if s.doc_at > old_at { s.doc_at -= old_len; } }
    }
    model.sessions[session].doc_at = model.docs.len;
    model.sessions[session].doc_len = text.len;
    model.docs.append(text);
}

// Makes session `session` the current one, with an editor of its own.
fn switch_session(model: Model&, session: i64) {
    model.current = session;
    if session >= 0 { attach_editor(model, session); }
}

// Gives the model the caller's clock (nanoseconds), before an update that may start a timed decoration.
fn set_clock(model: Model&, now_ns: i64) { model.now = now_ns; }

fn engine_effect(model: Model&, session: i64, request: EngineRequest, text: const u8[:] = "") {
    // A session that is no pattern file has no engine.
    if session >= 0 && session < model.sessions.len && model.sessions[session].part >= 0 { return; }
    let at = model.effect_text.len;
    model.effect_text.append(text);
    model.effects.push(Effect.Engine { session, request, at, text.len });
}

// The index of the pattern with id `id` in a session, or -1.
fn pattern_index(session: const Session&, id: i32) -> i64 {
    for i in session.patterns.len { if session.patterns[i].id == id { return i; } }
    return -1;
}

// The focused pattern of the current session, or -1.
fn focused_pattern(model: const Model&) -> i64 {
    if model.current < 0 { return -1; }
    let s = model.sessions[model.current];
    return pattern_index(s, s.focus_pattern);
}

// The engine capabilities that decide which panels apply: the current session's, or the default engine's.
fn view_caps(model: const Model&) -> EngineCaps {
    if model.level == Level.Workspace {
        let i = session_index(model, if model.selected < model.files.len { model.files[model.selected].name[..] } else { "" });
        if i >= 0 { return model.sessions[i].caps; }
        return model.default_caps;
    }
    return if model.current >= 0 { model.sessions[model.current].caps } else { model.default_caps };
}

// Starts on `workspace`: list its files. Engines start per file, when it is opened.
fn start(model: Model&, workspace: const u8[:], caps: EngineCaps) {
    model.workspace.clear();
    model.workspace.append(workspace);
    model.default_caps = caps;
    model.effects.push(Effect.ReadConfig { true });
    model.effects.push(Effect.Rescan);
}

// The terminal's colour profile changed (Loon raised it after asking the terminal): the theme and its scales are
// converted again.
fn set_profile(model: Model&, profile: loon::ColorProfile) { model.theme = config_theme(model.config, profile); }
