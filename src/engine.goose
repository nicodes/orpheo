namespace orpheo;

// The engine seam: what the interface needs from a live-coding engine, and nothing about any particular one. An
// engine is driven by messages only. Requests go out as effects of the reducer (`Effect.Engine`); what the engine
// reports comes back later as `EngineMessage`s fed to `update`. Nothing waits for a reply, so an engine that runs in
// another process fits the same shape as the built-in null engine, which answers at once.

enum EngineStatus { Stopped, Starting, Running, Failed }

// What one evaluation sends: the whole document, or the block of non-blank lines around the caret. Each engine
// declares the unit its main evaluate key uses; the "evaluate document" key always sends the whole document.
enum EvalUnit { Document, Block }

// What an engine declares about itself before it starts, so the interface can offer or grey out its commands.
struct EngineCaps {
    name:  Line     = [],
    unit:  EvalUnit = EvalUnit.Document,
    tempo: bool     = false,
}

// A request to the engine. `Evaluate` carries what kind of text it is and the 1-based source lines it came from, so
// errors can be mapped back; the text itself travels beside the request (see `Effect.Engine`).
enum EngineRequest {
    Start,
    Stop,
    Evaluate { unit: EvalUnit, first_line: i64, last_line: i64 },
    Hush,
    SetTempo { bpm: f64 },
}

enum LogLevel { Info, Warning, Error }

// What an engine reports. The text of a message (a log line, a version string, an error) travels beside the event.
enum EngineEvent {
    Status { status: EngineStatus },
    Log { level: LogLevel },
    // An evaluation failed; the lines are the source lines of the document it came from (0 when unknown).
    EvalError { first_line: i64, last_line: i64 },
    // The engine's version or health string.
    Version,
    // The tempo the engine now plays at.
    Tempo { bpm: f64 },
}

struct EngineMessage {
    event: EngineEvent,
    text:  Line = [],
}

fn engine_message(event: EngineEvent, text: const u8[:] = "") -> EngineMessage {
    return EngineMessage { event: event, text: line_of(text) };
}

fn status_name(status: EngineStatus) -> const u8[:] {
    return match status { Stopped => "stopped", Starting => "starting", Running => "running", Failed => "failed" };
}

fn unit_name(unit: EvalUnit) -> const u8[:] {
    return match unit { Document => "document", Block => "block" };
}
