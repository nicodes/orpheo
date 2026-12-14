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
// The lock on this run's profile, held from before the profile is made until after it is removed (or until Orpheo
// ends, however it ends: the system then drops it, and a later start's sweep may remove the profile).
var detail_lock:      aukio::FileLock = aukio::FileLock {};
var detail_lock_path: u8[>..]         = [];
// The per-user folder the profiles live in (see `orpheo::cache_places`), once found.
var detail_cache: u8[>..] = [];
// Whether this run has swept stale profiles yet (once, at the first browser start).
var detail_swept = false;
// When the browser was started, for the timings in the log.
var detail_started_ns: i64 = 0;

// How deep and how far a removal of a profile goes in all (`aukio::remove_tree`'s limits); a browser profile is far
// smaller. What is beyond them stays, and a later start's sweep has another go.
let detail_REMOVE_DEPTH = 24;
let detail_REMOVE_ENTRIES = 100000;

fn detail_separator(c: u8) -> bool { return c == '/' || (c == '\\' && detail_windows); }

// Whether paths are Windows paths, where `\` separates components too and `\\server\share` is a root; elsewhere a
// backslash is an ordinary character and a path's leading slashes are one root. Set first thing by `main`, from
// app/session.goose, the one place that tells the systems apart.
var detail_windows = false;
fn windows_paths(on: bool) { detail_windows = on; }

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

// True for an absolute path: `/...`, and on Windows `\\...` or a drive (`C:\...`, `C:/...`). The XDG
// specification has relative values ignored; so are relative HOME and LOCALAPPDATA.
fn detail_absolute(path: const u8[:]) -> bool {
    if path.len > 0 && detail_separator(path[0]) { return true; }
    return detail_windows && path.len >= 3 && ((path[0] >= 'a' && path[0] <= 'z') || (path[0] >= 'A' && path[0] <= 'Z')) && path[1] == ':'
        && detail_separator(path[2]);
}

// The per-user folder for profiles: the first of `orpheo::cache_places` that applies, made if missing, with links on
// the way resolved. False, with `why`, when there is none; the shared temporary folder is never used, since other
// users can write there. `trace` gets one line per component the walk looked at (`orpheo::walk_line`).
//
// Someone else who can write to the profiles folder, or to any folder above it, could delete a lock file this run
// holds, so that another Orpheo removes a live profile, or rename a folder away and put one of theirs in its place. So
// every component of the path, from the file-system root down, is checked (`aukio::path_owner`) and judged by
// `orpheo::walk_step`: folders of the user's or the system's alone pass; a sticky folder others may add to (/tmp)
// passes when the next component is a folder of the user's or the system's alone; a link is followed, at most
// `orpheo::WALK_MOST_LINKS` of them, unless it is in a folder others may add to; anything else is refused with a way to
// fix it. Where ownership cannot be established (a network, Windows, FUSE or overlay drive, a rootless container, a
// sandbox), Orpheo goes on and `note` says so once, links below included. The folders Orpheo makes are made private to
// the user (`aukio::create_private_dir`). Every link followed is read again after the walk, and one that changed is
// refused. Not covered: mount points and bind mounts (only root can make them), and changes made after the walk.
fn detail_cache_folder(out: u8[>..]&, why: u8[>..]&, note: u8[>..]&, trace: u8[>..]&) -> bool {
    out.clear();
    note.clear();
    var root: u8[>..] = [];
    var path: u8[>..] = [];
    for place in orpheo::cache_places() {
        root.clear();
        if !env(place.root, root) || !detail_absolute(root[..]) { continue; }
        // `dir/`, `dir//` and `dir/.` name `dir`; a root ending in `..` names a folder only through the one before it.
        var trimmed = true;
        while trimmed {
            trimmed = false;
            while root.len > 1 && detail_separator(root[root.len - 1]) { root.resize(root.len - 1); }
            if root.len > 2 && root[root.len - 1] == '.' && detail_separator(root[root.len - 2]) {
                root.resize(root.len - 1);
                trimmed = true;
            }
        }
        if root.len >= 3 && root[root.len - 1] == '.' && root[root.len - 2] == '.' && detail_separator(root[root.len - 3]) {
            format(why, place.root, " is ", root[..], ", which ends in ..; set it to the folder itself");
            return false;
        }
        path.clear();
        path.append(root[..]);
        // A root that is a file-system root (`/`, `C:\`) already ends with its separator.
        let joined = detail_separator(root[root.len - 1]) && place.path.len > 0 && detail_separator(place.path[0]);
        path.append(if joined { place.path[1..] } else { place.path });
        let make_at = if place.make.len > 0 { root.len + place.make.len - (if joined { 1 } else { 0 }) } else { -1 };
        let v = detail_walk(path[..], if place.own_root { root.len } else { -1 }, make_at, place.named, out, why, note,
                            trace);
        if v == detail_WALKED { return true; }
        if v == detail_REFUSED { return false; }
    }
    why.append("no folder of your own was found for the browser's private profile (set XDG_CACHE_HOME or HOME to an absolute path)");
    return false;
}

// What `detail_walk` found.
let detail_WALKED = 0;
let detail_MISSING = 1;
let detail_REFUSED = 2;

// A component still to walk: its name in the walk's text, and whether Orpheo makes it when it is missing.
// `linked`: the component comes from a link's target.
struct detail_Part { at: i64, len: i64, make: bool, linked: bool = false }

// The length of the file-system root at the start of absolute `path`: `C:\` (3), `\\server\share` (to the end of the
// share's name), or one separator; 0 when it has none of those forms (`\\?\` paths included).
fn detail_root_len(path: const u8[:]) -> i64 {
    if !detail_windows {
        // POSIX: any run of leading slashes is the one root (`//tmp/x` is `/tmp/x`); never a share.
        var n = 0;
        while n < path.len && path[n] == '/' { n += 1; }
        return n;
    }
    if path.len >= 3 && path[1] == ':' && detail_separator(path[2]) { return 3; }
    if path.len >= 2 && detail_separator(path[0]) && detail_separator(path[1]) {
        if path.len >= 3 && (path[2] == '?' || path[2] == '.') { return 0; }
        var at = 2;
        var names = 0;
        while names < 2 {
            let start = at;
            while at < path.len && !detail_separator(path[at]) { at += 1; }
            if at == start { return 0; }
            names += 1;
            if names < 2 {
                if at >= path.len { return 0; }
                at += 1;
            }
        }
        return at;
    }
    if path.len >= 1 && detail_separator(path[0]) { return 1; }
    return 0;
}

// Pushes the components of `path` (from `from`) onto `parts`, last first so the first is popped first, with their
// text in `text`. A component that ends at `make_a` or `make_b` in `path`, and the last one when `make_last`, is
// Orpheo's to make; `linked` marks them all as coming from a link's target.
fn detail_push_parts(parts: detail_Part[>..]&, text: u8[>..]&, path: const u8[:], from: i64, make_a: i64, make_b: i64,
                     make_last: bool, linked: bool) {
    var found: detail_Part[>..] = [];
    var at = from;
    while at < path.len {
        while at < path.len && detail_separator(path[at]) { at += 1; }
        let start = at;
        while at < path.len && !detail_separator(path[at]) { at += 1; }
        if at > start {
            found.push(detail_Part { text.len, at - start, at == make_a || at == make_b, linked });
            text.append(path[start..at]);
        }
    }
    if make_last && found.len > 0 { found[found.len - 1].make = true; }
    var k = found.len - 1;
    while k >= 0 {
        parts.push(found[k]);
        k -= 1;
    }
}

// The walk's view of what `aukio::path_owner` says.
fn detail_walk_kind(k: aukio::PathKind) -> orpheo::WalkKind {
    return match k {
        Missing => orpheo::WalkKind.Missing,
        File => orpheo::WalkKind.Other,
        Folder => orpheo::WalkKind.Folder,
        Link => orpheo::WalkKind.Link,
        Other => orpheo::WalkKind.Other,
    };
}

fn detail_walk_owner(o: aukio::Owner) -> orpheo::WalkOwner {
    return match o {
        Private => orpheo::WalkOwner.Mine,
        Shared => orpheo::WalkOwner.MineShared,
        Other => orpheo::WalkOwner.Someone,
        Unknown => orpheo::WalkOwner.Unknown,
        System => orpheo::WalkOwner.System,
        SystemShared => orpheo::WalkOwner.SystemShared,
    };
}

// Walks `path` (absolute) from its file-system root down to the profiles folder, its last component, as
// `detail_cache_folder` describes: the components that end at `make_root` and `make_at` (offsets in `path`, or -1),
// and the last, are made when missing. WALKED with the folder, links resolved, in `out`; MISSING when a component
// Orpheo may not make is missing (the place does not apply); REFUSED with `why`.
fn detail_walk(path: const u8[:], make_root: i64, make_at: i64, named: bool, out: u8[>..]&, why: u8[>..]&,
               note: u8[>..]&, trace: u8[>..]&) -> i64 {
    var text:  u8[>..]          = [];
    var parts: detail_Part[>..] = [];
    var cur:   u8[>..]          = [];
    // The folders walked so far: the length of `cur` at each, and what it lets through below it.
    var lens:  i64[>..]              = [];
    var gates: orpheo::WalkGate[>..] = [];
    var line:  u8[>..]               = [];
    var links = 0;
    var start: u8[>..] = [];
    start.append(path);
    var first = true;
    var target: u8[>..] = [];
    // Each link followed and what it pointed to, NUL after each: read again once the walk is done.
    var followed: u8[>..] = [];
    // The last link followed and its target, to name them when what it leads to is not there.
    var last_link:   u8[>..] = [];
    var last_target: u8[>..] = [];
    while true {
        if first {
            // The file-system root, checked like any folder (nothing is above it).
            let n = detail_root_len(start[..]);
            if n == 0 {
                format(why, "Orpheo cannot walk ", start[..], ", on the way to the browser's private profile; set ",
                       "XDG_CACHE_HOME to the real folder");
                return detail_REFUSED;
            }
            cur.clear();
            // On POSIX the root is `/` however many slashes lead the path.
            cur.append(if detail_windows { start[..n] } else { "/" });
            lens.clear();
            gates.clear();
            first = false;
            let o = aukio::path_owner(cur[..]);
            if o.err != aukio::Err.Ok {
                format(why, "Orpheo could not check ", cur[..], ", on the way to the browser's private profile (", o.err, ")");
                return detail_REFUSED;
            }
            let kind = detail_walk_kind(o.kind);
            let owner = detail_walk_owner(o.owner);
            let v = orpheo::walk_step(orpheo::WalkGate.Trusted, kind, owner, o.sticky, false, false);
            line.clear();
            orpheo::walk_line(line, cur[..], kind, owner, o.sticky, v);
            trace.append(line[..]);
            trace.push('\n');
            if !detail_walk_passes(v, cur[..], owner, why, note) {
                return if v == orpheo::WalkVerdict.Missing { detail_MISSING } else { detail_REFUSED };
            }
            lens.push(cur.len);
            gates.push(orpheo::walk_gate_below(v));
            if parts.len == 0 { detail_push_parts(parts, text, path, n, make_root, make_at, true, false); }
        }
        if parts.len == 0 { break; }
        let part = parts[parts.len - 1];
        parts.resize(parts.len - 1);
        let name = text[part.at..part.at + part.len];
        if name == "." { continue; }
        if name == ".." {
            if lens.len > 1 {
                lens.resize(lens.len - 1);
                gates.resize(gates.len - 1);
                cur.resize(lens[lens.len - 1]);
            }
            continue;
        }
        let parent = cur.len;
        if !detail_separator(cur[cur.len - 1]) { cur.push(detail_sep(path)); }
        cur.append(name);
        let last = parts.len == 0;
        let gate = gates[gates.len - 1];
        let o = aukio::path_owner(cur[..]);
        if o.err != aukio::Err.Ok {
            format(why, "Orpheo could not check ", cur[..], ", on the way to the browser's private profile (", o.err, ")");
            return detail_REFUSED;
        }
        let kind = detail_walk_kind(o.kind);
        let owner = detail_walk_owner(o.owner);
        var v = orpheo::walk_step(gate, kind, owner, o.sticky, last, part.make);
        if v == orpheo::WalkVerdict.Missing { v = orpheo::walk_missing(part.linked, named); }
        if v == orpheo::WalkVerdict.Make {
            let c = aukio::create_private_dir(cur[..]);
            if c.err != aukio::Err.Ok && !c.existed {
                line.clear();
                orpheo::walk_line(line, cur[..], kind, owner, o.sticky, v);
                trace.append(line[..]);
                trace.push('\n');
                format(why, "the folder for the browser's private profile, ", cur[..], ", could not be made");
                return detail_REFUSED;
            }
            if c.existed {
                // Something appeared there meanwhile: walk it again, never making it.
                cur.resize(parent);
                parts.push(detail_Part { part.at, part.len, false, part.linked });
                continue;
            }
        }
        line.clear();
        orpheo::walk_line(line, cur[..], kind, owner, o.sticky, v);
        trace.append(line[..]);
        trace.push('\n');
        if v == orpheo::WalkVerdict.Follow {
            links += 1;
            if links > orpheo::WALK_MOST_LINKS {
                format(why, "there are more than ", orpheo::WALK_MOST_LINKS, " links on the way to the browser's private ",
                       "profile (at ", cur[..], "; a loop?); set XDG_CACHE_HOME to the real folder");
                return detail_REFUSED;
            }
            target.clear();
            let e = aukio::read_link(cur[..], target);
            if e != aukio::Err.Ok || target.len == 0 {
                format(why, "Orpheo could not read where the link ", cur[..], " leads (", e, "); set XDG_CACHE_HOME to the ",
                       "real folder");
                return detail_REFUSED;
            }
            last_link.clear();
            last_link.append(cur[..]);
            last_target.clear();
            last_target.append(target[..]);
            followed.append(cur[..]);
            followed.push(0);
            followed.append(target[..]);
            followed.push(0);
            cur.resize(parent);
            let at = text.len;
            text.append(target[..]);
            if detail_separator(target[0]) || detail_absolute(target[..]) {
                // An absolute target: the walk starts again from its root, then goes on with the rest.
                let n = detail_root_len(text[at..]);
                if n == 0 {
                    format(why, cur[..], " is a link to ", target[..], ", which Orpheo cannot follow; set XDG_CACHE_HOME ",
                           "to the real folder");
                    return detail_REFUSED;
                }
                detail_push_parts(parts, text, text[at..], n, -1, -1, part.make, true);
                first = true;
                start.clear();
                start.append(text[at..at + n]);
            } else {
                detail_push_parts(parts, text, text[at..], 0, -1, -1, part.make, true);
            }
            continue;
        }
        // Missing: the place does not apply, unless a link on the way to a folder the user named leads nowhere (a
        // dangling link, or a target that is not a path, such as `pipe:[N]` from /proc): then the start stops rather
        // than going on elsewhere.
        if v == orpheo::WalkVerdict.Missing { return detail_MISSING; }
        if v == orpheo::WalkVerdict.RefuseNowhere {
            format(why, last_link[..], " points to ", last_target[..], ", which is not there (", cur[..], " is missing), ",
                   "on the way to the browser's private profile; set XDG_CACHE_HOME to the real folder");
            return detail_REFUSED;
        }
        if !detail_walk_passes(v, cur[..], owner, why, note) { return detail_REFUSED; }
        lens.push(cur.len);
        gates.push(orpheo::walk_gate_below(v));
    }
    // Whoever may write to a link's folder could have pointed it elsewhere while the walk went on: every link is read
    // again, and one that changed is refused.
    var k = 0;
    while k < followed.len {
        var e = k;
        while followed[e] != 0 { e += 1; }
        var t = e + 1;
        while followed[t] != 0 { t += 1; }
        target.clear();
        let err = aukio::read_link(followed[k..e], target);
        if err != aukio::Err.Ok || target[..] != followed[e + 1..t] {
            format(why, "the link ", followed[k..e], " changed while Orpheo checked the way to the browser's private ",
                   "profile; set XDG_CACHE_HOME to the real folder");
            return detail_REFUSED;
        }
        k = t + 1;
    }
    out.append(cur[..]);
    return detail_WALKED;
}

// The separator the walk joins components of `path` with: the first one in it.
fn detail_sep(path: const u8[:]) -> u8 {
    for c in path { if detail_separator(c) { return c; } }
    return '/';
}

// Whether verdict `v` on `path` lets the walk go on (a folder that passed, or one just made); if not, `why` says why
// (nothing for MISSING). A folder whose owner could not be established is noted once in `note`.
fn detail_walk_passes(v: orpheo::WalkVerdict, path: const u8[:], owner: orpheo::WalkOwner, why: u8[>..]&,
                      note: u8[>..]&) -> bool {
    if v == orpheo::WalkVerdict.Pass || v == orpheo::WalkVerdict.PassSticky || v == orpheo::WalkVerdict.Make {
        return true;
    }
    if v == orpheo::WalkVerdict.PassUnknown {
        if note.len == 0 {
            format(note, "Orpheo could not establish who may change ", path, " (a network, Windows, FUSE or overlay ",
                   "drive, a rootless container or a sandbox), and uses it anyway");
        }
        return true;
    }
    if v == orpheo::WalkVerdict.RefuseShared && owner == orpheo::WalkOwner.SystemShared {
        format(why, "others can write to ", path, ", on the way to the browser's private profile, and it is not ",
               "sticky, so they could remove or replace what is in it; set XDG_CACHE_HOME to a folder of your own");
    } else if v == orpheo::WalkVerdict.RefuseShared {
        format(why, "others can write to ", path, ", on the way to the browser's private profile, so they could ",
               "remove or replace it; make it writable by you alone (on Linux and macOS chmod go-w, and no access-list ",
               "entries that let others write), or set XDG_CACHE_HOME to a folder of your own");
    } else if v == orpheo::WalkVerdict.RefuseOwner && owner == orpheo::WalkOwner.System {
        format(why, "the folder for the browser's private profile, ", path, ", belongs to the system; set ",
               "XDG_CACHE_HOME to a folder of your own");
    } else if v == orpheo::WalkVerdict.RefuseOwner {
        format(why, path, ", on the way to the browser's private profile, belongs to another user; set ",
               "XDG_CACHE_HOME to a folder of your own");
    } else if v == orpheo::WalkVerdict.RefuseInSticky {
        format(why, path, ", on the way to the browser's private profile, is in a folder others can add to, and is ",
               "not a folder of yours or the system's alone; set XDG_CACHE_HOME to a folder of your own");
    } else if v == orpheo::WalkVerdict.RefuseLink {
        format(why, path, ", on the way to the browser's private profile, is a link in a folder others can add to, ",
               "so it could be anyone's and lead anywhere; set XDG_CACHE_HOME to the real folder it points to");
    } else if v == orpheo::WalkVerdict.RefuseLastLink {
        format(why, "the folder for the browser's private profile, ", path, ", is a link; Orpheo uses only a folder ",
               "of its own there");
    } else if v == orpheo::WalkVerdict.RefuseNotFolder {
        format(why, path, ", on the way to the browser's private profile, is not a folder");
    }
    return false;
}

// Removes the profile at `profile` (inside the profiles folder) with everything in it, never following a link and
// never leaving the profile, `step` entries a call and `detail_REMOVE_DEPTH` levels deep, calling again while a call
// got somewhere and the clock is before `until`, and at most `detail_REMOVE_ENTRIES` entries in all. True when nothing
// is left there; false leaves the rest, which a later start's sweep goes on with.
fn detail_remove_tree(profile: const u8[:], step: i64, until: i64) -> bool {
    var failure: u8[512] = [0; 512];
    var done = 0;
    while true {
        let r = aukio::remove_tree(profile, aukio::TreeLimits { step, detail_REMOVE_DEPTH }, failure[..]);
        if r.end == aukio::TreeEnd.Done || r.end == aukio::TreeEnd.Missing { return true; }
        done += step;
        if r.end != aukio::TreeEnd.EntryLimit || done >= detail_REMOVE_ENTRIES || aukio::now() >= until { return false; }
    }
    return false;
}

// Removes profiles that Orpheos which are no longer running left in `cache` (a crash, kill -9, a power cut): each
// profile whose lock file this run can lock is removed, then its lock file. A profile whose lock another Orpheo holds
// is never touched, nor is anything that is not a folder (a link is refused by its kind, whether or not its lock can
// be taken), nor anything outside `cache`. Bounded by `orpheo::SWEEP_BUDGET_MS` from before the listing (read a bounded
// piece at a time with `aukio::read_folder`, inside the budget), and by
// `orpheo::SWEEP_MOST_PROFILES` locks tried; refused entries count only towards the time. It starts at a random
// candidate, so that what it cannot remove does not hide the same profiles at every start, and a profile it removed
// only in part keeps its (unlocked) lock file and is gone on with at a later start. Returns the line to log, empty when
// there was nothing to say.
fn detail_sweep(cache: const u8[:], out: u8[>..]&) {
    out.clear();
    let until = aukio::now() + orpheo::SWEEP_BUDGET_MS * 1000000;
    let opened = aukio::open_folder(cache);
    if opened.err != aukio::Err.Ok {
        // A folder the user may write in but not read (mode 0300, say): no sweep, and this run's own profile cannot be
        // removed at quit either.
        format(out, "the folder for the browser's private profiles, ", cache, ", cannot be read, so profiles left in ",
               "it are never removed (give yourself read permission on it)");
        return;
    }
    // The listing, one bounded read at a time inside the budget; only names that look like a profile or its lock
    // file are kept.
    var folder = opened.folder;
    var names:  u8[>..]  = [];
    var read:   u8[>..]  = [];
    var bounds: i64[>..] = [];
    var listed = false;
    loop {
        read.clear();
        bounds.clear();
        let l = aukio::read_folder(folder, read, bounds);
        for k in l.names {
            let name = read[bounds[2 * k]..bounds[2 * k + 1]];
            if orpheo::profile_stem(name) > 0 {
                names.append(name);
                names.push('\n');
            }
        }
        if l.err != aukio::Err.Ok { break; }
        if l.ended {
            listed = true;
            break;
        }
        if aukio::now() >= until { break; }
    }
    aukio::close_folder(folder);
    var random: u8[4] = [0; 4];
    random_bytes(random[..]);
    var start = 0;
    for b in random { start = start * 256 + b; }
    var stems: u8[>..] = [];
    let found = orpheo::sweep_candidates(names[..], "", start, stems);
    var c = orpheo::SweepCount { .. };
    c.unlisted = !listed;
    if found == 0 {
        orpheo::sweep_line(out, cache, c);
        return;
    }
    var tried = 0;
    var profile:   u8[>..] = [];
    var lock_path: u8[>..] = [];
    each_split(stems[..], '\n') {
        if it.len > 0 {
            if tried >= orpheo::SWEEP_MOST_PROFILES || aukio::now() >= until {
                c.unseen += 1;
            } else {
                profile.clear();
                format(profile, cache, "/", it);
                lock_path.clear();
                format(lock_path, profile[..], orpheo::LOCK_SUFFIX);
                let before = aukio::path_kind(profile[..]).kind;
                if before != aukio::PathKind.Folder && before != aukio::PathKind.Missing {
                    c.refused += 1;
                } else {
                    tried += 1;
                    let locked = aukio::try_lock_file(lock_path[..]);
                    if locked.err == aukio::Err.Again {
                        c.held += 1;
                    } else if locked.err != aukio::Err.Ok {
                        c.refused += 1;
                    } else {
                        var lock = locked.lock;
                        // Looked at again under the lock: only a folder (or nothing, for a lone lock file) is removed.
                        let kind = aukio::path_kind(profile[..]).kind;
                        if kind == aukio::PathKind.Missing {
                            aukio::remove_locked_file(lock, lock_path[..]);
                            c.lone += 1;
                        } else if kind != aukio::PathKind.Folder {
                            aukio::unlock_file(lock);
                            c.refused += 1;
                        } else if detail_remove_tree(profile[..], orpheo::SWEEP_REMOVE_STEP, until) {
                            aukio::remove_locked_file(lock, lock_path[..]);
                            c.removed += 1;
                        } else {
                            aukio::unlock_file(lock);
                            c.partly += 1;
                        }
                    }
                }
            }
        }
    };
    orpheo::sweep_line(out, cache, c);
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
    flush();
    return news;
}

// Has the writer task send whatever the engine has for the browser.
fn flush() { if detail_live && orpheo::strudel_client.out.len > 0 { aukio::notify_one(orpheo_browser_wake); } }

fn detail_launch(host: orpheo::Host&, now_ns: i64) {
    if detail_program.len == 0 {
        detail_fail(host, "no browser was found; name one with --browser PATH or ORPHEO_BROWSER=PATH");
        return;
    }
    var why:   u8[>..] = [];
    var note:  u8[>..] = [];
    var trace: u8[>..] = [];
    let found = detail_cache_folder(detail_cache, why, note, trace);
    // The walk's verdict on each component, so that a refusal or the warning can be understood from the log. A walk that
    // passed cleanly says nothing: its lines would push the session's own lines out of a small log at every start.
    if trace.len > 0 && (!found || note.len > 0) {
        orpheo::strudel_note(orpheo::strudel_browser, orpheo::LogLevel.Debug, trace[..trace.len - 1], host.inbox,
                             host.inbox_text);
    }
    if !found {
        detail_fail(host, why[..]);
        return;
    }
    if note.len > 0 {
        orpheo::strudel_note(orpheo::strudel_browser, orpheo::LogLevel.Warning, note[..], host.inbox, host.inbox_text);
    }
    if !detail_swept {
        // Once per run, before this run's own profile exists: profiles left by Orpheos that are gone.
        detail_swept = true;
        var line: u8[>..] = [];
        detail_sweep(detail_cache[..], line);
        if line.len > 0 {
            orpheo::strudel_note(orpheo::strudel_browser, orpheo::LogLevel.Info, line[..], host.inbox, host.inbox_text);
        }
    }
    // A fresh random name; its lock is taken first, so no sweep can remove the profile from the moment it exists, then
    // the profile is made private to the user, empty, by Orpheo (the browser uses it as it finds it).
    var random: u8[8] = [0; 8];
    var fresh = false;
    var denied = false;
    for attempt in 4 {
        random_bytes(random[..]);
        detail_profile.clear();
        format(detail_profile, detail_cache[..], "/", orpheo::PROFILE_PREFIX);
        detail_hex(detail_profile, random[..]);
        detail_lock_path.clear();
        format(detail_lock_path, detail_profile[..], orpheo::LOCK_SUFFIX);
        let locked = aukio::try_lock_file(detail_lock_path[..]);
        if locked.err == aukio::Err.Ok {
            detail_lock = locked.lock;
            if aukio::create_private_dir(detail_profile[..]).err == aukio::Err.Ok {
                fresh = true;
                break;
            }
            aukio::remove_locked_file(detail_lock, detail_lock_path[..]);
        } else if locked.err != aukio::Err.Again {
            denied = true;
            break;
        }
    }
    if !fresh {
        detail_profile.clear();
        detail_lock_path.clear();
        if denied {
            detail_fail(host, str("Orpheo cannot write in ", detail_cache[..], ", the folder for the browser's private profile")[..]);
        } else {
            detail_fail(host, str("the browser's private profile could not be made in ", detail_cache[..])[..]);
        }
        return;
    }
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

// Removes the profile this run made, then its lock file through the lock. Whatever could not be removed is left with
// its lock file unlocked, for a later start's sweep.
fn detail_remove_profile() {
    if detail_profile.len == 0 { return; }
    if detail_remove_tree(detail_profile[..], detail_REMOVE_ENTRIES, aukio::now() + 1000000000 * 10) {
        aukio::remove_locked_file(detail_lock, detail_lock_path[..]);
    } else {
        aukio::unlock_file(detail_lock);
    }
    detail_profile.clear();
    detail_lock_path.clear();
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
    // the program on a stale handle). Orpheo is quitting; the profile stays on disk, locked until Orpheo has ended, and
    // a later start's sweep removes it.
    orpheo_browser_generation += 1;
    aukio::notify_all(orpheo_browser_wake);
    detail_live = false;
}
