defmodule Lepton.Reader.Engine do
  @moduledoc """
  MuPDF for the Reader: `mutool run` with `engine.js`, as the user (so
  it opens only what they may read), kept running while a window needs
  it. Requests are JSON lines (see `engine.js`); the answers come to the
  process that started it as `{:reader_engine, port, map}`, in the order
  asked, and `{:reader_engine_exit, port}` when it stops.

  The script is written for the user to their runtime folder (or the
  folder given) each time one starts.
  """

  @external_resource Path.join(__DIR__, "engine.js")
  @script File.read!(Path.join(__DIR__, "engine.js"))

  @doc "The script MuPDF runs."
  def script, do: @script

  @doc "Start one for `user` (a name), writing its script into `dir`: `{:ok, port}` or `{:error, why}`."
  def start(user, dir) do
    owner = self()
    me = Lepton.Users.get(user || "root") || Lepton.Users.get("root")
    file = Path.join(dir, "lepton-reader.js")

    with :ok <- File.mkdir_p(dir),
         :ok <- File.write(file, @script) do
      Lepton.Reader.give(file, user)
      sh = if File.exists?("/bin/sh"), do: "/bin/sh", else: System.find_executable("sh")
      argv = ["-c", ~S'exec "$0" run "$1" 2>/dev/null', Lepton.Reader.program(), file]
      # (as the user; Lepton not root, as in development, can't be anyone else)
      {exe, argv} = if root?(), do: Lepton.RunAs.command(me, sh, argv), else: {sh, argv}
      env = for {k, v} <- Lepton.Reader.env(%{"PATH" => "/bin:/usr/bin", "HOME" => me.home || "/"}), do: {String.to_charlist(k), String.to_charlist(v)}
      port = Port.open({:spawn_executable, exe}, [:binary, {:line, 4_000_000}, :exit_status, args: argv, cd: dir, env: env])
      {:os_pid, os_pid} = Port.info(port, :os_pid)
      Lepton.Sys.guard(os_pid, owner)
      {:ok, port}
    end
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp root? do
    case File.read("/proc/self/status") do
      {:ok, status} -> status =~ ~r/^Uid:\s+0\s/m
      _ -> false
    end
  end

  @doc "Ask it something (a map: `%{op: \"render\", ...}`)."
  def ask(port, request) do
    Port.command(port, [JSON.encode!(request), "\n"])
    :ok
  rescue
    ArgumentError -> :closed
  end

  def stop(nil), do: :ok

  def stop(port) do
    Port.close(port)
    :ok
  rescue
    ArgumentError -> :ok
  end

  @doc """
  A message from the port, for the owner's `handle_info`: `{:answer, map}`,
  `:exit`, or nil (a part of a line still coming, or not one of ours).
  """
  def message({port, {:data, {:eol, line}}}, port) do
    # (after the spaces that sent the last answer out: engine.js)
    line = String.trim(line)

    case JSON.decode(line) do
      {:ok, %{} = map} -> {:answer, map}
      _ -> {:answer, %{"error" => "MuPDF said: " <> String.slice(line, 0, 200)}}
    end
  end

  def message({port, {:data, {:noeol, _}}}, port), do: nil
  def message({port, {:data, _}}, port), do: nil
  def message({port, {:exit_status, _}}, port), do: :exit
  def message(_, _), do: nil
end
