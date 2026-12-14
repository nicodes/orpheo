namespace orpheo;

// Orpheo's headless core: the model, the reducer, the workspace, the engine seam and the screen. Nothing here waits,
// reads the clock or names an operating-system type; the terminal loop lives in app/.
import .src.version;
import .src.text;
import .src.cdp.cdp;
import .src.toml.toml;
import .src.engine;
import .src.telemetry;
import .src.dialect;
import .src.null_engine;
import .src.strudel_glue;
import .src.strudel;
import .src.browsers;
import .src.engines;
import .src.workspace;
import .src.blocks;
import .src.buffer;
import .src.registry;
import .src.traits;
import .src.layout;
import .src.presets;
import .src.theme;
import .src.config;
import .src.arrange;
import .src.keymap;
import .src.help;
import .src.model;
import .src.sessions;
import .src.update;
import .src.host;
import .src.view;
import .src.controls;
// The panels, one file each, drawn through `draw_panel` (view.goose).
import .src.panels.common;
import .src.panels.editor;
import .src.panels.log;
import .src.panels.file_tiles;
import .src.panels.pattern_strips;
import .src.panels.tempo;
import .src.panels.beat_bar;
import .src.panels.spectrum;
import .src.panels.mirrored_spectrum;
import .src.panels.spectrogram;
import .src.panels.scope;
import .src.panels.waveform;
import .src.panels.stereo_field;
import .src.panels.level_meters;
import .src.panels.loudness_history;
import .src.panels.piano_roll;
import .src.panels.step_grid;
import .src.panels.structure_strip;
import .src.panels.parameter_curve;
import .src.panels.events_table;
import .src.panels.cycle_radar;
import .src.panels.engine_health;
// The chart painters, generic so they can move into Loon; the gallery also uses them as a package of their own.
import .src.charts.charts;
// Hit regions and pointer gestures, generic so they can move into Loon.
import .src.pointer;
