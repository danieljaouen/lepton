defmodule Lepton.UserVMTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.UserVM

  test "the command: the image's Erlang with Elixir's command line; iex with its shell" do
    root = tmp_dir("uvmroot")
    File.mkdir_p!(Path.join(root, "erts-17.1/bin"))
    File.write!(Path.join(root, "erts-17.1/bin/erlexec"), "")
    {exe, argv, env} = UserVM.command(:elixir, ["-e", "IO.puts 1"], root)
    assert exe == Path.join(root, "erts-17.1/bin/erlexec")
    # (each lpm package's code: -pa DIR, before the boot script)
    packages = Enum.flat_map(UserVM.package_dirs(), &["-pa", &1])
    assert argv == ["+Bd", "+fnu", "-noshell"] ++ packages ++ ["-boot", Path.join(root, "bin/start_clean"), "-s", "elixir", "start_cli", "-extra", "-e", "IO.puts 1"]
    assert env["ROOTDIR"] == root and env["BINDIR"] == Path.join(root, "erts-17.1/bin")
    {_, argv, _} = UserVM.command(:iex, [], root)
    assert ["-user", "elixir"] -- argv == [] and List.last(argv) == "+iex"
    assert UserVM.command(:elixir, [], tmp_dir("uvmnone")) == nil
    # root (and the tests' shell) keep Lepton's own
    refute UserVM.separate?(%Lepton.Ctx{user: "root"})
    refute UserVM.separate?(%Lepton.Ctx{user: nil})
  end

  # Gives `lines`, then nothing more without ever ending.
  defp never_ending_input(lines) do
    receive do
      {:io_request, from, ref, req} when elem(req, 0) in [:get_line, :get_chars] ->
        case lines do
          [l | rest] ->
            send(from, {:io_reply, ref, l})
            never_ending_input(rest)

          [] ->
            never_ending_input([])
        end

      {:io_request, from, ref, _} ->
        send(from, {:io_reply, ref, {:error, :request}})
        never_ending_input(lines)
    end
  end

  # Inside Lepton: a user's Elixir runs as that user, in a VM of its own;
  # root's stays in Lepton's, with Lepton's modules.
  @tag :native
  test "elixir and .exs scripts run as the user who runs them, not as root" do
    home = "/home/uvmtest"
    assert {_, 0} = sh("useradd --password-stdin uvmtest", stdin: elem(StringIO.open("secret12\n"), 1))

    try do
      # (the uid the kernel says the VM runs as)
      who = ~S|IO.puts(Enum.at(Regex.run(~r/Uid:\s+(\d+)/, File.read!("/proc/self/status")), 1))|
      File.write!(Path.join(home, "who.exs"), who <> "\n")
      uid = Lepton.Users.get("uvmtest").uid
      as_user = [user: "uvmtest", home: home, cwd: home, env: %{"HOME" => home, "USER" => "uvmtest"}]
      assert {out, 0} = sh("elixir -e '#{who}'", as_user)
      assert String.trim(out) == Integer.to_string(uid)
      assert {out, 0} = sh("elixir who.exs", as_user)
      assert String.trim(out) == Integer.to_string(uid)
      # what root may and the user may not: the kernel says so now
      assert {out, s} = sh("elixir -e 'File.write!(\"/etc/uvm-test\", \"x\")' 2>&1", as_user)
      assert s != 0 and out =~ "permission denied" and not File.exists?("/etc/uvm-test")
      assert {"3\n", 0} = sh("echo 'IO.puts(1 + 2)' > t.exs && elixir t.exs", as_user)
      # An input that stays open (a pipe its writer never closes) doesn't
      # keep elixir from starting: it reads what has come.
      open_input = spawn(fn -> never_ending_input(["piped\n"]) end)
      task = Task.async(fn -> sh(~S|elixir -e 'IO.puts(String.upcase(IO.gets("")))'|, Keyword.put(as_user, :stdin, open_input)) end)
      assert {"PIPED\n\n", 0} = Task.await(task, 30_000)
      # iex -S mix: a project's code in IEx, as the user
      File.mkdir_p!(Path.join(home, "hi/lib"))
      File.write!(Path.join(home, "hi/mix.exs"), "defmodule Hi.MixProject do\n  use Mix.Project\n  def project, do: [app: :hi, version: \"0.1.0\", deps: []]\nend\n")
      File.write!(Path.join(home, "hi/lib/hi.ex"), "defmodule Hi do\n  def hi, do: \"hi from the project\"\nend\n")
      sh("chown -R uvmtest:uvmtest #{home}/hi")
      assert {out, _} = sh("printf 'IO.puts(Hi.hi())\\nSystem.halt(0)\\n' | iex -S mix", Keyword.put(as_user, :cwd, Path.join(home, "hi")))
      assert out =~ "hi from the project"
      # root's elixir: Lepton's VM (its modules there)
      assert {"true\n", 0} = sh("elixir -e 'IO.puts(Code.ensure_loaded?(Lepton.Shell) and Process.whereis(Lepton.Proc) != nil)'")
    after
      sh("userdel -r uvmtest")
    end
  end
end
