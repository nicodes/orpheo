// Workspace file handling: listing, reading, atomic saving, creating, and the editor's text normalisation.
import orpheo from "..";
import loon from "nicodes/loon@v0.5.0";
import .support;
import os;
import std;

fn listing() {
    let directory = check::scratch("workspace-list");
    check::write(directory, "b.strudel", "b");
    check::write(directory, "a.tidal", "a");
    check::write(directory, ".secret", "x");
    check::write(directory, "notes.txt", "n");
    assert(make_dir(str(directory, "/folder")));
    var names: u8[>..] = [];
    assert(orpheo::list_patterns(directory[..], names));
    assert(names[..] == "a.tidal\nb.strudel\nnotes.txt\n");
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

fn normalisation() {
    var buffer = orpheo::Buffer { .. };
    assert(!orpheo::buffer_set(buffer, "a\nb\n"));
    assert(orpheo::buffer_text(buffer) == "a\nb\n" && orpheo::buffer_caret(buffer) == 0);
    // CRLF, a lone CR and a tab are converted, and the caller is told.
    assert(orpheo::buffer_set(buffer, "a\r\nb\rc\td"));
    assert(orpheo::buffer_text(buffer) == "a\nb\nc    d");
    // Other control characters are dropped by the editor; that is reported as a change as well.
    assert(orpheo::buffer_set(buffer, "a\x01b"));
    assert(orpheo::buffer_text(buffer) == "ab");
    // UTF-8 text is kept whole.
    assert(!orpheo::buffer_set(buffer, "note(\"é ♪\")"));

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
    normalisation();
    print("workspace: ok");
}
