defmodule Lepton.Commands.Media do
  @moduledoc "Sound and pictures: the media player, internet radio, torrents."

  use Lepton.Command
  alias Lepton.{Player, Radio}
  alias Lepton.Player.CLI

  defcmd "play", "the media player: videos (in a window, on the desktop) and music, files or addresses (needs the ffmpeg app)",
    usage: "play [--no-video] [--start TIME] [--repeat | --repeat-one] [--subtitles FILE] [FILE|URL...]" do
    case play_opts(args, %{video: true, start: nil, repeat: :off, subtitles: nil, items: []}) do
      {:error, msg} ->
        IO.err(ctx, "play: " <> msg)
        2

      %{items: []} = o ->
        # (the desktop's Media Player: offered FFmpeg first, if it lacks it;
        # without, WAV files still play)
        ensure_ffmpeg(ctx, "The media player plays videos and music with FFmpeg")
        CLI.choose(ctx, start_dir(ctx), video: o.video, repeat: o.repeat)

      o ->
        items = Enum.flat_map(o.items, &expand(ctx, &1))

        cond do
          items == [] ->
            IO.err(ctx, "play: nothing to play")
            1

          # WAV files only: Lepton plays them itself, without FFmpeg (as `play` always has).
          o.start == nil and o.repeat == :off and Enum.all?(items, &(String.downcase(Path.extname(&1)) == ".wav" and not (&1 =~ ~r{^[a-z]+://}i))) ->
            Lepton.Commands.Desktop.play_wavs(ctx, items)

          true ->
            # (one playlist: its name, for e's s to save it again)
            name = with [one] <- o.items, true <- Lepton.Player.Playlist.file?(Lepton.Ctx.path(ctx, one)), do: Path.rootname(Path.basename(one)), else: (_ -> nil)
            # (--subtitles: for the first file)
            subs = if o.subtitles, do: %{Lepton.Ctx.path(ctx, hd(items)) => Lepton.Ctx.path(ctx, o.subtitles)}, else: %{}
            if ensure_ffmpeg(ctx, "play plays these with FFmpeg"), do: CLI.run(ctx, items, video: o.video, start: o.start, repeat: o.repeat, playlist: name, subtitles: subs), else: 1
        end
    end
  end

  defp play_opts(["--no-video" | rest], o), do: play_opts(rest, %{o | video: false})
  defp play_opts(["-n" | rest], o), do: play_opts(rest, %{o | video: false})

  defp play_opts([s, t | rest], o) when s in ["--start", "-s"] do
    case time(t) do
      nil -> {:error, "--start takes a time: SECONDS, M:SS or H:MM:SS"}
      sec -> play_opts(rest, %{o | start: sec})
    end
  end

  defp play_opts([s, file | rest], o) when s in ["--subtitles", "--sub"], do: play_opts(rest, %{o | subtitles: file})
  defp play_opts([s], _o) when s in ["--subtitles", "--sub"], do: {:error, "--subtitles takes a file (.srt, .ass, .vtt)"}
  defp play_opts([r | rest], o) when r in ["--repeat", "-r"], do: play_opts(rest, %{o | repeat: :all})
  defp play_opts(["--repeat-one" | rest], o), do: play_opts(rest, %{o | repeat: :one})
  defp play_opts(["--" | rest], o), do: %{o | items: o.items ++ rest}
  defp play_opts(["-" <> _ = flag | _], _o) when flag != "-", do: {:error, "unknown option #{flag}"}
  defp play_opts([item | rest], o), do: play_opts(rest, %{o | items: o.items ++ [item]})
  defp play_opts([], o), do: o

  @doc false
  def time(t) do
    parts = String.split(t, ":")

    with true <- length(parts) <= 3,
         nums = Enum.map(parts, &Float.parse/1),
         true <- Enum.all?(nums, &match?({_, ""}, &1)) do
      nums |> Enum.map(&elem(&1, 0)) |> Enum.reduce(0.0, &(&2 * 60 + &1))
    else
      _ -> nil
    end
  end

  # A folder: the media in it; a playlist here (.m3u, .m3u8, .pls): what
  # it lists; an HLS stream's, or one at an address, stays (ffmpeg reads it).
  defp expand(ctx, item) do
    path = Lepton.Ctx.path(ctx, item)

    cond do
      item =~ ~r{^[a-z][a-z0-9+.-]*://}i -> [item]
      File.dir?(path) -> for {:file, f} <- CLI.entries(path), do: Path.join(path, f)
      Lepton.Player.Playlist.file?(path) -> Lepton.Player.Playlist.expand([path])
      true -> [item]
    end
  end

  defp start_dir(ctx) do
    home = Lepton.Ctx.home(ctx)
    cwd = ctx.cwd || home

    cond do
      Enum.any?(CLI.entries(cwd), &match?({:file, _}, &1)) -> cwd
      File.dir?(Path.join(home, "Videos")) -> Path.join(home, "Videos")
      File.dir?(Path.join(home, "Music")) -> Path.join(home, "Music")
      true -> cwd
    end
  end

  defcmd "snes", "the SNES emulator: Super Nintendo games (.sfc, .smc ROMs) in a window on the desktop (needs the snes app)",
    help: false, usage: "snes [ROM]" do
    Lepton.SNES.cli(args, ctx)
  end

  # -- images: ImageMagick ----------------------------------------------------------------------

  defcmd "magick", "ImageMagick: convert, crop, resize, rotate and edit images (installs as the imagemagick app)",
    help: false, usage: "magick INPUT [OPTIONS...] OUTPUT | magick TOOL ... (magick -help)" do
    Lepton.ImageMagick.run("magick", args, ctx)
  end

  defcmd "convert", "ImageMagick's convert: read an image, change it, write it (magick)",
    help: false, usage: "convert INPUT [OPTIONS...] OUTPUT" do
    Lepton.ImageMagick.run("convert", args, ctx)
  end

  defcmd "identify", "ImageMagick's identify: an image's format, size and more (magick)",
    help: false, usage: "identify [-verbose] [-format FMT] IMAGE..." do
    Lepton.ImageMagick.run("identify", args, ctx)
  end

  defcmd "mogrify", "ImageMagick's mogrify: change images in place, or into another format (magick)",
    help: false, usage: "mogrify [OPTIONS...] IMAGE..." do
    Lepton.ImageMagick.run("mogrify", args, ctx)
  end

  defcmd "composite", "ImageMagick's composite: lay one image over another (magick)",
    help: false, usage: "composite [OPTIONS...] OVERLAY BASE OUTPUT" do
    Lepton.ImageMagick.run("composite", args, ctx)
  end

  defcmd "montage", "ImageMagick's montage: images side by side, as a contact sheet (magick)",
    help: false, usage: "montage [OPTIONS...] IMAGE... OUTPUT" do
    Lepton.ImageMagick.run("montage", args, ctx)
  end

  defcmd "compare", "ImageMagick's compare: where two images differ, and by how much (magick)",
    help: false, usage: "compare [-metric M] IMAGE1 IMAGE2 [DIFF]" do
    Lepton.ImageMagick.run("compare", args, ctx)
  end

  defcmd "camera", "the camera: photos and videos with sound, in a window on the desktop or from here (needs the ffmpeg app)",
    usage: "camera [gui] | list | photo [FILE] | record SECONDS [FILE] | mic [SECONDS]" do
    Lepton.Camera.CLI.run(args, ctx)
  end

  defcmd "radio",
 "internet radio: your stations, a search of 50,000 more, the song playing (needs the ffmpeg app)",
    usage: "radio [STATION|URL] | list | search WORDS... | add NAME URL | rm NAME" do
    case args do
      [] ->
        cond do
          !(ctx.tty && is_pid(ctx.tty)) -> IO.err(ctx, "usage: radio STATION|URL (or radio, in a terminal, to choose)"); 2
          ensure_ffmpeg(ctx, "The radio plays stations with FFmpeg") -> Radio.ui(ctx)
          true -> 1
        end

      ["list"] ->
        for {name, url} <- Radio.stations(ctx), do: IO.puts(ctx, "#{name}\t#{url}")
        0

      ["search" | words] when words != [] ->
        case Radio.search(Enum.join(words, " ")) do
          {:ok, []} ->
            IO.puts(ctx, "Nothing found.")
            1

          {:ok, found} ->
            for s <- found do
              extra = Enum.join(Enum.reject([s.country, s.codec, if(s.bitrate > 0, do: "#{s.bitrate}k")], &(&1 in [nil, ""])), " ")
              IO.puts(ctx, "#{s.name}  (#{extra})\n    #{s.url}")
            end

            0

          {:error, why} ->
            IO.err(ctx, "radio: " <> why)
            1
        end

      ["add", name, url] ->
        if url =~ ~r{^https?://}i do
          Radio.add(ctx, name, url)
          IO.puts(ctx, "Added #{name}.")
          0
        else
          IO.err(ctx, "radio: #{url} isn't a web address (http:// or https://)")
          2
        end

      [rm, name] when rm in ["rm", "remove"] ->
        case Radio.remove(ctx, name) do
          :ok -> IO.puts(ctx, "Removed #{name}."); 0
          {:error, :none} -> IO.err(ctx, "radio: no station called #{name}"); 1
          {:error, why} -> IO.err(ctx, "radio: #{inspect(why)}"); 1
        end

      [cmd | _] when cmd in ["add", "rm", "remove", "search", "list"] ->
        IO.err(ctx, "usage: radio [STATION|URL] | list | search WORDS... | add NAME URL | rm NAME")
        2

      words ->
        with true <- ensure_ffmpeg(ctx, "The radio plays stations with FFmpeg") || :missing,
             {:ok, station} <- Radio.find(ctx, Enum.join(words, " ")) do
          Radio.play(ctx, station)
        else
          :missing -> 1
          {:error, why} -> IO.err(ctx, "radio: " <> why); 1
        end
    end
  end

  defcmd "torrent", "BitTorrent: download from magnet links and .torrent files, and share back while they stay added",
    usage: "torrent [add [-d DIR] [--peer HOST:PORT] MAGNET|FILE|URL | open MAGNET|FILE | list | stop T | start T | rm [--delete] T | info FILE | create [-o FILE] [-t TRACKER]... PATH]" do
    torrent(ctx, args)
  end

  defp torrent(ctx, []) do
    if ctx.tty && is_pid(ctx.tty) do
      Lepton.Torrent.CLI.run(ctx)
    else
      torrent(ctx, ["list"])
    end
  end

  defp torrent(ctx, ["add" | rest]) do
    case add_opts(rest, %{dir: nil, peers: [], sources: []}) do
      {:error, msg} ->
        IO.err(ctx, "torrent: " <> msg)
        2

      %{sources: []} ->
        IO.err(ctx, "usage: torrent add [-d DIR] [--peer HOST:PORT] MAGNET|FILE|URL...")
        2

      o ->
        Enum.reduce(o.sources, 0, fn src, status ->
          case Lepton.Torrent.add(ctx, src, dir: o.dir, peers: o.peers) do
            {:ok, id} ->
              IO.puts(ctx, "Added #{Lepton.Torrent.short(id)}: downloading into #{Path.expand(o.dir || Path.join(Lepton.Ctx.home(ctx), "Downloads"), ctx.cwd)} (torrent shows its progress)")
              if Lepton.Proxy.proxied?() and !Lepton.VPN.connected(), do: IO.puts(ctx, "Through the proxy: peers and HTTP trackers. UDP trackers and the DHT can't go through a proxy: they're reached directly (a VPN carries them too: vpn).")
              status

            {:error, why} ->
              IO.err(ctx, "torrent: " <> why)
              1
          end
        end)
    end
  end

  # From Firefox (a magnet link clicked, a .torrent opened: its policy
  # sends them to /usr/libexec/lepton/open-torrent, which runs this):
  # added, said in a notice on the desktop, and the Torrents window
  # opened there, unless one is (its list shows the new one).
  defp torrent(ctx, ["open", source]) do
    {status, text} =
      case Lepton.Torrent.add(ctx, source) do
        {:ok, id} -> {0, "Torrents: added #{torrent_name(ctx, id)}"}
        {:error, why} -> {1, "Torrents: " <> why}
      end

    IO.puts(ctx, text)

    if pid = Process.whereis(Lepton.Photon) do
      send(pid, {:notify, String.replace_prefix(text, "Torrents: ", ""), [app: "Torrents"], nil})
      torrents_window(pid, ctx)
    end

    status
  end

  defp torrent(ctx, ["list"]) do
    case Lepton.Torrent.list(ctx) do
      [] ->
        IO.puts(ctx, "No torrents. (torrent add MAGNET|FILE adds one.)")

      list ->
        for {t, i} <- Enum.with_index(list, 1) do
          {name, detail} = Lepton.Torrent.CLI.describe(t)
          pct = if t.progress, do: "#{Float.round(min(t.progress, 1.0) * 100, 1)}%  ", else: ""
          IO.puts(ctx, "#{i}. #{name}  [#{Lepton.Torrent.short(t.id)}]\n   #{pct}#{detail}")
        end
    end

    0
  end

  defp torrent(ctx, [cmd, what]) when cmd in ["stop", "start"] do
    with {:ok, t} <- Lepton.Torrent.find(ctx, what),
         :ok <- if(cmd == "stop", do: Lepton.Torrent.stop(ctx, t.id), else: Lepton.Torrent.start(ctx, t.id)) do
      IO.puts(ctx, "#{if cmd == "stop", do: "Stopped", else: "Started"} #{t.name}.")
      0
    else
      {:error, why} -> IO.err(ctx, "torrent: " <> why); 1
    end
  end

  defp torrent(ctx, [rm | rest]) when rm in ["rm", "remove"] and rest != [] do
    {delete, names} = Enum.split_with(rest, &(&1 == "--delete"))

    Enum.reduce(names, 0, fn what, status ->
      case Lepton.Torrent.find(ctx, what) do
        {:ok, t} ->
          Lepton.Torrent.remove(ctx, t.id, delete: delete != [])
          IO.puts(ctx, "Removed #{t.name}" <> if(delete != [], do: " and its files.", else: " (its files stay in #{t.dir})."))
          status

        {:error, why} ->
          IO.err(ctx, "torrent: " <> why)
          1
      end
    end)
  end

  defp torrent(ctx, ["info", file]) do
    with {:ok, bin} <- File.read(Lepton.Ctx.path(ctx, file)),
         {:ok, m} <- Lepton.Torrent.Metainfo.parse(bin) do
      IO.puts(ctx, "#{m.name}\n  #{Lepton.Torrent.human(m.length)} in #{length(m.files)} file(s), #{Lepton.Torrent.Metainfo.piece_count(m)} pieces of #{Lepton.Torrent.human(m.piece_length)}")
      IO.puts(ctx, "  info hash #{Base.encode16(m.info_hash, case: :lower)}#{if m.private, do: " (private)", else: ""}")
      for t <- m.trackers, do: IO.puts(ctx, "  tracker #{t}")
      for {f, p} <- Enum.zip(m.files, Lepton.Torrent.Metainfo.paths(m, ".")) |> Enum.take(50), do: IO.puts(ctx, "  #{String.pad_leading(Lepton.Torrent.human(f.length), 9)}  #{Path.relative_to(p, ".")}")
      if length(m.files) > 50, do: IO.puts(ctx, "  ... and #{length(m.files) - 50} more")
      IO.puts(ctx, "  " <> Lepton.Torrent.Magnet.link(m.info_hash, m.name, m.trackers))
      0
    else
      {:error, why} when is_atom(why) -> IO.err(ctx, "torrent: #{file}: #{:file.format_error(why)}"); 1
      {:error, why} -> IO.err(ctx, "torrent: #{file}: #{why}"); 1
    end
  end

  defp torrent(ctx, ["create" | rest]) do
    {opts, paths} = create_opts(rest, %{out: nil, trackers: []}, [])

    case paths do
      [path] ->
        full = Lepton.Ctx.path(ctx, path)
        out = Lepton.Ctx.path(ctx, opts.out || Path.basename(full) <> ".torrent")

        case Lepton.Torrent.Metainfo.create(full, trackers: opts.trackers) do
          {:ok, bin} ->
            Lepton.Users.own_new(ctx, out, fn -> File.write!(out, bin) end)
            {:ok, m} = Lepton.Torrent.Metainfo.parse(bin)
            IO.puts(ctx, "Wrote #{out}: #{Lepton.Torrent.human(m.length)}, #{Lepton.Torrent.Metainfo.piece_count(m)} pieces.\n#{Lepton.Torrent.Magnet.link(m.info_hash, m.name, m.trackers)}")
            0

          {:error, why} ->
            IO.err(ctx, "torrent: " <> why)
            1
        end

      _ ->
        IO.err(ctx, "usage: torrent create [-o FILE] [-t TRACKER]... PATH")
        2
    end
  end

  defp torrent(ctx, _) do
    IO.err(ctx, "usage: torrent [add [-d DIR] MAGNET|FILE|URL | list | stop T | start T | rm [--delete] T | info FILE | create [-o FILE] [-t TRACKER]... PATH]")
    2
  end

  @doc false
  # The Torrents window on desktop `photon`: opened, unless one is.
  def torrents_window(photon, ctx) do
    info = Lepton.Photon.info(photon)

    if Enum.any?(info.windows, &(&1.title == "Torrents")) do
      :already
    else
      env = Map.merge(ctx.env, %{"XDG_RUNTIME_DIR" => Path.dirname(info.socket), "WAYLAND_DISPLAY" => Path.basename(info.socket)})
      Lepton.Photon.Term.start(env: env, user: ctx.user, cwd: Lepton.Ctx.home(ctx), command: "torrent", title: "Torrents")
    end
  end

  defp torrent_name(ctx, id) do
    case Enum.find(Lepton.Torrent.list(ctx), &(&1.id == id)) do
      %{name: name} when is_binary(name) -> name
      _ -> Lepton.Torrent.short(id)
    end
  end

  defp add_opts([d, dir | rest], o) when d in ["-d", "--dir"], do: add_opts(rest, %{o | dir: dir})

  defp add_opts([p, peer | rest], o) when p in ["-p", "--peer"] do
    case Regex.run(~r/^\[?([^\]]+?)\]?:(\d+)$/, peer, capture: :all_but_first) do
      [h, port] -> add_opts(rest, %{o | peers: o.peers ++ [{h, String.to_integer(port)}]})
      _ -> {:error, "--peer takes HOST:PORT"}
    end
  end

  defp add_opts(["-" <> _ = flag | _], _o) when flag not in ["-"], do: {:error, "unknown option #{flag}"}
  defp add_opts([src | rest], o), do: add_opts(rest, %{o | sources: o.sources ++ [src]})
  defp add_opts([], o), do: o

  defp create_opts([o, file | rest], opts, paths) when o in ["-o", "--output"], do: create_opts(rest, %{opts | out: file}, paths)
  defp create_opts([t, url | rest], opts, paths) when t in ["-t", "--tracker"], do: create_opts(rest, %{opts | trackers: opts.trackers ++ [url]}, paths)
  defp create_opts([p | rest], opts, paths), do: create_opts(rest, opts, paths ++ [p])
  defp create_opts([], opts, paths), do: {opts, paths}

  # FFmpeg there (true), or offered (in a terminal) and installed now.
  defp ensure_ffmpeg(ctx, what) do
    Lepton.FFmpeg.maintain()
    Lepton.FFmpeg.installed?() or Lepton.Apps.offer_install(ctx, "ffmpeg", what) == :installed
  end

  @doc false
  def clock(s), do: Player.clock(s)

  # -- speech ---------------------------------------------------------------------------------------

  alias Lepton.{Dictation, Speech}

  defcmd "say", "speak text aloud: words, a file, standard input or the clipboard (needs the speech app)",
    usage: "say [-v LANG] [-r WPM] [-o FILE.wav] [-f FILE | -c | TEXT...] | --voices | --stop" do
    case say_opts(args, %{voice: nil, rate: nil, out: nil, file: nil, clipboard: false, words: []}) do
      {:error, msg} ->
        IO.err(ctx, "say: " <> msg)
        2

      :voices ->
        IO.puts(ctx, "Languages (-v), as the input sources name them:")
        for {code, name} <- Speech.languages(), do: IO.puts(ctx, "  #{String.pad_trailing(code, 4)}#{name}#{if Speech.voice(code), do: "", else: " (no voice)"}")
        IO.puts(ctx, "Without -v: the text's script says (Hangul is Korean, kana Japanese...), else the input source in use.")
        IO.puts(ctx, "espeak-ng's own voices work too: say -v fr Bonjour, say -v de Guten Tag, say -v en-gb Hello.")
        0

      :stop ->
        Speech.stop()
        0

      o ->
        with {:ok, text} <- say_text(ctx, o),
             true <- Speech.installed?() or Lepton.Apps.offer_install(ctx, "speech", "say speaks with espeak-ng") == :installed || {:error, nil} do
          opts = [language: o.voice, rate: o.rate] |> Enum.reject(&is_nil(elem(&1, 1)))

          result = if o.out, do: Speech.to_wav(text, Ctx.path(ctx, o.out), opts), else: Speech.say(text, opts)

          case result do
            :ok -> 0
            {:error, why} -> IO.err(ctx, "say: #{why}"); 1
          end
        else
          {:error, nil} -> 1
          {:error, msg} -> IO.err(ctx, "say: " <> msg); 1
        end
    end
  end

  defp say_opts([v, lang | rest], o) when v in ["-v", "--voice", "--language"] do
    if Speech.voice(lang), do: say_opts(rest, %{o | voice: lang}), else: {:error, "no voice for #{lang} (say --voices)"}
  end

  defp say_opts([r, wpm | rest], o) when r in ["-r", "--rate"] do
    case Integer.parse(wpm) do
      {n, ""} when n >= 80 and n <= 500 -> say_opts(rest, %{o | rate: n})
      _ -> {:error, "-r takes words a minute, 80 to 500 (175 is the usual)"}
    end
  end

  defp say_opts([f, path | rest], o) when f in ["-o", "--output-file"], do: say_opts(rest, %{o | out: path})
  defp say_opts([f, path | rest], o) when f in ["-f", "--input-file"], do: say_opts(rest, %{o | file: path})
  defp say_opts([c | rest], o) when c in ["-c", "--clipboard"], do: say_opts(rest, %{o | clipboard: true})
  defp say_opts(["--voices" | _], _o), do: :voices
  defp say_opts(["-v", "?" | _], _o), do: :voices
  defp say_opts(["--stop" | _], _o), do: :stop
  defp say_opts(["--" | rest], o), do: %{o | words: o.words ++ rest}
  defp say_opts([<<"-", _, _::binary>> = flag | _], _o) when flag not in ["-"], do: {:error, "unknown option #{flag}"}
  defp say_opts([w | rest], o), do: say_opts(rest, %{o | words: o.words ++ [w]})
  defp say_opts([], o), do: o

  defp say_text(ctx, o) do
    text =
      cond do
        o.file in ["-"] -> IO.read_all(ctx.stdin)
        o.file -> case File.read(Ctx.path(ctx, o.file)) do {:ok, t} -> t; {:error, e} -> {:error, "#{o.file}: #{:file.format_error(e)}"} end
        o.clipboard -> Lepton.Clipboard.get()
        o.words != [] -> Enum.join(o.words, " ")
        ctx.stdin != nil -> IO.read_all(ctx.stdin)
        true -> ""
      end

    case text do
      {:error, _} = e -> e
      t -> if String.trim(t) == "", do: {:error, "nothing to say"}, else: {:ok, t}
    end
  end

  defcmd "dictate", "dictation: speak to type, and to use the desktop and Firefox by voice (Super+H)",
    usage: "dictate [status] | on | off | setup [--model MODEL] | model [MODEL] | language [LANG|keyboard|auto] | speak [on|off] | commands | FILE.wav" do
    dictate(args, ctx)
  end

  defp dictate(a, ctx) when a in [[], ["status"]] do
    s = Dictation.settings()
    lang = if s.language == "keyboard", do: "the input source's (#{Speech.language_name(Dictation.language())} now)", else: s.language
    IO.puts(ctx, "Dictation: #{if Dictation.on?(), do: "on, listening", else: "off"} (Super+H, or the taskbar's microphone)")
    IO.puts(ctx, "Language: #{lang}")
    IO.puts(ctx, "Model: #{s.model}#{if Dictation.installed_models() == [], do: " (not downloaded)", else: ""}")
    IO.puts(ctx, "Spoken answers: #{if s.speak, do: "on", else: "off"}#{if s.speak and not Speech.installed?(), do: " (no voice: sudo app install speech)", else: ""}")

    case Lepton.Camera.mic() do
      nil -> IO.puts(ctx, "Microphone: none")
      mic -> IO.puts(ctx, "Microphone: #{mic.name}")
    end

    if why = Dictation.missing(), do: IO.puts(ctx, "Not ready: " <> why)
    0
  end

  defp dictate([on], ctx) when on in ["on", "off"] do
    result = if on == "on", do: Dictation.start(ctx.user), else: Dictation.stop()

    case result do
      :ok -> IO.puts(ctx, "Dictation is #{on}."); 0
      {:error, why} -> IO.err(ctx, "dictate: " <> why); 1
    end
  end

  defp dictate(["setup" | rest], ctx) do
    model =
      case rest do
        [] -> {:ok, Dictation.default_model()}
        [m, name] when m in ["--model", "-m"] -> if Map.has_key?(Dictation.models(), name), do: {:ok, name}, else: {:error, "no model called #{name}: " <> models_list()}
        _ -> {:error, "usage: dictate setup [--model MODEL]"}
      end

    with true <- ctx.user in [nil, "root"] || Lepton.Users.denied(ctx, "dictate setup"),
         {:ok, model} <- model,
         :ok <- install_app(ctx, "ffmpeg", "FFmpeg, which reads the microphone"),
         :ok <- install_app(ctx, "dictation", "Whisper, which understands what is said"),
         :ok <- install_app(ctx, "speech", "espeak-ng, the voice that answers"),
         :ok <- get_model(ctx, model) do
      Dictation.put(:model, model)
      IO.puts(ctx, "Dictation is ready: Super+H (or the taskbar's microphone) turns it on, in the language of your input source.")
      0
    else
      n when is_integer(n) -> n
      {:error, why} -> IO.err(ctx, "dictate: " <> why); 1
    end
  end

  defp dictate(["model"], ctx) do
    s = Dictation.settings()

    for {name, {mb, _}} <- Enum.sort_by(Dictation.models(), fn {_, {mb, _}} -> mb end) do
      mark = cond do name == s.model -> "* "; name in Dictation.installed_models() -> "  "; true -> "  " end
      have = if name in Dictation.installed_models(), do: "downloaded", else: "sudo dictate setup --model #{name}"
      IO.puts(ctx, "#{mark}#{String.pad_trailing(name, 16)}#{String.pad_leading(to_string(mb), 5)} MB  #{have}")
    end

    0
  end

  defp dictate(["model", name], ctx) do
    cond do
      ctx.user not in [nil, "root"] -> Lepton.Users.denied(ctx, "dictate model")
      name not in Dictation.installed_models() -> (IO.err(ctx, "dictate: #{name} isn't downloaded (sudo dictate setup --model #{name}; #{models_list()})"); 1)
      true -> (Dictation.put(:model, name); IO.puts(ctx, "Dictation uses the #{name} model."); 0)
    end
  end

  defp dictate(["language"], ctx) do
    IO.puts(ctx, Dictation.settings().language)
    0
  end

  defp dictate(["language", lang], ctx) do
    cond do
      ctx.user not in [nil, "root"] -> Lepton.Users.denied(ctx, "dictate language")
      lang in ["keyboard", "auto"] or lang =~ ~r/^[a-z]{2,3}$/ -> (Dictation.put(:language, lang); IO.puts(ctx, "Dictation's language: #{lang}."); 0)
      true -> (IO.err(ctx, "dictate: a language is a code (ko, ja, en...), keyboard or auto"); 2)
    end
  end

  defp dictate(["speak"], ctx), do: (IO.puts(ctx, if(Dictation.settings().speak, do: "on", else: "off")); 0)

  defp dictate(["speak", v], ctx) when v in ["on", "off"] do
    if ctx.user in [nil, "root"] do
      Dictation.put(:speak, v == "on")
      IO.puts(ctx, "Spoken answers are #{v}.")
      0
    else
      Lepton.Users.denied(ctx, "dictate speak")
    end
  end

  defp dictate(["commands"], ctx) do
    IO.puts(ctx, "Say any of these alone (anything else is typed; \"type ...\" types even these):")
    Lepton.Dictation.Commands.phrases() |> Enum.chunk_every(4) |> Enum.each(&IO.puts(ctx, "  " <> Enum.join(&1, ", ")))
    IO.puts(ctx, "Your own phrases, in any language: ~/.config/lepton/dictation, a line each: PHRASE = COMMAND")
    0
  end

  defp dictate([file], ctx) do
    path = Ctx.path(ctx, file)

    cond do
      not File.exists?(path) -> (IO.err(ctx, "dictate: #{file}: no such file (or: dictate on | off | setup | status)"); 2)
      why = Dictation.missing() -> (IO.err(ctx, "dictate: " <> why); 1)
      true ->
        case Dictation.transcribe(path, Dictation.language()) do
          {:ok, text} -> IO.puts(ctx, text); 0
          {:error, why} -> IO.err(ctx, "dictate: " <> why); 1
        end
    end
  end

  defp dictate(_, ctx) do
    IO.err(ctx, "usage: dictate [status] | on | off | setup [--model MODEL] | model [MODEL] | language [LANG|keyboard|auto] | speak [on|off] | commands | FILE.wav")
    2
  end

  defp models_list, do: Dictation.models() |> Enum.sort_by(fn {_, {mb, _}} -> mb end) |> Enum.map_join(", ", fn {n, {mb, _}} -> "#{n} (#{mb} MB)" end)

  defp install_app(ctx, name, what) do
    if Lepton.Apps.installed?(name) do
      :ok
    else
      IO.puts(ctx, "Installing #{Lepton.Apps.get(name).title}: #{what}...")

      case Lepton.Apps.install(name, &IO.puts(ctx, &1)) do
        :ok -> :ok
        {:error, why} -> {:error, "couldn't install #{name}: #{inspect(why)}"}
      end
    end
  end

  defp get_model(ctx, name) do
    if File.exists?(Dictation.model_path(name)) do
      :ok
    else
      {mb, _} = Dictation.models()[name]
      IO.puts(ctx, "Downloading Whisper's #{name} model (#{mb} MB)...")
      last = :counters.new(1, [])

      Dictation.download_model(name, fn got, total ->
        pct = min(div(got * 100, max(total, 1)), 99)
        if pct >= :counters.get(last, 1) + 10, do: (:counters.put(last, 1, pct); IO.puts(ctx, "  #{pct}%"))
      end)
    end
  end
end
