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

  test "GStreamer's pipeline: Photon's frames on its input, offered as the lepton-screen node" do
    args = ScreenCast.pipeline(2560, 1600, 10)
    line = Enum.join(args, " ")
    assert line =~ "fdsrc fd=0 do-timestamp=true blocksize=16384000 !"
    assert line =~ "rawvideoparse format=bgrx width=2560 height=1600 framerate=10/1 !"
    # (a frame GStreamer can't take yet is dropped, not queued)
    assert line =~ "queue max-size-buffers=2 leaky=downstream !"
    assert line =~ "pipewiresink mode=provide client-name=lepton-screen"
    assert List.last(args) == "stream-properties=props,media.class=Video/Source,node.name=lepton-screen,node.description=Screen"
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

  # pw-dump's objects, as PipeWire 1.6 gives them: the screen's node and
  # port, Firefox's stream reading video, and a link already made.
  defp objects(linked?) do
    node = fn id, props -> %{"id" => id, "type" => "PipeWire:Interface:Node", "info" => %{"props" => props}} end
    port = fn id, dir, node_id -> %{"id" => id, "type" => "PipeWire:Interface:Port", "info" => %{"direction" => dir, "props" => %{"node.id" => node_id}}} end

    [
      %{"id" => 0, "type" => "PipeWire:Interface:Core", "info" => %{}},
      node.(28, %{"node.name" => "Dummy-Driver"}),
      node.(31, %{"node.name" => "lepton-screen", "media.class" => "Video/Source"}),
      port.(33, "output", 31),
      node.(40, %{"node.name" => "webrtc-consume-stream", "media.class" => "Stream/Input/Video"}),
      port.(41, "input", 40),
      node.(50, %{"node.name" => "something-else", "media.class" => "Audio/Sink"}),
      port.(51, "input", 50)
    ] ++ if(linked?, do: [%{"id" => 60, "type" => "PipeWire:Interface:Link", "info" => %{"output-port-id" => 33, "input-port-id" => 41}}], else: [])
  end

  test "PipeWire's objects: the screen's node, and the links still to make to video streams reading" do
    assert ScreenCast.node_id(objects(false)) == 31
    assert ScreenCast.node_id([]) == nil
    # Firefox's stream, not the audio sink.
    assert ScreenCast.links(objects(false)) == [{33, 41}]
    # Linked already: nothing to do.
    assert ScreenCast.links(objects(true)) == []
    assert ScreenCast.links([]) == []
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

    dump = ~s([{"id": 31, "type": "PipeWire:Interface:Node", "info": {"props": {"node.name": "lepton-screen"}}}])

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
    opts = [prefix: prefix, runtime: tmp("runtime"), frames: fn -> {4, 2, :binary.copy(<<1, 2, 3, 0>>, 8)} end]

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

    # Properties: the screen only, the cursor hidden or in the picture, version 4.
    assert Wire.decode("a{sv}", Wire.encode("a{sv}", [Portal.properties()])) == [%{"AvailableSourceTypes" => 1, "AvailableCursorModes" => 3, "version" => 4}]

    # Start's results: the stream's PipeWire node, its type and size.
    [results] = Wire.decode("a{sv}", Wire.encode("a{sv}", [Portal.streams(31, 2560, 1600)]))
    assert results["streams"] == [{31, %{"source_type" => 1, "position" => {0, 0}, "size" => {2560, 1600}}}]
  end
end
