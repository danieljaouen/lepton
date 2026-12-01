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
