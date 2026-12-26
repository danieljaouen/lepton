defmodule Lepton.BridgeTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  @client Path.expand("rootfs/usr/bin/lepton")

  # The client is an escript: the image's Erlang on Lepton, the build machine's here.
  defp lepton(path, args, opts \\ []) do
    escript = System.find_executable("escript") || "/usr/bin/escript"
    client = if File.exists?(@client), do: @client, else: "/usr/bin/lepton"
    System.cmd(escript, [client | args], [env: [{"LEPTON_BRIDGE", path}], stderr_to_stdout: true] ++ opts)
  end

  setup do
    dir = tmp_dir("bridge")
    path = Path.join([dir, "1000", "socket"])
    user = Lepton.Users.get("root")
    {:ok, acceptor} = Lepton.Bridge.listen_at(path, user)
    on_exit(fn -> Process.exit(acceptor, :kill) end)
    %{path: path, dir: dir}
  end

  test "a native program runs Lepton's commands, with their output and status", %{path: path, dir: dir} do
    assert {"hello world\n", 0} = lepton(path, ["echo", "hello world"], cd: dir)
    assert {"it's\n", 0} = lepton(path, ["echo", "it's"])
    {out, 0} = lepton(path, ["pwd"], cd: dir)
    # (macOS resolves /var to /private/var)
    assert String.ends_with?(String.trim(out), Path.basename(dir))
    assert {_, 3} = lepton(path, ["-c", "exit 3"])
    {out, 127} = lepton(path, ["no-such-command"])
    assert out =~ "command not found"
  end

  test "arguments, the directory and the environment that aren't ASCII arrive as they were, whatever the locale", %{path: path, dir: dir} do
    sub = Path.join(dir, "café")
    File.mkdir_p!(sub)

    for locale <- ["C", "C.UTF-8"] do
      env = [{"LC_ALL", locale}, {"LANG", locale}]
      assert {"a — b ✓\n", 0} = lepton(path, ["echo", "a — b ✓"], env: [{"LEPTON_BRIDGE", path} | env])
      assert {"x\n", 0} = lepton(path, ["-c", "echo 'a — b' | sed 's/a — b/x/'"], env: [{"LEPTON_BRIDGE", path} | env])
      # (the shell sets it: the test's own VM may not pass such a value on)
      escript = System.find_executable("escript") || "/usr/bin/escript"
      set = "GREETING=$(printf 'h\\303\\251llo \\342\\234\\223') exec #{escript} #{if File.exists?(@client), do: @client, else: "/usr/bin/lepton"} -c 'echo $GREETING'"
      assert {"héllo ✓\n", 0} = System.cmd("/bin/sh", ["-c", set], env: [{"LEPTON_BRIDGE", path} | env])
      {out, 0} = lepton(path, ["pwd"], cd: sub, env: [{"LEPTON_BRIDGE", path} | env])
      assert String.ends_with?(String.trim(out), "café"), inspect({locale, out})
    end
  end

  test "a command line, and input sent with -i", %{path: path} do
    assert {"a\nb\n", 0} = lepton(path, ["-c", "echo a; echo b | grep b"])
    escript = System.find_executable("escript") || "/usr/bin/escript"
    client = if File.exists?(@client), do: @client, else: "/usr/bin/lepton"
    {out, 0} = System.cmd("/bin/sh", ["-c", "printf 'one\\ntwo\\nthree\\n' | #{escript} #{client} -i grep t"], env: [{"LEPTON_BRIDGE", path}])
    assert out == "two\nthree\n"
  end

  test "standard input goes along on its own (not with -n), and the environment too, but what's native", %{path: path} do
    escript = System.find_executable("escript") || "/usr/bin/escript"
    client = if File.exists?(@client), do: @client, else: "/usr/bin/lepton"
    run = fn cmd, env -> System.cmd("/bin/sh", ["-c", cmd], env: [{"LEPTON_BRIDGE", path} | env], stderr_to_stdout: true) end
    assert {"two\nthree\n", 0} = run.("printf 'one\\ntwo\\nthree\\n' | #{escript} #{client} grep t", [])
    assert {"      3\n", 0} = run.("printf 'a\\nb\\nc\\n' | #{escript} #{client} wc -l", [])
    assert {"      0\n", 0} = run.("printf 'a\\nb\\n' | #{escript} #{client} -n wc -l", [])
    # (from /dev/null: an empty input, at once)
    assert {"      0\n", 0} = run.("#{escript} #{client} wc -l < /dev/null", [])

    {out, 0} = run.("#{escript} #{client} -c 'echo $GH_TOKEN $MY_SETTING $HOME $PATH'", [{"GH_TOKEN", "t0k"}, {"MY_SETTING", "a b"}, {"PATH", "/native/bin:" <> System.get_env("PATH")}, {"HOME", "/native/home"}])
    [token, a, b, home, lsh_path] = String.split(String.trim(out), " ")
    assert {token, a, b} == {"t0k", "a", "b"}
    assert home == Lepton.Users.get("root").home
    assert lsh_path == "/usr/local/bin:/usr/bin:/bin"
  end

  test "a reader that stops early (lepton ... | head): lepton stops quietly", %{path: path} do
    escript = System.find_executable("escript") || "/usr/bin/escript"
    client = if File.exists?(@client), do: @client, else: "/usr/bin/lepton"
    {out, 0} = System.cmd("/bin/sh", ["-c", "#{escript} #{client} seq 1 200000 | { read a; read b; echo $a; echo $b; }"], env: [{"LEPTON_BRIDGE", path}], stderr_to_stdout: true)
    assert out == "1\n2\n"
  end

  test "without Lepton, it says so" do
    {out, 1} = lepton("/nonexistent/socket", ["echo", "x"])
    assert out =~ "can't reach Lepton"
  end

  test "at Lepton's prompt, lepton runs the command itself" do
    assert {"hi\n", 0} = sh("lepton echo hi")
    assert {"x\n", 0} = sh("lepton -c 'echo x'")
    assert {"t\n", 0} = sh("lepton -t echo t")
  end

  # The protocol itself: a request, then the frames until the status.
  defp request(path, req) do
    {:ok, s} = :gen_tcp.connect({:local, String.to_charlist(path)}, 0, [:binary, packet: 4, active: false])
    :ok = :gen_tcp.send(s, :erlang.term_to_binary(req))
    collect(s, "")
  end

  defp collect(s, out) do
    {:ok, frame} = :gen_tcp.recv(s, 0, 10_000)

    case :erlang.binary_to_term(frame) do
      {:out, _, data} -> collect(s, out <> data)
      {:exit, status} -> {out, status}
    end
  end

  # Killing `lepton httpd` left httpd serving: only the shell was stopped,
  # and with no input sent, the client's going wasn't noticed at all.
  test "when the client goes away, the command stops, and what it started too", %{path: path, dir: dir} do
    for {line, stdin?, cmds} <- [{"sleep 41", false, ["sleep 41"]}, {"sleep 42 & sleep 43", true, ["sleep 42", "sleep 43"]}] do
      {:ok, s} = :gen_tcp.connect({:local, String.to_charlist(path)}, 0, [:binary, packet: 4, active: false])
      :ok = :gen_tcp.send(s, :erlang.term_to_binary({:run, line, dir, stdin?, %{}}))
      running = fn -> Enum.filter(Lepton.Proc.list(), &(&1.cmd in cmds)) end
      assert wait_until(fn -> Enum.count(running.(), &(&1.cmd == List.last(cmds))) >= 1 and (cmds == ["sleep 41"] or Enum.any?(running.(), &(&1.cmd == "sleep 42"))) end)
      :gen_tcp.close(s)
      assert wait_until(fn -> running.() == [] end), "#{line}: still running: #{inspect(Enum.map(running.(), & &1.cmd))}"
    end
  end

  defp wait_until(fun, tries \\ 60) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(50); wait_until(fun, tries - 1)
    end
  end

  test "-t: off a terminal, or on one that isn't Lepton's, it says so", %{path: path} do
    {out, 1} = lepton(path, ["-t", "echo", "x"])
    assert out =~ "-t: not on a terminal"
    {out, 1} = request(path, {:run, "echo x", "/", false, %{}, %{tty: "/dev/pts/999"}})
    assert out =~ "/dev/pts/999 isn't a terminal of Lepton's"
  end

  # The whole way: a native program on a Lepton terminal (through script,
  # as Claude Code runs) runs `lepton -t`; the command writes on Lepton's
  # terminal; given back, the keys go to the program again, and a
  # terminal's answer (OSC 11) reaches it as it came.
  @tag :native
  test "-t from a program under script: the terminal is lent, then given back", %{path: path, dir: dir} do
    script = Lepton.Chroot.script()
    escript = System.find_executable("escript") || "/usr/bin/escript"
    client = if File.exists?(@client), do: @client, else: "/usr/bin/lepton"
    typed = Path.join(dir, "typed")
    osc = "\e]11;rgb:2727/2828/2222\a"
    {:ok, tty} = Lepton.TTY.start(backend: {Lepton.TTY.Capture, nil})
    ctx = %Lepton.Ctx{cwd: dir, env: %{}, tty: tty, stdin: tty, stdout: tty, stderr: tty, user: "root"}
    env = %{"PATH" => "/usr/bin:/bin", "HOME" => "/root", "LEPTON_BRIDGE" => path, "SHELL" => "/bin/sh"}
    cmd = "/bin/busybox stty raw -echo; #{escript} #{client} -t echo lent-ok; /bin/busybox head -c #{byte_size(osc) + 1} > #{typed}"
    run = Task.async(fn -> Lepton.Apps.Terminal.interactive(script, ["/bin/sh", "-c", cmd], ctx, Lepton.Users.get("root"), env) end)
    {_, agent} = :sys.get_state(tty).backend
    assert Enum.any?(1..100, fn _ -> Process.sleep(100); Lepton.TTY.Capture.output(agent) =~ "lent-ok" end), "the command didn't write on the terminal"
    Process.sleep(500)
    Lepton.TTY.input(tty, "x" <> osc)
    assert Task.await(run, 10_000) == 0
    assert File.read!(typed) == "x" <> osc
  end

  @tag :native
  test "after boot, every user has a socket of their own" do
    for u <- Lepton.Users.list() do
      path = Lepton.Bridge.socket(u.uid)
      assert File.exists?(path), "no socket for #{u.name}"
      {:ok, %{mode: mode, uid: uid}} = File.stat(Path.dirname(path))
      assert Bitwise.band(mode, 0o777) == 0o700 and uid == u.uid
    end
  end
end
