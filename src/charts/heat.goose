namespace charts;

import loon;
import math;
import std;

// The largest heat map a caller can keep: rows times columns.
let MAX_HEAT_CELLS = 4194304;

// A fixed-size ring of columns for a scrolling heat map (columns are time, rows are bands, row 0 at the bottom).
// The caller pushes one column at a time; once full, each push replaces the oldest column.
root struct HeatMap {
    rows:    i64      = 0,
    columns: i64      = 0,
    values:  f64[>..] = [],
    // Where the next column goes, and how many columns hold data.
    next:  i64 = 0,
    count: i64 = 0,
}

// Start an empty map of `rows` bands by `columns` time steps. Sizes below 1 or above MAX_HEAT_CELLS leave the map
// unchanged and return false.
fn heat_begin(map: HeatMap&, rows: i64, columns: i64) -> bool {
    if rows < 1 || columns < 1 || rows > MAX_HEAT_CELLS || columns > MAX_HEAT_CELLS / rows { return false; }
    map.rows = rows;
    map.columns = columns;
    map.values.clear();
    map.values.resize(rows * columns, 0.0);
    map.next = 0;
    map.count = 0;
    return true;
}

// Add the newest column: values in 0..1 from the lowest band up, resampled to the map's rows (several values per
// band keep the largest; fewer values spread). NaN counts as 0. An empty map ignores the push.
fn heat_push(map: HeatMap&, column: const f64[:]) {
    if map.rows == 0 || map.columns == 0 { return; }
    let start = map.next * map.rows;
    for row in map.rows {
        var value = 0.0;
        if column.len > 0 {
            let first, last = detail_bucket(column.len, map.rows, row);
            value = detail_bucket_max(column, first, last, 0.0, 1.0);
        }
        map.values[start + row] = value;
    }
    map.next = (map.next + 1) % map.columns;
    map.count = min(map.count + 1, map.columns);
}

// The value `age` columns before the newest (0 is the newest) in band `row`; 0 outside the data.
fn heat_value(map: const HeatMap&, age: i64, row: i64) -> f64 {
    if age < 0 || age >= map.count || row < 0 || row >= map.rows { return 0.0; }
    let column = (map.next - 1 - age + map.columns * 2) % map.columns;
    return map.values[column * map.rows + row];
}

struct Heat {
    scale: ColorScale = ColorScale { .. },
    low:   f64        = 0.0,
    high:  f64        = 1.0,
    // Values at or below the cutoff show the ground.
    cutoff: f64               = 0.0,
    mode:   loon::SurfaceMode = loon::SurfaceMode.HalfBlock,
    ground: loon::Style       = ground_style(),
}

// The newest column at the right edge, older ones to its left; columns that do not fit are not drawn. Bands are
// resampled to the area's pixel rows.
fn heat_map(frame: loon::Frame&, area: loon::Rect, map: const HeatMap&, options: Heat = Heat { .. }) {
    let box = detail_box(frame, area);
    loon::fill(frame, box, options.ground);
    if box.width == 0 || box.height == 0 || map.count == 0 { return; }
    var surface = loon::Surface { .. };
    let width, height = loon::surface_size_for(box, options.mode);
    if !loon::surface_begin(surface, width, height) { return; }
    let shown = min(map.count, width);
    for age in shown {
        let x = (width - 1 - age) as i32;
        for y in height {
            let first, last = detail_bucket(map.rows, height, height - 1 - y);
            var value = 0.0;
            for row in first..last { value = max(value, heat_value(map, age, row)); }
            if value <= options.cutoff { continue; }
            let color = scale_color(options.scale, options.low + (options.high - options.low) * value);
            loon::surface_set(surface, x, y, loon::pixel_of(color));
        }
    }
    loon::render_surface(frame, box, surface, options.mode);
}
