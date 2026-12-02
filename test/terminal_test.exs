defmodule Lepton.Apps.TerminalTest do
  use ExUnit.Case

  alias Lepton.Apps.Terminal

  test "script gets a shell that's a program on disk: Lepton's own (/bin/lsh) isn't one, so /bin/sh" do
    on_disk = &(&1 in ["/bin/sh", "/opt/bash"])
    assert Terminal.script_shell(%{"SHELL" => "/bin/lsh", "HOME" => "/h"}, on_disk) == %{"SHELL" => "/bin/sh", "HOME" => "/h"}
    assert Terminal.script_shell(%{"SHELL" => "/opt/bash"}, on_disk) == %{"SHELL" => "/opt/bash"}
    assert Terminal.script_shell(%{}, on_disk) == %{"SHELL" => "/bin/sh"}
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
