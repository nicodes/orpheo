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
// then `make` (if any), then `path`.
struct CachePlace {
    root:     const u8[:] = "",
    own_root: bool        = false,
    needs:    const u8[:] = "",
    make:     const u8[:] = "",
    path:     const u8[:] = "",
}

let detail_CACHE_PLACES = [
    CachePlace { "XDG_CACHE_HOME", true, "", "", "/orpheo" },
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
