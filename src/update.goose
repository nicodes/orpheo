namespace orpheo;

import loon;
import std;

// The reducer. `update` takes one message, changes the model and appends any work it needs to `model.effects`. It
// does no input or output of its own, so tests drive it with plain values.

fn detail_focus_step(focus: Focus, forward: bool) -> Focus {
    return match focus {
        Files => if forward { Focus.Editor } else { Focus.Log },
        Editor => if forward { Focus.Log } else { Focus.Files },
        Log => if forward { Focus.Files } else { Focus.Editor },
    };
}

// Runs `after` once the open file has no unsaved changes left.
fn detail_continue(model: Model&, after: After) {
    model.after = After.Nothing;
    match after {
        Nothing => {},
        Quit => { model.effects.push(Effect.Quit); },
        Open o => {
            if o.index >= 0 && o.index < model.files.len {
                set(model.target, model.files[o.index].name[..]);
                model.effects.push(Effect.Load);
            }
        },
        Create => {
            set(model.target, buffer_text(model.prompt));
            model.effects.push(Effect.Create);
        },
    }
}

// Asks about unsaved changes first when there are any, then does `after`.
fn detail_guard(model: Model&, after: After) {
    if model.dirty {
        model.after = after;
        model.dialog = Dialog.Unsaved;
        return;
    }
    detail_continue(model, after);
}

fn detail_evaluate(model: Model&, unit: EvalUnit) {
    if !has_open_file(model) {
        log(model, LogLevel.Warning, "open a file to evaluate it");
        return;
    }
    let text = buffer_text(model.buffer);
    let span = if unit == EvalUnit.Block { block_at(text, buffer_caret(model.buffer)) } else { whole_document(text) };
    if !span.found {
        log(model, LogLevel.Warning, "nothing to evaluate: the caret is on a blank line");
        return;
    }
    engine_effect(model, EngineRequest.Evaluate { unit, span.first_line, span.last_line }, text[span.start..span.end]);
}

fn detail_command(model: Model&, command: Command) {
    match command {
        None => {},
        FocusNext => { model.focus = detail_focus_step(model.focus, true); },
        FocusPrevious => { model.focus = detail_focus_step(model.focus, false); },
        Evaluate => { detail_evaluate(model, model.caps.unit); },
        EvaluateDocument => { detail_evaluate(model, EvalUnit.Document); },
        Hush => { engine_effect(model, EngineRequest.Hush); },
        Save => {
            if has_open_file(model) { model.effects.push(Effect.Save); }
            else { log(model, LogLevel.Warning, "no file is open"); }
        },
        NewFile => {
            field_set(model.prompt, "");
            model.dialog = Dialog.NewFile;
        },
        Quit => { detail_guard(model, After.Quit); },
        ToggleEngine => {
            let running = model.status == EngineStatus.Running || model.status == EngineStatus.Starting;
            engine_effect(model, if running { EngineRequest.Stop } else { EngineRequest.Start });
        },
        Tempo => {
            if !model.caps.tempo {
                log(model, LogLevel.Warning, str("the ", model.caps.name[..], " engine cannot set a tempo"));
                return;
            }
            field_set(model.prompt, "");
            model.dialog = Dialog.Tempo;
        },
    }
}

fn detail_key_dialog(model: Model&, event: loon_terminal::Event, key: loon_terminal::Key, payload: const u8[:]) {
    let escape = key.code == loon_terminal::KeyCode.Escape;
    match model.dialog {
        None => {},
        Unsaved => {
            if key.code != loon_terminal::KeyCode.Character && !escape { return; }
            let c = detail_fold(key.scalar);
            if escape || c == 'c' {
                model.dialog = Dialog.None;
                model.after = After.Nothing;
            } else if c == 'y' || c == 's' {
                model.dialog = Dialog.None;
                model.effects.push(Effect.Save);
            } else if c == 'n' || c == 'd' {
                model.dialog = Dialog.None;
                model.dirty = false;
                detail_continue(model, model.after);
            }
        },
        NewFile => {
            if escape { model.dialog = Dialog.None; return; }
            if key.code == loon_terminal::KeyCode.Enter {
                let name = buffer_text(model.prompt);
                let problem = name_problem(name);
                if problem.len > 0 {
                    log(model, LogLevel.Error, str("cannot create \"", name, "\": ", problem));
                    return;
                }
                if file_index(model, name) >= 0 {
                    log(model, LogLevel.Error, str("cannot create \"", name, "\": a file with that name already exists"));
                    return;
                }
                model.dialog = Dialog.None;
                detail_guard(model, After.Create);
                return;
            }
            field_handle(model.prompt, event, payload);
        },
        Tempo => {
            if escape { model.dialog = Dialog.None; return; }
            if key.code == loon_terminal::KeyCode.Enter {
                let bpm, ok = parse_flt(trim(buffer_text(model.prompt)));
                if !ok || !(bpm > 0.0) {
                    log(model, LogLevel.Error, "the tempo must be a positive number of beats per minute");
                    return;
                }
                model.dialog = Dialog.None;
                engine_effect(model, EngineRequest.SetTempo { bpm });
                return;
            }
            field_handle(model.prompt, event, payload);
        },
    }
}

fn detail_key_files(model: Model&, key: loon_terminal::Key) {
    let count = model.files.len;
    match key.code {
        Up => { model.selected = max(0, model.selected - 1); },
        Down => { model.selected = max(0, min(count - 1, model.selected + 1)); },
        Home => { model.selected = 0; },
        End => { model.selected = max(0, count - 1); },
        Enter => {
            if model.selected < 0 || model.selected >= count { return; }
            if model.selected == model.open { model.focus = Focus.Editor; return; }
            detail_guard(model, After.Open { model.selected });
        },
        _ => {},
    }
}

fn detail_key_log(model: Model&, key: loon_terminal::Key) {
    let last = max(0, model.log.len - 1);
    let page = max(1, (model.size.height as i64) / 4);
    match key.code {
        Up => { model.log_scroll = min(last, model.log_scroll + 1); },
        Down => { model.log_scroll = max(0, model.log_scroll - 1); },
        PageUp => { model.log_scroll = min(last, model.log_scroll + page); },
        PageDown => { model.log_scroll = max(0, model.log_scroll - page); },
        Home => { model.log_scroll = last; },
        End => { model.log_scroll = 0; },
        _ => {},
    }
}

fn detail_terminal(model: Model&, event: loon_terminal::Event, payload: const u8[:]) {
    match event {
        Resize r => { model.size = r.size; },
        Interrupt i => {
            // Ctrl+C asks, like quitting; a hang-up or a termination cannot wait for an answer.
            if i.kind == loon_terminal::Interruption.Interrupt { detail_command(model, Command.Quit); }
            else { model.effects.push(Effect.Quit); }
        },
        Paste => {
            if model.dialog == Dialog.NewFile || model.dialog == Dialog.Tempo { field_handle(model.prompt, event, payload); }
            else if model.dialog == Dialog.None && model.focus == Focus.Editor && has_open_file(model) {
                buffer_handle(model.buffer, event, payload);
                refresh_dirty(model);
            }
        },
        Key k => {
            let key = k.key;
            if key.action == loon_terminal::KeyAction.Release { return; }
            if model.dialog != Dialog.None { detail_key_dialog(model, event, key, payload); return; }
            let command = command_for(key);
            if command != Command.None { detail_command(model, command); return; }
            match model.focus {
                Files => { detail_key_files(model, key); },
                Log => { detail_key_log(model, key); },
                Editor => {
                    if key.code == loon_terminal::KeyCode.Escape { model.focus = Focus.Files; return; }
                    if has_open_file(model) {
                        buffer_handle(model.buffer, event, payload);
                        refresh_dirty(model);
                    }
                },
            }
        },
        _ => {},
    }
}

fn detail_listed(model: Model&, ok: bool, text: const u8[:]) {
    if !ok {
        log(model, LogLevel.Error, str("cannot read the workspace ", model.workspace[..]));
        return;
    }
    var selected_name = line_of("");
    if model.selected >= 0 && model.selected < model.files.len { selected_name = model.files[model.selected].name; }
    model.files.clear();
    each_split(text, '\n') { if it.len > 0 { model.files.push(FileEntry { line_of(it) }); } };
    model.open = file_index(model, model.open_name[..]);
    let again = file_index(model, selected_name[..]);
    model.selected = if again >= 0 { again } else { max(0, min(model.selected, model.files.len - 1)) };
}

fn detail_loaded(model: Model&, ok: bool, text: const u8[:]) {
    if !ok {
        log(model, LogLevel.Error, str("cannot open ", model.target[..], ": ", text));
        return;
    }
    let normalised = buffer_set(model.buffer, text);
    model.saved.clear();
    model.saved.append(buffer_text(model.buffer));
    model.open_name = model.target;
    model.open = file_index(model, model.open_name[..]);
    if model.open >= 0 { model.selected = model.open; }
    model.dirty = false;
    model.focus = Focus.Editor;
    log(model, LogLevel.Info, str("opened ", model.open_name[..]));
    if normalised {
        log(model, LogLevel.Warning, str(model.open_name[..], ": tabs and CR line endings were converted; saving writes them converted"));
    }
}

fn detail_saved(model: Model&, ok: bool, text: const u8[:]) {
    if !ok {
        model.after = After.Nothing;
        log(model, LogLevel.Error, str("cannot save ", model.open_name[..], ": ", text));
        return;
    }
    model.saved.clear();
    model.saved.append(buffer_text(model.buffer));
    refresh_dirty(model);
    log(model, LogLevel.Info, str("saved ", model.open_name[..]));
    detail_continue(model, model.after);
}

fn detail_created(model: Model&, ok: bool, text: const u8[:]) {
    if !ok {
        log(model, LogLevel.Error, str("cannot create ", model.target[..], ": ", text));
        return;
    }
    log(model, LogLevel.Info, str("created ", model.target[..]));
    model.effects.push(Effect.Rescan);
    model.effects.push(Effect.Load);
}

fn detail_engine(model: Model&, event: EngineEvent, text: const u8[:]) {
    match event {
        Status s => { model.status = s.status; },
        Log l => { log(model, l.level, text); },
        EvalError e => {
            log(model, LogLevel.Error, str(model.open_name[..], ":", e.first_line, ": ", text));
        },
        Version => { set(model.version, text); },
        Tempo t => { model.tempo = t.bpm; },
    }
}

fn update(model: Model&, msg: Msg, text: const u8[:] = "") {
    match msg {
        Terminal t => { detail_terminal(model, t.event, text); },
        Engine e => { detail_engine(model, e.message, text); },
        Listed l => { detail_listed(model, l.ok, text); },
        Loaded l => { detail_loaded(model, l.ok, text); },
        Saved s => { detail_saved(model, s.ok, text); },
        Created c => { detail_created(model, c.ok, text); },
    }
}
