defmodule Lepton.Player.CLI do
  @moduledoc """
  `play` in a terminal: a status line under the playlist while it plays
  (keys as in the window: Space pauses, Left/Right seek 5 seconds,
  Up/Down a minute, `n`/`p` the next or previous file, `a` adds files to
  the end of the playlist, chosen in a folder view while it plays on,
  `e` shows the playlist (Enter plays one, `d` removes one, `s` saves
  it, `o` opens a saved one: `Lepton.Player.Playlist`),
  `r` repeat (off, the list, this file), `9`/`0` the volume, `m` mutes,
  `q` stops), and with no files, a list of the media in a folder to
  choose from, one or several (the desktop's Media Player opens this).
  """

  alias Lepton.{FFmpeg, Player, Sound, TTY}
  alias Lepton.Player.{Playlist, Subtitles}

  @media ~w(.mp4 .m4v .mkv .webm .mov .avi .mpg .mpeg .ts .wmv .flv .ogv .3gp .mp3 .m4a .aac .flac .ogg .oga .opus .wav .wma .aiff .aif .mka .m3u .m3u8 .pls)

  @doc "Is `path` a file `play` plays (by its extension)?"
  def media?(path), do: String.downcase(Path.extname(path)) in @media

  @doc """
  Play `items` (paths or addresses) one after another. Options: `:video`
  (open windows for videos, on the desktop), `:start` (seconds into the
  first), `:icy` (radio streams), `:titles` (a title for each item),
  `:repeat` (`:off`; `:all`, the list again and again; `:one`, each file),
  `:playlist` (the name of the saved playlist they come from).
  Returns the exit status.
  """
  def run(ctx, items, opts \\ []) do
    tty = interactive(ctx)
    if tty, do: TTY.set_mode(tty, :raw)

    try do
      play_list(ctx, tty, items, 0, Keyword.put_new(opts, :repeat, :off), 0)
    after
      if tty do
        TTY.write(tty, "\r\e[2K\e[?25h")
        TTY.set_mode(tty, :cooked)
      end
    end
  end

  defp interactive(ctx), do: if(ctx.tty && is_pid(ctx.tty) && Process.alive?(ctx.tty), do: ctx.tty)

  defp play_list(_ctx, _tty, items, i, _opts, status) when i >= length(items) or i < 0, do: status

  # (the repeat mode goes from one file to the next: `r` changes it as
  # they play; :fails counts files in a row that couldn't play, so a list
  # of them repeated doesn't go round for ever)
  defp play_list(ctx, tty, items, i, opts, status) do
    url = Enum.at(items, i)
    title = Enum.at(opts[:titles] || [], i)
    start = if i == 0 and opts[:started] != true, do: opts[:start], else: nil
    opts = Keyword.put(opts, :started, true)

    case open(ctx, url, title, start, opts) do
      {:ok, pid} ->
        # The playlist as it plays: `a` adds to it, `e` shows it (to remove
        # files, play another, save it or open a saved one; `:name`, the
        # saved one's); radio streams have none to change.
        pl = %{i: i, items: items, titles: opts[:titles] || [], url: url, opts: opts, radio: opts[:icy] == true, name: opts[:playlist]}
        {result, pl} = watch(ctx, tty, pid, pl)
        {items, i} = {pl.items, pl.i}
        n = length(items)
        repeat = if Process.alive?(pid), do: (Player.status(pid)[:repeat] || opts[:repeat]), else: opts[:repeat]
        Player.stop(pid)
        opts = Keyword.merge(opts, repeat: repeat, fails: 0, titles: pl.titles, playlist: pl.name)

        case result do
          :next -> play_list(ctx, tty, items, after_(i, n, repeat), opts, status)
          :previous -> play_list(ctx, tty, items, before(i, n, repeat), opts, status)
          :ended -> play_list(ctx, tty, items, after_(i, n, repeat), opts, status)
          {:jump, j} -> play_list(ctx, tty, items, j, opts, status)
          # (a saved playlist opened: it, from its first file)
          {:replace, new} -> play_list(ctx, tty, new, 0, Keyword.put(opts, :titles, []), status)
          # (the one playing removed: the next took its place)
          :removed -> play_list(ctx, tty, items, if(i >= n and repeat == :all, do: 0, else: i), opts, status)
          {:error, why} -> say(ctx, tty, "play: #{url}: #{why}"); failed(ctx, tty, items, i, opts)
          :quit -> status
        end

      {:error, why} ->
        say(ctx, tty, "play: #{why}")
        failed(ctx, tty, items, i, opts)
    end
  end

  defp failed(ctx, tty, items, i, opts) do
    fails = (opts[:fails] || 0) + 1
    n = length(items)
    next = if fails >= n, do: n, else: after_(i, n, opts[:repeat])
    play_list(ctx, tty, items, next, Keyword.put(opts, :fails, fails), 1)
  end

  @doc false
  # The file after `i` of `n` (repeating the list: the first after the last; n: none).
  def after_(i, n, :all) when i + 1 >= n, do: 0
  def after_(i, _n, _repeat), do: i + 1

  @doc false
  # The one before (repeating the list: the last before the first).
  def before(0, n, :all), do: n - 1
  def before(i, _n, _repeat), do: max(i - 1, 0)

  defp say(ctx, tty, text) do
    if tty, do: TTY.write(tty, "\r\e[2K"), else: :ok
    Lepton.IO.err(ctx, text)
  end

  @doc false
  # Start a player for `url`: what it holds (ffprobe), a window if it has
  # pictures and there's a desktop.
  def open(ctx, url, title, start, opts) do
    url = if url =~ ~r{^[a-z][a-z0-9+.-]*://}i, do: url, else: Lepton.Ctx.path(ctx, url)

    cond do
      why = FFmpeg.missing() ->
        {:error, why}

      not (url =~ ~r{^[a-z][a-z0-9+.-]*://}i) and not File.regular?(url) ->
        {:error, "#{url}: no such file"}

      true ->
        live? = opts[:icy] || false

        info =
          cond do
            live? -> %{duration: nil, title: nil, artist: nil, album: nil, audio: true, video: nil}
            true -> case FFmpeg.probe(url, ctx.user) do
                {:ok, i} -> i
                {:error, _} -> nil
              end
          end

        if info == nil do
          {:error, "can't play #{Path.basename(url)} (FFmpeg can't read it)"}
        else
          env = ctx.env
          window = opts[:video] != false and info.video != nil and (env["WAYLAND_DISPLAY"] || "") != ""
          live = live? or (info.duration == nil and url =~ ~r{^[a-z]+://}i)
          # (the repeat mode goes on with each file: `r` changes it while one
          # plays, and the next player starts in the same mode)
          # (a video's subtitles: those named for it, else those beside it)
          subs = if info.video, do: Map.get(opts[:subtitles] || %{}, url) || Subtitles.find(url)
          Player.start(url, info: info, title: title, live: live, icy: opts[:icy] || false, start: start, window: window, env: env, user: ctx.user, repeat: opts[:repeat] || :off, subtitles: subs)
        end
    end
  end

  # Until it ends, or a key says otherwise: `{result, pl}`. `pl` is the
  # playlist (`:items`, their `:titles`), the one playing (`:i`, `:url`),
  # and the options; `a` adds to it, `e` changes it, as it plays.
  defp watch(ctx, tty, pid, pl) do
    ref = Process.monitor(pid)
    status = Player.status(pid)
    loop(ctx, tty, pid, ref, status, pl)
  end

  defp loop(ctx, tty, pid, ref, status, pl) do
    status = drain(pid, status)
    if tty, do: TTY.write(tty, ["\r\e[2K", line(status, pl.i, length(pl.items), elem(TTY.size(tty), 1))])

    cond do
      # A video ended with its window open: it waits there (Space, or its
      # play button, plays it again) until the window is closed, or q;
      # repeating the list, on to the next.
      status.state == :ended and status.window and status[:repeat] != :all ->
        wait_or_key(ctx, tty, pid, ref, status, pl)

      status.state == :ended ->
        {:ended, pl}

      status.state == :error ->
        {{:error, status.error}, pl}

      true ->
        event =
          if tty do
            case TTY.read_key(tty, 250) do
              :timeout -> nil
              key -> key
            end
          else
            receive do
              {:player, ^pid, s} -> send(self(), {:player, pid, s}); nil
              {:DOWN, ^ref, _, _, _} -> :gone
            end
          end

        after_key(ctx, tty, pid, ref, status, pl, key(pid, event))
    end
  end

  defp after_key(ctx, tty, pid, ref, status, pl, result) do
    editable = tty != nil and not pl.radio

    case result do
      :continue -> loop(ctx, tty, pid, ref, status, pl)
      :add when editable -> loop(ctx, tty, pid, ref, status, add(ctx, tty, pl))
      :subtitles when tty != nil -> subtitles(ctx, tty, pid, pl); loop(ctx, tty, pid, ref, status, pl)
      :edit when editable ->
        case playlist(ctx, tty, pl) do
          {:back, pl} -> loop(ctx, tty, pid, ref, status, pl)
          {result, pl} -> {result, pl}
        end

      r when r in [:add, :edit, :subtitles] -> loop(ctx, tty, pid, ref, status, pl)
      result -> {result, pl}
    end
  end

  # `a`: files chosen in the folder view go at the end of the playlist,
  # while it plays on.
  defp add(ctx, tty, pl) do
    shared = pl.opts[:screen] == :shared
    {pl, paths} = pick(ctx, pl, shared)
    if shared, do: header(tty, pl.opts[:dir])

    if paths != [] do
      names = paths |> Enum.map(&Path.basename/1) |> Enum.join(", ")
      TTY.write(tty, ["\r\e[2K", Lepton.Width.cut("Added to the playlist: #{names}", elem(TTY.size(tty), 1) - 1, "…"), "\r\n"])
    end

    pl
  end

  # The folder view, at the folder of the file playing: `{pl, paths
  # added}` (a playlist chosen: what it lists).
  defp pick(ctx, pl, shared) do
    dir =
      if pl.url =~ ~r{^[a-z][a-z0-9+.-]*://}i,
        do: ctx.cwd,
        else: Path.dirname(Lepton.Ctx.path(ctx, pl.url))

    result =
      Lepton.FileBrowser.run(ctx, dir,
        title: "Media Player: add to the playlist",
        entries: &entries/1,
        only: &media?/1,
        multi: true,
        pick: true,
        verb: "adds",
        screen: if(shared, do: :shared),
        jumps: jumps(ctx),
        foot: "Enter: add it   Space: mark several   /: find   p: playlists   Backspace: up   q: back"
      )

    case result do
      {:ok, paths} ->
        paths = Playlist.expand(paths)
        {%{pl | items: pl.items ++ paths}, paths}

      _ ->
        {pl, []}
    end
  end

  # `t`: subtitles for the video playing, chosen in the folder view (its
  # folder), shown in its window from where it is.
  defp subtitles(ctx, tty, pid, pl) do
    status = Player.status(pid)

    cond do
      !status.window ->
        TTY.write(tty, ["\r\e[2K", "Subtitles are for a video, in its window", "\r\n"])

      true ->
        shared = pl.opts[:screen] == :shared
        dir = if pl.url =~ ~r{^[a-z][a-z0-9+.-]*://}i, do: ctx.cwd, else: Path.dirname(Lepton.Ctx.path(ctx, pl.url))

        result =
          Lepton.FileBrowser.run(ctx, dir,
            title: "Media Player: subtitles for #{item_name(pl, pl.i)}",
            entries: &subtitle_entries/1,
            only: &Subtitles.file?/1,
            pick: true,
            screen: if(shared, do: :shared),
            foot: "Enter: show them   /: find   Backspace: up   q: back"
          )

        if shared, do: header(tty, pl.opts[:dir])

        case result do
          {:ok, [path | _]} ->
            Player.subtitles(pid, path)
            TTY.write(tty, ["\r\e[2K", Lepton.Width.cut("Subtitles: #{Path.basename(path)} (v in the window hides them)", elem(TTY.size(tty), 1) - 1, "…"), "\r\n"])

          _ ->
            :ok
        end
    end
  end

  defp subtitle_entries(dir) do
    case File.ls(dir) do
      {:ok, names} ->
        names = Enum.reject(names, &String.starts_with?(&1, "."))
        dirs = names |> Enum.filter(&File.dir?(Path.join(dir, &1))) |> Enum.sort_by(&String.downcase/1) |> Enum.map(&{:dir, &1})
        files = names |> Enum.filter(&(Subtitles.file?(&1) and File.regular?(Path.join(dir, &1)))) |> Enum.sort_by(&String.downcase/1) |> Enum.map(&{:file, &1})
        dirs ++ files

      _ ->
        []
    end
  end

  # `p` in the folder view: your saved playlists.
  defp jumps(ctx), do: %{"p" => {Playlist.dir(ctx), "No playlists yet: while one plays, e, then s, saves it"}}

  # `o` in the playlist view: a saved playlist (`{:ok, path}`), chosen in `~/Playlists`.
  defp open_saved(ctx) do
    dir = Playlist.dir(ctx)

    if Playlist.saved(ctx) == [] do
      {:error, "No playlists yet: s saves this one"}
    else
      Lepton.FileBrowser.run(ctx, dir,
        title: "Media Player: open a playlist",
        entries: fn d -> for {:file, f} = e <- entries(d), Playlist.file?(Path.join(d, f)), do: e end,
        only: &Playlist.file?/1,
        pick: true,
        screen: :shared,
        foot: "Enter: play it (in place of this playlist)   Backspace: up   q: back"
      )
    end
  end

  # A line typed at the bottom of the screen (`{:ok, text}`, or `:cancel`: Esc).
  defp ask(tty, prompt, text) do
    {rows, cols} = TTY.size(tty)
    TTY.write(tty, ["\e[#{rows};1H\e[2K", Lepton.Width.cut(prompt <> text, cols - 1, ""), "\e[?25h"])

    case TTY.read_key(tty) do
      "RET" -> TTY.write(tty, "\e[?25l"); {:ok, text}
      k when k in ["ESC", "C-c", "C-g"] -> TTY.write(tty, "\e[?25l"); :cancel
      k when k in ["DEL", "C-h"] -> ask(tty, prompt, String.slice(text, 0..-2//1))
      "C-u" -> ask(tty, prompt, "")
      k ->
        case Lepton.Keys.text(k) do
          t when is_binary(t) and t != "\t" -> ask(tty, prompt, text <> t)
          _ -> ask(tty, prompt, text)
        end
    end
  end

  defp header(tty, dir) do
    TTY.write(tty, ["\e[H\e[2J", "\e[1m Media Player\e[0m  #{dir}\r\n\r\n", "\e[2mSpace: pause   Left/Right: 5 s   Up/Down: 1 min   n/p: next/previous   a: add files   e: the playlist   r: repeat   9/0: volume   q: back\e[0m\r\n\r\n", "\e[?25l"])
  end

  # `e`: the playlist, the file playing marked, while it plays on. Enter
  # plays the one selected (`{{:jump, i}, pl}`), d or Delete removes it
  # (the one playing: `{:removed, pl}`, the next plays), a adds files, s
  # saves it in ~/Playlists, o opens a saved one in its place
  # (`{{:replace, items}, pl}`); q, Esc or e goes back (`{:back, pl}`).
  defp playlist(ctx, tty, pl) do
    shared = pl.opts[:screen] == :shared
    if !shared, do: TTY.write(tty, "\e[?1049h")
    TTY.write(tty, "\e[?25l" <> Lepton.ListMouse.on())

    try do
      playlist_view(ctx, tty, pl, %{sel: pl.i, top: 0, last: nil, message: nil})
    after
      if shared,
        do: header(tty, pl.opts[:dir]),
        else: TTY.write(tty, Lepton.ListMouse.off() <> "\e[0m\e[?25h\e[?1049l")
    end
  end

  defp playlist_view(ctx, tty, pl, v) do
    alias Lepton.ListMouse
    {rows, cols} = TTY.size(tty)
    n = length(pl.items)
    height = max(rows - 4, 1)
    sel = v.sel |> min(n - 1) |> max(0)
    v = %{v | sel: sel, top: ListMouse.top(sel, v.top, height)}

    body =
      for {_, k} <- pl.items |> Enum.with_index() |> Enum.slice(v.top, height) do
        label = Lepton.Width.cut("#{if k == pl.i, do: "▶", else: " "} #{k + 1}. #{item_name(pl, k)}", cols - 3, "…")
        if k == sel, do: "\e[7m #{Lepton.Width.pad(label, cols - 2)}\e[0m", else: " #{label}"
      end

    name = if pl.name, do: " \"#{pl.name}\"", else: ""
    head = "\e[1m Media Player: the playlist#{name}\e[0m  #{n} #{if n == 1, do: "file", else: "files"}"
    foot = v.message || "Enter: play it   d: remove it   a: add files   s: save   o: open a saved one   q: back"
    v = %{v | message: nil}
    screen = [head, "" | body] ++ List.duplicate("", max(height - length(body), 0)) ++ ["\e[2m" <> String.slice(foot, 0, cols) <> "\e[0m"]
    TTY.write(tty, ["\e[H\e[2J", Enum.join(screen, "\r\n")])
    view = %{first: 2, height: height, top: v.top, n: n}
    again = fn pl, v -> playlist_view(ctx, tty, pl, v) end

    case TTY.read_key(tty) do
      k when k in ["q", "ESC", "e", "C-c"] -> {:back, pl}
      k when k in ["<down>", "j", "C-n"] -> again.(pl, %{v | sel: sel + 1})
      k when k in ["<up>", "k", "C-p"] -> again.(pl, %{v | sel: sel - 1})
      k when k in ["<next>", "C-v"] -> again.(pl, %{v | sel: sel + height})
      k when k in ["<prior>", "M-v"] -> again.(pl, %{v | sel: sel - height})
      k when k in ["<home>", "g"] -> again.(pl, %{v | sel: 0})
      k when k in ["<end>", "G"] -> again.(pl, %{v | sel: n - 1})
      "RET" -> {{:jump, sel}, pl}
      k when k in ["d", "<deletechar>"] ->
        case remove(pl, sel) do
          {:playing, pl} -> {:removed, pl}
          {:other, pl} -> again.(pl, v)
        end

      "a" ->
        {pl, _} = pick(ctx, pl, true)
        again.(pl, v)

      "s" ->
        case ask(tty, "Save the playlist as (in ~/Playlists; Esc: don't): ", pl.name || "") do
          {:ok, name} ->
            case Playlist.save(ctx, name, pl.items) do
              {:ok, path} -> again.(%{pl | name: Path.rootname(Path.basename(path))}, %{v | message: "Saved as #{Lepton.Ctx.tildify(ctx, path)}"})
              {:error, why} -> again.(pl, %{v | message: "Not saved: #{why}"})
            end

          :cancel ->
            again.(pl, v)
        end

      "o" ->
        case open_saved(ctx) do
          {:ok, [path]} ->
            case Playlist.read(path) do
              {:ok, []} -> again.(pl, %{v | message: "#{Path.basename(path)} is empty"})
              {:ok, items} -> {{:replace, items}, %{pl | name: Path.rootname(Path.basename(path))}}
              {:error, why} -> again.(pl, %{v | message: why})
            end

          {:error, why} -> again.(pl, %{v | message: why})
          _ -> again.(pl, v)
        end

      {:mouse, _, _, _, _, _} = m ->
        case ListMouse.action(m, view, v.last) do
          {:select, i, last} -> again.(pl, %{v | sel: i, last: last})
          {:open, i} -> {{:jump, i}, pl}
          {:move, d} -> again.(pl, %{v | sel: sel + d})
          :none -> again.(pl, v)
        end

      _ -> again.(pl, v)
    end
  end

  @doc false
  # The playlist without file `k`: `{:playing, pl}` if it was the one
  # playing (the next is now at its place), `{:other, pl}`.
  def remove(pl, k) do
    pl2 = %{pl | items: List.delete_at(pl.items, k), titles: List.delete_at(pl.titles, k)}

    cond do
      k == pl.i -> {:playing, pl2}
      k < pl.i -> {:other, %{pl2 | i: pl.i - 1}}
      true -> {:other, pl2}
    end
  end

  defp item_name(pl, k) do
    item = Enum.at(pl.items, k)
    Enum.at(pl.titles, k) || if(item =~ ~r{^[a-z][a-z0-9+.-]*://}i, do: item, else: Path.basename(item))
  end

  defp wait_or_key(ctx, tty, pid, ref, status, pl) do
    event =
      if tty do
        case TTY.read_key(tty, 250) do
          :timeout -> nil
          key -> key
        end
      else
        receive do
          {:player, ^pid, s} -> send(self(), {:player, pid, s}); nil
          {:DOWN, ^ref, _, _, _} -> :gone
        end
      end

    after_key(ctx, tty, pid, ref, status, pl, key(pid, event))
  end

  defp drain(pid, status) do
    receive do
      {:player, ^pid, s} -> drain(pid, s)
    after
      0 -> status
    end
  end

  @doc false
  def key(pid, key) do
    case key do
      nil -> :continue
      :gone -> :ended
      " " -> Player.toggle(pid); :continue
      "SPC" -> Player.toggle(pid); :continue
      k when k in ["<left>", "h"] -> Player.seek(pid, -5); :continue
      k when k in ["<right>", "l"] -> Player.seek(pid, 5); :continue
      k when k in ["<up>", "k"] -> Player.seek(pid, 60); :continue
      k when k in ["<down>", "j"] -> Player.seek(pid, -60); :continue
      k when k in ["0", "+", "="] -> Sound.change(5); :continue
      k when k in ["9", "-"] -> Sound.change(-5); :continue
      "m" -> Sound.mute(:toggle); :continue
      "r" -> Player.cycle_repeat(pid); :continue
      "a" -> :add
      "e" -> :edit
      "t" -> :subtitles
      k when k in ["n", ">", "RET"] -> :next
      k when k in ["p", "<"] -> :previous
      k when k in ["q", "ESC", "C-c", "C-d"] -> :quit
      _ -> :continue
    end
  end

  @doc "The status line: state, title, position, a progress bar, the volume."
  def line(s, i, n, cols) do
    icon = case s.state do
      :playing -> "▶"
      :paused -> "⏸"
      _ -> "■"
    end

    s = if s.state == :ended and s[:window], do: %{s | title: "#{s.title} (ended: Space plays it again; close its window or q)"}, else: s

    vol = Sound.status()
    vol = if vol.muted, do: "muted", else: "vol #{vol.volume}%"
    which = if n > 1, do: "[#{i + 1}/#{n}] ", else: ""
    which = which <> (%{all: "[repeat] ", one: "[repeat one] "}[s[:repeat]] || "")
    title = Enum.join(Enum.reject([s.title, s.now_playing], &(&1 in [nil, ""])), " - ")
    title = if s.error && s.state != :error, do: "#{title} (#{s.error})", else: title

    right =
      if s.live || s.duration == nil do
        "  live  #{vol}"
      else
        width = 20
        done = round(width * min((s.position || 0) / max(s.duration, 0.001), 1.0))
        "  #{Player.clock(s.position)} / #{Player.clock(s.duration)} [#{String.duplicate("=", done)}#{String.duplicate("-", width - done)}] #{vol}"
      end

    left = "#{icon} #{which}"
    room = max(cols - Lepton.Width.string(left) - Lepton.Width.string(right) - 1, 8)
    title = Lepton.Width.cut(title, room, "…")
    left <> title <> right
  end

  # -- choosing ------------------------------------------------------------------------------

  @doc """
  The folder view `play` opens with no files: the media and folders in
  `dir`; Enter plays a file (and those after it, as a playlist) or opens
  a folder, Space marks several (Enter then plays those, in the order
  marked), Backspace goes up, `q` quits.
  """
  def choose(ctx, dir, opts \\ []) do
    tty = interactive(ctx)

    if tty == nil do
      Lepton.IO.err(ctx, "usage: play [--no-video] [--start TIME] [--repeat | --repeat-one] FILE|URL...")
      2
    else
      Lepton.FileBrowser.run(ctx, dir,
        title: "Media Player",
        entries: &entries/1,
        only: &media?/1,
        multi: true,
        verb: "plays",
        jumps: jumps(ctx),
        foot: "Enter: play or open   Space: mark several   /: find   p: playlists   Backspace: up   q: quit",
        open: fn dir, files ->
          # (a playlist chosen: what it lists, alone; among marked files: in their place)
          {files, name} =
            case files do
              [first | _] -> if Playlist.file?(first), do: {Playlist.expand([first]), Path.rootname(Path.basename(first))}, else: {Playlist.expand(files), nil}
              [] -> {[], nil}
            end

          if files == [] do
            "Nothing to play (an empty playlist)"
          else
            header(tty, dir)
            status = play_list(ctx, tty, files, 0, Keyword.merge(opts, screen: :shared, dir: dir, playlist: name), 0)
            if status != 0, do: "Something couldn't be played (see the message above, or ~/.cache/lepton/ffmpeg.log)"
          end
        end
      )
    end
  end

  @doc false
  def entries(dir) do
    case File.ls(dir) do
      {:ok, names} ->
        names = Enum.reject(names, &String.starts_with?(&1, "."))
        dirs = names |> Enum.filter(&File.dir?(Path.join(dir, &1))) |> Enum.sort_by(&String.downcase/1) |> Enum.map(&{:dir, &1})
        files = names |> Enum.filter(&(media?(&1) and File.regular?(Path.join(dir, &1)))) |> Enum.sort_by(&String.downcase/1) |> Enum.map(&{:file, &1})
        dirs ++ files

      _ ->
        []
    end
  end
end
