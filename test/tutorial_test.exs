defmodule Lepton.TutorialTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  # Every command the tutorial suggests must work as shown, with colour on
  # and the user's dotfiles loaded, just as a new user would run it.
  @tag :dotfiles
  test "every suggested command runs successfully" do
    home = scratch_home()
    # Service logs and state go somewhere disposable.
    System.put_env("LEPTON_STATE_DIR", tmp_dir("tutorial-state"))
    on_exit(fn -> System.delete_env("LEPTON_STATE_DIR") end)

    for {title, _text, cmd} <- Lepton.Tutorial.lessons(home), cmd != nil, runnable?(cmd) do
      {out, status} =
        Lepton.Shell.run_capture("{ " <> cmd <> "; } 2>&1",
          cwd: home,
          env: %{"HOME" => home, "PATH" => "/bin", "USER" => "root"},
          rc: true
        )

      assert status == 0, "lesson #{inspect(title)}: `#{cmd}` exited #{status}:\n#{out}"
      refute out =~ ~r/: (argument error|command not found)/, "lesson #{inspect(title)}: `#{cmd}`:\n#{out}"
    end
  end

  test "the pipes lesson finds git in the command list" do
    {out, 0} = sh("help | grep -i git | head -5", color: true)
    assert out =~ ~r/^\s+git\s/m
  end

  # It takes the screen over until you leave it, so nothing comes after it.
  test "the last step, here and in the site's tutorial, is the desktop: classic" do
    cmds = for {_, _, cmd} <- Lepton.Tutorial.lessons(dotfiles_home()), do: cmd
    assert List.last(cmds) == "classic" and Enum.count(cmds, &(&1 == "classic")) == 1

    # (the guides aren't on the ISO)
    for guide <- ["docs/tutorial.md" | Path.wildcard("docs/tutorial/*.md")], {:ok, text} <- [File.read(guide)] do
      blocks = Regex.scan(~r/^```sh\n(.*?)^```/ms, text, capture: :all_but_first) |> List.flatten()
      assert List.last(blocks) == "classic\n" and Enum.count(blocks, &(&1 =~ ~r/^\s*classic\b/m)) == 1
    end
  end

  # Network configuration only exists on a real Lepton system.
  defp runnable?("ip " <> _), do: Lepton.Sys.native?()
  # (the desktop takes the display until someone quits it)
  defp runnable?("classic"), do: false
  defp runnable?(_), do: true

  # The lessons write to ~/tutorial and create a git repository, so run them
  # in a throwaway home holding just the dotfiles.
  defp scratch_home do
    home = tmp_dir("tutorial-home")
    src = dotfiles_home()

    for f <- ~w(.zshrc .gitconfig .gitignore .tmux.conf .tmux.linux.conf .spacemacs .spacemacs.d .config .iex.exs),
        File.exists?(Path.join(src, f)) do
      File.cp_r!(Path.join(src, f), Path.join(home, f))
    end

    home
  end
end
