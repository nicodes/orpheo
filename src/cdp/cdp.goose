namespace cdp;

import json;
import std;

// A client for the Chrome DevTools Protocol over its pipe transport, without input or output of its own ("sans-IO").
// The caller moves bytes: it writes `Client.out` to the browser and hands what the browser writes to `feed`. Every
// message in both directions is one JSON object followed by one NUL byte; JSON escapes a NUL inside a string, so a NUL
// always ends a message. Time is passed in as nanoseconds on any monotonic clock; nothing here reads a clock.
//
// A call gets an id and an optional deadline. Whatever happens comes back as a `Note` in `Client.notes`, in order: the
// reply to a call, its error, an event, a call that timed out, a call that can never be answered (its session detached
// or crashed, or the browser went away), or a message that could not be read. The caller takes the notes, then clears
// them with `clear_notes`. Sessions are the protocol's flat sessions (`Target.attachToTarget` with `flatten`), named by
// a small slot number here; `-1` is the browser itself.
//
// Nothing in this file knows about any page or engine; it could live in a library of its own.

// Chromium stops reading a message of 100 MiB or more (its receive buffer, `kReceiveBufferSizeForDevTools`) and then
// never reads again, so a longer message is refused before it is written.
let SEND_LIMIT: i64 = 104857599;
// The longest message taken from the browser; a longer one is dropped and reported as `Kind.Oversized`. A page's own
// script can send messages of any length (through a binding, for example), so the cap is what the client is willing to
// hold, not what the browser might send; 16 MiB is far above any reply or event Orpheo asks for.
let RECEIVE_LIMIT: i64 = 16777216;

// The byte that ends a message.
let detail_NUL = byte_set("\0");

enum Kind {
    Reply,       // a call's result: `body` is the result object
    Error,       // a call's error reply: `code`, and `body` is the message
    Event,       // `method`, `session`, and `body` is the params object
    Timeout,     // a call's deadline passed with no reply
    Lost,        // a call that will never be answered; `body` says why
    Malformed,   // a message that is not a protocol message; `body` says why
    Oversized,   // a message longer than the receive limit was dropped
}

struct Note {
    kind:    Kind = Kind.Event,
    id:      i64  = 0,
    tag:     i64  = 0,
    session: i64  = -1,
    code:    i64  = 0,
    // For a reply or error: how long the call took.
    rtt_ns:     i64 = 0,
    method_at:  i64 = 0,
    method_len: i64 = 0,
    body_at:    i64 = 0,
    body_len:   i64 = 0,
}

// A call waiting for its reply; a slot whose id is 0 is free.
struct Call {
    id:          i64      = 0,
    tag:         i64      = 0,
    session:     i64      = -1,
    sent_ns:     i64      = 0,
    deadline_ns: i64      = 0,
    method:      u8[..48] = [],
}

struct Session {
    id:   u8[..64] = [],
    live: bool     = false,
}

root struct Client {
    next_id: i64 = 1,
    // Limits, settable so tests can use small ones.
    send_limit:    i64 = SEND_LIMIT,
    receive_limit: i64 = RECEIVE_LIMIT,
    // Bytes waiting to be written to the browser.
    out:      u8[>..]      = [],
    calls:    Call[>..]    = [],
    sessions: Session[>..] = [],
    notes:    Note[>..]    = [],
    // The method names and bodies of the notes.
    text: u8[>..] = [],
    // The start of a message whose NUL has not arrived yet.
    partial:  u8[>..] = [],
    dropping: bool    = false,
    closed:   bool    = false,
}

fn detail_note(c: Client&, note: Note, method: const u8[:], body: const u8[:]) {
    var n = note;
    n.method_at = c.text.len;
    n.method_len = method.len;
    c.text.append(method);
    n.body_at = c.text.len;
    n.body_len = body.len;
    c.text.append(body);
    c.notes.push(n);
}

fn note_method(c: const Client&, note: Note) -> const u8[:] { return c.text[note.method_at..note.method_at + note.method_len]; }
fn note_body(c: const Client&, note: Note) -> const u8[:] { return c.text[note.body_at..note.body_at + note.body_len]; }

fn clear_notes(c: Client&) {
    c.notes.clear();
    c.text.clear();
}

// Fails a call that will never be answered.
fn detail_lose(c: Client&, call: Call, why: const u8[:]) {
    detail_note(c, Note { kind: Kind.Lost, id: call.id, tag: call.tag, session: call.session, .. }, call.method[..], why);
}

// Frees a waiting call's slot. Slots are reused rather than removed, so the list never shrinks while a message that
// may point into the caller's bytes is being read.
fn detail_take_call(c: Client&, i: i64) -> Call {
    let call = c.calls[i];
    c.calls[i].id = 0;
    return call;
}

// ---- sessions ----

// The slot of a flat session the browser named `id` (from `Target.attachToTarget`), adding it when it is new.
fn adopt(c: Client&, id: const u8[:]) -> i64 {
    let known = session_slot(c, id);
    if known >= 0 { return known; }
    for i in c.sessions.len {
        if !c.sessions[i].live {
            c.sessions[i].id.clear();
            c.sessions[i].id.append(id[..min(id.len, 64)]);
            c.sessions[i].live = true;
            return i;
        }
    }
    var s = Session { live: true, .. };
    s.id.append(id[..min(id.len, 64)]);
    c.sessions.push(s);
    return c.sessions.len - 1;
}

// The slot of a live session, or -1.
fn session_slot(c: const Client&, id: const u8[:]) -> i64 {
    if id.len == 0 { return -1; }
    for i in c.sessions.len { if c.sessions[i].live && c.sessions[i].id[..] == id { return i; } }
    return -1;
}

fn session_live(c: const Client&, slot: i64) -> bool {
    return slot >= 0 && slot < c.sessions.len && c.sessions[slot].live;
}

// Fails every call waiting on a session, which stays attached (a crashed page can be reloaded in it).
fn detail_fail_session(c: Client&, slot: i64, why: const u8[:]) {
    var i = 0;
    while i < c.calls.len {
        if c.calls[i].id != 0 && c.calls[i].session == slot { detail_lose(c, detail_take_call(c, i), why); }
        i += 1;
    }
}

// Forgets a session: its calls fail with `why`, and its slot can be reused.
fn forget(c: Client&, slot: i64, why: const u8[:]) {
    if slot < 0 || slot >= c.sessions.len { return; }
    detail_fail_session(c, slot, why);
    c.sessions[slot].live = false;
}

// ---- calls ----

// Writes a call of `method` with `params` (a JSON object, or empty for none) on `session` (-1 for the browser) and
// returns its id. The reply comes back as a note carrying `tag`, which is the caller's own. `timeout_ns` of 0 means no
// deadline. A call that cannot be written (the message is too long, the session is gone, the browser closed) is
// reported at once as `Kind.Lost`.
fn call(c: Client&, method: const u8[:], params: const u8[:], session: i64, tag: i64, now_ns: i64,
        timeout_ns: i64) -> i64 {
    let id = c.next_id;
    c.next_id += 1;
    var entry = Call { id, tag, session, now_ns, if timeout_ns > 0 { now_ns + timeout_ns } else { 0 }, [] };
    entry.method.append(method[..min(method.len, 48)]);
    if c.closed { detail_lose(c, entry, "the browser is not running"); return id; }
    if session >= 0 && !session_live(c, session) { detail_lose(c, entry, "the page's session is gone"); return id; }
    let start = c.out.len;
    c.out.append("{\"id\":");
    format(c.out, id);
    c.out.append(",\"method\":");
    json::format_string(c.out, method);
    if session >= 0 {
        c.out.append(",\"sessionId\":");
        json::format_string(c.out, c.sessions[session].id[..]);
    }
    if params.len > 0 {
        c.out.append(",\"params\":");
        c.out.append(params);
    }
    c.out.push('}');
    if c.out.len - start >= c.send_limit {
        c.out.resize(start);
        detail_lose(c, entry, "the message is too long for the browser to read");
        return id;
    }
    c.out.push(0);
    for i in c.calls.len {
        if c.calls[i].id == 0 {
            c.calls[i] = entry;
            return id;
        }
    }
    c.calls.push(entry);
    return id;
}

// True while a call is waiting for its reply.
fn waiting(c: const Client&, id: i64) -> bool {
    for call in c.calls { if call.id != 0 && call.id == id { return true; } }
    return false;
}

// Reports every call whose deadline has passed as `Kind.Timeout`, and drops it: a reply that comes later is ignored.
fn expire(c: Client&, now_ns: i64) {
    var i = 0;
    while i < c.calls.len {
        let deadline = c.calls[i].deadline_ns;
        if c.calls[i].id != 0 && deadline > 0 && now_ns >= deadline {
            let call = detail_take_call(c, i);
            detail_note(c, Note { kind: Kind.Timeout, id: call.id, tag: call.tag, session: call.session, .. },
                        call.method[..], "no reply in time");
        }
        i += 1;
    }
}

// The earliest deadline of a waiting call, or 0 for none.
fn next_deadline(c: const Client&) -> i64 {
    var soonest: i64 = 0;
    for call in c.calls {
        if call.id != 0 && call.deadline_ns > 0 && (soonest == 0 || call.deadline_ns < soonest) { soonest = call.deadline_ns; }
    }
    return soonest;
}

// The browser went away (its pipe closed or it exited): every waiting call fails with `why`, and nothing more is sent.
fn shut(c: Client&, why: const u8[:]) {
    for i in c.calls.len { if c.calls[i].id != 0 { detail_lose(c, detail_take_call(c, i), why); } }
    c.calls.clear();
    c.closed = true;
    c.out.clear();
    c.partial.clear();
    c.dropping = false;
    for &s in c.sessions { s.live = false; }
}

// Starts over for a new browser. Ids keep counting, so a stray reply can never match a new call.
fn reopen(c: Client&) {
    shut(c, "the browser was restarted");
    c.closed = false;
    c.sessions.clear();
}

// ---- receiving ----

// Takes bytes the browser wrote, in any pieces, and turns each whole message into notes. Bytes after the last NUL wait
// for the rest of their message; only bytes not searched before are searched, so a long message costs one pass. Whole
// messages in `bytes` are read where they are; only the start of an unfinished one is copied, and a message that ends
// up assembled from pieces is copied out once before it is read, so reading it can change the client freely. A message
// longer than the receive limit is dropped, along with everything up to its NUL, without being held.
fn feed(c: Client&, bytes: const u8[:], now_ns: i64) {
    var at = 0;
    if c.dropping {
        let k = find_any(bytes, detail_NUL);
        if k < 0 { return; }
        c.dropping = false;
        detail_oversized(c);
        at = k + 1;
    }
    if c.partial.len > 0 {
        // Finish the message already started, with as little of `bytes` as it needs.
        let k = find_any(bytes[at..], detail_NUL);
        if k < 0 {
            detail_keep(c, bytes[at..]);
            return;
        }
        if c.partial.len + k > c.receive_limit {
            c.partial.clear();
            detail_oversized(c);
        } else {
            var message: u8[>..] = [];
            message.append(c.partial[..]);
            message.append(bytes[at..at + k]);
            c.partial.clear();
            detail_receive(c, message[..], now_ns);
        }
        at = at + k + 1;
    }
    // Every whole message left in `bytes` is read in place.
    loop {
        let k = find_any(bytes[at..], detail_NUL);
        if k < 0 { break; }
        if k > c.receive_limit { detail_oversized(c); }
        else { detail_receive(c, bytes[at..at + k], now_ns); }
        at = at + k + 1;
    }
    detail_keep(c, bytes[at..]);
}

// Keeps the start of an unfinished message, or starts dropping it once it is longer than the receive limit.
fn detail_keep(c: Client&, bytes: const u8[:]) {
    if bytes.len == 0 { return; }
    if c.partial.len + bytes.len > c.receive_limit {
        c.partial.clear();
        c.dropping = true;
        return;
    }
    c.partial.append(bytes);
}

fn detail_oversized(c: Client&) {
    detail_note(c, Note { kind: Kind.Oversized, .. }, "", "a message longer than the receive limit was dropped");
}

// One message: a reply to a call (it has an id) or an event (it has a method).
fn detail_receive(c: Client&, message: const u8[:], now_ns: i64) {
    var r = json::reader(message);
    var scratch: u8[>..] = [];
    var id:      i64     = -1;
    // Where the method, the session id and the body are in the message; escapes in them are not decoded, since
    // protocol names and ids have none.
    var method_at:   i64 = 0;
    var method_end:  i64 = 0;
    var session_at:  i64 = 0;
    var session_end: i64 = 0;
    var body_at:     i64 = 0;
    var body_end:    i64 = 0;
    var has_error = false;
    var code:       i64     = 0;
    var error_text: u8[>..] = [];
    json::each_member(r) { key =>
        let start = json::skip_space(r.text, r.pos);
        if key == "id" { id = json::read_int(r); }
        else if key == "method" || key == "sessionId" {
            if json::peek(r) != '"' { json::fail(r, "expected a string"); }
            json::skip(r);
            if key == "method" { method_at = start + 1; method_end = r.pos - 1; }
            else { session_at = start + 1; session_end = r.pos - 1; }
        } else if key == "result" || key == "params" {
            json::skip(r);
            body_at = start;
            body_end = r.pos;
        } else if key == "error" {
            has_error = true;
            json::each_member(r) { inner =>
                if inner == "code" { code = json::read_int(r); }
                else if inner == "message" { error_text.append(json::read_string(r, scratch)); }
                else { json::skip(r); }
            };
        } else { json::skip(r); }
    };
    if !json::finish(r) {
        detail_note(c, Note { kind: Kind.Malformed, .. }, "", json::message(r)[..]);
        return;
    }
    let method = message[method_at..method_end];
    let session = message[session_at..session_end];
    let body = message[body_at..body_end];
    if id < 0 && has_error {
        // The browser could not read a message (error -32700, which has no id because none could be read from it).
        // Messages are read in order, so it is taken for the oldest call still waiting, which fails rather than waits
        // for its deadline.
        var oldest = -1;
        for i in c.calls.len {
            if c.calls[i].id != 0 && (oldest < 0 || c.calls[i].id < c.calls[oldest].id) { oldest = i; }
        }
        var why: u8[>..] = [];
        why.append("the browser could not read the message (");
        why.append(error_text[..]);
        why.append(")");
        if oldest < 0 {
            detail_note(c, Note { kind: Kind.Malformed, code: code, .. }, "", why[..]);
            return;
        }
        let call = detail_take_call(c, oldest);
        detail_note(c, Note { kind: Kind.Error, id: call.id, tag: call.tag, session: call.session, code: code,
                              rtt_ns: now_ns - call.sent_ns, .. }, call.method[..], why[..]);
        return;
    }
    if id >= 0 {
        var at = -1;
        for i in c.calls.len { if c.calls[i].id != 0 && c.calls[i].id == id { at = i; break; } }
        // A reply to a call that timed out or was never made.
        if at < 0 { return; }
        let call = detail_take_call(c, at);
        if has_error {
            detail_note(c, Note { kind: Kind.Error, id: id, tag: call.tag, session: call.session, code: code,
                                  rtt_ns: now_ns - call.sent_ns, .. }, call.method[..], error_text[..]);
        } else {
            detail_note(c, Note { kind: Kind.Reply, id: id, tag: call.tag, session: call.session,
                                  rtt_ns: now_ns - call.sent_ns, .. }, call.method[..], body);
        }
        return;
    }
    if method.len == 0 {
        detail_note(c, Note { kind: Kind.Malformed, .. }, "", "a message with neither an id nor a method");
        return;
    }
    let slot = session_slot(c, session);
    // An event of a session this client does not know (one it has forgotten) is dropped.
    if session.len > 0 && slot < 0 { return; }
    detail_note(c, Note { kind: Kind.Event, session: slot, .. }, method, body);
    // A detached session is gone; a crashed page will never answer what it was asked.
    if method == "Target.detachedFromTarget" {
        var detached: u8[>..] = [];
        detached.append(string_member(body, "sessionId"));
        let gone = session_slot(c, detached[..]);
        if gone >= 0 { forget(c, gone, "the page's session detached"); }
    } else if method == "Inspector.targetCrashed" && slot >= 0 {
        detail_fail_session(c, slot, "the page crashed");
    }
}

// ---- reading bodies ----

// Where member `key` of a JSON object is: the start and end of its value's text, or 0, 0 when it has none.
fn member_range(object: const u8[:], key: const u8[:]) -> i64, i64 {
    var r = json::reader(object);
    var from: i64 = 0;
    var to:   i64 = 0;
    json::each_member(r) { k =>
        let start = json::skip_space(r.text, r.pos);
        json::skip(r);
        if k == key && to == 0 {
            from = start;
            to = r.pos;
        }
    };
    return from, to;
}

// The raw JSON text of member `key` of an object, or "" when it has none.
fn member_text(object: const u8[:], key: const u8[:]) -> const u8[:] {
    let from, to = member_range(object, key);
    return object[from..to];
}

// The string member `key` of a JSON object without its quotes, or "" (escapes are not decoded; protocol ids have
// none).
fn string_member(object: const u8[:], key: const u8[:]) -> const u8[:] {
    let from, to = member_range(object, key);
    if to - from < 2 || object[from] != '"' { return object[0..0]; }
    return object[from + 1..to - 1];
}

// The result of `Runtime.evaluate` with `returnByValue`: the value's JSON text, or, when the expression threw, false
// and the exception's description in `problem`.
fn evaluated(result: const u8[:], problem: u8[>..]&) -> const u8[:], bool {
    let exception = member_text(result, "exceptionDetails");
    if exception.len > 0 {
        var scratch: u8[>..] = [];
        let details = member_text(exception, "exception");
        let description = member_text(details, "description");
        if description.len > 1 {
            var r = json::reader(description);
            problem.append(json::read_string(r, scratch));
        } else {
            let text = member_text(exception, "text");
            var r = json::reader(if text.len > 1 { text } else { "\"the expression threw\"" });
            problem.append(json::read_string(r, scratch));
        }
        return "", false;
    }
    return member_text(member_text(result, "result"), "value"), true;
}

// Appends `text` as a JSON string.
fn string(out: u8[>..]&, text: const u8[:]) { json::format_string(out, text); }
