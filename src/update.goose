namespace orpheo;

import loon;
import std;

// The reducer. `update` takes one message, changes the model and appends any work it needs to `model.effects`. It
// does no input or output of its own, so tests drive it with plain values.

fn detail_level_slot(level: Level) -> i64 { return match level { Workspace => 0, File => 1, Pattern => 2 }; }

// True while keys go to the editor.
fn editing(model: const Model&) -> bool {
    return model.focus == PanelKind.Editor && model.level != Level.Workspace && has_open_file(model)
        && model.dialog == Dialog.None && !model.arranging;
}

// The editor's options for the current session as the reducer uses them.
fn detail_code_options(model: const Model&) -> loon::CodeEditorOptions { return code_options(model, model.current, true); }

// Keeps the focus on a panel that is shown, preferring `prefer`. When neither is shown it goes to the first panel
// other than the editor, so a layout change never starts typing by surprise.
fn detail_fix_focus(model: Model&, prefer: PanelKind) {
    var placement = Placement { .. };
    if !solve_view(model, placement) { return; }
    if placed_index(placement, prefer) >= 0 { model.focus = prefer; return; }
    if placed_index(placement, model.focus) >= 0 { return; }
    model.focus = placement.leaves[0].panel;
    for p in placement.leaves {
        if p.panel != PanelKind.Editor { model.focus = p.panel; return; }
    }
}

fn detail_focus_step(model: Model&, forward: bool, skip_editor: bool = false) {
    var placement = Placement { .. };
    if !solve_view(model, placement) { return; }
    let count = placement.leaves.len;
    var at = placed_index(placement, model.focus);
    for step in count {
        at = if at < 0 { 0 } else if forward { (at + 1) % count } else { (at + count - 1) % count };
        if skip_editor && placement.leaves[at].panel == PanelKind.Editor && count > 1 { continue; }
        break;
    }
    model.focus = placement.leaves[at].panel;
}

// Puts the editor's caret at the start of the pattern at index `pattern`.
fn detail_caret_to_pattern(model: Model&, pattern: i64) {
    let s = model.sessions[model.current];
    if pattern < 0 || pattern >= s.patterns.len { return; }
    loon::code_set_caret(current_code(model), loon::CodePosition { s.patterns[pattern].span.first_line - 1, 0 });
    model.sessions[model.current].focus_pattern = s.patterns[pattern].id;
}

// The byte range of 1-based lines first..last of `text`.
fn detail_lines(text: const u8[:], first: i64, last: i64) -> i64, i64 {
    var line = 1;
    var start = 0;
    var i = 0;
    while i < text.len && line < first {
        if text[i] == '\n' { line += 1; start = i + 1; }
        i += 1;
    }
    var end = start;
    while end < text.len {
        if text[end] == '\n' {
            if line == last { break; }
            line += 1;
        }
        end += 1;
    }
    return start, end;
}

// Sends the current session's text to its engine: the engine's unit, or the whole document. Soloed patterns are
// applied to the copy that is sent, never to the user's text.
// `line` (0-based), when given, stands for the caret: a pattern row's ▶ plays that pattern.
fn detail_evaluate(model: Model&, unit: EvalUnit, line: i64 = -1) {
    if !has_open_file(model) {
        log_add(model, LogLevel.Warning, "open a file to evaluate it");
        return;
    }
    var whole: u8[>..] = [];
    session_text(model, model.current, whole);
    let text = whole[..];
    let caret = if line >= 0 { offset_of(text, loon::CodePosition { line, 0 }) } else { offset_of(text, current_code(model).caret) };
    let span = if unit == EvalUnit.Block { block_at(text, caret) } else { whole_document(text) };
    if !span.found {
        log_add(model, LogLevel.Warning, "nothing to evaluate: the caret is on a blank line", model.current);
        return;
    }
    var spans:  PatternSpan[..MAX_PATTERNS] = [];
    var soloed: bool[..MAX_PATTERNS]        = [];
    {
        let s .= model.sessions[model.current];
        for p in s.patterns {
            spans.push(p.span);
            soloed.push(p.soloed);
        }
        // The engine names a pattern's events by its label line as sent.
        for &p in s.patterns { p.eval_line = p.span.first_line; }
        s.error_line = 0;
        s.error_text.clear();
    }
    detail_mark_error(model, model.current);
    var sent: u8[>..] = [];
    solo_copy(text, spans[..], soloed[..], sent);
    let start, end = detail_lines(sent[..], span.first_line, span.last_line);
    engine_effect(model, model.current, EngineRequest.Evaluate { unit, span.first_line, span.last_line }, sent[start..end]);
    flash_lines(model, span.first_line, span.last_line);
}

fn detail_current_pattern(model: Model&) -> i64 {
    if !has_open_file(model) || model.level == Level.Workspace {
        log_add(model, LogLevel.Warning, "open a file to mute or solo its patterns");
        return -1;
    }
    let p = focused_pattern(model);
    if p < 0 { log_add(model, LogLevel.Warning, "this file has no patterns ($: lines)", model.current); }
    return p;
}

// Mute toggles the pattern's marker in the source, as Strudel users do by hand, and evaluates again.
fn detail_mute(model: Model&, pattern: i64) {
    if pattern < 0 { return; }
    let s = model.sessions[model.current];
    if pattern >= s.patterns.len { return; }
    let span = s.patterns[pattern].span;
    // The marker is one character typed or deleted in the editor, so undo takes it back; the caret and selection stay
    // where they were in the text.
    var text: u8[>..] = [];
    session_text(model, model.current, text);
    let at = position_of(text[..], span.label_at);
    let editor .= current_code(model);
    let options = detail_code_options(model);
    let delta = if span.muted { -1 } else { 1 };
    fn moved(p: loon::CodePosition) -> loon::CodePosition {
        return if p.line == at.line && p.column > at.column { loon::CodePosition { p.line, p.column + delta } } else { p };
    }
    let anchor = moved(editor.anchor);
    let caret = moved(editor.caret);
    loon::code_set_caret(editor, at);
    if span.muted { loon::code_delete(editor, loon::CodeMotion.Right, options); }
    else { loon::code_insert(editor, "_", options); }
    loon::code_select(editor, anchor, caret);
    refresh_dirty(model);
    refresh_patterns(model, model.current);
    log_add(model, LogLevel.Info, str(if span.muted { "unmute " } else { "mute " }, s.patterns[pattern].display[..]), model.current);
    detail_evaluate(model, EvalUnit.Document);
}

// Solo is session state: it changes what is sent, not the user's text.
fn detail_solo(model: Model&, pattern: i64) {
    if pattern < 0 { return; }
    let s .= model.sessions[model.current];
    s.patterns[pattern].soloed = !s.patterns[pattern].soloed;
    log_add(model, LogLevel.Info, str(if s.patterns[pattern].soloed { "solo " } else { "unsolo " }, s.patterns[pattern].display[..]),
        model.current);
    detail_evaluate(model, EvalUnit.Document);
}

fn detail_open_selected(model: Model&) {
    if model.selected < 0 || model.selected >= model.files.len { return; }
    let name = model.files[model.selected].name;
    let existing = session_index(model, name[..]);
    if existing >= 0 {
        switch_session(model, existing);
        model.level = Level.File;
        model.focus = PanelKind.Editor;
        detail_fix_focus(model, PanelKind.Editor);
        return;
    }
    model.target = name;
    model.effects.push(Effect.Load);
}

fn detail_zoom_in(model: Model&) {
    model.zoomed = PanelKind.Editor;
    model.events_scroll = 0;
    match model.level {
        Workspace => { detail_open_selected(model); },
        File => {
            if editing_config(model) {
                model.focus = PanelKind.Editor;
                detail_fix_focus(model, PanelKind.Editor);
                return;
            }
            let p = focused_pattern(model);
            if p < 0 {
                log_add(model, LogLevel.Warning, "this file has no patterns ($: lines) to zoom into", model.current);
                return;
            }
            detail_caret_to_pattern(model, p);
            model.level = Level.Pattern;
            // The pattern's code has the keys, as a file's does when it opens; Esc leaves it for the panels.
            model.focus = PanelKind.Editor;
            detail_fix_focus(model, PanelKind.Editor);
        },
        Pattern => { model.focus = PanelKind.Editor; detail_fix_focus(model, PanelKind.Editor); },
    }
}

fn detail_zoom_out(model: Model&) {
    model.zoomed = PanelKind.Editor;
    model.events_scroll = 0;
    match model.level {
        Workspace => {},
        File => {
            model.level = Level.Workspace;
            let i = file_index(model, open_name(model));
            if i >= 0 { model.selected = i; }
            model.focus = PanelKind.FileTiles;
            detail_fix_focus(model, PanelKind.FileTiles);
        },
        Pattern => {
            model.level = Level.File;
            detail_fix_focus(model, PanelKind.PatternStrips);
        },
    }
}

// Moves the focused pattern (or, at the Workspace level, the selected file) by `step`.
fn detail_step_pattern(model: Model&, step: i64) {
    if model.level == Level.Workspace {
        model.selected = clamp(model.selected + step, 0, max(0, model.files.len - 1));
        return;
    }
    if !has_open_file(model) { return; }
    let s = model.sessions[model.current];
    if s.patterns.len == 0 { return; }
    let p = max(0, focused_pattern(model));
    let next = clamp(p + step, 0, s.patterns.len - 1);
    model.sessions[model.current].focus_pattern = s.patterns[next].id;
    if model.level == Level.Pattern { detail_caret_to_pattern(model, next); }
}

fn detail_command(model: Model&, command: Command, key: loon_terminal::Key) {
    if editing_config(model) && model.level != Level.Workspace && engine_command(command) {
        let save = key_of(model, Command.Save);
        log_add(model, LogLevel.Info, str(open_name(model), " is a configuration file, not patterns: nothing in it is played; ",
                                          save[..], " saves it and applies it"), model.current);
        return;
    }
    match command {
        None => {},
        FocusNext => { detail_focus_step(model, true); },
        FocusPrevious => { detail_focus_step(model, false); },
        Evaluate => {
            let unit = if has_open_file(model) { model.sessions[model.current].caps.unit } else { EvalUnit.Document };
            detail_evaluate(model, unit);
        },
        EvaluateDocument => { detail_evaluate(model, EvalUnit.Document); },
        Hush => {
            if has_open_file(model) { engine_effect(model, model.current, EngineRequest.Hush); }
            else { log_add(model, LogLevel.Warning, "no file is open"); }
        },
        Save => {
            if has_open_file(model) { model.effects.push(Effect.Save { model.current }); }
            else { log_add(model, LogLevel.Warning, "no file is open"); }
        },
        NewFile => {
            field_set(model.prompt, "");
            model.dialog = Dialog.NewFile;
        },
        Quit => {
            if any_dirty(model) > 0 {
                model.after = After.Quit;
                model.dialog = Dialog.Unsaved;
            } else {
                model.effects.push(Effect.Quit);
            }
        },
        ToggleEngine => {
            if !has_open_file(model) { log_add(model, LogLevel.Warning, "open a file to start its engine"); return; }
            let status = model.sessions[model.current].status;
            let running = status == EngineStatus.Running || status == EngineStatus.Starting;
            engine_effect(model, model.current, if running { EngineRequest.Stop } else { EngineRequest.Start });
        },
        Tempo => {
            if !has_open_file(model) { log_add(model, LogLevel.Warning, "open a file to set its tempo"); return; }
            let caps = model.sessions[model.current].caps;
            if !caps.tempo {
                log_add(model, LogLevel.Warning, str("the ", caps.name[..], " engine cannot set a tempo"), model.current);
                return;
            }
            field_set(model.prompt, "");
            model.dialog = Dialog.Tempo;
        },
        ZoomIn => { detail_zoom_in(model); },
        ZoomOut => {
            // A zoomed panel goes back into its layout first.
            if model.zoomed != PanelKind.Editor { model.zoomed = PanelKind.Editor; detail_fix_focus(model, model.focus); return; }
            detail_zoom_out(model);
        },
        Edit => {
            if model.level == Level.Workspace || !has_open_file(model) { return; }
            model.focus = PanelKind.Editor;
            detail_fix_focus(model, PanelKind.Editor);
        },
        LeaveEditor => {
            // Esc clears a selection first, as editors do, and leaves the editor when there is none.
            let editor .= current_code(model);
            if loon::code_has_selection(editor) { loon::code_set_caret(editor, editor.caret); }
            else { detail_focus_step(model, true, true); }
        },
        Find => {
            if !has_open_file(model) || model.level == Level.Workspace {
                log_add(model, LogLevel.Warning, "open a file to search it");
                return;
            }
            field_set(model.prompt, "");
            model.dialog = Dialog.Find;
            model.focus = PanelKind.Editor;
            detail_fix_focus(model, PanelKind.Editor);
        },
        ArrangeLayout => { if model.arranging { arrange_leave(model); } else { arrange_enter(model); } },
        CycleLayout => {
            let slot = detail_level_slot(model.level);
            if model.edited_on[slot] {
                model.edited_on[slot] = false;
                log_add(model, LogLevel.Info, "the unsaved changes to the layout were dropped");
            }
            model.layouts[slot] = (model.layouts[slot] + 1) % config_layout_count(model.config, model.level);
            let name = config_layout(model.config, model.level, model.layouts[slot]).name;
            log_add(model, LogLevel.Info, str("layout: ", name[..]));
            detail_fix_focus(model, model.focus);
        },
        ReloadConfig => { model.effects.push(Effect.ReadConfig { true }); },
        EditConfig => { edit_config(model, -1); },
        Help => {
            field_set(model.prompt, "");
            model.help_selected = 0;
            model.dialog = Dialog.Help;
        },
        NextPattern => { detail_step_pattern(model, 1); },
        PreviousPattern => { detail_step_pattern(model, -1); },
        Mute => { detail_mute(model, detail_current_pattern(model)); },
        Solo => { detail_solo(model, detail_current_pattern(model)); },
        MuteNumber => {
            if detail_current_pattern(model) < 0 { return; }
            let n = key.scalar - '1';
            if n >= model.sessions[model.current].patterns.len {
                log_add(model, LogLevel.Warning, str("there is no pattern ", n + 1), model.current);
                return;
            }
            detail_mute(model, n);
        },
        HidePanel => {
            if model.level != Level.Pattern || model.focus == PanelKind.Editor { return; }
            set_override(model, focused_pattern(model), model.focus, false);
            log_add(model, LogLevel.Info, str("hid ", panel_info(model.focus).title, " for this pattern (U shows it again)"));
            detail_focus_step(model, true, true);
        },
        ShowPanels => {
            if model.level != Level.Pattern { return; }
            clear_overrides(model, focused_pattern(model));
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
                model.saves_pending = 0;
                for i in model.sessions.len {
                    if model.sessions[i].dirty {
                        model.effects.push(Effect.Save { i });
                        model.saves_pending += 1;
                    }
                }
            } else if c == 'n' || c == 'd' {
                model.dialog = Dialog.None;
                if model.after == After.Quit { model.effects.push(Effect.Quit); }
                model.after = After.Nothing;
            }
        },
        Picker => { picker_key(model, event, key, payload); },
        Help => {
            if escape { model.dialog = Dialog.None; return; }
            var entries: i64[..MAX_HELP] = [];
            help_entries(model, entries);
            match key.code {
                Up => { model.help_selected = max(0, model.help_selected - 1); return; },
                Down => { model.help_selected = min(max(0, entries.len - 1), model.help_selected + 1); return; },
                PageUp => { model.help_selected = max(0, model.help_selected - 8); return; },
                PageDown => { model.help_selected = min(max(0, entries.len - 1), model.help_selected + 8); return; },
                Enter => {
                    if entries.len == 0 { return; }
                    let action = ACTIONS[entries[clamp(model.help_selected, 0, entries.len - 1)]];
                    model.dialog = Dialog.None;
                    detail_command(model, action.command, loon_terminal::Key { code: loon_terminal::KeyCode.Character, .. });
                    return;
                },
                _ => {},
            }
            if field_handle(model.prompt, event, payload) { model.help_selected = 0; }
        },
        SaveLayout => {
            if escape { model.dialog = Dialog.None; return; }
            if key.code == loon_terminal::KeyCode.Enter {
                var name: u8[>..] = [];
                name.append(trim(field_text(model.prompt)));
                model.dialog = Dialog.None;
                arrange_save(model, name[..]);
                return;
            }
            field_handle(model.prompt, event, payload);
        },
        NewFile => {
            if escape { model.dialog = Dialog.None; return; }
            if key.code == loon_terminal::KeyCode.Enter {
                // A name without an extension gets the workspace's default one.
                var name: u8[>..] = [];
                name.append(field_text(model.prompt));
                var dot = false;
                for c in name { if c == '.' { dot = true; } }
                if !dot && name.len > 0 { name.append(config_default_extension(model.config)); }
                let problem = name_problem(name[..]);
                if problem.len > 0 {
                    log_add(model, LogLevel.Error, str("cannot create \"", name[..], "\": ", problem));
                    return;
                }
                if file_index(model, name[..]) >= 0 {
                    log_add(model, LogLevel.Error, str("cannot create \"", name[..], "\": a file with that name already exists"));
                    return;
                }
                if !config_lists(model.config, name[..]) {
                    log_add(model, LogLevel.Warning, str(name[..], " has an extension the workspace does not list; ",
                                                         "it opens now, but add its extension under [workspace] to see it again"));
                }
                model.dialog = Dialog.None;
                set(model.target, name[..]);
                model.effects.push(Effect.Create);
                return;
            }
            field_handle(model.prompt, event, payload);
        },
        Tempo => {
            if escape { model.dialog = Dialog.None; return; }
            if key.code == loon_terminal::KeyCode.Enter {
                let bpm, ok = parse_flt(trim(field_text(model.prompt)));
                if !ok || !(bpm > 0.0) {
                    log_add(model, LogLevel.Error, "the tempo must be a positive number of beats per minute");
                    return;
                }
                model.dialog = Dialog.None;
                engine_effect(model, model.current, EngineRequest.SetTempo { bpm });
                return;
            }
            field_handle(model.prompt, event, payload);
        },
        Find => {
            // Enter finds the next match, Shift+Enter or Up the one before; Esc closes with the match selected.
            if escape || key.code == loon_terminal::KeyCode.Tab { model.dialog = Dialog.None; return; }
            let query = field_text(model.prompt);
            let editor .= current_code(model);
            if key.code == loon_terminal::KeyCode.Enter || key.code == loon_terminal::KeyCode.Down
                || key.code == loon_terminal::KeyCode.Up {
                let forward = !(key.modifiers.shift || key.code == loon_terminal::KeyCode.Up);
                if query.len > 0 && !loon::code_find(editor, query, forward, false, false) {
                    log_add(model, LogLevel.Info, str("no match for \"", query, "\""), model.current);
                }
                follow_caret(model);
                return;
            }
            if field_handle(model.prompt, event, payload) {
                loon::code_find(editor, field_text(model.prompt), true, true, false);
                follow_caret(model);
            }
        },
    }
}

// How many tiles a row of the file tiles holds, as drawn (panels/file_tiles.goose).
fn tile_columns(model: const Model&) -> i64 {
    var placement = Placement { .. };
    if !solve_view(model, placement) { return 1; }
    let i = placed_index(placement, PanelKind.FileTiles);
    if i < 0 { return 1; }
    if model.sessions.len == 0 { return 1; }
    let columns, _rows, _width, _height = tile_grid(panel_body(model, placement.leaves[i]), model.files.len);
    return columns;
}

fn detail_key_tiles(model: Model&, key: loon_terminal::Key) {
    let count = model.files.len;
    let columns = tile_columns(model);
    match key.code {
        Up => { if model.selected >= columns { model.selected -= columns; } },
        Down => { model.selected = min(max(0, count - 1), model.selected + columns); },
        Home => { model.selected = 0; },
        End => { model.selected = max(0, count - 1); },
        _ => {},
    }
}

fn detail_key_strips(model: Model&, key: loon_terminal::Key) {
    match key.code {
        Up => { detail_step_pattern(model, -1); },
        Down => { detail_step_pattern(model, 1); },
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

fn detail_edited(model: Model&) {
    refresh_dirty(model);
    refresh_patterns(model, model.current);
    // The error mark moves with the text it was put on.
    let line = error_line_now(model, model.current);
    if line > 0 { model.sessions[model.current].error_line = line; }
    detail_keep_in_pattern(model);
    follow_caret(model);
}

// The lines the editor shows at the Pattern level, 1-based: the focused pattern's, and the line after it so a line can
// be added at its end. The code panel draws only these; the caret is kept inside them.
fn pattern_view_lines(model: const Model&) -> i64, i64 {
    let p = focused_pattern(model);
    if p < 0 { return 0, 0; }
    let s = model.sessions[model.current];
    let span = s.patterns[p].span;
    var limit = loon::code_line_count(current_view(model));
    if p + 1 < s.patterns.len { limit = s.patterns[p + 1].span.first_line - 1; }
    return span.first_line, max(span.first_line, min(limit, span.last_line + 1));
}

// WORKAROUND (Loon): `CodeEditor` cannot restrict editing to a range of lines, so at the Pattern level the caret is put
// back inside the pattern's lines after every key and click (Ctrl+A still selects the whole document).
fn detail_keep_in_pattern(model: Model&) {
    if model.level != Level.Pattern || !has_open_file(model) { return; }
    let first, last = pattern_view_lines(model);
    if first <= 0 { return; }
    let editor .= current_code(model);
    let caret = editor.caret;
    if caret.line < first - 1 { loon::code_set_caret(editor, loon::CodePosition { first - 1, 0 }, loon::code_has_selection(editor)); }
    else if caret.line > last - 1 {
        loon::code_set_caret(editor, loon::CodePosition { last - 1, loon::code_line(editor, last - 1).len }, loon::code_has_selection(editor));
    }
}

// Passes an event to the current editor and keeps the model in step with what it did.
fn detail_code_event(model: Model&, event: loon_terminal::Event, payload: const u8[:]) {
    let options = detail_code_options(model);
    match loon::code_handle(current_code(model), event, payload, options, model.now) {
        Ignored => {},
        Handled => { detail_keep_in_pattern(model); follow_caret(model); },
        Edited => { detail_edited(model); },
        Copied => {
            model.copied = true;
            // A cut also changes the text.
            detail_edited(model);
        },
    }
}

// The panel under a screen cell, or -1.
fn detail_panel_at(model: const Model&, x: i32, y: i32, placement: Placement&) -> i64 {
    if !solve_view(model, placement) { return -1; }
    for i in placement.leaves.len {
        if loon::contains(placement.leaves[i].rect, x, y) { return i; }
    }
    return -1;
}

// ---- The mouse ----
//
// Each report goes through the pointer (pointer.goose) against the zones the last paint registered (controls.goose),
// and the action it gives runs here. The code takes its own gestures from Loon's editor: a press on it, the drag and
// release that follow, and the wheel over it. A press on a panel focuses it at once; a click (the release on the same
// zone) runs the control.

// The key `code` (or character) typed into the open dialog: its OK and Cancel, and the help list's rows, answer like
// keys.
fn detail_type(model: Model&, code: loon_terminal::KeyCode, scalar: i64 = 0) {
    if model.dialog == Dialog.None { return; }
    let key = loon_terminal::Key { code: code, scalar: scalar, .. };
    detail_key_dialog(model, loon_terminal::Event.Key { key }, key, "");
}

fn detail_run(model: Model&, command: Command) {
    detail_command(model, command, loon_terminal::Key { code: loon_terminal::KeyCode.Character, .. });
}

// Puts layout `index` of the level in use, as F3 does.
fn detail_set_layout(model: Model&, index: i64) {
    let slot = detail_level_slot(model.level);
    let count = config_layout_count(model.config, model.level);
    let next = ((index % count) + count) % count;
    if next == model.layouts[slot] { return; }
    if model.edited_on[slot] {
        model.edited_on[slot] = false;
        log_add(model, LogLevel.Info, "the unsaved changes to the layout were dropped");
    }
    model.layouts[slot] = next;
    model.zoomed = PanelKind.Editor;
    log_add(model, LogLevel.Info, str("layout: ", config_layout(model.config, model.level, next).name[..]));
    detail_fix_focus(model, model.focus);
}

fn detail_panel_kind(index: i64) -> PanelKind { return PANELS[clamp(index, 0, PANELS.len - 1)].kind; }

fn detail_mouse(model: Model&, event: loon_terminal::Event, mouse: loon_terminal::Mouse, payload: const u8[:]) {
    let held = pointer::captured(model.pointer);
    let action = pointer::event(model.pointer, model.zones, mouse, model.now);
    let code = has_open_file(model) && model.level != Level.Workspace
               && (model.dialog == Dialog.None || model.dialog == Dialog.Find) && !model.layout_menu;
    let on_code = match action {
        Press p => p.zone.id == T_EDITOR,
        Wheel w => w.zone.id == T_EDITOR,
        _ => held.id == T_EDITOR || (current_code_dragging(model) && mouse.action != loon_terminal::MouseAction.Scroll),
    };
    if code && on_code {
        if mouse.action == loon_terminal::MouseAction.Press && mouse.button == loon_terminal::MouseButton.Left {
            model.focus = PanelKind.Editor;
        }
        detail_code_event(model, event, payload);
        return;
    }
    match action {
        Press p => {
            if p.button != loon_terminal::MouseButton.Left || model.dialog != Dialog.None || model.layout_menu { return; }
            if p.zone.id == T_PANEL { detail_focus_panel(model, detail_panel_kind(p.zone.arg)); }
        },
        Click c => {
            if c.button == loon_terminal::MouseButton.Left { detail_clicked(model, c.zone, c.count); }
        },
        Wheel w => { detail_wheel(model, w.zone, w.delta, w.modifiers.shift); },
        DragStart d => { if d.zone.id == T_DIVIDER { detail_divider_drag(model, d.x); } },
        Drag d => { if d.zone.id == T_DIVIDER { detail_divider_drag(model, d.x); } },
        Drop d => { if d.zone.id == T_DIVIDER { detail_divider_drag(model, d.x); } },
        _ => {},
    }
}

fn detail_arrange_zone(id: i64) -> bool { return id == T_ARRANGE_TITLE || id == T_ARRANGE_REMOVE || id == T_ARRANGE_SPLIT; }

// The mouse in the layout mode: the title, × and split chips through the pointer; borders as `arrange_mouse` has them.
fn detail_arrange_pointer(model: Model&, mouse: loon_terminal::Mouse) {
    let held = pointer::captured(model.pointer);
    let under = pointer::at(model.zones, mouse.x, mouse.y, pointer::CLICK | pointer::DRAG);
    let action = pointer::event(model.pointer, model.zones, mouse, model.now);
    let pressing = mouse.action == loon_terminal::MouseAction.Press;
    if !detail_arrange_zone(held.id) && !(pressing && detail_arrange_zone(under.id)) {
        arrange_mouse(model, mouse);
        return;
    }
    match action {
        Press p => {
            if p.zone.id != T_ARRANGE_SPLIT && p.zone.arg < model.arrange.nodes.len { model.arrange_cell = p.zone.arg; }
        },
        Click c => {
            if c.zone.id == T_ARRANGE_REMOVE { arrange_remove(model); }
            else if c.zone.id == T_ARRANGE_SPLIT { arrange_split(model, if c.zone.arg == 0 { SplitAxis.Row } else { SplitAxis.Column }); }
        },
        Drop d => {
            // A title dropped on another title swaps the two panels.
            if d.zone.id == T_ARRANGE_TITLE && d.target.id == T_ARRANGE_TITLE && d.target.arg != d.zone.arg {
                detail_arrange_step(model, true);
                if layout_swap(model.arrange, d.zone.arg, d.target.arg) { model.arrange_cell = d.target.arg; }
            }
        },
        _ => {},
    }
}

// The code's width dragged to column `x`: the split the code and its neighbour share, as the layout mode's border drag
// does, kept as this level's edited layout (Esc in the layout mode or another layout drops it; F4 then s saves it).
fn detail_divider_drag(model: Model&, x: i32) {
    var placement = Placement { .. };
    if !solve_view(model, placement) { return; }
    let layout = view_layout(model);
    let e = placed_index(placement, PanelKind.Editor);
    if e < 0 { return; }
    let r = placement.leaves[e].rect;
    var other = -1;
    for i in placement.leaves.len { if loon::contains(placement.leaves[i].rect, r.x + r.width, r.y) { other = i; } }
    if other < 0 { return; }
    let a: i64 = placement.leaves[e].node;
    let b: i64 = placement.leaves[other].node;
    var split = parent_of(layout, a);
    while split >= 0 && !(b > split && b < subtree_end(layout, split)) { split = parent_of(layout, split); }
    if split < 0 || split_axis(layout.nodes[split]) != SplitAxis.Row { return; }
    var child = a;
    while parent_of(layout, child) != split { child = parent_of(layout, child); }
    model.arrange = layout;
    model.arrange.automatic = false;
    model.arrange_drag = split;
    model.arrange_drag_child = child;
    model.arrange_drag_row = true;
    detail_drag_to(model, placement, layout, x);
    model.arrange_drag = -1;
    let slot = detail_level_slot(model.level);
    model.edited[slot] = model.arrange;
    model.edited_on[slot] = true;
}

fn current_code_dragging(model: const Model&) -> bool {
    return has_open_file(model) && model.level != Level.Workspace && current_view(model).dragging;
}

fn detail_focus_panel(model: Model&, kind: PanelKind) {
    model.focus = kind;
    detail_fix_focus(model, kind);
}

fn detail_clicked(model: Model&, zone: pointer::Zone, count: i32) {
    let id = zone.id;
    // An open list or prompt takes the clicks: its rows and buttons, and outside it, closing.
    if model.layout_menu {
        if id == T_LAYOUT_ROW && zone.arg >= 0 { model.layout_menu = false; detail_set_layout(model, zone.arg); }
        else if id == T_BACKDROP || id == T_LAYOUT { model.layout_menu = false; }
        return;
    }
    if model.dialog == Dialog.Help {
        if id == T_HELP_ROW && zone.arg >= 0 {
            model.help_selected = zone.arg;
            detail_type(model, loon_terminal::KeyCode.Enter);
        } else if id == T_BACKDROP || id == T_MENU { detail_type(model, loon_terminal::KeyCode.Escape); }
        return;
    }
    if model.dialog == Dialog.Unsaved {
        if id == T_OK { detail_type(model, loon_terminal::KeyCode.Character, 'y'); }
        else if id == T_DISCARD { detail_type(model, loon_terminal::KeyCode.Character, 'n'); }
        else if id == T_CANCEL { detail_type(model, loon_terminal::KeyCode.Escape); }
        return;
    }
    if model.dialog != Dialog.None {
        if id == T_OK { detail_type(model, loon_terminal::KeyCode.Enter); }
        else if id == T_CANCEL { detail_type(model, loon_terminal::KeyCode.Escape); }
        return;
    }
    if id == T_CRUMB {
        if zone.arg == 0 { while model.level != Level.Workspace { detail_zoom_out(model); } }
        else if model.level == Level.Pattern { detail_zoom_out(model); }
    } else if id == T_PLAY { detail_run(model, Command.EvaluateDocument); }
    else if id == T_PLAY_ROW {
        // One pattern, as Ctrl+Enter plays the pattern at the caret.
        if !has_open_file(model) { return; }
        let s = model.sessions[model.current];
        if zone.arg < 0 || zone.arg >= s.patterns.len { return; }
        detail_evaluate(model, s.caps.unit, s.patterns[zone.arg].span.first_line - 1);
    }
    else if id == T_HUSH { detail_run(model, Command.Hush); }
    else if id == T_ENGINE { detail_run(model, Command.ToggleEngine); }
    else if id == T_LAYOUT { model.layout_menu = true; }
    else if id == T_MENU { detail_run(model, Command.Help); }
    else if id == T_HINT {
        var hints: Hint[..MAX_HINTS] = [];
        line_hints(model, hints);
        if zone.arg >= 0 && zone.arg < hints.len && hints[zone.arg].command != Command.None { detail_run(model, hints[zone.arg].command); }
    } else if id == T_BADGE { detail_run(model, if editing(model) { Command.LeaveEditor } else { Command.Edit }); }
    else if id == T_STATUS { model.zoomed = PanelKind.Log; detail_focus_panel(model, PanelKind.Log); }
    else if id == T_FILE {
        if zone.arg < 0 || zone.arg >= model.files.len { return; }
        model.focus = PanelKind.FileTiles;
        if (zone.arg == model.selected || count >= 2) && model.level == Level.Workspace {
            model.selected = zone.arg;
            detail_open_selected(model);
        } else { model.selected = zone.arg; }
    } else if id == T_NEW_FILE { detail_run(model, Command.NewFile); }
    else if id == T_PATTERN || id == T_INTO {
        if !has_open_file(model) { return; }
        let s = model.sessions[model.current];
        if zone.arg < 0 || zone.arg >= s.patterns.len { return; }
        let already = s.patterns[zone.arg].id == s.focus_pattern;
        detail_step_pattern(model, zone.arg - max(0, focused_pattern(model)));
        if (id == T_INTO || already || count >= 2) && model.level == Level.File { detail_zoom_in(model); }
    } else if id == T_MUTE || id == T_SOLO {
        if !has_open_file(model) { return; }
        let s = model.sessions[model.current];
        if zone.arg < 0 || zone.arg >= s.patterns.len { return; }
        detail_step_pattern(model, zone.arg - max(0, focused_pattern(model)));
        detail_run(model, if id == T_MUTE { Command.Mute } else { Command.Solo });
    } else if id == T_PREVIOUS { detail_run(model, Command.PreviousPattern); }
    else if id == T_NEXT { detail_run(model, Command.NextPattern); }
    else if id == T_TEMPO { detail_run(model, Command.Tempo); }
    else if id == T_TEMPO_DOWN || id == T_TEMPO_UP { detail_nudge_tempo(model, if id == T_TEMPO_UP { 1.0 } else { -1.0 }); }
    else if id == T_ELEMENT { detail_select_source(model, zone.arg); }
    else if id == T_PANEL {
        // A double click zooms the panel to the whole view, and back.
        if count == 2 {
            let kind = detail_panel_kind(zone.arg);
            model.zoomed = if model.zoomed == kind { PanelKind.Editor } else { kind };
            detail_focus_panel(model, kind);
        }
    }
}

fn detail_wheel(model: Model&, zone: pointer::Zone, delta: i32, shift: bool) {
    let id = zone.id;
    if model.layout_menu { return; }
    if model.dialog == Dialog.Help {
        if id == T_HELP_ROW || id == T_BACKDROP {
            var entries: i64[..MAX_HELP] = [];
            help_entries(model, entries);
            model.help_selected = clamp(model.help_selected + delta, 0, max(0, entries.len - 1));
        }
        return;
    }
    if model.dialog != Dialog.None { return; }
    if id == T_LAYOUT { detail_set_layout(model, model.layouts[detail_level_slot(model.level)] + delta); }
    else if id == T_FILES || id == T_FILE {
        if model.files.len > 0 { model.selected = clamp(model.selected + delta, 0, model.files.len - 1); }
    } else if id == T_TEMPO || id == T_TEMPO_DOWN || id == T_TEMPO_UP {
        // Up raises the tempo; Shift by ten.
        detail_nudge_tempo(model, (if shift { 10.0 } else { 1.0 }) * (-delta as f64));
    } else if id == T_EVENTS { model.events_scroll = clamp(model.events_scroll + delta, -MAX_EVENTS, MAX_EVENTS); }
    else if id == T_PANEL {
        let kind = detail_panel_kind(zone.arg);
        if kind == PanelKind.Log {
            if delta < 0 { model.log_scroll = min(max(0, model.log.len - 1), model.log_scroll + 3); }
            else { model.log_scroll = max(0, model.log_scroll - 3); }
        } else if kind == PanelKind.EventsTable { model.events_scroll = clamp(model.events_scroll + delta, -MAX_EVENTS, MAX_EVENTS); }
    }
}

fn detail_terminal(model: Model&, event: loon_terminal::Event, payload: const u8[:]) {
    match event {
        Resize r => {
            model.size = r.size;
            detail_fix_focus(model, model.focus);
        },
        Interrupt i => {
            // Ctrl+C copies a selection in the editor (it arrives as an interruption); otherwise it asks, like
            // quitting. A hang-up or a termination cannot wait for an answer.
            if i.kind == loon_terminal::Interruption.Interrupt {
                if editing(model) && loon::code_has_selection(current_view(model)) {
                    loon::code_copy(current_code(model));
                    model.copied = true;
                    return;
                }
                detail_command(model, Command.Quit, loon_terminal::Key { code: loon_terminal::KeyCode.Character, .. });
            } else { model.effects.push(Effect.Quit); }
        },
        Paste => {
            if model.dialog == Dialog.NewFile || model.dialog == Dialog.Tempo || model.dialog == Dialog.Find
                || model.dialog == Dialog.Picker || model.dialog == Dialog.SaveLayout || model.dialog == Dialog.Help {
                field_handle(model.prompt, event, payload);
            } else if editing(model) { detail_code_event(model, event, payload); }
        },
        Mouse m => {
            if model.arranging {
                if model.dialog == Dialog.None { detail_arrange_pointer(model, m.mouse); }
                return;
            }
            detail_mouse(model, event, m.mouse, payload);
        },
        Key k => {
            let key = k.key;
            if key.action == loon_terminal::KeyAction.Release { return; }
            // Any key closes the layout menu; Escape does nothing else.
            if model.layout_menu {
                model.layout_menu = false;
                if key.code == loon_terminal::KeyCode.Escape { return; }
            }
            if model.dialog != Dialog.None { detail_key_dialog(model, event, key, payload); return; }
            if model.arranging {
                if arrange_key(model, key) { return; }
                // Outside the mode's own keys, only those that leave the layout alone.
                let command = command_in(config_bindings(model.config), key, false);
                if command == Command.Quit || command == Command.ReloadConfig || command == Command.Hush
                    || command == Command.EvaluateDocument || command == Command.Save || command == Command.ArrangeLayout {
                    detail_command(model, command, key);
                }
                return;
            }
            let typing = editing(model);
            let command = command_in(config_bindings(model.config), key, typing);
            if command != Command.None { detail_command(model, command, key); return; }
            if typing {
                detail_code_event(model, event, payload);
                return;
            }
            match model.focus {
                FileTiles => { detail_key_tiles(model, key); },
                Log => { detail_key_log(model, key); },
                PatternStrips => { detail_key_strips(model, key); },
                _ => {},
            }
        },
        _ => {},
    }
}

fn detail_listed(model: Model&, ok: bool, text: const u8[:]) {
    if !ok {
        log_add(model, LogLevel.Error, str("cannot read the workspace ", model.workspace[..]));
        return;
    }
    var selected_name = line_of("");
    if model.selected >= 0 && model.selected < model.files.len { selected_name = model.files[model.selected].name; }
    model.files.clear();
    each_split(text, '\n') { if it.len > 0 && config_lists(model.config, it) { model.files.push(FileEntry { line_of(it) }); } };
    let again = file_index(model, selected_name[..]);
    model.selected = if again >= 0 { again } else { max(0, min(model.selected, model.files.len - 1)) };
    // First start: a workspace with one pattern file opens it.
    let first = !model.listed_once;
    model.listed_once = true;
    if first && model.open_lone && model.files.len == 1 && model.sessions.len == 0 && model.level == Level.Workspace {
        model.selected = 0;
        detail_open_selected(model);
    }
}

// A file was read for `target`: it becomes a new session, in the editor, with its engine starting.
fn detail_loaded(model: Model&, ok: bool, text: const u8[:]) {
    if !ok {
        log_add(model, LogLevel.Error, str("cannot open ", model.target[..], ": ", text));
        return;
    }
    // The editor keeps the bytes as they are: tabs, CRLF and mixed line endings all save back unchanged.
    let index = model.sessions.len;
    model.sessions.push(Session { name: model.target, caps: model.default_caps, saved_hash: text_hash(text),
                                  saved_len: text.len, .. });
    detail_doc_store(model, index, text);
    switch_session(model, index);
    refresh_patterns(model, index);
    let file = file_index(model, model.target[..]);
    if file >= 0 { model.selected = file; }
    model.level = Level.File;
    model.focus = PanelKind.Editor;
    detail_fix_focus(model, PanelKind.Editor);
    log_add(model, LogLevel.Info, str("opened ", model.target[..]), index);
    engine_effect(model, index, EngineRequest.Start);
}

// Opens a configuration file for editing: `part` 0 the user's config.toml, 2 the workspace's orpheo.toml, or -1 for
// the next one: the user's first, then from one to the other. An open one is switched to.
fn edit_config(model: Model&, part: i32) {
    var want = part;
    if want < 0 {
        want = if editing_config(model) && model.sessions[model.current].part == 0 { 2 } else { 0 };
        if want == 0 && model.config_path.len == 0 { want = 2; }
    }
    if want == 0 && model.config_path.len == 0 {
        log_add(model, LogLevel.Warning, "there is no place for your config.toml: none of its folders is set (see orpheo --help)");
        return;
    }
    for i in model.sessions.len {
        if model.sessions[i].part == want {
            switch_session(model, i);
            detail_show_config(model);
            return;
        }
    }
    model.effects.push(Effect.OpenConfig { want });
}

fn detail_show_config(model: Model&) {
    model.level = Level.File;
    model.focus = PanelKind.Editor;
    detail_fix_focus(model, PanelKind.Editor);
}

fn detail_config_opened(model: Model&, part: i32, ok: bool, found: bool, text: const u8[:]) {
    let path = config_file_path(model, part);
    if !ok {
        log_add(model, LogLevel.Error, str("cannot open ", path[..], ": ", text));
        return;
    }
    let index = model.sessions.len;
    var name = line_of(if part == 0 { CONFIG_FILE } else { WORKSPACE_CONFIG_FILE });
    // A file not there yet starts from a text that is not saved: it is written only when saved.
    model.sessions.push(Session { name: name, part: part, caps: EngineCaps { name: line_of("none"), dialect: Dialect.Plain, .. },
                                  saved_hash: if found { text_hash(text) } else { 0 }, saved_len: if found { text.len } else { -1 }, .. });
    detail_doc_store(model, index, text);
    switch_session(model, index);
    model.sessions[index].dirty = !found;
    detail_config_problems(model, part);
    detail_show_config(model);
    log_add(model, LogLevel.Info, str(if found { "editing " } else { "new " }, display_path(model, path[..])[..],
                                      if found { "" } else { ", from the defaults" },
                                      "; ", key_of(model, Command.Save)[..],
                                      " saves it and applies it, and its mistakes are marked on their lines"), index);
}

// Puts the problems noted for configuration file `part` on the session that edits it, if one does.
fn detail_config_problems(model: Model&, part: i32) {
    for i in model.sessions.len {
        if model.sessions[i].part != part { continue; }
        model.sessions[i].problems.clear();
        let name = model.sessions[i].name;
        let notes = if part == 0 { model.config_notes_user[..] } else { model.config_notes_local[..] };
        each_split(notes, '\n') {
            // "name:line: message"
            if it.len <= name.len + 1 || it[..name.len] != name[..] || it[name.len] != ':' { return; }
            var at = name.len + 1;
            var line = 0 as i64;
            while at < it.len && it[at] >= '0' && it[at] <= '9' {
                line = line * 10 + (it[at] - '0') as i64;
                at += 1;
            }
            if at + 1 >= it.len || it[at] != ':' || line <= 0 || model.sessions[i].problems.len >= MAX_PROBLEMS { return; }
            model.sessions[i].problems.push(Problem { line, line_of(it[at + 2..]) });
        };
        mark_problems(model, i);
    }
}

fn detail_saved(model: Model&, session: i64, ok: bool, text: const u8[:]) {
    if model.saves_pending > 0 { model.saves_pending -= 1; }
    let name = model.sessions[session].name;
    if !ok {
        model.after = After.Nothing;
        log_add(model, LogLevel.Error, str("cannot save ", name[..], ": ", text), session);
        return;
    }
    var saved: u8[>..] = [];
    session_text(model, session, saved);
    model.sessions[session].saved_hash = text_hash(saved[..]);
    model.sessions[session].saved_len = saved.len;
    if model.sessions[session].editor >= 0 { loon::code_mark_saved(session_code(model, session)); }
    model.sessions[session].dirty = false;
    log_add(model, LogLevel.Info, str("saved ", name[..]), session);
    // A configuration file applies when it is saved.
    if model.sessions[session].part >= 0 { model.effects.push(Effect.ReadConfig { true }); }
    if model.saves_pending == 0 && model.after == After.Quit {
        model.after = After.Nothing;
        model.effects.push(Effect.Quit);
    }
}

fn detail_created(model: Model&, ok: bool, text: const u8[:]) {
    if !ok {
        log_add(model, LogLevel.Error, str("cannot create ", model.target[..], ": ", text));
        return;
    }
    log_add(model, LogLevel.Info, str("created ", model.target[..]));
    model.effects.push(Effect.Rescan);
    model.effects.push(Effect.Load);
}

// A configuration file's text. The user's file starts a new configuration from the built-in one; the workspace's
// is read over it, and then the result is put in use. A level keeps the layout it shows when that layout is still
// there; at start, each level takes its configured start layout.
fn detail_same_extensions(a: const Config&, b: const Config&) -> bool {
    if a.extensions.len != b.extensions.len { return false; }
    for i in a.extensions.len { if a.extensions[i].text[..] != b.extensions[i].text[..] { return false; } }
    return true;
}

fn detail_config_file(model: Model&, part: i32, found: bool, both: u64, text: const u8[:]) {
    var notes: u8[>..] = [];
    // Notes name a file by its name, with the line; its whole path is said once, when it is first read.
    let path = if part == 0 { copy(model.config_path) } else if part == 1 { layouts_path(model) } else { join_path(model.workspace[..], WORKSPACE_CONFIG_FILE) };
    var name_at = path.len;
    while name_at > 0 && path[name_at - 1] != '/' && path[name_at - 1] != '\\' { name_at -= 1; }
    let name = path[name_at..];
    // The paths are not said at start (they are chatter there): the help list and F6 lead to the files, and a note
    // about a file names it with its line.
    if part == 0 {
        model.config_next = Config { .. };
        if found { config_read(model.config_next, text, name, notes); }
    } else if part == 1 {
        // Orpheo's own layouts file: its layouts are also kept apart, to be written back when one more is saved.
        model.owned.clear();
        for &id in model.owned_start { id.clear(); }
        if found {
            var own = Config { .. };
            if config_read(own, text, name, notes) {
                for l in own.layouts {
                    model.owned.push(l);
                    config_put_layout(model.config_next, l);
                }
                // Start layouts chosen in layout mode replace config.toml's.
                for level in [Level.Workspace, Level.File, Level.Pattern] {
                    let id = config_start(own, level);
                    if id.len == 0 { continue; }
                    model.owned_start[detail_level_slot(level)].append(id);
                    config_set_start(model.config_next, level, id);
                }
            }
        }
    } else if found {
        config_read(model.config_next, text, name, notes);
    }
    each_split(notes[..], '\n') { if it.len > 0 { log_add(model, LogLevel.Warning, it); } };
    if part == 0 || part == 2 {
        if part == 0 {
            model.config_notes_user.clear();
            model.config_notes_user.append(notes[..]);
        } else {
            model.config_notes_local.clear();
            model.config_notes_local.append(notes[..]);
        }
        detail_config_problems(model, part);
    }
    if part != 2 { return; }
    for level in [Level.Workspace, Level.File, Level.Pattern] {
        let slot = detail_level_slot(level);
        var at = -1;
        if model.config_loaded {
            let shown = config_layout(model.config, level, model.layouts[slot]);
            at = config_layout_index(model.config_next, level, shown.id[..]);
        }
        if at < 0 {
            let start = config_start(model.config_next, level);
            at = if start.len > 0 { config_layout_index(model.config_next, level, start) } else { 0 };
            if at < 0 {
                log_add(model, LogLevel.Warning, str("the start layout '", start, "' is not a ", level_name(level),
                                                     " layout; the first is used"));
                at = 0;
            }
        }
        model.layouts[slot] = at;
    }
    // The files the workspace lists may have changed with it.
    if model.config_loaded && (model.config_next.workspace_all != model.config.workspace_all
                               || model.config_next.extensions.len != model.config.extensions.len
                               || !detail_same_extensions(model.config_next, model.config)) {
        model.effects.push(Effect.Rescan);
    }
    model.config = model.config_next;
    model.theme = config_theme(model.config, model.theme.profile);
    // Said on every reading after the first (Ctrl+R, or a file that changed); at start, only the notes are said.
    if model.config_loaded { log_add(model, LogLevel.Info, "configuration read"); }
    model.config_hash = both;
    model.config_loaded = true;
    detail_fix_focus(model, model.focus);
}

fn detail_engine(model: Model&, session: i64, event: EngineEvent, text: const u8[:]) {
    if session < 0 || session >= model.sessions.len { return; }
    match event {
        Status s => { model.sessions[session].status = s.status; },
        Log l => { log_add(model, l.level, text, session); },
        EvalError e => {
            model.sessions[session].error_line = e.first_line;
            set(model.sessions[session].error_text, text);
            detail_mark_error(model, session);
            log_add(model, LogLevel.Error, str(model.sessions[session].name[..], ":", e.first_line, ": ", text), session);
        },
        Version => { set(model.sessions[session].version, text); },
        Tempo t => { model.sessions[session].tempo = t.bpm; },
    }
}

fn update(model: Model&, msg: Msg, text: const u8[:] = "") {
    detail_update(model, msg, text);
    detail_want_preview(model);
}

// The launcher shows the start of the selected file: asked for when the selection moves to another file.
let PREVIEW_BYTES = 2048;

fn detail_want_preview(model: Model&) {
    if model.level != Level.Workspace || model.sessions.len > 0 || model.files.len == 0 { return; }
    let i = clamp(model.selected, 0, model.files.len - 1);
    if model.preview_for[..] == model.files[i].name[..] { return; }
    model.preview_for = model.files[i].name;
    model.preview.clear();
    model.effects.push(Effect.Preview);
}

fn detail_update(model: Model&, msg: Msg, text: const u8[:]) {
    match msg {
        Terminal t => {
            detail_terminal(model, t.event, text);
            let context = level_bit(model.level) + (if editing(model) { 8 } else { 0 }) + (if model.arranging { 16 } else { 0 })
                          + (if editing_config(model) { 32 } else { 0 });
            if context != model.hint_context {
                model.hint_context = context;
                model.hint_page = 0;
            }
        },
        Engine e => { detail_engine(model, e.session, e.message, text); },
        Frame f => { if f.session >= 0 && f.session < model.sessions.len { observe_frame(model, f.session); } },
        Listed l => { detail_listed(model, l.ok, text); },
        Previewed p => {
            model.preview.clear();
            if p.ok { model.preview.append(text[..min(text.len, PREVIEW_BYTES)]); }
        },
        Loaded l => { detail_loaded(model, l.ok, text); },
        Saved s => { detail_saved(model, s.session, s.ok, text); },
        Created c => { detail_created(model, c.ok, text); },
        ConfigFile c => { detail_config_file(model, c.part, c.found, c.hash, text); },
        ConfigOpened c => { detail_config_opened(model, c.part, c.ok, c.found, text); },
        LayoutsWritten w => {
            if !w.ok { log_add(model, LogLevel.Error, str("cannot write ", display_path(model, text)[..], "; the layout is in use until Orpheo quits")); return; }
            let preset = detail_preset_index(model.arrange.level, model.arrange.id[..]) >= 0;
            if model.start_written {
                model.start_written = false;
                log_add(model, LogLevel.Info, str("saved the start layouts to ", display_path(model, text)[..], "; your config.toml is not touched"));
                return;
            }
            log_add(model, LogLevel.Info, str("saved layout '", model.arrange.name[..], "' (id ", model.arrange.id[..], ") to ", display_path(model, text)[..],
                                              if preset { ", in place of the built-in one" } else { "" },
                                              "; your config.toml is not touched"));
        },
    }
}

// The tempo up or down by `step` beats per minute (the wheel over the tempo, or its − and + chips).
fn detail_nudge_tempo(model: Model&, step: f64) {
    if !has_open_file(model) { return; }
    let s = model.sessions[model.current];
    if !s.caps.tempo {
        log_add(model, LogLevel.Warning, str("the ", s.caps.name[..], " engine cannot set a tempo"), model.current);
        return;
    }
    let now = session_cps(s) * 240.0;
    let base = if now > 0.0 { floor(now + 0.5) } else { 120.0 };
    let bpm = clamp(base + step, 1.0, 999.0);
    engine_effect(model, model.current, EngineRequest.SetTempo { bpm });
}

// The element at `spot` (see `source_spot`) selected in the code, the word there, with the keys in the code: a step,
// a note or an event the mouse picked.
fn detail_select_source(model: Model&, spot: i64) {
    if !has_open_file(model) || model.level == Level.Workspace || spot < 0 { return; }
    let code .= current_code(model);
    let at = loon::code_clamp(code, loon::CodePosition { spot_line(spot), spot_column(spot) });
    let from, to = loon::code_word_at(code, at);
    loon::code_select(code, from, to);
    model.focus = PanelKind.Editor;
    detail_fix_focus(model, PanelKind.Editor);
}
