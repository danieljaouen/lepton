defmodule Lepton.SystemdModeTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Editor
  alias Lepton.Editor.{Buffer, Systemd}
  alias Lepton.Services.Unit

  defp editor(text, name \\ "hello.service") do
    dir = tmp_dir("systemdmode")
    path = Path.join(dir, name)
    File.write!(path, text)
    ctx = %Lepton.Ctx{cwd: dir, env: %{"XDG_STATE_HOME" => tmp_dir("lestate"), "HOME" => dotfiles_home()}, tty: nil}
    {Editor.init([path], ctx), path}
  end

  defp keys(st, list), do: Enum.reduce(list, st, &Editor.handle_key(&2, &1))
  defp typed(text), do: text |> String.graphemes() |> Enum.map(&if(&1 == " ", do: "SPC", else: &1))
  defp text(st), do: Buffer.text(Editor.buf(st))
  defp buffer(text), do: Buffer.new("x.service", text)

  test "unit files open in systemd mode; every directive listed is one Lepton reads" do
    for name <- ~w(web.service backup.timer net.socket multi-user.target), do: assert(Buffer.mode_for(name) == "Systemd")
    assert Buffer.mode_for("notes.txt") == "Text"

    # (a unit with each of them: none ignored)
    lines = for {s, k, _} <- Unit.directives(), do: {s, "#{k}=#{if k == "Restart", do: "always", else: if(k =~ ~r/Sec$/, do: "1", else: "x")}"}
    text = lines |> Enum.chunk_by(&elem(&1, 0)) |> Enum.map_join(fn [{s, _} | _] = ls -> "[#{s}]\n" <> Enum.map_join(ls, &(elem(&1, 1) <> "\n")) end)
    assert {:ok, %{ignored: []}} = Unit.parse("all", "/x/all.service", String.replace(text, "Environment=x", "Environment=A=1"))
  end

  test "completion: directives of the section the cursor is in, sections after [, values" do
    b = buffer("[Unit]\nDes\n[Service]\nRe\nRestart=on\n[Se\nAfter=net\nWants=web d\nExecStart=ls\n")
    assert Systemd.completions(b, 1, 3) == {"Des", ["Description="]}
    # (Requires= is [Unit]'s: not offered in [Service])
    assert Systemd.completions(b, 3, 2) == {"Re", ["Restart=", "RestartSec="]}
    assert Systemd.completions(b, 4, 10) == {"on", ["on-failure"]}
    assert Systemd.completions(b, 5, 3) == {"Se", ["Service]"]}
    services = fn -> ~w(docker db) end
    assert Systemd.completions(b, 6, 9, services) == {"net", ["network-online.target"]}
    assert Systemd.completions(b, 7, 11, services) == {"d", ["docker", "db"]}
    assert Systemd.completions(b, 8, 12, services) == nil

    # In le: typed at a line's start, the popup; TAB takes the first.
    {st, _} = editor("[Service]\n")
    st = keys(st, ["G", "o" | typed("ExecS")])
    assert st.completion.items == ["ExecStart="]
    st = keys(st, ["TAB" | typed("ls")] ++ ["ESC"])
    assert text(st) == "[Service]\nExecStart=ls\n"
  end

  test "SPC m h o: what the directive under the cursor does; SPC m h d: all of them" do
    {st, _} = editor("[Service]\nExecStart=ls\nType=simple\n")
    st = keys(st, ["j", "SPC", "m", "h", "o"])
    assert st.message =~ "[Service] ExecStart=: the command the service runs"
    st = keys(st, ["j", "SPC", "m", "h", "o"])
    assert st.message =~ "Type=: systemd's, which Lepton ignores"
    st = keys(st, ["g", "g", "SPC", "m", "h", "o"])
    assert st.message =~ "[Service]: ExecStart=, Restart="

    st = keys(st, ["SPC", "m", "h", "d"])
    assert Editor.buf(st).name == "*systemd directives*"
    assert text(st) =~ "[Unit]\n  Description=" and text(st) =~ "  TimeoutStopSec=\n      seconds svc stop gives it"

    # Elsewhere, it says so.
    {st, _} = editor("hello\n", "notes.txt")
    assert keys(st, ["SPC", "m", "h", "o"]).message =~ "Not a unit file"
  end

  test "saving checks the file as Lepton reads it: what's wrong, and what it ignores" do
    {st, path} = editor("[Service]\nExecStart=ls\n")
    st = keys(st, ["G", "O" | typed("Type=simple")] ++ ["ESC", "SPC", "f", "s"])
    assert File.read!(path) =~ "Type=simple"
    assert st.message =~ "hello.service: OK; Lepton ignores Type= (line 2)" and not st.message_error

    st = keys(st, ["G", "O" | typed("Restart=sometimes")] ++ ["ESC", "SPC", "f", "s"])
    assert st.message =~ "but line 3: Restart= must be no, on-failure or always" and st.message_error

    {st, _} = editor("[Unit]\nDescription=x\n")
    assert keys(st, ["SPC", "f", "s"]).message =~ "hello.service: ExecStart= is required"
    {st, _} = editor("[Timer]\nOnCalendar=daily\n", "backup.timer")
    assert keys(st, ["SPC", "f", "s"]).message =~ "Lepton runs services (.service files) only"
  end

  test "highlighting: sections, comments, Lepton's directives apart from systemd's others, values" do
    hl = &Lepton.Editor.Syntax.highlight(&1, "Systemd", nil, 0, false)
    assert hl.("[Service]") =~ "38;5;208;1m[Service]"
    assert hl.("# a note") =~ "38;5;242m# a note"
    assert hl.("; another") =~ "38;5;242m; another"
    assert hl.("ExecStart=ls %n") =~ "38;5;197mExecStart"
    assert hl.("ExecStart=ls %n") =~ "38;5;81m%n"
    assert hl.("Type=simple") =~ "38;5;148mType"
    assert hl.("Restart=always") =~ ~r/\d+mRestart.*always/
  end
end
