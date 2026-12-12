namespace orpheo;

import math;
import std;

// What a pattern is, read from the events the engine reports for it, so Orpheo offers only the panels that apply.
// Traits are held for `TRAIT_HOLD` cycles after they were last seen, so a cycle that happens to have no events (a
// rest, `<a ~>`) does not make a panel flicker out and back.

let TRAIT_HOLD = 8.0;
let NEVER = -1000000000.0;
let MAX_SOUNDS = 8;

struct Traits {
    events:  f64 = NEVER,              // the cycle an event was last seen
    pitched: f64 = NEVER,
    named:   f64 = NEVER,              // a named sound without pitch
    // Per parameter (telemetry.goose `Param`): when it was last seen to change, and its last value.
    changed: f64[PARAM_COUNT]  = [NEVER; PARAM_COUNT],
    value:   f32[PARAM_COUNT]  = [0.0; PARAM_COUNT],
    seen:    bool[PARAM_COUNT] = [false; PARAM_COUNT],
    // The sound names seen, first come first kept.
    sounds: u8[..16][..MAX_SOUNDS] = [],
    // How many events of this pattern sound now, and its activity 0..1.
    sounding: i32 = 0,
    activity: f32 = 0.0,
}

// The traits that hold at `cycle`.
struct TraitSet {
    events:  bool              = false,
    pitched: bool              = false,
    named:   bool              = false,
    varying: bool[PARAM_COUNT] = [false; PARAM_COUNT],
}

fn detail_held(at: f64, cycle: f64) -> bool { return at > NEVER && at >= cycle - TRAIT_HOLD; }

fn trait_set(traits: const Traits&, cycle: f64) -> TraitSet {
    var set = TraitSet { events: detail_held(traits.events, cycle), pitched: detail_held(traits.pitched, cycle),
                         named: detail_held(traits.named, cycle), .. };
    for p in PARAM_COUNT { set.varying[p] = detail_held(traits.changed[p], cycle); }
    return set;
}

fn any_varying(set: TraitSet) -> bool {
    for v in set.varying { if v { return true; } }
    return false;
}

// Takes in one event of this pattern, seen at `cycle`.
fn trait_observe(traits: Traits&, event: const TelemetryEvent&, cycle: f64) {
    traits.events = cycle;
    if event.has_note { traits.pitched = cycle; }
    else if event.sound.len > 0 { traits.named = cycle; }
    if event.sound.len > 0 {
        var known = false;
        for s in traits.sounds { if s[..] == event.sound[..] { known = true; } }
        if !known && traits.sounds.len < MAX_SOUNDS { traits.sounds.push(event.sound); }
    }
    for p in event.params {
        let i = param_index(p.param);
        if traits.seen[i] && abs(traits.value[i] - p.value) > 0.0001 * max(1.0, abs(p.value)) { traits.changed[i] = cycle; }
        traits.value[i] = p.value;
        traits.seen[i] = true;
    }
}
