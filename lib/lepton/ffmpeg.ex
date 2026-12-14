defmodule Lepton.FFmpeg do
  @moduledoc """
  FFmpeg, the `ffmpeg` app (`sudo app install ffmpeg`): `ffmpeg` decodes
  files and streams into what Lepton plays and draws (16-bit samples,
  `bgr0` pixels, on standard output), and `ffprobe` says what a file
  holds. The media player (`Lepton.Player`) and the radio run them.
  """

  alias Lepton.Apps

  @app "ffmpeg"

  # (`config :lepton, ffmpeg_prefix: DIR`: an unpacked copy elsewhere, for development)
  @doc "Where the app is unpacked."
  def prefix, do: Application.get_env(:lepton, :ffmpeg_prefix) || Apps.dir(@app)

  def installed?, do: if(Application.get_env(:lepton, :ffmpeg_prefix), do: File.exists?(program("ffmpeg")), else: Apps.installed?(@app))

  @doc "Why it can't run, or nil."
  def missing do
    if installed?(), do: nil, else: "FFmpeg isn't installed. Install it with: sudo app install ffmpeg"
  end

  @doc "A program of the app (`ffmpeg`, `ffprobe`)."
  def program(name), do: Path.join([prefix(), "usr/bin", name])

  @doc """
  Updates, as for Firefox, when the media player or the radio starts: one
  downloaded earlier goes in now (not while ffmpeg runs), and a new
  definition (the fonts for subtitles, added later) is fetched for next
  time. Not for a copy elsewhere, nor in tests (`config :lepton,
  app_updates: false`).
  """
  def maintain do
    if !Application.get_env(:lepton, :ffmpeg_prefix) and Application.get_env(:lepton, :app_updates, true) and installed?(), do: Apps.maintain(@app)
    :ok
  end

  @doc """
  The fonts subtitles are drawn with (libass, through fontconfig): the
  app's (DejaVu), then those other apps have (an app installed before
  it had them gets them with its update).
  """
  def font_dirs do
    others = Path.wildcard(Path.join([Apps.root(), "*", "usr/share/fonts"])) |> Enum.sort()
    Enum.uniq([Path.join(prefix(), "usr/share/fonts") | others]) |> Enum.filter(&File.dir?/1)
  end

  @doc """
  A fontconfig file naming `font_dirs/0`, written in `dir`, for
  `FONTCONFIG_FILE` (the app's own looks in /usr/share/fonts, Lepton's,
  which has none): its path, or nil without fonts. The cache is the
  user's (`~/.cache/fontconfig`).
  """
  def fonts_conf(dir) do
    case font_dirs() do
      [] ->
        nil

      dirs ->
        path = Path.join(dir, "lepton-fonts.conf")
        entries = Enum.map_join(dirs, "\n", &"  <dir>#{xml(&1)}</dir>")
        text = ~s(<?xml version="1.0"?>\n<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">\n<fontconfig>\n#{entries}\n  <cachedir prefix="xdg">fontconfig</cachedir>\n</fontconfig>\n)
        File.mkdir_p(dir)

        case File.write(path, text) do
          :ok -> File.chmod(path, 0o644); path
          _ -> nil
        end
    end
  end

  defp xml(s), do: s |> String.replace("&", "&amp;") |> String.replace("<", "&lt;") |> String.replace(">", "&gt;")

  @doc """
  The environment its programs run with: their libraries (PulseAudio's
  own library, which libpulse links, lives in a folder of its own).
  """
  def env do
    %{"LD_LIBRARY_PATH" => Enum.map_join(["usr/lib", "lib", "usr/lib/pulseaudio"], ":", &Path.join(prefix(), &1))}
  end

  @doc """
  Start `name` (`"ffmpeg"`) with `args` as a port: its standard output
  comes as `{port, {:data, binary}}` messages, its exit as
  `{port, {:exit_status, n}}`. Standard error goes to `log` (a path), or
  is dropped. It runs as `:user` (a name; else root): a file or a stream
  from anywhere is decoded with that user's rights, not Lepton's.
  `:env` adds to its environment (ALSA's configuration, for a microphone).
  """
  def open(name, args, opts \\ []) do
    err = opts[:log] || "/dev/null"
    # (stderr to a file: sh, so that it doesn't mix with the samples)
    script = ~S'exec "$0" "$@" 2>>"$LEPTON_FFMPEG_LOG"'
    sh = if File.exists?("/bin/sh"), do: "/bin/sh", else: System.find_executable("sh")
    env = env() |> Map.merge(opts[:env] || %{}) |> Map.merge(%{"LEPTON_FFMPEG_LOG" => err})

    {exe, argv} = as_user(opts[:user], sh, ["-c", script, program(name) | args])

    Port.open({:spawn_executable, exe}, [
      :binary,
      :exit_status,
      :use_stdio,
      args: argv,
      env: Enum.map(env, fn {k, v} -> {~c"#{k}", ~c"#{v}"} end)
    ])
    # (stopped with the process that started it: the player's sound, the window)
    |> tap(&Lepton.Sys.guard/1)
  end

  @doc """
  What a file or address holds: `%{duration: seconds | nil, title, artist,
  album, video: %{w, h, fps} | nil, audio: bool}`, from ffprobe.
  """
  def probe(url, user \\ nil) do
    args = ["-v", "error", "-print_format", "json", "-show_format", "-show_streams", url]
    {exe, argv} = as_user(user, program("ffprobe"), args)

    case System.cmd(exe, argv, env: Enum.to_list(env()), stderr_to_stdout: true) do
      {out, 0} ->
        # (the JSON, after any warning)
        {:ok, out |> binary_part_from("{") |> JSON.decode!() |> parse_probe()}

      {out, _} ->
        why = out |> String.split("\n") |> Enum.reject(&(String.trim(&1) in ["", "{", "}"])) |> Enum.map_join("; ", &String.replace(&1, url <> ": ", ""))
        {:error, if(why == "", do: "can't read #{url}", else: "#{url}: #{why}")}
    end
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp as_user(nil, exe, args), do: {exe, args}

  defp as_user(name, exe, args) do
    case Lepton.Users.get(name) do
      nil -> {exe, args}
      user -> Lepton.RunAs.command(user, exe, args)
    end
  end

  defp binary_part_from(text, mark) do
    case :binary.match(text, mark) do
      {at, _} -> binary_part(text, at, byte_size(text) - at)
      :nomatch -> text
    end
  end

  @doc false
  def parse_probe(json) do
    format = json["format"] || %{}
    tags = Map.new(format["tags"] || %{}, fn {k, v} -> {String.downcase(k), v} end)
    streams = json["streams"] || []
    # (a cover picture in an MP3 is a "video" stream: attached_pic)
    video = Enum.find(streams, &(&1["codec_type"] == "video" and get_in(&1, ["disposition", "attached_pic"]) != 1))

    %{
      duration: number(format["duration"]),
      title: tags["title"],
      artist: tags["artist"],
      album: tags["album"],
      audio: Enum.any?(streams, &(&1["codec_type"] == "audio")),
      video: video && %{w: video["width"], h: video["height"], fps: rate(video["avg_frame_rate"]) || rate(video["r_frame_rate"]) || 25.0}
    }
  end

  defp number(nil), do: nil
  defp number(s) when is_binary(s), do: (case Float.parse(s) do
    {f, _} when f > 0 -> f
    _ -> nil
  end)
  defp number(n) when is_number(n), do: n * 1.0

  defp rate(nil), do: nil

  defp rate(s) do
    case String.split(s, "/") do
      [a, b] -> with {a, ""} <- Integer.parse(a), {b, ""} <- Integer.parse(b), true <- b > 0 and a > 0, do: a / b, else: (_ -> nil)
      _ -> nil
    end
  end

  @doc """
  ffmpeg's arguments for the sound of `url` from `start` seconds, as
  16-bit samples at `rate` with `channels` on standard output. A file is
  read at its own pace (`-re`): ports don't hold back, so decoding ahead
  would pile the whole file up in memory.
  """
  def audio_args(url, opts \\ []) do
    input(url, opts) ++ ["-vn", "-sn", "-f", "s16le", "-ar", "#{opts[:rate] || 48_000}", "-ac", "#{opts[:channels] || 2}", "pipe:1"]
  end

  @doc "ffmpeg's arguments for the pictures, `bgr0` frames of `w`x`h` (the picture fitted, black around it)."
  def video_args(url, w, h, opts \\ []) do
    fit = "scale=#{w}:#{h}:force_original_aspect_ratio=decrease,pad=#{w}:#{h}:(ow-iw)/2:(oh-ih)/2" <> subtitles(opts) <> ",format=bgr0"
    # (fps: a constant rate, frame k at k/fps, for the window to show each on time)
    rate = if is_number(opts[:fps]) and opts[:fps] > 0, do: ["-fps_mode", "cfr", "-r", :erlang.float_to_binary(opts[:fps] * 1.0, decimals: 3)], else: []
    input(url, Keyword.put(opts, :burst, false)) ++ ["-an", "-sn", "-vf", fit] ++ rate ++ ["-f", "rawvideo", "pipe:1"]
  end

  # Subtitles (a file with a plain name: Lepton.Player.Subtitles.prepare/3),
  # drawn on the picture fitted to the window. From a later start (-ss),
  # the pictures' times begin at 0 again: the filter is given the video's
  # own (the start added), then they're as they were.
  defp subtitles(opts) do
    case opts[:subtitles] do
      nil ->
        ""

      path ->
        start = :erlang.float_to_binary((opts[:start] || 0) * 1.0, decimals: 3)
        draw = "subtitles=filename=#{path}"
        if (opts[:start] || 0) > 0, do: ",setpts=PTS+#{start}/TB,#{draw},setpts=PTS-STARTPTS", else: "," <> draw
    end
  end

  defp input(url, opts) do
    start = opts[:start] || 0
    seek = if start > 0, do: ["-ss", :erlang.float_to_binary(start * 1.0, decimals: 3)], else: []
    pace = if opts[:live], do: [], else: ["-re"] ++ if(opts[:burst] == false, do: ["-readrate_initial_burst", "0"], else: [])
    stdin = if url == "pipe:0", do: [], else: ["-nostdin"]
    # (a stream on its input says what it is: ffmpeg needn't guess)
    format = if opts[:format], do: ["-f", opts[:format]], else: []
    ["-hide_banner", "-loglevel", "error"] ++ stdin ++ pace ++ seek ++ format ++ ["-i", url]
  end
end
