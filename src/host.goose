namespace orpheo;

import std;

// Does the work the reducer asked for: file input and output in the workspace and requests to the engine. Each result
// goes back through `update`, which may ask for more, until nothing is left. The application calls `settle` after
// every message; tests call it to run whole journeys without a terminal.

root struct Host {
    engine: EngineHost          = EngineHost { .. },
    inbox:  EngineMessage[>..<] = [],
}

let MAX_SETTLE_STEPS = 10000;

fn detail_deliver(model: Model&, host: Host&) {
    while host.inbox.len > 0 {
        let message = host.inbox[0];
        remove_at(host.inbox, 0);
        update(model, Msg.Engine { message.event }, message.text[..]);
    }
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
        Save => {
            var text: u8[>..] = [];
            text.append(buffer_text(model.buffer));
            let ok, problem = save_pattern(model.workspace[..], model.open_name[..], text[..]);
            update(model, Msg.Saved { ok }, problem);
        },
        Create => {
            let ok, problem = create_pattern(model.workspace[..], model.target[..]);
            update(model, Msg.Created { ok }, problem);
        },
        Engine e => {
            var text: u8[>..] = [];
            text.append(model.effect_text[e.at..e.at + e.len]);
            engine_send(host.engine, e.request, text[..], host.inbox);
            detail_deliver(model, host);
        },
        Quit => { model.quit = true; },
    }
}

// Runs every pending effect, and the ones their results ask for. Messages an engine reports later are delivered by
// `deliver_engine` (the null engine reports at once, inside `settle`).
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
