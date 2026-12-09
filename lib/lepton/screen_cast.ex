defmodule Lepton.ScreenCast do
  @moduledoc """
  The screen as a video stream in PipeWire, for sharing it in calls
  (Firefox: `Lepton.Photon.ScreenCastPortal` hands it over).

  Firefox on Wayland shares a screen only through PipeWire: the desktop
  portal tells it which PipeWire node to read, and gives it a connection
  to PipeWire. So while the screen is shared, this runs, as the user,
  from the Firefox app (its packages: `Lepton.Apps`):

    * `pipewire`, the daemon, with its own configuration, less what
      sharing doesn't need (`config/1`), on a socket in the user's runtime
      directory. No session manager:
      it links the stream to whatever reads it itself (`links/2`, with
      `pw-link`).
    * `gst-launch-1.0`: GStreamer, reading frames on its input and
      offering them as a node, `lepton-screen` (`Video/Source`).

  Frames come from Photon (`Lepton.Photon.frame/1`), `@fps` a second,
  as they are on the screen; one GStreamer hasn't taken yet is dropped
  rather than queued.

  Sharing is counted: `start/1` for each session, `stop/0` when it ends;
  the last one stops it all. Each is its caller's (the portal's): a
  caller that ends, however it ends, ends its sharing, so the screen is
  never left shared with nobody to stop it.
  """

  use GenServer
  require Logger

  @name __MODULE__
  @node "lepton-screen"
  @fps 10

  @doc """
  Share the screen: `{:ok, %{node: id, width: w, height: h, socket:
  path}}` once its node is in PipeWire. Options: `user` (a
  `Lepton.Users`, whose runtime directory and rights it runs with),
  `prefix` (where PipeWire and GStreamer are: the Firefox app),
  `runtime` (the runtime directory), `frames` (a function giving `{w, h,
  iodata}`; Photon's by default), `fps`, `env` (more of the environment).
  """
  def start(opts \\ []) do
    pid =
      case GenServer.start(__MODULE__, opts, name: @name) do
        {:ok, pid} -> pid
        {:error, {:already_started, pid}} -> pid
      end

    GenServer.call(pid, :start, 30_000)
  catch
    :exit, reason -> {:error, inspect(reason)}
  end

  @doc "One sharing session over; the last stops PipeWire and GStreamer."
  def stop do
    case Process.whereis(@name) do
      nil -> :ok
      pid -> GenServer.call(pid, :stop, 10_000)
    end
  end

  @doc "Is the screen being shared?"
  def active?, do: Process.whereis(@name) != nil

  @doc "What `start/1` answered while it's shared (`%{node, width, height, socket}`), else nil."
  def info do
    case Process.whereis(@name) do
      nil -> nil
      pid -> GenServer.call(pid, :info)
    end
  catch
    :exit, _ -> nil
  end

  # -- PipeWire's configuration and the commands -----------------------------------------------------

  @doc """
  PipeWire's configuration: the package's own (`pipewire.conf` in
  `prefix`), without what needs a D-Bus session bus or more than sharing
  a stream takes: real-time scheduling through RTKit, the Flatpak
  portal's permissions, JACK and the X11 bell. Its sockets and the modules
  that let programs offer and read streams, and link them, stay. (A
  configuration of Lepton's own, with only those modules, let nothing be
  seen: `pw-dump` listed nothing, and the screen's node never appeared.)
  """
  def config(prefix) do
    off = ~w(module.rt module.portal module.x11.bell module.jackdbus-detect support.dbus)
    props = Enum.map_join(off, "", &"\n    #{&1} = false")

    prefix
    |> Path.join("usr/share/pipewire/pipewire.conf")
    |> File.read!()
    |> String.replace(~r/^context\.properties = \{/m, "context.properties = {" <> props, global: false)
  end

  @doc "GStreamer's pipeline: frames of `w` x `h` on its input, offered as the `lepton-screen` node."
  def pipeline(w, h, fps \\ @fps) do
    [
      "-q",
      "fdsrc", "fd=0", "do-timestamp=true", "blocksize=#{w * h * 4}", "!",
      "rawvideoparse", "format=bgrx", "width=#{w}", "height=#{h}", "framerate=#{fps}/1", "!",
      "queue", "max-size-buffers=2", "leaky=downstream", "!",
      "pipewiresink", "mode=provide", "client-name=#{@node}",
      "stream-properties=props,media.class=Video/Source,node.name=#{@node},node.description=Screen"
    ]
  end

  @doc """
  The environment PipeWire and its programs need, from `prefix`: their
  plugins and configuration, and the runtime directory for the socket.
  """
  def env(prefix, runtime) do
    %{
      "PIPEWIRE_RUNTIME_DIR" => runtime,
      "XDG_RUNTIME_DIR" => runtime,
      "SPA_PLUGIN_DIR" => Path.join(prefix, "usr/lib/spa-0.2"),
      "PIPEWIRE_MODULE_DIR" => Path.join(prefix, "usr/lib/pipewire-0.3"),
      "PIPEWIRE_CONFIG_DIR" => Path.join(prefix, "usr/share/pipewire"),
      "LD_LIBRARY_PATH" => Enum.map_join(["usr/lib", "lib"], ":", &Path.join(prefix, &1)),
      "GST_PLUGIN_SYSTEM_PATH" => Path.join(prefix, "usr/lib/gstreamer-1.0"),
      "GST_PLUGIN_SCANNER" => Path.join(prefix, "usr/libexec/gstreamer-1.0/gst-plugin-scanner"),
      "GST_REGISTRY" => Path.join(runtime, "lepton-gstreamer.bin"),
      # (PipeWire's programs look for a session bus; there's none for them)
      "DBUS_SESSION_BUS_ADDRESS" => "disabled:"
    }
  end

  @doc """
  The links to make from `pw-dump`'s objects (decoded JSON): from our
  node's output port to the input ports of video streams reading
  (Firefox's), those not linked already. `[{out_port_id, in_port_id}]`.
  """
  def links(objects, node_name \\ @node) do
    nodes = for %{"type" => "PipeWire:Interface:Node", "id" => id} = o <- objects, into: %{}, do: {id, get_in(o, ["info", "props"]) || %{}}
    ports = for %{"type" => "PipeWire:Interface:Port", "id" => id} = o <- objects, do: {id, get_in(o, ["info", "direction"]), get_in(o, ["info", "props", "node.id"])}
    linked = MapSet.new(for(%{"type" => "PipeWire:Interface:Link", "info" => i} <- objects, do: {i["output-port-id"], i["input-port-id"]}))
    ours = for {id, props} <- nodes, props["node.name"] == node_name, do: id
    readers = for {id, props} <- nodes, props["media.class"] == "Stream/Input/Video", do: id
    outs = for {id, "output", node} <- ports, node in ours, do: id
    ins = for {id, "input", node} <- ports, node in readers, do: id

    for out <- outs, input <- ins, not MapSet.member?(linked, {out, input}), do: {out, input}
  end

  @doc "Our node's id in `pw-dump`'s objects, or nil."
  def node_id(objects, node_name \\ @node) do
    Enum.find_value(objects, fn
      %{"type" => "PipeWire:Interface:Node", "id" => id, "info" => %{"props" => %{"node.name" => ^node_name}}} -> id
      _ -> nil
    end)
  end

  # -- the server ------------------------------------------------------------------------------------

  @impl true
  def init(opts) do
    Process.flag(:trap_exit, true)
    user = opts[:user]
    runtime = opts[:runtime] || (user && "/run/user/#{user.uid}") || System.tmp_dir!()
    prefix = opts[:prefix] || Lepton.Apps.dir("firefox")
    frames = opts[:frames] || fn -> Lepton.Photon.frame(Lepton.Photon) end

    {:ok,
     %{user: user, runtime: runtime, prefix: prefix, frames: frames, fps: opts[:fps] || @fps, log: log(user, runtime), env: Map.merge(env(prefix, runtime), opts[:env] || %{}), holders: %{}, daemon: nil, gst: nil, info: nil, size: nil}}
  end

  @impl true
  def handle_call(:start, {pid, _}, %{info: info} = st) when info != nil, do: {:reply, {:ok, info}, hold(st, pid)}

  def handle_call(:start, {pid, _}, st) do
    case bring_up(st) do
      {:ok, st} ->
        {:reply, {:ok, st.info}, hold(st, pid)}

      {:error, reason, st} ->
        Logger.warning("screen sharing: #{reason}")
        st = take_down(st)
        {:stop, :normal, {:error, reason}, st}
    end
  end

  def handle_call(:info, _from, st), do: {:reply, st.info, st}

  def handle_call(:stop, {pid, _}, st) do
    holders =
      case Map.get(st.holders, pid) do
        n when is_integer(n) and n > 1 -> Map.put(st.holders, pid, n - 1)
        _ -> Map.delete(st.holders, pid)
      end

    if holders == %{}, do: {:stop, :normal, :ok, take_down(%{st | holders: holders})}, else: {:reply, :ok, %{st | holders: holders}}
  end

  @impl true
  def handle_info(:frame, st) do
    Process.send_after(self(), :frame, div(1000, st.fps))

    with %{gst: gst} when gst != nil <- st,
         {w, h, rows} <- safe_frame(st.frames),
         true <- {w, h} == st.size do
      # (busy: this one is dropped; the next one is newer anyway)
      _ = Port.command(gst, rows, [:nosuspend])
    end

    {:noreply, st}
  end

  def handle_info(:link, st) do
    Process.send_after(self(), :link, 1000)
    link(st)
    {:noreply, st}
  end

  # PipeWire or GStreamer ended: sharing can't go on.
  def handle_info({port, {:exit_status, status}}, st) when port in [st.daemon, st.gst] and port != nil do
    Logger.warning("screen sharing: #{if port == st.daemon, do: "pipewire", else: "gst-launch"} exited (#{status})")
    {:stop, :normal, take_down(st)}
  end

  # A caller ended: its sharing with it.
  def handle_info({:DOWN, _, :process, pid, _}, st) when is_map_key(st.holders, pid) do
    holders = Map.delete(st.holders, pid)
    if holders == %{}, do: {:stop, :normal, take_down(%{st | holders: holders})}, else: {:noreply, %{st | holders: holders}}
  end

  # What they say, for when something goes wrong.
  def handle_info({port, {:data, data}}, st) when is_port(port) do
    File.write(st.log, data, [:append])
    {:noreply, st}
  end

  def handle_info(_msg, st), do: {:noreply, st}

  @impl true
  def terminate(_reason, st), do: take_down(st)

  defp hold(st, pid) do
    unless Map.has_key?(st.holders, pid), do: Process.monitor(pid)
    %{st | holders: Map.update(st.holders, pid, 1, &(&1 + 1))}
  end

  # ~/.cache/lepton/screen-cast.log (the runtime directory's without a user)
  defp log(nil, runtime), do: Path.join(runtime, "screen-cast.log")
  defp log(%Lepton.Users{home: home}, _runtime), do: Path.join([home, ".cache", "lepton", "screen-cast.log"])

  defp bring_up(st) do
    conf = Path.join(st.runtime, "lepton-pipewire.conf")
    socket = Path.join(st.runtime, "pipewire-0")
    _ = File.rm(socket)
    _ = File.rm(socket <> ".lock")

    File.mkdir_p(Path.dirname(st.log))
    File.write(st.log, "")
    own(st.log, st.user)

    with {w, h, _} <- safe_frame(st.frames) || {:error, "no screen to share"},
         :ok <- File.write(conf, config(st.prefix)),
         _ = own(conf, st.user),
         st = %{st | size: {w, h}, daemon: open(st, "usr/bin/pipewire", ["-c", conf])},
         :ok <- wait_for(fn -> File.exists?(socket) end, 5_000, "pipewire didn't start"),
         st = %{st | gst: open(st, "usr/bin/gst-launch-1.0", pipeline(w, h, st.fps))},
         {:ok, id} <- wait_node(st) do
      send(self(), :frame)
      send(self(), :link)
      {:ok, %{st | info: %{node: id, width: w, height: h, socket: socket}}}
    else
      {:error, reason} -> {:error, reason, st}
      other -> {:error, inspect(other), st}
    end
  end

  defp take_down(st) do
    for port <- [st.gst, st.daemon], port != nil do
      os_pid = case Port.info(port, :os_pid) do
        {:os_pid, p} -> p
        _ -> nil
      end

      if os_pid, do: Lepton.Sys.shim("kill", ["-TERM", to_string(os_pid)])
      catch_close(port)
    end

    %{st | gst: nil, daemon: nil, info: nil}
  end

  defp catch_close(port) do
    Port.close(port)
  rescue
    _ -> :ok
  end

  defp open(st, exe, args) do
    {exe, argv} = Lepton.RunAs.command(st.user, Path.join(st.prefix, exe), args)
    env = Map.put(st.env, "HOME", (st.user && st.user.home) || st.runtime)
    port = Port.open({:spawn_executable, exe}, [:binary, :exit_status, :use_stdio, :stderr_to_stdout, args: argv, env: Enum.map(env, fn {k, v} -> {~c"#{k}", ~c"#{v}"} end)])
    Lepton.Sys.guard(port, self(), 2_000)
    port
  end

  defp safe_frame(frames) do
    frames.()
  catch
    _, _ -> nil
  end

  # GStreamer's plugins are looked over the first time (its registry): a
  # few seconds. Its node is made once frames come: they're sent
  # meanwhile.
  defp wait_node(st, deadline \\ nil) do
    deadline = deadline || System.monotonic_time(:millisecond) + 20_000
    with {w, h, rows} when {w, h} == st.size <- safe_frame(st.frames), do: Port.command(st.gst, rows, [:nosuspend])

    case dump(st) do
      {:ok, objects} when is_list(objects) ->
        if id = node_id(objects), do: {:ok, id}, else: retry_node(st, deadline)

      _ ->
        retry_node(st, deadline)
    end
  end

  defp retry_node(st, deadline) do
    if System.monotonic_time(:millisecond) > deadline do
      {:error, "the screen's stream didn't appear in PipeWire (see #{st.log})"}
    else
      Process.sleep(200)
      wait_node(st, deadline)
    end
  end

  defp dump(st) do
    case run(st, "usr/bin/pw-dump", []) do
      {:ok, out} -> JSON.decode(out)
      err -> err
    end
  end

  # A PipeWire tool, as the user, for at most `ms`: `{:ok, output}`. (One
  # that hangs is stopped, rather than holding sharing up.)
  defp run(st, exe, args, ms \\ 3_000) do
    {exe, argv} = Lepton.RunAs.command(st.user, Path.join(st.prefix, exe), args)
    port = Port.open({:spawn_executable, exe}, [:binary, :exit_status, :use_stdio, args: argv, env: Enum.map(st.env, fn {k, v} -> {~c"#{k}", ~c"#{v}"} end)])
    deadline = System.monotonic_time(:millisecond) + ms
    collect(port, [], deadline)
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp collect(port, acc, deadline) do
    left = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {^port, {:data, d}} -> collect(port, [acc | d], deadline)
      {^port, {:exit_status, 0}} -> {:ok, IO.iodata_to_binary(acc)}
      {^port, {:exit_status, s}} -> {:error, "exit #{s}"}
    after
      left ->
        with {:os_pid, p} <- Port.info(port, :os_pid), do: Lepton.Sys.shim("kill", ["-KILL", to_string(p)])
        catch_close(port)
        {:error, :timeout}
    end
  end

  defp link(%{info: nil}), do: :ok

  defp link(st) do
    with {:ok, objects} <- dump(st) do
      for {out, input} <- links(objects) do
        run(st, "usr/bin/pw-link", [to_string(out), to_string(input)])
      end
    end
  end

  defp wait_for(fun, ms, message) do
    if Enum.find_value(1..div(ms, 50), fn _ -> fun.() || (Process.sleep(50) && nil) end), do: :ok, else: {:error, message}
  end

  defp own(_path, nil), do: :ok
  defp own(path, %Lepton.Users{uid: uid, gid: gid}), do: File.chown(path, uid) && File.chgrp(path, gid)
end
