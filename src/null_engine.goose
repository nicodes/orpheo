namespace orpheo;

import std;

// The built-in null engine. It makes no sound: it logs what it was asked to do, so every key that talks to an engine
// works end to end without one installed. It evaluates blocks, so block extraction is exercised, and it accepts a
// tempo. A source line containing `@error` is reported back as an evaluation error on that line, which exercises the
// error path of the seam.

struct NullEngine {
    status:      EngineStatus = EngineStatus.Stopped,
    evaluations: i64          = 0,
}

fn null_caps() -> EngineCaps {
    return EngineCaps { name: line_of("null"), unit: EvalUnit.Block, tempo: true };
}

fn null_handle(engine: NullEngine&, request: EngineRequest, text: const u8[:], out: EngineMessage[>..<]&) {
    match request {
        Start => {
            if engine.status == EngineStatus.Running {
                out.push(engine_message(EngineEvent.Log { LogLevel.Info }, "null engine is already running"));
                return;
            }
            engine.status = EngineStatus.Starting;
            out.push(engine_message(EngineEvent.Status { engine.status }));
            out.push(engine_message(EngineEvent.Version, str("null ", VERSION, " (logs only, no sound)")));
            engine.status = EngineStatus.Running;
            out.push(engine_message(EngineEvent.Status { engine.status }));
            out.push(engine_message(EngineEvent.Log { LogLevel.Info }, "null engine ready"));
        },
        Stop => {
            engine.status = EngineStatus.Stopped;
            out.push(engine_message(EngineEvent.Status { engine.status }));
            out.push(engine_message(EngineEvent.Log { LogLevel.Info }, "null engine stopped"));
        },
        Evaluate e => {
            if engine.status != EngineStatus.Running {
                out.push(engine_message(EngineEvent.Log { LogLevel.Warning }, "the engine is not running; nothing was evaluated"));
                return;
            }
            engine.evaluations += 1;
            // One line per evaluation: what was sent, and its first line of text.
            var first = text;
            let newline = find(text, "\n");
            if newline >= 0 { first = text[..newline]; }
            out.push(engine_message(EngineEvent.Log { LogLevel.Info },
                str("eval #", engine.evaluations, " ", unit_name(e.unit), " lines ", e.first_line, "-", e.last_line,
                    " (", text.len, " bytes): ", first)));
            var number = e.first_line;
            each_split(text, '\n') {
                if find(it, "@error") >= 0 {
                    out.push(engine_message(EngineEvent.EvalError { number, number }, "@error marker"));
                }
                number += 1;
            };
        },
        Hush => {
            out.push(engine_message(EngineEvent.Log { LogLevel.Info }, "hush"));
        },
        SetTempo t => {
            if !(t.bpm > 0.0 && t.bpm < 1000.0) {
                out.push(engine_message(EngineEvent.Log { LogLevel.Error }, "tempo must be between 0 and 1000 bpm"));
                return;
            }
            out.push(engine_message(EngineEvent.Tempo { t.bpm }));
            out.push(engine_message(EngineEvent.Log { LogLevel.Info }, str("tempo ", t.bpm, " bpm")));
        },
    }
}
