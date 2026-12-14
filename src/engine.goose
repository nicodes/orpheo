namespace orpheo;

// The engine seam: what the interface needs from a live-coding engine, and nothing about any particular one. An
// engine is driven by messages only. Requests go out as effects of the reducer (`Effect.Engine`); what the engine
// reports comes back on two separate channels:
//
//   * events (`EngineMessage`), reliable and ordered: status changes, log lines, errors. Each is delivered once.
//   * telemetry (`TelemetryFrame`, telemetry.goose), a latest-value frame the interface pulls on its animation tick.
//     A frame may be skipped; the next one replaces it.
//
// Nothing waits for a reply, so an engine that runs in another process fits the same shape as the built-in null
// engine, which answers at once.

enum EngineStatus { Stopped, Starting, Running, Failed }

// What one evaluation sends: the whole document, or the block of non-blank lines around the caret. Each engine
// declares the unit its main evaluate key uses; the "evaluate document" key always sends the whole document.
enum EvalUnit { Document, Block }

// The source language an engine reads, which decides how Orpheo finds patterns in a document (dialect.goose).
enum Dialect { Plain, Strudel }

// What an engine declares about itself before it starts, so the interface can offer or hide its commands and panels.
struct EngineCaps {
    name:      Line          = [],
    unit:      EvalUnit      = EvalUnit.Document,
    tempo:     bool          = false,
    dialect:   Dialect       = Dialect.Plain,
    telemetry: TelemetryCaps = TelemetryCaps { .. },
}

// A request to the engine. `Evaluate` carries what kind of text it is and the 1-based source lines it came from, so
// errors and telemetry can be mapped back; the text itself travels beside the request (see `Effect.Engine`).
enum EngineRequest {
    Start,
    Stop,
    Evaluate { unit: EvalUnit, first_line: i64, last_line: i64 },
    Hush,
    SetTempo { bpm: f64 },
}

// `Debug` lines say how Orpheo decided something (the walk to the browser's profiles folder); the log shows them dimmed.
enum LogLevel { Info, Warning, Error, Debug }

// What an engine reports on the event channel. The text of a message (a log line, a version string, an error) is held
// in a byte arena beside the messages, so a message stays small however long its text is.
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

// One event, for one session, with its text at `texts[at..at + len]` of the arena it was posted into.
struct EngineMessage {
    session: i64         = 0,
    event:   EngineEvent = EngineEvent.Version,
    at:      i64         = 0,
    len:     i64         = 0,
}

// The longest text one message carries; longer text is cut at a character boundary. Engine logs and error messages
// with stacks fit; a runaway log line cannot fill memory.
let MAX_MESSAGE_BYTES = 16384;

// Appends an event and its text. Engines call this; the host empties both arrays once it has delivered them.
fn post(messages: EngineMessage[>..<]&, texts: u8[>..<]&, event: EngineEvent, text: const u8[:] = "") {
    var end = min(text.len, MAX_MESSAGE_BYTES);
    if end < text.len { while end > 0 && (text[end] & 0xc0) == 0x80 { end -= 1; } }
    let at = texts.len;
    texts.append(text[..end]);
    messages.push(EngineMessage { 0, event, at, end });
}

fn message_text(texts: const u8[:], message: EngineMessage) -> const u8[:] {
    return texts[message.at..message.at + message.len];
}

fn status_name(status: EngineStatus) -> const u8[:] {
    return match status { Stopped => "stopped", Starting => "starting", Running => "running", Failed => "failed" };
}

fn unit_name(unit: EvalUnit) -> const u8[:] {
    return match unit { Document => "document", Block => "block" };
}
