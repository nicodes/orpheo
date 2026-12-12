// The DevTools Protocol client: framing, calls and replies, events, sessions, deadlines and failures, with messages
// captured from chrome-headless-shell.
import orpheo from "..";
import loon from "nicodes/loon@v0.6.0";
import std;

let SESSION = "D81D2A77083305EB2E57905AC6E4D96E";

fn sent(c: const cdp::Client&) -> u8[>..] {
    var text: u8[>..] = [];
    text.append(c.out[..]);
    return text;
}

fn kinds(c: const cdp::Client&) -> u8[>..] {
    var out: u8[>..] = [];
    for n in c.notes {
        out.append(match n.kind {
            Reply => "R", Error => "E", Event => "V", Timeout => "T", Lost => "L", Malformed => "M", Oversized => "O",
        });
    }
    return out;
}

fn calls_are_written_as_protocol_messages() {
    var c = cdp::Client { .. };
    assert(cdp::call(c, "Browser.getVersion", "", -1, 0, 0, 0) == 1);
    let slot = cdp::adopt(c, SESSION);
    assert(slot == 0 && cdp::adopt(c, SESSION) == 0);
    var params: u8[>..] = [];
    params.append("{\"expression\":");
    cdp::string(params, "orpheo.evaluate(\"a\\nb\")");
    params.push('}');
    assert(cdp::call(c, "Runtime.evaluate", params[..], slot, 9, 0, 0) == 2);
    let expected = str("{\"id\":1,\"method\":\"Browser.getVersion\"}\0",
                       "{\"id\":2,\"method\":\"Runtime.evaluate\",\"sessionId\":\"", SESSION,
                       "\",\"params\":{\"expression\":\"orpheo.evaluate(\\\"a\\\\nb\\\")\"}}\0");
    assert(sent(c)[..] == expected[..]);
    assert(cdp::waiting(c, 1) && cdp::waiting(c, 2) && !cdp::waiting(c, 3));
}

// Replies come back in any order and find their calls by id; each carries the caller's tag and its round trip.
fn replies_match_calls_in_any_order() {
    var c = cdp::Client { .. };
    let a = cdp::call(c, "Target.getTargets", "", -1, 100, 1000, 0);
    let b = cdp::call(c, "Browser.getVersion", "", -1, 200, 2000, 0);
    cdp::feed(c, str("{\"id\":", b, ",\"result\":{\"protocolVersion\":\"1.3\",\"product\":\"HeadlessChrome/159.0.8154.6\"}}\0",
                     "{\"id\":", a, ",\"result\":{\"targetInfos\":[]}}\0")[..], 5000);
    assert(kinds(c)[..] == "RR");
    assert(c.notes[0].tag == 200 && c.notes[0].rtt_ns == 3000 && c.notes[1].tag == 100 && c.notes[1].rtt_ns == 4000);
    assert(cdp::note_method(c, c.notes[0]) == "Browser.getVersion");
    assert(cdp::string_member(cdp::note_body(c, c.notes[0]), "product") == "HeadlessChrome/159.0.8154.6");
    assert(cdp::member_text(cdp::note_body(c, c.notes[1]), "targetInfos") == "[]");
    // A reply nobody waits for (a late one, or a duplicate) is ignored.
    cdp::clear_notes(c);
    cdp::feed(c, str("{\"id\":", a, ",\"result\":{}}\0")[..], 6000);
    assert(c.notes.len == 0);
}

fn error_replies() {
    var c = cdp::Client { .. };
    let id = cdp::call(c, "Target.attachToTarget", "{\"targetId\":\"nope\"}", -1, 5, 0, 0);
    cdp::feed(c, str("{\"id\":", id, ",\"error\":{\"code\":-32602,\"message\":\"No target with given id found\"}}\0")[..], 1);
    assert(kinds(c)[..] == "E" && c.notes[0].code == -32602 && c.notes[0].tag == 5);
    assert(cdp::note_body(c, c.notes[0]) == "No target with given id found");
}

// Messages split anywhere, several in one piece, and one of several megabytes all come through whole.
fn framing() {
    var c = cdp::Client { .. };
    let event = str("{\"method\":\"Runtime.bindingCalled\",\"params\":{\"name\":\"orpheoEmit\",",
                    "\"payload\":\"{\\\"type\\\":\\\"log\\\",\\\"message\\\":\\\"nul \\\\u0000 inside \\\\ud83c\\\\udfb5\\\"}\"}}\0");
    var stream: u8[>..] = [];
    for i in 3 { stream.append(event[..]); }
    // Byte by byte.
    for b in stream { cdp::feed(c, [b], 0); }
    assert(kinds(c)[..] == "VVV");
    for n in c.notes { assert(cdp::note_method(c, n) == "Runtime.bindingCalled"); }
    cdp::clear_notes(c);
    // In pieces of seven, and all at once.
    var at = 0;
    while at < stream.len {
        cdp::feed(c, stream[at..min(stream.len, at + 7)], 0);
        at += 7;
    }
    cdp::feed(c, stream[..], 0);
    assert(kinds(c)[..] == "VVVVVV" && c.partial.len == 0);
    cdp::clear_notes(c);
    // A reply of 6 MB, in 64 KiB pieces as the browser writes them.
    let id = cdp::call(c, "Runtime.evaluate", "{}", -1, 1, 0, 0);
    var big: u8[>..] = [];
    big.append(str("{\"id\":", id, ",\"result\":{\"result\":{\"type\":\"string\",\"value\":\"")[..]);
    for i in 6 * 1024 * 1024 { big.push('a' + (i % 26) as u8); }
    big.append("\"}}}\0");
    at = 0;
    while at < big.len {
        cdp::feed(c, big[at..min(big.len, at + 65536)], 0);
        at += 65536;
    }
    assert(kinds(c)[..] == "R" && cdp::note_body(c, c.notes[0]).len == 6 * 1024 * 1024 + 39);
}

// A message longer than the receive limit is dropped and reported, and the stream goes on with the next one.
fn oversized_messages() {
    var c = cdp::Client { receive_limit: 100, .. };
    var long: u8[>..] = [];
    long.append("{\"method\":\"X.y\",\"params\":{\"pad\":\"");
    for i in 300 { long.push('x'); }
    long.append("\"}}\0{\"method\":\"X.z\",\"params\":{}}\0");
    // Whole, and in pieces.
    cdp::feed(c, long[..], 0);
    var at = 0;
    while at < long.len {
        cdp::feed(c, long[at..min(long.len, at + 33)], 0);
        at += 33;
    }
    assert(kinds(c)[..] == "OVOV");
    assert(cdp::note_method(c, c.notes[1]) == "X.z" && cdp::note_method(c, c.notes[3]) == "X.z");
    // Nothing of 100 MiB or more is written: the browser would stop reading for good.
    var d = cdp::Client { send_limit: 64, .. };
    var params: u8[>..] = [];
    params.append("{\"body\":\"");
    for i in 64 { params.push('A'); }
    params.append("\"}");
    cdp::call(d, "Fetch.fulfillRequest", params[..], -1, 3, 0, 0);
    assert(d.out.len == 0 && kinds(d)[..] == "L" && d.notes[0].tag == 3);
    assert(find(cdp::note_body(d, d.notes[0]), "too long") >= 0);
    assert(cdp::SEND_LIMIT == 100 * 1024 * 1024 - 1);
}

// At the real cap: a message of exactly the limit is read, one byte more is dropped, whole or in pieces, and the
// stream goes on.
fn messages_at_the_receive_limit() {
    assert(cdp::RECEIVE_LIMIT == 16 * 1024 * 1024);
    var stream: u8[>..] = [];
    for extra in 2 {
        let head = "{\"method\":\"X.y\",\"params\":{\"pad\":\"";
        let tail = "\"}}";
        stream.append(head);
        for i in cdp::RECEIVE_LIMIT - head.len - tail.len + extra { stream.push('x'); }
        stream.append(tail);
        stream.push(0);
    }
    stream.append("{\"method\":\"X.z\",\"params\":{}}\0");
    var c = cdp::Client { .. };
    cdp::feed(c, stream[..], 0);
    assert(kinds(c)[..] == "VOV" && c.partial.len == 0 && !c.dropping);
    assert(cdp::note_body(c, c.notes[0]).len == cdp::RECEIVE_LIMIT - 26 && cdp::note_method(c, c.notes[2]) == "X.z");
    var d = cdp::Client { .. };
    var at = 0;
    while at < stream.len {
        cdp::feed(d, stream[at..min(stream.len, at + 1048573)], 0);
        at += 1048573;
    }
    assert(kinds(d)[..] == "VOV" && d.partial.len == 0 && !d.dropping);
    // What is kept of an unfinished message never passes the limit.
    var e = cdp::Client { .. };
    cdp::feed(e, stream[..cdp::RECEIVE_LIMIT + 10], 0);
    assert(kinds(e)[..] == "V" && e.partial.len == 9);
    cdp::feed(e, stream[cdp::RECEIVE_LIMIT + 10..], 0);
    assert(kinds(e)[..] == "VOV" && e.partial.len == 0);
}

// The browser answers a message it cannot read with error -32700 and no id; the oldest waiting call fails at once
// instead of waiting for its deadline.
fn unreadable_messages_fail_the_oldest_call() {
    var c = cdp::Client { .. };
    let first = cdp::call(c, "Runtime.evaluate", "{}", -1, 5, 0, 10);
    let second = cdp::call(c, "Runtime.evaluate", "{}", -1, 6, 0, 10);
    cdp::feed(c, "{\"error\":{\"code\":-32700,\"message\":\"JSON: invalid UTF-8 string at position 40\"}}\0", 3);
    assert(kinds(c)[..] == "E" && c.notes[0].id == first && c.notes[0].tag == 5 && c.notes[0].code == -32700);
    assert(find(cdp::note_body(c, c.notes[0]), "could not read the message (JSON: invalid UTF-8") >= 0);
    assert(!cdp::waiting(c, first) && cdp::waiting(c, second));
    // With nothing waiting it is reported as unreadable.
    cdp::clear_notes(c);
    cdp::feed(c, str("{\"id\":", second, ",\"result\":{}}\0")[..], 4);
    cdp::feed(c, "{\"error\":{\"code\":-32700,\"message\":\"bad\"}}\0", 5);
    assert(kinds(c)[..] == "RM");
}

fn malformed_messages() {
    var c = cdp::Client { .. };
    cdp::feed(c, "{\"id\":1,\"result\":\0not json\0{\"params\":{}}\0[1,2]\0", 0);
    assert(kinds(c)[..] == "MMMM");
    // The stream recovers.
    cdp::feed(c, "{\"method\":\"Page.loadEventFired\",\"params\":{\"timestamp\":1.5}}\0", 0);
    assert(kinds(c)[..] == "MMMMV");
}

// Events name their session; one of a session this client does not know is dropped.
fn events_and_sessions() {
    var c = cdp::Client { .. };
    let slot = cdp::adopt(c, SESSION);
    cdp::feed(c, str("{\"method\":\"Runtime.executionContextCreated\",\"params\":{\"context\":{\"id\":2}},\"sessionId\":\"",
                     SESSION, "\"}\0{\"method\":\"Page.frameNavigated\",\"params\":{},\"sessionId\":\"OTHER\"}\0",
                     "{\"method\":\"Target.targetCreated\",\"params\":{}}\0")[..], 0);
    assert(kinds(c)[..] == "VV" && c.notes[0].session == slot && c.notes[1].session == -1);
    assert(cdp::member_text(cdp::note_body(c, c.notes[0]), "context") == "{\"id\":2}");
}

// A session that detaches while a call waits fails the call at once; so does a crash. Other sessions are untouched.
fn detach_and_crash_fail_waiting_calls() {
    var c = cdp::Client { .. };
    let one = cdp::adopt(c, "ONE");
    let two = cdp::adopt(c, "TWO");
    cdp::call(c, "Runtime.evaluate", "{}", one, 11, 0, 0);
    cdp::call(c, "Runtime.evaluate", "{}", two, 22, 0, 0);
    cdp::call(c, "Runtime.evaluate", "{}", one, 12, 0, 0);
    cdp::feed(c, "{\"method\":\"Inspector.targetCrashed\",\"params\":{},\"sessionId\":\"ONE\"}\0", 0);
    assert(kinds(c)[..] == "VLL" && c.notes[1].tag == 11 && c.notes[2].tag == 12);
    assert(cdp::note_body(c, c.notes[1]) == "the page crashed" && cdp::session_live(c, one));
    cdp::clear_notes(c);
    cdp::call(c, "Runtime.evaluate", "{}", one, 13, 0, 0);
    cdp::feed(c, "{\"method\":\"Target.detachedFromTarget\",\"params\":{\"sessionId\":\"ONE\",\"targetId\":\"T\"}}\0", 0);
    assert(kinds(c)[..] == "VL" && c.notes[1].tag == 13 && !cdp::session_live(c, one) && cdp::session_live(c, two));
    // A call on a gone session fails at once and writes nothing.
    cdp::clear_notes(c);
    let before = c.out.len;
    cdp::call(c, "Page.reload", "", one, 14, 0, 0);
    assert(kinds(c)[..] == "L" && c.out.len == before);
    // The reply of the other session still arrives.
    cdp::clear_notes(c);
    cdp::feed(c, "{\"id\":2,\"result\":{},\"sessionId\":\"TWO\"}\0", 0);
    assert(kinds(c)[..] == "R" && c.notes[0].tag == 22);
    // A freed slot is reused.
    assert(cdp::adopt(c, "THREE") == one);
}

// A call past its deadline is reported once, and its late reply is ignored.
fn deadlines() {
    var c = cdp::Client { .. };
    let slow = cdp::call(c, "Runtime.evaluate", "{}", -1, 1, 1000, 500);
    cdp::call(c, "Runtime.evaluate", "{}", -1, 2, 1000, 2000);
    cdp::call(c, "Browser.close", "", -1, 3, 1000, 0);
    assert(cdp::next_deadline(c) == 1500);
    cdp::expire(c, 1499);
    assert(c.notes.len == 0);
    cdp::expire(c, 1500);
    assert(kinds(c)[..] == "T" && c.notes[0].tag == 1);
    assert(cdp::next_deadline(c) == 3000);
    cdp::feed(c, str("{\"id\":", slow, ",\"result\":{}}\0")[..], 1600);
    assert(kinds(c)[..] == "T");
    cdp::expire(c, 10000);
    assert(kinds(c)[..] == "TT" && cdp::next_deadline(c) == 0);
}

// When the browser goes away every waiting call fails, and nothing more is sent until it is reopened.
fn shut_and_reopen() {
    var c = cdp::Client { .. };
    let slot = cdp::adopt(c, SESSION);
    cdp::call(c, "Runtime.evaluate", "{}", slot, 1, 0, 0);
    cdp::call(c, "Browser.getVersion", "", -1, 2, 0, 0);
    cdp::feed(c, "{\"id\":1,", 0);
    cdp::shut(c, "the browser exited");
    assert(kinds(c)[..] == "LL" && cdp::note_body(c, c.notes[0]) == "the browser exited");
    assert(c.out.len == 0 && c.partial.len == 0 && !cdp::session_live(c, slot));
    cdp::clear_notes(c);
    cdp::call(c, "Browser.getVersion", "", -1, 3, 0, 0);
    assert(kinds(c)[..] == "L" && c.out.len == 0);
    cdp::clear_notes(c);
    cdp::reopen(c);
    let id = cdp::call(c, "Browser.getVersion", "", -1, 4, 0, 0);
    assert(id == 4 && c.notes.len == 0 && c.out.len > 0);
}

// Runtime.evaluate results: a value, or an exception with its description.
fn evaluate_results() {
    var problem: u8[>..] = [];
    let value, ok = cdp::evaluated("{\"result\":{\"type\":\"object\",\"value\":{\"ok\":true,\"started\":true}}}", problem);
    assert(ok && value == "{\"ok\":true,\"started\":true}");
    // Captured from chrome-headless-shell: a syntax error in the expression itself, and a rejected promise.
    let thrown = str("{\"result\":{\"type\":\"object\",\"subtype\":\"error\",\"className\":\"SyntaxError\",",
                     "\"description\":\"SyntaxError: Unexpected end of input\"},\"exceptionDetails\":{\"exceptionId\":1,",
                     "\"text\":\"Uncaught\",\"lineNumber\":0,\"columnNumber\":3,\"exception\":{\"type\":\"object\",",
                     "\"subtype\":\"error\",\"className\":\"SyntaxError\",\"description\":\"SyntaxError: Unexpected end of input\"}}}");
    let none, good = cdp::evaluated(thrown[..], problem);
    assert(!good && none.len == 0 && problem[..] == "SyntaxError: Unexpected end of input");
    problem.clear();
    let _, fine = cdp::evaluated("{\"result\":{\"type\":\"undefined\"},\"exceptionDetails\":{\"text\":\"Uncaught (in promise) Error: nope\"}}",
                                 problem);
    assert(!fine && problem[..] == "Uncaught (in promise) Error: nope");
    // undefined comes back with no value.
    let empty, ok2 = cdp::evaluated("{\"result\":{\"type\":\"undefined\"}}", problem);
    assert(ok2 && empty.len == 0);
}

fn main() {
    calls_are_written_as_protocol_messages();
    replies_match_calls_in_any_order();
    error_replies();
    framing();
    oversized_messages();
    messages_at_the_receive_limit();
    unreadable_messages_fail_the_oldest_call();
    malformed_messages();
    events_and_sessions();
    detach_and_crash_fail_waiting_calls();
    deadlines();
    shut_and_reopen();
    evaluate_results();
    print("cdp: ok");
}
