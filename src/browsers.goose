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

// What a start-up sweep of stale profiles may do at most: look at this many profiles, and spend about this long.
// Profiles beyond either are left for the next start.
let SWEEP_MOST_PROFILES = 8;
let SWEEP_BUDGET_MS = 250;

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

// The profiles a sweep looks at, from a listing of the profiles folder (names separated by newlines): each profile
// name once, whether the listing had the profile, its lock file or both, never `own` (this run's profile, if any), in
// listing order, at most `most`. They go into `out`, newline-separated; returns how many, and how many more there were.
fn sweep_candidates(listing: const u8[:], own: const u8[:], most: i64, out: u8[>..]&) -> i64, i64 {
    out.clear();
    var taken = 0;
    var more = 0;
    var seen: u8[>..] = [];
    each_split(listing, '\n') {
        let n = profile_stem(it);
        if n > 0 && it[..n] != own {
            let stem = it[..n];
            var known = false;
            each_split(seen[..], '\n') { if it == stem { known = true; } };
            if !known {
                seen.append(stem);
                seen.push('\n');
                if taken < most {
                    out.append(stem);
                    out.push('\n');
                    taken += 1;
                } else {
                    more += 1;
                }
            }
        }
    };
    return taken, more;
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
