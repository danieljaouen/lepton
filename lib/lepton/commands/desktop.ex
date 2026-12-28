defmodule Lepton.Commands.Desktop do
  @moduledoc "The graphical desktop: Photon, Lepton's Wayland compositor."

  use Lepton.Command
  alias Lepton.{Apps, Photon, Sound, Users}
  alias Lepton.Photon.{Output, Term}

  defcmd "photon", "the graphical desktop (Photon, a Wayland compositor) and its terminal windows",
    usage: "photon [start] | term [COMMAND...] | info | stats | display [extend|mirror|scale PERCENT [N]] | screenshot FILE.png | stop" do
    photon(args, ctx)
  end

  defcmd "screenshot", "save a screenshot of the desktop, a window or a region as a PNG (default: in ~/Pictures)",
    usage: "screenshot [-w | -s | -g X,Y,WxH | -D N] [-d SECONDS] [FILE.png]" do
    screenshot(args, ctx)
  end

  defcmd "classic", "the classic desktop: Photon with a Windows 95-style window manager",
    usage: "classic" do
    case args do
      [] ->
        start(ctx, "classic")

      _ ->
        IO.err(ctx, "usage: classic")
        2
    end
  end

  defcmd "app", "native Linux apps (from Alpine's packages): search, install any package, list, update, remove",
    usage: "app [list] | search WORDS | info NAME | install NAME | reinstall NAME | update [NAME] | update-all | remove NAME | run NAME COMMAND [ARGS] | open NAME [FILE...]" do
    app(args, ctx)
  end

  defcmd "widevine", "Widevine, the DRM plugin Firefox needs for Spotify, Netflix and other streaming sites",
    usage: "widevine [status] | install | update | remove" do
    widevine(args, ctx)
  end

  defcmd "keyboard", "input sources on the desktop: keyboard layouts (Thai, Hindi, Arabic, Pashto, Hebrew, Russian, Ukrainian, Greek, ...), Korean and Japanese; accents (Alt+e e: é); Caps Lock as Ctrl; Alt and Super (Cmd) swapped",
    usage: "keyboard [list] | use ID | next | add ID... | remove ID... | set ID... | accents [on | off] | caps [ctrl | lock] | swap-alt [on | off]" do
    keyboard(args, ctx)
  end

  defcmd "theme", "the classic desktop's theme: light (Windows 95's greys) or dark",
    usage: "theme [light | dark]" do
    case args do
      [] ->
        IO.puts(ctx, "#{Lepton.Look.state().theme} (theme dark or theme light to change it)")
        0

      [t] when t in ["light", "dark"] ->
        {:ok, _} = Lepton.Look.set_theme(String.to_atom(t))
        0

      _ ->
        IO.err(ctx, "usage: theme [light | dark]")
        2
    end
  end

  defcmd "wallpaper", "the classic desktop's wallpaper: a built-in colour or gradient, or a picture",
    usage: "wallpaper [list | NAME | FILE]" do
    case args do
      [] ->
        IO.puts(ctx, Lepton.Look.wallpaper_name(Lepton.Look.state().wallpaper))
        0

      ["list"] ->
        current = Lepton.Look.state().wallpaper
        for {id, name, kind} <- Lepton.Look.wallpapers() do
          what = case kind do {:color, c} -> c; {:gradient, a, b} -> "#{a} to #{b}" end
          IO.puts(ctx, "#{if id == current, do: "*", else: " "} #{String.pad_trailing(id, 8)} #{String.pad_trailing(name, 8)} #{what}")
        end
        0

      [arg] ->
        path = Path.expand(arg, ctx.cwd)
        target = if Lepton.Look.picture?(arg), do: path, else: arg

        cond do
          Lepton.Look.picture?(arg) and Lepton.Users.check_read(ctx, path) != :ok ->
            IO.err(ctx, "wallpaper: #{arg}: cannot read it")
            1

          true ->
            case Lepton.Look.set_wallpaper(target) do
              {:ok, _} -> 0
              {:error, why} -> (IO.err(ctx, "wallpaper: " <> why); 1)
            end
        end

      _ ->
        IO.err(ctx, "usage: wallpaper [list | NAME | FILE]")
        2
    end
  end

  defcmd "notify-send", "show a notification on the desktop (a title, and text under it)",
    usage: "notify-send [-u low|normal|critical] [-t MS] [-a APP] [-r ID] [-p] [-w] TITLE [TEXT]" do
    notify_send(args, ctx)
  end

  defcmd "notifications", "the desktop notifications shown lately (clear: forget them)",
    usage: "notifications [-n N] | clear" do
    notifications(args, ctx)
  end

  defcmd "mouse", "the mouse and touchpad on the desktop: the pointer's speed; natural or traditional scrolling",
    usage: "mouse [speed [1-10 | +N | -N] | scroll [natural | traditional]]" do
    case args do
      [] ->
        IO.puts(ctx, "Speed: #{Lepton.Keyboard.speed()} of 10 (mouse speed N to change it).")
        IO.puts(ctx, if(Lepton.Keyboard.scroll() == :natural, do: "Scrolling: natural, as on a Mac (mouse scroll traditional: the other way).", else: "Scrolling: traditional (mouse scroll natural: as on a Mac)."))
        0

      ["speed"] ->
        IO.puts(ctx, "The pointer's speed is #{Lepton.Keyboard.speed()} of 10 (5 the default; mouse speed N to change it).")
        0

      ["speed", n] ->
        now = Lepton.Keyboard.speed()

        new =
          case Integer.parse(n) do
            {d, ""} when binary_part(n, 0, 1) in ["+", "-"] -> (now + d) |> max(1) |> min(10)
            {v, ""} when v in 1..10 -> v
            _ -> nil
          end

        if new do
          {:ok, _} = Lepton.Keyboard.set_speed(new)
          IO.puts(ctx, "The pointer's speed is now #{new} of 10.")
          0
        else
          IO.err(ctx, "mouse: speed: give 1 to 10, +N or -N")
          2
        end

      ["scroll"] ->
        IO.puts(ctx, if(Lepton.Keyboard.scroll() == :natural, do: "Scrolling is natural: the content follows your fingers, as on a Mac (mouse scroll traditional: the other way).", else: "Scrolling is traditional: the wheel moves the view (mouse scroll natural: as on a Mac)."))
        0

      ["scroll", how] when how in ["natural", "traditional"] ->
        {:ok, _} = Lepton.Keyboard.set_scroll(String.to_existing_atom(how))
        IO.puts(ctx, if(how == "natural", do: "Scrolling is now natural, as on a Mac.", else: "Scrolling is now traditional."))
        0

      _ ->
        IO.err(ctx, "usage: mouse [speed [1-10 | +N | -N] | scroll [natural | traditional]]")
        2
    end
  end

  defcmd "settings", "the mouse's, keyboard's and displays' settings on one screen (the Start menu's Settings): pointer speed, scrolling, Caps Lock as Ctrl, Alt and Cmd swapped, how big things are",
    usage: "settings" do
    Lepton.Settings.main(args, ctx)
  end

  defcmd "firefox", "the Firefox web browser (installs it the first time; needs Photon)",
    help: false, usage: "firefox [--tor] [URL...]" do
    cond do
      "--tor" in args ->
        firefox_tor(args -- ["--tor"], ctx)

      not Apps.installed?("firefox") and not Users.root?(ctx) ->
        IO.err(ctx, "firefox: Firefox isn't installed yet. Install it with: sudo app install firefox")
        1

      not Apps.installed?("firefox") and app(["install", "firefox"], ctx) != 0 ->
        1

      true ->
        case session_env(ctx) do
          {:ok, env} ->
            with {:updated, version} <- Apps.maintain("firefox"), do: IO.puts(ctx, "Updated Firefox to #{version}.")
            # One started moments ago has no window yet: wait for it, rather than stop it as a leftover.
            await_starting_firefox()
            stopped = clear_hung("firefox", ctx, env)
            if stopped > 0, do: IO.puts(ctx, "Stopped #{stopped} Firefox process#{if stopped == 1, do: "", else: "es"} left running without a window.")
            user = Users.get(ctx.user)

            cond do
              # Running, on the desktop: a new tab, through its session bus.
              user && firefox_window?() && Apps.session_bus("firefox", user, env)[:start] == false ->
                {:ok, _} = Apps.launch("firefox", args, %{ctx | env: env})
                if args != [], do: IO.puts(ctx, "Opening in Firefox (a new tab).")
                0

              # Started before it had a bus: a second one would only say it is running already.
              user && firefox_window?() ->
                IO.err(ctx, "firefox: Firefox is already running, and was started before it could open new tabs for other programs. Close Firefox and run this again: from then on, each opens in a new tab.")
                1

              true ->
                {:ok, pid} = Apps.launch("firefox", args, %{ctx | env: env})
                IO.puts(ctx, "Firefox is starting (process #{pid}; log: ~/.cache/lepton/firefox.log).")
                0
            end

          {:error, reason} ->
            IO.err(ctx, "firefox: #{reason}; Firefox runs on the desktop")
            1
        end
    end
  end

  defcmd "open", "open files, folders and web addresses in the right app: text in le; books and PDFs in the Reader; images in Photo; folders and pages in Firefox",
    usage: "open FILE|DIR|URL...", aliases: ["xdg-open"] do
    open(args, ctx)
  end

  defcmd "monero", "send, receive and mine Monero (XMR) in a window on the desktop (needs the monero app)", usage: "monero" do
    monero(args, ctx)
  end

  defcmd "wikipedia", "read Wikipedia offline, in Firefox, from a ZIM file on a drive or in your home (needs the kiwix-tools app)",
    usage: "wikipedia [open] | list | stop" do
    wikipedia(args, ctx)
  end

  defcmd "photo", "show pictures in a window on the desktop, and what the QR codes in them say: your Pictures folder, or FILE (needs the imagemagick app)",
    usage: "photo [FILE...|DIR]" do
    photo(args, ctx)
  end

  defcmd "reader", "read books (EPUB) and PDFs in a window on the desktop: your library, or FILE (needs the mupdf app)",
    usage: "reader [FILE...]" do
    reader(args, ctx)
  end

  defcmd "volume", "the sound volume: show it, set it (0-100, +N, -N), mute or unmute; the microphone's level (volume mic)",
    usage: "volume [N | +N | -N | up | down | mute | unmute | toggle] | mic [N | +N | -N | up | down]" do
    result =
      case args do
        [] -> {:ok, Sound.status()}
        ["mic" | rest] -> mic_level(rest)
        ["up"] -> Sound.change(5)
        ["down"] -> Sound.change(-5)
        ["mute"] -> Sound.mute(true)
        ["unmute"] -> Sound.mute(false)
        ["toggle"] -> Sound.mute(:toggle)
        ["+" <> n] -> with {d, ""} <- Integer.parse(n), do: Sound.change(d), else: (_ -> :usage)
        ["-" <> n] -> with {d, ""} <- Integer.parse(n), do: Sound.change(-d), else: (_ -> :usage)
        [n] -> with {v, ""} when v in 0..100 <- Integer.parse(String.trim_trailing(n, "%")), do: Sound.set_volume(v), else: (_ -> :usage)
        _ -> :usage
      end

    case result do
      {:ok, %{level: level, name: name}} ->
        IO.puts(ctx, "Microphone: #{level}% on #{name}")
        0

      {:ok, st} ->
        on = if st.card, do: " on #{st.card.name}", else: " (no sound card)"
        IO.puts(ctx, "Volume: #{st.volume}%#{if st.muted, do: ", muted"}#{on}")
        0

      {:error, reason} ->
        IO.err(ctx, "volume: #{reason}")
        1

      :usage ->
        IO.err(ctx, "usage: volume [N | +N | -N | up | down | mute | unmute | toggle] | mic [N | +N | -N | up | down]")
        2
    end
  end

  # `volume mic ...`
  defp mic_level([]), do: Sound.mic_level()
  defp mic_level(["up"]), do: Sound.change_mic_level(5)
  defp mic_level(["down"]), do: Sound.change_mic_level(-5)

  defp mic_level([<<sign, n::binary>>]) when sign in [?+, ?-] do
    with {d, ""} when d >= 0 <- Integer.parse(n), do: Sound.change_mic_level(if(sign == ?+, do: d, else: -d)), else: (_ -> :usage)
  end

  defp mic_level([n]) do
    with {v, ""} when v in 0..100 <- Integer.parse(String.trim_trailing(n, "%")), do: Sound.set_mic_level(v), else: (_ -> :usage)
  end

  defp mic_level(_), do: :usage

  defcmd "brightness", "the screen's brightness: show it, set it (0-100, +N, -N)",
    usage: "brightness [N | +N | -N | up | down]" do
    result =
      case args do
        [] -> Lepton.Brightness.status()
        ["up"] -> Lepton.Brightness.change(5)
        ["down"] -> Lepton.Brightness.change(-5)
        ["+" <> n] -> with {d, ""} <- Integer.parse(n), do: Lepton.Brightness.change(d), else: (_ -> :usage)
        ["-" <> n] -> with {d, ""} <- Integer.parse(n), do: Lepton.Brightness.change(-d), else: (_ -> :usage)
        [n] -> with {v, ""} when v in 0..100 <- Integer.parse(String.trim_trailing(n, "%")), do: Lepton.Brightness.set(v), else: (_ -> :usage)
        _ -> :usage
      end

    case result do
      {:ok, st} ->
        IO.puts(ctx, "Brightness: #{st.percent}% (#{st.name})")
        0

      {:error, reason} ->
        IO.err(ctx, "brightness: #{reason}")
        1

      :usage ->
        IO.err(ctx, "usage: brightness [N | +N | -N | up | down]")
        2
    end
  end

  @doc """
  `play` with WAV files only: Lepton plays them itself, no FFmpeg needed
  (the media player, `Lepton.Commands.Media`, sends them here). C-c stops.
  """
  def play_wavs(ctx, files) do
    case files do
      [] ->
        IO.err(ctx, "usage: play FILE.wav...")
        2

      files ->
        Enum.reduce_while(files, 0, fn file, _ ->
          path = Lepton.Ctx.path(ctx, file)

          case playing(ctx, fn -> Sound.play_wav(path) end) do
            :ok -> {:cont, 0}
            :stopped -> {:halt, 130}
            {:error, reason} -> {:cont, sound_error(ctx, "play", "#{file}: #{reason}")}
          end
        end)
    end
  end

  defcmd "beep", "play a tone (default 880 Hz for 150 ms)", usage: "beep [HZ [MS]]" do
    case beep_args(args) do
      {:ok, hz, ms} ->
        case playing(ctx, fn -> Sound.beep(hz, ms) end) do
          :ok -> 0
          :stopped -> 130
          {:error, reason} -> sound_error(ctx, "beep", reason)
        end

      :usage ->
        IO.err(ctx, "usage: beep [HZ [MS]] (20-20000 Hz, up to 10000 ms)")
        2
    end
  end

  defp beep_args(args) do
    case Enum.map(args, &Integer.parse/1) do
      nums when length(nums) <= 2 ->
        if Enum.all?(nums, &match?({_, ""}, &1)) do
          [hz, ms] = Enum.map(nums, &elem(&1, 0)) ++ Enum.drop([880, 150], length(nums))
          if hz in 20..20_000 and ms in 1..10_000, do: {:ok, hz, ms}, else: :usage
        else
          :usage
        end

      _ ->
        :usage
    end
  end

  defp sound_error(ctx, cmd, reason) do
    IO.err(ctx, "#{cmd}: #{reason}")
    1
  end

  defcmd "sound", "sound cards: list them, choose where sound plays, play a test tone",
    usage: "sound [list] | use N | use bluetooth | use auto | test" do
    case args do
      a when a in [[], ["list"]] ->
        st = Sound.status()

        if st.cards == [] do
          IO.puts(ctx, "No sound card. Add a sound device to the VM (UTM: Sound), or plug in USB audio.")
        else
          for c <- st.cards do
            mark = if st.card && st.card.id == c.id, do: "*", else: " "

            {n, vol} =
              cond do
                c[:type] == :bluetooth -> {"bt", "Bluetooth headphones"}
                c[:software] -> {c.index, "volume: #{c.master.name}"}
                true -> {c.index, "no volume control"}
              end

            IO.puts(ctx, "#{mark} #{String.pad_trailing(to_string(n), 2)} #{String.pad_trailing(c.name, 28)} #{vol}")
          end

          how = if st.chosen, do: "chosen with sound use", else: "the card added last"
          IO.puts(ctx, "(* plays sound: #{how})")
        end

        case Lepton.Sound.Speakers.status() do
          :none -> :ok
          :on -> IO.puts(ctx, "The Mac's speakers are on (speakersafetyd keeps them from overheating).")
          :starting -> IO.puts(ctx, "The Mac's speakers: starting speakersafetyd.")
          :missing -> IO.puts(ctx, "The Mac's speakers stay off: this Lepton has no speakersafetyd.")
          {:off, why} -> IO.puts(ctx, "The Mac's speakers are off: #{why}.")
        end

        0

      ["use", "auto"] ->
        sound_result(ctx, Sound.use_card(nil))

      ["use", b] when b in ["bluetooth", "bt"] ->
        sound_result(ctx, Sound.use_card(:bluetooth))

      ["use", n] ->
        case Integer.parse(n) do
          {i, ""} -> sound_result(ctx, Sound.use_card(i))
          _ ->
            IO.err(ctx, "usage: sound use N | bluetooth | auto")
            2
        end

      ["test"] ->
        # Three rising notes: C, E, G, as one stream (Bluetooth headphones
        # take a moment to start each stream, which ate notes played apart).
        chime = fn -> Sound.play(Enum.map([523, 659, 784], &Sound.tone(&1, 180)), 48_000, 1) end

        case playing(ctx, chime) do
          :ok -> 0
          :stopped -> 130
          {:error, reason} -> sound_error(ctx, "sound", reason)
        end

      _ ->
        IO.err(ctx, "usage: sound [list] | use N | use bluetooth | use auto | test")
        2
    end
  end

  defp sound_result(ctx, {:ok, st}) do
    IO.puts(ctx, "Sound plays on #{(st.card && st.card.name) || "no card"}.")
    0
  end

  defp sound_result(ctx, {:error, reason}), do: sound_error(ctx, "sound", reason)

  # Play in a process of its own, so C-c (or the shell going away) stops the sound.
  defp playing(_ctx, fun) do
    me = self()
    {pid, ref} = spawn_monitor(fn -> send(me, {:played, self(), fun.()}) end)
    wait_playing(pid, ref)
  end

  defp wait_playing(pid, ref) do
    receive do
      {:played, ^pid, result} ->
        Process.demonitor(ref, [:flush])
        result

      {:signal, sig} when sig in [:int, :term] ->
        Process.exit(pid, :kill)
        :stopped

      {:DOWN, ^ref, _, _, reason} ->
        {:error, inspect(reason)}
    end
  end

  # -- open (xdg-open) ---------------------------------------------------------------------------

  @text ~w(.txt .md .ex .exs .erl .hrl .sh .zsh .bash .toml .json .yml .yaml .xml .css .js .ts .py .rb .c .h .rs .go .conf .cfg .ini .log .csv .el .lisp .heex .eex)

  defp open([], ctx) do
    IO.err(ctx, "usage: open FILE|DIR|URL...")
    2
  end

  defp open(args, ctx) do
    case open_plan(args, ctx) do
      {:ok, %{browser: urls, editor: files, player: media, torrent: torrents, snes: games, reader: books, photo: pictures}} ->
        # Torrents (.torrent files, magnet links): added, and the Torrents window opened.
        status = Enum.reduce(torrents, 0, fn t, s -> max(s, Lepton.Commands.invoke(elem(Lepton.Commands.lookup("torrent"), 1), ["open", t], ctx)) end)
        status = if urls == [] or status != 0, do: status, else: Lepton.Commands.invoke(elem(Lepton.Commands.lookup("firefox"), 1), urls, ctx)
        status = if media == [] or status != 0, do: status, else: open_media(media, ctx)
        # SNES games: each in the emulator.
        status = Enum.reduce(games, status, fn g, s -> if s != 0, do: s, else: open_snes(g, ctx) end)
        # Books and PDFs: the Reader, a window each.
        status = if books == [] or status != 0, do: status, else: in_window("reader", books, ctx, Lepton.Reader.installed?(), "Reader", &reader/2)
        # Pictures: Photo, all in one window.
        status = if pictures == [] or status != 0, do: status, else: in_window("photo", pictures, ctx, Lepton.Photo.installed?(), "Photo", &photo/2)
        if files == [] or status != 0, do: status, else: edit(files, ctx)

      {:error, msg} ->
        IO.err(ctx, "open: " <> msg)
        1
    end
  end

  @doc false
  # What opens where: `{:ok, %{browser: [url], editor: [path]}}` or `{:error, message}`.
  def open_plan(args, ctx) do
    Enum.reduce_while(args, {:ok, %{browser: [], editor: [], player: [], torrent: [], snes: [], reader: [], photo: []}}, fn arg, {:ok, plan} ->
      case open_kind(arg, Lepton.Ctx.path(ctx, arg)) do
        {:browser, url} -> {:cont, {:ok, %{plan | browser: plan.browser ++ [url]}}}
        {:editor, path} -> {:cont, {:ok, %{plan | editor: plan.editor ++ [path]}}}
        {:player, path} -> {:cont, {:ok, %{plan | player: plan.player ++ [path]}}}
        {:torrent, t} -> {:cont, {:ok, %{plan | torrent: plan.torrent ++ [t]}}}
        {:snes, path} -> {:cont, {:ok, %{plan | snes: plan.snes ++ [path]}}}
        {:reader, path} -> {:cont, {:ok, %{plan | reader: plan.reader ++ [path]}}}
        {:photo, path} -> {:cont, {:ok, %{plan | photo: plan.photo ++ [path]}}}
        {:error, msg} -> {:halt, {:error, msg}}
      end
    end)
  end

  @doc false
  def open_kind(arg, path) do
    cond do
      Regex.match?(~r/^magnet:\?/i, arg) -> {:torrent, arg}
      Regex.match?(~r/^(https?|file|ftp):/i, arg) -> {:browser, arg}
      File.dir?(path) -> {:browser, file_url(path <> "/")}
      not File.exists?(path) -> {:error, "#{arg}: no such file or directory"}
      true -> by_contents(arg, path)
    end
  end

  defp file_url(path), do: "file://" <> URI.encode(String.replace(path, ~r{/+}, "/"))

  # Media: the Media Player, in a window of its own on the desktop (as the
  # Start menu opens it: play, its video in a window), else here.
  defp open_media(paths, ctx) do
    case Process.whereis(Photon) && session_env(ctx) do
      {:ok, env} ->
        command = "play " <> Enum.map_join(paths, " ", &("'" <> String.replace(&1, "'", "'\\''") <> "'"))

        case Term.start(env: env, user: ctx.user, cwd: ctx.cwd, command: command, title: "Media Player") do
          {:ok, _} -> 0
          {:error, reason} -> IO.err(ctx, "open: can't open the Media Player: #{inspect(reason)}"); 1
        end

      _ ->
        Lepton.Commands.invoke(elem(Lepton.Commands.lookup("play"), 1), paths, ctx)
    end
  end

  # Files for an app with a window of its own (the Reader, Photo), here
  # (offering to install what it needs, in a terminal) or, from the desktop
  # with that still to be installed, from a terminal window that does it.
  defp in_window(name, paths, ctx, installed?, title, run) do
    case session_env(ctx) do
      {:ok, env} when not installed? and ctx.tty in [nil, false] ->
        command = Enum.map_join([name | paths], " ", &("'" <> String.replace(&1, "'", "'\\''") <> "'")) <> " || read -p 'Press Enter to close this window. ' answer"
        {:ok, _} = Term.start(env: env, user: ctx.user, cwd: ctx.cwd, command: command, title: title)
        0

      _ ->
        run.(paths, ctx)
    end
  end

  # Photo: the Pictures folder, a folder, a FILE (and the others of its
  # folder), or several.
  defp photo(args, ctx) do
    paths = Enum.map(args, &Lepton.Ctx.path(ctx, &1))

    cond do
      Enum.any?(args, &String.starts_with?(&1, "-")) or (length(paths) > 1 and Enum.any?(paths, &File.dir?/1)) ->
        IO.err(ctx, "usage: photo [FILE...|DIR]")
        2

      missing = Enum.find(Enum.zip(args, paths), fn {_, p} -> not File.exists?(p) end) ->
        IO.err(ctx, "photo: #{elem(missing, 0)}: no such file or folder")
        1

      match?({:error, _}, session_env(ctx)) ->
        IO.err(ctx, "photo: Photo is a window on the desktop (start it with: photon)")
        1

      not Lepton.Photo.installed?() and Apps.offer_install(ctx, "imagemagick", "Photo reads pictures with ImageMagick") != :installed ->
        1

      true ->
        {:ok, env} = session_env(ctx)

        case Lepton.Photo.Window.start(env: Map.put_new(env, "HOME", Lepton.Ctx.home(ctx)), user: ctx.user, open: paths) do
          {:ok, _} -> 0
          {:error, reason} -> IO.err(ctx, "photo: can't open the window: #{inspect(reason)}"); 1
        end
    end
  end

  # The Reader: the library, or each FILE in a window of its own.
  defp nonempty([]), do: nil
  defp nonempty(list), do: list

  defp reader(args, ctx) do
    paths = Enum.map(args, &Lepton.Ctx.path(ctx, &1))

    cond do
      Enum.any?(args, &String.starts_with?(&1, "-")) ->
        IO.err(ctx, "usage: reader [FILE...]")
        2

      missing = Enum.find(Enum.zip(args, paths), fn {_, p} -> not File.regular?(p) end) ->
        IO.err(ctx, "reader: #{elem(missing, 0)}: no such file")
        1

      # Books with Readium LCP (DRM): why not, and the others still open.
      # (Run from the desktop without a terminal, as from Files, the window says why.)
      protected = (ctx.tty not in [nil, false] or match?({:error, _}, session_env(ctx))) && nonempty(Enum.filter(Enum.zip(args, paths), fn {_, p} -> Lepton.Reader.lcp(p) end)) ->
        for {arg, p} <- protected, do: IO.err(ctx, "reader: can't open #{arg}: " <> Lepton.Reader.lcp_reason(Lepton.Reader.lcp(p), link: true))
        rest = for {arg, p} <- Enum.zip(args, paths), not Enum.any?(protected, &(elem(&1, 1) == p)), do: arg
        if rest == [], do: 1, else: max(reader(rest, ctx), 1)

      match?({:error, _}, session_env(ctx)) ->
        IO.err(ctx, "reader: the Reader is a window on the desktop (start it with: photon)")
        1

      not Lepton.Reader.installed?() and Apps.offer_install(ctx, "mupdf", "The Reader draws books and PDFs with MuPDF") != :installed ->
        1

      true ->
        {:ok, env} = session_env(ctx)
        env = Map.put_new(env, "HOME", Lepton.Ctx.home(ctx))

        Enum.reduce_while(if(paths == [], do: [nil], else: paths), 0, fn path, _ ->
          case Lepton.Reader.Window.start(env: env, user: ctx.user, open: path) do
            {:ok, _} -> {:cont, 0}
            {:error, reason} -> IO.err(ctx, "reader: can't open the window: #{inspect(reason)}"); {:halt, 1}
          end
        end)
    end
  end

  defp monero([], ctx) do
    cond do
      match?({:error, _}, session_env(ctx)) ->
        IO.err(ctx, "monero: Monero is a window on the desktop (start it with: photon)")
        1

      not Lepton.Monero.installed?() and Apps.offer_install(ctx, "monero", "The wallet and the miner are Monero's own and XMRig") != :installed ->
        1

      true ->
        {:ok, env} = session_env(ctx)

        case Lepton.Monero.Window.start(env: Map.put_new(env, "HOME", Lepton.Ctx.home(ctx)), user: ctx.user) do
          {:ok, _} -> 0
          {:error, reason} -> IO.err(ctx, "monero: can't open the window: #{inspect(reason)}"); 1
        end
    end
  end

  defp monero(_, ctx) do
    IO.err(ctx, "usage: monero")
    2
  end

  defp wikipedia(a, ctx) when a in [[], ["open"]] do
    books = Lepton.Wikipedia.books(Lepton.Ctx.home(ctx))

    cond do
      not Lepton.Wikipedia.installed?() and Apps.offer_install(ctx, "kiwix-tools", "Kiwix reads Wikipedia from its file") != :installed ->
        1

      books.ready == [] ->
        for b <- books.partial, do: IO.err(ctx, "wikipedia: #{b.path} isn't complete (still downloading, or the download was cut short)")
        if books.partial == [], do: IO.err(ctx, "wikipedia: no ZIM file on a drive or in your home")
        IO.puts(ctx, Lepton.Wikipedia.how_to_get(Lepton.Wikipedia.suggested_dir(Lepton.Ctx.home(ctx))))
        1

      true ->
        with {:ok, url, page} <- Lepton.Wikipedia.serve(Enum.map(books.ready, & &1.path), ctx.user) do
          case session_env(ctx) do
            {:ok, _} ->
              IO.puts(ctx, "Wikipedia is at #{url}")
              Lepton.Commands.invoke(elem(Lepton.Commands.lookup("firefox"), 1), [url], ctx)

            # (no desktop: the text browser shows it)
            _ ->
              IO.puts(ctx, "Wikipedia is at #{url} (on the desktop, this opens it in Firefox). Here: www #{page}")
              0
          end
        else
          {:error, why} -> IO.err(ctx, "wikipedia: #{why}"); 1
        end
    end
  end

  defp wikipedia(["list"], ctx) do
    books = Lepton.Wikipedia.books(Lepton.Ctx.home(ctx))
    for b <- books.ready, do: IO.puts(ctx, "#{b.path}  #{Lepton.Wikipedia.size(b.size)}")
    for b <- books.partial, do: IO.puts(ctx, "#{b.path}  #{Lepton.Wikipedia.size(b.size)}  (not complete)")
    if books.ready == [] and books.partial == [], do: IO.err(ctx, "wikipedia: no ZIM file on a drive or in your home")
    if books.ready == [], do: 1, else: 0
  end

  defp wikipedia(["stop"], ctx) do
    case Lepton.Wikipedia.stop(ctx.user) do
      :ok -> IO.puts(ctx, "Stopped.")
      :not_running -> IO.puts(ctx, "Wikipedia isn't running.")
    end

    0
  end

  defp wikipedia(_, ctx) do
    IO.err(ctx, "usage: wikipedia [open] | list | stop")
    2
  end

  # A SNES game: the emulator, from a terminal window of its own on the
  # desktop (as the Start menu's SNES: it offers to install the app first).
  defp open_snes(path, ctx) do
    case Process.whereis(Photon) && session_env(ctx) do
      {:ok, env} ->
        command = "snes '" <> String.replace(path, "'", "'\\''") <> "'"

        case Term.start(env: env, user: ctx.user, cwd: ctx.cwd, command: command, title: "SNES") do
          {:ok, _} -> 0
          {:error, reason} -> IO.err(ctx, "open: can't open the SNES emulator: #{inspect(reason)}"); 1
        end

      _ ->
        Lepton.Commands.invoke(elem(Lepton.Commands.lookup("snes"), 1), [path], ctx)
    end
  end

  defp by_contents(arg, path) do
    head = case File.open(path, [:read, :binary], &:file.read(&1, 8192)) do
      {:ok, {:ok, data}} -> data
      _ -> ""
    end

    ext = String.downcase(Path.extname(path))

    cond do
      # PDFs and books (EPUB, ...): the Reader.
      Lepton.Reader.book?(path, head) -> {:reader, path}
      ext == ".torrent" -> {:torrent, path}
      # SNES games (.sfc, .smc): the SNES emulator.
      Lepton.SNES.rom?(path) -> {:snes, path}
      # Videos, music and playlists (.m3u, .m3u8, .pls: what they list, or
      # an HLS stream): the media player. (`le` edits a playlist as text.)
      Lepton.Player.CLI.media?(path) -> {:player, path}
      Lepton.Photo.picture?(path, head) or Lepton.Photo.named?(path) -> {:photo, path}
      ext in @text or text?(head) -> {:editor, path}
      true -> {:error, "#{arg}: don't know what opens this kind of file"}
    end
  end

  # UTF-8 with no NUL bytes (an empty file is text too). The 8 KiB read may cut a character short.
  defp text?(head), do: not String.contains?(head, <<0>>) and Enum.any?(0..3, &String.valid?(binary_part(head, 0, max(byte_size(head) - &1, 0))))

  # In the terminal: le, here. Without one (on the desktop): le in a terminal window.
  defp edit(files, ctx) do
    cond do
      ctx.tty ->
        Lepton.Commands.invoke(elem(Lepton.Commands.lookup("le"), 1), files, ctx)

      match?({:ok, _}, session_env(ctx)) ->
        {:ok, env} = session_env(ctx)
        command = Enum.map_join(["le" | files], " ", &("'" <> String.replace(&1, "'", "'\\''") <> "'"))
        {:ok, _} = Term.start(env: env, user: ctx.user, cwd: ctx.cwd, command: command, title: "Text Editor")
        0

      true ->
        IO.err(ctx, "open: le needs a terminal (or the desktop)")
        1
    end
  end

  defp widevine(args, ctx) when args not in [[], ["status"], ["install"], ["update"], ["remove"]] do
    IO.err(ctx, "usage: widevine [status] | install | update | remove")
    2
  end

  defp widevine(args, ctx) when args in [[], ["status"]] do
    if Lepton.Widevine.installed?() do
      IO.puts(ctx, "Widevine #{Lepton.Widevine.version()} is installed (#{Lepton.Widevine.gmp_dir()}).")
    else
      IO.puts(ctx, "Widevine is not installed. Install it with: sudo widevine install")
    end

    0
  end

  defp widevine([cmd], ctx) when ctx.user != "root", do: Users.denied(ctx, "widevine #{cmd}")

  defp widevine(["remove"], ctx) do
    Lepton.Widevine.remove()
    IO.puts(ctx, "Removed Widevine (restart Firefox).")
    0
  end

  defp widevine(["update"], ctx) do
    if Lepton.Widevine.installed?(), do: widevine_get("update", ctx), else: (IO.err(ctx, "widevine: not installed (sudo widevine install)"); 1)
  end

  defp widevine(["install"], ctx), do: widevine_get("install", ctx)

  defp widevine_get(cmd, ctx) do
    from = Lepton.Widevine.chrome_version()

    case Lepton.Widevine.latest() do
      {:error, reason} ->
        IO.err(ctx, "widevine: #{if is_binary(reason), do: reason, else: inspect(reason)}")
        1

      {:ok, %{version: ^from} = pkg} when cmd == "update" ->
        IO.puts(ctx, "Widevine #{Lepton.Widevine.version()} is up to date (from Google Chrome #{pkg.version}).")
        0

      {:ok, pkg} ->
        IO.puts(ctx, "Widevine is Google's software, not open source. It comes from Google (dl.google.com),")
        IO.puts(ctx, "under Google's terms: #{Path.join(Lepton.Widevine.dir(), "LICENSE")} once installed.")

        case Lepton.Widevine.install(pkg, &IO.puts(ctx, &1)) do
          :ok ->
            if Apps.running?("firefox"), do: IO.puts(ctx, "Restart Firefox to use it.")
            0

          {:error, reason} ->
            IO.err(ctx, "widevine: #{if is_binary(reason), do: reason, else: inspect(reason)}")
            1
        end
    end
  end

  defp app(args, ctx) when args in [[], ["list"]] do
    for name <- Apps.names() do
      app = Apps.get(name)

      status =
        case Apps.info(name) do
          %{packages: pkgs, size: size} ->
            checked = if t = Apps.checked_at(name), do: ", checked for updates #{Calendar.strftime(DateTime.from_unix!(t), "%Y-%m-%d")}", else: ""
            ready = if Apps.staged?(name), do: "; an update is ready (applies when it next starts)", else: ""
            "#{Apps.version(name)} (#{length(pkgs)} packages, #{div(size, 1_000_000)} MB#{checked})#{ready}"

          nil ->
            "not installed"
        end

      IO.puts(ctx, "#{String.pad_trailing(name, 12)} #{String.pad_trailing(app.summary, 28)} #{status}")
    end

    # Alpine packages installed as apps (app install PACKAGE)
    case Lepton.Apps.Packages.names() do
      [] ->
        IO.puts(ctx, "\nAny Alpine package installs as an app too: app search WORDS, then app install PACKAGE.")

      names ->
        IO.puts(ctx, "\nPackages installed as apps:")

        for name <- names do
          d = Lepton.Apps.Packages.definition(name)
          cmds = if d.commands == [], do: "", else: " - commands: " <> Enum.join(Enum.take(d.commands, 8), " ") <> if(length(d.commands) > 8, do: " ...", else: "")
          IO.puts(ctx, "#{String.pad_trailing(name, 12)} #{Apps.version(name)}#{cmds}")
        end
    end

    0
  end

  # app search WORDS: Alpine's packages whose name or description has them all
  defp app(["search" | words], ctx) do
    {o, words} = Lepton.Args.getopt(words, "an:")

    if words == [] do
      IO.err(ctx, "usage: app search [-a] [-n N] WORDS")
      2
    else
      case Lepton.Apps.Packages.index() do
        {:ok, index} ->
          found = Lepton.Alpine.search(index, words, all: o["a"] == true)
          limit = (o["n"] && String.to_integer(o["n"])) || 25

          if found == [] do
            IO.puts(ctx, "No package matches #{Enum.join(words, " ")}.")
            1
          else
            width = found |> Enum.take(limit) |> Enum.map(&String.length(&1.name)) |> Enum.max()

            for p <- Enum.take(found, limit) do
              mark = if Apps.installed?(p.name), do: " [installed]", else: if(Apps.get_builtin(p.name), do: " [a Lepton app]", else: "")
              IO.puts(ctx, "#{String.pad_trailing(p.name, width)}  #{String.pad_trailing(p.version, 14)} #{p.description}#{mark}")
            end

            if length(found) > limit, do: IO.puts(ctx, "... #{length(found) - limit} more (app search -n #{length(found)} #{Enum.join(words, " ")})")
            IO.puts(ctx, "\napp info PACKAGE says more; sudo app install PACKAGE installs one.")
            0
          end

        {:error, reason} ->
          IO.err(ctx, "app: can't read Alpine's package index: #{inspect(reason)}")
          1
      end
    end
  end

  # app info NAME: what a package is, what it needs, what it gives
  defp app(["info", name], ctx) do
    case Lepton.Apps.Packages.index() do
      {:ok, index} ->
        case index.packages[name] do
          nil ->
            IO.err(ctx, "app: no package called #{name} (app search #{name})")
            1

          p ->
            {deps, total, installed} =
              case Lepton.Alpine.resolve(index, [name], ~r/^(busybox.*|alpine-baselayout.*|apk-tools.*|openrc.*|.*-openrc)$/) do
                {:ok, pkgs} -> {length(pkgs) - 1, Enum.sum(Enum.map(pkgs, & &1.size)), Enum.sum(Enum.map(pkgs, & &1.installed_size))}
                _ -> {0, p.size, p.installed_size}
              end

            cmds = Lepton.Apps.Packages.commands_of(index, p)
            builtin = for c <- cmds, Map.has_key?(Lepton.Commands.builtins(), c), do: c
            IO.puts(ctx, "#{p.name} #{p.version} (Alpine #{Lepton.Alpine.branch()}, #{p.repo})")
            IO.puts(ctx, "  #{p.description}")
            if p.url, do: IO.puts(ctx, "  #{p.url}")
            if p.license, do: IO.puts(ctx, "  License: #{p.license}")
            IO.puts(ctx, "  Commands: #{if cmds == [], do: "(none)", else: Enum.join(cmds, " ")}")
            if builtin != [], do: IO.puts(ctx, "  (#{Enum.join(builtin, ", ")}: Lepton has commands of those names; app run #{name} NAME runs the package's)")
            IO.puts(ctx, "  Needs #{deps} other packages: #{div(total, 1_000_000)} MB to download, #{div(installed, 1_000_000)} MB installed")

            status =
              cond do
                Apps.get_builtin(name) -> "A Lepton app: app install #{name}"
                Apps.installed?(name) -> "Installed (#{Apps.version(name)})"
                true -> "Not installed: sudo app install #{name}"
              end

            IO.puts(ctx, "  " <> status)
            0
        end

      {:error, reason} ->
        IO.err(ctx, "app: can't read Alpine's package index: #{inspect(reason)}")
        1
    end
  end

  # app run PACKAGE COMMAND [ARGS]: a package's command, also one named like a Lepton command
  # A graphical app's window, on the desktop, without waiting for it
  # (as the desktop's icons open it): GIMP, say. Its output goes to
  # ~/.cache/lepton/NAME.log.
  defp app(["open", name | files], ctx) do
    app = Apps.get(name)

    cond do
      not Apps.installed?(name) ->
        IO.err(ctx, "app: #{name} isn't installed (#{if Users.root?(ctx), do: "", else: "sudo "}app install #{name})")
        1

      app[:exe] == nil ->
        IO.err(ctx, "app: #{name} has no window to open#{commands_hint(app)}")
        1

      !ctx.env["WAYLAND_DISPLAY"] ->
        IO.err(ctx, "app: #{name} opens on the desktop (photon)")
        1

      true ->
        Apps.maintain(name)
        # (files as the app will find them: it starts in your home)
        args = Enum.map(files, &if(File.exists?(Path.expand(&1, ctx.cwd)), do: Path.expand(&1, ctx.cwd), else: &1))
        {:ok, pid} = Apps.launch(name, args, ctx)
        IO.puts(ctx, "#{app.title} is starting (process #{pid}); what it prints goes to ~/.cache/lepton/#{name}.log.")
        0
    end
  end

  defp app(["run", name, cmd | args], ctx) do
    cond do
      not Apps.installed?(name) ->
        IO.err(ctx, "app: #{name} isn't installed")
        1

      Lepton.Apps.Packages.program(name, cmd) == nil ->
        IO.err(ctx, "app: #{name} has no command #{cmd}")
        127

      true ->
        Lepton.Apps.Packages.run(name, cmd, args, ctx)
    end
  end

  defp app([cmd | _], ctx) when cmd in ~w(install reinstall update update-all remove) and ctx.user != "root", do: Users.denied(ctx, "app #{cmd}")

  # Every installed app, one after another, and what became of each.
  defp app(["update-all"], ctx) do
    case (Apps.names() ++ Lepton.Apps.Packages.names()) |> Enum.filter(&Apps.installed?/1) do
      [] ->
        IO.puts(ctx, "No apps installed (app shows those there are).")
        0

      names ->
        results =
          for name <- names do
            IO.puts(ctx, "== #{name}")
            before = Apps.version(name)
            status = app(["update", name], ctx)
            {name, status, before, Apps.version(name)}
          end

        updated = for {n, 0, b, a} <- results, b != a, do: "#{n} #{b} -> #{a}"
        current = for {n, 0, b, a} <- results, b == a, do: n
        failed = for {n, s, _, _} <- results, s != 0, do: n
        IO.puts(ctx, "")
        if updated != [], do: IO.puts(ctx, "Updated: " <> Enum.join(updated, ", "))
        if current != [], do: IO.puts(ctx, "Up to date: " <> Enum.join(current, ", "))
        if failed != [], do: IO.err(ctx, "Failed: " <> Enum.join(failed, ", "))
        if failed == [], do: 0, else: 1
    end
  end

  defp app(["update"], ctx) do
    (Apps.names() ++ Lepton.Apps.Packages.names()) |> Enum.filter(&Apps.installed?/1) |> Enum.map(&app(["update", &1], ctx)) |> Enum.max(fn -> 0 end)
  end

  defp app(["update", name], ctx) do
    cond do
      not Apps.installed?(name) ->
        IO.err(ctx, "app: #{name} is not installed")
        1

      true ->
        case Apps.stage(name, &IO.puts(ctx, &1)) do
          {:ok, :current} ->
            IO.puts(ctx, "#{name} is up to date (#{Apps.version(name)}).")
            0

          {:ok, {:staged, changes}} ->
            for {pkg, old, new} <- changes, do: IO.puts(ctx, "  #{pkg}: #{old || "(new)"} -> #{new || "(removed)"}")

            if Apps.running?(name) do
              IO.puts(ctx, "#{name} is running: the update applies when it next starts.")
              0
            else
              IO.puts(ctx, "Setting up...")

              case Apps.apply_staged(name) do
                :ok ->
                  IO.puts(ctx, "Updated #{name} to #{Apps.version(name)}.")
                  0

                {:error, reason} ->
                  IO.err(ctx, "app: #{reason} (#{name} was left as it was)")
                  1
              end
            end

          {:error, reason} ->
            IO.err(ctx, "app: #{reason}")
            1
        end
    end
  end

  defp app(["install", name], ctx) do
    if Apps.installed?(name) do
      IO.puts(ctx, "#{name} is already installed.")
      0
    else
      # (one of Lepton's own apps, else any Alpine package)
      result = if Apps.get_builtin(name), do: Apps.install(name, &IO.puts(ctx, &1)), else: Lepton.Apps.Packages.install(name, &IO.puts(ctx, &1))

      case result do
        :ok ->
          IO.puts(ctx, "Installed #{name}.")
          if name == "docker", do: docker_installed(ctx)

          case Lepton.Apps.Packages.definition(name) do
            %{commands: [_ | _] = cmds} ->
              usable = Enum.reject(cmds, &Map.has_key?(Lepton.Commands.builtins(), &1))
              taken = cmds -- usable
              if usable != [], do: IO.puts(ctx, "Commands: " <> Enum.join(usable, " "))
              if taken != [], do: IO.puts(ctx, "(#{Enum.join(taken, ", ")}: Lepton's own commands keep those names; app run #{name} COMMAND runs the package's)")

            _ ->
              :ok
          end

          0

        {:error, reason} ->
          IO.err(ctx, "app: #{reason}")
          1
      end
    end
  end

  # Download and set up every package again (the profile in your home is kept).
  defp app(["reinstall", name], ctx) do
    cond do
      Apps.get(name) == nil ->
        IO.err(ctx, "app: no app called #{name} (apps: #{Enum.join(Apps.names(), ", ")})")
        1

      Apps.running?(name) ->
        IO.err(ctx, "app: #{name} is running: close it first")
        1

      true ->
        for u <- Users.list(), Apps.processes(name, u.uid) != [], do: Apps.clear_leftovers(name, u, u.home)
        File.rm_rf(Apps.staged_dir(name))

        case Apps.install(name, &IO.puts(ctx, &1)) do
          :ok ->
            IO.puts(ctx, "Reinstalled #{name} (#{Apps.version(name)}).")
            0

          {:error, reason} ->
            IO.err(ctx, "app: #{reason} (#{name} was left as it was)")
            1
        end
    end
  end

  defp app(["remove", name], ctx) do
    case Apps.remove(name) do
      :ok ->
        IO.puts(ctx, "Removed #{name}.")
        0

      {:error, reason} ->
        IO.err(ctx, "app: #{reason}")
        1
    end
  end

  defp app(_args, ctx) do
    IO.err(ctx, "usage: app [list] | install NAME | reinstall NAME | update [NAME] | remove NAME")
    2
  end

  defp photon(args, ctx) when args in [[], ["start"]], do: start(ctx, "photon")

  defp photon(["term" | command], ctx) do
    with {:ok, env} <- session_env(ctx),
         {:ok, _} <- Term.start(env: env, user: ctx.user, cwd: ctx.cwd, command: if(command != [], do: Enum.join(command, " "))) do
      0
    else
      {:error, reason} when is_binary(reason) ->
        IO.err(ctx, "photon: #{reason}")
        1

      {:error, reason} ->
        IO.err(ctx, "photon: cannot open a terminal: #{inspect(reason)}")
        1
    end
  end

  defp photon(["info"], ctx) do
    case Process.whereis(Photon) do
      nil ->
        IO.puts(ctx, "Photon is not running. Start it with: photon")
        0

      pid ->
        info = Photon.info(pid)
        {w, h} = info.output
        style = if info.wm == Lepton.Photon.WM.Classic, do: "classic", else: "photon"
        displays = Photon.displays(pid)
        n = length(displays.displays)
        on = if n > 1, do: " on #{n} displays (#{displays.mode})", else: ""
        IO.puts(ctx, "Photon: #{w}x#{h}#{on}, #{style} window manager, socket #{info.socket}")
        IO.puts(ctx, "#{info.clients} client(s), #{length(info.windows)} window(s)")

        for win <- info.windows do
          mark = cond do
            win.focused -> "*"
            win[:minimized] -> "_"
            true -> " "
          end
          IO.puts(ctx, " #{mark} #{Lepton.Width.pad(Lepton.Width.cut(win.title || "(untitled)", 30, "…"), 30)} #{String.pad_trailing(win.app_id || "", 14)} #{win.width}x#{win.height} at #{win.x},#{win.y}")
        end

        0
    end
  end

  defp photon(["display" | mode], ctx) when mode in [[], ["extend"], ["mirror"]] do
    case Process.whereis(Photon) do
      nil ->
        IO.err(ctx, "photon: not running")
        1

      pid ->
        show_displays(ctx, if(mode == [], do: Photon.displays(pid), else: Photon.display_mode(pid, String.to_existing_atom(hd(mode)))))
    end
  end

  # display scale PERCENT [N]: how big things are on display N (from 1).
  defp photon(["display", "scale", pct | which], ctx) when length(which) <= 1 do
    pid = Process.whereis(Photon)
    count = if pid, do: length(Photon.displays(pid).displays), else: 0

    with {:running, true} <- {:running, pid != nil},
         {:percent, {pct, rest}} when rest in ["", "%"] <- {:percent, Integer.parse(pct)},
         {:which, {n, ""}} when n >= 1 and n <= count <- {:which, if(which == [] and count == 1, do: {1, ""}, else: Integer.parse(Enum.join(which)))},
         {:ok, info} <- Photon.display_scale(pid, n - 1, pct) do
      show_displays(ctx, info)
    else
      {:running, _} -> photon_error(ctx, "not running", 1)
      {:percent, _} -> photon_error(ctx, "#{pct}: not a percentage, such as 75", 2)
      {:which, _} when which == [] -> photon_error(ctx, "which display? Say its number (1 to #{count}): photon display scale #{pct} 2", 2)
      {:which, _} -> photon_error(ctx, "no display #{hd(which)} (photon display lists them)", 1)
      {:error, message} -> photon_error(ctx, message, 1)
    end
  end

  defp photon(["stats"], ctx) do
    case Process.whereis(Photon) do
      nil ->
        IO.err(ctx, "photon: not running")
        1

      pid ->
        %{frames: frames, seconds: secs, displays: displays} = Photon.stats(pid)
        n = length(frames)

        if n == 0 do
          IO.puts(ctx, "Photon, the last #{secs} s: no frames (nothing on the screen changed)")
        else
          avg = fn key -> Enum.sum(Enum.map(frames, & &1[key])) / n end
          top = fn key -> Enum.max(Enum.map(frames, & &1[key])) end
          ms = fn us -> :erlang.float_to_binary(us / 1000, decimals: 1) <> " ms" end
          IO.puts(ctx, "Photon, the last #{secs} s: #{n} frame#{if n != 1, do: "s"} (#{:erlang.float_to_binary(n / secs, decimals: 1)} a second)")
          IO.puts(ctx, "  composing:        #{ms.(avg.(:compose))} on average, #{ms.(top.(:compose))} at most")
          IO.puts(ctx, "  writing:          #{ms.(avg.(:write))} on average, #{ms.(top.(:write))} at most")
          IO.puts(ctx, "  pixels per frame: #{group(round(avg.(:pixels)))} on average, #{group(top.(:pixels))} at most")
        end

        IO.puts(ctx, "Displays:")
        for d <- displays.displays, do: IO.puts(ctx, "  #{d.path}  #{d.width}x#{d.height}  #{d.driver || "framebuffer"}#{via(d.via)}")
        0
    end
  end

  defp photon(["screenshot", file], ctx), do: screenshot([file], ctx)

  defp photon(["stop"], ctx) do
    case Process.whereis(Photon) do
      nil ->
        IO.err(ctx, "photon: not running")
        1

      pid ->
        GenServer.stop(pid)
        0
    end
  end

  defp photon(_args, ctx) do
    IO.err(ctx, "usage: photon [start] | term [COMMAND...] | info | stats | display [extend|mirror|scale PERCENT [N]] | screenshot FILE.png | stop")
    2
  end

  defp via(:kms), do: ", through KMS"
  defp via(:fbdev), do: ", through its framebuffer device"
  defp via(_), do: ""

  defp show_displays(ctx, info) do
    n = length(info.displays)
    how = if n > 1, do: ", #{if info.mode == :mirror, do: "mirrored", else: "extended side by side"}", else: ""
    IO.puts(ctx, "#{n} display#{if n != 1, do: "s"}#{how}:")

    for {d, i} <- Enum.with_index(info.displays) do
      where = if info.mode == :extend, do: " at #{d.x},#{d.y}", else: ""
      primary = if i == 0, do: " (primary)", else: ""
      # (mirrored, the others show the first one's picture, as big as fits)
      {w, h} = d.desktop
      scale = if d.scale != 100 and (info.mode == :extend or i == 0), do: ", at #{d.scale}% (#{w}x#{h})", else: ""
      IO.puts(ctx, "  #{i + 1}  #{d.path}  #{d.width}x#{d.height}#{scale}  #{d.driver || "framebuffer"}#{via(d.via)}#{where}#{primary}")
    end

    0
  end

  defp photon_error(ctx, message, status) do
    IO.err(ctx, "photon: #{message}")
    status
  end

  defp group(n), do: n |> Integer.to_string() |> String.reverse() |> String.replace(~r/(\d{3})(?=\d)/, "\\1,") |> String.reverse()

  defp start(ctx, wm) do
    with nil <- Process.whereis(Photon),
         {:ok, out} <- Output.framebuffer(Output.primary()) do
      dir = runtime_dir(ctx)
      env = Map.merge(ctx.env, %{"XDG_RUNTIME_DIR" => dir, "WAYLAND_DISPLAY" => "wayland-0"})
      open = fn opts -> open(opts, env, ctx) end

      # Print and the other screenshot keys save into ~/Pictures, as you.
      save = fn png -> save_shot(ctx, png, nil) end
      # At power-off the app windows are kept, to come back (classic)
      keep = fn wins -> save_windows(ctx, wins) end
      # PHOTON_KMS=0: the displays through their framebuffer devices, as before 1.69
      kms = ctx.env["PHOTON_KMS"] not in ["0", "no", "off"]
      opts = [output: out, displays: :auto, socket: Path.join(dir, "wayland-0"), input: :evdev, spawn: open, name: Photon, console: true, session: self(), wm: wm, scales: Lepton.Photon.Scales.path(), screenshot: save, save_session: keep, kms: kms, pictures: Path.join(Lepton.Ctx.home(ctx), "Pictures"), user: ctx.user]

      case Photon.start(opts) do
        {:ok, pid} ->
          own(Path.join(dir, "wayland-0"), ctx)
          ref = Process.monitor(pid)
          # after a restart, the app windows open then (else a terminal)
          if restore_windows(ctx, wm, pid, open) == 0, do: open.([])
          name = if wm == "classic", do: "The classic desktop", else: "Photon"
          IO.puts(ctx, "#{name} is running on the display (#{out.width}x#{out.height}). Ctrl+Alt+Backspace quits.")
          wait(ref, pid, ctx)

        {:error, reason} ->
          IO.err(ctx, "photon: #{reason}")
          1
      end
    else
      pid when is_pid(pid) ->
        IO.err(ctx, "photon: already running (open a terminal with: photon term)")
        1

      {:error, reason} ->
        IO.err(ctx, "photon: #{reason}")
        1
    end
  end

  # Open a terminal, or an app (in a terminal the first time, to show it
  # installing), or join a Wi-Fi network (in a terminal, for the passphrase).
  # firefox --tor: its own Firefox, through Tor (Lepton.Tor.Firefox).
  defp firefox_tor(urls, ctx) do
    case {Lepton.Tor.Firefox.problem(), session_env(ctx)} do
      {nil, {:ok, env}} ->
        {:ok, pid} = Lepton.Tor.Firefox.launch(urls, %{ctx | env: env})
        IO.puts(ctx, "Firefox through Tor is starting (process #{pid}): its own window, private, every connection through Tor.")
        0

      {nil, {:error, why}} ->
        IO.err(ctx, "firefox: #{why}")
        1

      {why, _} ->
        IO.err(ctx, "firefox --tor: #{why}")
        1
    end
  end

  defp open(opts, env, ctx) do
    app = opts[:app]

    cond do
      opts[:tor_firefox] && Lepton.Tor.Firefox.problem() == nil ->
        Lepton.Tor.Firefox.launch([], %{ctx | env: env})

      # (not ready: a terminal says why, and how)
      opts[:tor_firefox] ->
        Term.start(env: env, user: ctx.user, cwd: env["HOME"], command: "firefox --tor || read -p 'Press Enter to close this window. ' answer", title: "Firefox (Tor)")

      ssid = opts[:wifi] ->
        Term.start(env: env, user: ctx.user, cwd: env["HOME"], command: wifi_command(ssid, opts[:open], Users.root?(ctx)), title: "Wi-Fi: #{ssid}")

      args = opts[:vpn] ->
        Term.start(env: env, user: ctx.user, cwd: env["HOME"], command: vpn_command(args, Users.root?(ctx)), title: opts[:title] || "VPN")

      opts[:camera] ->
        Lepton.Camera.Window.start(env: env, user: ctx.user)

      opts[:vault] ->
        Lepton.Vault.App.start(env: env, user: ctx.user)

      # (MuPDF to be installed first: in a terminal, as an app is)
      opts[:reader] && Lepton.Reader.installed?() ->
        Lepton.Reader.Window.start(env: env, user: ctx.user)

      opts[:reader] ->
        install = if Users.root?(ctx), do: "app install mupdf", else: "sudo app install mupdf"
        Term.start(env: env, user: ctx.user, cwd: env["HOME"], command: "#{install} && reader || read -p 'Press Enter to close this window. ' answer", title: "Installing the Reader")

      # (as the Reader: ImageMagick first)
      opts[:photo] && Lepton.Photo.installed?() ->
        Lepton.Photo.Window.start(env: env, user: ctx.user)

      opts[:photo] ->
        install = if Users.root?(ctx), do: "app install imagemagick", else: "sudo app install imagemagick"
        Term.start(env: env, user: ctx.user, cwd: env["HOME"], command: "#{install} && photo || read -p 'Press Enter to close this window. ' answer", title: "Installing Photo")

      opts[:monero] && Lepton.Monero.installed?() ->
        Lepton.Monero.Window.start(env: env, user: ctx.user)

      opts[:monero] ->
        install = if Users.root?(ctx), do: "app install monero", else: "sudo app install monero"
        Term.start(env: env, user: ctx.user, cwd: env["HOME"], command: "#{install} && monero || read -p 'Press Enter to close this window. ' answer", title: "Installing Monero")

      # (the page in Firefox; what's missing, or went wrong, in a terminal)
      opts[:wikipedia] ->
        books = Lepton.Wikipedia.installed?() && Apps.installed?("firefox") && Lepton.Wikipedia.books(env["HOME"] || "/").ready

        with [_ | _] <- books,
             {:ok, url, _} <- Lepton.Wikipedia.serve(Enum.map(books, & &1.path), ctx.user),
             {:ok, quiet} <- StringIO.open(""),
             0 <- Lepton.Commands.invoke(elem(Lepton.Commands.lookup("firefox"), 1), [url], %{ctx | env: env, stdout: quiet, stderr: quiet}) do
          :ok
        else
          _ -> Term.start(env: env, user: ctx.user, cwd: env["HOME"], command: "wikipedia && sleep 2 || read -p 'Press Enter to close this window. ' answer", title: "Wikipedia")
        end

      args = opts[:bluetooth] ->
        Term.start(env: env, user: ctx.user, cwd: env["HOME"], command: bluetooth_command(args, Users.root?(ctx)), title: opts[:title] || "Bluetooth")

      app && Apps.installed?(app) ->
        Apps.maintain(app)
        clear_hung(app, ctx, env)
        Apps.launch(app, [], %{ctx | env: env})

      app ->
        install = if Users.root?(ctx), do: "app install #{app}", else: "sudo app install #{app}"
        # (Firefox's command opens its window; a package's, GIMP's, in the
        # terminal: app open, and the terminal closes)
        open = if Apps.get_builtin(app), do: app, else: "app open #{app}"
        command = "#{install} && #{open} || read -p 'Press Enter to close this window. ' answer"
        Term.start(env: env, user: ctx.user, cwd: env["HOME"], command: command, title: "Installing #{opts[:title] || app}")

      true ->
        Term.start(env: env, user: ctx.user, cwd: opts[:cwd] || env["HOME"], command: opts[:command], title: opts[:title], app_id: opts[:app_id])
    end
  end

  # (app open's: what a package without a window has)
  defp commands_hint(%{commands: [_ | _] = cmds}), do: ": its commands are #{Enum.join(cmds, ", ")}, typed at the prompt"
  defp commands_hint(_), do: ""

  @doc false
  # `wifi connect` for the applet's terminal: open networks need no
  # passphrase; the window closes itself once connected.
  def wifi_command(ssid, open?, root?) do
    admin_command(["wifi", "connect", ssid] ++ if(open?, do: [""], else: []), root?)
  end

  @doc false
  # The Wi-Fi applet's VPN commands: `vpn up NAME`, `vpn down`, `vpn add --up`.
  def vpn_command(args, root?), do: admin_command(["vpn" | args], root?)

  @doc false
  # The Bluetooth applet's commands: `bluetooth ...`, or installing it.
  def bluetooth_command(["install"], root?), do: admin_command(["app", "install", "bluetooth"], root?)
  def bluetooth_command(args, root?), do: admin_command(["bluetooth" | args], root?)

  # A command that changes the system, for a terminal of its own: with
  # sudo unless root, quoted for the shell; the window closes itself when
  # it worked, and waits for Enter when it didn't.
  defp admin_command(argv, root?) do
    quoted = Enum.map_join(argv, " ", &if(&1 =~ ~r/^[A-Za-z0-9_.:\/-]+$/, do: &1, else: "'" <> String.replace(&1, "'", "'\\''") <> "'"))
    "#{if root?, do: "", else: "sudo "}#{quoted} && sleep 2 || read -p 'Press Enter to close this window. ' answer"
  end

  # An app with programs still running but no window on the desktop is
  # hung, or was closed and didn't finish exiting (Firefox then refuses to
  # start: "already running"): stop what's left. One with a window is left
  # alone (Firefox opens another window in it).
  # An app's programs left without a window (the desktop went away under
  # them, or they hung), and for Firefox its session bus: stopped, so it
  # can start afresh. (Its bus would otherwise take the addresses `open`
  # passes on, to a Firefox nobody can see.)
  defp clear_hung(app, ctx, env) do
    user = Users.get(ctx.user)

    cond do
      user == nil or app_window?(app) ->
        0

      true ->
        stopped = if Apps.processes(app, user.uid) != [], do: Apps.clear_leftovers(app, user, env["HOME"] || "/root"), else: 0
        if Apps.get(app)[:bus], do: Apps.stop_session_bus(user, env)
        stopped
    end
  end

  defp app_window?(app), do: with(pid when is_pid(pid) <- Process.whereis(Photon), do: Enum.any?(Photon.info(pid).windows, &(&1.app_id == app)), else: (_ -> false))
  defp firefox_window?, do: app_window?("firefox")

  defp await_starting_firefox do
    now = System.monotonic_time(:millisecond)
    starting? = Enum.any?(Lepton.Proc.list(), &(&1.cmd == "firefox" and now - &1.started < 30_000))
    if starting? and not firefox_window?(), do: Enum.find(1..80, fn _ -> firefox_window?() || (Process.sleep(250) && false) end)
  end

  defp wait(ref, pid, ctx) do
    receive do
      {:DOWN, ^ref, _, _, _} ->
        IO.puts(ctx, "Photon stopped.")
        0

      {:signal, sig} when sig in [:int, :term] ->
        GenServer.stop(pid)
        wait(ref, pid, ctx)

      _ ->
        wait(ref, pid, ctx)
    end
  end

  # The environment Wayland clients need: from this shell (inside Photon) or the running Photon.
  defp session_env(ctx) do
    cond do
      ctx.env["WAYLAND_DISPLAY"] && ctx.env["XDG_RUNTIME_DIR"] ->
        {:ok, ctx.env}

      pid = Process.whereis(Photon) ->
        socket = Photon.info(pid).socket
        {:ok, Map.merge(ctx.env, %{"XDG_RUNTIME_DIR" => Path.dirname(socket), "WAYLAND_DISPLAY" => Path.basename(socket)})}

      true ->
        {:error, "Photon is not running (start it with: photon)"}
    end
  end

  # $XDG_RUNTIME_DIR: /run/user/UID, private to the user.
  defp runtime_dir(ctx) do
    uid = case Users.get(ctx.user) do
      %Users{uid: uid} -> uid
      nil -> 0
    end

    dir = if Lepton.Sys.native?(), do: "/run/user/#{uid}", else: Path.join(System.tmp_dir!(), "lepton-run-#{uid}")
    File.mkdir_p!(dir)
    File.chmod(dir, 0o700)
    # The user's own: programs running as them (Firefox) connect here.
    own(dir, ctx)
    dir
  end

  # -- app windows after a restart -------------------------------------------------------------

  @doc false
  def windows_file(ctx), do: Path.join(Lepton.Ctx.home(ctx), ".config/lepton/desktop-windows.json")

  # At power-off (Lepton.Photon.save_session/0): the desktop's app windows.
  @doc false
  def save_windows(ctx, wins) do
    path = windows_file(ctx)
    Users.own_new(ctx, Path.dirname(path), fn -> File.mkdir_p!(Path.dirname(path)) end)
    File.write!(path, JSON.encode!(Enum.map(wins, &Map.update!(&1, :tile, fn t -> t && to_string(t) end))))
    Users.own(ctx, path)
  rescue
    _ -> :ok
  end

  @doc """
  The classic desktop after a restart: the apps whose windows were open
  at power-off open again, each window on the display it was on (the
  primary if that one's gone), where it was, its size, maximized,
  fullscreen or minimized as it was. An app that brings its windows back
  itself (Firefox) is started once; the others once per window. Returns
  how many windows are expected. The saved list is used once.
  """
  def restore_windows(ctx, wm, photon, open) do
    path = windows_file(ctx)

    with "classic" <- wm,
         {:ok, text} <- File.read(path),
         _ <- File.rm(path),
         {:ok, list} when is_list(list) <- JSON.decode(text) do
      wins = for m <- list, is_map(m), opts = Lepton.Photon.WM.Classic.relaunch(m["app_id"]), p = placement(m), do: {opts, p}
      Photon.expect(photon, Enum.map(wins, &elem(&1, 1)))

      wins
      |> Enum.uniq_by(fn {o, _} -> if o[:app] || o[:vault] || o[:camera] || o[:monero] || o[:tor_firefox], do: o[:app_id], else: make_ref() end)
      |> Enum.each(fn {o, _} -> open.(o) end)

      length(wins)
    else
      _ -> 0
    end
  end

  @doc false
  def placement(m) do
    int = fn k -> if is_integer(m[k]), do: m[k], else: 0 end

    %{
      app_id: m["app_id"],
      display: m["display"],
      x: int.("x"),
      y: int.("y"),
      width: max(int.("width"), 100),
      height: max(int.("height"), 60),
      maximized: m["maximized"] == true,
      tile: Enum.find([:left, :right, :top, :bottom], &(to_string(&1) == m["tile"])),
      fullscreen: m["fullscreen"] == true,
      minimized: m["minimized"] == true,
      stack: if(is_integer(m["stack"]), do: m["stack"]),
      focused: m["focused"] == true
    }
  end

  defp own(path, ctx) do
    case Users.get(ctx.user) do
      %Users{uid: uid, gid: gid} when uid != 0 ->
        File.chown(path, uid)
        File.chgrp(path, gid)

      _ ->
        :ok
    end
  end

  # -- screenshot ------------------------------------------------------------------------------

  @shot_usage "usage: screenshot [-w | -s | -g X,Y,WxH | -D N] [-d SECONDS] [FILE.png]"

  defp screenshot(args, ctx) do
    with {:ok, opts} <- shot_args(args, %{target: :screen, delay: 0, file: nil}),
         pid when is_pid(pid) <- Process.whereis(Photon) || {:error, "the desktop isn't running (start it with photon)", 1},
         {:ok, target} <- shot_target(opts.target),
         :ok <- if(opts.delay > 0, do: Process.sleep(round(opts.delay * 1000)), else: :ok),
         {:ok, png, {_, _, w, h}} <- Photon.capture(Photon, target) |> shot_error(),
         {:ok, where} <- save_shot(ctx, png, opts.file) |> shot_error() do
      IO.puts(ctx, "Saved #{where} (#{w}x#{h})")
      0
    else
      {:error, msg, code} ->
        IO.err(ctx, if(code == 2, do: msg, else: "screenshot: " <> msg))
        code

      :cancel ->
        IO.err(ctx, "screenshot: canceled")
        1
    end
  end

  defp shot_error({:error, msg}), do: {:error, msg, 1}
  defp shot_error(other), do: other

  defp shot_args([], opts), do: {:ok, opts}
  defp shot_args([w | rest], opts) when w in ["-w", "--window"], do: shot_args(rest, %{opts | target: :window})
  defp shot_args([s | rest], opts) when s in ["-s", "--select"], do: shot_args(rest, %{opts | target: :select})

  defp shot_args([g, geom | rest], opts) when g in ["-g", "--geometry"] do
    case Regex.run(~r/^(\d+),(\d+),(\d+)x(\d+)$/, geom) do
      [_ | nums] -> shot_args(rest, %{opts | target: List.to_tuple([:rect | Enum.map(nums, &String.to_integer/1)])})
      nil -> {:error, "screenshot: -g wants X,Y,WxH (such as 0,0,640x480)", 2}
    end
  end

  defp shot_args([d, n | rest], opts) when d in ["-D", "--display"] do
    case Integer.parse(n) do
      {i, ""} when i >= 1 -> shot_args(rest, %{opts | target: {:display, i - 1}})
      _ -> {:error, "screenshot: -D wants a display number (1 is the primary; see photon display)", 2}
    end
  end

  defp shot_args([d, n | rest], opts) when d in ["-d", "--delay"] do
    case Float.parse(n) do
      {secs, ""} when secs >= 0 and secs <= 3600 -> shot_args(rest, %{opts | delay: secs})
      _ -> {:error, "screenshot: -d wants seconds", 2}
    end
  end

  defp shot_args(["-" <> _ = flag | _], _opts) when flag != "-", do: {:error, "screenshot: unknown option #{flag}\n" <> @shot_usage, 2}
  defp shot_args([file], %{file: nil} = opts), do: shot_args([], %{opts | file: file})
  defp shot_args(_, _opts), do: {:error, @shot_usage, 2}

  # -s: the region is picked on the desktop first, then -d waits.
  defp shot_target(:select) do
    case Photon.select(Photon) do
      {:ok, rect} -> {:ok, Tuple.insert_at(rect, 0, :rect)}
      :cancel -> :cancel
      {:error, msg} -> {:error, msg, 1}
    end
  end

  defp shot_target(target), do: {:ok, target}

  # Save a PNG as the user: FILE, or a new Screenshot-DATE-TIME.png in
  # ~/Pictures. Returns {:ok, the path as shown} or {:error, message}.
  defp save_shot(ctx, png, file) do
    home = Lepton.Ctx.home(ctx)

    path =
      if file,
        do: Lepton.Ctx.path(ctx, if(Path.extname(file) == "", do: file <> ".png", else: file)),
        else: Lepton.Photon.Shot.new_path(Path.join(home, "Pictures"))

    shown = if String.starts_with?(path, home <> "/"), do: "~" <> String.trim_leading(path, home), else: path

    cond do
      Users.check_write(ctx, path) != :ok ->
        {:error, "#{shown}: permission denied"}

      true ->
        result = Users.own_new(ctx, path, fn -> with :ok <- File.mkdir_p(Path.dirname(path)), do: File.write(path, png) end)
        Users.own(ctx, path)

        case result do
          :ok -> {:ok, shown}
          {:error, reason} -> {:error, "#{shown}: #{:file.format_error(reason)}"}
        end
    end
  end

  # -- keyboard ------------------------------------------------------------------------------

  defp keyboard([], ctx) do
    kb = Lepton.Keyboard.state()

    for id <- kb.sources do
      mark = if id == kb.current, do: "*", else: " "

      extra =
        cond do
          id != kb.current or Lepton.Keyboard.ime(id) == nil -> ""
          kb.native -> if(id == "ko", do: " (typing Hangul)", else: " (typing Japanese)")
          true -> " (typing English)"
        end

      IO.puts(ctx, "#{mark} #{String.pad_trailing(id, 4)}#{Lepton.Keyboard.name(id)}#{extra}")
    end

    if length(kb.sources) > 1, do: IO.puts(ctx, "Super+Space: the next one.")
    if "ko" in kb.sources, do: IO.puts(ctx, "Korean: the Hangul key, Right Alt or Shift+Space switch between Hangul and English.")
    if "ja" in kb.sources, do: IO.puts(ctx, "Japanese: type romaji, Space converts to kanji, Return enters; Right Alt or Shift+Space switch to English.")
    0
  end

  defp keyboard(["list"], ctx) do
    kb = Lepton.Keyboard.state()

    for {id, name} <- Lepton.Keyboard.known(),
        do: IO.puts(ctx, "#{if id in kb.sources, do: "+", else: " "} #{String.pad_trailing(id, 4)}#{Lepton.Width.pad(Lepton.Keyboard.native_name(id), 12)}#{name}")

    0
  end

  defp keyboard(["use", id], ctx), do: keyboard_result(Lepton.Keyboard.use(id), ctx)
  defp keyboard(["next"], ctx), do: keyboard_result(Lepton.Keyboard.next(), ctx)
  defp keyboard(["set" | ids], ctx) when ids != [], do: keyboard_result(Lepton.Keyboard.set_sources(japanese_first(ids, ctx)), ctx)

  defp keyboard(["add" | ids], ctx) when ids != [],
    do: keyboard_result(Lepton.Keyboard.set_sources(Lepton.Keyboard.state().sources ++ japanese_first(ids, ctx)), ctx)

  defp keyboard(["remove" | ids], ctx) when ids != [] do
    case Lepton.Keyboard.state().sources -- ids do
      [] -> keyboard_result({:error, "that would leave no input source"}, ctx)
      rest -> keyboard_result(Lepton.Keyboard.set_sources(rest), ctx)
    end
  end

  defp keyboard(["accents"], ctx) do
    {dead, one} = Lepton.Accents.table()
    key = fn "M-" <> k -> "Alt+" <> k end
    IO.puts(ctx, "Accents are #{if Lepton.Keyboard.accents?(), do: "on", else: "off (keyboard accents on)"}: Alt+key, then the letter (Shift: capitals).")

    for {k, name, examples} <- dead,
        do: IO.puts(ctx, "  #{String.pad_trailing(key.(k), 7)}#{String.pad_trailing(name |> to_string() |> String.replace("_", " "), 14)}#{examples}")

    IO.puts(ctx, "Space, or the same Alt key again: the accent alone. One key each:")
    one |> Enum.map(fn {k, c} -> "#{key.(k)} #{c}" end) |> Enum.chunk_every(8) |> Enum.each(&IO.puts(ctx, "  " <> Enum.join(&1, "  ")))
    0
  end

  defp keyboard(["accents", on], ctx) when on in ["on", "off"] do
    {:ok, _} = Lepton.Keyboard.set_accents(on == "on")
    IO.puts(ctx, if(on == "on", do: "Accents on: Alt+e e types é (keyboard accents: the list).", else: "Accents off: the Alt keys go to programs as they are."))
    0
  end

  defp keyboard(["caps"], ctx) do
    IO.puts(ctx, if(Lepton.Keyboard.caps() == :ctrl, do: "Caps Lock is another Ctrl (keyboard caps lock: Caps Lock again).", else: "Caps Lock is Caps Lock (keyboard caps ctrl: another Ctrl)."))
    0
  end

  defp keyboard(["caps", caps], ctx) when caps in ["ctrl", "lock"] do
    {:ok, _} = Lepton.Keyboard.set_caps(String.to_existing_atom(caps))
    IO.puts(ctx, if(caps == "ctrl", do: "Caps Lock is now another Ctrl, on the desktop and the console.", else: "Caps Lock is Caps Lock again."))
    0
  end

  defp keyboard(["swap-alt"], ctx) do
    IO.puts(ctx, if(Lepton.Keyboard.swap_alt?(), do: "Alt and Super are swapped: Super (Cmd on a Mac) is Alt (keyboard swap-alt off: as they were).", else: "Alt and Super are as they are (keyboard swap-alt on: swap them, so Cmd on a Mac is Alt)."))
    0
  end

  defp keyboard(["swap-alt", on], ctx) when on in ["on", "off"] do
    {:ok, _} = Lepton.Keyboard.set_swap_alt(on == "on")
    IO.puts(ctx, if(on == "on", do: "Alt and Super are now swapped: Super (Cmd on a Mac) is Alt, on the desktop and the console.", else: "Alt and Super are as they were."))
    0
  end

  defp keyboard(_, ctx) do
    IO.err(ctx, "usage: keyboard [list] | use ID | next | add ID... | remove ID... | set ID... | accents [on | off] | caps [ctrl | lock] | swap-alt [on | off]")
    2
  end

  # Adding Japanese: its dictionary first (once), so Space converts to
  # kanji from the start. Without it (offline) Japanese types kana.
  defp japanese_first(ids, ctx) do
    if "ja" in ids and not Lepton.Japanese.Dict.installed?() do
      IO.puts(ctx, "Downloading the Japanese dictionary (SKK-JISYO.L, about 10 MB)...")

      case Lepton.Japanese.Dict.install() do
        :ok -> IO.puts(ctx, "Done: Space converts to kanji.")
        {:error, why} -> IO.err(ctx, "keyboard: couldn't download the dictionary (#{inspect(why)}): Japanese types kana only for now (keyboard add ja again later).")
      end
    end

    ids
  end

  defp keyboard_result({:ok, _}, ctx), do: keyboard([], ctx)

  defp keyboard_result({:error, msg}, ctx) do
    IO.err(ctx, "keyboard: " <> msg)
    1
  end

  # -- notifications ----------------------------------------------------------------------------------

  @notify_switches [urgency: :string, expire_time: :integer, app_name: :string, replace_id: :integer, print_id: :boolean, wait: :boolean, icon: :string, category: :string]
  @notify_aliases [u: :urgency, t: :expire_time, a: :app_name, r: :replace_id, p: :print_id, w: :wait, i: :icon, c: :category]

  defp notify_send(args, ctx) do
    {opts, rest, bad} = OptionParser.parse(args, strict: @notify_switches, aliases: @notify_aliases)
    urgency = opts[:urgency] && Map.get(%{"low" => :low, "normal" => :normal, "critical" => :critical}, opts[:urgency], :bad)

    cond do
      bad != [] or rest == [] or length(rest) > 2 ->
        IO.err(ctx, "usage: notify-send [-u low|normal|critical] [-t MS] [-a APP] [-r ID] [-p] [-w] TITLE [TEXT]")
        2

      urgency == :bad ->
        IO.err(ctx, "notify-send: the urgency is low, normal or critical")
        2

      Process.whereis(Lepton.Photon) == nil ->
        IO.err(ctx, "notify-send: no desktop is running (photon or classic starts one)")
        1

      true ->
        [title | text] = rest

        id =
          Lepton.Photon.notify(Lepton.Photon, title,
            body: List.first(text) || "",
            app: opts[:app_name] || "",
            urgency: urgency || :normal,
            timeout: opts[:expire_time] || -1,
            replaces: opts[:replace_id],
            notify: if(opts[:wait], do: self())
          )

        if opts[:print_id], do: IO.puts(ctx, Integer.to_string(id))

        if opts[:wait] do
          # (until it's clicked away or expires; C-c stops waiting)
          receive do
            {:notice_closed, ^id, reason} -> IO.puts(ctx, %{1 => "expired", 2 => "dismissed", 3 => "closed"}[reason] || "closed")
          end
        end

        0
    end
  end

  defp notifications(args, ctx) do
    {opts, rest, _} = OptionParser.parse(args, strict: [number: :integer], aliases: [n: :number])

    cond do
      Process.whereis(Lepton.Photon) == nil ->
        IO.err(ctx, "notifications: no desktop is running")
        1

      rest == ["clear"] ->
        Lepton.Photon.clear_notifications(Lepton.Photon)
        0

      rest != [] ->
        IO.err(ctx, "usage: notifications [-n N] | clear")
        2

      true ->
        case Lepton.Photon.notifications(Lepton.Photon) |> Enum.take(opts[:number] || 100) |> Enum.reverse() do
          [] -> IO.puts(ctx, "No notifications yet.")
          list -> Enum.each(list, &IO.puts(ctx, Lepton.Photon.Notices.history_line(&1)))
        end

        0
    end
  end

  # Docker, just installed: its service on (now and at boot), and what to do next.
  defp docker_installed(ctx) do
    IO.puts(ctx, "Starting the docker service...")

    case Lepton.Docker.installed() do
      {:ok, how} ->
        IO.puts(ctx, """
        Docker #{Lepton.Docker.version()} is #{if how == :running, do: "running", else: "starting (svc logs docker: what it says)"}, and starts at boot.

          docker run --rm hello-world      try it
          docker compose up -d             a Compose project, in its folder
          dockerd                          how it is, and where images are kept
          sudo svc stop docker             stop it (sudo svc disable docker: not at boot)

        Root and the sudo group can use docker.\
        """)

      {:error, e} ->
        IO.err(ctx, "app: the docker service didn't start: #{e} (svc logs docker)")
    end
  end
end
