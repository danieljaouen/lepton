defmodule Lepton.Camera do
  @moduledoc """
  The camera and the microphone: what the Camera app (`Lepton.Camera.Window`)
  and the `camera` command take photos and videos with.

  **Cameras** are the kernel's video devices (V4L2, `/dev/videoN`): a
  Mac's FaceTime HD camera (`apple-isp`, started with the Mac's firmware
  by `Lepton.Asahi.camera_and_mics/0`) or a USB webcam (`uvcvideo`,
  loaded by hardware ID). A device's own picture formats and sizes are
  asked of it (`formats/2`); the biggest picture up to 1920x1080 is used,
  uncompressed if the camera gives it that big (a Mac's: NV12 at
  1280x720), else Motion JPEG (most webcams' big pictures).

  **The microphone** (`mic/1`): one plugged in (a card that only
  records: a USB microphone, a webcam's), else a Mac's internal
  microphones (their own sound card, `...HPAI`: three microphones, 32-bit
  floats at 48 kHz, quiet as they come: mixed into one and raised 40 dB,
  as Asahi's own sound setup does, less its beamforming), else the first card's recording device
  (a headset's, on the headphone jack). Never a Mac's "Speaker Sense",
  which hears the speakers' current, not a room.

  FFmpeg (the `ffmpeg` app) does the reading and the encoding: photos as
  JPEG, videos as H.264 with AAC sound in MP4, and while it records, the
  pictures the window shows, from the same frames (one program has the
  camera at a time). Photos go to `~/Pictures`, videos to `~/Videos`.
  """

  alias Lepton.{FFmpeg, Sound}
  alias Lepton.Sound.ALSA

  @sys "/sys/class/video4linux"
  @max_area 1920 * 1080

  # -- devices ----------------------------------------------------------------------------------

  @doc """
  The cameras: `[%{node: "/dev/video0", name: "apple-isp"}]`, the
  devices that capture (a USB webcam has a second one, index 1, for its
  metadata, which isn't a picture).
  """
  def devices(sys \\ @sys) do
    for dir <- Path.wildcard(Path.join(sys, "video*")) |> Enum.sort_by(&number/1),
        read(dir, "index") in [nil, "0"] do
      %{node: "/dev/" <> Path.basename(dir), name: read(dir, "name") || Path.basename(dir)}
    end
  end

  defp number(dir), do: dir |> Path.basename() |> String.replace_prefix("video", "") |> Integer.parse() |> then(fn {n, _} -> n; :error -> 0 end)

  defp read(dir, file) do
    case File.read(Path.join(dir, file)) do
      {:ok, text} -> String.trim(text)
      _ -> nil
    end
  end

  @doc "The first camera, or nil."
  def default, do: List.first(devices())

  @doc "Let programs running as the user (the Camera app's ffmpeg, Firefox in a call) open the cameras: `Lepton.Sound` does it at every tick, for cameras plugged in later too."
  def share do
    Sound.share("/dev/video*")
    Sound.share("/dev/media*")
  end

  @doc """
  Parse `ffmpeg -f v4l2 -list_formats all`'s lines into
  `[%{kind: :raw | :compressed, format: "nv12", sizes: [{w, h}]}]`.
  """
  def parse_formats(text) do
    # (`Raw : nv12 : Y/UV 4:2:0 : 1280x720 640x480`: the description may
    # have colons of its own; the sizes are the last part)
    for line <- String.split(text, "\n"),
        [_, kind, rest] <- [Regex.run(~r/\b(Raw|Compressed)\s*:(.*)$/, line)],
        [format | parts] = rest |> String.split(" : ") |> Enum.map(&String.trim/1),
        parts != [] do
      sizes = for [_, w, h] <- Regex.scan(~r/(\d+)x(\d+)/, List.last(parts)), do: {String.to_integer(w), String.to_integer(h)}
      %{kind: if(kind == "Raw", do: :raw, else: :compressed), format: format, sizes: sizes}
    end
  end

  @doc """
  The format and size to use from `formats` (`parse_formats/1`):
  `{format, {w, h}}`, the biggest picture up to 1920x1080; uncompressed
  when it's as big as the compressed one. nil when there are none.
  """
  def best(formats) do
    candidates =
      for f <- formats, f.format in ~w(nv12 yuyv422 mjpeg), {w, h} <- f.sizes, w * h <= @max_area,
          do: {w * h, if(f.kind == :raw, do: 1, else: 0), f.format, {w, h}}

    case Enum.max(candidates, fn -> nil end) do
      nil -> nil
      {_, _, format, size} -> {format, size}
    end
  end

  @doc "What camera `node` gives: `{format, {w, h}}`, asked of it with ffmpeg (nil if it can't say)."
  def formats(node, user \\ nil) do
    {exe, argv} = as_user(user, FFmpeg.program("ffmpeg"), ~w(-hide_banner -f v4l2 -list_formats all -i) ++ [node])

    case System.cmd(exe, argv, env: Enum.to_list(FFmpeg.env()), stderr_to_stdout: true) do
      {out, _} -> out |> parse_formats() |> best()
    end
  rescue
    _ -> nil
  end

  defp as_user(nil, exe, args), do: {exe, args}

  defp as_user(name, exe, args) do
    case Lepton.Users.get(name) do
      nil -> {exe, args}
      user -> Lepton.RunAs.command(user, exe, args)
    end
  end

  # -- the microphone -----------------------------------------------------------------------------

  @doc """
  The microphone to record with, from the sound cards (`ALSA.cards/0`)
  and Bluetooth's (`Lepton.Bluetooth.summary/0`'s `mics`): `%{card,
  device, name, kind}`, `kind` `:mac` (a Mac's internal microphones) or
  `:plain`, or `%{address, name, rate, kind: :bluetooth}`; nil when
  there's none. One plugged in comes first, then a Bluetooth headset's
  or speaker's, then a Mac's own.
  """
  def mic(cards \\ ALSA.cards(), bluetooth \\ Map.get(Lepton.Bluetooth.summary(), :mics, [])) do
    cards = Enum.reject(cards, &(&1.id == "Loopback" or Map.get(&1, :capture, []) == []))
    mac = Enum.find(cards, &String.ends_with?(&1.id, "HPAI"))
    # (one plugged in: a USB microphone, a webcam's)
    only = Enum.find(cards, &(&1.playback == [] and &1 != mac))
    any = List.first(cards -- [mac])

    bt = List.first(bluetooth)

    cond do
      only -> %{card: only.index, device: hd(only.capture), name: only.name, kind: :plain}
      bt -> %{address: bt.address, name: bt.name, rate: bt.rate, kind: :bluetooth}
      mac -> %{card: mac.index, device: hd(mac.capture), name: "internal microphones", kind: :mac}
      any -> %{card: any.index, device: hd(any.capture), name: any.name, kind: :plain}
      true -> nil
    end
  end

  @doc "Where `mic` is: `hw:1,0`, or `bluetooth AA:BB:CC:DD:EE:FF`."
  def mic_where(%{kind: :bluetooth, address: a}), do: "bluetooth " <> a
  def mic_where(%{card: c, device: d}), do: "hw:#{c},#{d}"

  @doc """
  ALSA's configuration for reading `mic` as `lepton_mic`: a Mac's three
  microphones as the 32-bit floats they are (told 16 bits, the driver
  hands its floats over as they are: noise), anything else as it comes,
  converted.

  A sound card's microphone is read through `dsnoop`, shared (System V
  shared memory, as the speakers' `dmix`), so that several programs
  hear it at once: the Camera recording while Firefox is in a call.
  Opened directly, the first would have it and the next be told it's
  busy. Firefox reads it as ALSA's `default` (`Lepton.Sound.alsa_config/1`).
  """
  def mic_config(%{kind: :mac} = mic), do: snoop(mic, "format FLOAT_LE; channels 3; rate 48000; ")

  # (a Bluetooth microphone: bluez-alsa's plugin, from the Bluetooth app,
  # on the voice link: "sco")
  def mic_config(%{kind: :bluetooth} = mic) do
    plugins = Lepton.Bluetooth.program("usr/lib/alsa-lib")

    """
    pcm_type.bluealsa { lib "#{plugins}/libasound_module_pcm_bluealsa.so" }
    pcm.lepton_mic { type plug; slave.pcm { type bluealsa; device "#{mic.address}"; profile "sco" } }
    """
  end

  # (the card's own format, rate and channels: the nearest dsnoop's
  # defaults, 48 kHz stereo, that it has)
  def mic_config(mic), do: snoop(mic, "")

  # (its buffer is over a second: recording a video, ffmpeg reads the sound
  # only as its pictures catch up, and what doesn't fit is lost)
  @doc false
  def snoop_key(%{card: c, device: d}), do: 5_382_000 + c * 10 + d

  defp snoop(mic, params) do
    """
    pcm.lepton_mic { type plug; slave.pcm "lepton_snoop" }
    pcm.lepton_snoop { type dsnoop; ipc_key #{snoop_key(mic)}; ipc_key_add_uid false; ipc_perm 0666; slave { pcm "hw:#{mic.card},#{mic.device}"; #{params}period_size 1024; buffer_size 65536 } }
    """
  end

  @doc "How ffmpeg reads `mic` (`lepton_mic`), and the filter that makes one channel of its sound."
  # (how many channels is a layout, -ch_layout: ffmpeg 9 has no -channels,
  # nor -thread_queue_size for what it reads, and stops at either)
  def mic_input(%{kind: :mac}), do: {~w(-f alsa -ch_layout 3.0 -sample_rate 48000 -i lepton_mic), "pan=mono|c0=0.333*c0+0.333*c1+0.333*c2,volume=40dB,highpass=f=120,alimiter=limit=0.95"}
  def mic_input(%{kind: :bluetooth}), do: {~w(-f alsa -ch_layout mono -sample_rate 16000 -i lepton_mic), "aresample=async=1"}
  def mic_input(_mic), do: {~w(-f alsa -ch_layout stereo -sample_rate 48000 -i lepton_mic), "aresample=async=1"}

  @doc """
  The environment ffmpeg reads `mic` with: its libraries, and ALSA's
  configuration with `lepton_mic` (written to `dir`; else `/run/lepton`,
  or the temporary directory where that can't be written).
  """
  def mic_env(mic, dir \\ nil) do
    name = "camera-mic-" <> if(mic.kind == :bluetooth, do: String.replace(mic.address, ":", ""), else: "#{mic.card}-#{mic.device}") <> ".conf"

    conf =
      Enum.find_value(if(dir, do: [dir], else: ["/run/lepton", System.tmp_dir!()]), fn d ->
        path = Path.join(d, name)
        with :ok <- File.mkdir_p(d), :ok <- File.write(path, mic_config(mic)), do: (File.chmod(path, 0o644); path), else: (_ -> nil)
      end)

    conf = conf || raise File.Error, reason: :eacces, action: "write", path: name
    alsa = Path.join(FFmpeg.prefix(), "usr/share/alsa")
    env = FFmpeg.env()
    # (Bluetooth: the plugin's own libraries too, after ffmpeg's)
    bt = Lepton.Bluetooth.env()["LD_LIBRARY_PATH"]
    env = if mic.kind == :bluetooth, do: Map.update(env, "LD_LIBRARY_PATH", bt, &(&1 <> ":" <> bt)), else: env
    Map.merge(env, %{"ALSA_CONFIG_DIR" => alsa, "ALSA_CONFIG_PATH" => Path.join(alsa, "alsa.conf") <> ":" <> conf})
  end

  # -- ffmpeg's arguments ------------------------------------------------------------------------------

  defp camera_input(node, {format, {w, h}}),
    do: ~w(-f v4l2 -timestamps mono2abs -input_format #{format} -video_size #{w}x#{h} -i) ++ [node]

  # The window's pictures: `w`x`h`, mirrored (as a mirror shows you, and
  # every camera app's preview), the bytes wl_shm's XRGB8888 wants.
  defp preview_output(w, h), do: ["-map", "0:v", "-vf", "scale=#{w}:#{h},hflip,format=bgr0", "-f", "rawvideo", "pipe:1"]

  @doc "ffmpeg's arguments for the window's pictures from `node` (`mode` from `formats/2`), `w`x`h`."
  def preview_args(node, mode, w, h), do: ~w(-hide_banner -loglevel error -nostdin) ++ camera_input(node, mode) ++ preview_output(w, h)

  @doc """
  ffmpeg's arguments for a photo from `node` into `file` (JPEG): a
  frame after the first second, once the camera has set its exposure
  and colours.
  """
  def photo_args(node, mode, file),
    do: ~w(-hide_banner -loglevel error -nostdin -y) ++ camera_input(node, mode) ++ ["-vf", "select=gte(n\\,30)", "-frames:v", "1", "-q:v", "2", "-update", "1", file]

  @doc false
  # A video's sound, brought to a normal level: speech comes from a USB
  # microphone about 20 dB under what players expect. What is quiet but
  # over a room's hiss is raised most (a compander), what is loud little.
  # (A Mac's microphones have their gain already: `mic_input/1`.)
  #
  # No filter here may look ahead: dynaudnorm held the sound back for
  # seconds, and ffmpeg the pictures with it: the window froze, stuttered,
  # and the recording could stop for good.
  def leveller(%{kind: :mac}), do: []

  def leveller(_mic) do
    ["highpass=f=80", "compand=attacks=0.02:decays=0.8:points=-90/-90|-58/-55|-45/-22|-30/-12|-12/-6|0/-3:delay=0.03", "alimiter=limit=0.9:level=0"]
  end

  @doc """
  ffmpeg's arguments for a video from `node` (and `mic`, if any) into
  `file`: H.264 and AAC in MP4, and with `preview: {w, h}` the window's
  pictures on standard output too. It stops, finishing the file, when it
  reads `q` on standard input.
  """
  def record_args(node, mode, mic, file, opts \\ []) do
    {mic_in, filter} = if mic, do: mic_input(mic), else: {[], nil}
    audio = if mic, do: ["-map", "1:a", "-af", Enum.join([filter | leveller(mic)], ","), "-c:a", "aac", "-b:a", "128k"], else: []

    preview =
      case opts[:preview] do
        {w, h} -> preview_output(w, h)
        nil -> []
      end

    length = if s = opts[:seconds], do: ["-t", "#{s}"], else: []

    ~w(-hide_banner -loglevel error -y) ++ camera_input(node, mode) ++ mic_in ++
      ~w(-map 0:v -c:v libx264 -preset veryfast -crf 23 -pix_fmt yuv420p) ++ audio ++ length ++ ["-movflags", "+faststart", file] ++ preview
  end

  @doc """
  ffmpeg's arguments for `seconds` of sound from `mic` into `file` (WAV),
  and its loudness on standard error. A second more is read first and
  dropped: a microphone's click as it starts would pass for sound.
  """
  def mic_args(mic, seconds, file) do
    {mic_in, filter} = mic_input(mic)
    ~w(-hide_banner -nostdin -y) ++ mic_in ++ ["-t", "#{seconds + 1}", "-af", filter <> ",atrim=start=1,asetpts=PTS-STARTPTS,volumedetect", file]
  end

  @doc "The loudness `volumedetect` reported: `{mean_dB, max_dB}` (strings), `{\"?\", \"?\"}` if none."
  def loudness(text) do
    get = fn key -> case Regex.run(~r/#{key}:\s*(-?[\d.]+|-inf) dB/, text) do
      [_, v] -> v
      _ -> "?"
    end end

    {get.("mean_volume"), get.("max_volume")}
  end

  @doc "Whether a peak of `max_db` (from `loudness/1`) is silence: nothing over -80 dB, after 40 dB of gain."
  def silent?("-inf"), do: true

  def silent?(max_db) do
    case Float.parse(max_db) do
      {v, _} -> v < -80
      :error -> false
    end
  end

  # -- where they go ------------------------------------------------------------------------------------

  @doc "A new file's name in `dir`: `Photo 2026-12-07 07.01.23.jpg`, made unique."
  def new_file(dir, kind, ext, time \\ NaiveDateTime.local_now()) do
    stamp = Calendar.strftime(time, "%Y-%m-%d %H.%M.%S")
    base = Path.join(dir, "#{kind} #{stamp}")

    Enum.find_value(Stream.iterate(1, &(&1 + 1)), fn
      1 -> unless File.exists?(base <> ext), do: base <> ext
      n -> unless File.exists?("#{base} (#{n})#{ext}"), do: "#{base} (#{n})#{ext}"
    end)
  end

  @doc "Where photos (`:photo`) and videos (`:video`) go in `home`: `~/Pictures`, `~/Videos`."
  def folder(home, :photo), do: Path.join(home, "Pictures")
  def folder(home, :video), do: Path.join(home, "Videos")

  @doc "Why the camera can't be used now, or nil."
  def problem do
    cond do
      FFmpeg.missing() -> FFmpeg.missing()
      devices() == [] -> no_camera()
      true -> nil
    end
  end

  defp no_camera do
    if Lepton.Asahi.mac?(),
      do: "no camera: the Mac's camera starts once its firmware is in place (see docs: apple-silicon)",
      else: "no camera: plug in a USB webcam (or, in a virtual machine, pass one through)"
  end
end
