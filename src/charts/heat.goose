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

// Where a heat map's columns are, as a plain value: the storage (`rows * columns` values, column by column, lowest band
// first) is the caller's own, such as a fixed array in a record, so a heat map can live anywhere, including in an
// element of an array of records. Values may be f32 or f64.
struct HeatRing {
    rows:    i64 = 0,
    columns: i64 = 0,
    // Where the next column goes, and how many columns hold data.
    next:  i64 = 0,
    count: i64 = 0,
}

// Start an empty ring of `rows` bands by `columns` time steps. False, leaving the ring unchanged, for sizes below 1
// or above MAX_HEAT_CELLS.
fn heat_ring_begin(ring: HeatRing&, rows: i64, columns: i64) -> bool {
    if rows < 1 || columns < 1 || rows > MAX_HEAT_CELLS || columns > MAX_HEAT_CELLS / rows { return false; }
    ring = HeatRing { rows, columns, 0, 0 };
    return true;
}

fn detail_store(slot: f64&, value: f64) { slot = value; }
fn detail_store(slot: f32&, value: f64) { slot = value as f32; }

// Add the newest column: values in 0..1 from the lowest band up, resampled to the ring's rows (several values per
// band keep the largest; fewer values spread). NaN counts as 0. Does nothing to an empty ring, or when `storage`
// is shorter than the ring needs.
fn heat_ring_push<T, C>(ring: HeatRing&, storage: T[:], column: const C[:]) {
    if ring.rows == 0 || ring.columns == 0 || storage.len < ring.rows * ring.columns { return; }
    let start = ring.next * ring.rows;
    for row in ring.rows {
        var value = 0.0;
        if column.len > 0 {
            let first, last = detail_bucket(column.len, ring.rows, row);
            value = detail_bucket_max(column, first, last, 0.0, 1.0);
        }
        detail_store(storage[start + row], value);
    }
    ring.next = (ring.next + 1) % ring.columns;
    ring.count = min(ring.count + 1, ring.columns);
}

// The value `age` columns before the newest (0 is the newest) in band `row`; 0 outside the data.
fn heat_ring_value<T>(ring: HeatRing, storage: const T[:], age: i64, row: i64) -> f64 {
    if age < 0 || age >= ring.count || row < 0 || row >= ring.rows { return 0.0; }
    let column = (ring.next - 1 - age + ring.columns * 2) % ring.columns;
    let at = column * ring.rows + row;
    return if at < storage.len { detail_value(storage[at]) } else { 0.0 };
}

// Add the newest column of a HeatMap (see `heat_ring_push`).
fn heat_push<T>(map: HeatMap&, column: const T[:]) {
    var ring = detail_heat_ring(map);
    heat_ring_push(ring, map.values[..], column);
    map.next = ring.next;
    map.count = ring.count;
}

fn detail_heat_ring(map: const HeatMap&) -> HeatRing { return HeatRing { map.rows, map.columns, map.next, map.count }; }

// The value `age` columns before the newest (0 is the newest) in band `row`; 0 outside the data.
fn heat_value(map: const HeatMap&, age: i64, row: i64) -> f64 {
    return heat_ring_value(detail_heat_ring(map), map.values[..], age, row);
}

struct Heat {
    scale: ColorScale = ColorScale { .. },
    low:   f64        = 0.0,
    high:  f64        = 1.0,
    // Values at or below the cutoff show the ground; the rest are spread over the scale with this exponent (above 1
    // keeps quiet values dark, so the loud ones stand out, as on a studio spectrogram).
    cutoff: f64               = 0.0,
    curve:  f64               = 1.0,
    mode:   loon::SurfaceMode = loon::SurfaceMode.HalfBlock,
    ground: loon::Style       = ground_style(),
}

// The newest column at the right edge, older ones to its left; columns that do not fit are not drawn. Bands are
// resampled to the area's pixel rows.
fn heat_map(frame: loon::Frame&, area: loon::Rect, map: const HeatMap&, options: Heat = Heat { .. }) {
    heat_ring(frame, area, detail_heat_ring(map), map.values[..], options);
}

// `heat_map` for a ring kept in the caller's storage, drawn straight from it.
fn heat_ring<T>(frame: loon::Frame&, area: loon::Rect, ring: HeatRing, storage: const T[:], options: Heat = Heat { .. }) {
    let box = detail_box(frame, area);
    loon::fill(frame, box, options.ground);
    if box.width == 0 || box.height == 0 || ring.count == 0 { return; }
    var surface = loon::Surface { .. };
    let width, height = loon::surface_size_for(box, options.mode);
    if !loon::surface_begin(surface, width, height) { return; }
    let shown = min(ring.count, width);
    for age in shown {
        let x = (width - 1 - age) as i32;
        for y in height {
            let first, last = detail_bucket(ring.rows, height, height - 1 - y);
            var value = 0.0;
            for row in first..last { value = max(value, heat_ring_value(ring, storage, age, row)); }
            if value <= options.cutoff { continue; }
            let shaped = pow((value - options.cutoff) / max(0.000001, 1.0 - options.cutoff), detail_clean(options.curve, 0.1, 8.0));
            let position = options.low + (options.high - options.low) * shaped;
            // A stepped scale's lowest stop is a grey or near-black of the palette: there it is left as the ground.
            if options.scale.stepped && options.scale.stops.len > 1 && position < options.scale.stops[1].position / 2.0 { continue; }
            let color = scale_color(options.scale, position);
            loon::surface_set(surface, x, y, loon::pixel_of(color));
        }
    }
    // Solid cells as full blocks, so they show in monochrome and in text captures too.
    loon::render_surface(frame, box, surface, options.mode, true);
}
