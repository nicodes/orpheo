// The engine seam and the null engine, and finding what to evaluate.
import orpheo from "..";
import loon from "nicodes/loon@v0.4.0";
import .support;
import os;
import std;

fn messages_have(messages: const orpheo::EngineMessage[:], text: const u8[:]) -> bool {
    for m in messages { if find(m.text[..], text) >= 0 { return true; } }
    return false;
}

fn null_engine_lifecycle() {
    var host = orpheo::EngineHost { .. };
    let caps = orpheo::engine_caps(host);
    assert(caps.name == "null" && caps.unit == orpheo::EvalUnit.Block && caps.tempo);

    var out: orpheo::EngineMessage[>..<] = [];
    // Evaluating before the start is refused with a warning, never silently dropped.
    orpheo::engine_send(host, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Block, 1, 1 }, "s(\"bd\")", out);
    assert(out.len == 1 && out[0].event == orpheo::EngineEvent.Log { orpheo::LogLevel.Warning });
    out.clear();

    orpheo::engine_send(host, orpheo::EngineRequest.Start, "", out);
    assert(out[0].event == orpheo::EngineEvent.Status { orpheo::EngineStatus.Starting });
    assert(out[1].event == orpheo::EngineEvent.Version && starts_with(out[1].text[..], "null "));
    assert(out[2].event == orpheo::EngineEvent.Status { orpheo::EngineStatus.Running });
    out.clear();

    orpheo::engine_send(host, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Block, 3, 4 }, "note(\"c\")\n.slow(2)", out);
    assert(out.len == 1);
    assert(out[0].text == "eval #1 block lines 3-4 (18 bytes): note(\"c\")");
    out.clear();

    // A line marked @error comes back as an evaluation error on its own source line.
    orpheo::engine_send(host, orpheo::EngineRequest.Evaluate { orpheo::EvalUnit.Document, 1, 3 }, "a\nb @error\nc", out);
    assert(out.len == 2);
    assert(out[1].event == orpheo::EngineEvent.EvalError { 2, 2 });
    out.clear();

    orpheo::engine_send(host, orpheo::EngineRequest.Hush, "", out);
    assert(messages_have(out[..], "hush"));
    out.clear();

    orpheo::engine_send(host, orpheo::EngineRequest.SetTempo { 140.0 }, "", out);
    assert(out[0].event == orpheo::EngineEvent.Tempo { 140.0 });
    out.clear();
    orpheo::engine_send(host, orpheo::EngineRequest.SetTempo { -1.0 }, "", out);
    assert(out.len == 1 && out[0].event == orpheo::EngineEvent.Log { orpheo::LogLevel.Error });
    out.clear();

    orpheo::engine_send(host, orpheo::EngineRequest.Stop, "", out);
    assert(out[0].event == orpheo::EngineEvent.Status { orpheo::EngineStatus.Stopped });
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
    fn command(event: loon_terminal::Event) -> orpheo::Command {
        return match event { Key k => orpheo::command_for(k.key), _ => orpheo::Command.None };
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
    assert(command(check::key(loon_terminal::KeyCode.Tab)) == orpheo::Command.FocusNext);
    assert(command(check::key(loon_terminal::KeyCode.Tab, 0, false, false, true)) == orpheo::Command.FocusPrevious);
    // Plain keys belong to the focused part.
    assert(command(check::enter()) == orpheo::Command.None);
    assert(command(check::char('.')) == orpheo::Command.None);
    assert(command(check::char('s')) == orpheo::Command.None);
    // A key release runs nothing.
    let release = loon_terminal::Key { code: enter, modifiers: loon_terminal::Modifiers { control: true, .. },
                                       action: loon_terminal::KeyAction.Release, .. };
    assert(orpheo::command_for(release) == orpheo::Command.None);
}

fn main() {
    null_engine_lifecycle();
    blocks();
    key_table();
    print("engine: ok");
}
