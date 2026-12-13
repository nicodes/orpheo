import platform.loon;
import platform.aukio;
import orpheo from "..";
import loon from "nicodes/loon@v0.6.0";
import aukio from "github.com/nicodes/aukio@v0.6.0";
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
        "  --engine strudel|null    The engine for new files. Default: strudel when a browser is found, else null\n",
        "  --browser PATH           The Chrome, Chromium, Edge, Brave or chrome-headless-shell that runs Strudel\n",
        "                           (or set ", orpheo::BROWSER_ENV, "=PATH); by default the first one found\n"));
}

fn fail(text: const u8[:]) {
    write_stderr(str("orpheo: ", text, "\n"));
    exit(2);
}

fn main() {
    let arguments = args();
    var directory: u8[>..] = [];
    var engine:    u8[>..] = [];
    var browser:   u8[>..] = [];
    var has_directory = false;
    var i = 1;
    while i < arguments.len {
        let argument = arguments[i];
        if argument == "--help" || argument == "-h" { usage(); return; }
        if argument == "--version" { write_stdout(str("orpheo ", orpheo::VERSION, "\n")); return; }
        if argument == "--engine" || argument == "--browser" {
            if i + 1 >= arguments.len { fail(str(argument, " needs a value. See orpheo --help.")[..]); return; }
            if argument == "--engine" { engine.append(arguments[i + 1]); } else { browser.append(arguments[i + 1]); }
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
    if !orpheo_session::open(directory[..], kind, note[..]) { exit(1); }
}
