// The Aukio tasks of the terminal loop and their task table. They only report that the loop has work: the terminal
// can be read, the window changed size, or a signal arrived.
import aukio;
import loon.terminal;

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

root struct OrpheoTasks {
    inputs:  aukio::Cell<orpheo_watch_input>[>..]  = [],
    resizes: aukio::Cell<orpheo_watch_resize>[>..] = [],
    signals: aukio::Cell<orpheo_watch_signal>[>..] = [],
}

var orpheo_tasks: OrpheoTasks = OrpheoTasks { .. };
