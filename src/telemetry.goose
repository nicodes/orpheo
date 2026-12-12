namespace orpheo;

import math;
import std;

// The telemetry channel of the engine seam: one latest-value frame per session, pulled by the interface on its
// animation tick with `engine_telemetry` (engines.goose). A frame may be skipped and nothing in it is queued, so it
// has fixed capacities and is written in place: pulling a frame allocates nothing.
//
// Every part is optional. An engine says which parts it can supply in `TelemetryCaps`, and a panel that needs a part
// the engine lacks is not offered. Strudel can supply all of it; TidalCycles, SuperCollider
// and Sonic Pi will supply much less.

// Capacities. An engine reporting more drops the rest; these are documented limits, not targets.
let MAX_BANDS = 32;         // spectrum bands, low to high frequency, each 0..1
let MAX_SAMPLES = 128;      // waveform window, each -1..1
let MAX_RANGES = 32;        // source ranges sounding now
let MAX_EVENTS = 64;        // events in the window around now
let MAX_EVENT_PARAMS = 4;   // named numeric parameters per event
let SOUND_BYTES = 16;       // a sound name, cut at this length
let MAX_TAPS = 8;           // patterns with an audio tap of their own

// Which parts of a frame an engine can supply.
struct TelemetryCaps {
    clock:         bool = false,   // cycle position, cycles per second, running
    levels:        bool = false,   // master peak and RMS
    stereo:        bool = false,   // levels and samples for left and right separately
    spectrum:      bool = false,   // `bands`
    waveform:      bool = false,   // `samples`
    ranges:        bool = false,   // source ranges of sounding events, for token highlighting
    events:        bool = false,   // the events around now
    pitch:         bool = false,   // events carry a note number
    sounds:        bool = false,   // events carry a sound name
    params:        bool = false,   // events carry numeric parameters
    health:        bool = false,   // round trip and memory
    pattern_audio: bool = false,   // `taps`: level, spectrum and waveform per pattern
}

// The numeric parameters Orpheo names. An engine maps its own names onto these; others are dropped.
enum Param { Lpf, Hpf, Resonance, Gain, Pan, Room, Delay, Speed }
let PARAM_COUNT = 8;

// The stable text name of a parameter, as it appears in a layout's options and in Strudel code.
fn param_name(param: Param) -> const u8[:] {
    return match param {
        Lpf => "lpf", Hpf => "hpf", Resonance => "resonance", Gain => "gain", Pan => "pan", Room => "room",
        Delay => "delay", Speed => "speed",
    };
}

fn param_at(index: i64) -> Param {
    return match index {
        0 => Param.Lpf, 1 => Param.Hpf, 2 => Param.Resonance, 3 => Param.Gain, 4 => Param.Pan, 5 => Param.Room,
        6 => Param.Delay, _ => Param.Speed,
    };
}

fn param_index(param: Param) -> i64 {
    return match param { Lpf => 0, Hpf => 1, Resonance => 2, Gain => 3, Pan => 4, Room => 5, Delay => 6, Speed => 7 };
}

// The parameter a name means, with Strudel's aliases. False for a name Orpheo does not chart.
fn param_from_name(name: const u8[:]) -> Param, bool {
    for i in PARAM_COUNT { if name == param_name(param_at(i)) { return param_at(i), true; } }
    if name == "cutoff" || name == "lp" || name == "ctf" { return Param.Lpf, true; }
    if name == "hcutoff" || name == "hp" { return Param.Hpf, true; }
    if name == "lpq" || name == "res" { return Param.Resonance, true; }
    if name == "velocity" { return Param.Gain, true; }
    return Param.Gain, false;
}

// Characters [start, end) of `line` (both 1-based line, 0-based byte columns) sound now. `pattern_line` is the source
// line of the label of the pattern that owns them, 0 when unknown.
struct SoundingRange {
    line:         i32 = 0,
    start:        i32 = 0,
    end:          i32 = 0,
    pattern_line: i32 = 0,
}

struct ParamValue {
    param: Param = Param.Gain,
    value: f32   = 0.0,
}

// One event, in cycles. The owning pattern is named by the source line of its label, which is what an engine can
// know; Orpheo maps that line to its own pattern.
struct TelemetryEvent {
    pattern_line: i32                            = 0,
    start:        f64                            = 0.0,
    end:          f64                            = 0.0,
    has_note:     bool                           = false,
    note:         f32                            = 0.0,
    sound:        u8[..16]                       = [],
    params:       ParamValue[..MAX_EVENT_PARAMS] = [],
}

// The audio of one pattern on its own, for an engine that can tap each pattern: named by its label line as events are,
// with its level, its spectrum (bands as in the frame) and its latest samples.
struct PatternTap {
    pattern_line: i32              = 0,
    peak:         f32              = 0.0,
    rms:          f32              = 0.0,
    bands:        f32[MAX_BANDS]   = [0.0; MAX_BANDS],
    samples:      f32[MAX_SAMPLES] = [0.0; MAX_SAMPLES],
}

struct TelemetryFrame {
    // Counts the frames an engine has written, so a reader can tell a new frame from the one it saw.
    seq:     i64 = 0,
    time_ns: i64 = 0,
    // Clock.
    running: bool = false,
    cycle:   f64  = 0.0,
    cps:     f64  = 0.0,
    // Master levels, 0..1; index 0 is left (or mono), 1 is right.
    channels: i32    = 0,
    peak:     f32[2] = [0.0; 2],
    rms:      f32[2] = [0.0; 2],
    // Spectrum: `band_count` bands, spaced evenly in log frequency from `low_hz` to `high_hz`.
    bands:      f32[MAX_BANDS] = [0.0; MAX_BANDS],
    band_count: i32            = 0,
    low_hz:     f32            = 0.0,
    high_hz:    f32            = 0.0,
    // Waveform: the last `window_ms` milliseconds of the master output (left, or mono).
    samples:      f32[MAX_SAMPLES]             = [0.0; MAX_SAMPLES],
    sample_count: i32                          = 0,
    window_ms:    f32                          = 0.0,
    ranges:       SoundingRange[..MAX_RANGES]  = [],
    events:       TelemetryEvent[..MAX_EVENTS] = [],
    taps:         PatternTap[..MAX_TAPS]       = [],
    // Engine health: round trip of one telemetry request, and the engine's memory in megabytes.
    rtt_ms:    f32 = 0.0,
    memory_mb: f32 = 0.0,
}

// Empties a frame in place, keeping its sequence number.
fn frame_clear(frame: TelemetryFrame&) {
    let seq = frame.seq;
    frame = TelemetryFrame { .. };
    frame.seq = seq;
}

// The level of a channel in decibels full scale, -inf below the floor.
fn decibels(level: f64) -> f64 {
    if !(level > 0.00001) { return -100.0; }
    return 20.0 * log10(level);
}

// The note number a frequency is nearest, and the name of a note number ("c4", "eb2").
fn note_name(out: u8[>..]&, note: f64) {
    let names = ["c", "c#", "d", "eb", "e", "f", "f#", "g", "ab", "a", "bb", "b"];
    let n = floor(note + 0.5) as i64;
    out.append(names[((n % 12) + 12) % 12]);
    format(out, div_euclid(n, 12) - 1);
}
