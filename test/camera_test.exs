defmodule Lepton.CameraTest do
  use ExUnit.Case

  alias Lepton.Camera
  alias Lepton.Camera.Window

  defp tmp(name) do
    dir = Path.join(System.tmp_dir!(), "lepton-camera-#{name}-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf(dir) end)
    dir
  end

  describe "cameras" do
    test "the video devices that capture, from sysfs; a webcam's metadata device left out" do
      sys = tmp("sys")

      for {dev, name, index} <- [{"video0", "apple-isp", "0"}, {"video2", "USB Camera", "0"}, {"video3", "USB Camera", "1"}, {"video10", "Other", "0"}] do
        File.mkdir_p!(Path.join(sys, dev))
        File.write!(Path.join([sys, dev, "name"]), name <> "\n")
        File.write!(Path.join([sys, dev, "index"]), index <> "\n")
      end

      assert Camera.devices(sys) == [
               %{node: "/dev/video0", name: "apple-isp"},
               %{node: "/dev/video2", name: "USB Camera"},
               %{node: "/dev/video10", name: "Other"}
             ]

      assert Camera.devices(tmp("none")) == []
    end

    test "ffmpeg's list of formats, colons in a description too" do
      text = """
      [video4linux2,v4l2 @ 0x1] Raw       :        nv12 :           Y/UV 4:2:0 : 1280x720 960x720 640x480
      [video4linux2,v4l2 @ 0x1] Compressed:       mjpeg :          Motion-JPEG : 1920x1080 1280x720 640x480
      [video4linux2,v4l2 @ 0x1] Raw       :     yuyv422 :           YUYV 4:2:2 : 640x480 320x240
      /dev/video0: Immediate exit requested
      """

      assert Camera.parse_formats(text) == [
               %{kind: :raw, format: "nv12", sizes: [{1280, 720}, {960, 720}, {640, 480}]},
               %{kind: :compressed, format: "mjpeg", sizes: [{1920, 1080}, {1280, 720}, {640, 480}]},
               %{kind: :raw, format: "yuyv422", sizes: [{640, 480}, {320, 240}]}
             ]
    end

    test "the biggest picture up to 1920x1080, uncompressed when it's as big" do
      raw = %{kind: :raw, format: "nv12", sizes: [{1280, 720}, {640, 480}]}
      mjpeg = %{kind: :compressed, format: "mjpeg", sizes: [{3840, 2160}, {1920, 1080}, {1280, 720}]}
      yuyv = %{kind: :raw, format: "yuyv422", sizes: [{640, 480}]}
      # A Mac's camera: NV12 only.
      assert Camera.best([raw]) == {"nv12", {1280, 720}}
      # A webcam: Motion JPEG for its big pictures (4K left out).
      assert Camera.best([yuyv, mjpeg]) == {"mjpeg", {1920, 1080}}
      # As big either way: the uncompressed one.
      assert Camera.best([%{mjpeg | sizes: [{1280, 720}]}, raw]) == {"nv12", {1280, 720}}
      # Formats it can't use, or none.
      assert Camera.best([%{kind: :raw, format: "grey", sizes: [{640, 480}]}]) == nil
      assert Camera.best([]) == nil
    end
  end

  describe "the microphone" do
    @mac [
      %{index: 0, id: "AppleJ293", name: "MacBook Pro J293", playback: [0, 1], capture: [0, 2]},
      %{index: 1, id: "AppleJ293HPAI", name: "MacBook Pro J293 High-Power Audio Interface", playback: [], capture: [0]}
    ]

    test "one plugged in first; then a Mac's internal microphones; never the loopback" do
      assert Camera.mic(@mac, []) == %{card: 1, device: 0, name: "internal microphones", kind: :mac}
      usb = %{index: 2, id: "Mic", name: "USB Microphone", playback: [], capture: [0]}
      assert Camera.mic(@mac ++ [usb], []) == %{card: 2, device: 0, name: "USB Microphone", kind: :plain}

      loop = %{index: 3, id: "Loopback", name: "Loopback", playback: [0, 1], capture: [0, 1]}
      headset = %{index: 0, id: "Generic", name: "HDA", playback: [0], capture: [0]}
      assert Camera.mic([loop, headset, usb], []) == %{card: 2, device: 0, name: "USB Microphone", kind: :plain}
      assert Camera.mic([loop, headset], []) == %{card: 0, device: 0, name: "HDA", kind: :plain}
      # Without the Mac's microphones' card: its headset jack (capture 0), never Speaker Sense (2).
      assert Camera.mic([hd(@mac)], []) == %{card: 0, device: 0, name: "MacBook Pro J293", kind: :plain}
      assert Camera.mic([loop, %{index: 4, id: "Out", name: "Speakers", playback: [0], capture: []}], []) == nil
      assert Camera.mic([], []) == nil
    end

    test "a Bluetooth headset's or speaker's: after one plugged in, before a Mac's own" do
      bt = [%{pcm: "/org/bluealsa/x", address: "E8:EE:CC:BB:D2:F8", name: "Party Speaker", channels: 1, rate: 16000}]
      usb = %{index: 2, id: "Mic", name: "USB Microphone", playback: [], capture: [0]}
      mic = %{address: "E8:EE:CC:BB:D2:F8", name: "Party Speaker", rate: 16000, kind: :bluetooth}
      assert Camera.mic(@mac, bt) == mic
      assert Camera.mic(@mac ++ [usb], bt).name == "USB Microphone"
      assert Camera.mic([], bt) == mic
      assert Camera.mic_where(mic) == "bluetooth E8:EE:CC:BB:D2:F8"
      assert Camera.mic_where(Camera.mic(@mac, [])) == "hw:1,0"

      # Read through bluez-alsa's plugin, on the voice link, mono.
      conf = Camera.mic_config(mic)
      assert conf =~ "libasound_module_pcm_bluealsa.so"
      assert conf =~ ~s(slave.pcm { type bluealsa; device "E8:EE:CC:BB:D2:F8"; profile "sco" })
      assert {~w(-f alsa -ch_layout mono -sample_rate 16000 -i lepton_mic), _} = Camera.mic_input(mic)
      env = Camera.mic_env(mic, tmp("btconf"))
      assert env["ALSA_CONFIG_PATH"] =~ "camera-mic-E8EECCBBD2F8.conf"
      assert env["LD_LIBRARY_PATH"] =~ Lepton.Bluetooth.env()["LD_LIBRARY_PATH"]
    end

    test "the sound cards' recording devices" do
      proc = tmp("proc")
      dev = tmp("dev")
      File.write!(Path.join(proc, "cards"), " 0 [AppleJ293      ]: macaudio - MacBook Pro J293\n                      MacBook Pro J293\n 1 [AppleJ293HPAI  ]: snd_soc_aop - MacBook Pro J293 HPAI\n                      x\n")
      for f <- ~w(pcmC0D0p pcmC0D1p pcmC0D0c pcmC0D2c pcmC1D0c controlC0), do: File.write!(Path.join(dev, f), "")

      assert Lepton.Sound.ALSA.cards(proc, dev) == [
               %{index: 0, id: "AppleJ293", name: "MacBook Pro J293", playback: [0, 1], capture: [0, 2]},
               %{index: 1, id: "AppleJ293HPAI", name: "MacBook Pro J293 HPAI", playback: [], capture: [0]}
             ]
    end

    test "a Mac's microphones are read as the floats they are, mixed into one, louder" do
      mac = Camera.mic(@mac, [])
      assert Camera.mic_config(mac) =~ ~s(pcm "hw:1,0"; format FLOAT_LE; channels 3; rate 48000)
      {input, filter} = Camera.mic_input(mac)
      assert input == ~w(-f alsa -ch_layout 3.0 -sample_rate 48000 -i lepton_mic)
      assert filter =~ "pan=mono|c0=0.333*c0+0.333*c1+0.333*c2,volume=40dB"

      usb = %{card: 2, device: 0, name: "USB", kind: :plain}
      # (shared: Firefox in a call and the Camera hear it at once)
      assert Camera.mic_config(usb) ==
               ~s(pcm.lepton_mic { type plug; slave.pcm "lepton_snoop" }\n) <>
                 ~s(pcm.lepton_snoop { type dsnoop; ipc_key 5382020; ipc_key_add_uid false; ipc_perm 0666; slave { pcm "hw:2,0"; period_size 1024; buffer_size 65536 } }\n)

      assert Camera.mic_config(mac) =~ "type dsnoop; ipc_key 5382010;"

      dir = tmp("conf")
      env = Camera.mic_env(mac, dir)
      [_alsa, conf] = String.split(env["ALSA_CONFIG_PATH"], ":")
      assert File.read!(conf) == Camera.mic_config(mac)
      assert env["LD_LIBRARY_PATH"]
    end

    test "how loud: volumedetect's lines; silence" do
      out = "[Parsed_volumedetect_0 @ 0x1] mean_volume: -41.3 dB\n[Parsed_volumedetect_0 @ 0x1] max_volume: -12.0 dB\n"
      assert Camera.loudness(out) == {"-41.3", "-12.0"}
      assert Camera.loudness("max_volume: -inf dB") == {"?", "-inf"}
      assert Camera.loudness("") == {"?", "?"}
      assert Camera.silent?("-inf")
      assert Camera.silent?("-91.0")
      refute Camera.silent?("-12.0")
      refute Camera.silent?("?")
    end
  end

  describe "ffmpeg's arguments" do
    @mode {"nv12", {1280, 720}}

    # ffmpeg 9 dropped two options, and the microphone and the Camera stopped
    # working: where ffmpeg is installed, it must take what it's given.
    # (ALSA's `null` is the microphone: silence, for as long as it's read)
    test "the installed ffmpeg takes them: each kind of microphone gives sound, a camera that isn't there is all that's wrong" do
      if Lepton.FFmpeg.installed?() do
        dir = tmp("ffargs")
        plain = %{card: 1, device: 0, name: "USB", kind: :plain}
        env = Camera.mic_env(plain, dir)
        File.write!(Path.join(dir, "camera-mic-1-0.conf"), "pcm.lepton_mic { type null }\n")
        run = fn args -> System.cmd(Lepton.FFmpeg.program("ffmpeg"), args, env: Enum.to_list(env), stderr_to_stdout: true) end

        for mic <- [plain, %{plain | kind: :mac}, %{address: "E8:EE:CC:BB:D2:F8", name: "Headset", rate: 16000, kind: :bluetooth}] do
          file = Path.join(dir, "#{mic.kind}.wav")
          {out, status} = run.(Camera.mic_args(mic, 1, file))
          assert status == 0, "#{mic.kind}: #{out}"
          assert File.stat!(file).size > 10_000
        end

        # A video's sound, levelled: a quiet tone comes out much louder, a
        # loud one no louder than it may be; near silence stays quiet.
        for {db, range} <- [{-40, -25..-12}, {-6, -16..-3}, {-75, -90..-55}] do
          filters = Enum.join(["volume=#{db}dB" | Camera.leveller(plain)], ",")
          {out, 0} = run.(~w(-hide_banner -nostdin -f lavfi -i sine=frequency=300:duration=6:sample_rate=48000) ++ ["-af", "volume=18dB," <> filters <> ",volumedetect", "-f", "null", "-"])
          {mean, _} = Camera.loudness(out)
          assert round(String.to_float(mean)) in range, "#{db} dB in, #{mean} dB out"
        end

        # Recording with the window's preview, as it happens (a pretend
        # camera and microphone, in real time): the pictures keep coming.
        # (a leveller that looked ahead froze them for seconds)
        args = Camera.record_args("/dev/video0", @mode, plain, "#{dir}/live.mp4", preview: {320, 180}, seconds: 4)
        {_, rest} = Enum.split(args, Enum.find_index(args, &(&1 == "lepton_mic")) + 1)
        input = ~w(-hide_banner -loglevel error -y -re -f lavfi -i testsrc2=size=1280x720:rate=30,format=nv12 -re -f lavfi -i sine=frequency=300:sample_rate=48000)
        exe = Lepton.FFmpeg.program("ffmpeg")
        port = Port.open({:spawn_executable, exe}, [:binary, :exit_status, args: input ++ rest, env: for({k, v} <- env, do: {to_charlist(k), to_charlist(v)})])
        times = picture_times(port, 320 * 180 * 4)
        assert length(times) >= 90
        longest = Enum.zip_with(times, tl(times), &(&2 - &1)) |> Enum.max()
        assert longest < 1_500, "the pictures stopped for #{longest} ms"

        for args <- [Camera.preview_args("/dev/no-camera", @mode, 64, 36), Camera.photo_args("/dev/no-camera", @mode, "#{dir}/p.jpg"), Camera.record_args("/dev/no-camera", @mode, plain, "#{dir}/v.mp4")] do
          {out, status} = run.(args)
          assert status != 0
          assert out =~ "No such file or directory" and not (out =~ ~r/option|Unrecognized/i), out
        end
      end
    end

    # When each whole picture came (ms), until `port`'s program has written
    # its file's length in pictures (-t is the file's: the preview goes on).
    defp picture_times(port, size, buf \\ 0, times \\ []) do
      receive do
        {^port, {:data, d}} ->
          n = buf + byte_size(d)
          times = List.duplicate(System.monotonic_time(:millisecond), div(n, size)) ++ times

          if length(times) >= 120 do
            Port.command(port, "q")
            assert_receive {^port, {:exit_status, 0}}, 5_000
            Enum.reverse(times)
          else
            picture_times(port, size, rem(n, size), times)
          end

        {^port, {:exit_status, _}} ->
          Enum.reverse(times)
      after
        8_000 -> Port.close(port); Enum.reverse([System.monotonic_time(:millisecond) | times])
      end
    end

    test "a recorder that's stuck finishing is stopped; one still at work isn't" do
      if File.exists?("/bin/sh") and File.exists?("/proc/self/io") do
        port = Port.open({:spawn_executable, "/bin/sh"}, [:binary, :exit_status, args: ["-c", "echo ready; read x; echo $x; read y"]])
        assert_receive {^port, {:data, "ready\n"}}, 2_000
        {:os_pid, pid} = Port.info(port, :os_pid)
        st = %{mode: :finishing, port: port}
        before = Window.progress(pid)
        assert is_integer(before)
        assert Window.progress(nil) == nil

        # It writes: left alone.
        Port.command(port, "more\n")
        assert_receive {^port, {:data, "more\n"}}, 2_000
        assert {:noreply, ^st} = Window.handle_info({:finishing, port, before}, st)
        refute_receive {^port, {:exit_status, _}}, 200

        # Nothing since: stopped, and the window hears of it.
        assert {:noreply, ^st} = Window.handle_info({:finishing, port, Window.progress(pid)}, st)
        assert_receive {^port, {:exit_status, _}}, 2_000
      end
    end

    test "the pictures: the camera's own format and size, scaled and mirrored for the window" do
      args = Camera.preview_args("/dev/video0", @mode, 640, 360)
      assert Enum.join(args, " ") =~ "-f v4l2 -timestamps mono2abs -input_format nv12 -video_size 1280x720 -i /dev/video0"
      assert Enum.join(args, " ") =~ "-vf scale=640:360,hflip,format=bgr0 -f rawvideo pipe:1"
    end

    test "a photo: a frame after the first second, as JPEG (not mirrored)" do
      args = Camera.photo_args("/dev/video0", @mode, "/home/a/Pictures/p.jpg")
      assert ["-vf", "select=gte(n\\,30)", "-frames:v", "1" | _] = Enum.drop_while(args, &(&1 != "-vf"))
      assert List.last(args) == "/home/a/Pictures/p.jpg"
      refute Enum.any?(args, &(&1 =~ "hflip"))
    end

    test "a video: H.264 and AAC in MP4, the pictures on stdout too; without a microphone, no sound" do
      mic = %{card: 1, device: 0, name: "internal microphones", kind: :mac}
      args = Camera.record_args("/dev/video0", @mode, mic, "/v.mp4", preview: {640, 360})
      text = Enum.join(args, " ")
      assert text =~ "-i /dev/video0 -f alsa"
      assert text =~ "-map 0:v -c:v libx264"
      assert text =~ "-map 1:a -af pan=mono"
      assert text =~ "-c:a aac -b:a 128k -movflags +faststart /v.mp4 -map 0:v -vf scale=640:360,hflip"
      refute "-nostdin" in args

      # (a Mac's microphones are made louder as they're read; a USB one's sound is levelled here)
      refute text =~ "compand"
      usb = Camera.record_args("/dev/video0", @mode, %{card: 1, device: 0, name: "USB", kind: :plain}, "/v.mp4")
      assert Enum.join(usb, " ") =~ "-map 1:a -af aresample=async=1,highpass=f=80,compand="

      silent = Camera.record_args("/dev/video0", @mode, nil, "/v.mp4", seconds: 5)
      refute Enum.any?(silent, &(&1 in ["-f alsa", "1:a", "aac"]))
      assert Enum.join(silent, " ") =~ "-t 5 -movflags +faststart /v.mp4"
      assert List.last(silent) == "/v.mp4"
    end

    test "a microphone test: its sound into a file, measured" do
      args = Camera.mic_args(%{card: 2, device: 0, name: "USB", kind: :plain}, 5, "/m.wav")
      # (a second more, its start dropped: the click of a microphone starting)
      assert Enum.join(args, " ") =~ "-i lepton_mic -t 6 -af aresample=async=1,atrim=start=1,asetpts=PTS-STARTPTS,volumedetect /m.wav"
    end
  end

  describe "files" do
    test "named by the time, never over one there" do
      dir = tmp("files")
      t = ~N[2026-12-07 07:01:23]
      assert Camera.new_file(dir, "Photo", ".jpg", t) == Path.join(dir, "Photo 2026-12-07 07.01.23.jpg")
      File.write!(Path.join(dir, "Photo 2026-12-07 07.01.23.jpg"), "")
      assert Camera.new_file(dir, "Photo", ".jpg", t) == Path.join(dir, "Photo 2026-12-07 07.01.23 (2).jpg")
      assert Camera.folder("/home/a", :photo) == "/home/a/Pictures"
      assert Camera.folder("/home/a", :video) == "/home/a/Videos"
    end
  end

  describe "the window" do
    test "keys, buttons, the recording's time" do
      assert Window.action("SPC") == :photo
      assert Window.action("r") == :record
      assert Window.action("ESC") == :close
      assert Window.action("x") == nil
      assert [{:record, 544, 88, "Record"}, {:photo, 448, 88, "Photo"}] = Window.buttons(640, :preview)
      assert [{:record, _, _, "Stop"}, _] = Window.buttons(640, :recording)
      assert Window.clock(7_400) == "0:07"
      assert Window.clock(750_000) == "12:30"
      assert Window.clock(3_723_000) == "1:02:03"
    end

    test "a picture in the middle of the window's area, cut to fit" do
      black = <<0, 0, 0, 0>>
      p = <<1, 1, 1, 1>>
      area = :binary.copy(black, 4 * 2)
      # 2x2 in 4x2: columns 1 and 2
      assert Window.place(area, 4, 2, :binary.copy(p, 4), 2, 2) == black <> p <> p <> black <> black <> p <> p <> black
      # 4x4 in 2x2: its middle
      frame = for r <- 0..3, c <- 0..3, into: <<>>, do: <<r, c, 0, 0>>
      assert Window.place(:binary.copy(black, 4), 2, 2, frame, 4, 4) == <<1, 1, 0, 0, 1, 2, 0, 0, 2, 1, 0, 0, 2, 2, 0, 0>>
    end

    test "on the desktop: the Camera window, saying what's missing when there's no camera" do
      alias Lepton.Photon
      dir = "/tmp/lpc-#{System.unique_integer([:positive])}"
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf(dir) end)
      out = Photon.Output.file(Path.join(dir, "fb"), 800, 500)
      {:ok, ph} = Photon.start(output: out, socket: Path.join(dir, "wayland-0"), wm: "classic")
      on_exit(fn -> if Process.alive?(ph), do: Photon.stop(ph) end)
      home = tmp("home")

      {:ok, win} = Window.start(env: %{"XDG_RUNTIME_DIR" => dir, "WAYLAND_DISPLAY" => "wayland-0", "HOME" => home}, user: "root")
      assert eventually(fn -> match?([%{app_id: "lepton.camera", title: "Camera"}], Photon.info(ph).windows) end)

      if Camera.problem() do
        assert eventually(fn -> :sys.get_state(win).mode == :error end)
        assert :sys.get_state(win).status == Camera.problem()
        # A photo or a video then does nothing.
        [%{x: x, y: y, width: w, height: h}] = Photon.info(ph).windows
        {dx, dy} = Photon.WM.Classic.content_offset()
        Photon.input(ph, {:abs_px, x + dx + w - 150, y + dy + h - 20, 0})
        Photon.input(ph, {:button, 0x110, true})
        Photon.input(ph, {:button, 0x110, false})
        Photon.sync(ph)
        assert :sys.get_state(win).mode == :error
      end

      ref = Process.monitor(win)
      for {k, down} <- [{16, true}, {16, false}], do: Photon.input(ph, {:key, k, down})
      assert_receive {:DOWN, ^ref, _, _, _}, 5000
    end
  end

  defp eventually(fun, tries \\ 100) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(50); eventually(fun, tries - 1)
    end
  end
end
