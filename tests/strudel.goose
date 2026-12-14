// The Strudel engine's state machine, driven by a scripted browser: the replies and events are those
// chrome-headless-shell sent while running Orpheo's glue with @strudel/web (captured once; nothing here needs a browser
// or the network).
import orpheo from "..";
import loon from "nicodes/loon@092f44da10272b4559e34f7d2a803e5a7bbef0f7";
import std;

// Results of Runtime.evaluate on the glue, as the browser sent them.
let R_INIT = """
    {"result":{"type":"object","value":{"version":2,"rate":44100,"state":"running","failed":[]}}}
    """;
let R_EVALUATE_OK = """
    {"result":{"type":"object","value":{"ok":true,"labels":["$","bass","_$","$"],"locs":[[18,37],[66,77],[112],[128,141]]}}}
    """;
let R_EVALUATE_SYNTAX_ERROR = """
    {"result":{"type":"object","value":{"ok":false,"error":{"message":"Unexpected token (3:0)","line":3,"column":0}}}}
    """;
let R_EVALUATE_RUNTIME_ERROR = """
    {"result":{"type":"object","value":{"ok":false,"error":{"message":"s(...).fooBar is not a function","line":0,"column":0}}}}
    """;
let R_SET_CPS = """
    {"result":{"type":"object","value":{"cps":1}}}
    """;
let R_HUSH = """
    {"result":{"type":"object","value":{"ok":true}}}
    """;
let R_FRAME = """
    {"result":{"type":"object","value":{"on":true,"cps":0.5,"m":13.4,"c":0.2088,"l":[0.2656,0.1243,0.2422,0.1232],"a":"jY3KytvbzcPSs8jdsq6lnZaRjoiDf3Vva2RfVlJMRT6Fgn56d3Rzc3R3en6DiI2Pj46NjIqIhYOAfHl2dHFwb3BxdHh8gWltc3d6fH19fHl2cm5qZmNhYGBhY2drcHV8hIyUm6CioqGdmZWQi4eDgoGChIeLkJZ9goeLjpCRkI+MiYWBfXl2dHNzdXd7f4SJjY+Pjo2LiYeFgn98eXZzcQ==","w":20,"e":[[0,0.25,0,48,0,["pan",0.2]],[0.25,0.5,0,48,0,["pan",0.2]],[0.5,0.75,0,52,0,["pan",0.2]],[0.75,1,0,52,0,["pan",0.2]],[1,1.25,0,48,0,["pan",0.2]],[1.25,1.5,0,48,0,["pan",0.2]],[1.5,1.75,0,52,0,["pan",0.2]],[1.75,2,0,52,0,["pan",0.2]],[0,0.5,1,36,1,["cutoff",400,"gain",0.5]],[1,1.5,1,36,1,["cutoff",400,"gain",0.5]],[0.5,1,1,40,1,["cutoff",400,"gain",0.5]],[1.5,2,1,40,1,["cutoff",400,"gain",0.5]],[0,1,3,60,2,[]],[1,2,3,67,2,[]]],"s":["sawtooth","square","sine"],"r":[[37,39,0],[18,26,0],[27,28,0],[77,83,1],[66,68,1],[141,145,3],[129,131,3]],"p":[[0,0.0938,0.0444,"AAAAAAAAAMSSAIOtAKKZjoyHgXx0bWdjXVdQS0U/OTJ6e3t7fHx9fX1+fn9/f4CAgYGBgoKDg4OEhIWFhYaGh4eHiIiJiXZ2d3d3eHh5eXl6ent7e3x8fX19fn5/f3+AgIGBgYKCg4ODhISFhYWGhoeHiIiIiYp2dnd3eHh4eXl5enp7e3t8fH19fn5+f39/gICBgYKCgoODg4SEhYWGhg=="],[1,0.1094,0.076,"AAAAxdudAAAAuS0ArpuMgW1ePzccDAAAAAAAAAAAAACLioqJiYiIiYmJiYmJiYmJiYmJiYmJiYmJiYmJiYmJiYmJiYmJiYeEf3t3dHNycnJzdHV1dnZ3d3Z2dnZ2dnZ2dnZ2dnZ2dnZ2dnZ2dnZ2dnZ2dnZ2dnZ4fICFiIuMjY2NjIuKiYmJiIiJiYmJiYmJiYmJiYmJiYmJiYmJiYmJiQ=="],[3,0.1484,0.1022,"AAAAAAAAAAAAALvlAAAAAAAAAAAAAAAAAAAAAAAAAAB/e3dzcG5tbm9ydXp+g4iMj5GSkpCOi4aCfXh0cW9tbW5xdHh8gYWKjZCSkpGPjImEf3t2cm9ubW5vcnZ6f4SIjI+RkpKQjoqGgX14dHFubW1ucXR4fIGGio6QkpKRj4yIg396dnJwbm1ucHJ2e3+DiIyPkZKSkI6KhoF8eHRwbg=="]]}}}
    """;
let R_FRAME_HUSHED = """
    {"result":{"type":"object","value":{"on":false,"cps":1,"m":13.4,"c":0,"l":[0.3438,0.1362,0.2578,0.1265],"a":"mprW1ujo2MrfttvvwLuyqqOem5WQi4J8eHFrY19ZUkt/hImOlJmdoKKioqCem5eTjouIhoWFhmpvc3h9gYODgoF/fXt5dnNwbWpnZWNjZGVobHF2e4CFiYyOj46NioeDfnt3dHJxcnJYW19kanF5goqQlJaWlJGMh4J+end1dXZ4e4CFio+UmZ2goqKioJ6alpKOioeGhYWFa290eX6Cgw==","w":20}}}
    """;

// The document those results belong to.
let DOCUMENT = """
    setcps(0.5)
    $: s("sawtooth*4").note("c3 e3").pan(0.2)
    bass: note("c2 e2").s("square").lpf(400).gain(0.5)
    _$: s("hh*8")
    $: note("<c4 g4>").s("sine")
    """;

let SESSION = "1F21843837B7B3795263CD4B4AC7FEC4";
let OTHER = "9A1C9C1E0F3B4F0B8D33A0D1E7B1C2D3";
let THIRD = "5E55105E55105E55105E55105E551050";
let SECOND: i64 = 1000000000;
let GLUE_HELLO = """
    {"type":"glue","version":2,"strudel":true}
    """;
let VERSION = """
    {"protocolVersion":"1.3","product":"HeadlessChrome/146.0.7680.31","revision":"@1","userAgent":"x","jsVersion":"14.6"}
    """;
let TARGETS = """
    {"targetInfos":[{"targetId":"BLANK","type":"page","title":"about:blank","url":"about:blank","attached":false,"canAccessOpener":false,"browserContextId":"C"}]}
    """;
let HOST_REQUEST = """
    {"requestId":"interception-job-1.0","request":{"url":"https://orpheo.invalid/","method":"GET","headers":{}},"frameId":"F","resourceType":"Document"}
    """;
let ICON_REQUEST = """
    {"requestId":"interception-job-2.0","request":{"url":"https://orpheo.invalid/favicon.ico","method":"GET","headers":{}},"frameId":"F","resourceType":"Other"}
    """;
let INIT_THREW = """
    {"result":{"type":"object","subtype":"error","className":"Error","description":"Error: no audio"},"exceptionDetails":{"exceptionId":1,"text":"Uncaught (in promise)","lineNumber":0,"columnNumber":0,"exception":{"type":"object","subtype":"error","className":"Error","description":"Error: no audio"}}}
    """;
let INIT_PARTLY = """
    {"result":{"type":"object","value":{"version":2,"rate":48000,"state":"running","failed":["github:tidalcycles/dirt-samples"]}}}
    """;

var messages: orpheo::EngineMessage[>..<] = [];
var texts:    u8[>..<]                    = [];
var now:      i64                         = 0;

fn fresh() {
    orpheo::strudel_reset();
    messages.clear();
    texts.clear();
    now = 0;
}

fn send(session: i64, request: orpheo::EngineRequest, text: const u8[:] = "") {
    orpheo::strudel_send(orpheo::strudel_browser, session, request, text, messages, texts);
}

fn pump() { orpheo::strudel_pump(orpheo::strudel_browser, now, messages, texts); }

fn feed(text: const u8[:]) {
    var bytes: u8[>..] = [];
    bytes.append(trim(text));
    bytes.push(0);
    orpheo::strudel_feed(orpheo::strudel_browser, bytes[..], now);
    pump();
}

// The id of the newest waiting call of `method` (on protocol session `session`, or any), or 0.
fn waiting(method: const u8[:], session: const u8[:] = "") -> i64 {
    var id: i64 = 0;
    for call in orpheo::strudel_client.calls {
        if call.id == 0 || call.method[..] != method { continue; }
        if session.len > 0 {
            if call.session < 0 { continue; }
            if orpheo::strudel_client.sessions[call.session].id[..] != session { continue; }
        }
        if call.id > id { id = call.id; }
    }
    return id;
}

fn reply(method: const u8[:], result: const u8[:], session: const u8[:] = "") {
    let id = waiting(method, session);
    assert(id > 0);
    var message: u8[>..] = [];
    format(message, "{\"id\":", id, ",\"result\":", trim(result));
    if session.len > 0 { format(message, ",\"sessionId\":\"", session, "\""); }
    message.push('}');
    feed(message[..]);
}

// Replies to call `id` exactly.
fn reply_id(id: i64, result: const u8[:]) { feed(str("{\"id\":", id, ",\"result\":", trim(result), "}")[..]); }

fn fail_call(method: const u8[:]) {
    let id = waiting(method);
    assert(id > 0);
    feed(str("{\"id\":", id, ",\"error\":{\"code\":-32000,\"message\":\"Failed to open a new tab\"}}")[..]);
}

fn event(method: const u8[:], params: const u8[:], session: const u8[:] = SESSION) {
    feed(str("{\"method\":\"", method, "\",\"params\":", trim(params), ",\"sessionId\":\"", session, "\"}")[..]);
}

fn emit(payload: const u8[:], session: const u8[:] = SESSION) {
    var params: u8[>..] = [];
    params.append("{\"name\":\"orpheoEmit\",\"payload\":");
    cdp::string(params, trim(payload));
    params.append(",\"executionContextId\":2}");
    event("Runtime.bindingCalled", params[..], session);
}

fn clear_out() { orpheo::strudel_client.out.clear(); }

fn sent_has(part: const u8[:]) -> bool { return find(orpheo::strudel_client.out[..], part) >= 0; }

// The messages so far, one per line: "session kind text".
fn said() -> u8[>..] {
    var out: u8[>..] = [];
    for m in messages {
        format(out, m.session, " ");
        out.append(match m.event {
            Status s => match s.status {
                Stopped => "stopped", Starting => "starting", Running => "running", Failed => "failed",
            },
            Log l => match l.level { Info => "info", Warning => "warning", Error => "error", Debug => "debug" },
            EvalError => "eval-error",
            Version => "version",
            Tempo => "tempo",
        });
        if m.len > 0 {
            out.push(' ');
            out.append(texts[m.at..m.at + m.len]);
        }
        out.push('\n');
    }
    return out;
}

fn said_has(part: const u8[:]) -> bool { return find(said()[..], part) >= 0; }

fn page_phase(session: i64) -> orpheo::PagePhase { return orpheo::strudel_browser.pages[session].phase; }

// Starts page `session` (protocol session `id`, target `target`), and the browser if needed, up to the glue's hello.
fn bring_up(session: i64, id: const u8[:], target: const u8[:]) {
    send(session, orpheo::EngineRequest.Start);
    if orpheo::strudel_launch_wanted(orpheo::strudel_browser) {
        orpheo::strudel_launched(orpheo::strudel_browser, true, "", messages, texts);
        assert(sent_has("\"method\":\"Browser.getVersion\""));
        reply("Target.getTargets", TARGETS);
        reply("Browser.getVersion", VERSION);
    }
    assert(orpheo::strudel_browser.phase == orpheo::BrowserPhase.Up);
    clear_out();
    reply("Target.createTarget", str("{\"targetId\":\"", target, "\"}")[..]);
    reply("Target.attachToTarget", str("{\"sessionId\":\"", id, "\"}")[..]);
    for method in ["Inspector.enable", "Runtime.enable", "Runtime.addBinding", "Fetch.enable", "Page.navigate"] {
        assert(waiting(method, id) > 0);
    }
    assert(sent_has("\"name\":\"orpheoEmit\"") && sent_has("\"url\":\"https://orpheo.invalid/\""));
    // The page asks for the host page and gets it from Orpheo, without the network; anything else is not found.
    clear_out();
    event("Fetch.requestPaused", HOST_REQUEST, id);
    assert(sent_has("\"method\":\"Fetch.fulfillRequest\"") && sent_has("\"responseCode\":200"));
    event("Fetch.requestPaused", ICON_REQUEST, id);
    assert(sent_has("\"responseCode\":404"));
    reply("Inspector.enable", "{}", id);
    reply("Runtime.enable", "{}", id);
    reply("Runtime.addBinding", "{}", id);
    reply("Fetch.enable", "{}", id);
    reply("Page.navigate", "{\"frameId\":\"F\",\"loaderId\":\"L\"}", id);
    while waiting("Fetch.fulfillRequest", id) > 0 { reply("Fetch.fulfillRequest", "{}", id); }
    assert(page_phase(session) == orpheo::PagePhase.Loading);
}

// ... and on to a running engine.
fn ready(session: i64, id: const u8[:], target: const u8[:]) {
    bring_up(session, id, target);
    emit(GLUE_HELLO, id);
    assert(waiting("Runtime.evaluate", id) > 0);
    reply("Runtime.evaluate", R_INIT, id);
    assert(page_phase(session) == orpheo::PagePhase.Ready);
}

fn starts_and_plays() {
    fresh();
    send(0, orpheo::EngineRequest.Start);
    assert(orpheo::strudel_launch_wanted(orpheo::strudel_browser));
    orpheo::strudel_launched(orpheo::strudel_browser, true, "", messages, texts);
    reply("Target.getTargets", TARGETS);
    clear_out();
    reply("Browser.getVersion", VERSION);
    assert(sent_has("\"method\":\"Target.createTarget\""));
    assert(sent_has("\"method\":\"Target.setDiscoverTargets\",\"params\":{\"discover\":true}"));
    clear_out();
    reply("Target.createTarget", "{\"targetId\":\"T1\"}");
    // The browser's own blank page goes once Orpheo's exists.
    assert(sent_has("\"method\":\"Target.closeTarget\",\"params\":{\"targetId\":\"BLANK\"}"));
    assert(sent_has("\"targetId\":\"T1\",\"flatten\":true"));
    fresh();
    bring_up(0, SESSION, "T1");
    assert(said()[..] == "0 starting\n");
    // An evaluation sent while starting waits for the page.
    send(0, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Document, 1, 5 }, DOCUMENT);
    assert(said_has("0 info the Strudel engine is starting"));
    clear_out();
    emit(GLUE_HELLO);
    assert(sent_has("orpheo.init(") && sent_has("tidal-drum-machines-alias.json"));
    messages.clear();
    reply("Runtime.evaluate", R_INIT, SESSION);
    assert(said()[..] == "0 version strudel 1.4.0 in HeadlessChrome/146.0.7680.31\n0 running\n");
    // ... and is sent once it is ready, the document as one JSON string.
    assert(sent_has("orpheo.evaluate(") && sent_has("bass: note"));
    messages.clear();
    reply("Runtime.evaluate", R_EVALUATE_OK, SESSION);
    assert(said()[..] == "");
    let labels = orpheo::strudel_browser.pages[0].labels;
    assert(labels.len == 4 && labels[0] == 2 && labels[1] == 3 && labels[2] == 4 && labels[3] == 5);
    // Strudel's log lines come through the binding, but not its start-up chatter; a sound slow to load is not a
    // warning.
    emit("{\"type\":\"log\",\"level\":\"info\",\"message\":\"[cyclist] start\"}");
    emit("{\"type\":\"log\",\"level\":\"warning\",\"message\":\"[sampler] sound piano took too long to load\"}");
    emit("{\"type\":\"log\",\"level\":\"warning\",\"message\":\"[getTrigger] error: sound sawtoth not found! Is it loaded?\"}");
    emit("{\"type\":\"toggle\",\"started\":true}");
    assert(said()[..] == "0 info [sampler] sound piano took too long to load\n0 warning [getTrigger] error: sound sawtoth not found! Is it loaded?\n");
}

fn telemetry() {
    starts_and_plays();
    var frame = orpheo::TelemetryFrame { .. };
    assert(!orpheo::strudel_take(orpheo::strudel_browser, 0, frame));
    orpheo::strudel_poll(orpheo::strudel_browser, 0);
    let asked = waiting("Runtime.evaluate", SESSION);
    assert(asked > 0);
    // One frame at a time: no second request while the first is on its way.
    orpheo::strudel_poll(orpheo::strudel_browser, 0);
    assert(waiting("Runtime.evaluate", SESSION) == asked);
    now += 3000000;
    reply("Runtime.evaluate", R_FRAME, SESSION);
    assert(orpheo::strudel_fresh(orpheo::strudel_browser));
    assert(orpheo::strudel_take(orpheo::strudel_browser, 0, frame));
    assert(!orpheo::strudel_take(orpheo::strudel_browser, 0, frame));
    assert(frame.running && frame.cps == 0.5 && frame.cycle == 0.2088 && frame.channels == 2);
    assert(frame.rtt_ms == 3.0 && frame.memory_mb > 13.0 && frame.window_ms == 20.0);
    assert(frame.peak[0] > 0.26 && frame.rms[1] > 0.12);
    assert(frame.band_count == orpheo::MAX_BANDS && frame.sample_count == orpheo::MAX_SAMPLES);
    for v in frame.bands { assert(v >= 0.0 && v <= 1.0); }
    for v in frame.samples { assert(v >= -1.0 && v <= 1.0); }
    // Events, with their pattern's label line, note, sound and named parameters.
    assert(frame.events.len == 14);
    let first = frame.events[0];
    assert(first.pattern_line == 2 && first.start == 0.0 && first.end == 0.25 && first.has_note && first.note == 48.0);
    assert(first.sound[..] == "sawtooth" && first.params.len == 1 && first.params[0].param == orpheo::Param.Pan);
    let bass = frame.events[8];
    assert(bass.pattern_line == 3 && bass.note == 36.0 && bass.sound[..] == "square" && bass.params.len == 2);
    assert(bass.params[0].param == orpheo::Param.Lpf && bass.params[0].value == 400.0);
    assert(bass.params[1].param == orpheo::Param.Gain && bass.params[1].value == 0.5);
    assert(frame.events[13].pattern_line == 5 && frame.events[13].sound[..] == "sine" && frame.events[13].note == 67.0);
    // Sounding ranges, as document lines and byte columns.
    assert(frame.ranges.len == 7);
    let c3 = frame.ranges[0];
    assert(c3.line == 2 && c3.start == 25 && c3.end == 27 && c3.pattern_line == 2);
    assert(frame.ranges[1].line == 2 && frame.ranges[1].start == 6 && frame.ranges[1].end == 14);
    assert(frame.ranges[3].line == 3 && frame.ranges[3].start == 23 && frame.ranges[3].pattern_line == 3);
    assert(frame.ranges[5].line == 5 && frame.ranges[5].start == 22 && frame.ranges[5].end == 26);
    // A tap per pattern that plays (the muted one has none).
    assert(frame.taps.len == 3);
    assert(frame.taps[0].pattern_line == 2 && frame.taps[1].pattern_line == 3 && frame.taps[2].pattern_line == 5);
    assert(frame.taps[2].peak > 0.14 && frame.taps[2].rms > 0.1);
    // After hush: stopped, no events.
    orpheo::strudel_poll(orpheo::strudel_browser, 0);
    reply("Runtime.evaluate", R_FRAME_HUSHED, SESSION);
    assert(orpheo::strudel_take(orpheo::strudel_browser, 0, frame));
    assert(!frame.running && frame.events.len == 0 && frame.ranges.len == 0 && frame.taps.len == 0);
    // A reply that is not a frame changes nothing, and the next frame is asked for.
    orpheo::strudel_poll(orpheo::strudel_browser, 0);
    reply("Runtime.evaluate", "{\"result\":{\"type\":\"object\",\"value\":{\"on\":tru}}}", SESSION);
    assert(!orpheo::strudel_take(orpheo::strudel_browser, 0, frame));
    orpheo::strudel_poll(orpheo::strudel_browser, 0);
    assert(waiting("Runtime.evaluate", SESSION) > 0);
    // A frame that misses its deadline fails the page: it no longer answers.
    now += 6 * SECOND;
    pump();
    assert(said_has("0 failed"));
}

fn controls_and_errors() {
    starts_and_plays();
    messages.clear();
    // A syntax error names its line in the document (here the evaluated text starts at line 10).
    send(0, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Document, 10, 12 },
         "$: s(\"bd\")\n$: note(\"c e g\"\n$: s(\"hh\")\n");
    reply("Runtime.evaluate", R_EVALUATE_SYNTAX_ERROR, SESSION);
    // Strudel's own copy of the error is not repeated.
    emit("{\"type\":\"log\",\"level\":\"error\",\"message\":\"[eval] error: Unexpected token (3:0)\"}");
    assert(said()[..] == "0 eval-error Unexpected token (3:0)\n");
    assert(messages[0].event == orpheo::EngineEvent.EvalError { 12, 12 });
    // The patterns that played before still own the frames.
    assert(orpheo::strudel_browser.pages[0].labels.len == 4);
    messages.clear();
    send(0, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Document, 1, 1 }, "$: s(\"bd\").fooBar(2)\n");
    reply("Runtime.evaluate", R_EVALUATE_RUNTIME_ERROR, SESSION);
    assert(said()[..] == "0 error evaluation failed: s(...).fooBar is not a function\n");
    messages.clear();
    clear_out();
    send(0, orpheo::EngineRequest.SetTempo { 240.0 });
    assert(sent_has("orpheo.setCps(1.0)"));
    reply("Runtime.evaluate", R_SET_CPS, SESSION);
    assert(messages.len == 2 && messages[0].event == orpheo::EngineEvent.Tempo { 240.0 });
    assert(said_has("0 info tempo 240.0 bpm"));
    send(0, orpheo::EngineRequest.SetTempo { 0.0 });
    assert(said_has("0 error tempo must be between 0 and 1000 bpm"));
    messages.clear();
    send(0, orpheo::EngineRequest.Hush);
    reply("Runtime.evaluate", R_HUSH, SESSION);
    assert(said()[..] == "0 info hush\n");
    // Stopping closes the page, and the browser once no page is left.
    messages.clear();
    clear_out();
    send(0, orpheo::EngineRequest.Stop);
    assert(said()[..] == "0 stopped\n");
    assert(sent_has("\"method\":\"Target.closeTarget\",\"params\":{\"targetId\":\"T1\"}"));
    assert(sent_has("\"method\":\"Browser.close\""));
    assert(orpheo::strudel_closing(orpheo::strudel_browser));
    orpheo::strudel_exited(orpheo::strudel_browser, "the browser exited", messages, texts);
    assert(said()[..] == "0 stopped\n" && !orpheo::strudel_running(orpheo::strudel_browser));
    // Requests to a stopped engine say how to start it.
    send(0, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Document, 1, 1 }, "$: s(\"bd\")");
    assert(said_has("0 warning the Strudel engine is not running: press F2 to start it"));
}

fn bundle_failures() {
    fresh();
    bring_up(0, SESSION, "T1");
    messages.clear();
    clear_out();
    emit("{\"type\":\"glue\",\"version\":2,\"strudel\":false}");
    assert(said_has("0 failed\n") && said_has("Strudel stopped: its bundle could not be loaded from cdn.jsdelivr.net"));
    assert(said_has("check the network; https://cdn.jsdelivr.net/") && said_has("Press F2 to start it again."));
    assert(sent_has("\"method\":\"Target.closeTarget\"") && sent_has("\"method\":\"Browser.close\""));

    fresh();
    bring_up(0, SESSION, "T1");
    messages.clear();
    emit("{\"type\":\"glue\",\"version\":7,\"strudel\":true}");
    assert(said_has("the page's glue is version 7, not 2"));

    // No hello at all (the page never loaded): the load deadline.
    fresh();
    bring_up(0, SESSION, "T1");
    messages.clear();
    now += 29 * SECOND;
    pump();
    assert(said()[..] == "");
    now += 2 * SECOND;
    pump();
    assert(said_has("0 failed\n") && said_has("Strudel did not load in 30 seconds"));

    // Starting Strudel fails (the glue's init threw).
    fresh();
    bring_up(0, SESSION, "T1");
    emit(GLUE_HELLO);
    messages.clear();
    reply("Runtime.evaluate", INIT_THREW, SESSION);
    assert(said_has("Strudel did not start: Error: no audio"));

    // Sample collections that could not be loaded are a warning, not a failure.
    fresh();
    bring_up(0, SESSION, "T1");
    emit(GLUE_HELLO);
    messages.clear();
    reply("Runtime.evaluate", INIT_PARTLY, SESSION);
    assert(said_has("0 warning some sample collections could not be loaded, so their sounds are missing: github:tidalcycles/dirt-samples"));
    assert(said_has("0 running"));

    // A browser that cannot be started.
    fresh();
    send(0, orpheo::EngineRequest.Start);
    orpheo::strudel_launched(orpheo::strudel_browser, false, "no browser was found", messages, texts);
    assert(said()[..] == "0 starting\n0 failed\n0 error Strudel stopped: no browser was found. Press F2 to start it again.\n");
}

fn page_failures() {
    // A crash, a hang, a reload and a detach each fail their page, close it and say why; the other page plays on.
    for which in 4 {
        fresh();
        ready(0, SESSION, "T1");
        ready(1, OTHER, "T2");
        // The second page is made in the same browser.
        assert(orpheo::strudel_browser.launches == 1);
        messages.clear();
        clear_out();
        if which == 0 {
            event("Inspector.targetCrashed", "{}");
            assert(said_has("0 error Strudel stopped: the page crashed."));
        } else if which == 1 {
            send(0, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Document, 1, 1 }, "while(true){}");
            now += 31 * SECOND;
            pump();
            assert(said_has("0 error Strudel stopped: the page stopped answering (Runtime.evaluate took longer than its deadline)."));
        } else if which == 2 {
            event("Runtime.executionContextsCleared", "{}");
            assert(said_has("the page was reloaded"));
        } else {
            feed(str("{\"method\":\"Target.detachedFromTarget\",\"params\":{\"sessionId\":\"", SESSION,
                     "\",\"targetId\":\"T1\"}}")[..]);
            assert(said_has("0 error Strudel stopped: the page was closed."));
        }
        assert(said_has("0 failed\n") && !said_has("1 failed"));
        if which != 3 { assert(sent_has("\"targetId\":\"T1\"")); }
        assert(!sent_has("Browser.close"));
        // The other page still answers.
        messages.clear();
        send(1, orpheo::EngineRequest.Hush);
        reply("Runtime.evaluate", R_HUSH, OTHER);
        assert(said()[..] == "1 info hush\n");
        // Starting the failed session again makes a new page in the same browser.
        messages.clear();
        ready(0, THIRD, "T3");
        assert(said_has("0 running") && orpheo::strudel_browser.launches == 1);
    }
}

fn browser_failures() {
    fresh();
    ready(0, SESSION, "T1");
    ready(1, OTHER, "T2");
    messages.clear();
    orpheo::strudel_exited(orpheo::strudel_browser, "the browser exited with status 1", messages, texts);
    assert(said_has("0 error Strudel stopped: the browser exited with status 1."));
    assert(said_has("1 error Strudel stopped: the browser exited with status 1."));
    assert(!orpheo::strudel_launch_wanted(orpheo::strudel_browser));
    // Starting again starts a new browser.
    ready(0, SESSION, "T1");
    assert(orpheo::strudel_browser.launches == 2);

    // A browser that never answers on its pipe.
    fresh();
    send(0, orpheo::EngineRequest.Start);
    orpheo::strudel_launched(orpheo::strudel_browser, true, "", messages, texts);
    now += 29 * SECOND;
    pump();
    assert(said()[..] == "0 starting\n");
    assert(!orpheo::strudel_kill_wanted(orpheo::strudel_browser));
    now += 2 * SECOND;
    pump();
    assert(said_has("0 error Strudel stopped: the browser did not answer on its DevTools pipe within 30 seconds"));
    assert(said_has("name the browser's own program with --browser or ORPHEO_BROWSER"));
    // It will not answer Browser.close either: the application is told to end it now, and does.
    assert(orpheo::strudel_closing(orpheo::strudel_browser) && orpheo::strudel_kill_wanted(orpheo::strudel_browser));
    // Once the application has ended it, nothing more is due until it reports the exit.
    orpheo::strudel_ending(orpheo::strudel_browser);
    assert(!orpheo::strudel_kill_wanted(orpheo::strudel_browser) && orpheo::strudel_deadline(orpheo::strudel_browser) == 0);
    // Starting again meanwhile waits for it to be gone, then starts a new one.
    messages.clear();
    send(0, orpheo::EngineRequest.Start);
    assert(said()[..] == "0 starting\n" && !orpheo::strudel_launch_wanted(orpheo::strudel_browser));
    orpheo::strudel_exited(orpheo::strudel_browser, "the browser was ended", messages, texts);
    assert(orpheo::strudel_launch_wanted(orpheo::strudel_browser) && said()[..] == "0 starting\n");

    // A browser that does not answer Browser.close is ended when that call times out, and never later than the grace.
    fresh();
    ready(0, SESSION, "T1");
    send(0, orpheo::EngineRequest.Stop);
    assert(orpheo::strudel_closing(orpheo::strudel_browser) && !orpheo::strudel_kill_wanted(orpheo::strudel_browser));
    let by = orpheo::strudel_deadline(orpheo::strudel_browser);
    assert(by > now && by <= now + orpheo::STRUDEL_CLOSE_GRACE);
    now += orpheo::STRUDEL_CLOSE_GRACE;
    pump();
    assert(orpheo::strudel_kill_wanted(orpheo::strudel_browser));
    // ... or at once when the call is lost (its pipe broke).
    fresh();
    ready(0, SESSION, "T1");
    send(0, orpheo::EngineRequest.Stop);
    feed(str("{\"id\":", waiting("Browser.close"), ",\"error\":{\"code\":-32000,\"message\":\"no\"}}")[..]);
    assert(orpheo::strudel_kill_wanted(orpheo::strudel_browser));

    // Making the page fails.
    fresh();
    send(0, orpheo::EngineRequest.Start);
    orpheo::strudel_launched(orpheo::strudel_browser, true, "", messages, texts);
    reply("Browser.getVersion", "{\"product\":\"Chrome/146.0\"}");
    fail_call("Target.createTarget");
    assert(said_has("0 error Strudel stopped: Target.createTarget failed"));

    // Stopping while the page is being made closes it once it exists.
    fresh();
    send(0, orpheo::EngineRequest.Start);
    orpheo::strudel_launched(orpheo::strudel_browser, true, "", messages, texts);
    reply("Browser.getVersion", "{\"product\":\"Chrome/146.0\"}");
    send(0, orpheo::EngineRequest.Stop);
    clear_out();
    reply("Target.createTarget", "{\"targetId\":\"LATE\"}");
    assert(sent_has("\"targetId\":\"LATE\""));

    // Quitting closes the browser.
    fresh();
    ready(0, SESSION, "T1");
    clear_out();
    orpheo::strudel_quit(orpheo::strudel_browser);
    assert(sent_has("Browser.close") && orpheo::strudel_closing(orpheo::strudel_browser));
}

// Replies meant for an earlier attempt of a page (stopped, then started again, while a call was out) never drive the
// new attempt: a page made for the old one is closed, and nothing else it says counts.
fn generations() {
    fresh();
    // Another page keeps the browser up meanwhile.
    ready(1, OTHER, "T2");
    send(0, orpheo::EngineRequest.Start);
    let first = waiting("Target.createTarget");
    send(0, orpheo::EngineRequest.Stop);
    send(0, orpheo::EngineRequest.Start);
    let second = waiting("Target.createTarget");
    assert(first > 0 && second > first);
    clear_out();
    messages.clear();
    reply_id(first, "{\"targetId\":\"OLD\"}");
    assert(sent_has("\"method\":\"Target.closeTarget\",\"params\":{\"targetId\":\"OLD\"}"));
    assert(!sent_has("attachToTarget") && page_phase(0) == orpheo::PagePhase.Creating);
    assert(orpheo::strudel_browser.pages[0].target.len == 0);
    reply_id(second, "{\"targetId\":\"NEW\"}");
    assert(page_phase(0) == orpheo::PagePhase.Attaching && orpheo::strudel_browser.pages[0].target[..] == "NEW");
    assert(sent_has("\"targetId\":\"NEW\",\"flatten\":true"));

    // A late attach reply: its session is not taken.
    let attach = waiting("Target.attachToTarget");
    send(0, orpheo::EngineRequest.Stop);
    send(0, orpheo::EngineRequest.Start);
    reply_id(attach, "{\"sessionId\":\"STALE\"}");
    assert(page_phase(0) == orpheo::PagePhase.Creating && orpheo::strudel_browser.pages[0].slot == -1);
    assert(cdp::session_slot(orpheo::strudel_client, "STALE") < 0);

    // Setup, init and evaluation calls of the old attempt fail when it stops (its session is forgotten); those
    // failures arrive after the new attempt has begun and must not fail it.
    for stage in 3 {
        fresh();
        ready(1, OTHER, "T2");
        if stage == 0 { bring_up(0, SESSION, "T1"); }
        else {
            ready(0, SESSION, "T1");
            if stage == 2 {
                send(0, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Document, 1, 1 }, "$: s(\"bd\")");
            }
        }
        if stage == 1 {
            // A page restarted while Strudel starts: hold it in Starting.
            fresh();
            ready(1, OTHER, "T2");
            bring_up(0, SESSION, "T1");
            emit(GLUE_HELLO);
            assert(page_phase(0) == orpheo::PagePhase.Starting);
        }
        messages.clear();
        send(0, orpheo::EngineRequest.Stop);
        send(0, orpheo::EngineRequest.Start);
        pump();
        assert(said()[..] == "0 stopped\n0 starting\n");
        assert(page_phase(0) == orpheo::PagePhase.Creating);
        // The new attempt runs to the end.
        reply("Target.createTarget", "{\"targetId\":\"T3\"}");
        reply("Target.attachToTarget", str("{\"sessionId\":\"", THIRD, "\"}")[..]);
        assert(page_phase(0) == orpheo::PagePhase.Loading);
    }
}

// Which line made each pattern: by position, by order when that matches exactly, otherwise none, never a wrong one.
fn attribution() {
    var labels: i32[..orpheo::MAX_PATTERNS] = [];
    // A `.p()` on a constant registers before the labels.
    let constant = "const drums = s(\"bd sd\").p('x')\n$: s(\"hh*4\")\n$: note(\"c e\").s(\"sine\")\n";
    let bd = find(constant, "bd sd");
    let hh = find(constant, "hh*4");
    let ce = find(constant, "c e");
    var unmatched = orpheo::strudel_attribute(constant, 1, "x\n$\n$\n", 3, [0, bd, 1, hh, 2, ce], labels);
    assert(unmatched && labels.len == 3 && labels[0] == 0 && labels[1] == 2 && labels[2] == 3);
    // Without positions nothing can be told: the order is off by one.
    unmatched = orpheo::strudel_attribute(constant, 1, "x\n$\n$\n", 3, [], labels);
    assert(unmatched && labels[0] == 0 && labels[1] == 0 && labels[2] == 0);
    // A label inside a block lies within the span of the pattern before it: neither is attributed by position, and the
    // order does not match.
    let blocky = "$: s(\"bd\")\n{\n  $: s(\"hh\")\n}\n$: s(\"sd\")\n";
    unmatched = orpheo::strudel_attribute(blocky, 1, "$\n$\n$\n", 3,
                                          [0, find(blocky, "bd"), 1, find(blocky, "hh"),
                                           2, find(blocky, "sd")], labels);
    // (The third is the second `$:` found but the third `$` registered, so its position is not trusted either.)
    assert(unmatched && labels[0] == 0 && labels[1] == 0 && labels[2] == 0);
    // Without positions: two labels found, three registered.
    unmatched = orpheo::strudel_attribute(blocky, 1, "$\n$\n$\n", 3, [], labels);
    assert(unmatched && labels[0] == 0 && labels[1] == 0 && labels[2] == 0);
    // A constant shared across patterns: positions point two ways, and the exact order decides.
    let shared = "$: s(\"bd\")\nconst lead = note(\"c e\")\n$: lead.s(\"saw\")\n";
    unmatched = orpheo::strudel_attribute(shared, 1, "$\n$\n", 2,
                                          [0, find(shared, "bd"), 1, find(shared, "c e"),
                                           1, find(shared, "saw")], labels);
    assert(!unmatched && labels[0] == 1 && labels[1] == 3);
    // Position and order disagree: no line.
    let two = "$: s(\"bd\")\n$: s(\"hh\")\n";
    unmatched = orpheo::strudel_attribute(two, 1, "$\n$\n", 2, [0, find(two, "hh")], labels);
    assert(unmatched && labels[0] == 0 && labels[1] == 2);
    // A label that does not match the pattern its position points to.
    unmatched = orpheo::strudel_attribute(two, 1, "lead\n$\n", 2, [0, find(two, "bd")], labels);
    assert(unmatched && labels[0] == 0 && labels[1] == 0);
    // A constant written inside the first pattern's lines and used by the second, with a label in a block after them,
    // and only the constant's mini-notation carrying positions: no line rather than the first pattern's.
    let reviewer = "$: note('c e g').s('sawtooth')\nconst lead = note(\"c4 e4 g4\")\n\n$: lead.s('square')\n\nif (true) {\n  $: s('hh*4')\n}\n";
    let c4 = find(reviewer, "c4 e4 g4");
    unmatched = orpheo::strudel_attribute(reviewer, 1, "$\n$\n$\n", 3, [1, c4, 1, c4 + 3, 1, c4 + 6], labels);
    assert(unmatched && labels.len == 3 && labels[0] == 0 && labels[1] == 0 && labels[2] == 0);
    // Lines count from where the text starts in the document; numbers out of range are held in it (a position past
    // the end lies in no pattern, one before the start in the first), and can cost a line but never cause a wrong one.
    unmatched = orpheo::strudel_attribute(two, 10, "$\n$\n", 2, [-1, 3, 99, 3, 0, 9223372036854775807], labels);
    assert(!unmatched && labels[0] == 10 && labels[1] == 11);
    unmatched = orpheo::strudel_attribute(two, 10, "$\n$\n", 2, [1, -9223372036854775807], labels);
    assert(unmatched && labels[0] == 10 && labels[1] == 0);
}

// Every number from the page is held within range before it is used; page code can replace the glue.
fn hostile_numbers() {
    starts_and_plays();
    messages.clear();
    send(0, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Document, 3, 3 }, "$: s(\"bd\"\n");
    reply("Runtime.evaluate",
          "{\"result\":{\"type\":\"object\",\"value\":{\"ok\":false,\"error\":{\"message\":\"m\",\"line\":9223372036854775807,\"column\":-9223372036854775807}}}}",
          SESSION);
    assert(said()[..] == "0 error evaluation failed: m\n");
    messages.clear();
    send(0, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Document, 1, 1 }, "$: s(\"bd\")\n");
    reply("Runtime.evaluate",
          "{\"result\":{\"type\":\"object\",\"value\":{\"ok\":true,\"labels\":[\"$\"],\"locs\":[[9223372036854775807,-1]]}}}",
          SESSION);
    orpheo::strudel_poll(orpheo::strudel_browser, 0);
    reply("Runtime.evaluate",
          "{\"result\":{\"type\":\"object\",\"value\":{\"on\":true,\"cps\":1e308,\"c\":-1e308,\"e\":[[0,1,9223372036854775807,1e300,9223372036854775807,[\"gain\",1e300]],[0,1,-9223372036854775807,null,-9223372036854775807,[]]],\"s\":[],\"r\":[[9223372036854775807,-9223372036854775807,9223372036854775807],[-1,-1,-1]],\"p\":[[9223372036854775807,1,1,\"\"],[-9223372036854775807,1,1,\"\"]]}}}",
          SESSION);
    var frame = orpheo::TelemetryFrame { .. };
    assert(orpheo::strudel_take(orpheo::strudel_browser, 0, frame));
    assert(frame.events.len == 2 && frame.events[0].pattern_line == 0 && frame.events[0].sound.len == 0);
    assert(frame.ranges.len == 2 && frame.taps.len == 0);
    for range in frame.ranges { assert(range.line >= 1 && range.start >= 0 && range.end >= range.start); }
}

// Text that is not UTF-8 is never sent (the browser could not read the message and would not say which call it was);
// a message the browser could not read fails the call it was taken for, at once.
fn invalid_text() {
    assert(orpheo::strudel_bad_utf8("plain \xc3\xa9 \xe2\x82\xac \xf0\x9f\x98\x80") == -1);
    assert(orpheo::strudel_bad_utf8("ab\xe9") == 2);
    assert(orpheo::strudel_bad_utf8("\xc0\x80") == 0);
    assert(orpheo::strudel_bad_utf8("x\xed\xa0\x80") == 1);
    assert(orpheo::strudel_bad_utf8("\xf4\x90\x80\x80") == 0);
    assert(orpheo::strudel_bad_utf8("\xe2\x82") == 0);
    assert(orpheo::strudel_bad_utf8("\xf0\x9f\x98\x80\x80") == 4);
    starts_and_plays();
    messages.clear();
    clear_out();
    send(0, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Document, 1, 3 }, "$: s(\"bd\")\n$: s(\"caf\xe9\")\n");
    assert(said()[..] == "0 eval-error this file is not valid UTF-8 here, so it was not sent to Strudel\n");
    assert(messages[0].event == orpheo::EngineEvent.EvalError { 2, 2 });
    assert(!sent_has("orpheo.evaluate"));
    messages.clear();
    send(0, orpheo::EngineRequest.Hush);
    feed("{\"error\":{\"code\":-32700,\"message\":\"JSON: invalid UTF-8 string at position 40\"}}");
    feed("{\"error\":{\"code\":-32700,\"message\":\"JSON: invalid UTF-8 string at position 40\"}}");
    // Said once, and nothing fails: the call meets its own deadline.
    assert(said()[..] == "0 error the browser rejected a message from Orpheo: the browser could not read a message (JSON: invalid UTF-8 string at position 40)\n");
    assert(page_phase(0) == orpheo::PagePhase.Ready && waiting("Runtime.evaluate", SESSION) > 0);
}

// Sounding ranges are document lines even when the evaluated text starts further down.
fn range_lines() {
    starts_and_plays();
    send(0, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Document, 10, 14 }, DOCUMENT);
    reply("Runtime.evaluate", R_EVALUATE_OK, SESSION);
    let labels = orpheo::strudel_browser.pages[0].labels;
    assert(labels[0] == 11 && labels[1] == 12 && labels[3] == 14);
    orpheo::strudel_poll(orpheo::strudel_browser, 0);
    reply("Runtime.evaluate", R_FRAME, SESSION);
    var frame = orpheo::TelemetryFrame { .. };
    assert(orpheo::strudel_take(orpheo::strudel_browser, 0, frame));
    assert(frame.ranges[0].line == 11 && frame.ranges[0].pattern_line == 11 && frame.ranges[5].line == 14);
}

// A page that a page opens (window.open) is closed as it appears; Orpheo's own pages are not.
fn popups() {
    starts_and_plays();
    assert(waiting("Target.setDiscoverTargets") > 0);
    clear_out();
    // As the browser reports them (captured): Orpheo's page has no opener, the popup has one.
    feed("{\"method\":\"Target.targetCreated\",\"params\":{\"targetInfo\":{\"targetId\":\"MINE\",\"type\":\"page\",\"title\":\"\",\"url\":\"\",\"attached\":false,\"canAccessOpener\":false,\"browserContextId\":\"B\"}}}");
    assert(!sent_has("closeTarget"));
    feed("{\"method\":\"Target.targetCreated\",\"params\":{\"targetInfo\":{\"targetId\":\"POPUP\",\"type\":\"page\",\"title\":\"\",\"url\":\"\",\"attached\":false,\"openerId\":\"T1\",\"canAccessOpener\":false,\"openerFrameId\":\"T1\",\"browserContextId\":\"B\"}}}");
    assert(sent_has("\"method\":\"Target.closeTarget\",\"params\":{\"targetId\":\"POPUP\"}"));
    assert(page_phase(0) == orpheo::PagePhase.Ready);
}

fn sampler_sound(name: const u8[:]) {
    emit(str("{\"type\":\"log\",\"level\":\"info\",\"message\":\"[sampler] load sound \\\"", name, ":0:0\\\"..\"}")[..]);
    emit(str("{\"type\":\"log\",\"level\":\"info\",\"message\":\"[sampler] load sound \\\"", name,
             ":0:0\\\"... done! loaded 79.3 KiB in 233ms\"}")[..]);
}

// The sampler's two progress lines per sound become one line a second; its warnings are kept.
fn sampler_lines() {
    starts_and_plays();
    messages.clear();
    sampler_sound("bd");
    sampler_sound("sd");
    sampler_sound("hh");
    emit("{\"type\":\"log\",\"level\":\"warning\",\"message\":\"[sampler] sound rd not found\"}");
    assert(said()[..] == "0 warning [sampler] sound rd not found\n");
    let due = orpheo::strudel_deadline(orpheo::strudel_browser);
    assert(due > 0 && due <= now + SECOND);
    now += SECOND;
    pump();
    assert(said()[..] == "0 warning [sampler] sound rd not found\n0 info [sampler] loaded 3 sounds\n");
}

fn positions() {
    // Strudel counts UTF-16 units; Orpheo counts bytes.
    let text = "a\xc3\xa9\xf0\x9f\x98\x80b\nxy";
    let l1, c1 = orpheo::strudel_position(text, 0);
    assert(l1 == 1 && c1 == 0);
    let l2, c2 = orpheo::strudel_position(text, 2);
    assert(l2 == 1 && c2 == 3);
    let l3, c3 = orpheo::strudel_position(text, 4);
    assert(l3 == 1 && c3 == 7);
    let l4, c4 = orpheo::strudel_position(text, 7);
    assert(l4 == 2 && c4 == 1);
    let l5, c5 = orpheo::strudel_position(text, 99);
    assert(l5 == 2 && c5 == 2);
}

// The start-up sweep's choices, without touching a file: which names are profiles or their lock files, and which
// profiles a sweep looks at.
fn stale_profiles() {
    assert(orpheo::profile_stem("browser-0123456789abcdef") == 24);
    assert(orpheo::profile_stem("browser-0123456789abcdef.lock") == 24);
    // Not Orpheo's: other names, upper-case or short hex, other suffixes, the old heartbeat files.
    assert(orpheo::profile_stem("browser-0123456789ABCDEF") == 0);
    assert(orpheo::profile_stem("browser-0123456789abcde") == 0);
    assert(orpheo::profile_stem("browser-0123456789abcdef0") == 0);
    assert(orpheo::profile_stem("browser-0123456789abcdef.beat") == 0);
    assert(orpheo::profile_stem("browser-0123456789abcdef.lockx") == 0);
    assert(orpheo::profile_stem("Browser-0123456789abcdef") == 0);
    assert(orpheo::profile_stem("browser-0123456789abcdeg") == 0);
    assert(orpheo::profile_stem(".orpheo-probe-0011223344556677") == 0);
    assert(orpheo::profile_stem("") == 0);
    // A profile with its lock file is one candidate; a lone lock file or profile is one too; this run's is never one.
    var listing: u8[>..] = [];
    listing.append("browser-aaaaaaaaaaaaaaaa\nbrowser-aaaaaaaaaaaaaaaa.lock\nnotes.txt\nbrowser-bbbbbbbbbbbbbbbb.lock\n");
    listing.append("browser-cccccccccccccccc\nbrowser-dddddddddddddddd\nbrowser-dddddddddddddddd.beat\n");
    var out: u8[>..] = [];
    assert(orpheo::sweep_candidates(listing[..], "browser-cccccccccccccccc", 0, out) == 3);
    assert(out[..] == "browser-aaaaaaaaaaaaaaaa\nbrowser-bbbbbbbbbbbbbbbb\nbrowser-dddddddddddddddd\n");
    // A sweep starts somewhere else each time and wraps round, so what it refuses cannot hide the same profiles.
    assert(orpheo::sweep_candidates(listing[..], "", 1, out) == 4);
    assert(out[..] == "browser-bbbbbbbbbbbbbbbb\nbrowser-cccccccccccccccc\nbrowser-dddddddddddddddd\nbrowser-aaaaaaaaaaaaaaaa\n");
    assert(orpheo::sweep_candidates(listing[..], "", 7, out) == 4);
    assert(out[..] == "browser-dddddddddddddddd\nbrowser-aaaaaaaaaaaaaaaa\nbrowser-bbbbbbbbbbbbbbbb\nbrowser-cccccccccccccccc\n");
    assert(orpheo::sweep_candidates("", "", 5, out) == 0 && out.len == 0);
    // In whatever order the folder lists them (a bounded listing is never sorted): the same candidates.
    let shuffled = str("browser-dddddddddddddddd.beat\nbrowser-bbbbbbbbbbbbbbbb.lock\nbrowser-aaaaaaaaaaaaaaaa.lock\n",
                       "browser-dddddddddddddddd\nbrowser-cccccccccccccccc\nnotes.txt\nbrowser-aaaaaaaaaaaaaaaa\n");
    assert(orpheo::sweep_candidates(shuffled[..], "", 1, out) == 4);
    assert(out[..] == "browser-bbbbbbbbbbbbbbbb\nbrowser-cccccccccccccccc\nbrowser-dddddddddddddddd\nbrowser-aaaaaaaaaaaaaaaa\n");
    // Tens of thousands of planted lock files, listed backwards: sorted once.
    var many: u8[>..] = [];
    for i in 50000 {
        many.append("browser-");
        var digits: u8[16] = [0; 16];
        var v = 49999 - i;
        for k in 16 {
            digits[15 - k] = "0123456789abcdef"[(v % 16)];
            v = v / 16;
        }
        many.append(digits[..]);
        many.append(".lock\n");
    }
    assert(orpheo::sweep_candidates(many[..], "", 49999, out) == 50000);
    assert(out[..25] == "browser-000000000000c34f\n");
    // The log line says what was removed, lone lock files included, and is empty when there is nothing to say.
    var line: u8[>..] = [];
    orpheo::sweep_line(line, "X", orpheo::SweepCount { .. });
    assert(line.len == 0);
    var lone = orpheo::SweepCount { .. };
    lone.lone = 3;
    orpheo::sweep_line(line, "X", lone);
    assert(line[..] == "stale browser profiles in X: 0 removed, 3 lone lock files removed");
    var cut = orpheo::SweepCount { .. };
    cut.unlisted = true;
    orpheo::sweep_line(line, "X", cut);
    assert(line[..] == "stale browser profiles in X: 0 removed, the rest of the folder not listed (the next start goes on)");
    orpheo::sweep_line(line, "X", orpheo::SweepCount { 1, 0, 1, 2, 4, 5 });
    assert(line[..] == str("stale browser profiles in X: 1 removed, 1 partly removed (the next start goes on), ",
                           "2 in use by another Orpheo, 5 left for the next start, 4 not touched (not a profile folder ",
                           "of yours)")[..]);
    // What the sweep found is said to every session waiting on the browser.
    fresh();
    send(0, orpheo::EngineRequest.Start);
    messages.clear();
    orpheo::strudel_note(orpheo::strudel_browser, orpheo::LogLevel.Info, "stale browser profiles in X: 1 removed",
                         messages, texts);
    assert(said()[..] == "0 info stale browser profiles in X: 1 removed\n");
}

fn main() {
    stale_profiles();
    cache_walk();
    starts_and_plays();
    telemetry();
    controls_and_errors();
    bundle_failures();
    page_failures();
    browser_failures();
    positions();
    generations();
    attribution();
    hostile_numbers();
    invalid_text();
    range_lines();
    popups();
    sampler_lines();
    print("strudel: ok\n");
}

// The walk to the profiles folder, every combination of what the folder above lets through and what a component is,
// against the rules restated one by one, and the cases of real machines.
fn cache_walk() {
    let gates = [orpheo::WalkGate.Trusted, orpheo::WalkGate.Unchecked, orpheo::WalkGate.Sticky];
    let kinds = [orpheo::WalkKind.Missing, orpheo::WalkKind.Folder, orpheo::WalkKind.Link, orpheo::WalkKind.Other];
    let owners = [orpheo::WalkOwner.Mine, orpheo::WalkOwner.MineShared, orpheo::WalkOwner.System,
                  orpheo::WalkOwner.SystemShared, orpheo::WalkOwner.Someone, orpheo::WalkOwner.Unknown];
    var combos = 0;
    var going = 0;
    for gate in gates {
        for kind in kinds {
            for owner in owners {
                for sticky in [false, true] {
                    for last in [false, true] {
                        for make in [false, true] {
                            combos += 1;
                            let v = orpheo::walk_step(gate, kind, owner, sticky, last, make);
                            if walk_goes_on(v) { going += 1; }
                            walk_rules(gate, kind, owner, sticky, last, make, v);
                        }
                    }
                }
            }
        }
    }
    assert(combos == 576);
    // Real machines. Linux and macOS: / and /home the system's, the home folder the user's, ~/.cache the user's.
    assert(orpheo::walk_step(orpheo::WalkGate.Trusted, orpheo::WalkKind.Folder, orpheo::WalkOwner.System, false, false, false) == orpheo::WalkVerdict.Pass);
    // /tmp: the system's, shared, sticky; a folder the user made in it passes, another user's is refused.
    let tmp = orpheo::walk_step(orpheo::WalkGate.Trusted, orpheo::WalkKind.Folder, orpheo::WalkOwner.SystemShared, true, false, false);
    assert(tmp == orpheo::WalkVerdict.PassSticky);
    assert(orpheo::walk_gate_below(tmp) == orpheo::WalkGate.Sticky);
    assert(orpheo::walk_step(orpheo::WalkGate.Sticky, orpheo::WalkKind.Folder, orpheo::WalkOwner.Mine, false, false, false) == orpheo::WalkVerdict.Pass);
    assert(orpheo::walk_step(orpheo::WalkGate.Sticky, orpheo::WalkKind.Folder, orpheo::WalkOwner.Someone, false, false, false) == orpheo::WalkVerdict.RefuseInSticky);
    // Run as root, /tmp is root's own, so shared and sticky: the same as the system's.
    assert(orpheo::walk_step(orpheo::WalkGate.Trusted, orpheo::WalkKind.Folder, orpheo::WalkOwner.MineShared, true, false, false) == orpheo::WalkVerdict.PassSticky);
    // Windows: C:\ the system's, shared, sticky; C:\Users below it the system's alone.
    assert(orpheo::walk_step(orpheo::WalkGate.Sticky, orpheo::WalkKind.Folder, orpheo::WalkOwner.System, false, false, false) == orpheo::WalkVerdict.Pass);
    // A shared folder that is not sticky, and a link in a sticky one, are refused.
    assert(orpheo::walk_step(orpheo::WalkGate.Trusted, orpheo::WalkKind.Folder, orpheo::WalkOwner.MineShared, false, false, false) == orpheo::WalkVerdict.RefuseShared);
    assert(orpheo::walk_step(orpheo::WalkGate.Sticky, orpheo::WalkKind.Link, orpheo::WalkOwner.Unknown, false, false, false) == orpheo::WalkVerdict.RefuseLink);
    // A home folder on NFS or an overlay: used with the warning; a link below it (Fedora Atomic's /home on a composefs
    // /) is followed under the same warning.
    let nfs = orpheo::walk_step(orpheo::WalkGate.Trusted, orpheo::WalkKind.Folder, orpheo::WalkOwner.Unknown, false, false, false);
    assert(nfs == orpheo::WalkVerdict.PassUnknown);
    assert(orpheo::walk_step(orpheo::walk_gate_below(nfs), orpheo::WalkKind.Link, orpheo::WalkOwner.Unknown, false, false, false) == orpheo::WalkVerdict.Follow);
    var line: u8[>..] = [];
    orpheo::walk_line(line, "/tmp", orpheo::WalkKind.Folder, orpheo::WalkOwner.SystemShared, true, tmp);
    assert(line[..] == "cache folder walk: /tmp: the system's, others may write, sticky -> passes (only a folder of yours or the system's below)");
    orpheo::walk_line(line, "/x", orpheo::WalkKind.Link, orpheo::WalkOwner.Unknown, false, orpheo::WalkVerdict.Follow);
    assert(line[..] == "cache folder walk: /x: a link -> followed");
    // Missing through a link: refused only on the way to the folder the user named; elsewhere the place does not
    // apply, as for any missing folder. The debug line says the same as the refusal.
    assert(orpheo::walk_missing(true, true) == orpheo::WalkVerdict.RefuseNowhere);
    assert(orpheo::walk_missing(true, false) == orpheo::WalkVerdict.Missing);
    assert(orpheo::walk_missing(false, true) == orpheo::WalkVerdict.Missing);
    assert(orpheo::walk_missing(false, false) == orpheo::WalkVerdict.Missing);
    orpheo::walk_line(line, "/x/pipe:[1]", orpheo::WalkKind.Missing, orpheo::WalkOwner.Unknown, false,
                      orpheo::WalkVerdict.RefuseNowhere);
    assert(line[..] == "cache folder walk: /x/pipe:[1]: missing -> refused (a link on the way leads nowhere)");
    // Only XDG_CACHE_HOME is named by the user; the built-in places are not.
    for place in orpheo::cache_places() { assert(place.named == (place.root == "XDG_CACHE_HOME")); }
}

// Whether a verdict lets the walk go on.
fn walk_goes_on(v: orpheo::WalkVerdict) -> bool {
    return v == orpheo::WalkVerdict.Pass || v == orpheo::WalkVerdict.PassSticky || v == orpheo::WalkVerdict.PassUnknown
        || v == orpheo::WalkVerdict.Follow || v == orpheo::WalkVerdict.Make;
}

// The walk's rules, each on its own, for one combination and its verdict.
fn walk_rules(gate: orpheo::WalkGate, kind: orpheo::WalkKind, owner: orpheo::WalkOwner, sticky: bool, last: bool,
              make: bool, v: orpheo::WalkVerdict) {
    let mine = owner == orpheo::WalkOwner.Mine;
    let system = owner == orpheo::WalkOwner.System;
    let shared = owner == orpheo::WalkOwner.MineShared || owner == orpheo::WalkOwner.SystemShared;
    // Nothing there: made where Orpheo makes it, else the place does not apply; whatever else is said.
    if kind == orpheo::WalkKind.Missing {
        assert(v == (if make { orpheo::WalkVerdict.Make } else { orpheo::WalkVerdict.Missing }));
        return;
    }
    assert(v != orpheo::WalkVerdict.Make && v != orpheo::WalkVerdict.Missing);
    if kind == orpheo::WalkKind.Other {
        assert(v == orpheo::WalkVerdict.RefuseNotFolder);
        return;
    }
    // A link: never followed in a folder others can add to, nor as the profiles folder; otherwise followed (below a
    // folder whose owner is unknown, under that folder's warning).
    if kind == orpheo::WalkKind.Link {
        if last { assert(v == orpheo::WalkVerdict.RefuseLastLink); }
        else if gate == orpheo::WalkGate.Sticky { assert(v == orpheo::WalkVerdict.RefuseLink); }
        else { assert(v == orpheo::WalkVerdict.Follow); }
        return;
    }
    assert(v != orpheo::WalkVerdict.Follow);
    // Another user's folder never passes.
    if owner == orpheo::WalkOwner.Someone { assert(!walk_goes_on(v)); }
    // In a sticky folder only a folder of the user's or the system's alone passes (the system's not as the last).
    if gate == orpheo::WalkGate.Sticky {
        assert(walk_goes_on(v) == (mine || (system && !last)));
        if walk_goes_on(v) { assert(v == orpheo::WalkVerdict.Pass); }
        return;
    }
    // The profiles folder: the user's alone, or unknown with the warning.
    if last {
        assert(walk_goes_on(v) == (mine || owner == orpheo::WalkOwner.Unknown));
        if owner == orpheo::WalkOwner.Unknown { assert(v == orpheo::WalkVerdict.PassUnknown); }
        if shared { assert(v == orpheo::WalkVerdict.RefuseShared); }
        return;
    }
    // On the way: the user's or the system's alone pass; unknown with the warning; shared only when sticky.
    if mine || system { assert(v == orpheo::WalkVerdict.Pass); }
    if owner == orpheo::WalkOwner.Unknown { assert(v == orpheo::WalkVerdict.PassUnknown); }
    if shared { assert(v == (if sticky { orpheo::WalkVerdict.PassSticky } else { orpheo::WalkVerdict.RefuseShared })); }
    if owner == orpheo::WalkOwner.Someone { assert(v == orpheo::WalkVerdict.RefuseOwner); }
}
