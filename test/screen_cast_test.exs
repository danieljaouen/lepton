defmodule Lepton.ScreenCastTest do
  use ExUnit.Case

  alias Lepton.ScreenCast
  alias Lepton.Photon.ScreenCastPortal, as: Portal
  alias Lepton.DBus.Wire

  defp tmp(name) do
    dir = Path.join(System.tmp_dir!(), "lepton-screen-cast-#{name}-#{System.unique_integer([:positive])}")
    File.rm_rf!(dir)
    File.mkdir_p!(dir)
    dir
  end

  # PipeWire's own configuration, less what needs a session bus (or RTKit):
  # a minimal one of Lepton's showed nothing to its clients.
  test "PipeWire's configuration: the package's, with its D-Bus and real-time parts off" do
    prefix = tmp("conf")
    File.mkdir_p!(Path.join(prefix, "usr/share/pipewire"))

    File.write!(Path.join(prefix, "usr/share/pipewire/pipewire.conf"), """
    # comment
    context.properties = {
        core.daemon = true
    }
    context.modules = [
        { name = libpipewire-module-protocol-native }
    ]
    """)

    conf = ScreenCast.config(prefix)
    assert conf =~ "context.properties = {\n    module.rt = false\n    module.portal = false\n    module.x11.bell = false\n    module.jackdbus-detect = false\n    support.dbus = false\n    core.daemon = true\n}"
    assert conf =~ "{ name = libpipewire-module-protocol-native }"
  end

  test "GStreamer's pipeline: Photon's frames on its input, offered as a node of its own" do
    args = ScreenCast.pipeline(2560, 1600, 10, "lepton-share-1")
    line = Enum.join(args, " ")
    assert line =~ "fdsrc fd=0 do-timestamp=true blocksize=16384000 !"
    assert line =~ "rawvideoparse format=bgrx width=2560 height=1600 framerate=10/1 !"
    # (a frame GStreamer can't take yet is dropped, not queued)
    assert line =~ "queue max-size-buffers=2 leaky=downstream !"
    assert line =~ "pipewiresink mode=provide client-name=lepton-share-1"
    assert List.last(args) == "stream-properties=props,media.class=Video/Source,node.name=lepton-share-1,node.description=Lepton"
  end

  test "the environment: PipeWire's plugins, its socket in the runtime directory, no session bus" do
    env = ScreenCast.env("/apps/firefox", "/run/user/1000")
    assert env["PIPEWIRE_RUNTIME_DIR"] == "/run/user/1000"
    assert env["SPA_PLUGIN_DIR"] == "/apps/firefox/usr/lib/spa-0.2"
    assert env["PIPEWIRE_MODULE_DIR"] == "/apps/firefox/usr/lib/pipewire-0.3"
    assert env["GST_PLUGIN_SYSTEM_PATH"] == "/apps/firefox/usr/lib/gstreamer-1.0"
    assert env["GST_REGISTRY"] == "/run/user/1000/lepton-gstreamer.bin"
    assert env["LD_LIBRARY_PATH"] == "/apps/firefox/usr/lib:/apps/firefox/lib"
    assert env["DBUS_SESSION_BUS_ADDRESS"] == "disabled:"
  end

  # pw-dump's objects, as PipeWire 1.6 gives them: our streams' nodes and
  # ports, Firefox's streams reading video (one naming the node it wants,
  # as Firefox does), an audio sink, and links already made.
  defp node(id, props), do: %{"id" => id, "type" => "PipeWire:Interface:Node", "info" => %{"props" => props}}
  defp port(id, dir, node_id), do: %{"id" => id, "type" => "PipeWire:Interface:Port", "info" => %{"direction" => dir, "props" => %{"node.id" => node_id}}}
  defp link(out, input), do: %{"id" => 1000 + out + input, "type" => "PipeWire:Interface:Link", "info" => %{"output-port-id" => out, "input-port-id" => input}}

  defp objects(extra \\ []) do
    [
      %{"id" => 0, "type" => "PipeWire:Interface:Core", "info" => %{}},
      node(28, %{"node.name" => "Dummy-Driver"}),
      node(31, %{"node.name" => "lepton-share-1", "media.class" => "Video/Source", "object.serial" => 32}),
      port(33, "output", 31),
      node(40, %{"node.name" => "firefox", "media.class" => "Stream/Input/Video", "node.target" => 31}),
      port(41, "input", 40),
      node(50, %{"node.name" => "something-else", "media.class" => "Audio/Sink"}),
      port(51, "input", 50)
    ] ++ extra
  end

  test "PipeWire's objects: our nodes, and the links still to make to the video streams reading them" do
    one = [%{name: "lepton-share-1", readers: MapSet.new()}]
    assert ScreenCast.node_id(objects(), "lepton-share-1") == 31
    assert ScreenCast.node_id([], "lepton-share-1") == nil
    # Firefox's stream, not the audio sink.
    assert ScreenCast.links(objects(), one) == [{33, 41, "lepton-share-1", 40}]
    # Linked already: nothing to do.
    assert ScreenCast.links(objects([link(33, 41)]), one) == []
    assert ScreenCast.links([], one) == []

    # Two things shared: each reader gets the node it asked for (by id or serial).
    two = objects([
      node(35, %{"node.name" => "lepton-share-2", "media.class" => "Video/Source", "object.serial" => 36}),
      port(37, "output", 35),
      node(44, %{"node.name" => "firefox", "media.class" => "Stream/Input/Video", "target.object" => "36"}),
      port(45, "input", 44)
    ])
    both = one ++ [%{name: "lepton-share-2", readers: MapSet.new()}]
    assert Enum.sort(ScreenCast.links(two, both)) == [{33, 41, "lepton-share-1", 40}, {37, 45, "lepton-share-2", 44}]

    # A stream remade at a new size (another node): what read it before
    # reads it again, whatever it asked for at first.
    remade = objects([node(60, %{"node.name" => "lepton-share-3", "media.class" => "Video/Source"}), port(61, "output", 60)]) |> Enum.reject(&(&1["id"] in [31, 33]))
    assert ScreenCast.links(remade, [%{name: "lepton-share-3", readers: MapSet.new([40])}]) == [{61, 41, "lepton-share-3", 40}]
    # (without knowing that, a reader naming another node isn't linked)
    assert ScreenCast.links(remade, [%{name: "lepton-share-3", readers: MapSet.new()}]) == []
  end

  # The whole round, with stand-ins for PipeWire's programs: pipewire makes
  # its socket, gst-launch takes the frames, pw-dump shows the node. (Shell
  # builtins only: Lepton has no touch or sleep on its PATH.)
  defp fake_prefix do
    prefix = tmp("prefix")
    bin = Path.join(prefix, "usr/bin")
    File.mkdir_p!(bin)
    File.mkdir_p!(Path.join(prefix, "usr/share/pipewire"))
    File.write!(Path.join(prefix, "usr/share/pipewire/pipewire.conf"), "context.properties = {\n}\n")

    # (the streams it makes, one after another: lepton-share-1, 2, ...)
    dump = Enum.map_join(1..6, ",", &~s({"id": #{30 + &1}, "type": "PipeWire:Interface:Node", "info": {"props": {"node.name": "lepton-share-#{&1}"}}}))
    dump = "[" <> dump <> "]"

    for {name, body} <- [
          {"pipewire", ~s(: > "$PIPEWIRE_RUNTIME_DIR/pipewire-0"; while read -r x; do :; done)},
          {"gst-launch-1.0", "while read -r x; do :; done"},
          {"pw-dump", "echo '#{dump}'"},
          {"pw-link", "exit 0"}
        ] do
      File.write!(Path.join(bin, name), "#!/bin/sh\n" <> body <> "\n")
      File.chmod!(Path.join(bin, name), 0o755)
    end

    prefix
  end

  test "sharing: started for each caller, stopped by the last, or when its caller ends" do
    prefix = fake_prefix()
    opts = [prefix: prefix, runtime: tmp("runtime"), frames: fn _source -> {4, 2, :binary.copy(<<1, 2, 3, 0>>, 8)} end]

    assert {:ok, %{node: 31, width: 4, height: 2, socket: socket}} = ScreenCast.start(opts)
    assert File.exists?(socket)
    assert ScreenCast.active?()
    assert %{node: 31} = ScreenCast.info()

    # A second caller: the first's stop leaves it shared.
    test = self()
    other = spawn(fn -> send(test, {:started, ScreenCast.start(opts)}); Process.sleep(:infinity) end)
    assert_receive {:started, {:ok, %{node: 31}}}, 5000
    assert ScreenCast.stop() == :ok
    assert ScreenCast.active?()

    # The other caller ends without stopping: sharing ends with it.
    Process.exit(other, :kill)
    assert Enum.find_value(1..50, fn _ -> !ScreenCast.active?() || (Process.sleep(50) && nil) end)
  end

  test "sharing: each source its own stream; one whose size changes is remade at the new size" do
    prefix = fake_prefix()
    size = :atomics.new(1, [])
    :atomics.put(size, 1, 4)

    frames = fn
      :screen -> w = :atomics.get(size, 1); {w, 2, :binary.copy(<<1, 2, 3, 0>>, w * 2)}
      {:window, :gone} -> nil
      {:window, _} -> {3, 3, :binary.copy(<<9, 9, 9, 0>>, 9)}
    end

    opts = [prefix: prefix, runtime: tmp("runtime"), frames: frames]
    assert {:ok, %{node: 31, width: 4}} = ScreenCast.start(opts)
    assert {:ok, %{node: 32, width: 3, height: 3}} = ScreenCast.start(opts ++ [source: {:window, :a}])
    assert {:error, "nothing to share"} = ScreenCast.start(opts ++ [source: {:window, :gone}])

    # The screen gets bigger: once that has held, a stream of the new size.
    :atomics.put(size, 1, 6)
    assert Enum.find_value(1..60, fn _ -> match?(%{node: 33, width: 6}, ScreenCast.info()) || (Process.sleep(50) && nil) end)
    assert %{node: 32} = ScreenCast.info({:window, :a})

    # Each stops on its own; the last stops it all.
    assert ScreenCast.stop({:window, :a}) == :ok
    assert ScreenCast.info({:window, :a}) == nil
    assert ScreenCast.active?()
    assert ScreenCast.stop() == :ok
    refute ScreenCast.active?()
  end

  test "nothing is shared until asked" do
    refute ScreenCast.active?()
    assert ScreenCast.info() == nil
    assert ScreenCast.stop() == :ok
  end

  # The portal: what Firefox's libwebrtc expects of it.
  test "the portal's paths, properties and results" do
    assert Portal.sender_part(":1.42") == "1_42"
    assert Portal.handle_path("request", ":1.42", "webrtc1") == "/org/freedesktop/portal/desktop/request/1_42/webrtc1"
    assert Portal.handle_path("session", ":1.42", "s7") == "/org/freedesktop/portal/desktop/session/1_42/s7"

    # Properties: monitors and windows, the cursor hidden or in the picture, version 4.
    assert Wire.decode("a{sv}", Wire.encode("a{sv}", [Portal.properties()])) == [%{"AvailableSourceTypes" => 3, "AvailableCursorModes" => 3, "version" => 4}]

    # Start's results: the stream's PipeWire node, its type and size.
    [results] = Wire.decode("a{sv}", Wire.encode("a{sv}", [Portal.streams(31, 2560, 1600)]))
    assert results["streams"] == [{31, %{"source_type" => 1, "position" => {0, 0}, "size" => {2560, 1600}}}]
    [results] = Wire.decode("a{sv}", Wire.encode("a{sv}", [Portal.streams(32, 800, 600, 2)]))
    assert [{32, %{"source_type" => 2}}] = results["streams"]
  end

  test "the portal: what is shared, from what was picked and what the app asked for" do
    assert Portal.source(:cancel, 3) == :cancel
    assert Portal.source({:ok, :screen}, 1) == {:screen, 1, "your screen"}
    assert Portal.source({:ok, {:rect, 1, 2, 30, 40}}, 3) == {{:rect, 1, 2, 30, 40}, 1, "part of your screen"}
    assert Portal.source({:ok, {:window, :k, "Notes"}}, 3) == {{:window, :k}, 2, "the window “Notes”"}
    assert Portal.source({:ok, {:window, :k, ""}}, 2) == {{:window, :k}, 2, "a window"}
    # Monitors only: the window as the region it covers (the screen if it's gone).
    assert Portal.source({:ok, {:window, :k, "Notes"}}, 1, fn :k -> {5, 6, 70, 80} end) == {{:rect, 5, 6, 70, 80}, 1, "the window “Notes”"}
    assert Portal.source({:ok, {:window, :k, "Notes"}}, nil) == {:screen, 1, "your screen"}
    assert Portal.source({:error, "busy"}, 3) == :cancel
  end
end
