namespace orpheo;

// The engines Orpheo knows. M0 has only the null engine. Goose has no function pointers, so the engine is a tag and
// each operation dispatches on it here; a new engine adds a kind, its state and one arm per function.

enum EngineKind { Null }

struct EngineHost {
    kind:        EngineKind = EngineKind.Null,
    null_engine: NullEngine = NullEngine { .. },
}

fn engine_caps(host: const EngineHost&) -> EngineCaps {
    return match host.kind { Null => null_caps() };
}

// Hands a request to the engine. Whatever it reports is appended to `out`, now or (for an engine in another process)
// on a later call of the application's loop.
fn engine_send(host: EngineHost&, request: EngineRequest, text: const u8[:], out: EngineMessage[>..<]&) {
    match host.kind { Null => { null_handle(host.null_engine, request, text, out); } }
}
