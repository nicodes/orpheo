namespace orpheo;

import base64;
import json;
import std;

// The Strudel engine: Strudel running in a Chromium-family browser that Orpheo starts and drives over the DevTools
// Protocol (cdp/cdp.goose). One browser serves every Strudel session of Orpheo, with one page (a target, with a flat
// protocol session) per session, so each file has its own audio, clock and state, and one page crashing or hanging
// leaves the others playing.
//
// This is the engine's state machine only. It moves no bytes and reads no clock: the application starts the browser
// when `strudel_launch_wanted` says so, writes `client.out` to it, hands back what it writes with `strudel_feed`, says
// when it exited with `strudel_exited`, and calls `strudel_pump` with the time on every turn of its loop.
//
// A page starts like this: create a target, attach to it, enable what is needed and add the `orpheoEmit` binding,
// intercept requests to the made-up origin, navigate there and answer with the host page (strudel_glue.goose). The
// page loads the pinned Strudel bundle from the CDN, then the glue, which says hello through the binding. Then
// `orpheo.init` starts Strudel, and the page is ready. Every call has a deadline; a page that misses one, crashes,
// reloads or detaches has failed, is closed, and reports why. Starting the session again makes a new page (and a new
// browser if the old one is gone).

enum BrowserPhase { Down, Wanted, Connecting, Up, Closing }

enum PagePhase { Off, Waiting, Creating, Attaching, Loading, Starting, Ready, Failed }

// What a call was for, kept in its tag beside the page it belongs to and that page's generation:
// tag = ((page + 1) * detail_GENERATIONS + generation % detail_GENERATIONS) * 64 + purpose. A page's generation
// changes whenever it starts, stops or fails, so a reply to a call made for an earlier attempt is told apart from one
// for the current attempt and ignored.
let detail_DO_VERSION = 1;
let detail_DO_TARGETS = 2;
let detail_DO_CREATE = 3;
let detail_DO_ATTACH = 4;
let detail_DO_SETUP = 5;
let detail_DO_FULFILL = 6;
let detail_DO_INIT = 7;
let detail_DO_EVALUATE = 8;
let detail_DO_HUSH = 9;
let detail_DO_TEMPO = 10;
let detail_DO_FRAME = 11;
let detail_DO_CLOSE = 12;
let detail_DO_BROWSER = 13;
let detail_DO_DISCOVER = 14;
let detail_GENERATIONS: i64 = 1048576;

// Deadlines, in nanoseconds.
let detail_SECOND:        i64 = 1000000000;
let STRUDEL_CALL_TIMEOUT: i64 = 10 * 1000000000;
// Loading the bundle from the CDN, and starting Strudel with its sample maps, need the network.
let STRUDEL_LOAD_TIMEOUT:  i64 = 30 * 1000000000;
let STRUDEL_FRAME_TIMEOUT: i64 = 5 * 1000000000;
// How long a browser asked to close may take to exit before the application ends it.
let STRUDEL_CLOSE_GRACE: i64 = 3 * 1000000000;

let detail_SETUP_CALLS = 5;

type TargetId = u8[..64];

struct StrudelPage {
    phase:      PagePhase = PagePhase.Off,
    target:     TargetId  = [],
    slot:       i64       = -1,
    generation: i64       = 0,
    // Setup replies still due, and when the glue must have said hello by.
    setup:     i64 = 0,
    loaded_by: i64 = 0,
    // The telemetry call in flight (0 for none), and the newest frame read from a reply.
    frame_call: i64            = 0,
    frame:      TelemetryFrame = TelemetryFrame { .. },
    fresh:      bool           = false,
    // The text playing (as last evaluated without error), the text being evaluated, and one waiting for the page to
    // be ready: each `[at, at + len)` of `StrudelBrowser.texts`, with the document line it starts at.
    current_at:    i64  = 0,
    current_len:   i64  = 0,
    current_first: i64  = 1,
    pending_at:    i64  = 0,
    pending_len:   i64  = 0,
    pending_first: i64  = 1,
    queued:        bool = false,
    queued_at:     i64  = 0,
    queued_len:    i64  = 0,
    queued_first:  i64  = 1,
    // The document line of each pattern Strudel registered, in its order (0 when it could not be matched).
    labels: i32[..MAX_PATTERNS] = [],
    // Whether the log has said that some patterns could not be matched to their lines.
    unmatched_told: bool = false,
    // Sounds the sampler finished loading and not yet reported, and when the first of them was.
    loaded:       i64 = 0,
    loaded_since: i64 = 0,
}

root struct StrudelBrowser {
    phase: BrowserPhase     = BrowserPhase.Down,
    pages: StrudelPage[>..] = [],
    // The pages' texts (see StrudelPage), and the browser's name and version.
    texts:   u8[>..] = [],
    product: Line    = [],
    // Pages the browser opened by itself, closed once one of Orpheo's exists.
    initial: TargetId[..8] = [],
    // The time of the latest pump, for the deadlines of calls made between pumps.
    now_ns: i64 = 0,
    // How many browsers were started.
    launches: i64 = 0,
    // While closing: when the application must end the browser if it has not exited by itself, and whether it has
    // been told to.
    closing_by: i64  = 0,
    ending:     bool = false,
    // Whether the log has said that the browser could not read a message.
    rejected_told: bool = false,
}

// The one browser of this program, and its protocol client. Globals: Goose keeps a root struct out of another one, and
// an optional reference to them in `Host` made the checker reject the app's terminal loop (it could not tell that the
// reference does not alias the loop's other values). Tests start over with `strudel_reset`.
var strudel_browser: StrudelBrowser = StrudelBrowser { .. };
var strudel_client:  cdp::Client    = cdp::Client { .. };

fn strudel_reset() {
    let b .= strudel_browser;
    b.phase = BrowserPhase.Down;
    b.pages.clear();
    b.texts.clear();
    b.product.clear();
    b.initial.clear();
    b.now_ns = 0;
    b.launches = 0;
    b.closing_by = 0;
    b.ending = false;
    b.rejected_told = false;
    let c .= strudel_client;
    cdp::reopen(c);
    cdp::clear_notes(c);
    c.next_id = 1;
    c.send_limit = cdp::SEND_LIMIT;
    c.receive_limit = cdp::RECEIVE_LIMIT;
}

fn strudel_caps() -> EngineCaps {
    // Each frame also carries a tap per pattern (`TelemetryFrame.taps`), which the Pattern level's sound panels read.
    return EngineCaps {
        name: line_of("strudel"), unit: EvalUnit.Document, tempo: true, dialect: Dialect.Strudel,
        telemetry: TelemetryCaps { clock: true, levels: true, stereo: true, spectrum: true, waveform: true, ranges: true,
                                   events: true, pitch: true, sounds: true, params: true, health: true,
                                   pattern_audio: true },
    };
}

// ---- small helpers ----

fn detail_tag(b: const StrudelBrowser&, page: i64, purpose: i64) -> i64 {
    let generation = if page >= 0 { b.pages[page].generation % detail_GENERATIONS } else { 0 };
    return ((page + 1) * detail_GENERATIONS + generation) * 64 + purpose;
}

// A new attempt for the page: replies to calls made before are ignored from now on.
fn detail_next_generation(b: StrudelBrowser&, page: i64) { b.pages[page].generation += 1; }

// A number the page reported, kept within `[low, high]`. Page code can replace the glue, so nothing it says is
// trusted to be in range.
fn detail_clamp(v: i64, low: i64, high: i64) -> i64 { return max(low, min(high, v)); }

fn detail_say(messages: EngineMessage[>..<]&, texts: u8[>..<]&, session: i64, event: EngineEvent,
              text: const u8[:] = "") {
    post(messages, texts, event, text);
    messages[messages.len - 1].session = session;
}

fn detail_page(b: StrudelBrowser&, session: i64) -> i64 {
    while b.pages.len <= session { b.pages.push(StrudelPage { .. }); }
    return session;
}

// True while a page exists or is being made.
fn detail_live(phase: PagePhase) -> bool {
    return match phase { Off => false, Failed => false, _ => true };
}

fn detail_text(b: const StrudelBrowser&, at: i64, len: i64) -> const u8[:] { return b.texts[at..at + len]; }

// Stores a text in the arena; the arena is rebuilt from the live texts once most of it is dead.
fn detail_store(b: StrudelBrowser&, text: const u8[:]) -> i64 {
    var live: i64 = 0;
    for p in b.pages { live += p.current_len + p.pending_len + (if p.queued { p.queued_len } else { 0 }); }
    if b.texts.len > 65536 && live * 2 < b.texts.len {
        var fresh: u8[>..] = [];
        for &p in b.pages {
            let c = fresh.len;
            fresh.append(b.texts[p.current_at..p.current_at + p.current_len]);
            p.current_at = c;
            let n = fresh.len;
            fresh.append(b.texts[p.pending_at..p.pending_at + p.pending_len]);
            p.pending_at = n;
            if p.queued {
                let q = fresh.len;
                fresh.append(b.texts[p.queued_at..p.queued_at + p.queued_len]);
                p.queued_at = q;
            }
        }
        b.texts.clear();
        b.texts.append(fresh[..]);
    }
    let at = b.texts.len;
    b.texts.append(text);
    return at;
}

fn detail_call(b: StrudelBrowser&, page: i64, purpose: i64, method: const u8[:], params: const u8[:],
               timeout: i64) -> i64 {
    let slot = if page >= 0 && purpose != detail_DO_CREATE && purpose != detail_DO_ATTACH && purpose != detail_DO_CLOSE {
        b.pages[page].slot
    } else { -1 };
    return cdp::call(strudel_client, method, params, slot, detail_tag(b, page, purpose), b.now_ns, timeout);
}

// A Runtime.evaluate of `expression` on a page, its value returned as JSON, awaited when it is a promise.
fn detail_evaluate(b: StrudelBrowser&, page: i64, purpose: i64, expression: const u8[:], timeout: i64) -> i64 {
    var params: u8[>..] = [];
    params.append("{\"expression\":");
    cdp::string(params, expression);
    params.append(",\"returnByValue\":true,\"awaitPromise\":true,\"userGesture\":true}");
    return detail_call(b, page, purpose, "Runtime.evaluate", params[..], timeout);
}

// ---- the browser ----

// True when the application should start the browser now.
fn strudel_launch_wanted(b: const StrudelBrowser&) -> bool { return b.phase == BrowserPhase.Wanted; }

// True while the browser runs or is being stopped.
fn strudel_running(b: const StrudelBrowser&) -> bool {
    return b.phase == BrowserPhase.Connecting || b.phase == BrowserPhase.Up || b.phase == BrowserPhase.Closing;
}

// True once every page is gone and the browser was asked to close: the application waits for it to exit.
fn strudel_closing(b: const StrudelBrowser&) -> bool { return b.phase == BrowserPhase.Closing; }

// True when the application must end the browser now: it was asked to close and has not exited in time, or it never
// answered at all. Every way into `Closing` ends here unless the browser exits first.
fn strudel_kill_wanted(b: const StrudelBrowser&) -> bool {
    return b.phase == BrowserPhase.Closing && !b.ending && b.now_ns >= b.closing_by;
}

// The application has ended the browser (or begun to): it reports the exit with `strudel_exited`.
fn strudel_ending(b: StrudelBrowser&) { b.ending = true; }

// Starts closing the browser: it is asked to close, and ended `grace` nanoseconds later if it has not exited.
fn detail_closing(b: StrudelBrowser&, grace: i64) {
    if b.phase == BrowserPhase.Closing {
        b.closing_by = min(b.closing_by, b.now_ns + grace);
        return;
    }
    b.phase = BrowserPhase.Closing;
    b.closing_by = b.now_ns + grace;
    if grace > 0 { detail_call(b, -1, detail_DO_BROWSER, "Browser.close", "", grace); }
}

// The application started the browser (or could not: `ok` false, and `why` says why).
fn strudel_launched(b: StrudelBrowser&, ok: bool, why: const u8[:], messages: EngineMessage[>..<]&, texts: u8[>..<]&) {
    if !ok {
        b.phase = BrowserPhase.Down;
        detail_fail_all(b, why, messages, texts);
        return;
    }
    b.launches += 1;
    b.closing_by = 0;
    b.ending = false;
    b.rejected_told = false;
    cdp::reopen(strudel_client);
    b.initial.clear();
    b.product.clear();
    b.phase = BrowserPhase.Connecting;
    // The first reply is the sign that the browser reads its pipe.
    // A cold start of a full browser on a busy machine can take many seconds.
    detail_call(b, -1, detail_DO_VERSION, "Browser.getVersion", "", STRUDEL_LOAD_TIMEOUT);
    detail_call(b, -1, detail_DO_TARGETS, "Target.getTargets", "", STRUDEL_CALL_TIMEOUT);
}

// Bytes the browser wrote, read at `now_ns`.
fn strudel_feed(b: StrudelBrowser&, bytes: const u8[:], now_ns: i64) {
    b.now_ns = now_ns;
    cdp::feed(strudel_client, bytes, now_ns);
}

// A line about the browser for every session waiting on it or using it (the start-up sweep of stale profiles says
// what it cleaned this way).
fn strudel_note(b: StrudelBrowser&, level: LogLevel, text: const u8[:], messages: EngineMessage[>..<]&,
                texts: u8[>..<]&) {
    for i in b.pages.len { if detail_live(b.pages[i].phase) { detail_say(messages, texts, i, EngineEvent.Log { level }, text); } }
}

// The browser exited or its pipe closed: every page it had has failed.
fn strudel_exited(b: StrudelBrowser&, why: const u8[:], messages: EngineMessage[>..<]&, texts: u8[>..<]&) {
    let expected = b.phase == BrowserPhase.Closing;
    cdp::shut(strudel_client, why);
    b.phase = BrowserPhase.Down;
    b.closing_by = 0;
    b.ending = false;
    if !expected { detail_fail_all(b, why, messages, texts); }
    // Pages that were waiting for a browser start a new one.
    for p in b.pages { if p.phase == PagePhase.Waiting { b.phase = BrowserPhase.Wanted; } }
}

// Asks the browser to close (Orpheo quits). The application waits for it to exit, and ends it after a grace period.
fn strudel_quit(b: StrudelBrowser&) {
    for i in b.pages.len {
        if detail_live(b.pages[i].phase) {
            b.pages[i].phase = PagePhase.Off;
            detail_next_generation(b, i);
        }
    }
    if b.phase == BrowserPhase.Connecting || b.phase == BrowserPhase.Up {
        detail_closing(b, STRUDEL_CLOSE_GRACE);
    } else if b.phase == BrowserPhase.Wanted {
        b.phase = BrowserPhase.Down;
    }
}

fn detail_fail_all(b: StrudelBrowser&, why: const u8[:], messages: EngineMessage[>..<]&, texts: u8[>..<]&) {
    for i in b.pages.len { if detail_live(b.pages[i].phase) { detail_fail(b, i, why, messages, texts); } }
}

// Closes the browser once no page needs it.
fn detail_maybe_close(b: StrudelBrowser&) {
    if b.phase != BrowserPhase.Up && b.phase != BrowserPhase.Connecting { return; }
    for p in b.pages { if detail_live(p.phase) { return; } }
    detail_closing(b, STRUDEL_CLOSE_GRACE);
}

// ---- pages ----

// A page has failed: it is closed (which also ends a hung renderer), and its session hears why.
fn detail_fail(b: StrudelBrowser&, page: i64, why: const u8[:], messages: EngineMessage[>..<]&, texts: u8[>..<]&) {
    let p .= b.pages[page];
    if !detail_live(p.phase) { return; }
    p.phase = PagePhase.Failed;
    p.generation += 1;
    p.loaded = 0;
    p.queued = false;
    p.frame_call = 0;
    p.fresh = false;
    if p.slot >= 0 { cdp::forget(strudel_client, p.slot, "the page was closed"); }
    p.slot = -1;
    if p.target.len > 0 && strudel_running(b) && b.phase != BrowserPhase.Closing {
        detail_close_target(b, page);
    }
    p.target.clear();
    detail_say(messages, texts, page, EngineEvent.Status { EngineStatus.Failed });
    detail_say(messages, texts, page, EngineEvent.Log { LogLevel.Error },
               str("Strudel stopped: ", why, ". Press F2 to start it again."));
    detail_maybe_close(b);
}

fn detail_close_target(b: StrudelBrowser&, page: i64) {
    var target: TargetId = [];
    target.append(b.pages[page].target[..]);
    detail_close_target_id(b, target[..]);
}

// Closes a target; the reply is not needed.
fn detail_close_target_id(b: StrudelBrowser&, target: const u8[:]) {
    var params: u8[>..] = [];
    params.append("{\"targetId\":");
    cdp::string(params, target);
    params.push('}');
    cdp::call(strudel_client, "Target.closeTarget", params[..], -1, detail_tag(b, -1, detail_DO_CLOSE), b.now_ns,
              STRUDEL_CALL_TIMEOUT);
}

fn detail_create(b: StrudelBrowser&, page: i64) {
    b.pages[page].phase = PagePhase.Creating;
    detail_call(b, page, detail_DO_CREATE, "Target.createTarget", "{\"url\":\"about:blank\"}", STRUDEL_CALL_TIMEOUT);
}

fn detail_start(b: StrudelBrowser&, page: i64, messages: EngineMessage[>..<]&, texts: u8[>..<]&) {
    let p .= b.pages[page];
    if detail_live(p.phase) { return; }
    p.phase = PagePhase.Waiting;
    p.generation += 1;
    p.unmatched_told = false;
    p.target.clear();
    p.slot = -1;
    p.labels.clear();
    p.current_len = 0;
    p.pending_len = 0;
    p.frame = TelemetryFrame { seq: p.frame.seq, .. };
    detail_say(messages, texts, page, EngineEvent.Status { EngineStatus.Starting });
    match b.phase {
        Down => { b.phase = BrowserPhase.Wanted; },
        Up => { detail_create(b, page); },
        // Connecting: the page is made once the browser answers. Closing: once it has exited, a new one starts.
        _ => {},
    }
}

fn detail_stop(b: StrudelBrowser&, page: i64, messages: EngineMessage[>..<]&, texts: u8[>..<]&) {
    let p .= b.pages[page];
    if p.phase == PagePhase.Off || p.phase == PagePhase.Failed {
        p.phase = PagePhase.Off;
        detail_say(messages, texts, page, EngineEvent.Status { EngineStatus.Stopped });
        return;
    }
    if p.slot >= 0 { cdp::forget(strudel_client, p.slot, "the page was stopped"); }
    if p.target.len > 0 && strudel_running(b) && b.phase != BrowserPhase.Closing { detail_close_target(b, page); }
    p.phase = PagePhase.Off;
    p.generation += 1;
    p.loaded = 0;
    p.slot = -1;
    p.target.clear();
    p.queued = false;
    p.frame_call = 0;
    p.fresh = false;
    detail_say(messages, texts, page, EngineEvent.Status { EngineStatus.Stopped });
    detail_maybe_close(b);
}

// The page's own session is attached: enable what is needed, intercept the made-up origin and go there.
fn detail_prepare(b: StrudelBrowser&, page: i64) {
    b.pages[page].phase = PagePhase.Loading;
    b.pages[page].setup = detail_SETUP_CALLS;
    b.pages[page].loaded_by = b.now_ns + STRUDEL_LOAD_TIMEOUT;
    detail_call(b, page, detail_DO_SETUP, "Inspector.enable", "", STRUDEL_CALL_TIMEOUT);
    // Runtime events are needed for the binding's calls to be delivered at all.
    detail_call(b, page, detail_DO_SETUP, "Runtime.enable", "", STRUDEL_CALL_TIMEOUT);
    detail_call(b, page, detail_DO_SETUP, "Runtime.addBinding", "{\"name\":\"orpheoEmit\"}", STRUDEL_CALL_TIMEOUT);
    var fetch: u8[>..] = [];
    fetch.append("{\"patterns\":[{\"urlPattern\":");
    cdp::string(fetch, STRUDEL_HOST_PATTERN);
    fetch.append(",\"requestStage\":\"Request\"}]}");
    detail_call(b, page, detail_DO_SETUP, "Fetch.enable", fetch[..], STRUDEL_CALL_TIMEOUT);
    var navigate: u8[>..] = [];
    navigate.append("{\"url\":");
    cdp::string(navigate, STRUDEL_HOST_URL);
    navigate.push('}');
    detail_call(b, page, detail_DO_SETUP, "Page.navigate", navigate[..], STRUDEL_LOAD_TIMEOUT);
}

// Answers a request the page made to the made-up origin: the host page, or 404 for anything else (a favicon).
fn detail_fulfill(b: StrudelBrowser&, page: i64, params: const u8[:]) {
    var params_out: u8[>..] = [];
    params_out.append("{\"requestId\":");
    cdp::string(params_out, cdp::string_member(params, "requestId"));
    let url = cdp::string_member(cdp::member_text(params, "request"), "url");
    if url == STRUDEL_HOST_URL {
        var html: u8[>..] = [];
        strudel_host_page(html);
        params_out.append(",\"responseCode\":200,\"responseHeaders\":[{\"name\":\"Content-Type\",\"value\":\"text/html; charset=utf-8\"},{\"name\":\"Cache-Control\",\"value\":\"no-store\"}],\"body\":\"");
        base64::encode(params_out, html[..]);
        params_out.append("\"}");
    } else {
        params_out.append(",\"responseCode\":404,\"responseHeaders\":[],\"body\":\"\"}");
    }
    detail_call(b, page, detail_DO_FULFILL, "Fetch.fulfillRequest", params_out[..], STRUDEL_CALL_TIMEOUT);
}

fn detail_init(b: StrudelBrowser&, page: i64) {
    b.pages[page].phase = PagePhase.Starting;
    var expression: u8[>..] = [];
    expression.append("orpheo.init({\"samples\":");
    expression.append(STRUDEL_SAMPLE_MAPS);
    expression.append(",\"aliasBank\":");
    cdp::string(expression, STRUDEL_ALIAS_BANK);
    expression.append("})");
    detail_evaluate(b, page, detail_DO_INIT, expression[..], STRUDEL_LOAD_TIMEOUT);
}

fn detail_send_evaluate(b: StrudelBrowser&, page: i64, text: const u8[:], first_line: i64) {
    let at = detail_store(b, text);
    b.pages[page].pending_at = at;
    b.pages[page].pending_len = text.len;
    b.pages[page].pending_first = first_line;
    var expression: u8[>..] = [];
    expression.append("orpheo.evaluate(");
    cdp::string(expression, text);
    expression.push(')');
    detail_evaluate(b, page, detail_DO_EVALUATE, expression[..], STRUDEL_LOAD_TIMEOUT);
}

// The index of the first byte of `text` that is not part of valid UTF-8 (no overlong forms, surrogates or values
// past U+10FFFF), or -1 when it is all valid.
fn strudel_bad_utf8(text: const u8[:]) -> i64 {
    var i = 0;
    while i < text.len {
        let c = text[i];
        if c < 0x80 { i += 1; continue; }
        var size = 0;
        var low:  u8 = 0x80;
        var high: u8 = 0xbf;
        if c >= 0xc2 && c <= 0xdf { size = 2; }
        else if c == 0xe0 { size = 3; low = 0xa0; }
        else if c == 0xed { size = 3; high = 0x9f; }
        else if c >= 0xe1 && c <= 0xef { size = 3; }
        else if c == 0xf0 { size = 4; low = 0x90; }
        else if c >= 0xf1 && c <= 0xf3 { size = 4; }
        else if c == 0xf4 { size = 4; high = 0x8f; }
        else { return i; }
        if i + size > text.len { return i; }
        if text[i + 1] < low || text[i + 1] > high { return i; }
        var k = 2;
        while k < size {
            if text[i + k] < 0x80 || text[i + k] > 0xbf { return i; }
            k += 1;
        }
        i += size;
    }
    return -1;
}

// ---- the seam ----

// Hands a request to the page of `session`. What the engine reports comes back through `strudel_pump`.
fn strudel_send(b: StrudelBrowser&, session: i64, request: EngineRequest, text: const u8[:],
                messages: EngineMessage[>..<]&, texts: u8[>..<]&) {
    let page = detail_page(b, session);
    match request {
        Start => { detail_start(b, page, messages, texts); },
        Stop => { detail_stop(b, page, messages, texts); },
        Evaluate e => {
            // The browser cannot read a message that is not UTF-8 and answers without saying which call it was.
            let bad = strudel_bad_utf8(text);
            if bad >= 0 {
                var line = e.first_line;
                for i in bad { if text[i] == '\n' { line += 1; } }
                detail_say(messages, texts, page, EngineEvent.EvalError { line, line },
                           "this file is not valid UTF-8 here, so it was not sent to Strudel");
                return;
            }
            let phase = b.pages[page].phase;
            if phase == PagePhase.Ready {
                detail_send_evaluate(b, page, text, e.first_line);
            } else if detail_live(phase) {
                // Starting: evaluated once the page is ready; a later evaluation replaces this one.
                let at = detail_store(b, text);
                let p .= b.pages[page];
                p.queued = true;
                p.queued_at = at;
                p.queued_len = text.len;
                p.queued_first = e.first_line;
                detail_say(messages, texts, page, EngineEvent.Log { LogLevel.Info },
                           "the Strudel engine is starting; this will play once it is ready");
            } else {
                detail_say(messages, texts, page, EngineEvent.Log { LogLevel.Warning },
                           "the Strudel engine is not running: press F2 to start it");
            }
        },
        Hush => {
            if b.pages[page].phase == PagePhase.Ready {
                detail_evaluate(b, page, detail_DO_HUSH, "orpheo.hush()", STRUDEL_CALL_TIMEOUT);
            } else {
                b.pages[page].queued = false;
            }
        },
        SetTempo t => {
            if !(t.bpm > 0.0 && t.bpm < 1000.0) {
                detail_say(messages, texts, page, EngineEvent.Log { LogLevel.Error }, "tempo must be between 0 and 1000 bpm");
                return;
            }
            if b.pages[page].phase != PagePhase.Ready {
                detail_say(messages, texts, page, EngineEvent.Log { LogLevel.Warning },
                           "the Strudel engine is not running: press F2 to start it");
                return;
            }
            // A cycle is four beats, as in Strudel's own setcpm(bpm / 4).
            var expression: u8[>..] = [];
            expression.append("orpheo.setCps(");
            json::format_number(expression, t.bpm / 240.0);
            expression.push(')');
            detail_evaluate(b, page, detail_DO_TEMPO, expression[..], STRUDEL_CALL_TIMEOUT);
        },
    }
}

// Asks the page of `session` for a telemetry frame, unless one is already on its way: a frame is asked for only when
// the last has arrived, so a slow page is never flooded.
fn strudel_poll(b: StrudelBrowser&, session: i64) {
    if session >= b.pages.len || b.pages[session].phase != PagePhase.Ready || b.pages[session].frame_call != 0 { return; }
    let id = detail_call(b, session, detail_DO_FRAME, "Runtime.evaluate",
                         "{\"expression\":\"orpheo.frame()\",\"returnByValue\":true}", STRUDEL_FRAME_TIMEOUT);
    b.pages[session].frame_call = id;
}

// Copies the newest frame of `session` into `frame` when one arrived since the last copy.
fn strudel_take(b: StrudelBrowser&, session: i64, frame: TelemetryFrame&) -> bool {
    if session >= b.pages.len || !b.pages[session].fresh { return false; }
    b.pages[session].fresh = false;
    frame = b.pages[session].frame;
    return true;
}

// True when some page has a frame not taken yet.
fn strudel_fresh(b: const StrudelBrowser&) -> bool {
    for p in b.pages { if p.fresh { return true; } }
    return false;
}

// The soonest time the pump has something to do without input: a call's deadline or a page's load deadline; 0 for
// none.
fn strudel_deadline(b: const StrudelBrowser&) -> i64 {
    var soonest = cdp::next_deadline(strudel_client);
    for p in b.pages {
        if p.phase == PagePhase.Loading && (soonest == 0 || p.loaded_by < soonest) { soonest = p.loaded_by; }
        let report = p.loaded_since + detail_LOADED_EVERY;
        if p.loaded > 0 && (soonest == 0 || report < soonest) { soonest = report; }
    }
    if b.phase == BrowserPhase.Closing && !b.ending && (soonest == 0 || b.closing_by < soonest) { soonest = b.closing_by; }
    return soonest;
}

// Reads everything the browser said since the last pump, and fails what missed its deadline. Engine events go to
// `messages`; new telemetry waits in the pages for `strudel_take`.
fn strudel_pump(b: StrudelBrowser&, now_ns: i64, messages: EngineMessage[>..<]&, texts: u8[>..<]&) {
    b.now_ns = now_ns;
    cdp::expire(strudel_client, now_ns);
    for i in b.pages.len {
        if b.pages[i].phase == PagePhase.Loading && now_ns >= b.pages[i].loaded_by {
            detail_fail(b, i, str("Strudel did not load in ", STRUDEL_LOAD_TIMEOUT / detail_SECOND, " seconds. It is fetched from ",
                                  "cdn.jsdelivr.net each time the engine starts, so Orpheo needs network access to it")[..],
                        messages, texts);
        }
    }
    for i in b.pages.len {
        if b.pages[i].loaded > 0 && now_ns - b.pages[i].loaded_since >= detail_LOADED_EVERY {
            detail_report_loaded(b, i, messages, texts);
        }
    }
    // Handling a note can make calls, which can add notes (a call on a gone session fails at once): take them in turn.
    var done = 0;
    while done < strudel_client.notes.len {
        let note = strudel_client.notes[done];
        var method: u8[>..] = [];
        method.append(cdp::note_method(strudel_client, note));
        var body: u8[>..] = [];
        body.append(cdp::note_body(strudel_client, note));
        done += 1;
        detail_note(b, note, method[..], body[..], messages, texts);
    }
    cdp::clear_notes(strudel_client);
}

fn detail_page_of_tag(b: const StrudelBrowser&, tag: i64) -> i64 {
    let page = tag / 64 / detail_GENERATIONS - 1;
    return if page < b.pages.len { page } else { -1 };
}

// True when a reply's tag belongs to the page's current attempt.
fn detail_current(b: const StrudelBrowser&, page: i64, tag: i64) -> bool {
    return (tag / 64) % detail_GENERATIONS == b.pages[page].generation % detail_GENERATIONS;
}

fn detail_page_of_slot(b: const StrudelBrowser&, slot: i64) -> i64 {
    if slot < 0 { return -1; }
    for i in b.pages.len { if b.pages[i].slot == slot && detail_live(b.pages[i].phase) { return i; } }
    return -1;
}

fn detail_note(b: StrudelBrowser&, note: cdp::Note, method: const u8[:], body: const u8[:],
               messages: EngineMessage[>..<]&, texts: u8[>..<]&) {
    match note.kind {
        Event => { detail_event(b, note.session, method, body, messages, texts); },
        Malformed => {
            // The browser could not read a message from Orpheo; which call it was cannot be told, so nothing fails here
            // (that call meets its own deadline). Said once per browser.
            if note.code == -32700 && !b.rejected_told {
                b.rejected_told = true;
                for i in b.pages.len {
                    if detail_live(b.pages[i].phase) {
                        detail_say(messages, texts, i, EngineEvent.Log { LogLevel.Error },
                                   str("the browser rejected a message from Orpheo: ", body)[..]);
                    }
                }
            }
        },
        Oversized => {},
        _ => { detail_answer(b, note, method, body, messages, texts); },
    }
}

// A reply, an error reply, a timeout or a call that was lost.
fn detail_answer(b: StrudelBrowser&, note: cdp::Note, method: const u8[:], body: const u8[:],
                 messages: EngineMessage[>..<]&, texts: u8[>..<]&) {
    let purpose = note.tag % 64;
    let page = detail_page_of_tag(b, note.tag);
    let ok = note.kind == cdp::Kind.Reply;
    if page < 0 {
        detail_browser_answer(b, purpose, ok, note.kind, method, body, messages, texts);
        return;
    }
    let phase = b.pages[page].phase;
    if purpose == detail_DO_CLOSE { return; }
    if purpose == detail_DO_FRAME && b.pages[page].frame_call == note.id { b.pages[page].frame_call = 0; }
    if !detail_current(b, page, note.tag) {
        // A reply for an earlier attempt of this page (it was stopped, or failed, while the call was out). A page made
        // for it is closed; anything else it says is ignored.
        if purpose == detail_DO_CREATE && ok {
            let target = cdp::string_member(body, "targetId");
            if target.len > 0 && target.len <= 64 { detail_close_target_id(b, target); }
        }
        return;
    }
    if !detail_live(phase) { return; }
    if !ok {
        var why: u8[>..] = [];
        match note.kind {
            Timeout => { format(why, "the page stopped answering (", method, " took longer than its deadline)"); },
            Error => {
                format(why, method, " failed: ", body);
            },
            _ => { why.append(body); },
        }
        detail_fail(b, page, why[..], messages, texts);
        return;
    }
    match purpose {
        detail_DO_CREATE => {
            let target = cdp::string_member(body, "targetId");
            b.pages[page].target.clear();
            b.pages[page].target.append(target[..min(target.len, 64)]);
            b.pages[page].phase = PagePhase.Attaching;
            var params: u8[>..] = [];
            params.append("{\"targetId\":");
            cdp::string(params, target);
            params.append(",\"flatten\":true}");
            detail_call(b, page, detail_DO_ATTACH, "Target.attachToTarget", params[..], STRUDEL_CALL_TIMEOUT);
            // The browser's own first page is not needed once one of Orpheo's exists.
            var initial: TargetId[..8] = b.initial;
            b.initial.clear();
            for t in initial { detail_close_target_id(b, t[..]); }
        },
        detail_DO_ATTACH => {
            b.pages[page].slot = cdp::adopt(strudel_client, cdp::string_member(body, "sessionId"));
            detail_prepare(b, page);
        },
        detail_DO_SETUP => { b.pages[page].setup -= 1; },
        detail_DO_FULFILL => {},
        detail_DO_INIT => { detail_initialised(b, page, body, messages, texts); },
        detail_DO_EVALUATE => { detail_evaluated(b, page, body, messages, texts); },
        detail_DO_HUSH => { detail_say(messages, texts, page, EngineEvent.Log { LogLevel.Info }, "hush"); },
        detail_DO_TEMPO => {
            var problem: u8[>..] = [];
            let value, good = cdp::evaluated(body, problem);
            if !good {
                detail_say(messages, texts, page, EngineEvent.Log { LogLevel.Error }, problem[..]);
                return;
            }
            var r = json::reader(cdp::member_text(value, "cps"));
            let cps = json::read_number(r);
            detail_say(messages, texts, page, EngineEvent.Tempo { cps * 240.0 });
            detail_say(messages, texts, page, EngineEvent.Log { LogLevel.Info }, str("tempo ", cps * 240.0, " bpm")[..]);
        },
        detail_DO_FRAME => {
            var problem: u8[>..] = [];
            let value, good = cdp::evaluated(body, problem);
            if !good { return; }
            detail_read_frame(b, page, value, note.rtt_ns);
        },
        _ => {},
    }
}

fn detail_browser_answer(b: StrudelBrowser&, purpose: i64, ok: bool, kind: cdp::Kind, method: const u8[:],
                         body: const u8[:], messages: EngineMessage[>..<]&, texts: u8[>..<]&) {
    if purpose == detail_DO_VERSION {
        if !ok {
            if b.phase == BrowserPhase.Connecting {
                // It will not answer `Browser.close` either: it is ended at once.
                detail_closing(b, 0);
                var why: u8[>..] = [];
                if kind == cdp::Kind.Timeout {
                    format(why, "the browser did not answer on its DevTools pipe within ", STRUDEL_LOAD_TIMEOUT / detail_SECOND,
                           " seconds. A launcher script or a snap wrapper may not pass the pipe on: name the browser's ",
                           "own program with --browser or ORPHEO_BROWSER");
                } else {
                    format(why, "the browser did not answer on its DevTools pipe (", body, ")");
                }
                detail_fail_all(b, why[..], messages, texts);
            }
            return;
        }
        set(b.product, cdp::string_member(body, "product"));
        if b.phase != BrowserPhase.Connecting { return; }
        b.phase = BrowserPhase.Up;
        // Pages a page opens (window.open) are not Orpheo's: they are closed as they appear (`detail_foreign`).
        detail_call(b, -1, detail_DO_DISCOVER, "Target.setDiscoverTargets", "{\"discover\":true}", STRUDEL_CALL_TIMEOUT);
        for i in b.pages.len { if b.pages[i].phase == PagePhase.Waiting { detail_create(b, i); } }
        detail_maybe_close(b);
    } else if purpose == detail_DO_BROWSER && !ok {
        // `Browser.close` got no answer: the browser is ended now rather than at the end of its grace.
        if b.phase == BrowserPhase.Closing { b.closing_by = b.now_ns; }
    } else if purpose == detail_DO_TARGETS && ok {
        // The page the browser opened by itself.
        var r = json::reader(cdp::member_text(body, "targetInfos"));
        var scratch: u8[>..] = [];
        json::each_element(r) {
            var id: TargetId = [];
            var page = false;
            json::each_member(r) { key =>
                if key == "targetId" { let t = json::read_string(r, scratch); id.append(t[..min(t.len, 64)]); }
                else if key == "type" { page = json::read_string(r, scratch) == "page"; }
                else { json::skip(r); }
            };
            if page && b.initial.len < 8 { b.initial.push(id); }
        };
    }
}

// The glue reported back, or Strudel started.
fn detail_initialised(b: StrudelBrowser&, page: i64, body: const u8[:], messages: EngineMessage[>..<]&,
                      texts: u8[>..<]&) {
    var problem: u8[>..] = [];
    let value, good = cdp::evaluated(body, problem);
    if !good {
        detail_fail(b, page, str("Strudel did not start: ", problem[..])[..], messages, texts);
        return;
    }
    var r = json::reader(cdp::member_text(value, "failed"));
    var scratch: u8[>..] = [];
    var failed:  u8[>..] = [];
    json::each_element(r) {
        if failed.len > 0 { failed.append(", "); }
        failed.append(json::read_string(r, scratch));
    };
    if failed.len > 0 {
        detail_say(messages, texts, page, EngineEvent.Log { LogLevel.Warning },
                   str("some sample collections could not be loaded, so their sounds are missing: ", failed[..])[..]);
    }
    b.pages[page].phase = PagePhase.Ready;
    detail_say(messages, texts, page, EngineEvent.Version, str("strudel ", STRUDEL_VERSION, " in ", b.product[..])[..]);
    detail_say(messages, texts, page, EngineEvent.Status { EngineStatus.Running });
    if b.pages[page].queued {
        b.pages[page].queued = false;
        var text: u8[>..] = [];
        let p = b.pages[page];
        text.append(detail_text(b, p.queued_at, p.queued_len));
        detail_send_evaluate(b, page, text[..], p.queued_first);
    }
}

// The expected Strudel label of a pattern Orpheo found: `$`, a name, and `_` in front when muted.
fn detail_label_name(span: const PatternSpan&, out: u8[>..]&) {
    if span.muted { out.push('_'); }
    if span.name.len == 0 { out.push('$'); } else { out.append(span.name[..]); }
}

fn detail_evaluated(b: StrudelBrowser&, page: i64, body: const u8[:], messages: EngineMessage[>..<]&,
                    texts: u8[>..<]&) {
    var problem: u8[>..] = [];
    let value, good = cdp::evaluated(body, problem);
    if !good {
        detail_say(messages, texts, page, EngineEvent.Log { LogLevel.Error },
                   str("the engine could not evaluate: ", problem[..])[..]);
        return;
    }
    var r = json::reader(value);
    var scratch: u8[>..] = [];
    var ok = false;
    var message: u8[>..] = [];
    var line:    i64     = 0;
    var names:   u8[>..] = [];
    var count:   i64     = 0;
    // The source positions (UTF-16 units) of each registered pattern's events, as `[pattern, unit]` pairs.
    var locations: i64[>..] = [];
    json::each_member(r) { key =>
        if key == "ok" { ok = json::read_bool(r); }
        else if key == "labels" {
            json::each_element(r) {
                names.append(json::read_string(r, scratch));
                names.push('\n');
                count += 1;
            };
        } else if key == "locs" {
            var k: i64 = 0;
            json::each_element(r) {
                var n = 0;
                json::each_element(r) {
                    let unit = json::read_int(r);
                    if n < 16 && k < MAX_PATTERNS {
                        locations.push(k);
                        locations.push(unit);
                    }
                    n += 1;
                };
                k += 1;
            };
        } else if key == "error" {
            json::each_member(r) { inner =>
                if inner == "message" { message.append(json::read_string(r, scratch)); }
                else if inner == "line" { line = json::read_int(r); }
                else { json::skip(r); }
            };
        } else { json::skip(r); }
    };
    if !json::finish(r) {
        detail_say(messages, texts, page, EngineEvent.Log { LogLevel.Error }, "the engine's answer could not be read");
        return;
    }
    let p = b.pages[page];
    let pending = detail_text(b, p.pending_at, p.pending_len);
    if !ok {
        // The pattern that played before goes on playing, as in Strudel, and keeps its labels.
        var lines: i64 = 1;
        for c in pending { if c == '\n' { lines += 1; } }
        if line > 0 && line <= lines {
            let at = line + p.pending_first - 1;
            detail_say(messages, texts, page, EngineEvent.EvalError { at, at }, message[..]);
        } else {
            detail_say(messages, texts, page, EngineEvent.Log { LogLevel.Error }, str("evaluation failed: ", message[..])[..]);
        }
        return;
    }
    // The text now playing, and which document line made each pattern Strudel registered.
    b.pages[page].current_at = p.pending_at;
    b.pages[page].current_len = p.pending_len;
    b.pages[page].current_first = p.pending_first;
    b.pages[page].pending_len = 0;
    var labels: i32[..MAX_PATTERNS] = [];
    let unmatched = strudel_attribute(pending, p.pending_first, names[..], count, locations[..], labels);
    b.pages[page].labels = labels;
    if unmatched && !b.pages[page].unmatched_told {
        b.pages[page].unmatched_told = true;
        detail_say(messages, texts, page, EngineEvent.Log { LogLevel.Info },
                   "some patterns could not be matched to their lines, so their events and levels are not shown against a pattern");
    }
}

// Which document line made each pattern Strudel registered: `labels[k]` for the `k`-th registration, 0 when it cannot
// be told for sure. `names` holds each registration's label, one per line; `locations` holds `[k, unit]` pairs, the
// source positions (UTF-16 units into `text`) of pattern `k`'s events. Returns true when some registration was left
// without a line.
//
// An event must never be shown against the wrong pattern, so a registration gets a line only on good evidence:
//   - by position: every position of its events that lies in a pattern Orpheo found lies in the same one, whose label
//     is its label, and no other registration claims that pattern that way; and that pattern is the same in order
//     among the patterns found with that label as the registration is among the registrations with it (the n-th
//     `$:` found for the n-th `$` registered), since a pattern built from a constant written inside another
//     pattern's lines points there;
//   - by order: when there is no such evidence, and the registrations match the patterns found one for one, in count
//     and in every label.
// When the two disagree it gets none. Code that registers patterns elsewhere (`.p()` on a constant, a label inside a
// block or a loop) shifts the order, which the count or a label then gives away.
fn strudel_attribute(text: const u8[:], first_line: i64, names: const u8[:], count: i64, locations: const i64[:],
                     labels: i32[..MAX_PATTERNS]&) -> bool {
    labels.clear();
    var spans: PatternSpan[..MAX_PATTERNS] = [];
    let total = scan_patterns(Dialect.Strudel, text, spans);
    let n = min(count, MAX_PATTERNS);
    // Each registration's label, and whether the order matches the scan one for one.
    var by_order = count == total && total <= MAX_PATTERNS;
    var k:       i64                  = 0;
    var matches: bool[..MAX_PATTERNS] = [];
    each_split(names, '\n') {
        if k < n {
            var expected: u8[>..] = [];
            if k < spans.len { detail_label_name(spans[k], expected); }
            let same = k < spans.len && expected[..] == it;
            matches.push(same);
            if !same { by_order = false; }
        }
        k += 1;
    };
    while matches.len < n { matches.push(false); by_order = false; }
    // By position: -1 for no evidence, -2 for evidence that points two ways, else the pattern's index.
    var claim: i64[..MAX_PATTERNS] = [];
    for i in n { claim.push(-1); }
    var i = 0;
    while i + 1 < locations.len {
        let owner = locations[i];
        let unit = detail_clamp(locations[i + 1], 0, text.len * 2);
        i += 2;
        if owner < 0 || owner >= n || claim[owner] == -2 { continue; }
        let at = strudel_byte(text, unit);
        var found = -1;
        for s in spans.len { if at >= spans[s].start && at < spans[s].end { found = s; } }
        if found < 0 { continue; }
        if claim[owner] == -1 { claim[owner] = found; } else if claim[owner] != found { claim[owner] = -2; }
    }
    var refused:     bool[..MAX_PATTERNS] = [];
    var contradicts: bool[..MAX_PATTERNS] = [];
    for j in n {
        refused.push(false);
        contradicts.push(false);
        if claim[j] < 0 { continue; }
        // Its label must be the pattern's own, and no other registration may claim the same pattern.
        var expected: u8[>..] = [];
        detail_label_name(spans[claim[j]], expected);
        var name: u8[>..] = [];
        var m = 0;
        // Its index among the registrations with its label.
        var among = 0;
        each_split(names, '\n') {
            if m == j { name.append(it); }
            m += 1;
        };
        m = 0;
        each_split(names, '\n') {
            if m < j && it == name[..] { among += 1; }
            m += 1;
        };
        // The claimed pattern's index among the patterns found with that label.
        var found_among = 0;
        for q in claim[j] {
            var other: u8[>..] = [];
            detail_label_name(spans[q], other);
            if other[..] == expected[..] { found_among += 1; }
        }
        var shared = false;
        for q in n { if q != j && claim[q] == claim[j] { shared = true; } }
        // A shared pattern is no evidence; a label or a place that does not fit contradicts the order.
        contradicts[j] = expected[..] != name[..] || among != found_among;
        refused[j] = contradicts[j] || shared;
    }
    for j in n { if refused[j] { claim[j] = -3; } }
    // A claim pointing two ways (-2) or shared with another registration is no evidence either way; one that
    // contradicts its label or its place leaves no line.
    var unmatched = false;
    for j in n {
        var line: i64 = 0;
        if claim[j] >= 0 {
            if !by_order || claim[j] == j { line = spans[claim[j]].first_line; }
        } else if by_order && !contradicts[j] {
            line = spans[j].first_line;
        }
        if line > 0 { labels.push((line + first_line - 1) as i32); } else {
            labels.push(0);
            unmatched = true;
        }
    }
    return unmatched;
}

// ---- events ----

fn detail_event(b: StrudelBrowser&, slot: i64, method: const u8[:], params: const u8[:], messages: EngineMessage[>..<]&,
                texts: u8[>..<]&) {
    if method == "Target.targetCreated" {
        detail_foreign(b, params);
        return;
    }
    if method == "Target.detachedFromTarget" {
        // The client has already forgotten the session; find the page by its target.
        let target = cdp::string_member(params, "targetId");
        for i in b.pages.len {
            if detail_live(b.pages[i].phase) && b.pages[i].target.len > 0 && b.pages[i].target[..] == target {
                b.pages[i].slot = -1;
                detail_fail(b, i, "the page was closed", messages, texts);
            }
        }
        return;
    }
    let page = detail_page_of_slot(b, slot);
    if page < 0 { return; }
    if method == "Runtime.bindingCalled" {
        if cdp::string_member(params, "name") != "orpheoEmit" { return; }
        var r = json::reader(cdp::member_text(params, "payload"));
        var scratch: u8[>..] = [];
        var payload: u8[>..] = [];
        payload.append(json::read_string(r, scratch));
        detail_glue_event(b, page, payload[..], messages, texts);
    } else if method == "Fetch.requestPaused" {
        detail_fulfill(b, page, params);
    } else if method == "Inspector.targetCrashed" {
        detail_fail(b, page, "the page crashed", messages, texts);
    } else if method == "Runtime.executionContextsCleared" {
        let phase = b.pages[page].phase;
        if phase == PagePhase.Starting || phase == PagePhase.Ready {
            detail_fail(b, page, "the page was reloaded, which loses Strudel's state", messages, texts);
        }
    }
}

// A target appeared. One that a page opened (it has an opener: `window.open`, with or without `noopener`) is closed at
// once; Orpheo's own pages and the browser's first page have none.
fn detail_foreign(b: StrudelBrowser&, params: const u8[:]) {
    let info = cdp::member_text(params, "targetInfo");
    if cdp::string_member(info, "openerId").len == 0 { return; }
    let target = cdp::string_member(info, "targetId");
    if target.len == 0 || target.len > 64 { return; }
    for p in b.pages { if p.target.len > 0 && p.target[..] == target { return; } }
    detail_close_target_id(b, target);
}

// What the glue pushed through the binding: its hello, Strudel's log lines, play and stop.
fn detail_glue_event(b: StrudelBrowser&, page: i64, payload: const u8[:], messages: EngineMessage[>..<]&,
                     texts: u8[>..<]&) {
    var r = json::reader(payload);
    var scratch: u8[>..] = [];
    var kind:    u8[>..] = [];
    var level:   u8[>..] = [];
    var message: u8[>..] = [];
    var version: i64     = 0;
    var strudel = false;
    json::each_member(r) { key =>
        if key == "type" { kind.append(json::read_string(r, scratch)); }
        else if key == "level" { level.append(json::read_string(r, scratch)); }
        else if key == "message" { message.append(json::read_string(r, scratch)); }
        else if key == "version" { version = json::read_int(r); }
        else if key == "strudel" { strudel = json::read_bool(r); }
        else { json::skip(r); }
    };
    if !json::finish(r) { return; }
    if kind[..] == "glue" {
        if b.pages[page].phase != PagePhase.Loading { return; }
        if !strudel {
            detail_fail(b, page, str("its bundle could not be loaded from cdn.jsdelivr.net, where Orpheo fetches it ",
                                     "each time the engine starts (check the network; ", STRUDEL_BUNDLE, ")")[..],
                        messages, texts);
        } else if version != STRUDEL_GLUE_VERSION {
            detail_fail(b, page, str("the page's glue is version ", version, ", not ", STRUDEL_GLUE_VERSION)[..], messages,
                        texts);
        } else {
            detail_init(b, page);
        }
    } else if kind[..] == "log" {
        // An evaluation error comes back as the evaluation's result, with its line; Strudel's own copy is dropped.
        if starts_with(message[..], "[eval] error:") { return; }
        if level[..] == "info" && starts_with(message[..], detail_SAMPLER_LOAD) {
            if find(message[..], "... done!") >= 0 {
                let p .= b.pages[page];
                if p.loaded == 0 { p.loaded_since = b.now_ns; }
                p.loaded += 1;
            }
            return;
        }
        // Start-up chatter from Strudel's own console says nothing the screen does not show.
        for quiet in detail_CHATTER { if find(message[..], quiet) >= 0 && message.len < 64 { return; } }
        var l = if level[..] == "error" { LogLevel.Error } else if level[..] == "warning" { LogLevel.Warning }
            else { LogLevel.Info };
        // A sound that is slow to load the first time is expected, not something to act on.
        if l == LogLevel.Warning && starts_with(message[..], "[sampler]") && find(message[..], "took too long") >= 0 { l = LogLevel.Info; }
        detail_say(messages, texts, page, EngineEvent.Log { l }, message[..]);
    }
}

// ---- telemetry ----

// The sampler's progress lines ("load sound ..", "... done! loaded ..."), two per sound, are summed into one line a
// second (`detail_report_loaded`); its warnings and errors are shown as they come.
let detail_SAMPLER_LOAD = "[sampler] load sound ";
// Matched anywhere in the line; the audio library's own name stays out of the executable (tools/release.py).
let detail_CHATTER = ["] AudioWorklets loaded", "] ready", "[cyclist] start", "[cyclist] stop", "[eval] code updated"];
let detail_LOADED_EVERY: i64 = 1000000000;

fn detail_report_loaded(b: StrudelBrowser&, page: i64, messages: EngineMessage[>..<]&, texts: u8[>..<]&) {
    let n = b.pages[page].loaded;
    b.pages[page].loaded = 0;
    b.pages[page].loaded_since = 0;
    if n == 0 { return; }
    detail_say(messages, texts, page, EngineEvent.Log { LogLevel.Info },
               str("[sampler] loaded ", n, if n == 1 { " sound" } else { " sounds" })[..]);
}

// Line (1-based) and byte column of the character `unit` UTF-16 units into `text`: the positions Strudel reports.
fn strudel_position(text: const u8[:], unit: i64) -> i64, i64 {
    var line = 1;
    var line_start = 0;
    var units = 0;
    var i = 0;
    while i < text.len && units < unit {
        let c = text[i];
        let size = if c < 0x80 { 1 } else if c < 0xe0 { 2 } else if c < 0xf0 { 3 } else { 4 };
        if c == '\n' {
            line += 1;
            line_start = i + 1;
        }
        units += if size == 4 { 2 } else { 1 };
        i = min(text.len, i + size);
    }
    return line, i - line_start;
}

// The byte of `text` at `unit` UTF-16 units: where the character there starts.
fn strudel_byte(text: const u8[:], unit: i64) -> i64 {
    var units = 0;
    var i = 0;
    while i < text.len && units < unit {
        let c = text[i];
        let size = if c < 0x80 { 1 } else if c < 0xe0 { 2 } else if c < 0xf0 { 3 } else { 4 };
        units += if size == 4 { 2 } else { 1 };
        i = min(text.len, i + size);
    }
    return i;
}

fn detail_label_line(p: const StrudelPage&, k: i64) -> i32 {
    return if k >= 0 && k < p.labels.len { p.labels[k] } else { 0 };
}

// Reads a frame from the glue's compact reply (see `orpheo.frame` in strudel_glue.goose) into the page.
fn detail_read_frame(b: StrudelBrowser&, page: i64, value: const u8[:], rtt_ns: i64) {
    let p = b.pages[page];
    let text = detail_text(b, p.current_at, p.current_len);
    var f = TelemetryFrame { seq: p.frame.seq + 1, time_ns: b.now_ns, channels: 2, band_count: MAX_BANDS, low_hz: 30.0,
                             high_hz: 16000.0, rtt_ms: (rtt_ns / 1000000.0) as f32, .. };
    var r = json::reader(value);
    var scratch:    u8[>..]   = [];
    var packed:     u8[>..]   = [];
    var sounds:     u8[>..]   = [];
    var sound_ends: i64[..64] = [];
    // Events name their sound by index into `s`, which may come after them: keep the indexes until the end.
    var event_sounds: i64[..MAX_EVENTS] = [];
    json::each_member(r) { key =>
        if key == "on" { f.running = json::read_bool(r); }
        else if key == "cps" { f.cps = json::read_number(r); }
        else if key == "c" { f.cycle = json::read_number(r); }
        else if key == "m" { f.memory_mb = json::read_number(r) as f32; }
        else if key == "w" { f.window_ms = json::read_number(r) as f32; }
        else if key == "l" {
            var n = 0;
            json::each_element(r) {
                let v = json::read_number(r) as f32;
                if n == 0 { f.peak[0] = v; } else if n == 1 { f.rms[0] = v; } else if n == 2 { f.peak[1] = v; }
                else if n == 3 { f.rms[1] = v; }
                n += 1;
            };
        } else if key == "a" {
            var text: u8[>..] = [];
            text.append(json::read_string(r, scratch));
            if !base64::decode(packed, text[..]) { packed.clear(); }
        } else if key == "s" {
            json::each_element(r) {
                sounds.append(json::read_string(r, scratch));
                if sound_ends.len < 64 { sound_ends.push(sounds.len); }
            };
        } else if key == "e" {
            json::each_element(r) { detail_read_event(r, p, f, event_sounds); };
        } else if key == "r" {
            json::each_element(r) {
                var v: i64[..3] = [];
                json::each_element(r) { if v.len < 3 { v.push(json::read_int(r)); } else { json::skip(r); } };
                if v.len == 3 && f.ranges.len < MAX_RANGES {
                    let line, start = strudel_position(text, v[0]);
                    let end_line, end = strudel_position(text, v[1]);
                    f.ranges.push(SoundingRange { line: (line + p.current_first - 1) as i32, start: start as i32,
                                                  end: (if end_line == line { end } else { start + 1 }) as i32,
                                                  pattern_line: detail_label_line(p, v[2]) });
                }
            };
        } else if key == "p" {
            json::each_element(r) { detail_read_tap(r, p, f); };
        } else { json::skip(r); }
    };
    if !json::finish(r) { return; }
    for i in f.events.len {
        let s = if i < event_sounds.len { event_sounds[i] } else { -1 };
        if s < 0 || s >= sound_ends.len { continue; }
        let from = if s == 0 { 0 } else { sound_ends[s - 1] };
        let name = sounds[from..sound_ends[s]];
        f.events[i].sound.append(name[..detail_cut(name, SOUND_BYTES)]);
    }
    if packed.len >= MAX_BANDS + MAX_SAMPLES {
        for i in MAX_BANDS { f.bands[i] = packed[i] / 255.0; }
        for i in MAX_SAMPLES { f.samples[i] = (packed[MAX_BANDS + i] - 128.0) / 128.0; }
        f.sample_count = MAX_SAMPLES;
    } else {
        f.band_count = 0;
    }
    b.pages[page].frame = f;
    b.pages[page].fresh = true;
}

// How much of `text` fits in `limit` bytes without splitting a character.
fn detail_cut(text: const u8[:], limit: i64) -> i64 {
    var end = min(text.len, limit);
    if end < text.len { while end > 0 && (text[end] & 0xc0) == 0x80 { end -= 1; } }
    return end;
}

// One event: [begin, end, pattern, note or null, sound index or -1, [name, value, ...]].
fn detail_read_event(r: json::Reader&, p: const StrudelPage&, f: TelemetryFrame&, event_sounds: i64[..MAX_EVENTS]&) {
    var e = TelemetryEvent { .. };
    var sound: i64 = -1;
    var n = 0;
    var scratch: u8[>..] = [];
    json::each_element(r) {
        if n == 0 { e.start = json::read_number(r); }
        else if n == 1 { e.end = json::read_number(r); }
        else if n == 2 { e.pattern_line = detail_label_line(p, json::read_int(r)); }
        else if n == 3 {
            if json::peek(r) == 'n' { json::skip(r); } else {
                e.note = json::read_number(r) as f32;
                e.has_note = true;
            }
        } else if n == 4 { sound = json::read_int(r); }
        else if n == 5 {
            var name: u8[>..] = [];
            var named = false;
            json::each_element(r) {
                if !named {
                    name.clear();
                    name.append(json::read_string(r, scratch));
                    named = true;
                } else {
                    let v = json::read_number(r);
                    let param, known = param_from_name(name[..]);
                    var seen = false;
                    for q in e.params { if q.param == param { seen = true; } }
                    if known && !seen && e.params.len < MAX_EVENT_PARAMS { e.params.push(ParamValue { param, v as f32 }); }
                    named = false;
                }
            };
        } else { json::skip(r); }
        n += 1;
    };
    if f.events.len < MAX_EVENTS {
        f.events.push(e);
        event_sounds.push(sound);
    }
}

// One pattern's tap: [pattern, peak, rms, base64 of its bands then its samples].
fn detail_read_tap(r: json::Reader&, p: const StrudelPage&, f: TelemetryFrame&) {
    var tap = PatternTap { .. };
    var n = 0;
    var scratch: u8[>..] = [];
    var packed:  u8[>..] = [];
    json::each_element(r) {
        if n == 0 { tap.pattern_line = detail_label_line(p, json::read_int(r)); }
        else if n == 1 { tap.peak = json::read_number(r) as f32; }
        else if n == 2 { tap.rms = json::read_number(r) as f32; }
        else if n == 3 {
            var text: u8[>..] = [];
            text.append(json::read_string(r, scratch));
            if !base64::decode(packed, text[..]) { packed.clear(); }
        }
        else { json::skip(r); }
        n += 1;
    };
    if packed.len >= MAX_BANDS + MAX_SAMPLES {
        for i in MAX_BANDS { tap.bands[i] = packed[i] / 255.0; }
        for i in MAX_SAMPLES { tap.samples[i] = (packed[MAX_BANDS + i] - 128.0) / 128.0; }
    }
    if tap.pattern_line > 0 && f.taps.len < MAX_TAPS { f.taps.push(tap); }
}
