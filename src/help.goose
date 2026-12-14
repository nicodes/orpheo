namespace orpheo;

import std;

// The help list (F1, or ? outside the code): every action with what it does and its key, the user's own when the
// configuration binds it. Typing filters it, the arrows choose, Enter runs the chosen action.

let MAX_HELP = 48;

fn detail_folded_has(text: const u8[:], word: const u8[:]) -> bool {
    if word.len == 0 { return true; }
    if word.len > text.len { return false; }
    for start in text.len - word.len + 1 {
        var same = true;
        for k in word.len {
            if detail_lower(text[start + k]) != detail_lower(word[k]) { same = false; break; }
        }
        if same { return true; }
    }
    return false;
}

// The key the screen names for an action: the user's binding this terminal delivers.
fn key_of(model: const Model&, command: Command, context: KeyContext = KeyContext.Any) -> u8[>..] {
    return command_key(config_bindings(model.config), command, context, model.keys);
}

// The text an action is listed with: what it does, in words.
fn help_label(action: Action) -> const u8[:] { return action.about; }

// The keys of an action as the screen writes them, every one the bindings give it, joined by " or ".
fn help_keys(model: const Model&, command: Command, most: i64 = 0, width: i64 = 0) -> u8[>..] {
    // The keys this terminal is known to deliver first (an F-key first where `function_first`), then the rest; at most `most` of them (0: all), and fewer
    // where they would not fit `width` columns (0: any), so a key is never cut.
    var out: u8[>..] = [];
    var count = 0;
    for pass in 3 {
        for b in config_bindings(model.config) {
            if b.command != command { continue; }
            if pass == 0 && (!model.keys.function_first || b.code != loon_terminal::KeyCode.Function) { continue; }
            if pass < 2 && !arrives(b, model.keys) { continue; }
            if most > 0 && count >= most { break; }
            var one: u8[>..] = [];
            key_hint(b, one);
            if find(out[..], one[..]) >= 0 { continue; }
            let joined = loon::text_width(out[..]) + (if out.len > 0 { 4 } else { 0 }) + loon::text_width(one[..]);
            if width > 0 && out.len > 0 && joined > width { continue; }
            if out.len > 0 { out.append(" or "); }
            out.append(one[..]);
            count += 1;
        }
    }
    return out;
}

// The indices (into `ACTIONS`) the filter in the prompt matches: by what it does, its name or its keys.
fn help_entries(model: const Model&, out: i64[..MAX_HELP]&) {
    out.clear();
    let filter = trim(field_text(model.prompt));
    for i in ACTIONS.len {
        if out.len >= MAX_HELP { break; }
        let a = ACTIONS[i];
        let keys = help_keys(model, a.command);
        if detail_folded_has(a.about, filter) || detail_folded_has(a.name, filter) || detail_folded_has(keys[..], filter) {
            out.push(i);
        }
    }
}
