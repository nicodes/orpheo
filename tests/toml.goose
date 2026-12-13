// The TOML subset reader on its own: every kind of value, tables and arrays of tables, comments, and the errors, each
// with its line.
import toml from "../src/toml";
import std;

fn read(doc: toml::Document&, text: const u8[:]) {
    if !toml::parse(doc, text) {
        var message: u8[>..] = [];
        format(message, "unexpected error on line ", doc.error_line, ": ", doc.error[..], "\n");
        print(message[..]);
        assert(false);
    }
}

// The error for `text`, which must not be read.
fn refused(text: const u8[:], line: i64, part: const u8[:]) {
    var doc = toml::Document { .. };
    assert(!toml::parse(doc, text));
    var found = false;
    if doc.error.len >= part.len {
        for i in doc.error.len - part.len + 1 { if doc.error[i..i + part.len] == part { found = true; } }
    }
    if !found || doc.error_line != line {
        var message: u8[>..] = [];
        format(message, "expected line ", line, " '", part, "', got line ", doc.error_line, " '", doc.error[..], "'\n");
        print(message[..]);
        assert(false);
    }
}

fn scalars() {
    var doc = toml::Document { .. };
    read(doc, str("# a comment\nname = \"Orpheo\"  # trailing\nliteral = 'C:\\path'\ncount = 42\nnegative = -7\n",
                   "big = 1_000\nratio = 0.5\nexp = 1e3\nneg_exp = -2.5E-1\nyes = true\nno = false\n",
                   "\"quoted key\" = \"\\u00e9\\t\\\"\\\\\"\nempty = \"\"\ninf = inf\n")[..]);
    assert(toml::string_of(doc, toml::get(doc, toml::ROOT, "name")) == "Orpheo");
    assert(toml::string_of(doc, toml::get(doc, toml::ROOT, "literal")) == "C:\\path");
    assert(doc.values[toml::get(doc, toml::ROOT, "count")].integer == 42);
    assert(doc.values[toml::get(doc, toml::ROOT, "negative")].integer == -7);
    assert(doc.values[toml::get(doc, toml::ROOT, "big")].integer == 1000);
    assert(doc.values[toml::get(doc, toml::ROOT, "ratio")].float == 0.5);
    assert(doc.values[toml::get(doc, toml::ROOT, "exp")].float == 1000.0);
    assert(doc.values[toml::get(doc, toml::ROOT, "neg_exp")].float == -0.25);
    assert(doc.values[toml::get(doc, toml::ROOT, "yes")].boolean);
    assert(!doc.values[toml::get(doc, toml::ROOT, "no")].boolean);
    assert(toml::string_of(doc, toml::get(doc, toml::ROOT, "quoted key")) == "é\t\"\\");
    assert(toml::string_of(doc, toml::get(doc, toml::ROOT, "empty")) == "");
    assert(doc.values[toml::get(doc, toml::ROOT, "inf")].float > 1e300);
    let n, ok = toml::number_of(doc, toml::get(doc, toml::ROOT, "count"));
    assert(ok && n == 42.0);
    assert(doc.values[toml::get(doc, toml::ROOT, "ratio")].line == 7);
    assert(toml::get(doc, toml::ROOT, "missing") == -1);
}

fn tables() {
    var doc = toml::Document { .. };
    read(doc, str("top = 1\n[theme]\nbackground = \"#000000\"\n[theme.signal]\nstops = [\"#0000ff\", \"#ff0000\"]\n",
                   "[[layout]]\nid = \"a\"\n[[layout]]\nid = \"b\"\nroot = { row = [ { panel = \"editor\", weight = 2 },\n",
                   "  { panel = \"log\", cells = 30 },  # the log\n] }\n[panel.log]\nall = true\na.b.c = 3\n")[..]);
    let theme = toml::get(doc, toml::ROOT, "theme");
    assert(doc.values[theme].kind == toml::Kind.Table && doc.values[theme].line == 2);
    let signal = toml::get(doc, theme, "signal");
    let stops = toml::get(doc, signal, "stops");
    assert(doc.values[stops].kind == toml::Kind.Array && doc.values[stops].count == 2);
    assert(toml::string_of(doc, doc.values[doc.values[stops].first].next) == "#ff0000");
    let layouts = toml::get(doc, toml::ROOT, "layout");
    assert(doc.values[layouts].of_tables && doc.values[layouts].count == 2);
    let second = doc.values[doc.values[layouts].first].next;
    assert(toml::string_of(doc, toml::get(doc, second, "id")) == "b");
    let root = toml::get(doc, second, "root");
    let row = toml::get(doc, root, "row");
    assert(doc.values[row].count == 2);
    let log = doc.values[doc.values[row].first].next;
    assert(doc.values[toml::get(doc, log, "cells")].integer == 30);
    assert(doc.values[log].line == 11);
    let panel_log = toml::get(doc, toml::get(doc, toml::ROOT, "panel"), "log");
    assert(doc.values[toml::get(doc, panel_log, "all")].boolean);
    let a = toml::get(doc, panel_log, "a");
    assert(doc.values[toml::get(doc, toml::get(doc, a, "b"), "c")].integer == 3);
    // Implicit parent tables may be defined afterwards; `[a.b]` within an array of tables goes into its last table.
    var later = toml::Document { .. };
    read(later, "[x.y]\nv = 1\n[x]\nw = 2\n[[t]]\n[t.sub]\nk = 1\n[[t]]\n[t.sub]\nk = 2\n");
    let t = toml::get(later, toml::ROOT, "t");
    let last = later.values[t].last;
    assert(later.values[toml::get(later, toml::get(later, last, "sub"), "k")].integer == 2);
    // CRLF line ends.
    var crlf = toml::Document { .. };
    read(crlf, "a = 1\r\nb = 2\r\n");
    assert(crlf.values[toml::get(crlf, toml::ROOT, "b")].line == 2);
}

fn errors() {
    refused("a = 1\nb = \"\"\"multi\"\"\"\n", 2, "multi-line strings are not supported");
    refused("\n\nwhen = 1979-05-27\n", 3, "dates and times are not supported");
    refused("at = 07:32:00\n", 1, "dates and times are not supported");
    refused("hex = 0xff\n", 1, "only decimal numbers");
    refused("a = 1\na = 2\n", 2, "is already defined");
    refused("[t]\n[t]\n", 2, "this table is already defined");
    refused("a = 1\n[a]\n", 2, "not a table");
    refused("x = hello\n", 1, "is not a value");
    refused("x = \"open\n", 1, "a string must end on its line");
    refused("x = 1 2\n", 1, "expected the end of the line");
    refused("x =\n", 1, "expected a value");
    refused("= 1\n", 1, "expected a key");
    refused("[t\n", 1, "expected ']'");
    refused("x = [1,\n2,\n3\n", 4, "expected ',' or ']'");
    refused("x = { a = 1\n", 1, "expected ',' or '}'");
    refused("x = { a = 1 }\nx.b = 2\n", 2, "not a table");
    refused("x = 1__0\n", 1, "underscore");
    refused("x = 01\n", 1, "must not start with a zero");
    refused("x = 1.\n", 1, "decimal point");
    refused("x = \"\\q\"\n", 1, "unknown escape");
    refused("x = 99999999999999999999\n", 1, "too large");
    var deep: u8[>..] = [];
    deep.append("x = ");
    for i in 100 { deep.push('['); }
    refused(deep[..], 1, "nested too deeply");
}

fn writing() {
    var out: u8[>..] = [];
    toml::write_string(out, "a \"b\"\\\n\x01");
    out.append(" ");
    toml::write_key(out, "bare_key-1");
    out.append(" ");
    toml::write_key(out, "needs quotes");
    assert(out[..] == "\"a \\\"b\\\"\\\\\\n\\u0001\" bare_key-1 \"needs quotes\"");
    // What is written reads back.
    var text: u8[>..] = [];
    text.append("v = ");
    toml::write_string(text, "tab\there \"q\" é");
    text.push('\n');
    var doc = toml::Document { .. };
    read(doc, text[..]);
    assert(toml::string_of(doc, toml::get(doc, toml::ROOT, "v")) == "tab\there \"q\" é");
}

fn main() {
    scalars();
    tables();
    errors();
    writing();
    print("toml: ok\n");
}
