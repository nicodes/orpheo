namespace orpheo;

// The engines Orpheo knows. Goose has no function pointers, so the engine is a tag and each operation dispatches on it
// here; a new engine adds a kind, its state and one arm per function.
//
// Each session has an `EngineHost` of its own. The one browser behind every Strudel session is shared
// (`strudel_browser`, strudel.goose).

enum EngineKind { Null, Strudel }

struct EngineHost {
    kind:        EngineKind = EngineKind.Null,
    null_engine: NullEngine = NullEngine { .. },
}

fn kind_caps(kind: EngineKind) -> EngineCaps {
    return match kind { Null => null_caps(), Strudel => strudel_caps() };
}

fn engine_caps(host: const EngineHost&) -> EngineCaps { return kind_caps(host.kind); }

fn kind_name(kind: EngineKind) -> const u8[:] {
    return match kind { Null => "null", Strudel => "strudel" };
}

// Hands a request to the engine of `session`. Whatever it reports on the event channel is appended to `messages`
// (with its text in `texts`), now or, for an engine in another process, from a later `engines_pump`.
fn engine_send(host: EngineHost&, session: i64, request: EngineRequest, text: const u8[:],
               messages: EngineMessage[>..<]&, texts: u8[>..<]&) {
    match host.kind {
        Null => { null_handle(host.null_engine, request, text, messages, texts); },
        Strudel => { strudel_send(strudel_browser, session, request, text, messages, texts); },
    }
}

// True for an engine whose frames must be asked for (`engine_poll`) and arrive later.
fn engine_asks(host: const EngineHost&) -> bool { return host.kind == EngineKind.Strudel; }

// Asks the engine for its next telemetry frame. An engine that answers at once (the null engine) needs no asking.
fn engine_poll(host: EngineHost&, session: i64) {
    match host.kind { Null => {}, Strudel => { strudel_poll(strudel_browser, session); } }
}

// Writes the engine's latest telemetry frame for the time `now_ns` (the caller's clock; the core never reads one).
// False when the engine has nothing new to report, for example because it is stopped; `frame` is then unchanged.
fn engine_telemetry(host: EngineHost&, session: i64, now_ns: i64, frame: TelemetryFrame&) -> bool {
    return match host.kind {
        Null => null_telemetry(host.null_engine, now_ns, frame),
        Strudel => strudel_take(strudel_browser, session, frame),
    };
}

// Lets the engines in other processes read what arrived and act on deadlines, at the time `now_ns`.
fn engines_pump(now_ns: i64, messages: EngineMessage[>..<]&, texts: u8[>..<]&) {
    strudel_pump(strudel_browser, now_ns, messages, texts);
}

// The soonest time `engines_pump` has work without any input arriving; 0 for none.
fn engines_deadline() -> i64 { return strudel_deadline(strudel_browser); }

// True when some engine has a telemetry frame waiting to be taken.
fn engines_fresh() -> bool { return strudel_fresh(strudel_browser); }
