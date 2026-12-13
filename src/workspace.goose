namespace orpheo;

import os;
import std;

// A workspace is a folder of pattern files: the regular files directly inside it whose names are safe to show and
// write back, hidden files and folders left out. Orpheo reads and writes only those names inside that folder.

// Larger files are refused: a pattern is a page of code, and the editor holds the whole file.
let MAX_PATTERN_BYTES = 1048576;
let MAX_NAME_BYTES = 200;

fn detail_lower(c: u8) -> u8 { return if c >= 'A' && c <= 'Z' { c + 32 } else { c }; }

// True when `stem` (case-insensitive) is a name Windows reserves for a device, with or without an extension.
fn detail_reserved(name: const u8[:]) -> bool {
    var stem_end = 0;
    while stem_end < name.len && name[stem_end] != '.' { stem_end += 1; }
    let stem = name[..stem_end];
    var lower: u8[>..] = [];
    for c in stem { lower.push(detail_lower(c)); }
    if lower == "con" || lower == "prn" || lower == "aux" || lower == "nul" { return true; }
    if lower.len == 4 && (lower[..3] == "com" || lower[..3] == "lpt") && lower[3] >= '1' && lower[3] <= '9' { return true; }
    return false;
}

// Why `name` cannot be a pattern file's name, or "" when it can. A name is one path component: no separators, no
// parent references, nothing hidden, nothing Windows cannot store.
fn name_problem(name: const u8[:]) -> const u8[:] {
    if name.len == 0 { return "the name is empty"; }
    if name.len > MAX_NAME_BYTES { return "the name is too long"; }
    if name[0] == '.' { return "the name may not start with a dot"; }
    let last = name[name.len - 1];
    if last == '.' || last == ' ' { return "the name may not end with a dot or a space"; }
    for c in name {
        if c < 32 || c == 127 { return "the name may not contain control characters"; }
        if c == '/' || c == '\\' || c == ':' { return "the name may not contain a path separator or a colon"; }
        if c == '<' || c == '>' || c == '"' || c == '|' || c == '?' || c == '*' {
            return "the name may not contain < > \" | ? or *";
        }
    }
    if detail_reserved(name) { return "the name is reserved on Windows"; }
    // The workspace's own configuration file is never a pattern: it is not listed, opened, created or evaluated.
    if name == WORKSPACE_CONFIG_FILE { return "orpheo.toml is the workspace's configuration file, not a pattern"; }
    return "";
}

fn valid_name(name: const u8[:]) -> bool { return name_problem(name).len == 0; }

fn join_path(directory: const u8[:], name: const u8[:]) -> u8[>..] {
    var path: u8[>..] = [];
    path.append(directory);
    if path.len > 0 && path[path.len - 1] != '/' && path[path.len - 1] != '\\' { path.push('/'); }
    path.append(name);
    return path;
}

// Appends the workspace's pattern file names to `out`, one per line, sorted bytewise. False when the folder cannot
// be read.
fn list_patterns(directory: const u8[:], out: u8[>..]&) -> bool {
    var entries: u8[>..] = [];
    if !list_dir(directory, entries) { return false; }
    each_split(entries[..], '\n') {
        if valid_name(it) {
            let path = join_path(directory, it);
            if file_exists(path) && !is_dir(path) {
                out.append(it);
                out.push('\n');
            }
        }
    };
    return true;
}

// Reads a pattern file into `out`. On failure `out` is unchanged and the result says why.
fn read_pattern(directory: const u8[:], name: const u8[:], out: u8[>..]&) -> bool, const u8[:] {
    if !valid_name(name) { return false, "not a pattern file name"; }
    let path = join_path(directory, name);
    if !file_exists(path) { return false, "the file does not exist"; }
    var data: u8[>..] = [];
    let got = read_file(path, 0, MAX_PATTERN_BYTES + 1, data);
    if got < 0 { return false, "the file cannot be read"; }
    if data.len > MAX_PATTERN_BYTES { return false, "the file is larger than 1 MiB"; }
    for c in data { if c == 0 { return false, "the file is not text"; } }
    out.append(data);
    return true, "";
}

// Writes a pattern file in one step: a new file beside it, flushed and renamed over it, so a failure leaves the old
// contents whole.
fn save_pattern(directory: const u8[:], name: const u8[:], text: const u8[:]) -> bool, const u8[:] {
    if !valid_name(name) { return false, "not a pattern file name"; }
    if text.len > MAX_PATTERN_BYTES { return false, "the text is larger than 1 MiB"; }
    if !write_file_atomic(join_path(directory, name), text) { return false, "the file cannot be written"; }
    return true, "";
}

// Creates an empty pattern file. Never replaces an existing file or folder.
fn create_pattern(directory: const u8[:], name: const u8[:]) -> bool, const u8[:] {
    let problem = name_problem(name);
    if problem.len > 0 { return false, problem; }
    let path = join_path(directory, name);
    if file_exists(path) || is_dir(path) { return false, "a file with that name already exists"; }
    if !write_file_atomic(path, "") { return false, "the file cannot be created"; }
    return true, "";
}
