namespace orpheo;

import loon;
import std;

// One tile per file of the workspace, in rows: the name, the engine's state, the patterns it plays, and a small
// spectrum of what it sounds like now. Enter opens the selected tile.

let TILE_WIDTH = 28;
let TILE_HEIGHT = 6;

fn detail_tile(model: const Model&, frame: loon::Frame&, box: loon::Rect, file: i64, selected: bool) {
    let theme = model.theme;
    let name = model.files[file].name;
    let session = session_index(model, name[..]);
    let border = if selected { style_accent(theme) } else { style_border(theme) };
    let inner = loon::draw_block(frame, box,
        loon::Block { style: style_text(theme), border: loon::Border { style: border, kind: loon::BorderKind.Rounded, .. }, .. },
        [loon::Title { text: name[..], style: if selected { style_accent(theme) } else { style_text(theme) }, .. }]);
    if session < 0 {
        put(frame, inner, 0, "not open", style_dim(theme));
        return;
    }
    let s = model.sessions[session];
    var state: u8[>..] = [];
    format(state, status_name(s.status));
    if s.status == EngineStatus.Running { state.append(if s.frame.running { " · playing" } else { " · silent" }); }
    if s.dirty { state.append(" · modified"); }
    put(frame, inner, 0, state[..], if s.frame.running { style_accent(theme) } else { style_dim(theme) });
    var names: u8[>..] = [];
    for p in s.patterns {
        if names.len > 0 { names.push(' '); }
        names.append(p.display[..]);
        if p.span.muted { names.append("(m)"); }
    }
    if s.patterns.len == 0 { names.append("no patterns"); }
    put(frame, inner, 1, names[..], style_dim(theme));
    if inner.height >= 3 && s.status == EngineStatus.Running && s.frames > 0 {
        var values: f64[MAX_BANDS] = [0.0; MAX_BANDS];
        let n = to_f64(s.frame.bands[..], s.frame.band_count, values[..]);
        let spark = loon::Rect { inner.x, inner.y + 2, inner.width, inner.height - 2 };
        if s.frame.running {
            charts::bars(frame, spark, values[..n], [], charts::Bars { scale: scale(theme), gap: 0, ground: style_text(theme), .. });
        }
    }
}

fn panel_file_tiles(model: const Model&, frame: loon::Frame&, body: loon::Rect, ctx: PanelContext) {
    let theme = model.theme;
    if model.files.len == 0 {
        put(frame, body, 0, "No pattern files here yet. Press Ctrl+N to create one.", style_dim(theme));
        return;
    }
    let columns = max(1, body.width / TILE_WIDTH);
    let width = body.width / columns;
    let rows_fit = max(1, body.height / TILE_HEIGHT);
    let height = if body.height / TILE_HEIGHT >= 1 { TILE_HEIGHT } else { body.height };
    // Scroll by rows so the selected tile shows.
    let selected_row = model.selected / columns;
    let first_row = max(0, selected_row - rows_fit + 1);
    for file in model.files.len {
        let row = file / columns - first_row;
        if row < 0 || row >= rows_fit { continue; }
        let column = file % columns;
        let box = loon::Rect { body.x + (column * width) as i32, body.y + (row * height) as i32, width, height };
        detail_tile(model, frame, box, file, file == model.selected && model.level == Level.Workspace);
    }
}
