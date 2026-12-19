defmodule Lepton.SoundTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Sound
  alias Lepton.Sound.ALSA

  test "hw_params: 608 bytes, interleaved S16_LE, the rate and channels asked for" do
    p = ALSA.hw_params_struct(44100, 2)
    assert byte_size(p) == 608
    # access mask: RW_INTERLEAVED (bit 3); format mask: S16_LE (bit 2)
    assert <<0::32, 8::little-32, _::binary-28, 4::little-32, _::binary>> = p
    assert ALSA.interval(p, 2) == {2, 2}
    assert ALSA.interval(p, 3) == {44100, 44100}
    assert ALSA.interval(p, 9) == {0, 0xFFFFFFFF}
  end

  test "sound cards, their playback and recording devices" do
    proc = tmp_dir("asound")
    dev = tmp_dir("snd")

    File.write!(Path.join(proc, "cards"), """
     0 [Intel          ]: HDA-Intel - HDA Intel
                          HDA Intel at 0x10010000 irq 38
     1 [Headset        ]: USB-Audio - USB Headset
                          Logitech USB Headset at usb-0000:00:02.0-1.3, full speed
    """)

    for f <- ~w(controlC0 pcmC0D0p pcmC0D0c controlC1 pcmC1D0p pcmC1D3p), do: File.write!(Path.join(dev, f), "")

    assert ALSA.cards(proc, dev) == [
             %{index: 0, id: "Intel", name: "HDA Intel", playback: [0], capture: [0]},
             %{index: 1, id: "Headset", name: "USB Headset", playback: [0, 3], capture: []}
           ]
  end

  test "a Mac's speakers: the models speakersafetyd protects, and the card with speaker sense" do
    alias Lepton.Sound.Speakers
    dir = tmp_dir("speakers")
    dt = fn name, text -> Path.join(dir, name) |> tap(&File.write!(&1, text)) end

    assert Speakers.model(dt.("j293", "apple,j293\0apple,t8103\0apple,arm-platform\0")) == {:ok, "j293"}
    # (one Asahi doesn't turn on yet, and a VM)
    assert Speakers.model(dt.("j180", "apple,j180d\0apple,t6022\0")) == :error
    assert Speakers.model(dt.("vm", "linux,dummy-virt\0")) == :error
    assert Speakers.model(Path.join(dir, "none")) == :error

    # The profiles in the image are the models' names.
    assert Speakers.args() == ["-c", "/usr/share/speakersafetyd/", "-m", "7"]

    proc = tmp_dir("speakers-asound")
    File.mkdir_p!(Path.join(proc, "card0"))
    File.write!(Path.join(proc, "card0/id"), "Headset\n")
    assert Speakers.card(proc) == nil
    File.mkdir_p!(Path.join(proc, "card1/pcm2c"))
    File.write!(Path.join(proc, "card1/id"), "AppleJ293\n")
    assert Speakers.card(proc) == 1

    # The speakers play from the card's second (Secondary) device, one
    # channel for each amplifier: on its first (Primary), the amplifiers
    # sent no sense data and the kernel locked the speakers again.
    mac = [%{name: "Speaker Playback Mux"}, %{name: "Headphone Playback Mux"}, %{name: "Left Front Speaker Playback Volume"}]
    assert Speakers.routing(mac, {:ok, "j293"}) == {1, 4, [{"Headphone Playback Mux", 0}, {"Speaker Playback Mux", 1}]}
    assert {1, 6, _} = Speakers.routing(mac, {:ok, "j314"})
    assert {1, 2, _} = Speakers.routing(mac, {:ok, "j274"})
    assert Speakers.routing([%{name: "Master Playback Volume"}], {:ok, "j293"}) == nil

    # Stereo onto them: left on the even channels, right on the odd (as
    # heard on a j293: 0 and 2 left, 1 and 3 right), mixed by dmix.
    assert Sound.mix(0, 1, 4) ==
             ~s(pcm.lepton_mix { type route; slave { pcm "lepton_dmix"; channels 4 }; ttable { 0.0 1 1.1 1 0.2 1 1.3 1 } }\n) <>
               ~s(pcm.lepton_dmix { type dmix; ipc_key 5381000; ipc_key_add_uid false; ipc_perm 0666; slave { pcm "hw:0,1"; format S16_LE; rate 48000; channels 4; period_size 1024; buffer_size 8192 } })
    # (other cards: their first device, in stereo, as before)
    assert Sound.mix(1) =~ ~r/^pcm.lepton_mix \{ type dmix; ipc_key 5381001; .*slave \{ pcm "hw:1"; .*channels 2;/
    card = %{type: :alsa, index: 0, software: true, device: 1, channels: 4, playback: [0, 1]}
    assert Sound.alsa_config(%{card: card}) =~ ~s(slave.pcm "lepton_mix"; control { name "Lepton Playback Volume"; card 0 })
    assert Sound.alsa_config(%{card: card}) =~ ~s(pcm "hw:0,1")

    # No Mac: nothing to say.
    assert Speakers.status() == :none

    # Starting it: at once the first time, whatever Erlang's monotonic
    # clock reads (its origin is arbitrary, often far below 0: comparing it
    # with 0 kept speakersafetyd from ever starting); after it stopped, once
    # the wait is over.
    now = -576_460_751_890
    assert Speakers.due?(nil, now)
    assert Speakers.due?(now - 1, now) and Speakers.due?(now, now)
    refute Speakers.due?(now + 2_000, now)
  end

  # Firefox asks alsa-lib for 44.1 kHz first: passed on to bluez-alsa's
  # plugin, that changed the headphones' codec configuration, which
  # headphones such as Soundcore's refuse, losing their audio. `plug`
  # converts to what they play instead.
  test "headphones: Firefox's ALSA default plays at the headphones' own rate and channels" do
    card = %{type: :bluetooth, id: "bt:E8:EE:CC:BB:D2:F8", rate: 48000, channels: 2}
    conf = Sound.alsa_config(%{card: card})
    assert conf =~ ~s(pcm.!default { type plug; slave { pcm { type bluealsa; device "E8:EE:CC:BB:D2:F8"; profile "a2dp" }; rate 48000; channels 2; format S16_LE } })
    assert conf =~ "libasound_module_pcm_bluealsa.so"
    assert conf =~ "ctl.!default { type bluealsa }"
    # (rate unknown: the plugin's own)
    assert Sound.alsa_config(%{card: Map.drop(card, [:rate])}) =~ ~s(slave.pcm { type bluealsa; device "E8:EE:CC:BB:D2:F8")
    assert Sound.alsa_config(%{card: nil}) == ""
  end

  # Calls in Firefox (Zoom, Meet): ALSA's default records from the
  # Camera's microphone; without one it only plays, as before.
  test "Firefox's ALSA default records from the microphone" do
    card = %{index: 0, id: "PCH", playback: [0], software: false}
    mic = %{card: 3, device: 0, name: "AK5370", kind: :plain}
    plain = Sound.alsa_config(%{card: card})
    assert plain =~ ~s(pcm.!default { type plug; slave.pcm "lepton_mix" })

    conf = Sound.alsa_config(%{card: card, mic: mic})
    assert conf =~ ~s(pcm.lepton_out { type plug; slave.pcm "lepton_mix" })
    assert conf =~ ~s(pcm.!default { type asym; playback.pcm "lepton_out"; capture.pcm "lepton_mic" })
    assert conf =~ ~s(pcm.lepton_snoop { type dsnoop; ipc_key 5382030;)
    assert conf =~ ~s(slave { pcm "hw:3,0";)
    assert length(String.split(conf, "pcm.!default")) == 2

    # (no speakers, a microphone: it records)
    assert Sound.alsa_config(%{card: nil, mic: mic}) =~ ~s(pcm.!default { type asym; capture.pcm "lepton_mic" })
    assert Sound.alsa_config(%{card: nil, mic: nil}) == ""
  end

  # Headphones connected while the Radio played: it stayed on the Mac's
  # speakers, at the headphones' gain (1.0, their volume being
  # bluealsa's), so at full volume. A stream now moves to where sound
  # goes, at that output's volume, and back when they go.
  test "a stream that is playing moves to headphones that connect, and back when they go" do
    dir = tmp_dir("sound-move")

    fake = fn name ->
      path = Path.join(dir, name)
      # (inside Lepton, cat is busybox's, not on the path)
      cat = if File.exists?("/bin/busybox"), do: "/bin/busybox cat", else: "cat"
      File.write!(path, "#!/bin/sh\nexec #{cat} >> #{Path.join(dir, name <> ".raw")}\n")
      File.chmod!(path, 0o755)
      path
    end

    before_env = Application.get_env(:lepton, :sound_programs)
    before = :persistent_term.get({Sound, :status}, nil)
    Application.put_env(:lepton, :sound_programs, %{aplay: fake.("aplay"), bluealsa_cli: fake.("bluealsa-cli")})

    speakers = %{index: 9, id: "9", name: "Speakers", playback: [0], device: 0, channels: 2, master: nil, hardware: [], software: true}
    headphones = %{type: :bluetooth, index: nil, id: "bt:E8:EE:CC:BB:D2:F8", name: "soundcore", pcm: "/org/bluealsa/hci0/dev_E8_EE_CC_BB_D2_F8/a2dpsrc/sink", rate: 48000, channels: 2}
    on = fn card -> :persistent_term.put({Sound, :status}, %{volume: 50, muted: false, card: card, cards: [speakers, headphones]}) end

    try do
      on.(speakers)
      gain = Sound.soft_gain(Sound.soft_value(50))
      # 10 ms chunks of one value: 3 on the speakers, 3 on the headphones, 2 back.
      chunk = String.duplicate(<<10000::little-signed-16>>, 480 * 2)

      chunks =
        Stream.map(1..8, fn i ->
          if i == 4, do: on.(headphones)
          if i == 7, do: on.(speakers)
          chunk
        end)

      assert Sound.play(chunks, 48000, 2) == :ok

      read = fn name, size ->
        file = Path.join(dir, name <> ".raw")
        Enum.find_value(1..50, fn _ -> (File.exists?(file) and File.stat!(file).size >= size and File.read!(file)) || (Process.sleep(20) && nil) end)
      end

      samples = fn data -> data |> then(&for(<<s::little-signed-16 <- &1>>, do: s)) |> Enum.uniq() end
      # The speakers: their volume, never the headphones' full scale.
      assert samples.(read.("aplay", 5 * byte_size(chunk))) == [round(10000 * gain)]
      assert byte_size(read.("aplay", 5 * byte_size(chunk))) == 5 * byte_size(chunk)
      # The headphones: as is (bluealsa's volume).
      assert read.("bluealsa-cli", 3 * byte_size(chunk)) == String.duplicate(chunk, 3)
    after
      if before, do: :persistent_term.put({Sound, :status}, before), else: :persistent_term.erase({Sound, :status})
      if before_env, do: Application.put_env(:lepton, :sound_programs, before_env), else: Application.delete_env(:lepton, :sound_programs)
    end
  end

  # Firefox kept the headphones open (bluez-alsa lets one program play to
  # them), and the Radio found them busy. Behind their mixer (the loopback
  # card, Lepton.Sound.Bridge) they're played to as a card: by everything.
  test "headphones behind their mixer: Firefox and Lepton's sounds play to the loopback card's dmix" do
    card = %{type: :bluetooth, id: "bt:E8:EE:CC:BB:D2:F8", pcm: "/org/bluealsa/hci0/dev_E8_EE_CC_BB_D2_F8/a2dpsrc/sink", rate: 48000, channels: 2, loop: 3}
    conf = Sound.alsa_config(%{card: card})
    assert conf =~ ~s(pcm.!default { type plug; slave.pcm "lepton_mix" })
    assert conf =~ ~s(pcm.lepton_mix { type dmix; ipc_key 5381003;) and conf =~ ~s(pcm "hw:3")
    refute conf =~ "bluealsa"
    # (no mixer yet: the headphones' own plugin, as before)
    assert Sound.alsa_config(%{card: Map.delete(card, :loop)}) =~ "type bluealsa"
    assert Lepton.Sound.Bridge.capture_config(3) =~ ~s(pcm "hw:3,1,0"; rate 48000; channels 2)
    assert Lepton.Sound.Bridge.loop_card([%{index: 0, id: "J293"}, %{index: 3, id: "Loopback"}]) == 3
    assert Lepton.Sound.destination(%{type: :alsa, card: 3, device: 0, channels: 2}) == {:alsa, 3, 0, 2}
  end

  # Inside Lepton: the loopback card, its mixer, and the bridge to a
  # stand-in for bluealsa-cli, busy at first (Firefox had the headphones).
  @tag :native
  test "headphones' mixer: two streams at once reach the headphones, at their rate, once they're free" do
    n = Lepton.Sound.Bridge.setup()
    assert is_integer(n)
    dir = tmp_dir("bt-bridge")
    out = Path.join(dir, "out.raw")
    free = Path.join(dir, "free")
    fake = Path.join(dir, "bluealsa-cli")
    File.write!(fake, "#!/bin/sh\n[ -e #{free} ] || { echo \"Couldn't open PCM: Resource busy\"; exit 1; }\nexec /bin/busybox cat >> #{out}\n")
    File.chmod!(fake, 0o755)
    {:ok, pid} = Lepton.Sound.Bridge.start(card: n, pcm: "/org/bluealsa/test", rate: 44100, channels: 2, program: fake, env: [])

    try do
      Process.sleep(500)
      assert Process.alive?(pid)
      refute File.exists?(out)
      File.write!(free, "")
      Process.sleep(1_500)

      # Two players at once (the Radio and Firefox), through the mixer.
      env = [{~c"ALSA_CONFIG_DIR", ~c"/usr/share/alsa"}, {~c"ALSA_CONFIG_PATH", ~c"/usr/share/alsa/alsa.conf:#{Sound.mix_config(n, 0, 2)}"}]

      players =
        for hz <- [440, 660] do
          tone = Sound.convert(Sound.tone(hz, 700), 48000, 1, %{rate: 48000, channels: 2}, 1.0)
          port = Port.open({:spawn_executable, "/usr/libexec/lepton/aplay"}, [:binary, :exit_status, :stderr_to_stdout, args: ~w(-q -t raw -f S16_LE -r 48000 -c 2 -D lepton_mix), env: env])
          Port.command(port, tone)
          port
        end

      Process.sleep(1_200)
      for p <- players, do: Port.close(p)
      Process.sleep(300)
      data = File.read!(out)
      samples = for <<s::little-signed-16 <- data>>, do: s
      # (sound, not only the silence it passes when nothing plays)
      assert Enum.count(samples, &(abs(&1) > 1000)) > 10_000
      # (about 44,100 frames a second, stereo: the headphones' rate)
      assert_in_delta byte_size(data) / 4 / 44100, 2.5, 1.0
    after
      Lepton.Sound.Bridge.stop(pid)
    end
  end

  test "the software volume follows softvol: linear in dB from -51 dB, silent at 0" do
    assert Sound.soft_value(100) == 255
    assert Sound.soft_value(0) == 0
    assert Sound.soft_gain(255) == 1.0
    assert Sound.soft_gain(0) == 0.0
    assert_in_delta Sound.soft_gain(Sound.soft_value(80)), 0.309, 0.001
    assert Sound.soft_gain(1) < 0.003
  end

  test "frames are converted to what the device plays: channels, rate, volume" do
    mono = <<1000::little-signed-16, -2000::little-signed-16>>
    stereo = %{rate: 48000, channels: 2}
    assert Sound.convert(mono, 48000, 1, stereo, 1.0) == <<1000::little-16, 1000::little-16, -2000::little-signed-16, -2000::little-signed-16>>
    assert Sound.convert(mono, 48000, 1, %{rate: 48000, channels: 1}, 0.5) == <<500::little-16, -1000::little-signed-16>>
    # Down to mono: the average.
    assert Sound.convert(<<100::little-16, 300::little-16>>, 48000, 2, %{rate: 48000, channels: 1}, 1.0) == <<200::little-16>>
    # 24 kHz to 48 kHz: twice the frames, in between interpolated.
    up = Sound.convert(<<0::little-16, 1000::little-16>>, 24000, 1, %{rate: 48000, channels: 1}, 1.0)
    assert for(<<s::little-signed-16 <- up>>, do: s) == [0, 500, 1000, 1000]
    # No clipping past 16 bits.
    assert Sound.convert(<<30000::little-16>>, 48000, 1, %{rate: 48000, channels: 1}, 2.0) == <<32767::little-16>>
  end

  test "tones and WAV files: 8, 16, 24-bit and float samples, extra chunks skipped" do
    tone = Sound.tone(1000, 100)
    assert byte_size(tone) == 4800 * 2
    samples = for <<s::little-signed-16 <- tone>>, do: s
    assert hd(samples) == 0 and Enum.max(samples) <= 12000 and Enum.max(samples) > 11000

    dir = tmp_dir("wav")

    wav = fn name, tag, bits, channels, data ->
      fmt = <<tag::little-16, channels::little-16, 22050::little-32, 0::32, 0::16, bits::little-16>>
      body = "WAVE" <> "fmt " <> <<16::little-32>> <> fmt <> "LIST" <> <<3::little-32, "abc", 0>> <> "data" <> <<byte_size(data)::little-32>> <> data
      path = Path.join(dir, name)
      File.write!(path, "RIFF" <> <<byte_size(body)::little-32>> <> body)
      path
    end

    p16 = wav.("a.wav", 1, 16, 2, <<1::little-16, 2::little-16>>)
    assert {:ok, %{rate: 22050, channels: 2, bits: 16, float: false, size: 4} = info} = Sound.wav_info(p16)
    assert {:ok, <<1::little-16, 2::little-16>>} = :file.read_file(p16) |> then(fn {:ok, b} -> {:ok, binary_part(b, info.offset, 4)} end)

    assert {:ok, %{bits: 8}} = Sound.wav_info(wav.("b.wav", 1, 8, 1, <<128, 255>>))
    assert Sound.to_s16(<<128, 255, 0>>, %{bits: 8}) == <<0::16, 127 * 256::little-16, -32768::little-signed-16>>
    assert Sound.to_s16(<<0, 0x34, 0x12>>, %{bits: 24}) == <<0x1234::little-16>>
    assert Sound.to_s16(<<0.5::little-float-32, -2.0::little-float-32>>, %{bits: 32, float: true}) == <<16384::little-16, -32767::little-signed-16>>
    assert {:ok, %{float: true}} = Sound.wav_info(wav.("c.wav", 3, 32, 1, <<0::32>>))
    assert {:error, "unsupported WAV encoding" <> _} = Sound.wav_info(wav.("d.wav", 2, 4, 1, <<0>>))
    File.write!(Path.join(dir, "e.wav"), "not a wav file at all")
    assert {:error, "not a WAV file"} = Sound.wav_info(Path.join(dir, "e.wav"))
  end

  test "the microphone's level: which control, percents, and remembered for each microphone" do
    c = fn name, type, max -> %{numid: 1, name: name, type: type, count: 1, min: 0, max: max, user: false} end
    # (the AK5370's, a USB microphone)
    usb = [c.("Capture Channel Map", :integer, 36), c.("Mic Capture Switch", :boolean, 1), c.("Mic Capture Volume", :integer, 78)]
    assert %{name: "Mic Capture Volume"} = level = Sound.mic_control(usb)
    assert %{name: "Capture Volume"} = Sound.mic_control([c.("Master Playback Volume", :integer, 87), c.("Capture Volume", :integer, 63)])
    assert Sound.mic_control([c.("Master Playback Volume", :integer, 87), c.("Capture Volume", :integer, 0)]) == nil
    assert Sound.percent(level, 58) == 74
    assert Sound.from_percent(level, 74) == 58
    assert {Sound.from_percent(level, 0), Sound.from_percent(level, 100)} == {0, 78}
    for p <- 0..100, wide = %{level | min: -100, max: 900}, do: assert(Sound.percent(wide, Sound.from_percent(wide, p)) == p)

    st = %{volume: 40, muted: true, chosen: nil, mics: %{"AK5370" => 90, "Yeti = best" => 55}}
    assert Sound.parse(Sound.format(st)) == st
    assert Sound.parse("volume=40\nmuted=false\ncard=x\nmic=what\nnew=1\n") == %{volume: 40, muted: false, chosen: "x"}

    assert {"", 2} = sh("volume mic loud")
    assert {"", 2} = sh("volume mic 101")
    assert {"", 2} = sh("volume mic +-5")
    assert {"", 2} = sh("volume mic 5 6")

    case Sound.mic_level() do
      {:ok, %{name: name, level: n}} -> assert {"Microphone: #{n}% on #{name}\n", 0} == sh("volume mic")
      {:error, why} -> assert {"volume: #{why}\n", 1} == sh("volume mic 2>&1")
    end
  end

  test "commands without a sound card" do
    if Lepton.Sound.status().cards == [] do
      assert {"No sound card. Add a sound device to the VM (UTM: Sound), or plug in USB audio.\n", 0} = sh("sound")
      assert {out, 0} = sh("volume")
      assert out =~ ~r/^Volume: \d+%.*\(no sound card\)/
      assert {"", 1} = sh("beep")
    end

    assert {"", 2} = sh("volume loud")
    assert {"", 2} = sh("volume 101")
    assert {"", 2} = sh("beep 5")
    assert {"", 2} = sh("play")
  end

  # Inside Lepton: the image carries speakersafetyd for a Mac's speakers,
  # with the libraries it needs; a VM leaves it unstarted.
  @tag :native
  test "the image has speakersafetyd, its profiles and libraries; a VM doesn't start it" do
    assert File.exists?("/usr/libexec/lepton/speakersafetyd")
    for m <- Lepton.Sound.Speakers.models(), do: assert(File.exists?("/usr/share/speakersafetyd/apple/#{m}.conf"), m)
    assert File.exists?("/usr/lib/musl/libgcc_s.so.1") and File.exists?("/usr/lib/musl/libasound.so.2")
    assert Lepton.Sound.Speakers.status() == :none
  end

  # Inside Lepton: `mix lepton.qemu --test` gives the VM Intel HD Audio,
  # which QEMU records to a file.
  @tag :native
  # (The card's own Master is held at full: UTM's QEMU passes it to its
  # display client rather than apply it.)
  test "the VM's sound card: the volume is Lepton's software control; tones and WAV files play" do
    assert Enum.find_value(1..30, fn _ -> Sound.status().card || (Process.sleep(200) && nil) end)
    %{card: card} = Sound.status()
    assert card.name =~ "HDA"
    assert card.software and card.master.name == "Lepton Playback Volume"
    assert [{%{name: "Master Playback Volume"} = hw, max}, {%{name: "Master Playback Switch"} = sw, 1}] = card.hardware
    before = Sound.status()

    try do
      assert {:ok, %{volume: 30}} = Sound.set_volume(30)
      assert {:ok, [v, v]} = ALSA.read(card.index, card.master)
      assert v == Sound.soft_value(30)
      assert {:ok, [^max, ^max]} = ALSA.read(card.index, hw)
      assert {:ok, %{muted: true}} = Sound.mute(true)
      assert {:ok, [0, 0]} = ALSA.read(card.index, card.master)
      assert {:ok, [1, 1]} = ALSA.read(card.index, sw)
      assert {:ok, out} = Sound.output()
      assert out.gain == 0.0
      assert {:ok, %{muted: false, volume: 40}} = Sound.change(10)
      assert {:ok, [v, v]} = ALSA.read(card.index, card.master)
      assert v == Sound.soft_value(40)
      assert Sound.alsa_config() =~ ~s(name "Lepton Playback Volume")
      # (mixed: Firefox opens a stream for each tab that plays)
      assert Sound.alsa_config() =~ ~r/softvol; slave.pcm "lepton_mix".*\n.*type dmix/
      # (where Firefox reads it, written whole: alsa-lib may read it any time)
      assert File.read!(Sound.write_alsa_config()) == Sound.alsa_config()
      refute File.exists?("/run/lepton/asound.conf.new")

      assert Sound.beep(440, 100) == :ok
      # Several at once, through the mixer Firefox plays through (the Radio and a video)
      assert File.exists?("/usr/libexec/lepton/aplay")
      t0 = System.monotonic_time(:millisecond)
      tasks = for hz <- [440, 550, 660], do: Task.async(fn -> Sound.play([Sound.tone(hz, 600)], 48_000, 1) end)
      assert Enum.map(tasks, &Task.await(&1, 10_000)) == [:ok, :ok, :ok]
      # (together, not one after another)
      assert System.monotonic_time(:millisecond) - t0 < 1_700
      path = Path.join(tmp_dir("wavplay"), "t.wav")
      data = Sound.tone(330, 100, 22050)
      File.write!(path, "RIFF" <> <<36 + byte_size(data)::little-32>> <> "WAVEfmt " <> <<16::little-32, 1::little-16, 1::little-16, 22050::little-32, 44100::little-32, 2::little-16, 16::little-16>> <> "data" <> <<byte_size(data)::little-32>> <> data)
      assert {"", 0} = sh("play #{path}")
      assert {out, 0} = sh("volume")
      assert out =~ "Volume: 40% on HDA Intel"
    after
      Sound.set_volume(before.volume)
      Sound.mute(before.muted)
    end
  end

  test "share: device files everyone can read and write, those that aren't yet" do
    dir = Path.join(System.tmp_dir!(), "lepton-share-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf(dir) end)
    for {f, mode} <- [{"pcmC1D0c", 0o660}, {"controlC1", 0o666}], do: (File.write!(Path.join(dir, f), ""); File.chmod!(Path.join(dir, f), mode))
    assert Lepton.Sound.share(Path.join(dir, "*")) == :ok
    for f <- ~w(pcmC1D0c controlC1), do: assert(Bitwise.band(File.stat!(Path.join(dir, f)).mode, 0o777) == 0o666)
  end

  test "sound that ends is heard to its end: Lepton holds the mixer while it's used, then lets go" do
    alias Lepton.Sound.Linger
    key = {0, 1, 4}
    seen = fn now, users -> %{key: key, open?: users > 0, users: users, now: now} end

    # Firefox opens the card: Lepton joins
    # (at any time: the monotonic clock may be below zero)
    assert {:join, _} = Linger.decide(Linger.new(), seen.(-5_000_000, 1))
    assert {:join, st} = Linger.decide(Linger.new(), seen.(0, 1))
    st = %{st | port: :port}
    # both there: stay; Firefox gone: stay three seconds more, then go
    assert {:stay, st} = Linger.decide(st, seen.(50, 2))
    assert {:stay, st} = Linger.decide(st, seen.(100, 1))
    assert {:stay, st} = Linger.decide(st, seen.(3_000, 1))
    # (a sound again meanwhile: the count starts over)
    assert {:stay, st} = Linger.decide(st, seen.(3_050, 2))
    assert {:stay, st} = Linger.decide(st, seen.(3_100, 1))
    assert {:stay, _} = Linger.decide(st, seen.(6_000, 1))
    assert {:leave, _} = Linger.decide(st, seen.(6_100, 1))
    # another card: leave it now
    assert {:leave, _} = Linger.decide(st, %{seen.(3_200, 2) | key: {1, 0, 2}})

    # not joined: nobody there, no mixer (Bluetooth headphones), or just left
    assert {:stay, _} = Linger.decide(Linger.new(), seen.(0, 0))
    assert {:stay, _} = Linger.decide(Linger.new(), %{seen.(0, 1) | key: nil})
    assert {:stay, _} = Linger.decide(%{Linger.new() | cooldown_until: 1_000}, seen.(500, 1))
    # the users can't be counted: the card's state
    assert {:join, _} = Linger.decide(Linger.new(), %{seen.(0, 0) | users: nil, open?: true})

    shm = """
           key      shmid perms                  size  cpid  lpid nattch   uid   gid  cuid  cgid      atime      dtime      ctime                   rss                  swap
       5381004          3   666                 65536  1245  1250      2     0     0     0     0          0          0          0                 65536                     0
       5381005          4   666                 65536  1245  1250      1     0     0     0     0          0          0          0                 65536                     0
       5382010          5   666                 65536  1245  1250      7     0     0     0     0          0          0          0                 65536                     0
    """

    assert Linger.users({:ok, shm}) == 2
    assert Linger.users({:ok, "key shmid\n"}) == 0
    assert Linger.users({:error, :eacces}) == nil

    # Inside Lepton (the VM), after the sounds of the tests before: let go
    # once nothing has played for three seconds.
    assert Enum.find_value(1..40, fn _ -> not Linger.holding?() || (Process.sleep(200) && nil) end)
  end

  test "Firefox's PulseAudio: on ALSA's default devices, suspended when idle; one per user, started by the app that has it" do
    alias Lepton.Sound.Pulse
    dir = Path.join(System.tmp_dir!(), "lepton-pulse-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf(dir) end)
    rt = Path.join(dir, "run")
    prefix = Path.join(dir, "firefox")
    File.mkdir_p!(Path.join(rt, "pulse"))
    user = %Lepton.Users{uid: 1000, gid: 1000, name: "alice"}
    sock = Pulse.socket(rt)
    assert sock == Path.join(rt, "pulse/native")

    script = Pulse.script(sock)
    # sound on Lepton's mixer (the default device), the microphone optional, the socket, suspend
    assert script =~ "load-module module-alsa-sink device=default sink_name=lepton"
    assert script =~ ~r/\.nofail\nload-module module-alsa-source device=default/
    assert script =~ "module-native-protocol-unix socket=#{sock} "
    assert script =~ "module-suspend-on-idle timeout=1"
    args = Pulse.args(prefix, "/x/lepton.pa")
    assert "-n" in args and "--file=/x/lepton.pa" in args and "--exit-idle-time=-1" in args and "--realtime=no" in args
    assert "--dl-search-path=#{prefix}/usr/lib/pulseaudio/modules" in args
    assert Pulse.client_env(%{path: sock}) == %{"PULSE_SERVER" => "unix:" <> sock}

    # A Firefox installed before PulseAudio came with it: none (its ALSA path)
    assert Pulse.server(prefix, user, %{"XDG_RUNTIME_DIR" => rt}) == nil
    # With it: started by this Firefox
    exe = Path.join(prefix, "usr/bin/pulseaudio")
    File.mkdir_p!(Path.dirname(exe))
    File.write!(exe, "")
    assert %{start: true, exe: ^exe, path: ^sock, prefix: ^prefix} = Pulse.server(prefix, user, %{"XDG_RUNTIME_DIR" => rt})
    # One listening already (a second start): used, not started again
    {:ok, s} = :socket.open(:local, :stream, :default)
    :ok = :socket.bind(s, %{family: :local, path: sock})
    :ok = :socket.listen(s)
    assert Pulse.server(prefix, user, %{"XDG_RUNTIME_DIR" => rt}) == %{path: sock, start: false}
    :socket.close(s)
  end

  test "Firefox comes with PulseAudio" do
    pkgs = Lepton.Apps.get("firefox").packages
    assert "pulseaudio" in pkgs and "pulseaudio-alsa" in pkgs
  end
end
