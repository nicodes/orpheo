namespace orpheo;

import math;
import std;

// The built-in null engine. It makes no sound. On the event channel it logs what it was asked to do, so every key that
// talks to an engine works end to end without one installed. It evaluates blocks, so block extraction is exercised,
// and it accepts a tempo. A source line containing `@error` is reported back as an evaluation error on that line.
//
// On the telemetry channel it synthesises a plausible, deterministic signal: a pure function of the time asked for,
// the tempo and the last evaluated text, so tests can step it with explicit times and get the same frames. Cycles
// count from the time of the first frame asked for after the engine started. It is a
// test fixture and a demo, not an emulator of any engine's pattern language. When text is evaluated it finds the
// patterns with the Strudel dialect (dialect.goose); muted patterns are silent. In each other pattern:
//
//   * A text with no label is one pattern. The steps are the words of the first string argument of `note(` or `n(`
//     (pitched) or else of `s(` or `sound(` (named sounds). The steps of a pattern divide one cycle evenly. A word is a run of letters, digits and
//     `#.-_:`; `~` and `-` are rests; a word right after `*`, `/`, `@` or `!` is a modifier and is skipped. Nothing
//     else of the notation is understood: brackets and angle brackets only separate words.
//   * A pitched word is a note name (`c`, `eb3`, `f#2`; octave 3 when absent) or a number n, which is note 48 + n.
//     The first word of `s(` or `sound(` names the sound of pitched steps.
//   * `.lpf(`, `.hpf(`, `.gain(`, `.pan(`, `.room(`, `.delay(`, `.speed(` and `.resonance(` (and the aliases in
//     telemetry.goose) set a parameter. A number is a constant. An argument naming `sine`, `cosine`, `saw`, `tri`,
//     `square`, `rand` or `perlin` varies over `.range(low, high)` (a default per parameter otherwise), once every
//     `.slow(k)` cycles (1 by default, `.fast(k)` divides).
//
// The spectrum, waveform and levels are made from the steps sounding now, first for each pattern on its own (a tap per
// labelled pattern, up to MAX_TAPS, in `TelemetryFrame.taps`) and then summed into the mix; sounding ranges point at
// the words' places in the text. A call `setcps(x)` or `setcpm(x)` with a plain number, anywhere in the evaluated text outside a comment
// line, sets the tempo as Strudel does (x cycles per second, or per minute; Orpheo counts four beats to a cycle, so
// 0.5 cps is 120 bpm); the last such call wins. Hush silences it until the next evaluation, and stopping silences it.

let NULL_VOICES = 16;
let NULL_STEPS = 32;
let NULL_PARAMS = 4;

enum Shape { Constant, Sine, Cosine, Saw, Tri, Square, Random }

struct NullParam {
    param:  Param = Param.Gain,
    shape:  Shape = Shape.Constant,
    value:  f64   = 0.0,
    low:    f64   = 0.0,
    high:   f64   = 1.0,
    period: f64   = 1.0,
}

struct NullStep {
    line:     i32      = 0,
    start:    i32      = 0,
    end:      i32      = 0,
    rest:     bool     = false,
    has_note: bool     = false,
    note:     f32      = 0.0,
    sound:    u8[..16] = [],
}

struct NullVoice {
    pattern_line: i32                    = 0,
    steps:        NullStep[..NULL_STEPS] = [],
    // Where the sound of pitched steps is named, highlighted with each pitched step; line 0 when there is none.
    sound_line:  i32                      = 0,
    sound_start: i32                      = 0,
    sound_end:   i32                      = 0,
    params:      NullParam[..NULL_PARAMS] = [],
}

struct NullEngine {
    status:      EngineStatus             = EngineStatus.Stopped,
    evaluations: i64                      = 0,
    bpm:         f64                      = 120.0,
    playing:     bool                     = false,
    voices:      NullVoice[..NULL_VOICES] = [],
    text_bytes:  i64                      = 0,
    seq:         i64                      = 0,
    // The time cycle 0 started: that of the first frame after starting, or -1 before it.
    origin_ns: i64 = -1,
}

fn null_caps() -> EngineCaps {
    return EngineCaps {
        name: line_of("null"), unit: EvalUnit.Block, tempo: true, dialect: Dialect.Strudel,
        telemetry: TelemetryCaps { clock: true, levels: true, stereo: true, spectrum: true, waveform: true,
                                   ranges: true, events: true, pitch: true, sounds: true, params: true,
                                   health: true, pattern_audio: true },
    };
}

fn detail_word(c: u8) -> bool {
    return ascii::is_alnum(c) || c == '#' || c == '.' || c == '-' || c == '_' || c == ':';
}

// The note a pitched word names, or false.
fn detail_note(word: const u8[:]) -> f64, bool {
    if word.len == 0 { return 0.0, false; }
    let number, numeric = parse_flt(word);
    if numeric { return 48.0 + number, true; }
    let classes = [9, 11, 0, 2, 4, 5, 7];   // a b c d e f g
    var c = word[0];
    if c >= 'A' && c <= 'G' { c += 32; }
    if c < 'a' || c > 'g' { return 0.0, false; }
    var pitch = classes[c - 'a'];
    var i = 1;
    if i < word.len && (word[i] == '#' || word[i] == 's') { pitch += 1; i += 1; }
    else if i < word.len && word[i] == 'b' { pitch -= 1; i += 1; }
    var octave = 3;
    if i < word.len {
        let value, ok = parse_int(word[i..]);
        if !ok { return 0.0, false; }
        octave = value;
    }
    return 12 * (octave + 1) + pitch, true;
}

// The first string argument of a call to `name(` in `text`: its bytes [start, end), or false.
fn detail_call_string(text: const u8[:], name: const u8[:]) -> i64, i64, bool {
    var from = 0;
    loop {
        let found = find(text[from..], name);
        if found < 0 { return 0, 0, false; }
        let at = from + found;
        from = at + 1;
        // A whole name: not the end of a longer identifier.
        if at > 0 && detail_ident(text[at - 1]) { continue; }
        var i = at + name.len;
        if i >= text.len || text[i] != '(' { continue; }
        i += 1;
        while i < text.len && detail_space(text[i]) { i += 1; }
        if i >= text.len || (text[i] != '"' && text[i] != '`' && text[i] != '\'') { continue; }
        let quote = text[i];
        var end = i + 1;
        while end < text.len && text[end] != quote { end += 1; }
        return i + 1, end, true;
    }
    return 0, 0, false;
}

// The position (1-based line, 0-based column) of byte `at` of `text`, whose first line is document line `first`.
fn detail_place(text: const u8[:], at: i64, first: i64) -> i32, i32 {
    return (first + line_number(text, at) - 1) as i32, (at - line_start(text, at)) as i32;
}

fn detail_number_after(text: const u8[:], name: const u8[:], fallback: f64) -> f64, f64, bool {
    // `name(a, b)`: both numbers, or `name(a)`: a twice.
    let at = find(text, name);
    if at < 0 { return fallback, fallback, false; }
    var i = at + name.len;
    var end = i;
    while end < text.len && text[end] != ')' { end += 1; }
    let inner = text[i..end];
    let a, b, two = split_once(inner, ',');
    let x, ok = parse_flt(trim(a));
    if !ok { return fallback, fallback, false; }
    if !two { return x, x, true; }
    let y, ok2 = parse_flt(trim(b));
    return x, if ok2 { y } else { x }, true;
}

fn detail_default_range(param: Param) -> f64, f64 {
    return match param {
        Lpf => 200.0, Hpf => 50.0, Resonance => 0.0, Gain => 0.2, Pan => 0.0, Room => 0.0, Delay => 0.0,
        Speed => 0.5,
    }, match param {
        Lpf => 5000.0, Hpf => 2000.0, Resonance => 20.0, Gain => 1.0, Pan => 1.0, Room => 1.0, Delay => 1.0,
        Speed => 2.0,
    };
}

// Reads `.name(argument)` calls that set a parameter.
fn detail_params(text: const u8[:], voice: NullVoice&) {
    var i = 0;
    while i < text.len && voice.params.len < NULL_PARAMS {
        if text[i] != '.' { i += 1; continue; }
        var end = i + 1;
        while end < text.len && detail_ident(text[end]) { end += 1; }
        let param, known = param_from_name(text[i + 1..end]);
        if !known || end >= text.len || text[end] != '(' { i = end; continue; }
        // The argument, up to its matching parenthesis.
        var depth = 0;
        var close = end;
        while close < text.len {
            if text[close] == '(' { depth += 1; }
            if text[close] == ')' { depth -= 1; if depth == 0 { break; } }
            close += 1;
        }
        let argument = trim(text[end + 1..min(close, text.len)]);
        var spec = NullParam { param: param, .. };
        let value, constant = parse_flt(argument);
        if constant {
            spec.value = value;
            spec.low = value;
            spec.high = value;
        } else {
            let shapes = ["cosine", "sine", "saw", "tri", "square", "rand", "perlin"];
            var shape = Shape.Constant;
            for s in shapes.len {
                if find(argument, shapes[s]) >= 0 {
                    shape = match s { 0 => Shape.Cosine, 1 => Shape.Sine, 2 => Shape.Saw, 3 => Shape.Tri,
                                      4 => Shape.Square, _ => Shape.Random };
                    break;
                }
            }
            if shape == Shape.Constant { i = close; continue; }
            spec.shape = shape;
            spec.low, spec.high = detail_default_range(param);
            let low, high, ranged = detail_number_after(argument, "range(", 0.0);
            if ranged { spec.low = low; spec.high = high; }
            let slow, _, slowed = detail_number_after(argument, "slow(", 1.0);
            if slowed && slow > 0.0 { spec.period = slow; }
            let fast, _, fasted = detail_number_after(argument, "fast(", 1.0);
            if fasted && fast > 0.0 { spec.period = spec.period / fast; }
        }
        voice.params.push(spec);
        i = close;
    }
}

// Builds the voice of one pattern from its text, which starts at byte `base` of the evaluated text.
fn detail_voice(text: const u8[:], pattern: PatternSpan, first_line: i64) -> NullVoice, bool {
    let body = text[pattern.start..pattern.end];
    var voice = NullVoice { pattern_line: (first_line + pattern.first_line - 1) as i32, .. };
    var start = 0;
    var end = 0;
    var pitched = false;
    var found = false;
    for name in ["note", "n"] {
        if !found { start, end, found = detail_call_string(body, name); pitched = found; }
    }
    var sound_start = 0;
    var sound_end = 0;
    var has_sound = false;
    for name in ["sound", "s"] {
        if !has_sound { sound_start, sound_end, has_sound = detail_call_string(body, name); }
    }
    if !found {
        if !has_sound { return voice, false; }
        start = sound_start;
        end = sound_end;
    }
    var sound_name: u8[..16] = [];
    if pitched && has_sound {
        var w = sound_start;
        while w < sound_end && !detail_word(body[w]) { w += 1; }
        var e = w;
        while e < sound_end && detail_word(body[e]) { e += 1; }
        if e > w {
            sound_name.append(body[w..min(e, w + SOUND_BYTES)]);
            let line, column = detail_place(text, pattern.start + w, first_line);
            voice.sound_line = line;
            voice.sound_start = column;
            voice.sound_end = column + (e - w) as i32;
        }
    }
    var i = start;
    while i < end && voice.steps.len < NULL_STEPS {
        let c = body[i];
        if c == '~' {
            let line, column = detail_place(text, pattern.start + i, first_line);
            voice.steps.push(NullStep { line: line, start: column, end: column + 1, rest: true, .. });
            i += 1;
            continue;
        }
        if !detail_word(c) { i += 1; continue; }
        var e = i;
        while e < end && detail_word(body[e]) { e += 1; }
        let modifier = i > start && (body[i - 1] == '*' || body[i - 1] == '/' || body[i - 1] == '@' || body[i - 1] == '!');
        let word = body[i..e];
        if !modifier {
            let line, column = detail_place(text, pattern.start + i, first_line);
            var step = NullStep { line: line, start: column, end: column + (e - i) as i32, .. };
            if word == "-" { step.rest = true; }
            else if pitched {
                let note, ok = detail_note(word);
                if ok { step.has_note = true; step.note = note as f32; step.sound = sound_name; }
                else { step.rest = true; }
            } else {
                // A sound name; `bd:2` is sound bd.
                let name, _, _ = split_once(word, ':');
                step.sound.append(name[..min(name.len, SOUND_BYTES)]);
            }
            voice.steps.push(step);
        }
        i = e;
    }
    detail_params(body, voice);
    return voice, voice.steps.len > 0;
}

// Reads the patterns of an evaluated text into voices. `first_line` is the document line the text starts on.
fn null_score(engine: NullEngine&, text: const u8[:], first_line: i64) {
    engine.voices.clear();
    engine.text_bytes = text.len;
    var patterns: PatternSpan[..MAX_PATTERNS] = [];
    scan_patterns(Dialect.Strudel, text, patterns);
    // A text with no label plays as one pattern, as a bare expression does in Strudel.
    if patterns.len == 0 && trim(text).len > 0 {
        patterns.push(PatternSpan { first_line: 1, last_line: line_count(text), start: 0, end: text.len, .. });
    }
    for p in patterns {
        if p.muted || engine.voices.len >= NULL_VOICES { continue; }
        let voice, ok = detail_voice(text, p, first_line);
        if ok { engine.voices.push(voice); }
    }
}

// The tempo a text sets with `setcps(x)` or `setcpm(x)`, in beats per minute (four to a cycle), or false.
fn null_tempo(text: const u8[:]) -> f64, bool {
    var bpm = 0.0;
    var found = false;
    each_split(text, '\n') {
        let line = trim(it);
        if !starts_with(line, "//") {
            for call, i in ["setcps(", "setcpm("] {
                var from = 0;
                loop {
                    let at = find(line[from..], call);
                    if at < 0 { break; }
                    let start = from + at + call.len;
                    from = start;
                    let close = find(line[start..], ")");
                    if close < 0 { break; }
                    let value, ok = parse_flt(trim(line[start..start + close]));
                    if ok && value > 0.0 {
                        bpm = if i == 0 { value * 240.0 } else { value * 4.0 };
                        found = true;
                    }
                }
            }
        }
    };
    return bpm, found;
}

fn null_handle(engine: NullEngine&, request: EngineRequest, text: const u8[:], messages: EngineMessage[>..<]&,
               texts: u8[>..<]&) {
    match request {
        Start => {
            if engine.status == EngineStatus.Running {
                post(messages, texts, EngineEvent.Log { LogLevel.Info }, "null engine is already running");
                return;
            }
            engine.status = EngineStatus.Starting;
            engine.origin_ns = -1;
            post(messages, texts, EngineEvent.Status { engine.status });
            post(messages, texts, EngineEvent.Version, str("null ", VERSION, " (synthetic signal, no sound)"));
            engine.status = EngineStatus.Running;
            post(messages, texts, EngineEvent.Status { engine.status });
            post(messages, texts, EngineEvent.Tempo { engine.bpm });
            post(messages, texts, EngineEvent.Log { LogLevel.Info }, "null engine ready");
        },
        Stop => {
            engine.status = EngineStatus.Stopped;
            engine.playing = false;
            post(messages, texts, EngineEvent.Status { engine.status });
            post(messages, texts, EngineEvent.Log { LogLevel.Info }, "null engine stopped");
        },
        Evaluate e => {
            if engine.status != EngineStatus.Running {
                post(messages, texts, EngineEvent.Log { LogLevel.Warning },
                     "the engine is not running; nothing was evaluated");
                return;
            }
            engine.evaluations += 1;
            // One line per evaluation: what was sent, and its first line of text.
            var first = text;
            let newline = find(text, "\n");
            if newline >= 0 { first = text[..newline]; }
            null_score(engine, text, e.first_line);
            engine.playing = engine.voices.len > 0;
            let bpm, found = null_tempo(text);
            if found && bpm > 0.0 && bpm < 1000.0 && bpm != engine.bpm {
                engine.bpm = bpm;
                post(messages, texts, EngineEvent.Tempo { bpm });
            }
            post(messages, texts, EngineEvent.Log { LogLevel.Info },
                 str("eval #", engine.evaluations, " ", unit_name(e.unit), " lines ", e.first_line, "-", e.last_line,
                     " (", text.len, " bytes): ", first));
            var number = e.first_line;
            each_split(text, '\n') {
                if find(it, "@error") >= 0 {
                    post(messages, texts, EngineEvent.EvalError { number, number }, "@error marker");
                }
                number += 1;
            };
        },
        Hush => {
            engine.playing = false;
            post(messages, texts, EngineEvent.Log { LogLevel.Info }, "hush");
        },
        SetTempo t => {
            if !(t.bpm > 0.0 && t.bpm < 1000.0) {
                post(messages, texts, EngineEvent.Log { LogLevel.Error }, "tempo must be between 0 and 1000 bpm");
                return;
            }
            engine.bpm = t.bpm;
            post(messages, texts, EngineEvent.Tempo { t.bpm });
            post(messages, texts, EngineEvent.Log { LogLevel.Info }, str("tempo ", t.bpm, " bpm"));
        },
    }
}

// A deterministic value in -1..1 from a seed.
fn detail_noise(seed: u64) -> f64 { return (hash(seed) & 0xffff) / 32767.5 - 1.0; }

fn detail_shape(spec: NullParam, cycle: f64) -> f64 {
    let x = cycle / spec.period;
    let t = match spec.shape {
        Constant => 0.0,
        Sine => 0.5 + 0.5 * sin(TAU * x),
        Cosine => 0.5 + 0.5 * cos(TAU * x),
        Saw => fract(x),
        Tri => 1.0 - abs(2.0 * fract(x) - 1.0),
        Square => if fract(x) < 0.5 { 0.0 } else { 1.0 },
        Random => 0.5 + 0.5 * detail_noise(floor(x * 8.0) as! u64),
    };
    if spec.shape == Shape.Constant { return spec.value; }
    return spec.low + (spec.high - spec.low) * t;
}

fn detail_param_value(voice: const NullVoice&, param: Param, cycle: f64, fallback: f64) -> f64 {
    for p in voice.params { if p.param == param { return detail_shape(p, cycle); } }
    return fallback;
}

// The centre frequency and width (in bands) of a named sound without pitch, by a rough reading of its name.
fn detail_sound_band(name: const u8[:]) -> f64, f64 {
    for low in ["bd", "kick", "sub"] { if find(name, low) >= 0 { return 60.0, 3.0; } }
    for mid in ["sd", "cp", "snare", "clap", "rim", "tom"] { if find(name, mid) >= 0 { return 1500.0, 6.0; } }
    for high in ["hh", "oh", "hat", "cy", "ride", "crash", "shaker"] { if find(name, high) >= 0 { return 8000.0, 5.0; } }
    return 200.0 + (hash(name) % 3800), 6.0;
}

fn detail_band_of(frame: const TelemetryFrame&, hz: f64) -> f64 {
    if hz <= 0.0 { return -100.0; }
    return log(hz / frame.low_hz) / log(frame.high_hz / frame.low_hz) * (frame.band_count - 1);
}

fn detail_add_bump(frame: const TelemetryFrame&, bands: f32[:], centre: f64, width: f64, amount: f64, cutoff: f64) {
    for b in frame.band_count {
        let d = (b - centre) / width;
        if d > 4.0 || d < -4.0 { continue; }
        let ratio: f64 = frame.high_hz / frame.low_hz;
        let hz = frame.low_hz * pow(ratio, b / ((frame.band_count - 1) as f64));
        let filter = if cutoff > 0.0 { 1.0 / (1.0 + (hz / cutoff) * (hz / cutoff)) } else { 1.0 };
        bands[b] += (amount * exp(-d * d) * filter) as f32;
    }
}

// Writes the frame for `now_ns`. Returns false when the engine is stopped and so has nothing to report.
fn null_telemetry(engine: NullEngine&, now_ns: i64, frame: TelemetryFrame&) -> bool {
    if engine.status != EngineStatus.Running { return false; }
    engine.seq += 1;
    frame_clear(frame);
    frame.seq = engine.seq;
    frame.time_ns = now_ns;
    frame.cps = engine.bpm / 240.0;
    frame.channels = 2;
    frame.band_count = MAX_BANDS;
    frame.low_hz = 30.0;
    frame.high_hz = 16000.0;
    frame.sample_count = MAX_SAMPLES;
    frame.window_ms = 20.0;
    frame.rtt_ms = 0.05;
    frame.memory_mb = (1.0 + engine.text_bytes / 1000000.0) as f32;
    frame.running = engine.playing;
    if engine.origin_ns < 0 { engine.origin_ns = now_ns; }
    if !engine.playing { return true; }
    let cycle = (now_ns - engine.origin_ns) / 1000000000.0 * frame.cps;
    frame.cycle = cycle;
    let base = floor(cycle);
    var left = 0.0;
    var right = 0.0;
    for v in engine.voices.len {
        let voice = engine.voices[v];
        let n = voice.steps.len;
        // Each voice is a pattern; its sound is gathered into its own tap and then added to the mix.
        var tap = PatternTap { pattern_line: voice.pattern_line, .. };
        for round in 2 {
            for k in n {
                let step = voice.steps[k];
                if step.rest { continue; }
                let start = base + round + k / (n as f64);
                let end = start + 1.0 / n;
                let sounding = start <= cycle && cycle < end;
                if frame.events.len < MAX_EVENTS {
                    var event = TelemetryEvent { pattern_line: voice.pattern_line, start: start, end: end,
                                                 has_note: step.has_note, note: step.note, sound: step.sound, .. };
                    for p in voice.params {
                        if event.params.len < MAX_EVENT_PARAMS {
                            event.params.push(ParamValue { p.param, detail_shape(p, start) as f32 });
                        }
                    }
                    frame.events.push(event);
                }
                guard sounding;
                if frame.ranges.len < MAX_RANGES {
                    frame.ranges.push(SoundingRange { step.line, step.start, step.end, voice.pattern_line });
                }
                if step.has_note && voice.sound_line > 0 && frame.ranges.len < MAX_RANGES {
                    frame.ranges.push(SoundingRange { voice.sound_line, voice.sound_start, voice.sound_end,
                                                      voice.pattern_line });
                }
                // A decaying envelope across the step, scaled by the gain and panned.
                let phase = (cycle - start) / (end - start);
                let gain = detail_param_value(voice, Param.Gain, cycle, 0.8);
                let amp = gain * exp(-3.0 * phase) * 0.6;
                let pan = clamp(detail_param_value(voice, Param.Pan, cycle, 0.5), 0.0, 1.0);
                left += amp * (1.0 - pan) * 2.0;
                right += amp * pan * 2.0;
                let cutoff = detail_param_value(voice, Param.Lpf, cycle, 0.0);
                if step.has_note {
                    let hz = 440.0 * pow(2.0, ((step.note as f64) - 69.0) / 12.0);
                    for h in 1..5 { detail_add_bump(frame, tap.bands[..], detail_band_of(frame, hz * h), 1.2, amp / h, cutoff); }
                    for i in MAX_SAMPLES {
                        let t = i / (MAX_SAMPLES * 1.0) * 0.02;
                        tap.samples[i] += (amp * sin(TAU * hz * t + start * 17.0)) as f32;
                    }
                } else {
                    let hz, width = detail_sound_band(step.sound[..]);
                    detail_add_bump(frame, tap.bands[..], detail_band_of(frame, hz), width, amp, cutoff);
                    let seed = hash(step.sound[..]) ^ (floor(start * 64.0) as! u64);
                    for i in MAX_SAMPLES {
                        tap.samples[i] += (amp * 0.7 * detail_noise(seed + i as! u64)) as f32;
                    }
                }
            }
        }
        for b in MAX_BANDS { frame.bands[b] += tap.bands[b]; }
        for i in MAX_SAMPLES { frame.samples[i] += tap.samples[i]; }
        detail_finish(tap.samples[..], tap.bands[..], tap.peak, tap.rms);
        if voice.pattern_line > 0 && frame.taps.len < MAX_TAPS { frame.taps.push(tap); }
    }
    var peak: f32 = 0.0;
    var rms:  f32 = 0.0;
    detail_finish(frame.samples[..], frame.bands[..], peak, rms);
    let total = max(left + right, 0.000001);
    for c in 2 {
        let share = (if c == 0 { left } else { right }) / total * 2.0;
        frame.rms[c] = clamp(rms * share, 0.0, 1.0) as f32;
        frame.peak[c] = clamp(peak * share, 0.0, 1.0) as f32;
    }
    return true;
}

// Shapes summed samples and band energies as an output would: samples soft-clipped, bands compressed to 0..1 with a
// floor; gives the peak and RMS of the samples.
fn detail_finish(samples: f32[:], bands: f32[:], peak: f32&, rms: f32&) {
    var sum = 0.0;
    var high = 0.0;
    for &sample in samples {
        let s = tanh(sample as f64);
        sample = s as f32;
        sum += s * s;
        high = max(high, abs(s));
    }
    peak = high as f32;
    rms = sqrt(sum / max(samples.len, 1)) as f32;
    for &band in bands {
        let v = band as f64 + 0.02;
        band = clamp(1.0 - exp(-1.6 * v), 0.0, 1.0) as f32;
    }
}
