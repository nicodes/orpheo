namespace orpheo_session;

import .browser;
import .tasks;
import aukio;
import loon;
import loon.terminal;
import orpheo;
import os;
import std;

// The terminal loop. Aukio owns the waiting and the process's signals; Loon decodes input and draws, in its
// external-owner mode (`external_signals`); the headless model in src/ decides everything else. The browser that
// runs Strudel is started, fed and stopped from here (app/browser.goose).

// The animation's frame period: about 30 frames a second, only while a visible file plays. Otherwise the loop sleeps
// until input, a resize or a signal wakes it.
const FRAME_NS: i64 = 33333333;

// How often the configuration files are read again to see whether they changed.
const CONFIG_NS: i64 = 1000000000;

// The one place that tells the operating systems apart. LIBRARY GAP (Aukio): the terminal's input is a descriptor on
// Linux and macOS (`aukio::watch_fd(0)`) and the console on Windows (`aukio::watch_console()`), and `aukio::signal`
// stops the program on Windows, so an application must choose. Windows sets OS=Windows_NT for every process.
fn detail_console() -> bool {
    var family: u8[>..] = [];
    return env("OS", family) && family[..] == "Windows_NT";
}

fn detail_begin() {
    loon_terminal::external_signals(aukio::original_signal_mask().bytes[..]);
    if !detail_console() {
        for signo in [1 as i32, 2, 15] { aukio::spawn_detached(orpheo_tasks, orpheo_watch_signal { signo }); }
    }
    aukio::poll(orpheo_tasks);
}

fn detail_attach() -> aukio::Source {
    let source = if detail_console() { aukio::watch_console() } else { aukio::watch_fd(0) };
    aukio::spawn_detached(orpheo_tasks, orpheo_watch_input { source });
    aukio::spawn_detached(orpheo_tasks, orpheo_watch_resize {});
    aukio::poll(orpheo_tasks);
    return source;
}

fn detail_sooner(a: i64, b: i64) -> i64 {
    if a == 0 { return b; }
    return if b == 0 || a < b { a } else { b };
}

fn detail_options() -> loon::TerminalOptions {
    var options = loon_terminal::options();
    // Kitty keyboard reporting where the terminal has it, so Ctrl+Enter and Ctrl+. arrive as themselves.
    // The mouse works every control, with motion reports for hover where the terminal sends them (Shift with the mouse
    // still selects text in the terminal itself). `[mouse] enabled = false` turns it off (`detail_mouse_mode`).
    options.input = loon::InputModes { mouse: loon::MouseMode.Motion, paste: true, extended_keys: true, .. };
    // Ctrl+C and SIGINT reach the model as an event, so unsaved changes are asked about first.
    options.interrupts = loon::InterruptMode.Report;
    return options;
}

fn detail_drive<Session>(session: Session&, model: orpheo::Model&, host: orpheo::Host&,
                         decoder: loon_terminal::EventDecoder&, display: loon::Frame&,
                         capabilities: loon_terminal::TerminalCapabilities) -> bool {
    var next = loon::Frame { .. };
    var payload: u8[>..] = [];
    var redraw = true;
    var frame_at:  i64 = 0;
    var config_at: i64 = clock_ns() + CONFIG_NS;
    var mouse_on = true;
    while true {
        if model.quit { return true; }
        // `[mouse] enabled` as the configuration last said: off leaves the mouse to the terminal's own selection.
        if model.config.mouse != mouse_on {
            var modes = session.options.input;
            modes.mouse = if model.config.mouse { loon::MouseMode.Motion } else { loon::MouseMode.Off };
            // Tried once per change: a terminal that refuses keeps what it had.
            loon_terminal::set_input(session, modes);
            mouse_on = model.config.mouse;
        }
        // The browser's news, engine events that came in since the last turn, frames that arrived, then the animation's
        // frame when it is due.
        let now = clock_ns();
        // Taken before the clock moves on, so a deadline that passed is still seen (and drawn) once.
        let flash = orpheo::decoration_deadline(model);
        if orpheo_browser::turn(host, now) { redraw = true; }
        if now >= config_at {
            let before = model.config_hash;
            orpheo::config_poll(model, host);
            if model.config_hash != before { redraw = true; }
            config_at = now + CONFIG_NS;
        }
        if orpheo::pump(model, host, now) { redraw = true; }
        if host.inbox.len > 0 {
            orpheo::deliver_engine(model, host);
            redraw = true;
        }
        if orpheo::animating(model) || orpheo::polling(model, host) {
            if frame_at == 0 || now >= frame_at {
                if orpheo::tick(model, host, now) { redraw = true; }
                // Keep to the period, but do not try to catch up frames that were missed.
                frame_at = if frame_at == 0 || now - frame_at > FRAME_NS { now + FRAME_NS } else { frame_at + FRAME_NS };
            }
        } else {
            frame_at = 0;
        }
        // Requests for the browser go out now.
        orpheo_browser::flush();
        if model.quit { return true; }
        // The end of an evaluation's flash, or of a new message's room, needs a frame of its own when nothing else is
        // animating.
        if flash > 0 && now >= flash { redraw = true; }
        if redraw {
            let painted = loon_terminal::draw(session, display, next) { frame => orpheo::paint(model, frame); };
            if !painted { return false; }
            redraw = false;
        }
        var event = loon_terminal::Event.Idle;
        if orpheo_resized && !decoder.pasting && decoder.consumed == decoder.bytes.len {
            orpheo_resized = false;
            if loon_terminal::refresh_size(session) { event = loon_terminal::Event.Resize { session.options.size }; }
        }
        if event == loon_terminal::Event.Idle { event = loon_terminal::read_event(session, decoder, payload, 0); }
        if event == loon_terminal::Event.Idle {
            // A lone Escape waits for a possible sequence; its deadline is part of the decoder.
            let wake = detail_sooner(detail_sooner(detail_sooner(decoder.escape_deadline, frame_at), config_at),
                                     detail_sooner(max(0, orpheo::decoration_deadline(model)),
                                                   orpheo::engines_deadline()));
            let deadline = if wake == 0 { aukio::NO_DEADLINE } else { aukio::now() + max(0, wake - clock_ns()) };
            aukio::wait_until(orpheo_tasks, deadline);
            continue;
        }
        if event == loon_terminal::Event.Closed || event == loon_terminal::Event.Error { return false; }
        orpheo::set_clock(model, clock_ns());
        orpheo::update(model, orpheo::Msg.Terminal { event }, payload[..]);
        // A copy in the editor goes to the terminal's clipboard where the terminal takes it (OSC 52).
        if model.copied {
            model.copied = false;
            let text = orpheo::copied_text(model);
            orpheo::report_copy(model, text.len, loon_terminal::copy_to_clipboard(session, capabilities, text));
        }
        orpheo::settle(model, host);
        // A request may have started or stopped the sound: take a frame now rather than at the next tick.
        if (orpheo::animating(model) || orpheo::polling(model, host)) && frame_at == 0 { frame_at = clock_ns(); }
        orpheo::tick(model, host, clock_ns());
        redraw = true;
    }
    return false;
}

// Opens the workspace in this terminal until the user quits, with new files on the engine `kind`; `note` is a line
// for the log at start (empty for none). False when the terminal could not be used.
fn open(directory: const u8[:], kind: orpheo::EngineKind, note: const u8[:], config: const u8[:], edit_config: bool) -> bool {
    // Aukio takes the signals before anything else starts.
    detail_begin();
    // The code editors, one per open file (orpheo::MAX_EDITORS of them; Goose cannot keep root structs in an array).
    var e0 = orpheo::CodeBuffer { .. };
    var e1 = orpheo::CodeBuffer { .. };
    var e2 = orpheo::CodeBuffer { .. };
    var e3 = orpheo::CodeBuffer { .. };
    var e4 = orpheo::CodeBuffer { .. };
    var e5 = orpheo::CodeBuffer { .. };
    var e6 = orpheo::CodeBuffer { .. };
    var e7 = orpheo::CodeBuffer { .. };
    var prompt = orpheo::Field { .. };
    var host = orpheo::Host { engine_kind: kind, .. };
    let ok = loon_terminal::run(detail_options()) { session =>
        var model = orpheo::Model { prompt: prompt, theme: orpheo::theme_for(session.options.profile), size: session.options.size,
                                    open_lone: true, .. };
        model.editors.push(&e0);
        model.editors.push(&e1);
        model.editors.push(&e2);
        model.editors.push(&e3);
        model.editors.push(&e4);
        model.editors.push(&e5);
        model.editors.push(&e6);
        model.editors.push(&e7);
        model.config_path.append(config);
        // The home folder, so the log can write paths under it as ~.
        if !env("HOME", model.home) { model.home.clear(); env("USERPROFILE", model.home); }
        orpheo::start(model, directory, orpheo::kind_caps(kind));
        if note.len > 0 { orpheo::log_add(model, orpheo::LogLevel.Warning, note); }
        if edit_config { orpheo::edit_config(model, 0); }
        orpheo::settle(model, host);
        var decoder = loon_terminal::EventDecoder { .. };
        let capabilities = loon_terminal::probe_capabilities(session, decoder);
        // A terminal that keeps 24-bit colour gets it, and the theme is converted for it again.
        if loon_terminal::upgrade_color(session, capabilities) { orpheo::set_profile(model, session.options.profile); }
        // The hints name keys this terminal delivers: Ctrl+Enter and Ctrl with punctuation only where the terminal's
        // reply (or the console) settled that they arrive, not on a guess. Windows Terminal keeps Alt+Enter for full
        // screen. The other keys stay bound, and Ctrl+J plays (Ctrl+Enter arrives as it without an extended protocol).
        let settled = capabilities.keys_established;
        model.keys = orpheo::KeyDelivery { ctrl_enter: settled && capabilities.ctrl_enter,
                                           ctrl_punctuation: settled && capabilities.ctrl_punctuation,
                                           alt_enter:        capabilities.name[..] != "windows-terminal",
                                           function_first: capabilities.name[..] == "windows-terminal" && !settled };
        // The Linux console's fonts lack the controls' glyphs: they take ASCII forms there.
        model.plain_glyphs = capabilities.name[..] == "linux";
        var display = loon::Frame { .. };
        let source = detail_attach();
        defer {
            aukio::unwatch(source);
            aukio::poll(orpheo_tasks);
        }
        let done = detail_drive(session, model, host, decoder, display, capabilities);
        // The browser closes before the terminal is given back, so nothing of it is left running.
        orpheo_browser::close(orpheo_tasks, host, 2000);
        done
    };
    // The signals stay with Aukio until the terminal is restored.
    aukio::shutdown(orpheo_tasks, 100);
    if !ok { write_stderr("Orpheo could not open or use this terminal\n"); }
    return ok;
}
