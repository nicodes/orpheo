namespace orpheo;

// The engines Orpheo knows. Goose has no function pointers, so the engine is a tag and each operation dispatches on it
// here; a new engine adds a kind, its state and one arm per function.

enum EngineKind { Null }

struct EngineHost {
    kind:        EngineKind = EngineKind.Null,
    null_engine: NullEngine = NullEngine { .. },
}

fn engine_caps(host: const EngineHost&) -> EngineCaps {
    return match host.kind { Null => null_caps() };
}

// Hands a request to the engine. Whatever it reports on the event channel is appended to `messages` (with its text in
// `texts`), now or, for an engine in another process, on a later call of the application's loop.
fn engine_send(host: EngineHost&, request: EngineRequest, text: const u8[:], messages: EngineMessage[>..<]&,
               texts: u8[>..<]&) {
    match host.kind { Null => { null_handle(host.null_engine, request, text, messages, texts); } }
}

// Writes the engine's latest telemetry frame for the time `now_ns` (the caller's clock; the core never reads one).
// False when the engine has nothing to report, for example because it is stopped; `frame` may then be unchanged.
fn engine_telemetry(host: EngineHost&, now_ns: i64, frame: TelemetryFrame&) -> bool {
    return match host.kind { Null => null_telemetry(host.null_engine, now_ns, frame) };
}
