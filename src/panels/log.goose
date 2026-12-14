namespace orpheo;

import loon;
import std;

// The log, wrapping long lines: the current file's lines at the File and Pattern levels; every file's at the Workspace level or with the
// leaf option "all", each line then prefixed with its file. Newest at the bottom; arrow keys scroll it when focused.

fn detail_log_style(theme: const Theme&, level: LogLevel) -> loon::Style {
    return match level {
        Info => style_text(theme),
        Warning => style_accent(theme),
        Error => style_keyword(theme),
        Debug => style_dim(theme),
    };
}

// The byte where the first row of `text` wrapped to `width` columns ends: after a space where one is near the end of
// the row, else on a character boundary (at least one character).
fn detail_wrap_at(text: const u8[:], width: i64) -> i64 {
    var used = 0;
    var at = 0;
    while at < text.len {
        var next = at + 1;
        while next < text.len && (text[next] & 0xc0) == 0x80 { next += 1; }
        let w = loon::text_width(text[at..next]);
        if used + w > width && at > 0 {
            // Break after the last space on the row, unless that leaves the row less than half full.
            var space = at - 1;
            while space > 0 && text[space] != ' ' { space -= 1; }
            return if space > 0 && loon::text_width(text[..space + 1]) * 2 >= width { space + 1 } else { at };
        }
        used += w;
        at = next;
    }
    return at;
}

// How many rows `text` takes wrapped to `width` columns.
fn detail_wrap_rows(text: const u8[:], width: i64) -> i64 {
    if width <= 0 { return 1; }
    var rows = 1;
    var rest = text;
    while true {
        let at = detail_wrap_at(rest, width);
        if at >= rest.len { break; }
        rest = rest[at..];
        rows += 1;
    }
    return rows;
}

fn panel_log(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    let every = ctx.option[..] == "all" || model.level == Level.Workspace;
    let only = model.current;
    var shown = 0;
    // Scrolled back, the top row says so; the scroll stops where the oldest line reaches the top.
    let top_row = if model.log_scroll > 0 { 1 } else { 0 };
    var count = 0;
    for entry in model.log { if every || entry.session < 0 || entry.session == only { count += 1; } }
    var skip = min(model.log_scroll, max(0, count - (body.height - top_row)));
    var row = body.height as i64;
    var i = model.log.len - 1;
    // Newest at the bottom; long lines wrap.
    while i >= 0 && row > top_row {
        let entry = model.log[i];
        i -= 1;
        // A file's view shows its own lines and Orpheo's.
        if !every && entry.session >= 0 && entry.session != only { continue; }
        if skip > 0 { skip -= 1; continue; }
        var line: u8[>..] = [];
        if every && entry.session >= 0 && entry.session < model.sessions.len {
            format(line, model.sessions[entry.session].name[..], " ");
        }
        let prefix = line.len;
        line.append(log_line(model, entry));
        let rows = detail_wrap_rows(line[..], body.width);
        var top = row - rows;
        // A newest line taller than the panel shows its start.
        if top < top_row && shown == 0 { top = top_row; }
        var rest = line[..];
        var offset = 0;
        for k in rows {
            let at = detail_wrap_at(rest, body.width);
            let y = top + k;
            if y >= top_row {
                // The file name prefix is dim; the rest takes the line's level colour.
                if offset < prefix {
                    let cut = min(at, prefix - offset);
                    put(frame, body, y, rest[..cut], style_dim(theme));
                    put(frame, body, y, rest[cut..at], detail_log_style(theme, entry.level), loon::text_width(rest[..cut]));
                } else {
                    put(frame, body, y, rest[..at], detail_log_style(theme, entry.level));
                }
            }
            offset += at;
            rest = rest[at..];
        }
        row = top;
        shown += 1;
    }
    if shown == 0 { put(frame, body, 0, "Nothing logged yet.", style_dim(theme)); }
    if model.log_scroll > 0 {
        var more: u8[>..] = [];
        format(more, "↓ ", model.log_scroll, " newer below");
        put(frame, body, 0, more[..], style_accent(theme), max(0, body.width - loon::text_width(more[..])));
    }
}
