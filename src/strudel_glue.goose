namespace orpheo;

// The JavaScript that runs inside the Strudel engine. Orpheo is Goose, but an engine has to be spoken to in its own
// language: Strudel runs in a browser page, so Orpheo serves that page a small host document of its own and this glue,
// both as text. This file is the only JavaScript Orpheo has, and it is Orpheo's own (MIT): it drives the @strudel/web
// bundle only through what the bundle exposes, and copies none of Strudel's code. The bundle is not part of Orpheo:
// the browser fetches it from the CDN at the pinned version each time the engine starts, checked against its hash.
//
// The adapter (strudel.goose) checks `STRUDEL_GLUE_VERSION` against what the glue reports, so a change to the glue's
// methods or replies must bump both.

let STRUDEL_GLUE_VERSION = 2;

// The Strudel release Orpheo plays, its bundle on jsDelivr, and that file's Subresource Integrity hash (SHA-384).
let STRUDEL_VERSION = "1.4.0";
let STRUDEL_BUNDLE = "https://cdn.jsdelivr.net/npm/@strudel/web@1.4.0/dist/index.js";
let STRUDEL_BUNDLE_INTEGRITY = "sha384-r7G7LY2jBxNYD8w66e+mddohGtN2TUPDfHE6YyuuEjQuf6tXzQ1W2h+RNRJBobFr";

// The made-up origin the host page is served from. `.invalid` never resolves; Orpheo answers the request itself
// (Fetch.fulfillRequest), and an https origin makes the page a secure context, which audio worklets need.
let STRUDEL_HOST_URL = "https://orpheo.invalid/";
let STRUDEL_HOST_PATTERN = "https://orpheo.invalid/*";

// The sample collections Strudel's own site registers at start: where each collection's map lives and the base address
// of its files. These are addresses only; the maps and the samples are fetched from Strudel's CDN by the browser.
let STRUDEL_ALIAS_BANK = "https://strudel.b-cdn.net/tidal-drum-machines-alias.json";
let STRUDEL_SAMPLE_MAPS = """
    [["https://strudel.b-cdn.net/piano.json","https://strudel.b-cdn.net/piano/",{"prebake":true}],
     ["https://strudel.b-cdn.net/vcsl.json","https://strudel.b-cdn.net/VCSL/",{"prebake":true}],
     ["https://strudel.b-cdn.net/tidal-drum-machines.json","https://strudel.b-cdn.net/tidal-drum-machines/machines/",{"prebake":true}],
     ["https://strudel.b-cdn.net/uzu-drumkit.json","https://strudel.b-cdn.net/uzu-drumkit/",{"prebake":true}],
     ["https://strudel.b-cdn.net/uzu-wavetables.json","https://strudel.b-cdn.net/uzu-wavetables/",{"prebake":true}],
     ["https://strudel.b-cdn.net/mridangam.json","https://strudel.b-cdn.net/mrid/",{"prebake":true}]]
    """;

// The host page: the bundle, then the glue. Nothing of the user's (no file name, path or code) is ever in a URL.
fn strudel_host_page(out: u8[>..]&) {
    out.append("<!doctype html><html><head><meta charset=\"utf-8\"><title>Orpheo</title><script src=\"");
    out.append(STRUDEL_BUNDLE);
    out.append("\" integrity=\"");
    out.append(STRUDEL_BUNDLE_INTEGRITY);
    out.append("\" crossorigin=\"anonymous\"></script><script>\n");
    out.append(STRUDEL_GLUE);
    out.append("\n</script></head><body></body></html>\n");
}

let STRUDEL_GLUE = """
    // Orpheo's glue for Strudel, version 2. This is Orpheo's own code (MIT), not Strudel's: it runs in the host page
    // after the @strudel/web bundle and drives it only through what that bundle exposes. Orpheo calls the methods of
    // `window.orpheo` with Runtime.evaluate (JSON in, JSON out); what happens later (log lines, play and stop) comes back
    // through the `orpheoEmit` binding as one JSON object per call.
    (() => {
      const VERSION = 2;
      const emit = (type, data) => {
        if (typeof window.orpheoEmit === 'function') window.orpheoEmit(JSON.stringify({ type, ...data }));
      };
      const round = (x) => Math.round(x * 10000) / 10000;

      // The output tap: everything that reaches the speakers also feeds a left and a right analyser. A parallel branch,
      // so the sound is unchanged. Only the live context is tapped: Strudel also renders in offline contexts (the
      // reverb's impulse response, for one), whose destinations are not the speakers.
      let tap = null;
      let live = null;
      const connect = AudioNode.prototype.connect;
      const tapFor = (ctx) => {
        if (tap) return tap;
        const input = ctx.createGain();
        input.channelCount = 2;
        input.channelCountMode = 'explicit';
        const split = ctx.createChannelSplitter(2);
        const left = ctx.createAnalyser();
        const right = ctx.createAnalyser();
        for (const a of [left, right]) { a.fftSize = 2048; a.smoothingTimeConstant = 0.5; }
        connect.call(input, split);
        connect.call(split, left, 0);
        connect.call(split, right, 1);
        tap = { ctx, input, left, right };
        return tap;
      };
      AudioNode.prototype.connect = function (dest, ...rest) {
        const result = connect.call(this, dest, ...rest);
        if (live && dest instanceof AudioDestinationNode && dest.context === live) connect.call(this, tapFor(live).input);
        return result;
      };

      // Pattern tags. Strudel registers each labelled pattern (`$:`, `name:`, muted or not) through Pattern.prototype.p.
      // Wrapping it numbers them, so every event says which registration made it, and gives each pattern its own
      // analyser through Strudel's `analyze` control (left alone where the code sets one itself). Each registration also
      // reports where in the code its events come from (their source locations over the first cycles), which is how
      // Orpheo matches it to a line. The labels of the pattern playing change only when an evaluation succeeds.
      let ordinal = 0;
      let labels = [];
      let nextLabels = [];
      let nextLocs = [];
      let register = null;
      const where = (pat) => {
        const seen = [];
        try {
          const haps = pat.queryArc(0, 4, { _cps: 0.5 });
          for (let i = 0; i < haps.length && i < 512 && seen.length < 16; i++) {
            for (const loc of (haps[i].context && haps[i].context.locations) || []) {
              if (typeof loc.start === 'number' && !seen.includes(loc.start) && seen.length < 16) seen.push(loc.start);
            }
          }
        } catch (e) { /* a pattern that cannot be queried alone reports no locations */ }
        return seen;
      };
      const tagged = function (id) {
        const k = ordinal++;
        nextLabels.push(String(id));
        nextLocs.push(where(this));
        const pat = this.withContext((c) => ({ ...c, orpheo: k }))
          .fmap((v) => (v && typeof v === 'object' && v.analyze == null ? { ...v, analyze: 'orpheo' + k } : v));
        return register.call(pat, id);
      };

      // Strudel's log lines, with a level Orpheo can show. Strudel marks evaluation errors only; errors at play time
      // carry an "[origin] error:" prefix.
      document.addEventListener('strudel.log', (e) => {
        const { message, type } = e.detail || {};
        const text = String(message);
        const level = type === 'error' || /^\[[\w-]+\] error:/.test(text) ? 'error'
          : type === 'warning' || type === 'highlight' ? 'warning' : 'info';
        emit('log', { level, message: text });
      });
      window.addEventListener('error', (e) => emit('log', { level: 'error', message: String(e.message) }));
      window.addEventListener('unhandledrejection', (e) =>
        emit('log', { level: 'error', message: String((e.reason && e.reason.message) || e.reason) }));

      let repl = null;
      let evalError = null;
      const errorOf = (err) => ({
        message: String((err && err.message) || err),
        // JavaScript syntax errors carry a 1-based line and a 0-based column (UTF-16 units) in the evaluated code.
        line: err && err.loc ? err.loc.line : 0,
        column: err && err.loc ? err.loc.column : 0,
      });

      const bytes = (analyser, kind) => {
        const out = new Uint8Array(kind === 'time' ? analyser.fftSize : analyser.frequencyBinCount);
        if (kind === 'time') analyser.getByteTimeDomainData(out); else analyser.getByteFrequencyData(out);
        return out;
      };
      // `count` bands spaced evenly in log frequency from `low` to `high` Hz, each the loudest bin it covers.
      const bands = (bins, rate, count, low, high, out, at) => {
        const hz = rate / 2 / bins.length;
        for (let i = 0; i < count; i++) {
          const a = Math.floor((low * Math.pow(high / low, i / count)) / hz);
          const b = Math.max(a + 1, Math.floor((low * Math.pow(high / low, (i + 1) / count)) / hz));
          let v = 0;
          for (let j = a; j < b && j < bins.length; j++) v = Math.max(v, bins[j]);
          out[at + i] = v;
        }
      };
      // `count` samples picked evenly from the newest `span` of a time-domain buffer.
      const samples = (wave, count, span, out, at) => {
        const from = wave.length - span;
        for (let i = 0; i < count; i++) out[at + i] = wave[from + Math.floor((i * span) / count)];
      };
      const level = (wave) => {
        let sum = 0, peak = 0;
        for (const b of wave) { const v = (b - 128) / 128; sum += v * v; peak = Math.max(peak, Math.abs(v)); }
        return [round(peak), round(Math.sqrt(sum / wave.length))];
      };
      const base64 = (u8) => { let s = ''; for (const b of u8) s += String.fromCharCode(b); return btoa(s); };
      const PARAMS = ['cutoff', 'lpf', 'hcutoff', 'hpf', 'resonance', 'lpq', 'gain', 'velocity', 'pan', 'room', 'delay',
        'speed'];
      const midi = (v) => {
        if (typeof v.note === 'number') return v.note;
        if (typeof v.note === 'string') { const m = noteToMidi(v.note); return Number.isFinite(m) ? m : null; }
        if (typeof v.freq === 'number') return 69 + 12 * Math.log2(v.freq / 440);
        return null;
      };

      const orpheo = {
        version: VERSION,
        // Starts Strudel with the sample maps given. Resolves once audio runs and the worklets are loaded.
        async init(opts = {}) {
          if (typeof window.initStrudel !== 'function') throw new Error('the Strudel bundle is not loaded');
          const failed = [];
          live = new AudioContext();
          repl = await window.initStrudel({
            // @strudel/web 1.4.0 closes its own default audio context at start; giving it one avoids that.
            audioContext: live,
            prebake: async () => {
              const results = await Promise.allSettled((opts.samples || []).map((m) => window.samples(...[].concat(m))));
              results.forEach((r, i) => { if (r.status === 'rejected') failed.push(String([].concat(opts.samples[i])[0])); });
              if (opts.aliasBank) {
                try { await window.aliasBank(opts.aliasBank); } catch (e) { failed.push(String(opts.aliasBank)); }
              }
            },
            onEvalError: (err) => { evalError = errorOf(err); },
            onToggle: (started) => emit('toggle', { started }),
          });
          // What Strudel does on the first click: resume audio and load the worklet effects.
          await window.initAudio();
          const ctx = window.getAudioContext();
          if (ctx !== live) { live = ctx; tap = null; }
          if (ctx.state !== 'running') await ctx.resume();
          register = Pattern.prototype.p;
          Object.defineProperty(Pattern.prototype, 'p', {
            configurable: true, get: () => tagged, set: (fn) => { register = fn; },
          });
          return { version: VERSION, rate: ctx.sampleRate, state: ctx.state, failed };
        },
        // Evaluates a document. Strudel never rejects; its error comes back as the result.
        async evaluate(code) {
          evalError = null;
          ordinal = 0;
          nextLabels = [];
          nextLocs = [];
          await repl.evaluate(code, true);
          if (evalError) return { ok: false, error: evalError };
          labels = nextLabels;
          return { ok: true, labels, locs: nextLocs };
        },
        hush() { repl.stop(); return { ok: true }; },
        setCps(cps) { repl.setCps(cps); return { cps: repl.scheduler.cps }; },
        // One telemetry frame: the clock, the output levels, spectrum and waveform, the events of the current and the
        // next cycle, the source ranges sounding now, and per pattern its level, spectrum and waveform.
        frame(want = {}) {
          const s = repl.scheduler;
          const ctx = window.getAudioContext();
          const nBands = want.bands || 32, nSamples = want.samples || 128, low = 30, high = 16000;
          const out = { on: !!s.started, cps: s.cps, m: Math.round((performance.memory || {}).usedJSHeapSize / 1e5) / 10 };
          // What is heard lags the scheduler by its latency and the output's.
          const lag = (s.latency || 0) + (ctx.outputLatency || ctx.baseLatency || 0);
          const c = s.started ? s.now() - lag * s.cps : 0;
          out.c = round(c);
          if (tap) {
            const l = bytes(tap.left, 'time'), r = bytes(tap.right, 'time');
            out.l = [...level(l), ...level(r)];
            const packed = new Uint8Array(nBands + nSamples);
            bands(bytes(tap.left, 'freq'), ctx.sampleRate, nBands, low, high, packed, 0);
            const span = Math.min(l.length, Math.round(ctx.sampleRate * 0.02));
            samples(l, nSamples, span, packed, nBands);
            out.a = base64(packed);
            out.w = round((span / ctx.sampleRate) * 1000);
          }
          if (!s.started || !repl.state.pattern) return out;
          const sounds = [], events = [], ranges = [];
          const base = Math.floor(c);
          for (const h of repl.state.pattern.queryArc(base, base + 2, { _cps: s.cps })) {
            if (!h.whole || events.length >= 64) continue;
            const v = h.value && typeof h.value === 'object' ? h.value : {};
            const begin = h.whole.begin.valueOf(), end = h.whole.end.valueOf();
            const k = h.context.orpheo ?? -1;
            let si = -1;
            if (typeof v.s === 'string') { si = sounds.indexOf(v.s); if (si < 0) { si = sounds.length; sounds.push(v.s); } }
            const params = [];
            for (const p of PARAMS) if (typeof v[p] === 'number') params.push(p, round(v[p]));
            const note = midi(v);
            events.push([round(begin), round(end), k, note == null ? null : round(note), si, params]);
            if (begin <= c && c < end) for (const loc of h.context.locations || []) ranges.push([loc.start, loc.end, k]);
          }
          out.e = events;
          out.s = sounds;
          out.r = ranges.slice(0, 32);
          const taps = [];
          const analysers = strudel.analysers || {};
          for (let k = 0; k < labels.length; k++) {
            const a = analysers['orpheo' + k];
            if (!a) continue;
            const wave = bytes(a, 'time');
            const packed = new Uint8Array(nBands + nSamples);
            bands(bytes(a, 'freq'), ctx.sampleRate, nBands, low, high, packed, 0);
            samples(wave, nSamples, Math.min(wave.length, Math.round(ctx.sampleRate * 0.02)), packed, nBands);
            taps.push([k, ...level(wave), base64(packed)]);
          }
          out.p = taps;
          return out;
        },
      };
      window.orpheo = orpheo;
      emit('glue', { version: VERSION, strudel: typeof window.initStrudel === 'function' });
    })();
    """;
