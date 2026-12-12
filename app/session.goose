namespace orpheo_session;

import .tasks;
import aukio;
import loon;
import loon.terminal;
import orpheo;
import os;
import std;

// The terminal loop. Aukio owns the waiting and the process's signals; Loon decodes input and draws, in its
// external-owner mode (`external_signals`); the headless model in src/ decides everything else.

// The size is also checked this often, in case a resize came between two waits of the resize task.
const RESIZE_CHECK_NS: i64 = 500000000;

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
    options.input = loon::InputModes { paste: true, extended_keys: true, .. };
    // Ctrl+C and SIGINT reach the model as an event, so unsaved changes are asked about first.
    options.interrupts = loon::InterruptMode.Report;
    return options;
}

fn detail_drive<Session>(session: Session&, model: orpheo::Model&, host: orpheo::Host&,
                         decoder: loon_terminal::EventDecoder&, display: loon::Frame&) -> bool {
    var next = loon::Frame { .. };
    var payload: u8[>..] = [];
    var redraw = true;
    var check_at = clock_ns() + RESIZE_CHECK_NS;
    while true {
        if model.quit { return true; }
        if redraw {
            let painted = loon_terminal::draw(session, display, next) { frame => orpheo::paint(model, frame); };
            if !painted { return false; }
            redraw = false;
        }
        var event = loon_terminal::Event.Idle;
        let now = clock_ns();
        if (orpheo_resized || now >= check_at) && !decoder.pasting && decoder.consumed == decoder.bytes.len {
            orpheo_resized = false;
            check_at = now + RESIZE_CHECK_NS;
            if loon_terminal::refresh_size(session) { event = loon_terminal::Event.Resize { session.options.size }; }
        }
        if event == loon_terminal::Event.Idle { event = loon_terminal::read_event(session, decoder, payload, 0); }
        if event == loon_terminal::Event.Idle {
            // A lone Escape waits for a possible sequence; its deadline is part of the decoder.
            let wake = detail_sooner(decoder.escape_deadline, check_at);
            aukio::wait_until(orpheo_tasks, aukio::now() + max(0, wake - clock_ns()));
            continue;
        }
        if event == loon_terminal::Event.Closed || event == loon_terminal::Event.Error { return false; }
        orpheo::update(model, orpheo::Msg.Terminal { event }, payload[..]);
        orpheo::settle(model, host);
        redraw = true;
    }
    return false;
}

// Opens the workspace in this terminal until the user quits. False when the terminal could not be used.
fn open(directory: const u8[:]) -> bool {
    // Aukio takes the signals before anything else starts.
    detail_begin();
    var buffer = orpheo::Buffer { .. };
    var prompt = orpheo::Buffer { .. };
    var host = orpheo::Host { .. };
    let ok = loon_terminal::run(detail_options()) { session =>
        var model = orpheo::Model { buffer: buffer, prompt: prompt, size: session.options.size, .. };
        orpheo::start(model, directory, orpheo::engine_caps(host.engine));
        orpheo::settle(model, host);
        var decoder = loon_terminal::EventDecoder { .. };
        var display = loon::Frame { .. };
        let source = detail_attach();
        defer {
            aukio::unwatch(source);
            aukio::poll(orpheo_tasks);
        }
        detail_drive(session, model, host, decoder, display)
    };
    // The signals stay with Aukio until the terminal is restored.
    aukio::shutdown(orpheo_tasks, 100);
    if !ok { write_stderr("Orpheo could not open or use this terminal\n"); }
    return ok;
}
