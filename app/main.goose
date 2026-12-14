import platform.loon;
import platform.aukio;
import orpheo from "..";
import loon from "nicodes/loon@v0.6.0";
import aukio from "github.com/nicodes/aukio@c1851cc03657a119b3a5c9cf340c98ec35dff82e";
import .browser;
import .session;
import os;
import std;

fn usage() {
    write_stdout(str("Orpheo · a terminal control room for live-coding music engines\n\n",
        "  orpheo [DIR] [OPTIONS]   Open the folder DIR (default: the current folder) as a workspace of pattern files\n",
        "  orpheo --help            Show this help\n",
        "  orpheo --version         Show the version\n\n",
        "Options:\n",
        "  --engine strudel|null    The engine that plays every file opened in this run. Default: strudel when a\n",
        "                           browser is found, else null\n",
        "  --browser PATH           The Chrome, Chromium, Edge, Brave or chrome-headless-shell that runs Strudel\n",
        "                           (or set ", orpheo::BROWSER_ENV, "=PATH); by default the first one found\n",
        "  --config PATH            The configuration file to use instead of the user's own\n",
        "  --edit-config            Start in your configuration file (F6 opens it, and the workspace's, at any time)\n",
        "  --print-config           Write the built-in configuration, as a commented file, and stop\n"));
}

fn fail(text: const u8[:]) {
    write_stderr(str("orpheo: ", text, "\n"));
    exit(2);
}

// The user's configuration file: the first place of `orpheo::config_places` whose variable names an absolute folder
// (and where the folder it needs exists). Empty when none applies.
fn config_path(out: u8[>..]&) {
    var root:   u8[>..] = [];
    var needed: u8[>..] = [];
    for place in orpheo::config_places() {
        root.clear();
        if !env(place.root, root) || !orpheo_browser::detail_absolute(root[..]) { continue; }
        while root.len > 1 && (root[root.len - 1] == '/' || root[root.len - 1] == '\\') { root.resize(root.len - 1); }
        if place.needs.len > 0 {
            needed.clear();
            format(needed, root[..], place.needs);
            if !is_dir(needed[..]) { continue; }
        }
        format(out, root[..], place.path);
        return;
    }
}

fn main() {
    // Paths follow the operating system's rules (app/session.goose tells them apart): on Windows `\` separates
    // components too and `\\server\share` is a root.
    orpheo_browser::windows_paths(orpheo_session::detail_console());
    let arguments = args();
    var directory: u8[>..] = [];
    var engine:    u8[>..] = [];
    var browser:   u8[>..] = [];
    var config:    u8[>..] = [];
    var has_config = false;
    var has_directory = false;
    var edit_config = false;
    var i = 1;
    while i < arguments.len {
        let argument = arguments[i];
        if argument == "--help" || argument == "-h" { usage(); return; }
        if argument == "--version" { write_stdout(str("orpheo ", orpheo::VERSION, "\n")); return; }
        if argument == "--print-config" {
            var text: u8[>..] = [];
            orpheo::config_print(text);
            write_stdout(text[..]);
            return;
        }
        if argument == "--edit-config" {
            edit_config = true;
            i += 1;
            continue;
        }
        if argument == "--engine" || argument == "--browser" || argument == "--config" {
            if i + 1 >= arguments.len { fail(str(argument, " needs a value. See orpheo --help.")[..]); return; }
            if argument == "--engine" { engine.append(arguments[i + 1]); }
            else if argument == "--browser" { browser.append(arguments[i + 1]); }
            else {
                config.append(arguments[i + 1]);
                has_config = true;
            }
            i += 2;
            continue;
        }
        if argument.len > 0 && argument[0] == '-' { fail(str("unknown option ", argument, ". See orpheo --help.")[..]); return; }
        if has_directory { fail("too many arguments. See orpheo --help."); return; }
        directory.append(argument);
        has_directory = true;
        i += 1;
    }
    if !has_directory { directory.append("."); }
    var kind = orpheo::EngineKind.Strudel;
    if engine.len > 0 {
        let named, known = orpheo::engine_kind_named(engine[..]);
        if !known { fail(str("unknown engine ", engine[..], "; the engines are strudel and null")[..]); return; }
        kind = named;
    }
    // The browser for Strudel. Without one, Strudel was asked for by name: say so and stop. Otherwise use the null
    // engine and say how to name a browser.
    var note: u8[>..] = [];
    if kind == orpheo::EngineKind.Strudel {
        var why: u8[>..] = [];
        let found = orpheo_browser::find_browser(browser[..], why);
        if found.found {
            orpheo_browser::choose(found.path[..]);
        } else if engine.len > 0 || browser.len > 0 {
            fail(str("the Strudel engine needs a browser: ", why[..])[..]);
            return;
        } else {
            kind = orpheo::EngineKind.Null;
            format(note, "Strudel is off: ", why[..], ". The null engine plays instead.");
        }
    }
    if !is_dir(directory[..]) { fail(str(directory[..], " is not a folder")[..]); return; }
    if has_config {
        if !file_exists(config[..]) { fail(str("the configuration file ", config[..], " does not exist")[..]); return; }
    } else {
        config_path(config);
    }
    if !orpheo_session::open(directory[..], kind, note[..], config[..], edit_config) { exit(1); }
}
