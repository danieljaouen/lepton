defmodule Lepton.Sound.Pulse do
  @moduledoc """
  A PulseAudio server for Firefox, run as the user while Firefox runs.

  Firefox plays sound through cubeb, which prefers PulseAudio. Its ALSA
  path, without one, told a page's Web Audio (Google Translate's Listen,
  games, players) that the output had no channels, unless that tab had
  already played an `<audio>` element: the page stayed silent. Over
  PulseAudio it works, `<audio>` and the microphone too.

  The server is a small one: a sink and a source on ALSA's default
  devices, so on Lepton's mixer at the system volume, beside every other
  program (`Lepton.Sound.alsa_config/0`), and on whichever card and
  microphone Lepton plays and records on. Both are suspended (the devices
  closed) one second after the last stream ends. No configuration of the
  user's, no saved volumes: the system volume is the only one.

  `server/3` says whether one is listening already, or how to start one
  (the Firefox app's `pulseaudio`; nil for a Firefox installed before it
  came along: its next update brings it). `start/3` and `stop/2` run it;
  `Lepton.Apps.launch/3` runs it for as long as the Firefox it started.
  """

  @doc "The server's socket for a runtime directory."
  def socket(runtime_dir), do: Path.join([runtime_dir, "pulse", "native"])

  @doc """
  `%{path: socket, start: false}` when a server is listening there,
  `%{path: socket, start: true, exe: pulseaudio, prefix: prefix}` when the
  app at `prefix` must start one, nil without a `pulseaudio`.
  """
  def server(prefix, %Lepton.Users{uid: uid}, env) do
    path = socket(env["XDG_RUNTIME_DIR"] || "/run/user/#{uid}")
    exe = Path.join(prefix, "usr/bin/pulseaudio")

    cond do
      Lepton.Apps.bus_listening?(path) -> %{path: path, start: false}
      File.exists?(exe) -> %{path: path, start: true, exe: exe, prefix: prefix}
      true -> nil
    end
  end

  @doc "The environment that points a client (Firefox) at the server."
  def client_env(%{path: path}), do: %{"PULSE_SERVER" => "unix:" <> path}

  @doc "The library folders of the app's PulseAudio (libpulse's common part is in its own)."
  def lib_dirs(prefix), do: Enum.map(["usr/lib/pulseaudio", "usr/lib/pulseaudio/modules"], &Path.join(prefix, &1))

  @doc """
  The server's script: ALSA's default output and input (Lepton's mixer,
  card and microphone), its socket, suspend when idle. The microphone
  may be missing (`.nofail`): sound still plays.
  """
  def script(path) do
    """
    .fail
    load-module module-alsa-sink device=default sink_name=lepton sink_properties=device.description=Lepton rate=48000 channels=2 tsched=0
    .nofail
    load-module module-alsa-source device=default source_name=lepton_mic source_properties=device.description=Microphone rate=48000 channels=1 tsched=0
    .fail
    load-module module-native-protocol-unix socket=#{path} auth-anonymous=1
    load-module module-suspend-on-idle timeout=1
    set-default-sink lepton
    """
  end

  @doc """
  The `pulseaudio` arguments: no configuration of its own beyond
  `script` (written to `script_file`), never exit while Firefox runs, no
  realtime scheduling (it would ask RealtimeKit over D-Bus), log to
  standard error (Firefox's log).
  """
  def args(prefix, script_file) do
    ["-n", "--file=" <> script_file, "--daemonize=no", "--exit-idle-time=-1", "--use-pid-file=no", "--disallow-exit",
     "--realtime=no", "--high-priority=no", "--log-target=stderr", "--log-level=warning",
     "--dl-search-path=" <> Path.join(prefix, "usr/lib/pulseaudio/modules")]
  end

  @doc """
  Start the server for `user` (as the user), with the app's environment
  `app_env` (Lepton's ALSA configuration, and the libraries of the
  Bluetooth headphones' ALSA plugin) and its output to `out`. Returns the
  port, once the socket answers (or after two seconds).
  """
  def start(%{start: true} = server, %Lepton.Users{} = user, home, app_env, out \\ nil) do
    dir = Path.dirname(server.path)
    File.mkdir_p!(dir)
    File.chmod(dir, 0o700)
    own(dir, user)
    _ = File.rm(server.path)
    file = Path.join(dir, "lepton.pa")
    File.write!(file, script(server.path))
    own(file, user)
    prefix = server.prefix
    libs = Enum.join(lib_dirs(prefix) ++ [app_env["LD_LIBRARY_PATH"] || Path.join(prefix, "usr/lib")], ":")

    env =
      app_env
      |> Map.take(["ALSA_CONFIG_DIR", "ALSA_CONFIG_PATH", "LANG"])
      |> Map.merge(%{"LD_LIBRARY_PATH" => libs, "HOME" => home, "PULSE_RUNTIME_PATH" => dir, "PULSE_STATE_PATH" => Path.join(dir, "state")})

    {exe, argv} = Lepton.RunAs.command(user, server.exe, args(prefix, file))
    port = Port.open({:spawn_executable, exe}, [:binary, :exit_status, :use_stdio, :stderr_to_stdout, args: argv, cd: home, env: charlists(env)])
    if out, do: relay(port, out)
    Enum.find(1..40, fn _ -> Lepton.Apps.bus_listening?(server.path) || (Process.sleep(50) && false) end)
    port
  end

  @doc "Stop a server `start/5` started, and remove its socket."
  def stop(port, server) do
    case Port.info(port, :os_pid) do
      {:os_pid, pid} -> Lepton.Sys.shim("kill", [to_string(pid)])
      _ -> :ok
    end

    try do
      Port.close(port)
    catch
      _, _ -> :ok
    end

    File.rm(server.path)
  end

  # Its messages go to the app's log, from a process of their own (the
  # port is the caller's: connect it to the relay).
  defp relay(port, out) do
    pid = spawn(fn -> loop(port, out) end)
    Port.connect(port, pid)
    unlink(port)
  end

  defp unlink(port) do
    Process.unlink(port)
  catch
    _, _ -> :ok
  end

  defp loop(port, out) do
    receive do
      {^port, {:data, data}} -> IO.binwrite(out, data) && loop(port, out)
      {^port, {:exit_status, _}} -> :ok
    end
  end

  defp own(path, %Lepton.Users{uid: uid, gid: gid}) do
    File.chown(path, uid)
    File.chgrp(path, gid)
  end

  defp charlists(env), do: Enum.map(env, fn {k, v} -> {String.to_charlist(k), String.to_charlist(v)} end)
end
