import platform.loon;
import platform.aukio;
import orpheo from "..";
import loon from "nicodes/loon@v0.6.0";
import aukio from "github.com/nicodes/aukio@v0.6.0";
import .session;
import os;
import std;

fn usage() {
    write_stdout(str("Orpheo · a terminal control room for live-coding music engines\n\n",
        "  orpheo [DIR]       Open the folder DIR (default: the current folder) as a workspace of pattern files\n",
        "  orpheo --help      Show this help\n",
        "  orpheo --version   Show the version\n"));
}

fn main() {
    let arguments = args();
    var directory: const u8[:] = ".";
    if arguments.len == 2 {
        let argument = arguments[1];
        if argument == "--help" || argument == "-h" { usage(); return; }
        if argument == "--version" { write_stdout(str("orpheo ", orpheo::VERSION, "\n")); return; }
        if argument.len > 0 && argument[0] == '-' {
            write_stderr(str("orpheo: unknown option ", argument, ". See orpheo --help.\n"));
            exit(2);
            return;
        }
        directory = argument;
    } else if arguments.len > 2 {
        write_stderr("orpheo: too many arguments. See orpheo --help.\n");
        exit(2);
        return;
    }
    if !is_dir(directory) {
        write_stderr(str("orpheo: ", directory, " is not a folder\n"));
        exit(2);
        return;
    }
    // A copy: the session may read the arguments again, which would move what `directory` points into.
    var workspace: u8[>..] = [];
    workspace.append(directory);
    if !orpheo_session::open(workspace[..]) { exit(1); }
}
