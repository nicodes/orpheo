// The Aukio tasks of the terminal loop and their task table. They only report that the loop has work: the terminal
// can be read, the window changed size, a signal arrived, or the browser that runs Strudel wrote, ended or lost its
// pipe. The browser's tasks also move its bytes: what it writes goes into the Strudel engine (src/strudel.goose), and
// what the engine has for it is written out.
import aukio;
import loon.terminal;
import orpheo;
import os;

// Set by `orpheo_watch_resize`, read and cleared by the loop.
var orpheo_resized = false;

// Reports that the terminal can be read. The loop reads with a zero timeout; the wait is level-triggered, so input
// the loop has not read yet makes the next wait return at once.
coro fn orpheo_watch_input(source: aukio::Source) yield aukio::Waits resume aukio::Event {
    loop {
        if aukio::readable(source) != aukio::Err.Ok { return; }
        aukio::wake_host();
    }
}

// Reports a change of the terminal's size (SIGWINCH on Linux and macOS, a check of the console's window on Windows).
coro fn orpheo_watch_resize() yield aukio::Waits resume aukio::Event {
    loop {
        if aukio::resized() != aukio::Err.Ok { return; }
        orpheo_resized = true;
        aukio::wake_host();
    }
}

// Turns SIGHUP, SIGINT and SIGTERM into Loon's interruption record, which the loop reads as an event.
coro fn orpheo_watch_signal(signo: i32) yield aukio::Waits resume aukio::Event {
    loop {
        if aukio::signal(signo) != aukio::Err.Ok { return; }
        loon_terminal::interrupt_request(if signo == 1 { loon_terminal::Interruption.Hangup }
            else if signo == 15 { loon_terminal::Interruption.Terminate } else { loon_terminal::Interruption.Interrupt });
        aukio::wake_host();
    }
}

// The browser's pipes and process, shared with app/browser.goose. Globals, because a task cannot borrow the loop's
// locals. Each browser started gets a new generation; tasks of an older one stop without touching anything.
var orpheo_browser_generation: i64           = 0;
var orpheo_browser_wake:       aukio::Notify = aukio::Notify {};
var orpheo_browser_ended = false;
var orpheo_browser_exit: aukio::Exit = aukio::Exit {};
var orpheo_browser_lost = false;
var orpheo_browser_input:       u8[65536] = [0; 65536];
var orpheo_browser_output:      u8[65536] = [0; 65536];
var orpheo_browser_error_input: u8[1024]  = [0; 1024];
// The end of what the browser wrote to its standard error, for the message when it fails to start.
var orpheo_browser_errors: u8[>..] = [];

// Hands everything the browser writes to the engine, until its pipe ends.
coro fn orpheo_browser_read(pipe: aukio::Pipe, generation: i64) yield aukio::Waits resume aukio::Event {
    loop {
        let io = aukio::read_pipe(pipe, orpheo_browser_input[..]);
        if generation != orpheo_browser_generation { return; }
        if io.err != aukio::Err.Ok || io.n == 0 {
            orpheo_browser_lost = true;
            aukio::wake_host();
            return;
        }
        orpheo::strudel_feed(orpheo::strudel_browser, orpheo_browser_input[..io.n], clock_ns());
        aukio::wake_host();
    }
}

// Writes what the engine has for the browser whenever the loop says there is some.
coro fn orpheo_browser_write(pipe: aukio::Pipe, generation: i64) yield aukio::Waits resume aukio::Event {
    loop {
        if generation != orpheo_browser_generation { return; }
        if orpheo::strudel_client.out.len == 0 {
            if aukio::notified(orpheo_browser_wake) != aukio::Err.Ok { return; }
            continue;
        }
        // At most a buffer at a time; the rest stays with the engine for the next pass.
        let n = min(orpheo::strudel_client.out.len, orpheo_browser_output.len);
        for k in n { orpheo_browser_output[k] = orpheo::strudel_client.out[k]; }
        if n == orpheo::strudel_client.out.len {
            orpheo::strudel_client.out.clear();
        } else {
            var rest: u8[>..] = [];
            rest.append(orpheo::strudel_client.out[n..]);
            orpheo::strudel_client.out.clear();
            orpheo::strudel_client.out.append(rest[..]);
        }
        let io = aukio::write_pipe_all(pipe, orpheo_browser_output[..n]);
        if io.err != aukio::Err.Ok {
            if generation == orpheo_browser_generation {
                orpheo_browser_lost = true;
                aukio::wake_host();
            }
            return;
        }
    }
}

// Keeps the last kilobytes of the browser's standard error.
coro fn orpheo_browser_stderr(pipe: aukio::Pipe, generation: i64) yield aukio::Waits resume aukio::Event {
    loop {
        let io = aukio::read_pipe(pipe, orpheo_browser_error_input[..]);
        if generation != orpheo_browser_generation || io.err != aukio::Err.Ok || io.n == 0 { return; }
        if orpheo_browser_errors.len > 4096 {
            var tail: u8[>..] = [];
            tail.append(orpheo_browser_errors[orpheo_browser_errors.len - 2048..]);
            orpheo_browser_errors.clear();
            orpheo_browser_errors.append(tail[..]);
        }
        orpheo_browser_errors.append(orpheo_browser_error_input[..io.n]);
    }
}

// Reports when the browser process ends.
coro fn orpheo_browser_wait(child: aukio::Child, generation: i64) yield aukio::Waits resume aukio::Event {
    let exit = aukio::wait_child(child);
    if generation != orpheo_browser_generation { return; }
    orpheo_browser_exit = exit;
    orpheo_browser_ended = true;
    aukio::wake_host();
}

root struct OrpheoTasks {
    inputs:         aukio::Cell<orpheo_watch_input>[>..]    = [],
    resizes:        aukio::Cell<orpheo_watch_resize>[>..]   = [],
    signals:        aukio::Cell<orpheo_watch_signal>[>..]   = [],
    browser_reads:  aukio::Cell<orpheo_browser_read>[>..]   = [],
    browser_writes: aukio::Cell<orpheo_browser_write>[>..]  = [],
    browser_errors: aukio::Cell<orpheo_browser_stderr>[>..] = [],
    browser_waits:  aukio::Cell<orpheo_browser_wait>[>..]   = [],
}

var orpheo_tasks: OrpheoTasks = OrpheoTasks { .. };
