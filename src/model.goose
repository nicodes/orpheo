namespace orpheo;

import loon;
import std;

// The whole state of the interface, headless: no terminal, no clock, no operating-system handle. `update` changes it
// and asks for work through `effects`; `settle` (host.goose) does that work and feeds the results back.

enum Focus { Files, Editor, Log }

// A question or prompt that takes the keyboard until it is answered.
enum Dialog { None, Unsaved, NewFile, Tempo }

// What to do once the unsaved changes of the open file are saved or discarded.
enum After { Nothing, Quit, Open { index: i64 }, Create }

// Work the reducer asks for. `Engine` text (what to evaluate) is `effect_text[at..at + len]`.
enum Effect {
    Rescan,
    Load,
    Save,
    Create,
    Engine { request: EngineRequest, at: i64, len: i64 },
    Quit,
}

// What comes back into the reducer. The text beside it is the event's payload: pasted text, file contents, the
// newline-separated file list, an error reason or an engine's message text.
enum Msg {
    Terminal { event: loon_terminal::Event },
    Engine { message: EngineEvent },
    Listed { ok: bool },
    Loaded { ok: bool },
    Saved { ok: bool },
    Created { ok: bool },
}

struct FileEntry { name: Line = [] }
struct LogEntry { level: LogLevel = LogLevel.Info, text: Line = [] }

let MAX_LOG = 1000;

root struct Model {
    buffer:    Buffer&,
    prompt:    Buffer&,
    workspace: u8[>..]         = [],
    files:     FileEntry[>..<] = [],
    selected:  i64             = 0,
    // The open file: its index in `files` and its name, or -1 and "".
    open:      i64  = -1,
    open_name: Line = [],
    // The file a Load or Create effect works on.
    target: Line = [],
    // The open file's text as it was last loaded or saved.
    saved:  u8[>..<]       = [],
    dirty:  bool           = false,
    focus:  Focus          = Focus.Files,
    dialog: Dialog         = Dialog.None,
    after:  After          = After.Nothing,
    log:    LogEntry[>..<] = [],
    // How many lines the log is scrolled back from its newest line.
    log_scroll:  i64                = 0,
    caps:        EngineCaps         = EngineCaps { .. },
    status:      EngineStatus       = EngineStatus.Stopped,
    version:     Line               = [],
    tempo:       f64                = 0.0,
    effects:     Effect[>..<]       = [],
    effect_text: u8[>..<]           = [],
    size:        loon::TerminalSize = loon::TerminalSize { 80, 24 },
    quit:        bool               = false,
}

fn log(model: Model&, level: LogLevel, text: const u8[:]) {
    // Several lines become several entries.
    each_split(text, '\n') {
        if model.log.len >= MAX_LOG { remove_at(model.log, 0); }
        model.log.push(LogEntry { level: level, text: line_of(it) });
        if model.log_scroll > 0 { model.log_scroll = min(model.log_scroll + 1, model.log.len - 1); }
    };
}

fn file_index(model: const Model&, name: const u8[:]) -> i64 {
    for i in model.files.len { if model.files[i].name == name { return i; } }
    return -1;
}

fn has_open_file(model: const Model&) -> bool { return model.open >= 0; }

fn refresh_dirty(model: Model&) {
    model.dirty = has_open_file(model) && buffer_text(model.buffer) != model.saved[..];
}

fn engine_effect(model: Model&, request: EngineRequest, text: const u8[:] = "") {
    let at = model.effect_text.len;
    model.effect_text.append(text);
    model.effects.push(Effect.Engine { request, at, text.len });
}

// Starts a session on `workspace`: list its files and start the engine.
fn start(model: Model&, workspace: const u8[:], caps: EngineCaps) {
    model.workspace.clear();
    model.workspace.append(workspace);
    model.caps = caps;
    model.effects.push(Effect.Rescan);
    engine_effect(model, EngineRequest.Start);
}
