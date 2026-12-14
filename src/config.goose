namespace orpheo;

import std;

// The configuration file: the user's own layouts, the layout each level starts in, options per panel, rules that add
// or take away panels by a pattern's traits, and the theme's colours. It is TOML (src/toml), read in two layers: the
// user's file, then an optional `orpheo.toml` in the workspace, whose settings override the user's. Anything the
// files leave out keeps its built-in value, so an empty file and no file at all mean the same.
//
// Reading never fails: an unknown key or a bad value is noted with its file and line and skipped, and a file that is
// not valid TOML is noted and ignored as a whole, so the built-in presets stay. `config_print` writes the built-in
// configuration as a commented file, which reads back to exactly the built-in configuration.

let MAX_USER_LAYOUTS = 16;
let MAX_RULES = 16;
let MAX_PANEL_SETTINGS = 32;
let CONFIG_FILE = "config.toml";
let WORKSPACE_CONFIG_FILE = "orpheo.toml";

// Where the user's configuration file is: the first place whose environment variable names an absolute directory,
// and, when `needs` is given, where that folder already exists under it. Plain data, so no operating system is named;
// the application looks the variables up (app/config_file.goose). `--config PATH` replaces all of these.
struct ConfigPlace {
    root:  const u8[:] = "",
    needs: const u8[:] = "",
    path:  const u8[:] = "",
}

let detail_CONFIG_PLACES = [
    ConfigPlace { "XDG_CONFIG_HOME", "", "/orpheo/config.toml" },
    ConfigPlace { "APPDATA", "", "\\orpheo\\config.toml" },
    ConfigPlace { "HOME", "/Library/Application Support", "/Library/Application Support/orpheo/config.toml" },
    ConfigPlace { "HOME", "", "/.config/orpheo/config.toml" },
];

fn config_places() -> const ConfigPlace[:] { return detail_CONFIG_PLACES[..]; }

// A panel's settings: hidden everywhere, and the option its leaves get when a layout gives them none.
struct PanelSettings {
    kind:   PanelKind = PanelKind.Editor,
    hidden: bool      = false,
    option: u8[..16]  = [],
}

// What a rule looks at: always true, or one trait of the focused pattern.
enum RuleWhen { Always, Events, Pitched, Named, Varying }

// At the Pattern level, when the focused pattern has trait `when`, the panels in `show` are added (where the engine
// can supply them) and those in `hide` taken away. Rules apply in order, before a pattern's own pins and hides.
struct TraitRule {
    when: RuleWhen = RuleWhen.Always,
    show: u64      = 0,
    hide: u64      = 0,
}

// A file extension the workspace lists, with its dot (`.strudel`).
struct Extension { text: u8[..16] = [] }

let MAX_EXTENSIONS = 16;

// The extensions the workspace lists by default: what Strudel users save their patterns as. `.strudel` is the
// language's own; `.str` is the short form some editor plugins use; `.js` is how many keep Strudel code to get
// JavaScript highlighting. Left out: `.mjs` (JavaScript modules: code, not patterns) and `.tidal` (Tidal Cycles,
// which no engine of Orpheo's plays).
let DEFAULT_EXTENSIONS = [".strudel", ".str", ".js"];

// The text a new orpheo.toml starts from when it is edited in Orpheo.
let WORKSPACE_CONFIG_START = "# This workspace's settings for Orpheo. They are read after your config.toml and change only what\n# they set. orpheo --print-config writes every setting, with its default.\n\n[workspace]\n# extensions = [\".strudel\", \".str\", \".js\"]\n";

struct Config {
    // The key bindings, when the configuration has a [keys] table (`keys_set`); the built-in ones otherwise. `rebound`
    // has the bit of each action (by its index in `ACTIONS`) the configuration bound.
    keys:     Binding[..MAX_BINDINGS] = [],
    keys_set: bool                    = false,
    rebound:  u64                     = 0,
    // The extensions the workspace lists (`[workspace] extensions`); empty for `DEFAULT_EXTENSIONS`. With
    // `workspace_all`, every visible file is listed.
    extensions:    Extension[..MAX_EXTENSIONS] = [],
    workspace_all: bool                        = false,
    // The user's layouts, in file order. One with the id and level of a preset replaces it.
    layouts: Layout[..MAX_USER_LAYOUTS] = [],
    // The id of the layout each level starts in; empty for the level's first.
    start_workspace: u8[..24]                            = [],
    start_file:      u8[..24]                            = [],
    start_pattern:   u8[..24]                            = [],
    panels:          PanelSettings[..MAX_PANEL_SETTINGS] = [],
    rules:           TraitRule[..MAX_RULES]              = [],
    // The colours; the profile is the terminal's, set when the theme is applied (`config_theme`).
    theme: Theme = Theme { .. },
    // [look] borders: every panel in a rounded box, as before the borderless look.
    borders: bool = false,
    // [mouse] enabled: Orpheo takes the mouse (click, drag, wheel); false leaves it to the terminal's own selection.
    mouse: bool = true,
}

// True when the workspace lists a file of this name: by its extension, compared without case.
fn config_lists(config: const Config&, name: const u8[:]) -> bool {
    if config.workspace_all { return true; }
    if config.extensions.len == 0 {
        for e in DEFAULT_EXTENSIONS { if detail_ends_folded(name, e) { return true; } }
        return false;
    }
    for e in config.extensions { if detail_ends_folded(name, e.text[..]) { return true; } }
    return false;
}

// The extension a new file without one gets.
fn config_default_extension(config: const Config&) -> const u8[:] {
    return if config.extensions.len > 0 { config.extensions[0].text[..] } else { DEFAULT_EXTENSIONS[0] };
}

fn detail_ends_folded(name: const u8[:], ending: const u8[:]) -> bool {
    if ending.len == 0 || name.len <= ending.len { return false; }
    let tail = name[name.len - ending.len..];
    for i in ending.len {
        let a = tail[i];
        let b = ending[i];
        let la = if a >= 'A' && a <= 'Z' { a + 32 } else { a };
        let lb = if b >= 'A' && b <= 'Z' { b + 32 } else { b };
        if la != lb { return false; }
    }
    return true;
}

fn config_bindings(config: const Config&) -> const Binding[:] {
    return if config.keys_set { config.keys[..] } else { BINDINGS[..] };
}

fn config_set_start(config: Config&, level: Level, id: const u8[:]) {
    var out: u8[..24] = [];
    out.append(id[..min(id.len, 24)]);
    match level { Workspace => { config.start_workspace = out; }, File => { config.start_file = out; },
                  Pattern => { config.start_pattern = out; } }
}

fn config_start(config: const Config&, level: Level) -> const u8[:] {
    return match level { Workspace => config.start_workspace[..], File => config.start_file[..],
                         Pattern => config.start_pattern[..] };
}

fn config_panel(config: const Config&, kind: PanelKind) -> PanelSettings {
    for p in config.panels { if p.kind == kind { return p; } }
    return PanelSettings { kind: kind, .. };
}

fn detail_panel_slot(config: Config&, kind: PanelKind) -> i64 {
    for i in config.panels.len { if config.panels[i].kind == kind { return i; } }
    config.panels.push(PanelSettings { kind: kind, .. });
    return config.panels.len - 1;
}

// The layouts of a level, in the order F3 cycles them: the presets (each replaced by a user layout with its id),
// then the user's other layouts of that level.
fn config_layout_count(config: const Config&, level: Level) -> i64 {
    var count = level_layout_count(level);
    for l in config.layouts { if l.level == level && detail_preset_index(level, l.id[..]) < 0 { count += 1; } }
    return count;
}

fn config_layout(config: const Config&, level: Level, index: i64) -> Layout {
    let presets = level_layout_count(level);
    let i = clamp(index, 0, config_layout_count(config, level) - 1);
    if i < presets {
        let preset = level_layout(level, i);
        for l in config.layouts { if l.level == level && l.id[..] == preset.id[..] { return l; } }
        return preset;
    }
    var k = presets;
    for l in config.layouts {
        if l.level != level || detail_preset_index(level, l.id[..]) >= 0 { continue; }
        if k == i { return l; }
        k += 1;
    }
    return level_layout(level, 0);
}

// True when the user's configuration replaces the built-in layout with this id.
fn config_overrides(config: const Config&, id: const u8[:]) -> bool {
    for l in config.layouts { if l.id[..] == id { return true; } }
    return false;
}

// The index of the layout of `level` with `id`, or -1.
fn config_layout_index(config: const Config&, level: Level, id: const u8[:]) -> i64 {
    for i in config_layout_count(config, level) { if config_layout(config, level, i).id[..] == id { return i; } }
    return -1;
}

fn detail_preset_index(level: Level, id: const u8[:]) -> i64 {
    for i in level_layout_count(level) { if level_layout(level, i).id[..] == id { return i; } }
    return -1;
}

// The theme for the terminal's colour profile: the configured colours, with the 16-colour adjustments of `theme_for`.
fn config_theme(config: const Config&, profile: loon::ColorProfile) -> Theme {
    var theme = config.theme;
    theme.profile = profile;
    let fallback = theme_for(profile);
    // The signal scale is not configurable: it follows the profile (exact palette stops, stepped, in 256 colours).
    theme.signal = fallback.signal;
    theme.stepped = fallback.stepped;
    theme.ramp = fallback.ramp;
    if profile == loon::ColorProfile.Ansi16 {
        if !shows_on_ground(theme, theme.border) { theme.border = fallback.border; }
        if !shows_on_ground(theme, theme.unlit) { theme.unlit = fallback.unlit; }
    }
    return theme;
}

// The theme's colour keys, as the file names them, and where each lives in a `Theme`.
let detail_THEME_KEYS = [
    "ground", "border", "text", "dim", "accent", "highlight", "keyword", "string", "sounding-bg", "sounding-fg",
    "number", "method", "selection", "flash", "unlit",
];

fn detail_theme_get(theme: const Theme&, index: i64) -> u32 {
    return match index {
        0 => theme.ground, 1 => theme.border, 2 => theme.text, 3 => theme.dim, 4 => theme.accent,
        5 => theme.highlight, 6 => theme.keyword, 7 => theme.string, 8 => theme.sounding_bg, 9 => theme.sounding_fg,
        10 => theme.number, 11 => theme.method, 12 => theme.selection, 13 => theme.flash, _ => theme.unlit,
    };
}

fn detail_theme_set(theme: Theme&, index: i64, value: u32) {
    match index {
        0 => { theme.ground = value; }, 1 => { theme.border = value; }, 2 => { theme.text = value; },
        3 => { theme.dim = value; }, 4 => { theme.accent = value; }, 5 => { theme.highlight = value; },
        6 => { theme.keyword = value; }, 7 => { theme.string = value; }, 8 => { theme.sounding_bg = value; },
        9 => { theme.sounding_fg = value; }, 10 => { theme.number = value; }, 11 => { theme.method = value; },
        12 => { theme.selection = value; }, 13 => { theme.flash = value; }, _ => { theme.unlit = value; },
    }
}

let detail_RULE_NAMES = ["always", "events", "pitched", "named", "varying"];

// Reads one file's text over `config`. Notes for the user (unknown keys, bad values, a file that is not TOML) are
// appended to `notes`, one line each, as `file:line: message`. False when the text is not valid TOML; `config` is then
// untouched.
fn config_read(config: Config&, input: const u8[:], file: const u8[:], notes: u8[>..]&) -> bool {
    var doc = toml::Document { .. };
    if !toml::parse(doc, input) {
        format(notes, file, ":", doc.error_line, ": ", doc.error[..], "; the file is ignored\n");
        return false;
    }
    fn note(at: i64, message: const u8[:]) { detail_note(notes, file, doc, at, message); }
    fn unknown(at: i64, what: const u8[:]) {
        var message: u8[>..] = [];
        format(message, "unknown ", what, " '", toml::key_of(doc, at), "' is ignored");
        note(at, message[..]);
    }
    fn expect(at: i64, kind: toml::Kind, what: const u8[:]) -> bool {
        if doc.values[at].kind == kind { return true; }
        var message: u8[>..] = [];
        format(message, what, " must be ", toml::kind_name(kind), ", not ", toml::kind_name(doc.values[at].kind),
               "; it is ignored");
        note(at, message[..]);
        return false;
    }
    var top = doc.values[toml::ROOT].first;
    while top >= 0 {
        let key = toml::key_of(doc, top);
        if key == "start" {
            if expect(top, toml::Kind.Table, "start") { detail_read_start(config, doc, top, notes, file); }
        } else if key == "layout" {
            if expect(top, toml::Kind.Array, "layout") {
                var l = doc.values[top].first;
                while l >= 0 {
                    if expect(l, toml::Kind.Table, "a layout") { detail_read_layout(config, doc, l, notes, file); }
                    l = doc.values[l].next;
                }
            }
        } else if key == "panel" {
            if expect(top, toml::Kind.Table, "panel") {
                var p = doc.values[top].first;
                while p >= 0 {
                    let kind, known = panel_from_id(toml::key_of(doc, p));
                    if !known { unknown(p, "panel"); }
                    else if expect(p, toml::Kind.Table, "a panel's settings") { detail_read_panel(config, doc, p, kind, notes, file); }
                    p = doc.values[p].next;
                }
            }
        } else if key == "rule" {
            if expect(top, toml::Kind.Array, "rule") {
                var r = doc.values[top].first;
                while r >= 0 {
                    if expect(r, toml::Kind.Table, "a rule") { detail_read_rule(config, doc, r, notes, file); }
                    r = doc.values[r].next;
                }
            }
        } else if key == "theme" {
            if expect(top, toml::Kind.Table, "theme") { detail_read_theme(config, doc, top, notes, file); }
        } else if key == "workspace" {
            if expect(top, toml::Kind.Table, "workspace") { detail_read_workspace(config, doc, top, notes, file); }
        } else if key == "keys" {
            if expect(top, toml::Kind.Table, "keys") { detail_read_keys(config, doc, top, notes, file); }
        } else if key == "look" {
            if expect(top, toml::Kind.Table, "look") {
                var c = doc.values[top].first;
                while c >= 0 {
                    if toml::key_of(doc, c) == "borders" {
                        if doc.values[c].kind == toml::Kind.Boolean { config.borders = doc.values[c].boolean; }
                        else { note(c, "borders is true or false; it is ignored"); }
                    } else {
                        unknown(c, "look setting");
                    }
                    c = doc.values[c].next;
                }
            }
        } else if key == "mouse" {
            if expect(top, toml::Kind.Table, "mouse") {
                var c = doc.values[top].first;
                while c >= 0 {
                    if toml::key_of(doc, c) == "enabled" {
                        if doc.values[c].kind == toml::Kind.Boolean { config.mouse = doc.values[c].boolean; }
                        else { note(c, "enabled is true or false; it is ignored"); }
                    } else {
                        unknown(c, "mouse setting");
                    }
                    c = doc.values[c].next;
                }
            }
        } else {
            unknown(top, "setting");
        }
        top = doc.values[top].next;
    }
    return true;
}

fn detail_note(notes: u8[>..]&, file: const u8[:], doc: const toml::Document&, at: i64, message: const u8[:]) {
    format(notes, file, ":", doc.values[at].line, ": ", message, "\n");
}

fn detail_level_named(name: const u8[:]) -> Level, bool {
    if name == "workspace" { return Level.Workspace, true; }
    if name == "file" { return Level.File, true; }
    if name == "pattern" { return Level.Pattern, true; }
    return Level.File, false;
}

// [keys]: action = "Key" or ["Key", ...], replacing the action's keys; [] leaves it with none.
fn detail_read_keys(config: Config&, doc: const toml::Document&, table: i64, notes: u8[>..]&, file: const u8[:]) {
    if !config.keys_set {
        default_bindings(config.keys);
        config.keys_set = true;
    }
    var c = doc.values[table].first;
    while c >= 0 {
        let name = toml::key_of(doc, c);
        var action = -1;
        for i in ACTIONS.len { if ACTIONS[i].name == name { action = i; } }
        if action < 0 {
            var message: u8[>..] = [];
            format(message, "unknown action '", name, "' is ignored (orpheo --print-config lists them)");
            detail_note(notes, file, doc, c, message[..]);
            c = doc.values[c].next;
            continue;
        }
        var keys: Binding[..16] = [];
        var ok = true;
        fn take(at: i64) {
            if doc.values[at].kind != toml::Kind.String {
                detail_note(notes, file, doc, at, "a key is a string such as \"Ctrl+S\"");
                ok = false;
                return;
            }
            var b = Binding { command: Command.None, code: loon_terminal::KeyCode.Character, line: doc.values[at].line };
            let problem = parse_key(toml::string_of(doc, at), b);
            if problem.len > 0 {
                var message: u8[>..] = [];
                format(message, "'", toml::string_of(doc, at), "': ", problem);
                detail_note(notes, file, doc, at, message[..]);
                ok = false;
                return;
            }
            if keys.len < 16 { keys.push(b); }
        }
        if doc.values[c].kind == toml::Kind.Array {
            var e = doc.values[c].first;
            while e >= 0 {
                take(e);
                e = doc.values[e].next;
            }
        } else {
            take(c);
        }
        if ok {
            bind_action(config.keys, ACTIONS[action], keys[..], doc.values[c].line, notes, file);
            config.rebound |= (1 as u64) << action as u64;
        } else {
            var message: u8[>..] = [];
            format(message, name, " keeps its keys");
            detail_note(notes, file, doc, c, message[..]);
        }
        c = doc.values[c].next;
    }
}

fn detail_read_workspace(config: Config&, doc: const toml::Document&, table: i64, notes: u8[>..]&, file: const u8[:]) {
    var c = doc.values[table].first;
    while c >= 0 {
        let key = toml::key_of(doc, c);
        if key == "all" {
            if doc.values[c].kind == toml::Kind.Boolean { config.workspace_all = doc.values[c].boolean; }
            else { detail_note(notes, file, doc, c, "all is true or false; it is ignored"); }
        } else if key == "extensions" {
            var list: Extension[..MAX_EXTENSIONS] = [];
            var ok = doc.values[c].kind == toml::Kind.Array && doc.values[c].count > 0;
            var e = if ok { doc.values[c].first } else { -1 };
            while e >= 0 {
                let text = toml::string_of(doc, e);
                if doc.values[e].kind != toml::Kind.String || text.len < 2 || text.len > 16 || text[0] != '.' {
                    detail_note(notes, file, doc, e, "an extension is a string such as \".strudel\", with its dot; it is left out");
                } else if list.len < MAX_EXTENSIONS {
                    var x = Extension { .. };
                    x.text.append(text);
                    list.push(x);
                }
                e = doc.values[e].next;
            }
            if !ok || list.len == 0 {
                detail_note(notes, file, doc, c, "extensions is a list of at least one extension, such as [\".strudel\", \".js\"]; the defaults stay");
            } else {
                config.extensions = list;
            }
        } else {
            var message: u8[>..] = [];
            format(message, "unknown workspace setting '", key, "' is ignored (it takes extensions and all)");
            detail_note(notes, file, doc, c, message[..]);
        }
        c = doc.values[c].next;
    }
}

fn detail_read_start(config: Config&, doc: const toml::Document&, table: i64, notes: u8[>..]&, file: const u8[:]) {
    var c = doc.values[table].first;
    while c >= 0 {
        let level, known = detail_level_named(toml::key_of(doc, c));
        if !known {
            detail_note(notes, file, doc, c, "start takes workspace, file and pattern; this key is ignored");
        } else if doc.values[c].kind != toml::Kind.String {
            detail_note(notes, file, doc, c, "a start layout is a layout's id, as a string; it is ignored");
        } else {
            let id = toml::string_of(doc, c);
            let slot = match level { Workspace => 0, File => 1, Pattern => 2 };
            var out: u8[..24] = [];
            out.append(id[..min(id.len, 24)]);
            if slot == 0 { config.start_workspace = out; } else if slot == 1 { config.start_file = out; }
            else { config.start_pattern = out; }
        }
        c = doc.values[c].next;
    }
}

fn detail_read_layout(config: Config&, doc: const toml::Document&, table: i64, notes: u8[>..]&, file: const u8[:]) {
    let id = toml::get(doc, table, "id");
    let level_at = toml::get(doc, table, "level");
    if id < 0 || doc.values[id].kind != toml::Kind.String || toml::string_of(doc, id).len == 0 {
        detail_note(notes, file, doc, table, "a layout needs an id (a string); this layout is ignored");
        return;
    }
    if level_at < 0 || doc.values[level_at].kind != toml::Kind.String {
        detail_note(notes, file, doc, table, "a layout needs a level: \"workspace\", \"file\" or \"pattern\"; this layout is ignored");
        return;
    }
    let level, known = detail_level_named(toml::string_of(doc, level_at));
    if !known {
        detail_note(notes, file, doc, level_at, "a layout's level is \"workspace\", \"file\" or \"pattern\"; this layout is ignored");
        return;
    }
    let id_text = toml::string_of(doc, id);
    if id_text.len > 24 { detail_note(notes, file, doc, id, "a layout's id has at most 24 bytes; this layout is ignored"); return; }
    let name_at = toml::get(doc, table, "name");
    var name = id_text;
    if name_at >= 0 {
        if doc.values[name_at].kind == toml::Kind.String && toml::string_of(doc, name_at).len > 0 {
            name = toml::string_of(doc, name_at);
        } else {
            detail_note(notes, file, doc, name_at, "a layout's name is a string; the id is used");
        }
    }
    var layout = new_layout(id_text, name[..min(name.len, 24)], level);
    var c = doc.values[table].first;
    while c >= 0 {
        let key = toml::key_of(doc, c);
        if key != "id" && key != "name" && key != "level" && key != "root" && key != "automatic" {
            var message: u8[>..] = [];
            format(message, "unknown layout key '", key, "' is ignored");
            detail_note(notes, file, doc, c, message[..]);
        }
        c = doc.values[c].next;
    }
    let automatic = toml::get(doc, table, "automatic");
    let root = toml::get(doc, table, "root");
    if automatic >= 0 && doc.values[automatic].kind == toml::Kind.Boolean && doc.values[automatic].boolean {
        if level != Level.Pattern {
            detail_note(notes, file, doc, automatic, "only a pattern layout can be automatic; this layout is ignored");
            return;
        }
        layout.automatic = true;
    } else {
        if root < 0 {
            detail_note(notes, file, doc, table, "a layout needs a root (a split or a panel); this layout is ignored");
            return;
        }
        if !detail_read_node(layout, doc, root, 0, notes, file) || !layout_valid(layout) {
            detail_note(notes, file, doc, root, "this layout has no panel left to show; it is ignored");
            return;
        }
    }
    // A later layout with the same id and level replaces an earlier one (the workspace file's replaces the user's).
    if !config_put_layout(config, layout) {
        detail_note(notes, file, doc, table, "too many layouts (16 at most); this one is ignored");
    }
}

// Adds a layout, or replaces the one with its id and level. False when there is no room.
fn config_put_layout(config: Config&, layout: const Layout&) -> bool {
    for i in config.layouts.len {
        if config.layouts[i].level == layout.level && config.layouts[i].id[..] == layout.id[..] {
            config.layouts[i] = layout;
            return true;
        }
    }
    if config.layouts.len >= MAX_USER_LAYOUTS { return false; }
    config.layouts.push(layout);
    return true;
}

// One node of a layout tree: a split (`row` or `column`, an array of nodes) or a leaf (`panel`), with an optional
// `weight` or `cells`. False when nothing of it is left (an unknown panel, an empty split).
recursive fn detail_read_node(layout: Layout&, doc: const toml::Document&, at: i64, depth: i32,
                              notes: u8[>..]&, file: const u8[:]) -> bool {
    if doc.values[at].kind != toml::Kind.Table {
        detail_note(notes, file, doc, at, "a layout node is a table: { panel = \"...\" } or { row = [...] } or { column = [...] }; it is ignored");
        return false;
    }
    var size = weight(1);
    let w = toml::get(doc, at, "weight");
    let c = toml::get(doc, at, "cells");
    if w >= 0 && c >= 0 { detail_note(notes, file, doc, at, "a node has a weight or cells, not both; the weight is used"); }
    if w >= 0 {
        if doc.values[w].kind == toml::Kind.Integer && doc.values[w].integer >= 1 && doc.values[w].integer <= 1000 {
            size = weight(doc.values[w].integer as i32);
        } else {
            detail_note(notes, file, doc, w, "a weight is a whole number from 1 to 1000; 1 is used");
        }
    } else if c >= 0 {
        if doc.values[c].kind == toml::Kind.Integer && doc.values[c].integer >= 1 && doc.values[c].integer <= 1000 {
            size = cells(doc.values[c].integer as i32);
        } else {
            detail_note(notes, file, doc, c, "cells is a whole number from 1 to 1000; a weight of 1 is used");
        }
    }
    let panel = toml::get(doc, at, "panel");
    let row = toml::get(doc, at, "row");
    let column = toml::get(doc, at, "column");
    let parts = (if panel >= 0 { 1 } else { 0 }) + (if row >= 0 { 1 } else { 0 }) + (if column >= 0 { 1 } else { 0 });
    if parts != 1 {
        detail_note(notes, file, doc, at, "a layout node has exactly one of panel, row and column; it is ignored");
        return false;
    }
    var k = doc.values[at].first;
    while k >= 0 {
        let key = toml::key_of(doc, k);
        if key != "weight" && key != "cells" && key != "panel" && key != "row" && key != "column" && key != "option" {
            var message: u8[>..] = [];
            format(message, "unknown layout node key '", key, "' is ignored");
            detail_note(notes, file, doc, k, message[..]);
        }
        k = doc.values[k].next;
    }
    if panel >= 0 {
        if doc.values[panel].kind != toml::Kind.String {
            detail_note(notes, file, doc, panel, "a panel is named by its id, as a string; it is ignored");
            return false;
        }
        let kind, known = panel_from_id(toml::string_of(doc, panel));
        if !known {
            var message: u8[>..] = [];
            format(message, "unknown panel '", toml::string_of(doc, panel), "' is left out");
            detail_note(notes, file, doc, panel, message[..]);
            return false;
        }
        if (panel_info(kind).levels & level_bit(layout.level)) == 0 {
            var message: u8[>..] = [];
            format(message, "the ", toml::string_of(doc, panel), " panel does not work at the ", level_name(layout.level),
                   " level; it is left out");
            detail_note(notes, file, doc, panel, message[..]);
            return false;
        }
        var option: u8[..16] = [];
        let o = toml::get(doc, at, "option");
        if o >= 0 {
            if doc.values[o].kind == toml::Kind.String && toml::string_of(doc, o).len <= OPTION_BYTES {
                option.append(toml::string_of(doc, o));
            } else {
                detail_note(notes, file, doc, o, "an option is a string of at most 16 bytes; it is ignored");
            }
        }
        if !add_leaf(layout, depth, kind, size, option[..]) {
            detail_note(notes, file, doc, at, "the layout has too many nodes (40 at most); this panel is left out");
            return false;
        }
        return true;
    }
    let children = if row >= 0 { row } else { column };
    if doc.values[children].kind != toml::Kind.Array {
        detail_note(notes, file, doc, children, "row and column are arrays of nodes; this split is ignored");
        return false;
    }
    let mark = layout.nodes.len;
    if !add_split(layout, depth, if row >= 0 { SplitAxis.Row } else { SplitAxis.Column }, size) {
        detail_note(notes, file, doc, at, "the layout has too many nodes (40 at most); this split is left out");
        return false;
    }
    var kept = 0;
    var child = doc.values[children].first;
    while child >= 0 {
        if detail_read_node(layout, doc, child, depth + 1, notes, file) { kept += 1; }
        child = doc.values[child].next;
    }
    if kept == 0 {
        layout.nodes.resize(mark);
        return false;
    }
    return true;
}

fn detail_read_panel(config: Config&, doc: const toml::Document&, table: i64, kind: PanelKind,
                     notes: u8[>..]&, file: const u8[:]) {
    let slot = detail_panel_slot(config, kind);
    var c = doc.values[table].first;
    while c >= 0 {
        let key = toml::key_of(doc, c);
        if key == "hidden" {
            if doc.values[c].kind != toml::Kind.Boolean {
                detail_note(notes, file, doc, c, "hidden is true or false; it is ignored");
            } else if kind == PanelKind.Editor && doc.values[c].boolean {
                detail_note(notes, file, doc, c, "the code panel cannot be hidden");
            } else {
                config.panels[slot].hidden = doc.values[c].boolean;
            }
        } else if key == "option" {
            if doc.values[c].kind == toml::Kind.String && toml::string_of(doc, c).len <= OPTION_BYTES {
                config.panels[slot].option.clear();
                config.panels[slot].option.append(toml::string_of(doc, c));
            } else {
                detail_note(notes, file, doc, c, "an option is a string of at most 16 bytes; it is ignored");
            }
        } else {
            var message: u8[>..] = [];
            format(message, "unknown panel setting '", key, "' is ignored (a panel takes hidden and option)");
            detail_note(notes, file, doc, c, message[..]);
        }
        c = doc.values[c].next;
    }
}

fn detail_read_rule(config: Config&, doc: const toml::Document&, table: i64, notes: u8[>..]&, file: const u8[:]) {
    var rule = TraitRule { .. };
    var ok = true;
    var c = doc.values[table].first;
    while c >= 0 {
        let key = toml::key_of(doc, c);
        if key == "when" {
            var found = false;
            if doc.values[c].kind == toml::Kind.String {
                for i in detail_RULE_NAMES.len {
                    if detail_RULE_NAMES[i] == toml::string_of(doc, c) {
                        rule.when = match i { 0 => RuleWhen.Always, 1 => RuleWhen.Events, 2 => RuleWhen.Pitched,
                                              3 => RuleWhen.Named, _ => RuleWhen.Varying };
                        found = true;
                    }
                }
            }
            if !found {
                detail_note(notes, file, doc, c, "when is \"always\", \"events\", \"pitched\", \"named\" or \"varying\"; this rule is ignored");
                ok = false;
            }
        } else if key == "show" || key == "hide" {
            var mask: u64 = 0;
            if doc.values[c].kind != toml::Kind.Array {
                detail_note(notes, file, doc, c, "show and hide are arrays of panel ids; this one is ignored");
            } else {
                var e = doc.values[c].first;
                while e >= 0 {
                    let kind, known = panel_from_id(toml::string_of(doc, e));
                    if !known || doc.values[e].kind != toml::Kind.String {
                        var message: u8[>..] = [];
                        format(message, "unknown panel '", toml::string_of(doc, e), "' is left out of the rule");
                        detail_note(notes, file, doc, e, message[..]);
                    } else if kind == PanelKind.Editor && key == "hide" {
                        detail_note(notes, file, doc, e, "the code panel cannot be hidden");
                    } else {
                        mask |= panel_bit(kind);
                    }
                    e = doc.values[e].next;
                }
            }
            if key == "show" { rule.show = mask; } else { rule.hide = mask; }
        } else {
            var message: u8[>..] = [];
            format(message, "unknown rule key '", key, "' is ignored (a rule takes when, show and hide)");
            detail_note(notes, file, doc, c, message[..]);
        }
        c = doc.values[c].next;
    }
    if !ok { return; }
    if config.rules.len >= MAX_RULES { detail_note(notes, file, doc, table, "too many rules (16 at most); this one is ignored"); return; }
    config.rules.push(rule);
}

// "#rrggbb" as a colour.
fn detail_hex(text: const u8[:]) -> u32, bool {
    if text.len != 7 || text[0] != '#' { return 0, false; }
    var value: u32 = 0;
    for i in 1..7 {
        let h = text[i];
        let digit = if ascii::is_digit(h) { (h - '0') as u32 } else if h >= 'a' && h <= 'f' { (h - 'a' + 10) as u32 }
                    else if h >= 'A' && h <= 'F' { (h - 'A' + 10) as u32 } else { 99 };
        if digit > 15 { return 0, false; }
        value = value * 16 + digit;
    }
    return value, true;
}

fn detail_read_theme(config: Config&, doc: const toml::Document&, table: i64, notes: u8[>..]&, file: const u8[:]) {
    var c = doc.values[table].first;
    while c >= 0 {
        let key = toml::key_of(doc, c);
        var slot = -1;
        for i in detail_THEME_KEYS.len { if detail_THEME_KEYS[i] == key { slot = i; } }
        if slot >= 0 {
            let value, ok = detail_hex(toml::string_of(doc, c));
            if doc.values[c].kind != toml::Kind.String || !ok {
                detail_note(notes, file, doc, c, "a colour is a string \"#rrggbb\"; it is ignored");
            } else {
                detail_theme_set(config.theme, slot, value);
            }
        } else if key == "signal" {
            detail_read_signal(config, doc, c, notes, file);
        } else {
            var message: u8[>..] = [];
            format(message, "unknown theme colour '", key, "' is ignored");
            detail_note(notes, file, doc, c, message[..]);
        }
        c = doc.values[c].next;
    }
}

// The signal scale: 2 to 7 colours, quietest first, spread evenly from 0 to 1.
fn detail_read_signal(config: Config&, doc: const toml::Document&, at: i64, notes: u8[>..]&, file: const u8[:]) {
    let count = doc.values[at].count;
    if doc.values[at].kind != toml::Kind.Array || count < 2 || count > 7 {
        detail_note(notes, file, doc, at, "signal is an array of 2 to 7 colours \"#rrggbb\", quietest first; it is ignored");
        return;
    }
    var colours: u32[..7] = [];
    var e = doc.values[at].first;
    while e >= 0 {
        let value, ok = detail_hex(toml::string_of(doc, e));
        if doc.values[e].kind != toml::Kind.String || !ok {
            detail_note(notes, file, doc, e, "a colour is a string \"#rrggbb\"; the signal scale is ignored");
            return;
        }
        colours.push(value);
        e = doc.values[e].next;
    }
    // Seven stops always; a shorter scale repeats its last colour at the top.
    for i in 7 {
        let k = min(i, colours.len - 1);
        let position = if k == colours.len - 1 { 1.0 } else { k as f64 / (colours.len - 1) };
        config.theme.signal[i] = loon::GradientStop { position, colours[k] };
    }
}

// The built-in configuration as a commented TOML file: what Orpheo uses with no file at all. Reading it back gives
// the built-in configuration.
fn config_print(out: u8[>..]&) {
    format(out,
        "# Orpheo configuration.\n",
        "#\n",
        "# Orpheo reads the first of these that applies, or the file named by `orpheo --config PATH`:\n",
        "#   $XDG_CONFIG_HOME/orpheo/config.toml\n",
        "#   %APPDATA%\\orpheo\\config.toml\n",
        "#   $HOME/Library/Application Support/orpheo/config.toml (when that folder exists)\n",
        "#   $HOME/.config/orpheo/config.toml\n",
        "# then `layouts.toml` next to it (written by the layout mode, F4: its layouts and start layouts replace this\n",
        "# file's), then `orpheo.toml` in the workspace folder, whose settings override both. Ctrl+R reads them all\n",
        "# again; Orpheo also reads them again when they change. F6 edits this file and the workspace's in Orpheo.\n",
        "# Anything left out keeps the value below, and a mistake is reported in the log with its file and line, never\n",
        "# stopping Orpheo.\n",
        "#\n",
        "# This file is the built-in configuration, written by `orpheo --print-config`.\n\n");
    format(out,
        "# The layout each level starts in, by id. F3 cycles a level's layouts.\n",
        "[start]\n");
    for level in [Level.Workspace, Level.File, Level.Pattern] {
        format(out, level_name(level), " = ");
        toml::write_string(out, level_layout(level, 0).id[..]);
        out.push('\n');
    }
    format(out,
        "\n# Layouts. A layout is a tree: a split is { row = [ ... ] } (side by side) or { column = [ ... ] } (stacked),\n",
        "# a leaf is { panel = \"id\" } with an optional option = \"...\". Each node takes a share of its split: weight = N\n",
        "# shares what fixed nodes leave, in proportion; cells = N is a fixed number of columns (in a row) or rows (in a\n",
        "# column). A layout with the id of a built-in one replaces it; others are added after the built-in ones.\n",
        "# A pattern layout may be automatic = true: built from the panels that apply to the focused pattern.\n",
        "# Panels:");
    var width = 9;
    for p in PANELS {
        if width + p.id.len + 1 > 112 { out.append("\n#  "); width = 3; }
        format(out, " ", p.id);
        width += p.id.len + 1;
    }
    out.append("\n\n");
    for level in [Level.Workspace, Level.File, Level.Pattern] {
        for i in level_layout_count(level) {
            let preset = level_layout(level, i);
            layout_format(out, preset);
            out.push('\n');
        }
    }
    format(out,
        "# Panel settings: hidden = true leaves a panel out everywhere; option is what its leaves get when a layout\n",
        "# gives them none (the log's \"all\" shows every file; a parameter curve's names its parameter, such as \"lpf\").\n",
        "# [panel.spectrogram]\n",
        "# hidden = true\n",
        "# [panel.log]\n",
        "# option = \"all\"\n\n",
        "# Rules for the automatic pattern layout: when the focused pattern has a trait (events, pitched, named,\n",
        "# varying, or always), show and hide panels. A pattern's own pins and hides (P and H) still win.\n",
        "# [[rule]]\n",
        "# when = \"pitched\"\n",
        "# show = [\"spectrogram\"]\n",
        "# hide = [\"events-table\"]\n\n",
        "# The files the workspace lists, by extension (compared without case). A new file named without one gets the\n",
        "# first. all = true lists every visible file. Hidden files, folders and orpheo.toml are never listed.\n",
        "[workspace]\n",
        "extensions = [\".strudel\", \".str\", \".js\"]\n",
        "all = false\n\n");
    format(out,
        "# Keys, by action: a key or a list of keys, such as \"Ctrl+S\", \"Alt+Enter\", \"Shift+Tab\", \"F5\", \"Ctrl+.\" or\n",
        "# \"m\". An action listed here loses its other keys; [] leaves it with none. Keys of actions that work while\n",
        "# typing need Ctrl, Alt or a function key; a plain key of an action outside the editor works only outside it.\n",
        "# Alt+1 to Alt+9 (mute that pattern) and the editor's own keys (Ctrl+Z, Ctrl+C, arrows, ...) are fixed.\n",
        "[keys]\n");
    for action in ACTIONS {
        format(out, action.name, " = [");
        var first = true;
        for b in BINDINGS {
            if b.command != action.command { continue; }
            if !first { out.append(", "); }
            var name: u8[>..] = [];
            key_name(b, name);
            toml::write_string(out, name[..]);
            first = false;
        }
        format(out, "]");
        out.append("    # ");
        out.append(action.about);
        out.push('\n');
    }
    format(out, "\n# The look: borders = true draws every panel in a box; by default a panel is a label and space.\n",
           "[look]\nborders = false\n");
    format(out, "\n# The mouse: enabled = true lets you click, drag and scroll everything (Shift with the mouse still selects\n",
           "# text the terminal's way); false leaves the mouse to the terminal.\n[mouse]\nenabled = true\n");
    format(out, "\n# Colours, as \"#rrggbb\". Terminals with fewer colours get the nearest they have.\n", "[theme]\n");
    var theme = Theme { .. };
    for i in detail_THEME_KEYS.len {
        format(out, detail_THEME_KEYS[i], " = ");
        detail_write_hex(out, detail_theme_get(theme, i));
        out.push('\n');
    }
    out.append("# The signal scale, quietest first: 2 to 7 colours, spread evenly.\nsignal = [");
    for i in 7 {
        if i > 0 { out.append(", "); }
        detail_write_hex(out, theme.signal[i].color);
    }
    out.append("]\n");
}

fn detail_write_hex(out: u8[>..]&, value: u32) {
    let digits = "0123456789abcdef";
    out.append("\"#");
    for k in 6 { out.push(digits[((value >> (20 - 4 * k as u32)) & 15) as i64]); }
    out.push('"');
}
