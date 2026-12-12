namespace charts;

// Chart painters: pure functions that draw plain data into an area of a Loon frame. They know nothing of where the
// data comes from; time is passed in. Nothing here waits, reads the clock or touches the terminal.
import .scale;
import .common;
import .bars;
import .trace;
import .heat;
import .meter;
import .blocks;
import .polar;
import .scatter;
import .history;
import .digits;
