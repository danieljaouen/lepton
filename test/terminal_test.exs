defmodule Lepton.Apps.TerminalTest do
  use ExUnit.Case

  alias Lepton.Apps.Terminal

  test "script gets a shell that's a program on disk: Lepton's own (/bin/lsh) isn't one, so /bin/sh" do
    on_disk = &(&1 in ["/bin/sh", "/opt/bash"])
    assert Terminal.script_shell(%{"SHELL" => "/bin/lsh", "HOME" => "/h"}, on_disk) == %{"SHELL" => "/bin/sh", "HOME" => "/h"}
    assert Terminal.script_shell(%{"SHELL" => "/opt/bash"}, on_disk) == %{"SHELL" => "/opt/bash"}
    assert Terminal.script_shell(%{}, on_disk) == %{"SHELL" => "/bin/sh"}
  end

  # An input that gives `lines` and then never ends (a pipe its writer
  # keeps open: Claude Code's bash, `tail -f`).
  defp open_input(lines) do
    spawn(fn -> serve_input(lines) end)
  end

  defp serve_input(lines) do
    receive do
      {:io_request, from, ref, req} when elem(req, 0) in [:get_line, :get_chars] ->
        case lines do
          [l | rest] ->
            send(from, {:io_reply, ref, l})
            serve_input(rest)

          [] ->
            # (no reply: the input stays open)
            serve_input([])
        end

      {:io_request, from, ref, _} ->
        send(from, {:io_reply, ref, {:error, :request}})
        serve_input(lines)
    end
  end

  defp batch(argv, stdin) do
    {:ok, out} = StringIO.open("")
    ctx = %Lepton.Ctx{cwd: System.tmp_dir!(), stdin: stdin, stdout: out, stderr: out, env: %{"PATH" => "/usr/bin:/bin"}}
    status = Terminal.batch(argv, ctx, nil, ctx.env)
    {StringIO.flush(out), status}
  end

  test "on a pipe: the program starts at once and reads the input as it comes, even if it never ends" do
    # (it used to read all the input first: an input that never ended never started the program)
    task = Task.async(fn -> batch(["sh", "-c", "echo started; read l; echo \"got $l\""], open_input(["one\n"])) end)
    assert {"started\ngot one\n", 0} = Task.await(task, 10_000)

    # The end of the input is the program's end of file.
    {:ok, all} = StringIO.open("a\nb\nc\n")
    assert {"3\n", 0} = batch(["sh", "-c", "n=0; while read l; do n=$((n + 1)); done; echo $n"], all)

    # A program that stops reading early doesn't leave anything waiting.
    {:ok, big} = StringIO.open(String.duplicate("line\n", 50_000))
    assert {"line\n", 0} = batch(["sh", "-c", "read l; echo $l"], big)

    # One that never opens its input (it fails before) doesn't either.
    task = Task.async(fn -> batch(["/nonexistent/program"], open_input(["x\n"])) end)
    assert {_, status} = Task.await(task, 10_000)
    assert status != 0

    # No pipe left behind in the temporary folder.
    assert Path.wildcard(Path.join(System.tmp_dir!(), "lepton-in-#{System.pid()}-*")) == []
  end

  # The image's util-linux script, as an app's command runs under it on a terminal.
  @tag :native
  test "script runs the command through $SHELL: with lsh's it can't, with the one given it does" do
    script = Lepton.Chroot.script()
    assert script, "no script in the image"
    argv = ["-q", "-e", "-c", "echo ran-it", "/dev/null"]

    {out, status} = System.cmd(script, argv, env: [{"SHELL", "/bin/lsh"}], stderr_to_stdout: true)
    assert status != 0 and out =~ "/bin/lsh"

    env = Terminal.script_shell(%{"SHELL" => "/bin/lsh"})
    {out, 0} = System.cmd(script, argv, env: Enum.to_list(env), stderr_to_stdout: true)
    assert out =~ "ran-it"
  end
end
