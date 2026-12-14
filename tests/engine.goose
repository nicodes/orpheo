// The engine seam and the null engine, and finding what to evaluate.
import orpheo from "..";
import loon from "nicodes/loon@092f44da10272b4559e34f7d2a803e5a7bbef0f7";
import .support;
import os;
import std;

fn messages_have(messages: const orpheo::EngineMessage[:], texts: const u8[:], text: const u8[:]) -> bool {
    for m in messages { if find(orpheo::message_text(texts, m), text) >= 0 { return true; } }
    return false;
}

fn null_engine_lifecycle() {
    var host = orpheo::EngineHost { .. };
    let caps = orpheo::engine_caps(host);
    assert(caps.name == "null" && caps.unit == orpheo::EvalUnit.Block && caps.tempo);
    assert(caps.dialect == orpheo::Dialect.Strudel && caps.telemetry.spectrum && caps.telemetry.pattern_audio);

    var out:   orpheo::EngineMessage[>..<] = [];
    var texts: u8[>..<]                    = [];
    fn clear() { out.clear(); texts.clear(); }
    // Evaluating before the start is refused with a warning, never silently dropped.
    orpheo::engine_send(host, 0, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Block, 1, 1 }, "s(\"bd\")", out, texts);
    assert(out.len == 1 && out[0].event == orpheo::EngineEvent.Log { orpheo::LogLevel.Warning });
    clear();

    orpheo::engine_send(host, 0, orpheo::EngineRequest.Start, "", out, texts);
    assert(out[0].event == orpheo::EngineEvent.Status { orpheo::EngineStatus.Starting });
    assert(out[1].event == orpheo::EngineEvent.Version && starts_with(orpheo::message_text(texts[..], out[1]), "null "));
    assert(out[2].event == orpheo::EngineEvent.Status { orpheo::EngineStatus.Running });
    clear();

    orpheo::engine_send(host, 0, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Block, 3, 4 }, "note(\"c\")\n.slow(2)", out,
                        texts);
    assert(out.len == 1);
    assert(orpheo::message_text(texts[..], out[0]) == "eval #1 block lines 3-4 (18 bytes): note(\"c\")");
    clear();

    // A line marked @error comes back as an evaluation error on its own source line.
    orpheo::engine_send(host, 0, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Document, 1, 3 }, "a\nb @error\nc", out, texts);
    assert(out.len == 2);
    assert(out[1].event == orpheo::EngineEvent.EvalError { 2, 2 });
    clear();

    orpheo::engine_send(host, 0, orpheo::EngineRequest.Hush, "", out, texts);
    assert(messages_have(out[..], texts[..], "hush"));
    clear();

    orpheo::engine_send(host, 0, orpheo::EngineRequest.SetTempo { 140.0 }, "", out, texts);
    assert(out[0].event == orpheo::EngineEvent.Tempo { 140.0 });
    clear();
    orpheo::engine_send(host, 0, orpheo::EngineRequest.SetTempo { -1.0 }, "", out, texts);
    assert(out.len == 1 && out[0].event == orpheo::EngineEvent.Log { orpheo::LogLevel.Error });
    clear();

    // setcps and setcpm in the evaluated text set the tempo (four beats to a cycle); a commented call does not, and
    // the last call wins.
    orpheo::engine_send(host, 0, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Document, 1, 3 },
                        "setcps(1)\n// setcps(9)\nsetcpm( 30 ) s(\"bd\")", out, texts);
    var tempo = 0.0;
    for m in out { match m.event { Tempo t => { tempo = t.bpm; }, _ => {} } }
    assert(tempo == 120.0);
    clear();
    // The same tempo again is not announced again; text with no call leaves it.
    orpheo::engine_send(host, 0, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Document, 1, 2 }, "setcps(0.5)\ns(\"bd\")",
                        out, texts);
    for m in out { match m.event { Tempo => { assert(false); }, _ => {} } }
    clear();
    let _bpm, found = orpheo::null_tempo("s(\"bd\")");
    assert(!found);

    orpheo::engine_send(host, 0, orpheo::EngineRequest.Stop, "", out, texts);
    assert(out[0].event == orpheo::EngineEvent.Status { orpheo::EngineStatus.Stopped });
}

// Long engine text is kept whole up to MAX_MESSAGE_BYTES and cut on a character boundary after that.
fn long_messages() {
    var out:   orpheo::EngineMessage[>..<] = [];
    var texts: u8[>..<]                    = [];
    var long:  u8[>..]                     = [];
    for i in 1000 { long.append("abcdefghi\n"); }
    orpheo::post(out, texts, orpheo::EngineEvent.Log { orpheo::LogLevel.Info }, long[..]);
    assert(orpheo::message_text(texts[..], out[0]) == long[..]);
    var huge: u8[>..] = [];
    for i in orpheo::MAX_MESSAGE_BYTES { huge.append("é"); }
    orpheo::post(out, texts, orpheo::EngineEvent.Log { orpheo::LogLevel.Info }, huge[..]);
    let cut = orpheo::message_text(texts[..], out[1]);
    assert(cut.len <= orpheo::MAX_MESSAGE_BYTES && cut.len % 2 == 0 && cut.len > 0);
    // Two messages share one arena and keep their own text.
    assert(orpheo::message_text(texts[..], out[0]) == long[..]);
}

fn blocks() {
    let text = "a\nb\n\n  \nc\nd\ne\n\nf";
    // Line 1 and 2 form a block; the caret anywhere in it selects both lines.
    var span = orpheo::block_at(text, 0);
    assert(span.found && span.first_line == 1 && span.last_line == 2 && text[span.start..span.end] == "a\nb");
    span = orpheo::block_at(text, 3);
    assert(span.found && span.first_line == 1 && span.last_line == 2);
    // A blank line (or one of spaces) is no block.
    assert(!orpheo::block_at(text, 4).found);
    assert(!orpheo::block_at(text, 6).found);
    span = orpheo::block_at(text, 10);
    assert(span.found && span.first_line == 5 && span.last_line == 7 && text[span.start..span.end] == "c\nd\ne");
    span = orpheo::block_at(text, text.len);
    assert(span.found && span.first_line == 9 && span.last_line == 9 && text[span.start..span.end] == "f");
    assert(!orpheo::block_at("", 0).found);
    // The caret at the end of a line belongs to that line.
    span = orpheo::block_at("ab\n\ncd", 2);
    assert(span.found && span.last_line == 1);

    let whole = orpheo::whole_document("x\ny\n");
    assert(whole.first_line == 1 && whole.last_line == 2 && whole.end == 4);
    assert(orpheo::whole_document("x\ny").last_line == 2);
    assert(orpheo::line_number("x\ny\nz", 4) == 3);
}

fn key_table() {
    fn command(event: loon_terminal::Event, editing: bool = true) -> orpheo::Command {
        return match event { Key k => orpheo::command_for(k.key, editing), _ => orpheo::Command.None };
    }
    let enter = loon_terminal::KeyCode.Enter;
    assert(command(check::key(enter, 0, true)) == orpheo::Command.Evaluate);
    assert(command(check::key(enter, 0, false, true)) == orpheo::Command.Evaluate);
    assert(command(check::ctrl('j')) == orpheo::Command.Evaluate);
    assert(command(check::key(enter, 0, true, false, true)) == orpheo::Command.EvaluateDocument);
    assert(command(check::function(5)) == orpheo::Command.EvaluateDocument);
    assert(command(check::ctrl('.')) == orpheo::Command.Hush);
    assert(command(check::key(loon_terminal::KeyCode.Character, '.', false, true)) == orpheo::Command.Hush);
    assert(command(check::ctrl('s')) == orpheo::Command.Save);
    assert(command(check::ctrl('S')) == orpheo::Command.Save);
    assert(command(check::ctrl('q')) == orpheo::Command.Quit);
    assert(command(check::function(2)) == orpheo::Command.ToggleEngine);
    assert(command(check::function(3)) == orpheo::Command.CycleLayout);
    assert(command(check::ctrl('f')) == orpheo::Command.Find);
    // Tab and Shift+Tab indent and dedent in the editor, and move the focus outside it.
    assert(command(check::tab()) == orpheo::Command.None);
    assert(command(check::key(loon_terminal::KeyCode.Tab, 0, false, false, true)) == orpheo::Command.None);
    assert(command(check::tab(), false) == orpheo::Command.FocusNext);
    assert(command(check::key(loon_terminal::KeyCode.Tab, 0, false, false, true), false) == orpheo::Command.FocusPrevious);
    // The editor's own keys are never taken by the table: undo, redo, copy, cut, paste, select all, comment.
    for c in ['z', 'y', 'c', 'x', 'v', 'a', '/', '_'] { assert(command(check::ctrl(c)) == orpheo::Command.None); }
    // While typing, plain keys belong to the editor, and Escape leaves it.
    assert(command(check::enter()) == orpheo::Command.None);
    assert(command(check::char('.')) == orpheo::Command.None);
    assert(command(check::char('s')) == orpheo::Command.None);
    assert(command(check::char('m')) == orpheo::Command.None);
    assert(command(check::right()) == orpheo::Command.None);
    assert(command(check::escape()) == orpheo::Command.LeaveEditor);
    // Mute and solo have Alt fallbacks there; Alt+digit mutes a pattern by number.
    assert(command(check::alt('m')) == orpheo::Command.Mute);
    assert(command(check::alt('s')) == orpheo::Command.Solo);
    assert(command(check::alt('3')) == orpheo::Command.MuteNumber);
    assert(command(check::key(loon_terminal::KeyCode.Right, 0, false, true)) == orpheo::Command.NextPattern);
    // Outside the editor the plain keys navigate.
    assert(command(check::enter(), false) == orpheo::Command.ZoomIn);
    assert(command(check::escape(), false) == orpheo::Command.ZoomOut);
    assert(command(check::right(), false) == orpheo::Command.NextPattern);
    assert(command(check::left(), false) == orpheo::Command.PreviousPattern);
    assert(command(check::char('m'), false) == orpheo::Command.Mute);
    assert(command(check::char('S'), false) == orpheo::Command.Solo);
    assert(command(check::char('h'), false) == orpheo::Command.HidePanel);
    assert(command(check::char('u'), false) == orpheo::Command.ShowPanels);
    // Every hint names a command some binding runs, or is one of the editor's own keys (None).
    for help in orpheo::KEY_HELP {
        var bound = help.command == orpheo::Command.None;
        for b in orpheo::BINDINGS { if b.command == help.command { bound = true; } }
        assert(bound);
    }
    // A key release runs nothing.
    let release = loon_terminal::Key { code: enter, modifiers: loon_terminal::Modifiers { control: true, .. },
                                       action: loon_terminal::KeyAction.Release, .. };
    assert(orpheo::command_for(release) == orpheo::Command.None);
}

// The null engine taps each labelled pattern: its own spectrum, samples and levels, summed into the mix. Muted patterns
// have no tap; the taps differ with the patterns' content.
fn null_taps() {
    var engine = orpheo::NullEngine { .. };
    var out:   orpheo::EngineMessage[>..<] = [];
    var texts: u8[>..<]                    = [];
    orpheo::null_handle(engine, orpheo::EngineRequest.Start, "", out, texts);
    let text = "$: s(\"bd sd\")\n\nbass: note(\"c2 e2\")\n\n_$: s(\"hh\")\n";
    orpheo::null_handle(engine, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Document, 1, 5 }, text, out, texts);
    var frame = orpheo::TelemetryFrame { .. };
    assert(orpheo::null_telemetry(engine, 1000000000, frame));
    // Ten milliseconds into the first step of both patterns.
    assert(orpheo::null_telemetry(engine, 1010000000, frame));
    assert(frame.running && frame.taps.len == 2);
    assert(frame.taps[0].pattern_line == 1 && frame.taps[1].pattern_line == 3);
    let drums = frame.taps[0];
    let bass = frame.taps[1];
    assert(drums.rms > 0.01 && bass.rms > 0.01 && drums.peak >= drums.rms);
    // Different content, different sound: the bass is lowest in the spectrum, the drums spread wider.
    var differ = 0.0;
    for b in orpheo::MAX_BANDS {
        differ += abs(drums.bands[b] - bass.bands[b]);
        // The mix holds at least as much energy in every band as either pattern.
        assert(frame.bands[b] + 0.0001 >= drums.bands[b] && frame.bands[b] + 0.0001 >= bass.bands[b]);
    }
    assert(differ > 0.5);
    var samples_differ = false;
    for i in orpheo::MAX_SAMPLES { if drums.samples[i] != bass.samples[i] { samples_differ = true; } }
    assert(samples_differ);
    // Deterministic: the same time gives the same taps.
    var again = orpheo::TelemetryFrame { .. };
    assert(orpheo::null_telemetry(engine, 1010000000, again));
    assert(again.taps.len == 2 && again.taps[1].rms == bass.rms && again.taps[0].bands[3] == drums.bands[3]);
}

fn main() {
    null_engine_lifecycle();
    null_taps();
    long_messages();
    blocks();
    key_table();
    print("engine: ok");
}
