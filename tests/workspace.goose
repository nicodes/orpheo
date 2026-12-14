// Workspace file handling: listing, reading, atomic saving, creating, and the editor's text normalisation.
import orpheo from "..";
import loon from "nicodes/loon@092f44da10272b4559e34f7d2a803e5a7bbef0f7";
import .support;
import os;
import std;

fn listing() {
    let directory = check::scratch("workspace-list");
    check::write(directory, "b.strudel", "b");
    check::write(directory, "a.tidal", "a");
    check::write(directory, ".secret", "x");
    check::write(directory, "notes.txt", "n");
    // The workspace's configuration file is not a pattern: never listed, read or created as one.
    check::write(directory, "orpheo.toml", "[start]\n");
    assert(make_dir(str(directory, "/folder")));
    var names: u8[>..] = [];
    assert(orpheo::list_patterns(directory[..], names));
    assert(names[..] == "a.tidal\nb.strudel\nnotes.txt\n");
    var text: u8[>..] = [];
    let read, why = orpheo::read_pattern(directory[..], "orpheo.toml", text);
    assert(!read && why == "not a pattern file name" && text.len == 0);
    assert(orpheo::name_problem("orpheo.toml") == "orpheo.toml is the workspace's configuration file, not a pattern");
    assert(delete_dir(str(directory, "/folder")));
    names.clear();
    assert(!orpheo::list_patterns(str(directory, "/missing")[..], names));
    assert(names.len == 0);
    // A trailing separator on the folder works the same.
    assert(orpheo::join_path("dir/", "a") == "dir/a" && orpheo::join_path("dir", "a") == "dir/a");
}

fn reading_and_saving() {
    let directory = check::scratch("workspace-io");
    check::write(directory, "a.strudel", "s(\"bd\")\n");
    var text: u8[>..] = [];
    var ok, problem = orpheo::read_pattern(directory[..], "a.strudel", text);
    assert(ok && problem.len == 0 && text[..] == "s(\"bd\")\n");

    text.clear();
    ok, problem = orpheo::read_pattern(directory[..], "missing.strudel", text);
    assert(!ok && problem == "the file does not exist" && text.len == 0);

    check::write(directory, "binary.bin", "ab\x00cd");
    ok, problem = orpheo::read_pattern(directory[..], "binary.bin", text);
    assert(!ok && problem == "the file is not text");

    var big: u8[>..] = [];
    big.resize(orpheo::MAX_PATTERN_BYTES + 1, 'x');
    check::write(directory, "big.strudel", big[..]);
    ok, problem = orpheo::read_pattern(directory[..], "big.strudel", text);
    assert(!ok && problem == "the file is larger than 1 MiB");
    ok, problem = orpheo::save_pattern(directory[..], "a.strudel", big[..]);
    assert(!ok && check::read(directory, "a.strudel")[..] == "s(\"bd\")\n");

    ok, problem = orpheo::save_pattern(directory[..], "a.strudel", "note(\"c\")");
    assert(ok && check::read(directory, "a.strudel")[..] == "note(\"c\")");
    // The atomic write leaves no temporary file behind.
    var names: u8[>..] = [];
    assert(orpheo::list_patterns(directory[..], names));
    assert(names[..] == "a.strudel\nbig.strudel\nbinary.bin\n");

    ok, problem = orpheo::create_pattern(directory[..], "new.strudel");
    assert(ok && file_exists(str(directory, "/new.strudel")) && check::read(directory, "new.strudel").len == 0);
}

fn text_kept_exactly() {
    // The editor keeps a file's bytes: CRLF, a lone CR, tabs and control characters come back unchanged.
    var code = orpheo::CodeBuffer { .. };
    for text in ["a\nb\n", "a\r\nb\rc\td\r\n", "a\x01b", "note(\"é ♪\")\n\tx"] {
        assert(loon::code_load(code, text));
        var out: u8[>..] = [];
        loon::code_text(code, out);
        assert(out[..] == text);
    }
    // Offsets and editor positions agree, CRLF included.
    let crlf = "ab\r\ncd\r\n";
    assert(orpheo::offset_of(crlf, loon::CodePosition { 1, 1 }) == 5);
    assert(orpheo::offset_of(crlf, loon::CodePosition { 0, 9 }) == 3);
    let p = orpheo::position_of(crlf, 5);
    assert(p.line == 1 && p.column == 1);

    var line: orpheo::Line = [];
    var long: u8[>..]      = [];
    for i in 300 { long.append("é"); }
    orpheo::set(line, long[..]);
    assert(line.len == 256 && line[..] == long[..256]);
    orpheo::set(line, str("x", long[..])[..]);
    // Clipped at a character boundary, never inside one.
    assert(line.len == 255);
}

fn main() {
    listing();
    reading_and_saving();
    text_kept_exactly();
    print("workspace: ok");
}
