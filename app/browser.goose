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
// The per-user folder the profiles live in (see `orpheo::cache_places`), once found.
var detail_cache: u8[>..] = [];
// When the browser was started, for the timings in the log.
var detail_started_ns: i64 = 0;

// The profile's heartbeat, a file beside it (`<profile>.beat`): Orpheo writes the time into it while the browser runs,
// so a later start can tell a profile left behind (Orpheo was killed) from one in use.
let detail_BEAT_NS: i64 = 15 * 1000000000;
// WORKAROUND (library gap: neither Goose's os module nor Aukio can tell whether another process is alive, or lock a
// file): a profile whose heartbeat is older than this is taken to be left behind and removed.
let detail_STALE_NS: i64 = 10 * 60 * 1000000000;
// How deep removal goes into a profile; a browser profile is far shallower.
let detail_REMOVE_DEPTH = 24;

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

// The per-user folder for profiles: the first of `orpheo::cache_places` that applies, made if missing. False, with
// `why`, when there is none; the shared temporary folder is never used, since other users can write there.
fn detail_cache_folder(out: u8[>..]&, why: u8[>..]&) -> bool {
    out.clear();
    var root: u8[>..] = [];
    var path: u8[>..] = [];
    for place in orpheo::cache_places() {
        root.clear();
        if !env(place.root, root) || root.len == 0 { continue; }
        while root.len > 1 && detail_separator(root[root.len - 1]) { root.resize(root.len - 1); }
        if place.own_root { make_dir(root[..]); }
        if place.needs.len > 0 {
            path.clear();
            format(path, root[..], place.needs);
            if !is_dir(path[..]) { continue; }
        }
        if place.make.len > 0 {
            path.clear();
            format(path, root[..], place.make);
            make_dir(path[..]);
        }
        path.clear();
        format(path, root[..], place.path);
        if make_dir(path[..]) && is_dir(path[..]) {
            out.append(path[..]);
            return true;
        }
        format(why, "the folder for the browser's private profile, ", path[..], ", could not be made");
        return false;
    }
    why.append("no folder of your own was found for the browser's private profile (set XDG_CACHE_HOME or HOME)");
    return false;
}

// True when Orpheo can write in `folder`: it writes a file there and removes it.
fn detail_writable(folder: const u8[:]) -> bool {
    var random: u8[8] = [0; 8];
    random_bytes(random[..]);
    var probe: u8[>..] = [];
    format(probe, folder, "/.orpheo-probe-");
    detail_hex(probe, random[..]);
    if !write_file(probe[..], "") { return false; }
    delete_file(probe[..]);
    return true;
}

// Removes a profile (`root`, inside the per-user folder `cache`) with everything in it. WORKAROUND (library gap:
// Goose's os module has no recursive removal, and no way to ask whether a path is a link or who owns it).
//
// A link is removed, never followed: `delete_file` unlinks a link in a folder Orpheo can write on Linux and macOS,
// and `delete_dir` removes a directory link or junction on Windows. So a path both refuse is listed only when it is
// the profile itself or was found by listing a folder being removed, and only when Orpheo can write in it: in a
// folder Orpheo cannot write, nothing could be removed anyway, and a link there could not be unlinked and would be
// followed. Removal goes no deeper than `detail_REMOVE_DEPTH`.
fn detail_remove(cache: const u8[:], root: const u8[:]) {
    if cache.len == 0 || root.len <= cache.len + 1 || root[..cache.len] != cache || !detail_separator(root[cache.len]) {
        return;
    }
    // Paths still to remove, as a stack with each one's depth, and the folders to remove once they are empty, in the
    // order found.
    var paths:       u8[>..]  = [];
    var ends:        i64[>..] = [];
    var depths:      i64[>..] = [];
    var folders:     u8[>..]  = [];
    var folder_ends: i64[>..] = [];
    paths.append(root);
    ends.push(paths.len);
    depths.push(0);
    var visited = 0;
    while ends.len > 0 && visited < 100000 {
        visited += 1;
        let from = if ends.len > 1 { ends[ends.len - 2] } else { 0 };
        var path: u8[>..] = [];
        path.append(paths[from..ends[ends.len - 1]]);
        let depth = depths[depths.len - 1];
        paths.resize(from);
        ends.resize(ends.len - 1);
        depths.resize(depths.len - 1);
        if delete_file(path[..]) || delete_dir(path[..]) { continue; }
        if depth >= detail_REMOVE_DEPTH || !detail_writable(path[..]) { continue; }
        var names: u8[>..] = [];
        if !list_dir(path[..], names) { continue; }
        folders.append(path[..]);
        folder_ends.push(folders.len);
        each_split(names[..], '\n') {
            if it.len > 0 {
                format(paths, path[..], "/", it);
                ends.push(paths.len);
                depths.push(depth + 1);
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
    format(file, detail_profile[..], orpheo::PROFILE_BEAT);
    write_file(file[..], str(now_wall)[..]);
}

// WORKAROUND (see detail_STALE_NS): removes profiles that earlier runs left behind when they were killed. Only names
// Orpheo gives, in the per-user folder, are looked at.
fn detail_sweep(cache: const u8[:]) {
    var names: u8[>..] = [];
    if !list_dir(cache, names) { return; }
    let now_wall = time_ns();
    var beat:    u8[>..] = [];
    var profile: u8[>..] = [];
    each_split(names[..], '\n') {
        if orpheo::profile_name(it, true) {
            beat.clear();
            format(beat, cache, "/", it);
            profile.clear();
            format(profile, cache, "/", it[..it.len - orpheo::PROFILE_BEAT.len]);
            var text: u8[>..] = [];
            var when: i64     = 0;
            if read_file(beat[..], text) {
                for c in text[..min(text.len, 18)] { if c >= '0' && c <= '9' { when = when * 10 + (c - '0') as i64; } }
            }
            if when > 0 && now_wall - when > detail_STALE_NS {
                detail_remove(cache, profile[..]);
                if !is_dir(profile[..]) && !file_exists(profile[..]) { delete_file(beat[..]); }
            }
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
    if detail_live && orpheo::strudel_kill_wanted(orpheo::strudel_browser) {
        // Asked to close and not gone in time, or never answering at all: end it; its end is reported as usual.
        aukio::kill_child(detail_child);
        orpheo::strudel_ending(orpheo::strudel_browser);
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
    var why: u8[>..] = [];
    if !detail_cache_folder(detail_cache, why) {
        detail_fail(host, why[..]);
        return;
    }
    detail_sweep(detail_cache[..]);
    // The browser makes the profile itself, private to the user (Goose's os module cannot set a folder's mode, and
    // `make_dir` succeeds on a folder that is already there); Orpheo picks a fresh random name and the heartbeat beside.
    var random: u8[8]   = [0; 8];
    var beat:   u8[>..] = [];
    var fresh = false;
    for attempt in 4 {
        random_bytes(random[..]);
        detail_profile.clear();
        format(detail_profile, detail_cache[..], "/", orpheo::PROFILE_PREFIX);
        detail_hex(detail_profile, random[..]);
        beat.clear();
        format(beat, detail_profile[..], orpheo::PROFILE_BEAT);
        if !is_dir(detail_profile[..]) && !file_exists(detail_profile[..]) && !file_exists(beat[..]) && !is_dir(beat[..]) {
            fresh = true;
            break;
        }
    }
    if !fresh || !write_file(beat[..], str(time_ns())[..]) {
        detail_profile.clear();
        detail_fail(host, str("the browser's private profile could not be made in ", detail_cache[..])[..]);
        return;
    }
    detail_beat_at = now_ns;
    var cmd = aukio::command(detail_program[..]);
    let to_browser = aukio::extra_pipe(cmd, 3, aukio::Flow.ToChild);
    let from_browser = aukio::extra_pipe(cmd, 4, aukio::Flow.FromChild);
    if to_browser.err != aukio::Err.Ok || from_browser.err != aukio::Err.Ok {
        aukio::discard_command(cmd);
        detail_remove_profile();
        detail_fail(host, "the pipes to the browser could not be made");
        return;
    }
    var arguments: u8[>..] = [];
    orpheo::browser_arguments(arguments, detail_profile[..], to_browser.number, from_browser.number);
    each_split(arguments[..], '\n') { if it.len > 0 { aukio::arg(cmd, it); } };
    aukio::set_stderr(cmd, aukio::Stdio.Pipe);
    let spawned = aukio::spawn_process(cmd);
    if spawned.err != aukio::Err.Ok {
        detail_remove_profile();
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

// Removes the profile and its heartbeat.
fn detail_remove_profile() {
    if detail_profile.len == 0 { return; }
    detail_remove(detail_cache[..], detail_profile[..]);
    var beat: u8[>..] = [];
    format(beat, detail_profile[..], orpheo::PROFILE_BEAT);
    delete_file(beat[..]);
    detail_profile.clear();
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
    detail_remove_profile();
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
        let kill_until = aukio::now() + 2000 * 1000000;
        while !orpheo_browser_ended && aukio::now() < kill_until { aukio::wait_until(tasks, kill_until); }
    }
    if orpheo_browser_ended {
        detail_release();
        return;
    }
    // Still not reaped: the waiting task keeps the process handle, which must not be released under it (Aukio stops
    // the program on a stale handle). Orpheo is quitting; its heartbeat stops, so a later start removes the profile.
    orpheo_browser_generation += 1;
    aukio::notify_all(orpheo_browser_wake);
    detail_live = false;
}
