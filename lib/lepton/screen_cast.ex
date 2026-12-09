defmodule Lepton.ScreenCast do
  @moduledoc """
  What's on the screen as video streams in PipeWire, for sharing in calls
  (Firefox: `Lepton.Photon.ScreenCastPortal` hands them over): the whole
  screen, a window, or a region.

  Firefox on Wayland shares a screen only through PipeWire: the desktop
  portal tells it which PipeWire node to read, and gives it a connection
  to PipeWire. So while something is shared, this runs, as the user,
  from the Firefox app (its packages: `Lepton.Apps`):

    * `pipewire`, the daemon, with its own configuration, less what
      sharing doesn't need (`config/1`), on a socket in the user's runtime
      directory. No session manager: Lepton links each stream to what
      reads it itself (`links/2`, with `pw-link`).
    * For each thing shared, `gst-launch-1.0`: GStreamer, reading frames
      on its input and offering them as a node (`Video/Source`).

  Frames come from Photon (`Lepton.Photon.frame/2`), `@fps` a second,
  as they are on the screen; one GStreamer hasn't taken yet is dropped
  rather than queued. A source whose size changes (the screen's
  resolution, a window resized) gets a GStreamer of the new size once
  the size has held for `@settle` ms (not at every step of a resize),
  linked again to what read the old one: the call goes on, at the new
  size.

  Sharing is counted: `start/1` for each session, `stop/1` when it ends;
  the last one stops it all. Each is its caller's (the portal's): a
  caller that ends, however it ends, ends its sharing, so nothing is
  left shared with nobody to stop it.
  """

  use GenServer
  require Logger

  @name __MODULE__
  @fps 10
  @settle 500

  @doc """
  Share `source` (option `source`: `:screen`, the default, `{:window,
  key}` or `{:rect, x, y, w, h}`): `{:ok, %{node: id, width: w, height:
  h, socket: path}}` once its node is in PipeWire. Options: `user` (a
  `Lepton.Users`, whose runtime directory and rights it runs with),
  `prefix` (where PipeWire and GStreamer are: the Firefox app),
  `runtime` (the runtime directory), `frames` (a function of the source
  giving `{w, h, iodata}`, or nil when there's nothing to show; Photon's
  by default), `fps`, `env` (more of the environment). All but `source`
  count only when nothing is shared yet.
  """
  def start(opts \\ []) do
    pid =
      case GenServer.start(__MODULE__, opts, name: @name) do
        {:ok, pid} -> pid
        {:error, {:already_started, pid}} -> pid
      end

    GenServer.call(pid, {:start, Keyword.get(opts, :source, :screen)}, 30_000)
  catch
    :exit, reason -> {:error, inspect(reason)}
  end

  @doc "One session sharing `source` over; the last one stops PipeWire and GStreamer."
  def stop(source \\ :screen) do
    case Process.whereis(@name) do
      nil -> :ok
      pid -> GenServer.call(pid, {:stop, source}, 10_000)
    end
  catch
    :exit, _ -> :ok
  end

  @doc "Is anything being shared?"
  def active?, do: Process.whereis(@name) != nil

  @doc "What `start/1` answered for `source` while it's shared, else nil."
  def info(source \\ :screen) do
    case Process.whereis(@name) do
      nil -> nil
      pid -> GenServer.call(pid, {:info, source})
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

  @doc "GStreamer's pipeline: frames of `w` x `h` on its input, offered as the node `name`."
  def pipeline(w, h, fps \\ @fps, name \\ "lepton-screen") do
    [
      "-q",
      "fdsrc", "fd=0", "do-timestamp=true", "blocksize=#{w * h * 4}", "!",
      "rawvideoparse", "format=bgrx", "width=#{w}", "height=#{h}", "framerate=#{fps}/1", "!",
      "queue", "max-size-buffers=2", "leaky=downstream", "!",
      "pipewiresink", "mode=provide", "client-name=#{name}",
      "stream-properties=props,media.class=Video/Source,node.name=#{name},node.description=Lepton"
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
  The links to make, from `pw-dump`'s objects (decoded JSON) and our
  streams (`[%{name, readers}]`: each one's node name, and the video
  streams known to read it). A stream reading video (Firefox's) goes to
  the one it read before (a stream remade at a new size), else to the
  one it asked for (`target.object`, our node's id or serial), else, with
  one stream shared, to that one. Links made already are left out.
  `[{out_port_id, in_port_id, name, reader_node_id}]`.
  """
  def links(objects, streams) do
    nodes = for %{"type" => "PipeWire:Interface:Node", "id" => id} = o <- objects, into: %{}, do: {id, get_in(o, ["info", "props"]) || %{}}
    ports = for %{"type" => "PipeWire:Interface:Port", "id" => id} = o <- objects, do: {id, get_in(o, ["info", "direction"]), get_in(o, ["info", "props", "node.id"])}
    linked = MapSet.new(for(%{"type" => "PipeWire:Interface:Link", "info" => i} <- objects, do: {i["output-port-id"], i["input-port-id"]}))
    ours = for %{name: name} = s <- streams, id = node_id(objects, name), into: %{}, do: {name, {id, to_string(nodes[id]["object.serial"]), s}}
    readers = for {id, props} <- nodes, props["media.class"] == "Stream/Input/Video", do: {id, to_string(props["target.object"] || props["node.target"] || "")}

    for {reader, target} <- readers,
        name = pick_stream(reader, target, ours),
        {node, _, _} = ours[name],
        {out, "output", ^node} <- ports,
        {input, "input", ^reader} <- ports,
        not MapSet.member?(linked, {out, input}),
        do: {out, input, name, reader}
  end

  defp pick_stream(reader, target, ours) do
    Enum.find_value(ours, fn {name, {_, _, s}} -> if reader in Map.get(s, :readers, MapSet.new()), do: name end) ||
      Enum.find_value(ours, fn {name, {id, serial, _}} -> if target != "" and target in [to_string(id), serial], do: name end) ||
      if(map_size(ours) == 1 and target == "", do: hd(Map.keys(ours)))
  end

  @doc "A node's id in `pw-dump`'s objects, by its name, or nil."
  def node_id(objects, node_name) do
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
    frames = opts[:frames] || fn source -> Lepton.Photon.frame(Lepton.Photon, source) end

    {:ok,
     %{
       user: user,
       runtime: runtime,
       prefix: prefix,
       frames: frames,
       fps: opts[:fps] || @fps,
       log: log(user, runtime),
       env: Map.merge(env(prefix, runtime), opts[:env] || %{}),
       daemon: nil,
       socket: Path.join(runtime, "pipewire-0"),
       streams: %{},
       count: 0
     }}
  end

  @impl true
  def handle_call({:start, source}, {pid, _}, st) do
    case st.streams do
      %{^source => s} ->
        st = hold(st, source, pid)
        {:reply, {:ok, info_of(st, s)}, st}

      _ ->
        with {:ok, st} <- ensure_daemon(st),
             {:ok, s, st} <- open_stream(st, source) do
          st = hold(put_in(st.streams[source], s), source, pid)
          if map_size(st.streams) == 1, do: (send(self(), :frame); send(self(), :link))
          {:reply, {:ok, info_of(st, s)}, st}
        else
          {:error, reason, st} ->
            Logger.warning("screen sharing: #{reason}")
            if st.streams == %{}, do: {:stop, :normal, {:error, reason}, take_down(st)}, else: {:reply, {:error, reason}, st}
        end
    end
  end

  def handle_call({:info, source}, _from, st), do: {:reply, (s = st.streams[source]) && info_of(st, s), st}

  def handle_call({:stop, source}, {pid, _}, st) do
    st = release(st, source, pid)
    if st.streams == %{}, do: {:stop, :normal, :ok, take_down(st)}, else: {:reply, :ok, st}
  end

  @impl true
  def handle_info(:frame, st) do
    Process.send_after(self(), :frame, div(1000, st.fps))
    {:noreply, Enum.reduce(Map.keys(st.streams), st, &push_frame(&2, &1))}
  end

  def handle_info(:link, st) do
    Process.send_after(self(), :link, 1000)
    {:noreply, link(st)}
  end

  # A caller ended: its sharing with it.
  def handle_info({:DOWN, _, :process, pid, _}, st) do
    st = Enum.reduce(Map.keys(st.streams), st, fn source, st -> release(st, source, pid, :all) end)
    if st.streams == %{}, do: {:stop, :normal, take_down(st)}, else: {:noreply, st}
  end

  # PipeWire ended: nothing can be shared. A GStreamer: its source ends.
  def handle_info({port, {:exit_status, status}}, %{daemon: port} = st) when port != nil do
    Logger.warning("screen sharing: pipewire exited (#{status})")
    {:stop, :normal, take_down(st)}
  end

  def handle_info({port, {:exit_status, status}}, st) when is_port(port) do
    case Enum.find(st.streams, fn {_, s} -> s.gst == port end) do
      {source, _} ->
        Logger.warning("screen sharing: gst-launch exited (#{status})")
        st = %{st | streams: Map.delete(st.streams, source)}
        if st.streams == %{}, do: {:stop, :normal, take_down(st)}, else: {:noreply, st}

      nil ->
        {:noreply, st}
    end
  end

  # What they say, for when something goes wrong.
  def handle_info({port, {:data, data}}, st) when is_port(port) do
    File.write(st.log, data, [:append])
    {:noreply, st}
  end

  def handle_info(_msg, st), do: {:noreply, st}

  @impl true
  def terminate(_reason, st), do: take_down(st)

  defp info_of(st, s), do: %{node: s.node, width: elem(s.size, 0), height: elem(s.size, 1), socket: st.socket}

  defp hold(st, source, pid) do
    unless Enum.any?(st.streams, fn {_, s} -> Map.has_key?(s.holders, pid) end), do: Process.monitor(pid)
    update_in(st.streams[source].holders, &Map.update(&1, pid, 1, fn n -> n + 1 end))
  end

  defp release(st, source, pid, how \\ :one) do
    case st.streams do
      %{^source => s} ->
        holders =
          case {how, Map.get(s.holders, pid)} do
            {:one, n} when is_integer(n) and n > 1 -> Map.put(s.holders, pid, n - 1)
            _ -> Map.delete(s.holders, pid)
          end

        if holders == %{},
          do: (close_port(s.gst); %{st | streams: Map.delete(st.streams, source)}),
          else: put_in(st.streams[source].holders, holders)

      _ ->
        st
    end
  end

  # ~/.cache/lepton/screen-cast.log (the runtime directory's without a user)
  defp log(nil, runtime), do: Path.join(runtime, "screen-cast.log")
  defp log(%Lepton.Users{home: home}, _runtime), do: Path.join([home, ".cache", "lepton", "screen-cast.log"])

  defp ensure_daemon(%{daemon: port} = st) when port != nil, do: {:ok, st}

  defp ensure_daemon(st) do
    conf = Path.join(st.runtime, "lepton-pipewire.conf")
    _ = File.rm(st.socket)
    _ = File.rm(st.socket <> ".lock")
    File.mkdir_p(Path.dirname(st.log))
    File.write(st.log, "")
    own(st.log, st.user)

    with :ok <- File.write(conf, config(st.prefix)),
         _ = own(conf, st.user),
         st = %{st | daemon: open(st, "usr/bin/pipewire", ["-c", conf])},
         :ok <- wait_for(fn -> File.exists?(st.socket) end, 5_000, "pipewire didn't start") do
      {:ok, st}
    else
      {:error, reason} -> {:error, reason, st}
    end
  end

  # A GStreamer for `source`, at its size now, once its node is there.
  defp open_stream(st, source, readers \\ MapSet.new(), holders \\ %{}) do
    case safe_frame(st.frames, source) do
      {w, h, _} ->
        name = "lepton-share-#{st.count + 1}"
        st = %{st | count: st.count + 1}
        gst = open(st, "usr/bin/gst-launch-1.0", pipeline(w, h, st.fps, name))
        s = %{name: name, gst: gst, node: nil, size: {w, h}, pending: nil, readers: readers, holders: holders}

        case wait_node(st, source, s) do
          {:ok, id} ->
            {:ok, %{s | node: id}, st}

          {:error, reason} ->
            close_port(gst)
            {:error, reason, st}
        end

      _ ->
        {:error, "nothing to share", st}
    end
  end

  # The frame now, to its GStreamer; or, when its size changed and held,
  # a new GStreamer of that size.
  defp push_frame(st, source) do
    s = st.streams[source]
    now = System.monotonic_time(:millisecond)

    case safe_frame(st.frames, source) do
      {w, h, data} when {w, h} == s.size ->
        # (busy: this one is dropped; the next one is newer anyway)
        _ = Port.command(s.gst, data, [:nosuspend])
        put_in(st.streams[source].pending, nil)

      {w, h, _} ->
        case s.pending do
          {{^w, ^h}, since} when now - since >= @settle -> resize(st, source)
          {{^w, ^h}, _} -> st
          _ -> put_in(st.streams[source].pending, {{w, h}, now})
        end

      # (a window gone, or minimized: nothing to show for now)
      _ ->
        st
    end
  end

  defp resize(st, source) do
    old = st.streams[source]
    close_port(old.gst)

    case open_stream(st, source, old.readers, old.holders) do
      {:ok, s, st} -> link(put_in(st.streams[source], s))
      {:error, reason, st} ->
        Logger.warning("screen sharing: #{reason}")
        %{st | streams: Map.delete(st.streams, source)}
    end
  end

  defp take_down(st) do
    for {_, s} <- st.streams, do: close_port(s.gst)
    close_port(st.daemon)
    %{st | daemon: nil, streams: %{}}
  end

  defp close_port(nil), do: :ok

  defp close_port(port) do
    with {:os_pid, p} <- Port.info(port, :os_pid), do: Lepton.Sys.shim("kill", ["-TERM", to_string(p)])

    try do
      Port.close(port)
    rescue
      _ -> :ok
    end
  end

  defp open(st, exe, args) do
    {exe, argv} = Lepton.RunAs.command(st.user, Path.join(st.prefix, exe), args)
    env = Map.put(st.env, "HOME", (st.user && st.user.home) || st.runtime)
    port = Port.open({:spawn_executable, exe}, [:binary, :exit_status, :use_stdio, :stderr_to_stdout, args: argv, env: Enum.map(env, fn {k, v} -> {~c"#{k}", ~c"#{v}"} end)])
    Lepton.Sys.guard(port, self(), 2_000)
    port
  end

  defp safe_frame(frames, source) do
    frames.(source)
  catch
    _, _ -> nil
  end

  # GStreamer's plugins are looked over the first time (its registry): a
  # few seconds. Its node is made once frames come: they're sent
  # meanwhile.
  defp wait_node(st, source, s, deadline \\ nil) do
    deadline = deadline || System.monotonic_time(:millisecond) + 20_000
    with {w, h, data} when {w, h} == s.size <- safe_frame(st.frames, source), do: Port.command(s.gst, data, [:nosuspend])

    case dump(st) do
      {:ok, objects} when is_list(objects) ->
        if id = node_id(objects, s.name), do: {:ok, id}, else: retry_node(st, source, s, deadline)

      _ ->
        retry_node(st, source, s, deadline)
    end
  end

  defp retry_node(st, source, s, deadline) do
    if System.monotonic_time(:millisecond) > deadline do
      {:error, "the stream didn't appear in PipeWire (see #{st.log})"}
    else
      Process.sleep(200)
      wait_node(st, source, s, deadline)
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
    collect(port, [], System.monotonic_time(:millisecond) + ms)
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
        close_port(port)
        {:error, :timeout}
    end
  end

  # Each stream to what reads it; what each reads is remembered, for a
  # stream remade at a new size.
  defp link(%{streams: streams} = st) when streams == %{}, do: st

  defp link(st) do
    case dump(st) do
      {:ok, objects} when is_list(objects) ->
        by_name = Map.new(st.streams, fn {source, s} -> {s.name, source} end)

        Enum.reduce(links(objects, Map.values(st.streams)), st, fn {out, input, name, reader}, st ->
          run(st, "usr/bin/pw-link", [to_string(out), to_string(input)])
          source = by_name[name]
          update_in(st.streams[source].readers, &MapSet.put(&1, reader))
        end)

      _ ->
        st
    end
  end

  defp wait_for(fun, ms, message) do
    if Enum.find_value(1..div(ms, 50), fn _ -> fun.() || (Process.sleep(50) && nil) end), do: :ok, else: {:error, message}
  end

  defp own(_path, nil), do: :ok
  defp own(path, %Lepton.Users{uid: uid, gid: gid}), do: File.chown(path, uid) && File.chgrp(path, gid)
end
