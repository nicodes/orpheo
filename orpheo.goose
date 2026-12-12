namespace orpheo;

// Orpheo's headless core: the model, the reducer, the workspace, the engine seam and the screen. Nothing here waits,
// reads the clock or names an operating-system type; the terminal loop lives in app/.
import .src.version;
import .src.text;
import .src.engine;
import .src.null_engine;
import .src.engines;
import .src.workspace;
import .src.blocks;
import .src.buffer;
import .src.keymap;
import .src.model;
import .src.update;
import .src.host;
import .src.view;
// The chart painters, generic so they can move into Loon; the gallery also uses them as a package of their own.
import .src.charts.charts;
