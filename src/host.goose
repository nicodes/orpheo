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
    // The kind of engine new sessions get.
    engine_kind: EngineKind = EngineKind.Null,
}

let MAX_SETTLE_STEPS = 10000;

fn detail_engine_of(host: Host&, session: i64) -> EngineHost& {
    while host.engines.len <= session { host.engines.push(EngineHost { kind: host.engine_kind, .. }); }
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
        Preview => {
            var text: u8[>..] = [];
            let ok, _problem = read_pattern(model.workspace[..], model.preview_for[..], text);
            update(model, Msg.Previewed { ok }, if ok { text[..min(text.len, PREVIEW_BYTES)] } else { "" });
        },
        Load => {
            var text: u8[>..] = [];
            let ok, problem = read_pattern(model.workspace[..], model.target[..], text);
            update(model, Msg.Loaded { ok }, if ok { text[..] } else { problem });
        },
        Save s => {
            var text: u8[>..] = [];
            session_text(model, s.session, text);
            if model.sessions[s.session].part >= 0 {
                let path = config_file_path(model, model.sessions[s.session].part);
                detail_make_parents(path[..]);
                let written = write_file_atomic(path[..], text[..]);
                update(model, Msg.Saved { s.session, written }, if written { "" } else { "the file could not be written" });
                return;
            }
            let ok, problem = save_pattern(model.workspace[..], model.sessions[s.session].name[..], text[..]);
            update(model, Msg.Saved { s.session, ok }, problem);
        },
        Create => {
            let ok, problem = create_pattern(model.workspace[..], model.target[..]);
            update(model, Msg.Created { ok }, problem);
        },
        ReadConfig r => { detail_read_config(model, r.forced); },
        WriteLayouts w => {
            var text: u8[>..] = [];
            text.append(model.effect_text[w.at..w.at + w.len]);
            let path = layouts_path(model);
            detail_make_parents(path[..]);
            let ok = write_file_atomic(path[..], text[..]);
            update(model, Msg.LayoutsWritten { ok }, path[..]);
        },
        OpenConfig o => {
            let path = config_file_path(model, o.part);
            var text: u8[>..] = [];
            let found = file_exists(path[..]);
            if found && !read_file(path[..], text) {
                update(model, Msg.ConfigOpened { o.part, false, true }, "the file could not be read");
                return;
            }
            if !found {
                if o.part == 0 { config_print(text); }
                else { text.append(WORKSPACE_CONFIG_START); }
            }
            update(model, Msg.ConfigOpened { o.part, true, found }, text[..]);
        },
        Engine e => {
            var text: u8[>..] = [];
            text.append(model.effect_text[e.at..e.at + e.len]);
            let first = host.inbox.len;
            let engine .= detail_engine_of(host, e.session);
            engine_send(engine, e.session, e.request, text[..], host.inbox, host.inbox_text);
            for k in first..host.inbox.len { host.inbox[k].session = e.session; }
            detail_deliver(model, host);
        },
        Quit => { model.quit = true; },
    }
}

// Makes the folder of `path`, and any folder above it, where missing.
fn detail_make_parents(path: const u8[:]) {
    var end = path.len;
    while end > 0 && path[end - 1] != '/' && path[end - 1] != '\\' { end -= 1; }
    for i in 1..end {
        if path[i] == '/' || path[i] == '\\' { make_dir(path[..i]); }
    }
}

// Reads the user's configuration file and the workspace's, and hands both to the reducer when `forced` or when either
// changed since they were last read.
fn detail_read_config(model: Model&, forced: bool) {
    var user:  u8[>..] = [];
    var local: u8[>..] = [];
    let user_found = model.config_path.len > 0 && file_exists(model.config_path[..]) && read_file(model.config_path[..], user);
    var saved: u8[>..] = [];
    let saved_path = layouts_path(model);
    let saved_found = model.config_path.len > 0 && file_exists(saved_path[..]) && read_file(saved_path[..], saved);
    let local_path = join_path(model.workspace[..], WORKSPACE_CONFIG_FILE);
    let local_found = file_exists(local_path[..]) && read_file(local_path[..], local);
    let all = hash(user[..]) ^ (hash(saved[..]) * 17) ^ (hash(local[..]) * 31) ^ (if user_found { 1 } else { 0 })
              ^ (if saved_found { 2 } else { 0 }) ^ (if local_found { 4 } else { 0 });
    if !forced && all == model.config_hash { return; }
    update(model, Msg.ConfigFile { 0, user_found, 0 }, user[..]);
    update(model, Msg.ConfigFile { 1, saved_found, 0 }, saved[..]);
    update(model, Msg.ConfigFile { 2, local_found, all }, local[..]);
}

// Reads the configuration files again if they changed. The application calls it about once a second.
fn config_poll(model: Model&, host: Host&) {
    detail_read_config(model, false);
    settle(model, host);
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

// Takes in the frames the engines have ready for the visible sessions that run. True when one was taken.
fn detail_take(model: Model&, host: Host&, now_ns: i64, ask: bool) -> bool {
    var taken = false;
    for i in model.sessions.len {
        if !session_visible(model, i) || i >= host.engines.len { continue; }
        if model.sessions[i].status != EngineStatus.Running { continue; }
        if ask { engine_poll(host.engines[i], i); }
        if engine_telemetry(host.engines[i], i, now_ns, model.sessions[i].frame) {
            update(model, Msg.Frame { i });
            taken = true;
        }
    }
    return taken;
}

// The animation tick: asks every visible session whose engine runs for its next telemetry frame, at `now_ns` (the
// caller's clock), and takes in each frame that is ready. An engine in another process answers later; its frame is
// taken in by `pump`. True when a frame was taken in.
fn tick(model: Model&, host: Host&, now_ns: i64) -> bool {
    model.now = now_ns;
    deliver_engine(model, host);
    return detail_take(model, host, now_ns, true);
}

// True while a visible session runs on an engine that must be asked for its frames (an engine in another process):
// the loop then ticks at the frame rate even before the first frame says the sound is playing.
fn polling(model: const Model&, host: const Host&) -> bool {
    for i in model.sessions.len {
        if !session_visible(model, i) || i >= host.engines.len { continue; }
        if model.sessions[i].status == EngineStatus.Running && engine_asks(host.engines[i]) { return true; }
    }
    return false;
}

// The application's loop calls this on every turn, with the time: the engines in other processes read what arrived
// and act on their deadlines, their events are delivered, and frames that arrived are taken in. True when anything
// changed that the screen shows.
fn pump(model: Model&, host: Host&, now_ns: i64) -> bool {
    model.now = now_ns;
    engines_pump(now_ns, host.inbox, host.inbox_text);
    let events = host.inbox.len > 0;
    deliver_engine(model, host);
    if !engines_fresh() { return events; }
    return detail_take(model, host, now_ns, false) || events;
}
