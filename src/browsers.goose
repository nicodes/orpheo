namespace orpheo;

import std;

// Which browser runs Strudel, and how it is started: data only. The application looks the candidates up in order (the
// first that exists wins) and starts it with these flags; nothing here, nor in the application, asks which operating
// system it runs on. A place that does not exist on this system is simply not found.

// The environment variable that names a browser, as the `--browser` flag does.
let BROWSER_ENV = "ORPHEO_BROWSER";

// Programs looked for on the PATH, lightest first: chrome-headless-shell is made for this and sends nothing at start.
let detail_BROWSER_NAMES = [
    "chrome-headless-shell", "google-chrome-stable", "google-chrome", "chromium", "chromium-browser",
    "microsoft-edge-stable", "microsoft-edge", "brave-browser", "brave", "chrome", "msedge",
];

// Where browsers are installed when they are not on the PATH: a path, under the directory an environment variable
// names when `root` is not empty.
struct BrowserPlace {
    root: const u8[:] = "",
    path: const u8[:] = "",
}

let detail_BROWSER_PLACES = [
    BrowserPlace { "", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" },
    BrowserPlace { "HOME", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" },
    BrowserPlace { "", "/Applications/Chromium.app/Contents/MacOS/Chromium" },
    BrowserPlace { "", "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge" },
    BrowserPlace { "", "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser" },
    BrowserPlace { "", "/opt/google/chrome/chrome" },
    BrowserPlace { "", "/usr/lib/chromium/chromium" },
    BrowserPlace { "", "/snap/bin/chromium" },
    BrowserPlace { "", "/opt/microsoft/msedge/msedge" },
    BrowserPlace { "", "/opt/brave.com/brave/brave" },
    BrowserPlace { "ProgramFiles", "\\Google\\Chrome\\Application\\chrome.exe" },
    BrowserPlace { "ProgramFiles(x86)", "\\Google\\Chrome\\Application\\chrome.exe" },
    BrowserPlace { "LOCALAPPDATA", "\\Google\\Chrome\\Application\\chrome.exe" },
    BrowserPlace { "ProgramFiles(x86)", "\\Microsoft\\Edge\\Application\\msedge.exe" },
    BrowserPlace { "ProgramFiles", "\\Microsoft\\Edge\\Application\\msedge.exe" },
    BrowserPlace { "ProgramFiles", "\\BraveSoftware\\Brave-Browser\\Application\\brave.exe" },
    BrowserPlace { "LOCALAPPDATA", "\\BraveSoftware\\Brave-Browser\\Application\\brave.exe" },
    BrowserPlace { "LOCALAPPDATA", "\\Chromium\\Application\\chrome.exe" },
];

// Where the browser's private profiles live: a folder of the user's own that other users cannot write, never the
// shared temporary folder. The first place that applies wins: under the directory the environment variable `root`
// names, when `needs` (if any) already exists there; that directory itself is made when `own_root` says it may be,
// then `make` (if any), then `path`. `named`: the variable names the cache folder itself, so the user chose it; a link
// on its way that leads nowhere stops the start there, where in a built-in place it only makes the place not apply.
struct CachePlace {
    root:     const u8[:] = "",
    own_root: bool        = false,
    needs:    const u8[:] = "",
    make:     const u8[:] = "",
    path:     const u8[:] = "",
    named:    bool        = false,
}

let detail_CACHE_PLACES = [
    CachePlace { "XDG_CACHE_HOME", true, "", "", "/orpheo", true },
    CachePlace { "LOCALAPPDATA", false, "", "", "\\orpheo" },
    CachePlace { "HOME", false, "/Library/Caches", "", "/Library/Caches/orpheo" },
    CachePlace { "HOME", false, "", "/.cache", "/.cache/orpheo" },
];

// A profile's name in that folder: this prefix and 16 random hex digits. Beside each profile is its lock file, the
// same name with LOCK_SUFFIX, which the Orpheo that made the profile holds for as long as it runs.
let PROFILE_PREFIX = "browser-";
let LOCK_SUFFIX = ".lock";

// What a start-up sweep of stale profiles may do at most: try the locks of this many profiles, and spend about this
// long, listing the folder included. Entries it refuses by their kind (links and the like) do not count towards the
// profiles, only towards the time. What it does not reach is left for the next start, which begins somewhere else.
let SWEEP_MOST_PROFILES = 8;
let SWEEP_BUDGET_MS = 250;
// How many entries one tree-removal call of a sweep deals with; the sweep calls again while time is left, so
// one large profile cannot hold the start up much beyond the budget. About 25 ms here on WSL2.
let SWEEP_REMOVE_STEP = 4000;

// The length of the profile name an entry of the profiles folder is about: `name` itself for a profile
// (`browser-` and 16 lowercase hex digits), the name without LOCK_SUFFIX for its lock file, 0 for anything else.
fn profile_stem(name: const u8[:]) -> i64 {
    let n = PROFILE_PREFIX.len + 16;
    if name.len != n && name.len != n + LOCK_SUFFIX.len { return 0; }
    if name[..PROFILE_PREFIX.len] != PROFILE_PREFIX { return 0; }
    for i in 16 {
        let c = name[PROFILE_PREFIX.len + i];
        if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')) { return 0; }
    }
    if name.len == n + LOCK_SUFFIX.len && name[n..] != LOCK_SUFFIX { return 0; }
    return n;
}

// The profiles a sweep looks at, from a listing of the profiles folder (names separated by newlines, in any order):
// each profile name once, whether the listing had the profile, its lock file or both, never `own` (this run's profile,
// if any). They go into `out`, newline-separated and sorted, starting at the `start`-th of them (modulo their number,
// `start` >= 0) and wrapping round, so that entries a sweep refuses do not stand in front of the same others at every
// start. Returns how many. Names are sorted by the number their 16 hex digits spell: O(n log n) in their number.
fn sweep_candidates(listing: const u8[:], own: const u8[:], start: i64, out: u8[>..]&) -> i64 {
    out.clear();
    var keys: u64[>..] = [];
    each_split(listing, '\n') {
        let k = profile_stem(it);
        if k > 0 && it[..k] != own {
            var v: u64 = 0;
            for c in it[PROFILE_PREFIX.len..k] { v = v * 16 + (if c <= '9' { c - '0' } else { c - 'a' + 10 }); }
            keys.push(v);
        }
    };
    sort(keys[..]);
    var n = 0;
    for i in keys.len {
        if i == 0 || keys[i] != keys[i - 1] {
            keys[n] = keys[i];
            n += 1;
        }
    }
    if n == 0 { return 0; }
    let first = start % n;
    let digits = "0123456789abcdef";
    for j in n {
        let v = keys[(first + j) % n];
        out.append(PROFILE_PREFIX);
        for d in 16 { out.push(digits[((v >> (4 * (15 - d))) & 15) as i64]); }
        out.push('\n');
    }
    return n;
}

// What a sweep did, for its log line.
struct SweepCount {
    removed:  i64  = 0, // stale profiles removed, with their lock files
    lone:     i64  = 0, // lock files without a profile, removed
    partly:   i64  = 0, // profiles partly removed in the time there was; the next start goes on
    held:     i64  = 0, // profiles whose lock another Orpheo holds, not touched
    refused:  i64  = 0, // entries with a profile's name that are not a profile folder of the user's, not touched
    unseen:   i64  = 0, // profiles not reached in the time or the number allowed, left for the next start
    unlisted: bool = false, // the folder was not listed to its end (time ran out, or a read failed): the rest waits
}

// The sweep's log line for `cache` into `out`, or nothing when there is nothing to say.
fn sweep_line(out: u8[>..]&, cache: const u8[:], c: SweepCount) {
    out.clear();
    if c.removed == 0 && c.lone == 0 && c.partly == 0 && c.held == 0 && c.refused == 0 && c.unseen == 0
        && !c.unlisted {
        return;
    }
    format(out, "stale browser profiles in ", cache, ": ", c.removed, " removed");
    if c.lone > 0 { format(out, ", ", c.lone, " lone lock files removed"); }
    if c.partly > 0 { format(out, ", ", c.partly, " partly removed (the next start goes on)"); }
    if c.held > 0 { format(out, ", ", c.held, " in use by another Orpheo"); }
    if c.unseen > 0 { format(out, ", ", c.unseen, " left for the next start"); }
    if c.refused > 0 { format(out, ", ", c.refused, " not touched (not a profile folder of yours)"); }
    if c.unlisted { out.append(", the rest of the folder not listed (the next start goes on)"); }
}

// The walk to the profiles folder. Orpheo checks every folder on the path from the file-system root down, because
// whoever may write to a folder above the profiles can rename it away and put another in its place. The application
// asks the system what each component is (its kind, who owns it, whether others may write to it, whether it is sticky)
// and this table decides; it never touches the file system itself.

// What a component of the path is.
enum WalkKind { Missing, Folder, Link, Other }

// Who owns a component and who else may write to it: the user (`Mine`), the user with others who may write
// (`MineShared`), the system (`System`, `SystemShared` likewise), another user (`Someone`), or nobody can tell
// (`Unknown`: a network, Windows or FUSE drive, an overlay, a sandbox; and every link).
enum WalkOwner { Mine, MineShared, System, SystemShared, Someone, Unknown }

// What the folder above a component lets through: `Trusted`, a folder of the user's or the system's alone (and the
// file-system root, which has nothing above it); `Unchecked`, a folder whose owner could not be established, used with
// a warning; `Sticky`, a folder others may add to but not remove from (the sticky bit, as on /tmp).
enum WalkGate { Trusted, Unchecked, Sticky }

// The walk's verdict on one component.
enum WalkVerdict {
    // A folder of the user's or the system's alone: the walk goes on below it.
    Pass,
    // A sticky folder others may add to: below it, only a folder of the user's or the system's alone.
    PassSticky,
    // A folder whose owner could not be established: used, with one warning; a link below it is followed under it.
    PassUnknown,
    // A link in a folder that passed, not a sticky one: the walk goes on along what it points to.
    Follow,
    // Nothing there, and Orpheo makes it here, private to the user.
    Make,
    // Nothing there, and it is not Orpheo's to make: this place does not apply.
    Missing,
    // Others may write to it, and it is not sticky (or it is the profiles folder itself).
    RefuseShared,
    // Another user's; or, for the profiles folder itself, anyone's but the user's.
    RefuseOwner,
    // A link where links are not followed: in a folder others may add to.
    RefuseLink,
    // The profiles folder itself is a link.
    RefuseLastLink,
    // Neither a folder nor a link.
    RefuseNotFolder,
    // In a sticky folder, and not a folder of the user's or the system's alone.
    RefuseInSticky,
    // Missing, where a link on the way to a folder the user named leads (a dangling link, or a target that is not a
    // path): `walk_step` never gives it; the walk does, in place of `Missing`, through `walk_missing`.
    RefuseNowhere,
}

// The verdict on one component: `gate` is what the folder above it lets through, `kind`, `owner` and `sticky` what
// it is, `last` whether it is the profiles folder itself, `may_make` whether Orpheo makes it when it is missing.
//
// - Missing: made when Orpheo may make it, else the place does not apply.
// - Neither a folder nor a link: refused.
// - A link: followed when the folder it is in is the user's or the system's alone, or one whose owner is unknown
//   (under that folder's warning: the target is walked in full like any path, and the link read again after the
//   walk); refused in a folder others may add to, and always when it is the profiles folder itself. Orpheo cannot
//   tell who owns a link, so a link in a folder others may add to (even a sticky one) could be someone else's.
// - In a sticky folder: a folder of the user's or the system's alone passes; anything else is refused.
// - The profiles folder itself: the user's alone passes, unknown passes with the warning, anything else is refused.
// - Any other folder: the user's or the system's alone passes; unknown passes with the warning; one others may write
//   to passes only when it is sticky (as /tmp is; root's own /tmp is the same for Orpheo run as root); another user's
//   is refused.
fn walk_step(gate: WalkGate, kind: WalkKind, owner: WalkOwner, sticky: bool, last: bool, may_make: bool) -> WalkVerdict {
    if kind == WalkKind.Missing { return if may_make { WalkVerdict.Make } else { WalkVerdict.Missing }; }
    if kind == WalkKind.Other { return WalkVerdict.RefuseNotFolder; }
    if kind == WalkKind.Link {
        if last { return WalkVerdict.RefuseLastLink; }
        // Below a folder whose owner is unknown, under the same policy as that folder (its one warning): the target is
        // walked in full like any path, and the link read again after the walk. Never in a folder others can add to.
        return if gate == WalkGate.Sticky { WalkVerdict.RefuseLink } else { WalkVerdict.Follow };
    }
    if gate == WalkGate.Sticky {
        if owner == WalkOwner.Mine || (owner == WalkOwner.System && !last) { return WalkVerdict.Pass; }
        return if last && owner == WalkOwner.System { WalkVerdict.RefuseOwner } else { WalkVerdict.RefuseInSticky };
    }
    if last {
        if owner == WalkOwner.Mine { return WalkVerdict.Pass; }
        if owner == WalkOwner.Unknown { return WalkVerdict.PassUnknown; }
        if owner == WalkOwner.MineShared || owner == WalkOwner.SystemShared { return WalkVerdict.RefuseShared; }
        return WalkVerdict.RefuseOwner;
    }
    if owner == WalkOwner.Mine || owner == WalkOwner.System { return WalkVerdict.Pass; }
    if owner == WalkOwner.Unknown { return WalkVerdict.PassUnknown; }
    if owner == WalkOwner.MineShared || owner == WalkOwner.SystemShared {
        return if sticky { WalkVerdict.PassSticky } else { WalkVerdict.RefuseShared };
    }
    return WalkVerdict.RefuseOwner;
}

// What the folder a verdict passed lets through below it; `Trusted` for anything else (the walk stops there).
fn walk_gate_below(v: WalkVerdict) -> WalkGate {
    if v == WalkVerdict.PassSticky { return WalkGate.Sticky; }
    if v == WalkVerdict.PassUnknown { return WalkGate.Unchecked; }
    return WalkGate.Trusted;
}

// The most links the walk follows; one more and the place is refused (a loop ends here too).
let WALK_MOST_LINKS = 40;

// The walk's debug line for one component into `out`: where it is, what it is, and the verdict.
fn walk_line(out: u8[>..]&, path: const u8[:], kind: WalkKind, owner: WalkOwner, sticky: bool, v: WalkVerdict) {
    out.clear();
    format(out, "cache folder walk: ", path, ": ");
    if kind == WalkKind.Missing {
        out.append("missing");
    } else if kind == WalkKind.Link {
        out.append("a link");
    } else if kind == WalkKind.Other {
        out.append("not a folder");
    } else {
        out.append(match owner {
            Mine => "yours alone",
            MineShared => "yours, others may write",
            System => "the system's alone",
            SystemShared => "the system's, others may write",
            Someone => "another user's",
            Unknown => "owner unknown",
        });
        if sticky { out.append(", sticky"); }
    }
    out.append(" -> ");
    out.append(match v {
        Pass => "passes",
        PassSticky => "passes (only a folder of yours or the system's below)",
        PassUnknown => "used with a warning",
        Follow => "followed",
        Make => "made",
        Missing => "this place does not apply",
        RefuseShared => "refused (others may write to it)",
        RefuseOwner => "refused (not yours)",
        RefuseLink => "refused (a link in a folder others may add to)",
        RefuseNowhere => "refused (a link on the way leads nowhere)",
        RefuseLastLink => "refused (the profiles folder is a link)",
        RefuseNotFolder => "refused (not a folder)",
        RefuseInSticky => "refused (in a folder others may add to, and not yours or the system's alone)",
    });
}

// The verdict on a component that is missing (`walk_step` said `Missing`): `linked` when it comes from a link's
// target, `named` when the place is a folder the user named. Only a link that leads nowhere on the way to a named
// folder is refused; otherwise the place does not apply and the next one is tried, as for any missing folder.
fn walk_missing(linked: bool, named: bool) -> WalkVerdict {
    return if linked && named { WalkVerdict.RefuseNowhere } else { WalkVerdict.Missing };
}

fn cache_places() -> const CachePlace[:] { return detail_CACHE_PLACES[..]; }

fn browser_names() -> const u8[:][:] { return detail_BROWSER_NAMES[..]; }

fn browser_places() -> const BrowserPlace[:] { return detail_BROWSER_PLACES[..]; }

// The flags every browser starts with, before the private profile and the pipe numbers (`browser_arguments`).
let detail_BROWSER_FLAGS = [
    // The DevTools Protocol on descriptors 3 (commands in) and 4 (replies out). Windows has no descriptors to inherit,
    // so the handles are also named (`--remote-debugging-io-pipes`, which the others ignore).
    "--remote-debugging-pipe",
    // No window. chrome-headless-shell is headless anyway and takes the flag without complaint.
    "--headless=new",
    // Strudel's audio starts without a click.
    "--autoplay-policy=no-user-gesture-required",
    // Strudel's scheduler runs on timers, which a hidden page would otherwise have slowed down.
    "--disable-background-timer-throttling",
    "--disable-renderer-backgrounding",
    "--disable-backgrounding-occluded-windows",
    // No first-run dialogs, and as little of the browser's own traffic as flags can stop: updates, sync, field trials'
    // fetches, safe-browsing and crash reports, the time service. Three Google hosts a full Chrome still calls at
    // start (www.google.com, clients2.google.com, accounts.google.com) are mapped to nothing (`--host-resolver-rules`);
    // other traffic of a full Chrome may remain. chrome-headless-shell sends none. A pattern's own samples still load.
    "--no-first-run",
    "--no-default-browser-check",
    "--no-service-autorun",
    "--disable-background-networking",
    "--disable-component-update",
    "--disable-sync",
    "--disable-default-apps",
    "--disable-domain-reliability",
    "--disable-client-side-phishing-detection",
    "--disable-breakpad",
    "--metrics-recording-only",
    "--no-pings",
    "--disable-search-engine-choice-screen",
    "--disable-features=Translate,OptimizationHints,MediaRouter,DialMediaRouteProvider,AutofillServerCommunication,CertificateTransparencyComponentUpdater,InterestFeedContentSuggestions,NetworkTimeServiceQuerying",
    "--host-resolver-rules=MAP www.google.com ~NOTFOUND, MAP clients2.google.com ~NOTFOUND, MAP accounts.google.com ~NOTFOUND",
    // No keychain or keyring prompt for a profile that holds no passwords.
    "--password-store=basic",
    "--use-mock-keychain",
];

// Every argument after the program, in order, one per line: the flags, the private profile, the pipes and the first
// page. `to_browser` and `from_browser` are the numbers the browser knows its two pipes by.
fn browser_arguments(out: u8[>..]&, profile: const u8[:], to_browser: i64, from_browser: i64) {
    out.clear();
    for flag in detail_BROWSER_FLAGS {
        out.append(flag);
        out.push('\n');
    }
    format(out, "--remote-debugging-io-pipes=", to_browser, ",", from_browser, "\n");
    format(out, "--user-data-dir=", profile, "\n");
    out.append("about:blank\n");
}

// The engine a name on the command line asks for.
fn engine_kind_named(name: const u8[:]) -> EngineKind, bool {
    if name == "null" { return EngineKind.Null, true; }
    if name == "strudel" { return EngineKind.Strudel, true; }
    return EngineKind.Null, false;
}
