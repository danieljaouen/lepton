defmodule Lepton.Sound do
  @moduledoc """
  Sound: the sound cards, one volume for the system, and playing sounds.

  **Cards** come from the kernel's drivers: Intel HD Audio (QEMU's and
  UTM's sound device), virtio-sound, and USB audio (headsets, speakers,
  docks), loaded by hardware ID (`Lepton.Kmod`). Sound plays on the
  *default card*: the one chosen with `use_card/1`, else the card added
  last (plug in a USB headset and sound goes there).

  **The volume** (0 to 100, and muted or not) is kept here and saved
  (`/var/lib/lepton/sound`). It works in software, on every card: each
  gets a `Lepton Playback Volume` control made by Lepton (`ELEM_ADD`),
  Lepton's own sounds are scaled by it, and so is Firefox's, through
  ALSA's `softvol` plugin (`alsa_config/0`). The card's own volume and
  mute (`Master Playback Volume` and `Switch`) are held at full and on:
  a virtual machine's sound card may only pass them on to its host
  rather than apply them (QEMU's SPICE audio, which UTM uses, does), so
  they can't be relied on to make anything quieter.

  **Playing** (`play_wav/2`, `tone/3`) converts to what the card plays
  (16-bit, its rate and channels) and writes to its PCM device
  (`Lepton.Sound.ALSA`) in the calling process; stopping that process
  stops the sound.
  """

  use GenServer
  require Logger

  import Bitwise, only: [&&&: 2]
  alias Lepton.Sound.ALSA

  @tick 2_000
  @master "Master Playback Volume"
  @switch "Master Playback Switch"
  @soft "Lepton Playback Volume"
  # The software volume control: 0..255, from -51 dB to 0 dB (softvol's defaults).
  @soft_max 255
  @soft_min_db -51.0
  @aplay "/usr/libexec/lepton/aplay"
  # The mixer's format (`mix/1`), and how far ahead of it sound is written.
  @mix_rate 48_000
  @lead_ms 150

  # -- the volume -------------------------------------------------------------------------------------

  @doc "`%{volume, muted, card, cards}` (also what the classic desktop shows)."
  def status, do: :persistent_term.get({__MODULE__, :status}, %{volume: 50, muted: false, card: nil, cards: []})

  @doc "Set the volume (0 to 100); unmutes."
  def set_volume(v) when is_number(v), do: call({:set, max(0, min(100, round(v))), false})

  @doc "Change the volume by `delta` points."
  def change(delta), do: call({:change, delta})

  @doc "Mute (`true`), unmute (`false`) or toggle (`:toggle`)."
  def mute(how), do: call({:mute, how})

  @doc "Read the saved settings again (once the data partition is mounted, at boot)."
  def reload, do: call(:reload)

  @doc "Play on card `index` (or `:bluetooth`, the Bluetooth headphones) from now on (`nil`: the one added last)."
  def use_card(index), do: call({:use, index})

  @doc """
  The microphone's own level (the one the Camera, dictation and Firefox
  use): `{:ok, %{name, level}}`, 0 to 100, or `{:error, why}`.
  """
  def mic_level, do: call({:mic, & &1, false})

  @doc "Set the microphone's level (0 to 100): remembered, for that microphone."
  def set_mic_level(v) when is_number(v), do: call({:mic, fn _ -> round(v) end, true})

  @doc "Change the microphone's level by `delta` points."
  def change_mic_level(delta), do: call({:mic, &(&1 + delta), true})

  defp call(msg) do
    if Process.whereis(__MODULE__), do: GenServer.call(__MODULE__, msg, 10_000), else: {:error, "the sound service isn't running"}
  end

  @doc """
  Where sound goes now: `{:ok, %{type: :alsa, card, device, gain}}`
  (`gain` the software volume), or
  `{:ok, %{type: :bluetooth, pcm, rate, channels, gain}}` for headphones.
  """
  def output do
    case status() do
      %{card: nil} -> {:error, "no sound card (add a sound device to the VM, or plug in USB audio or Bluetooth headphones)"}
      # (headphones, through their mixer once it runs: Lepton.Sound.Bridge; the volume is bluez-alsa's)
      %{card: %{type: :bluetooth, loop: n}} when is_integer(n) -> {:ok, %{type: :alsa, card: n, device: 0, channels: 2, gain: 1.0}}
      %{card: %{type: :bluetooth} = c} -> {:ok, %{type: :bluetooth, pcm: c.pcm, rate: c.rate, channels: c.channels, gain: 1.0}}
      %{card: card} = st -> {:ok, %{type: :alsa, card: card.index, device: device(card), channels: Map.get(card, :channels, 2), gain: gain(st, card)}}
    end
  end

  # The card's device sound plays on (a Mac's speakers: its second).
  defp device(card), do: Map.get(card, :device) || hd(card.playback)

  defp gain(%{muted: true}, _card), do: 0.0
  defp gain(%{volume: v}, _card), do: soft_gain(soft_value(v))

  @doc "The software control's value for a volume (0..100)."
  def soft_value(volume), do: round(volume * @soft_max / 100)

  @doc "The gain softvol applies at control value `v` (0..255): linear in dB, silent at 0."
  def soft_gain(0), do: 0.0
  def soft_gain(v), do: :math.pow(10, @soft_min_db * (1 - v / @soft_max) / 20)

  # -- playing -------------------------------------------------------------------------------------------

  @doc """
  Play a stream of S16_LE frames (`chunks`, an enumerable of binaries) at
  `rate` with `channels`, converted for the card. Returns when it has been
  heard.

  It follows where sound goes while it plays: headphones that connect
  take the rest of it (the Radio moved to them), and when they go it
  comes back to the speakers. The volume is read at each chunk too.
  """
  def play(chunks, rate, channels) do
    with {:ok, out} <- output(), {:ok, sink} <- open_sink(out, rate, channels) do
      result =
        Enum.reduce_while(chunks, sink, fn data, sink ->
          case sink |> follow(rate, channels) |> feed(data, rate, channels) do
            {:ok, sink} -> {:cont, sink}
            {:error, _why, _sink} = error -> {:halt, error}
          end
        end)

      case result do
        {:error, why, sink} ->
          abort(sink)
          {:error, why}

        sink ->
          finish(sink)
      end
    end
  end

  @doc false
  # Where an output plays: what has to change for a stream to move.
  def destination(%{type: :bluetooth, pcm: pcm}), do: {:bluetooth, pcm}
  def destination(out), do: {:alsa, out.card, out.device, Map.get(out, :channels, 2)}

  # A stream on its way to one output (`kind`): `:mixed`, aplay to the
  # mixer (dmix) Firefox and the SNES play through, so everything plays
  # at once (a card opened directly plays one stream: the Radio and
  # Firefox's videos took turns); `:card`, the card itself, without
  # aplay; `:bluetooth`, bluealsactl, which hands the samples (S16_LE at
  # the headphones' rate and channels) to bluealsa, whose volume it is.
  defp open_sink(%{type: :bluetooth} = out, _rate, _channels) do
    env = Enum.map(Lepton.Bluetooth.env(), fn {k, v} -> {~c"#{k}", ~c"#{v}"} end)

    with {:ok, port} <- start_program(program(:bluealsa_cli), ["open", out.pcm], env),
         do: {:ok, sink(:bluetooth, out, %{port: port, target: %{rate: out.rate, channels: out.channels}})}
  end

  defp open_sink(out, rate, channels) do
    if File.exists?(program(:aplay)) do
      with {:ok, port} <- open_mixer(out),
           do: {:ok, sink(:mixed, out, %{port: port, target: %{rate: @mix_rate, channels: 2}})}
    else
      with {:ok, pcm} <- ALSA.open_pcm(out.card, out.device, rate, channels), do: {:ok, sink(:card, out, %{pcm: pcm, target: pcm})}
    end
  end

  @doc """
  aplay on card `out`'s mixer (`out` as `output/0` gives it), reading
  S16_LE stereo at 48 kHz from the port: `{:ok, port}`. Written to,
  it plays; left alone, it holds the mixer open (`Lepton.Sound.Linger`).
  """
  def open_mixer(out) do
    env = [{~c"ALSA_CONFIG_DIR", ~c"/usr/share/alsa"}, {~c"ALSA_CONFIG_PATH", ~c"/usr/share/alsa/alsa.conf:#{mix_config(out.card, out.device, Map.get(out, :channels, 2))}"}]
    start_program(program(:aplay), ~w(-q -t raw -f S16_LE -r #{@mix_rate} -c 2 -D lepton_mix), env)
  end

  @doc false
  def mixer_program?, do: File.exists?(program(:aplay))

  # (`config :lepton, sound_programs: %{aplay: PATH, bluealsa_cli: PATH}`: others, for the tests)
  defp program(name) do
    Map.get(Application.get_env(:lepton, :sound_programs, %{}), name) ||
      if(name == :aplay, do: @aplay, else: Lepton.Bluetooth.bluealsa_cli())
  end

  defp start_program(exe, args, env) do
    {:ok, Port.open({:spawn_executable, exe}, [:binary, :exit_status, :stderr_to_stdout, args: args, env: env])}
  rescue
    e -> {:error, "#{Path.basename(exe)} didn't start (#{Exception.message(e)})"}
  end

  defp sink(kind, out, fields) do
    Map.merge(%{kind: kind, dest: destination(out), gain: out.gain, start: System.monotonic_time(:millisecond), frames: 0}, fields)
  end

  # The volume now, and where sound goes now: elsewhere (headphones came
  # or went), the stream moves there; the old output plays what it has
  # and stops. (Before, it stayed on the speakers, at the headphones'
  # gain: full volume.) Without an output now, or one that won't open,
  # it stays where it is.
  defp follow(sink, rate, channels) do
    case output() do
      {:ok, out} -> if destination(out) == sink.dest, do: %{sink | gain: out.gain}, else: move(sink, out, rate, channels)
      _ -> sink
    end
  end

  defp move(sink, out, rate, channels) do
    case open_sink(out, rate, channels) do
      {:ok, new} ->
        Logger.info("sound: moved to #{describe(out)}")
        abort(sink)
        new

      _ ->
        sink
    end
  end

  defp describe(%{type: :bluetooth} = out), do: "Bluetooth headphones (#{out.pcm})"
  defp describe(out), do: "card #{out.card}"

  # Paced, a little ahead of the clock (not the card itself: its writes
  # wait for it): a pipe holds a third of a second, and the Media Player
  # counts what it has handed over as played.
  defp feed(sink, data, rate, channels) do
    # Whole samples (frames) only: what a piece ends with that isn't one
    # waits for the next. (Changed sample by sample, a byte left out would
    # put every later one a byte off: loud static.)
    {data, rest} = whole(Map.get(sink, :rest, "") <> data, channels * 2)
    sink = Map.put(sink, :rest, rest)
    data = convert(data, rate, channels, sink.target, sink.gain)

    case write(sink, data) do
      :ok -> {:ok, if(sink.kind == :card, do: sink, else: pace(sink, div(byte_size(data), 2 * sink.target.channels)))}
      {:error, why} -> {:error, why, sink}
    end
  end

  @doc false
  def whole(data, frame) do
    n = byte_size(data) - rem(byte_size(data), frame)
    <<a::binary-size(^n), rest::binary>> = data
    {a, rest}
  end

  defp write(%{kind: :card, pcm: pcm}, data) do
    ALSA.write(pcm, data)
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp write(%{port: port} = sink, data) do
    true = Port.command(port, data)
    :ok
  rescue
    # (it stopped: aplay couldn't open the mixer, or the headphones went)
    ArgumentError -> {:error, port_error(sink, nil)}
  end

  defp pace(sink, n) do
    frames = sink.frames + n
    now = System.monotonic_time(:millisecond)
    ahead = div(frames * 1000, sink.target.rate) - (now - sink.start)

    cond do
      # (a pause in what comes, a station's network: the clock starts again from here)
      ahead < 0 ->
        %{sink | frames: frames, start: now - div(frames * 1000, sink.target.rate)}

      ahead > @lead_ms ->
        Process.sleep(ahead - @lead_ms)
        %{sink | frames: frames}

      true ->
        %{sink | frames: frames}
    end
  end

  # The end: the rest is played, and this returns once it has been heard.
  defp finish(%{kind: :card, pcm: pcm} = sink) do
    ALSA.drain_and_close(pcm)
    :ok
  rescue
    e ->
      abort(sink)
      {:error, Exception.message(e)}
  end

  defp finish(%{port: port} = sink) do
    receive do
      {^port, {:exit_status, s}} when s != 0 -> {:error, port_error(sink, s)}
    after
      0 ->
        Port.close(port)
        Process.sleep(max(0, div(sink.frames * 1000, sink.target.rate) - (System.monotonic_time(:millisecond) - sink.start)))
        :ok
    end
  end

  # Stopped early (moved elsewhere, or failed).
  defp abort(%{kind: :card, pcm: pcm}), do: :file.close(pcm.file)

  defp abort(%{port: port}) do
    Port.close(port)
  rescue
    ArgumentError -> true
  end

  defp port_error(%{kind: :bluetooth, port: port}, status) do
    said = said(port, status)
    "the headphones didn't play#{if said, do: " (#{said})"}"
  end
  defp port_error(%{port: port}, status), do: aplay_error(port, status)

  defp aplay_error(port, status) do
    said = said(port, status)
    "the sound card didn't open#{if said, do: " (#{said})"}"
  end

  # The last line a program said before it stopped.
  defp said(port, status) do
    Stream.repeatedly(fn ->
      receive do
        {^port, {:data, d}} -> d
        {^port, {:exit_status, _}} when status == nil -> nil
      after
        if(status, do: 0, else: 500) -> nil
      end
    end)
    |> Enum.take_while(& &1)
    |> Enum.join()
    |> String.split("\n", trim: true)
    |> List.last()
  end

  @doc """
  The ALSA configuration aplay plays through: card `n`'s mixer, the one
  Firefox's configuration (`alsa_config/0`) names, so they share it.
  """
  def mix_config(n, device \\ 0, channels \\ 2) do
    path = "/run/lepton/sound-#{n}.conf"
    text = mix(n, device, channels) <> "\n"

    if File.read(path) != {:ok, text} do
      File.mkdir_p("/run/lepton")
      File.write(path, text)
    end

    path
  end

  @doc """
  Frames as the device wants them: its channel count (mono doubled, or
  channels mixed down), its rate (linear interpolation), the volume.
  """
  def convert(data, rate, channels, %{rate: rate, channels: channels}, gain) when gain == 1.0, do: data
  def convert(data, rate, channels, %{rate: rate, channels: channels}, gain), do: scale(data, gain)

  def convert(data, rate, channels, %{rate: out_rate, channels: out_channels}, gain) do
    frames = for <<frame::binary-size(^channels * 2) <- data>>, do: for(<<s::little-signed-16 <- frame>>, do: s)

    # Other channel counts: through mono (the average), copied to each channel.
    frames =
      if channels == out_channels,
        do: frames,
        else: Enum.map(frames, &List.duplicate(div(Enum.sum(&1), channels), out_channels))

    frames = if rate == out_rate, do: frames, else: resample(frames, rate, out_rate)
    data = for f <- frames, s <- f, into: <<>>, do: <<s::little-signed-16>>
    if gain == 1.0, do: data, else: scale(data, gain)
  end

  defp scale(data, gain), do: for(<<s::little-signed-16 <- data>>, into: <<>>, do: <<(round(s * gain) |> max(-32768) |> min(32767))::little-signed-16>>)

  defp resample([], _from, _to), do: []

  defp resample(frames, from, to) do
    src = List.to_tuple(frames)
    n = tuple_size(src)
    count = div(n * to, from)

    for i <- 0..(count - 1)//1 do
      pos = i * from / to
      j = trunc(pos)
      t = pos - j
      a = elem(src, min(j, n - 1))
      b = elem(src, min(j + 1, n - 1))
      Enum.zip_with(a, b, fn x, y -> round(x + (y - x) * t) end)
    end
  end

  @doc "A sine tone of `hz` for `ms` milliseconds (with 5 ms fades): mono S16 at 48 kHz."
  def tone(hz, ms, rate \\ 48_000) do
    n = div(rate * ms, 1000)
    fade = div(rate * 5, 1000)

    for i <- 0..(n - 1)//1, into: <<>> do
      env = min(1.0, min(i, n - 1 - i) / max(fade, 1))
      <<round(:math.sin(2 * :math.pi() * hz * i / rate) * 12_000 * env)::little-signed-16>>
    end
  end

  @doc "Play a tone."
  def beep(hz \\ 880, ms \\ 150), do: play([tone(hz, ms)], 48_000, 1)

  # -- WAV files ------------------------------------------------------------------------------------------

  @doc """
  A WAV file's format and where its samples are: `{:ok, %{rate, channels,
  bits, float, offset, size}}`. PCM (8, 16, 24 or 32 bits) and 32-bit
  float, including WAVE_FORMAT_EXTENSIBLE.
  """
  def wav_info(path) do
    with {:ok, f} <- :file.open(String.to_charlist(path), [:raw, :binary, :read]) do
      try do
        case :file.pread(f, 0, 12) do
          {:ok, <<"RIFF", _::little-32, "WAVE">>} -> wav_chunks(f, 12, %{})
          _ -> {:error, "not a WAV file"}
        end
      after
        :file.close(f)
      end
    end
  end

  defp wav_chunks(f, off, fmt) do
    case :file.pread(f, off, 8) do
      {:ok, <<"fmt ", size::little-32>>} ->
        {:ok, <<tag::little-16, channels::little-16, rate::little-32, _::little-32, _::little-16, bits::little-16, rest::binary>>} = :file.pread(f, off + 8, size)
        # WAVE_FORMAT_EXTENSIBLE: the real format is the subformat GUID's first two bytes.
        tag = if tag == 0xFFFE and byte_size(rest) >= 10, do: :binary.decode_unsigned(binary_part(rest, 8, 2), :little), else: tag
        wav_chunks(f, off + 8 + size + rem(size, 2), %{tag: tag, channels: channels, rate: rate, bits: bits})

      {:ok, <<"data", size::little-32>>} ->
        cond do
          fmt == %{} -> {:error, "no format chunk"}
          fmt.tag == 1 and fmt.bits in [8, 16, 24, 32] -> {:ok, Map.merge(Map.delete(fmt, :tag), %{float: false, offset: off + 8, size: size})}
          fmt.tag == 3 and fmt.bits == 32 -> {:ok, Map.merge(Map.delete(fmt, :tag), %{float: true, offset: off + 8, size: size})}
          true -> {:error, "unsupported WAV encoding (format #{fmt.tag}, #{fmt.bits} bits)"}
        end

      {:ok, <<_id::binary-4, size::little-32>>} ->
        wav_chunks(f, off + 8 + size + rem(size, 2), fmt)

      _ ->
        {:error, "no data chunk"}
    end
  end

  @doc "Play a WAV file (blocks until it has been heard)."
  def play_wav(path) do
    with {:ok, w} <- wav_info(path) do
      frame = div(w.bits, 8) * w.channels
      # About a fifth of a second at a time.
      chunk = max(div(w.rate, 5), 1) * frame
      {:ok, f} = :file.open(String.to_charlist(path), [:raw, :binary, :read])

      chunks =
        Stream.unfold(0, fn
          done when done >= w.size -> nil
          done ->
            case :file.pread(f, w.offset + done, min(chunk, w.size - done)) do
              {:ok, data} -> {to_s16(data, w), done + byte_size(data)}
              _ -> nil
            end
        end)

      try do
        play(chunks, w.rate, w.channels)
      after
        :file.close(f)
      end
    end
  end

  @doc "Samples of a WAV's encoding as S16_LE."
  def to_s16(data, %{bits: 16, float: false}), do: data
  def to_s16(data, %{bits: 8}), do: for(<<s <- data>>, into: <<>>, do: <<(s - 128) * 256::little-signed-16>>)
  def to_s16(data, %{bits: 24}), do: for(<<_, s::little-signed-16 <- data>>, into: <<>>, do: <<s::little-signed-16>>)
  def to_s16(data, %{bits: 32, float: false}), do: for(<<_::16, s::little-signed-16 <- data>>, into: <<>>, do: <<s::little-signed-16>>)

  def to_s16(data, %{bits: 32, float: true}),
    do: for(<<x::little-float-32 <- data>>, into: <<>>, do: <<round(max(-1.0, min(1.0, x)) * 32767)::little-signed-16>>)

  # -- the service ----------------------------------------------------------------------------------------

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    st = Map.merge(%{volume: 50, muted: false, chosen: nil, cards: [], bridge: nil, mics: %{}}, load())
    if Lepton.Sys.native?(), do: send(self(), :tick)
    {:ok, publish(st)}
  end

  @impl true
  def handle_call({:set, v, muted}, _from, st), do: reply(%{st | volume: v, muted: muted})
  def handle_call({:change, d}, _from, st), do: reply(%{st | volume: max(0, min(100, st.volume + d)), muted: false})
  def handle_call({:mute, :toggle}, _from, st), do: reply(%{st | muted: not st.muted})
  def handle_call({:mute, m}, _from, st), do: reply(%{st | muted: m})

  def handle_call(:reload, _from, st), do: reply(Map.merge(st, load()), save: false)

  def handle_call({:use, :bluetooth}, _from, st) do
    case Enum.find(st.cards, &(&1[:type] == :bluetooth)) do
      nil -> {:reply, {:error, "no Bluetooth headphones are connected"}, st}
      card -> reply(%{st | chosen: card.id})
    end
  end

  def handle_call({:use, index}, _from, st) do
    case index && Enum.find(st.cards, &(&1.index == index)) do
      nil when index != nil -> {:reply, {:error, "no card #{index}"}, st}
      card -> reply(%{st | chosen: card && card.id})
    end
  end

  def handle_call({:mic, change, save}, _from, st) do
    with %{card: card, name: name} <- mic() || {:error, "no microphone"},
         %{} = control <- mic_control(ALSA.controls(card)) || {:error, "the #{name} has no level of its own"},
         {:ok, [value | _]} <- ALSA.read(card, control) do
      level = change.(st.mics[name] || percent(control, value)) |> max(0) |> min(100)
      st = if save, do: %{st | mics: Map.put(st.mics, name, level)}, else: st

      if save do
        apply_mic_level(st)
        save(st)
      end

      {:reply, {:ok, %{name: name, level: level}}, st}
    else
      {:error, why} when is_binary(why) -> {:reply, {:error, why}, st}
      {:error, why} -> {:reply, {:error, "the microphone's level can't be read (#{why})"}, st}
      # (a Bluetooth microphone: no card)
      %{name: name} -> {:reply, {:error, "the #{name} has no level of its own"}, st}
    end
  end

  defp reply(st, opts \\ []) do
    st = apply_volume(st)
    if Keyword.get(opts, :save, true), do: save(st)
    st = publish(st)
    {:reply, {:ok, status()}, st}
  end

  @impl true
  def handle_info(:tick, st) do
    Process.send_after(self(), :tick, @tick)
    # Sound cards, then Bluetooth headphones (connected last, so they're preferred).
    # (not the loopback card: the headphones' mixer, Lepton.Sound.Bridge)
    found = (ALSA.cards() |> Enum.filter(&(&1.playback != [] and not Lepton.Sound.Bridge.loopback?(&1)))) ++ bluetooth_outputs()
    # Programs running as the user (Firefox, the Camera) open the devices
    # too: every card's, those only for recording (a Mac's microphones)
    # and those that come later included.
    share("/dev/snd/*")
    # The cameras too, for Firefox's calls: until the Camera had run
    # once, they were root's only, and Meet said "Camera not found".
    Lepton.Camera.share()
    apply_mic_level(st)

    if Enum.map(found, &{&1.index, &1.id}) == Enum.map(st.cards, &{&1.index, &1.id}) do
      # (and the headphones' mixer, started again if it stopped)
      {:noreply, st |> enforce() |> publish()}
    else
      bind_hda_codecs()
      known = Map.new(st.cards, &{&1.id, &1})
      cards = for c <- found, do: Map.get(known, c.id) || setup(c)
      for c <- cards, not Map.has_key?(known, c.id), do: Logger.info("sound: #{c.name}#{if c.software, do: ", software volume"}")
      {:noreply, %{st | cards: cards} |> apply_volume() |> publish()}
    end
  end

  def handle_info(_msg, st), do: {:noreply, st}

  @doc "Make the device files `glob` matches readable and writable by everyone (those that aren't yet)."
  def share(glob) do
    for dev <- Path.wildcard(glob), match?({:ok, %{mode: m}} when (m &&& 0o666) != 0o666, File.stat(dev)), do: File.chmod(dev, 0o666)
    :ok
  end

  defp bluetooth_outputs do
    for o <- Lepton.Bluetooth.summary().outputs,
        do: %{type: :bluetooth, index: nil, id: "bt:" <> o.address, name: o.name, pcm: o.pcm, rate: o.rate, channels: o.channels, playback: [], master: nil, hardware: [], software: false}
  end

  # A card's volume control, one we add (software volume), and its own
  # volume and mute, `hardware`: `{control, value}`s held at full and on.
  defp setup(%{type: :bluetooth} = card), do: card

  defp setup(card) do
    controls = ALSA.controls(card.index)

    hw_master =
      Enum.find(controls, &(&1.name == @master and &1.type == :integer)) ||
        Enum.find(controls, &(&1.name in ["PCM Playback Volume", "Speaker Playback Volume", "Headphone Playback Volume"] and &1.type == :integer))

    hw_switch = Enum.find(controls, &(&1.name == @switch and &1.type == :boolean))

    # (made already if the service started again, or by softvol)
    soft =
      Enum.find(controls, &(&1.name == @soft)) ||
        (ALSA.add_control(card.index, @soft, @soft_max, @soft_min_db) && Enum.find(ALSA.controls(card.index), &(&1.name == @soft)))

    hardware = for {c, v} <- [{hw_master, hw_master && hw_master.max}, {hw_switch, 1}], c != nil, do: {c, v}

    # A Mac's speakers: their own device, and the card's switches set for it.
    {device, channels} =
      case Lepton.Sound.Speakers.routing(controls) do
        {device, channels, settings} ->
          for {name, value} <- settings, c = Enum.find(controls, &(&1.name == name)), do: ALSA.write_control(card.index, c, value)
          {device, channels}

        nil ->
          {hd(card.playback), 2}
      end

    Map.merge(card, %{master: soft, hardware: hardware, software: soft != nil, device: device, channels: channels})
  end

  # HD Audio codecs bind to a codec driver; load the generic one if none did.
  defp bind_hda_codecs do
    for dev <- Path.wildcard("/sys/bus/hdaudio/devices/*"), not File.exists?(Path.join(dev, "driver")) do
      Lepton.Kmod.modprobe("snd-hda-codec-generic")
      File.write("/sys/bus/hdaudio/drivers_probe", Path.basename(dev))
    end
  end

  defp apply_volume(st) do
    for %{type: :bluetooth, pcm: pcm} <- st.cards, do: Lepton.Bluetooth.set_volume(pcm, st.volume, st.muted)

    for %{master: m} = card <- st.cards, m != nil do
      ALSA.write_control(card.index, m, level(st, card))
    end

    for %{hardware: hw} = card <- st.cards, {c, v} <- hw, do: ALSA.write_control(card.index, c, v)
    st
  end

  # A program can set the controls too, or (alsa-lib's softvol) make the
  # software control again at full volume: put the volume back.
  defp enforce(st) do
    drifted =
      Enum.any?(st.cards, fn
        %{master: m} = card when m != nil -> Enum.any?([{m, level(st, card)} | card.hardware], fn {c, v} -> differs?(card.index, c, v) end)
        _ -> false
      end)

    if drifted, do: apply_volume(st), else: st
  end

  defp differs?(index, control, value) do
    case ALSA.read(index, control) do
      {:ok, values} -> Enum.any?(values, &(&1 != value))
      _ -> false
    end
  end

  # (muted: the software control at 0, which is silent)
  defp level(st, %{master: m}) do
    if st.muted, do: m.min, else: m.min + round((m.max - m.min) * st.volume / 100)
  end

  defp current(st) do
    Enum.find(st.cards, &(&1.id == st.chosen)) || List.last(st.cards)
  end

  defp publish(st) do
    st = bridge(st)
    card = with %{type: :bluetooth} = c <- current(st), %{pcm: pcm, loop: n} <- st.bridge, true <- pcm == c.pcm, do: Map.put(c, :loop, n), else: (c -> c)
    status = %{volume: st.volume, muted: st.muted, card: card, cards: st.cards, chosen: st.chosen, mic: mic()}
    if status != :persistent_term.get({__MODULE__, :status}, nil), do: :persistent_term.put({__MODULE__, :status}, status)
    refresh_alsa_config(status)
    st
  end

  # The microphone apps record from (Firefox: alsa_config/1): the Camera's.
  defp mic do
    Lepton.Camera.mic(ALSA.cards(), Map.get(Lepton.Bluetooth.summary(), :mics, []))
  rescue
    _ -> nil
  end

  @doc false
  # The control of a card's microphone: its level, before it's recorded.
  def mic_control(controls) do
    levels = Enum.filter(controls, &(&1.type == :integer and &1.max > &1.min and String.ends_with?(&1.name, "Capture Volume")))
    Enum.find(levels, &(&1.name == "Mic Capture Volume")) || List.first(levels)
  end

  @doc false
  def percent(%{min: min, max: max}, value), do: round((value - min) * 100 / (max - min))
  @doc false
  def from_percent(%{min: min, max: max}, percent), do: min + round((max - min) * percent / 100)

  # The level chosen for the microphone there is now, if one was: when it's
  # plugged in again, after a restart, and if a program changed it.
  defp apply_mic_level(%{mics: mics}) when mics == %{}, do: :ok

  defp apply_mic_level(st) do
    with %{card: card, name: name} <- mic(),
         level when level != nil <- st.mics[name],
         %{} = control <- mic_control(ALSA.controls(card)) do
      value = from_percent(control, level)
      if differs?(card, control, value), do: ALSA.write_control(card, control, value)
    end

    :ok
  end

  # Headphones are where sound goes: their mixer runs (Lepton.Sound.Bridge),
  # started again if it stopped (bluealsactl found them busy: Firefox had
  # them open before its configuration moved to the mixer). Elsewhere: it
  # stops. Only inside Lepton (it loads a module).
  defp bridge(st) do
    want = with %{type: :bluetooth} = c <- current(st), true <- Lepton.Sys.native?(), do: c, else: (_ -> nil)
    running = st.bridge && Process.alive?(st.bridge.pid)

    cond do
      want && running && st.bridge.pcm == want.pcm ->
        st

      true ->
        if running, do: Lepton.Sound.Bridge.stop(st.bridge.pid)
        %{st | bridge: want && start_bridge(want)}
    end
  end

  defp start_bridge(card) do
    with n when is_integer(n) <- Lepton.Sound.Bridge.setup(),
         {:ok, pid} <-
           Lepton.Sound.Bridge.start(card: n, pcm: card.pcm, rate: card.rate, channels: card.channels, program: Lepton.Bluetooth.bluealsa_cli(), env: Lepton.Bluetooth.env()) do
      %{pid: pid, pcm: card.pcm, loop: n}
    else
      _ -> nil
    end
  end

  # -- saved settings -------------------------------------------------------------------------------------

  defp path, do: Lepton.Persist.state_path("sound")

  defp load do
    case File.read(path()) do
      {:ok, text} -> parse(text)
      _ -> %{}
    end
  rescue
    _ -> %{}
  end

  @doc false
  def parse(text) do
    for line <- String.split(text, "\n", trim: true), [k, v] <- [String.split(line, "=", parts: 2)], reduce: %{} do
      saved ->
        case k do
          "volume" -> Map.put(saved, :volume, String.to_integer(v))
          "muted" -> Map.put(saved, :muted, v == "true")
          "card" -> Map.put(saved, :chosen, if(v == "", do: nil, else: v))
          # (mic=90 AK5370: a line for each microphone whose level was set)
          "mic" -> with({n, " " <> name} <- Integer.parse(v), do: Map.update(saved, :mics, %{name => n}, &Map.put(&1, name, n)), else: (_ -> saved))
          _ -> saved
        end
    end
  end

  defp save(st) do
    File.mkdir_p(Path.dirname(path()))
    File.write(path(), format(st))
  end

  @doc false
  def format(st) do
    "volume=#{st.volume}\nmuted=#{st.muted}\ncard=#{st.chosen}\n" <> for({name, level} <- Enum.sort(st.mics), into: "", do: "mic=#{level} #{name}\n")
  end

  # -- Firefox ---------------------------------------------------------------------------------------------

  @doc """
  ALSA configuration for programs that use alsa-lib (Firefox): the default
  device is the default card, through `softvol` when its volume is
  Lepton's software control, so their sound follows the volume too.

  It records from the microphone the Camera uses (`status`'s `mic`, from
  `Lepton.Camera.mic/2`, read as `Lepton.Camera.mic_config/1` says), so
  that calls in Firefox (Zoom, Meet, Teams) hear you: without it,
  `default` only played, and pages found no microphone.
  """
  def alsa_config(status \\ status()) do
    out = output_config(status)

    case Map.get(status, :mic) do
      nil -> out
      mic when out == "" -> ~s(pcm.!default { type asym; capture.pcm "lepton_mic" }\n) <> mic_text(mic)
      mic -> String.replace(out, "pcm.!default {", "pcm.lepton_out {", global: false) <> ~s(pcm.!default { type asym; playback.pcm "lepton_out"; capture.pcm "lepton_mic" }\n) <> mic_text(mic)
    end
  end

  # (a Bluetooth microphone's names the Bluetooth app's plugin, which may be gone)
  defp mic_text(mic) do
    Lepton.Camera.mic_config(mic)
  rescue
    _ -> ""
  end

  defp output_config(status) do
    case status do
      # (headphones behind their mixer: as a card, so everything plays at once)
      %{card: %{type: :bluetooth, loop: n}} when is_integer(n) ->
        """
        pcm.!default { type plug; slave.pcm "lepton_mix" }
        #{mix(n, 0, 2)}
        ctl.!default { type hw; card #{n} }
        """

      %{card: %{type: :bluetooth, id: "bt:" <> address} = card} ->
        # bluez-alsa's plugin, from the Bluetooth app. `plug` converts to
        # the rate, channels and format the headphones play now: asked
        # for another rate (Firefox asks for 44.1 kHz first), the plugin
        # would change the headphones' codec configuration, which many
        # refuse, losing their audio.
        plugins = Lepton.Bluetooth.program("usr/lib/alsa-lib")
        pcm = ~s({ type bluealsa; device "#{address}"; profile "a2dp" })
        slave = if card[:rate] && card[:channels], do: "slave { pcm #{pcm}; rate #{card.rate}; channels #{card.channels}; format S16_LE }", else: "slave.pcm #{pcm}"

        """
        pcm_type.bluealsa { lib "#{plugins}/libasound_module_pcm_bluealsa.so" }
        ctl_type.bluealsa { lib "#{plugins}/libasound_module_ctl_bluealsa.so" }
        pcm.!default { type plug; #{slave} }
        ctl.!default { type bluealsa }
        """

      %{card: %{index: n, software: true} = card} ->
        """
        pcm.!default { type plug; slave.pcm "lepton_volume" }
        pcm.lepton_volume { type softvol; slave.pcm "lepton_mix"; control { name "#{@soft}"; card #{n} }; min_dB #{@soft_min_db}; max_dB 0.0; resolution #{@soft_max + 1} }
        #{mix(n, device(card), Map.get(card, :channels, 2))}
        ctl.!default { type hw; card #{n} }
        """

      %{card: %{index: n} = card} ->
        """
        pcm.!default { type plug; slave.pcm "lepton_mix" }
        #{mix(n, device(card), Map.get(card, :channels, 2))}
        ctl.!default { type hw; card #{n} }
        """

      _ ->
        ""
    end
  end

  @alsa_conf "/run/lepton/asound.conf"

  @doc """
  Write `alsa_config/0` where Firefox's alsa-lib reads it (as an app
  starts), and its path. alsa-lib reads it again at each open once it
  has changed, so `publish/1` keeps it up to date while apps run:
  headphones that connect or go reach Firefox's next sound.
  """
  def write_alsa_config(text \\ alsa_config()) do
    File.mkdir_p(Path.dirname(@alsa_conf))
    tmp = @alsa_conf <> ".new"
    with :ok <- File.write(tmp, text), :ok <- File.rename(tmp, @alsa_conf), do: :ok
    @alsa_conf
  end

  # Only once an app has written it, and only when it changes.
  defp refresh_alsa_config(status) do
    with {:ok, old} <- File.read(@alsa_conf), new = alsa_config(status), true <- new != old do
      write_alsa_config(new)
    end
  end

  # dmix: the card plays several streams at once, mixed (a sound card
  # opened directly plays one; Firefox opens one for each tab that plays).
  # Shared by every user's programs, through System V shared memory.
  #
  # `lepton_mix` takes stereo. A device with more channels (a Mac's
  # speakers: one for each amplifier, left and right in turn, as heard on
  # a 13-inch MacBook Pro: 0 and 2 left, 1 and 3 right) gets the left
  # channel on its even channels and the right on its odd ones, through
  # `route`, in front of dmix opened with all of them.
  @doc false
  def mix(n, device \\ 0, channels \\ 2)

  def mix(n, device, 2), do: ~s(pcm.lepton_mix { type dmix; #{dmix_slave(n, device, 2)} })

  def mix(n, device, channels) do
    ttable = Enum.map_join(0..(channels - 1), " ", &route_entry(&1, channels))

    ~s(pcm.lepton_mix { type route; slave { pcm "lepton_dmix"; channels #{channels} }; ttable { #{ttable} } }\n) <>
      ~s(pcm.lepton_dmix { type dmix; #{dmix_slave(n, device, channels)} })
  end

  # One speaker: both channels, at half each.
  defp route_entry(c, 1), do: "0.#{c} 0.5 1.#{c} 0.5"
  defp route_entry(c, _channels), do: if(rem(c, 2) == 0, do: "0.#{c} 1", else: "1.#{c} 1")

  defp dmix_slave(n, device, channels) do
    hw = if device == 0, do: "hw:#{n}", else: "hw:#{n},#{device}"
    ~s(ipc_key #{5_381_000 + n}; ipc_key_add_uid false; ipc_perm 0666; slave { pcm "#{hw}"; format S16_LE; rate 48000; channels #{channels}; period_size 1024; buffer_size 8192 })
  end
end
