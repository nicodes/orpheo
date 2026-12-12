namespace orpheo;

import std;

// Does the work the reducer asked for: file input and output in the workspace and requests to the engines, one engine
// instance per session. Each result goes back through `update`, which may ask for more, until nothing is left. The
// application calls `settle` after every message and `tick` on its animation timer; tests call them to run whole
// journeys without a terminal.

root struct Host {
    // `engines[i]` belongs to `model.sessions[i]`; it is made when the session first talks to its engine.
    engines: EngineHost[>..<] = [],
    // The event channel: messages in order, their text in one arena. Both are emptied once delivered.
    inbox:      EngineMessage[>..<] = [],
    inbox_text: u8[>..<]            = [],
}

let MAX_SETTLE_STEPS = 10000;

fn detail_engine_of(host: Host&, session: i64) -> EngineHost& {
    while host.engines.len <= session { host.engines.push(EngineHost { .. }); }
    return host.engines[session];
}

// Delivers every engine event waiting in the inbox, in order.
fn detail_deliver(model: Model&, host: Host&) {
    if host.inbox.len == 0 { return; }
    for i in host.inbox.len {
        let message = host.inbox[i];
        update(model, Msg.Engine { message.session, message.event }, message_text(host.inbox_text[..], message));
    }
    host.inbox.clear();
    host.inbox_text.clear();
}

fn detail_run(model: Model&, host: Host&, effect: Effect) {
    match effect {
        Rescan => {
            var names: u8[>..] = [];
            let ok = list_patterns(model.workspace[..], names);
            update(model, Msg.Listed { ok }, names[..]);
        },
        Load => {
            var text: u8[>..] = [];
            let ok, problem = read_pattern(model.workspace[..], model.target[..], text);
            update(model, Msg.Loaded { ok }, if ok { text[..] } else { problem });
        },
        Save s => {
            var text: u8[>..] = [];
            session_text(model, s.session, text);
            let ok, problem = save_pattern(model.workspace[..], model.sessions[s.session].name[..], text[..]);
            update(model, Msg.Saved { s.session, ok }, problem);
        },
        Create => {
            let ok, problem = create_pattern(model.workspace[..], model.target[..]);
            update(model, Msg.Created { ok }, problem);
        },
        Engine e => {
            var text: u8[>..] = [];
            text.append(model.effect_text[e.at..e.at + e.len]);
            let first = host.inbox.len;
            let engine .= detail_engine_of(host, e.session);
            engine_send(engine, e.request, text[..], host.inbox, host.inbox_text);
            for k in first..host.inbox.len { host.inbox[k].session = e.session; }
            detail_deliver(model, host);
        },
        Quit => { model.quit = true; },
    }
}

// Runs every pending effect, and the ones their results ask for. Events an engine reports later are delivered by
// `deliver_engine`, which the application's loop calls on every turn (the null engine reports at once).
fn settle(model: Model&, host: Host&) {
    var steps = 0;
    while model.effects.len > 0 && steps < MAX_SETTLE_STEPS {
        let effect = model.effects[0];
        remove_at(model.effects, 0);
        detail_run(model, host, effect);
        steps += 1;
    }
    if model.effects.len == 0 { model.effect_text.clear(); }
}

fn deliver_engine(model: Model&, host: Host&) {
    detail_deliver(model, host);
    settle(model, host);
}

// The animation tick: pulls the latest telemetry frame of every visible session whose engine runs, at `now_ns` (the
// caller's clock), and takes each in. A frame an engine did not write is simply not taken in.
fn tick(model: Model&, host: Host&, now_ns: i64) {
    model.now = now_ns;
    deliver_engine(model, host);
    for i in model.sessions.len {
        if !session_visible(model, i) || i >= host.engines.len { continue; }
        if model.sessions[i].status != EngineStatus.Running { continue; }
        if engine_telemetry(host.engines[i], now_ns, model.sessions[i].frame) { update(model, Msg.Frame { i }); }
    }
}
