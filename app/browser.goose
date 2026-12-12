namespace orpheo_browser;

import .tasks;
import aukio;
import orpheo;
import os;
import std;

// The browser that runs Strudel, as a process: finding it, starting it with a private profile and the DevTools
// pipes, stopping it, and removing the profile. What is said over the pipes is the Strudel engine's business
// (src/strudel.goose); the tasks that move the bytes are in app/tasks.goose.
//
// One browser serves every Strudel session. The engine says when it wants one (`strudel_launch_wanted`); the loop
// calls `turn` on every pass, which starts it, and reports its end.

// What a browser search found: a path, or why there is none.
struct Search {
    found: bool    = false,
    path:  u8[>..] = [],
}

var detail_child: aukio::Child = aukio::Child {};
var detail_live = false;
var detail_program: u8[>..] = [];
var detail_profile: u8[>..] = [];
var detail_beat_at: i64     = 0;
// When the browser was started, for the timings in the log.
var detail_started_ns: i64 = 0;

// The profile's heartbeat: Orpheo writes the time into it while the browser runs, so a later start can tell a profile
// left behind (Orpheo was killed) from one in use.
let detail_BEAT_FILE = "orpheo-heartbeat";
let detail_BEAT_NS: i64 = 15 * 1000000000;
// WORKAROUND (library gap: neither Goose's os module nor Aukio can tell whether another process is alive, or lock a
// file): a profile whose heartbeat is older than this is taken to be left behind and removed.
let detail_STALE_NS: i64 = 10 * 60 * 1000000000;
let detail_PREFIX = "orpheo-browser-";

fn detail_separator(c: u8) -> bool { return c == '/' || c == '\\'; }

// A program named by the user: a path to a file, or a name on the PATH.
fn detail_named(name: const u8[:], search: Search&) -> bool {
    search.path.clear();
    var has_separator = false;
    for c in name { if detail_separator(c) { has_separator = true; } }
    if has_separator || file_exists(name) {
        if !file_exists(name) { return false; }
        search.path.append(name);
        return true;
    }
    var path: u8[4096] = [0; 4096];
    let found = aukio::find_program(name, path[..]);
    if found.err != aukio::Err.Ok { return false; }
    search.path.append(path[..found.n]);
    return true;
}

// Finds the browser to use: the one `named` (the --browser flag), else the one in ORPHEO_BROWSER, else the first of
// the usual programs and places that exists. `why` says what was wrong when nothing is found.
fn find_browser(named: const u8[:], why: u8[>..]&) -> Search {
    var search = Search { .. };
    why.clear();
    if named.len > 0 {
        search.found = detail_named(named, search);
        if !search.found { format(why, "the browser ", named, " was not found"); }
        return search;
    }
    var from_env: u8[>..] = [];
    if env(orpheo::BROWSER_ENV, from_env) && from_env.len > 0 {
        search.found = detail_named(from_env[..], search);
        if !search.found { format(why, "the browser ", from_env[..], " named by ", orpheo::BROWSER_ENV, " was not found"); }
        return search;
    }
    for name in orpheo::browser_names() {
        if detail_named(name, search) {
            search.found = true;
            return search;
        }
    }
    for place in orpheo::browser_places() {
        search.path.clear();
        if place.root.len > 0 {
            if !env(place.root, search.path) || search.path.len == 0 { continue; }
        }
        search.path.append(place.path);
        if file_exists(search.path[..]) {
            search.found = true;
            return search;
        }
    }
    search.path.clear();
    format(why, "no Chrome, Chromium, Edge, Brave or chrome-headless-shell was found; name one with --browser PATH or ",
           orpheo::BROWSER_ENV, "=PATH");
    return search;
}

// Uses `path` for the Strudel engine's browser.
fn choose(path: const u8[:]) {
    detail_program.clear();
    detail_program.append(path);
}

// The folder for temporary files. LIBRARY GAP (Goose os, Aukio): there is no call for it, so the usual variables are
// read in turn; one of them is set on every system Orpheo runs on.
fn detail_temp_from(name: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if !env(name, out) || out.len == 0 { return false; }
    while out.len > 1 && detail_separator(out[out.len - 1]) { out.resize(out.len - 1); }
    return true;
}

fn detail_temp(out: u8[>..]&) {
    if detail_temp_from("TMPDIR", out) || detail_temp_from("TEMP", out) || detail_temp_from("TMP", out) { return; }
    out.clear();
    out.append("/tmp");
}

// Removes a file or a folder with everything in it. A link is removed, never followed: `delete_file` unlinks any
// link on Linux and macOS, and `delete_dir` removes a directory link or junction on Windows before the folder would
// be listed. WORKAROUND (library gap: Goose's os module has no recursive removal and no way to ask whether a path is
// a link).
fn detail_remove(root: const u8[:]) {
    // Paths still to remove, as a stack, and the folders to remove once they are empty, in the order found.
    var paths:       u8[>..]  = [];
    var ends:        i64[>..] = [];
    var folders:     u8[>..]  = [];
    var folder_ends: i64[>..] = [];
    paths.append(root);
    ends.push(paths.len);
    var visited = 0;
    while ends.len > 0 && visited < 100000 {
        visited += 1;
        let from = if ends.len > 1 { ends[ends.len - 2] } else { 0 };
        var path: u8[>..] = [];
        path.append(paths[from..ends[ends.len - 1]]);
        paths.resize(from);
        ends.resize(ends.len - 1);
        if delete_file(path[..]) || delete_dir(path[..]) { continue; }
        var names: u8[>..] = [];
        if !list_dir(path[..], names) { continue; }
        folders.append(path[..]);
        folder_ends.push(folders.len);
        each_split(names[..], '\n') {
            if it.len > 0 {
                format(paths, path[..], "/", it);
                ends.push(paths.len);
            }
        };
    }
    var i = folder_ends.len;
    while i > 0 {
        i -= 1;
        let from = if i > 0 { folder_ends[i - 1] } else { 0 };
        delete_dir(folders[from..folder_ends[i]]);
    }
}

fn detail_beat(now_wall: i64) {
    var file: u8[>..] = [];
    format(file, detail_profile[..], "/", detail_BEAT_FILE);
    write_file(file[..], str(now_wall)[..]);
}

// WORKAROUND (see detail_STALE_NS): removes profiles that earlier runs left behind when they were killed.
fn detail_sweep(temp: const u8[:]) {
    var names: u8[>..] = [];
    if !list_dir(temp, names) { return; }
    let now_wall = time_ns();
    var path: u8[>..] = [];
    var beat: u8[>..] = [];
    each_split(names[..], '\n') {
        if starts_with(it, detail_PREFIX) {
            path.clear();
            format(path, temp, "/", it);
            beat.clear();
            format(beat, path[..], "/", detail_BEAT_FILE);
            var text: u8[>..] = [];
            var when: i64     = 0;
            if read_file(beat[..], text) {
                for c in text { if c >= '0' && c <= '9' { when = when * 10 + (c - '0') as i64; } }
            }
            // A profile without a heartbeat may be one being made right now; leave it unless it is old by its name.
            if when > 0 && now_wall - when > detail_STALE_NS { detail_remove(path[..]); }
        }
    };
}

fn detail_hex(out: u8[>..]&, bytes: const u8[:]) {
    let digits = "0123456789abcdef";
    for b in bytes {
        out.push(digits[(b >> 4) as i64]);
        out.push(digits[(b & 15) as i64]);
    }
}

// Starts the browser the engine wants, if it wants one, and reports its end. Call on every pass of the loop, with
// the clock; true when the engine has news (the loop then delivers it).
fn turn(host: orpheo::Host&, now_ns: i64) -> bool {
    var news = false;
    if orpheo_browser_lost && detail_live && !orpheo_browser_ended {
        // The pipe failed while the process runs: end it, and report when it has ended.
        orpheo_browser_lost = false;
        aukio::kill_child(detail_child);
    }
    if orpheo_browser_ended && detail_live { news = detail_ended(host) || news; }
    if orpheo::strudel_launch_wanted(orpheo::strudel_browser) {
        detail_launch(host, now_ns);
        news = true;
    }
    if detail_live && now_ns - detail_beat_at > detail_BEAT_NS {
        detail_beat_at = now_ns;
        detail_beat(time_ns());
    }
    flush();
    return news;
}

// Has the writer task send whatever the engine has for the browser.
fn flush() { if detail_live && orpheo::strudel_client.out.len > 0 { aukio::notify_one(orpheo_browser_wake); } }

// The time `turn` next has work without input (the heartbeat), or 0.
fn deadline() -> i64 { return if detail_live { detail_beat_at + detail_BEAT_NS } else { 0 }; }

fn detail_launch(host: orpheo::Host&, now_ns: i64) {
    if detail_program.len == 0 {
        detail_fail(host, "no browser was found; name one with --browser PATH or ORPHEO_BROWSER=PATH");
        return;
    }
    var temp: u8[>..] = [];
    detail_temp(temp);
    detail_sweep(temp[..]);
    var random: u8[8] = [0; 8];
    random_bytes(random[..]);
    detail_profile.clear();
    format(detail_profile, temp[..], "/", detail_PREFIX);
    detail_hex(detail_profile, random[..]);
    if !make_dir(detail_profile[..]) {
        detail_fail(host, str("the browser's private profile could not be made in ", temp[..])[..]);
        return;
    }
    detail_beat(time_ns());
    detail_beat_at = now_ns;
    var cmd = aukio::command(detail_program[..]);
    let to_browser = aukio::extra_pipe(cmd, 3, aukio::Flow.ToChild);
    let from_browser = aukio::extra_pipe(cmd, 4, aukio::Flow.FromChild);
    if to_browser.err != aukio::Err.Ok || from_browser.err != aukio::Err.Ok {
        aukio::discard_command(cmd);
        detail_remove(detail_profile[..]);
        detail_fail(host, "the pipes to the browser could not be made");
        return;
    }
    var arguments: u8[>..] = [];
    orpheo::browser_arguments(arguments, detail_profile[..], to_browser.number, from_browser.number);
    each_split(arguments[..], '\n') { if it.len > 0 { aukio::arg(cmd, it); } };
    aukio::set_stderr(cmd, aukio::Stdio.Pipe);
    let spawned = aukio::spawn_process(cmd);
    if spawned.err != aukio::Err.Ok {
        detail_remove(detail_profile[..]);
        detail_fail(host, str("the browser ", detail_program[..], " could not be started (", spawned.err, ")")[..]);
        return;
    }
    orpheo_browser_generation += 1;
    orpheo_browser_ended = false;
    orpheo_browser_lost = false;
    orpheo_browser_errors.clear();
    detail_child = spawned.child;
    detail_live = true;
    detail_started_ns = now_ns;
    let generation = orpheo_browser_generation;
    aukio::spawn_detached(orpheo_tasks, orpheo_browser_read { from_browser.pipe, generation });
    aukio::spawn_detached(orpheo_tasks, orpheo_browser_write { to_browser.pipe, generation });
    aukio::spawn_detached(orpheo_tasks, orpheo_browser_stderr { detail_child.stderr, generation });
    aukio::spawn_detached(orpheo_tasks, orpheo_browser_wait { detail_child, generation });
    orpheo::strudel_launched(orpheo::strudel_browser, true, "", host.inbox, host.inbox_text);
    aukio::notify_one(orpheo_browser_wake);
}

fn detail_fail(host: orpheo::Host&, why: const u8[:]) {
    orpheo::strudel_launched(orpheo::strudel_browser, false, why, host.inbox, host.inbox_text);
}

// The last line the browser wrote to its standard error, cut to a readable length.
fn detail_last_error(out: u8[>..]&) {
    var last: const u8[:] = "";
    var at:   i64         = 0;
    var end:  i64         = 0;
    var i:    i64         = 0;
    while i < orpheo_browser_errors.len {
        var j = i;
        while j < orpheo_browser_errors.len && orpheo_browser_errors[j] != '\n' { j += 1; }
        if trim(orpheo_browser_errors[i..j]).len > 0 {
            at = i;
            end = j;
        }
        i = j + 1;
    }
    out.append(trim(orpheo_browser_errors[at..min(end, at + 200)]));
}

// The browser ended: report it (unless it was asked to close), release it and remove its profile.
fn detail_ended(host: orpheo::Host&) -> bool {
    var why: u8[>..] = [];
    let exit = orpheo_browser_exit;
    if exit.signal != 0 { format(why, "the browser was ended by signal ", exit.signal); }
    else { format(why, "the browser exited with status ", exit.code); }
    if !orpheo::strudel_closing(orpheo::strudel_browser) {
        var line: u8[>..] = [];
        detail_last_error(line);
        if find(orpheo_browser_errors[..], "No usable sandbox") >= 0 {
            // Ubuntu 23.10 and later forbid the user namespaces Chromium's sandbox needs, except to browsers the system
            // installed with a profile for them. Orpheo never turns the sandbox off.
            format(why, ": this system does not allow the browser's sandbox; use a Chrome or Chromium installed by ",
                   "the system's packages, or name one with --browser");
        } else if line.len > 0 {
            format(why, " (", line[..], ")");
        }
    }
    orpheo::strudel_exited(orpheo::strudel_browser, why[..], host.inbox, host.inbox_text);
    detail_release();
    return true;
}

fn detail_release() {
    orpheo_browser_generation += 1;
    aukio::notify_all(orpheo_browser_wake);
    aukio::release_child(detail_child);
    detail_live = false;
    orpheo_browser_ended = false;
    orpheo_browser_lost = false;
    detail_remove(detail_profile[..]);
    detail_profile.clear();
}

// Closes the browser as Orpheo quits: asks it to close, waits up to `grace_ms`, then ends it; then removes its
// profile. Never leaves the browser or its profile behind, short of Orpheo being killed.
fn close<TT>(tasks: TT&, host: orpheo::Host&, grace_ms: i64) {
    if !detail_live { return; }
    orpheo::strudel_quit(orpheo::strudel_browser);
    aukio::notify_one(orpheo_browser_wake);
    let until = aukio::now() + grace_ms * 1000000;
    while !orpheo_browser_ended && aukio::now() < until { aukio::wait_until(tasks, until); }
    if !orpheo_browser_ended {
        aukio::kill_child(detail_child);
        let kill_until = aukio::now() + 1000 * 1000000;
        while !orpheo_browser_ended && aukio::now() < kill_until { aukio::wait_until(tasks, kill_until); }
    }
    orpheo_browser_ended = true;
    detail_release();
}
