defmodule Lepton.Player.Window do
  @moduledoc """
  The media player's window: a Wayland client (as the Passwords window,
  `Lepton.Vault.App`, is) showing a video with a bar under it (title,
  position, a progress line to click).

  The pictures come from an ffmpeg of its own (`Lepton.FFmpeg.video_args/4`),
  scaled to the window as `bgr0` frames: the bytes `wl_shm`'s XRGB8888
  wants. Each is shown at its time in the video (its frame rate: see
  "pacing" below), not as it comes; one due while the compositor still
  holds the last replaces any waiting, so a slow machine drops frames
  rather than falls behind. Subtitles (`Lepton.Player.Subtitles`) are
  drawn into them by that ffmpeg. The `Lepton.Player` that opened it says when to start and stop
  (`{:start_video, url, seconds, live}`, `:stop_video`) and sends its
  status for the bar; keys and clicks go back to it.

  Only the picture (and the bar) is redrawn. In a virtual machine whose
  displays Photon doesn't drive through KMS (`PHOTON_KMS=0`, a plain
  framebuffer) the picture is at most 768x672, black around it in a
  bigger window or full screen: UTM's display stopped showing a bigger
  moving picture written through the framebuffer device (see
  `Lepton.SNES.Window`). Each picture goes once the compositor has shown
  the last (its frame callback).

  Keys: Space (or a click on the picture) pauses, Left/Right seek 5
  seconds, Up/Down a minute, `9`/`0` (or `-`/`+`) the volume, `m` mutes,
  `r` repeats (off, the list, this video: shown in the bar), `v` hides
  the subtitles or shows them again (`CC` in the bar), `f` (or a double
  click) fills the screen, `q` or Esc closes.
  """

  use GenServer, restart: :temporary

  import Bitwise

  alias Lepton.{FFmpeg, Player, Sound}
  alias Lepton.Photon.Canvas
  alias Lepton.Wayland.{Client, Keymap}

  @bar 30
  @vm_picture {768, 672}
  @bg <<0x2B, 0x2B, 0x2B, 0xFF>>
  @fg <<0xEE, 0xEE, 0xEE, 0xFF>>
  @dim <<0x99, 0x99, 0x99, 0xFF>>
  @track <<0x55, 0x55, 0x55, 0xFF>>
  @done <<0x00, 0x99, 0xFF, 0xFF>>
  @max {960, 540}

  def start(opts), do: GenServer.start(__MODULE__, opts)

  @doc "The size it opens at for a video of `vw`x`vh`: fitted in 960x540, plus the bar."
  def initial_size(nil), do: {640, 360 + @bar}

  def initial_size(%{w: vw, h: vh}) when is_integer(vw) and is_integer(vh) and vw > 0 and vh > 0 do
    {mw, mh} = @max
    scale = Enum.min([mw / vw, mh / vh, 1.0])
    {max(even(vw * scale), 160), max(even(vh * scale), 90) + @bar}
  end

  def initial_size(_), do: initial_size(nil)

  defp even(x), do: trunc(x / 2) * 2

  @impl true
  def init(opts) do
    env = opts[:env] || %{}

    case Client.connect(Lepton.Wayland.Conn.socket_path(env)) do
      {:ok, c} -> {:ok, setup(c, opts)}
      {:error, reason} -> {:stop, {:connect, reason}}
    end
  end

  defp setup(c, opts) do
    env = opts[:env] || %{}
    {c, globals} = Client.registry(c)
    {c, compositor} = Client.bind(c, "wl_compositor", 4)
    {c, shm} = if Map.has_key?(globals, "lepton_shm"), do: Client.bind(c, "lepton_shm", 1), else: Client.bind(c, "wl_shm", 1)
    {c, wm} = Client.bind(c, "xdg_wm_base", 1)
    {c, seat} = if Map.has_key?(globals, "wl_seat"), do: Client.bind(c, "wl_seat", 5), else: {c, nil}
    {c, surface} = Client.create(c, compositor, :create_surface, "wl_surface")
    {c, xdg} = Client.create(c, wm, :get_xdg_surface, "xdg_surface", [:new, surface])
    {c, top} = Client.create(c, xdg, :get_toplevel, "xdg_toplevel")
    c = c |> Client.request(top, :set_title, [opts[:title] || "Media Player"]) |> Client.request(top, :set_app_id, ["lepton.player"])
    c = Client.request(c, surface, :commit, [])
    {w, h} = initial_size(opts[:video])
    :timer.send_interval(500, :tick)

    %{
      c: c,
      ids: %{shm: shm, wm: wm, seat: seat, surface: surface, xdg: xdg, top: top, keyboard: nil, pointer: nil},
      player: opts[:player],
      w: w,
      h: h,
      configured: false,
      pending_size: nil,
      buffer: nil,
      busy: false,
      dirty: true,
      frame: nil,
      buf: <<>>,
      # Frames waiting for their time (pace/1): the video's rate, when
      # frame 0 is shown (ms, monotonic), the number of the next, its timer.
      queue: :queue.new(),
      fps: (case opts[:video] do
        %{fps: fps} when is_number(fps) and fps > 0 -> fps * 1.0
        _ -> nil
      end),
      clock: nil,
      next: 0,
      pacer: nil,
      # Subtitles: the file (Lepton.Player.Subtitles), shown or not (v).
      subtitles: opts[:subtitles],
      subtitles_on: true,
      port: nil,
      video: nil,
      status: %{state: :paused, position: 0.0, duration: nil, title: opts[:title] || "", now_playing: nil, error: nil, live: false},
      mods: 0,
      group: 0,
      pointer: {0, 0},
      last_click: nil,
      fullscreen: false,
      cap: Keyword.get_lazy(opts, :max_picture, fn -> if Lepton.Sys.qemu?() and not Lepton.Photon.kms?(), do: @vm_picture end),
      cleared: false,
      shown: nil,
      last_bar: nil,
      dims: (case opts[:video] do
        %{w: vw, h: vh} when is_integer(vw) and is_integer(vh) and vw > 0 and vh > 0 -> {vw, vh}
        _ -> nil
      end),
      dir: env["XDG_RUNTIME_DIR"] || System.tmp_dir!(),
      user: opts[:user],
      log: Path.join([env["HOME"] || "/root", ".cache", "lepton", "ffmpeg.log"])
    }
  end

  # -- messages ------------------------------------------------------------------------------

  @impl true
  def handle_info({:wl_data, sock, data, fds}, %{c: %{sock: sock}} = st) do
    {events, c} = Client.handle_data(st.c, data, fds)
    {:noreply, Enum.reduce(events, %{st | c: c}, &event/2) |> draw()}
  end

  def handle_info({:wl_closed, _}, st), do: close(st)

  def handle_info({:player, _pid, status}, st), do: {:noreply, draw(%{st | status: status, dirty: true})}

  def handle_info({:start_video, url, start, live}, st), do: {:noreply, st |> stop_video() |> start_video(url, start, live)}
  def handle_info(:stop_video, st), do: {:noreply, stop_video(st)}

  # Frames: whole ones are queued, each shown at its time (pace/1).
  def handle_info({port, {:data, data}}, %{port: port} = st) do
    size = frame_size(st)
    buf = st.buf <> data
    n = div(byte_size(buf), size)

    if n == 0 do
      {:noreply, %{st | buf: buf}}
    else
      frames = for i <- 0..(n - 1), do: binary_part(buf, i * size, size)
      rest = binary_part(buf, n * size, byte_size(buf) - n * size)
      queue = Enum.reduce(frames, st.queue, &:queue.in/2)
      {:noreply, pace(%{st | buf: rest, queue: queue})}
    end
  end

  def handle_info(:present, st), do: {:noreply, pace(%{st | pacer: nil})}

  # New subtitles (t in the player): shown from where the video is.
  def handle_info({:subtitles, path}, st), do: {:noreply, restart(%{st | subtitles: path, subtitles_on: true, dirty: true})}

  def handle_info({port, {:exit_status, _}}, %{port: port} = st), do: {:noreply, %{st | port: nil}}

  def handle_info(:tick, st), do: {:noreply, draw(%{st | dirty: true})}
  def handle_info(_msg, st), do: {:noreply, st}

  @impl true
  def terminate(_reason, st) do
    stop_video(st)
    Client.close(st.c)
    :ok
  end

  defp close(st) do
    if st.player, do: send(st.player, {:window_closed, self()})
    {:stop, :normal, st}
  end

  # -- video ---------------------------------------------------------------------------------

  defp video_size(st), do: {st.w, max(st.h - @bar, 2)}
  defp frame_size(st), do: (fn {_, _, w, h} -> w * h * 4 end).(box(st))
  defp box(st), do: (fn {w, h} -> box(w, h, st.cap, st.dims) end).(video_size(st))

  @doc """
  Where the pictures go in a `w` by `h` video area: `{x, y, w, h}`, all of
  it, or (`cap`, in a virtual machine) at most that big, in the middle,
  and then (`dims`, the video's size) just the video's shape: the black
  above and below a wide video isn't redrawn with every picture.
  """
  def box(w, h, cap, dims \\ nil)
  def box(w, h, nil, _dims), do: {0, 0, w, h}

  def box(w, h, {cw, ch}, dims) do
    {bw, bh} = {min(w, cw), min(h, ch)}

    {bw, bh} =
      case dims do
        {vw, vh} -> if bw * vh <= bh * vw, do: {bw, div(bw * vh, vw)}, else: {div(bh * vw, vh), bh}
        nil -> {bw, bh}
      end

    {bw, bh} = {max(even(bw), 2), max(even(bh), 2)}
    {div(w - bw, 2), div(h - bh, 2), bw, bh}
  end

  defp start_video(st, url, start, live) do
    {_, _, w, h} = box(st)
    Lepton.Users.own_new_in_home(Path.dirname(st.log), fn -> File.mkdir_p(Path.dirname(st.log)) end)
    {subs, env} = subtitles_for(st)
    port = FFmpeg.open("ffmpeg", FFmpeg.video_args(url, w, h, start: start, live: live, fps: st.fps, subtitles: subs), log: st.log, user: st.user, env: env)
    %{unpaced(st) | port: port, buf: <<>>, video: {url, live}}
  end

  # The subtitles' copy for ffmpeg and the fonts it draws them with:
  # `{path | nil, env}`. One it can't read is left out (said in the log).
  defp subtitles_for(%{subtitles: path, subtitles_on: true} = st) when is_binary(path) do
    with {:ok, copy} <- Lepton.Player.Subtitles.prepare(path, st.dir, st.user),
         conf when is_binary(conf) <- FFmpeg.fonts_conf(st.dir) || {:error, "no fonts for subtitles (sudo app update ffmpeg)"} do
      {copy, %{"FONTCONFIG_FILE" => conf}}
    else
      {:error, why} ->
        File.write(st.log, "subtitles: #{why}\n", [:append])
        {nil, %{}}
    end
  end

  defp subtitles_for(_st), do: {nil, %{}}

  # The pictures again, from where the video is (new subtitles, or none).
  defp restart(st) do
    case {st.port, st.video} do
      {nil, _} -> st
      {_, {url, live}} -> st |> stop_video() |> start_video(url, st.status.position || 0.0, live)
    end
  end

  # -- pacing ----------------------------------------------------------------------------------
  #
  # ffmpeg's frames come out unevenly (decoding gives them in bursts:
  # 19 to 48 ms apart for a 30 fps video), and shown as they came, a video
  # moved in jerks. Each is shown at its own time instead: frame k at
  # `clock + k / fps`, the clock set when the first comes, a little
  # later (@lead ms, what a frame can be late by and still be on time).
  # One later than that (by @slack) is shown as it comes, the clock moved
  # to it: how late they come has a limit (35 ms at 2560x1600), and the
  # clock soon sits past it, every frame then on time. More than @most
  # waiting (a live stream's come as fast as they're read): shown
  # sooner, the clock moved back to the oldest. Without a rate (not
  # probed): as they come. (The video's ffmpeg doesn't read the first
  # half second at once, as -re does by default: those frames came all
  # together, too many to keep.)

  @lead 20
  @most 4
  @slack 4

  @doc false
  def due(clock, k, fps), do: clock + k * 1000 / fps

  defp pace(%{fps: nil} = st) do
    case last_of(st.queue) do
      nil -> st
      frame -> draw(%{st | queue: :queue.new(), frame: frame, dirty: true})
    end
  end

  defp pace(st) do
    now = System.monotonic_time(:millisecond)
    st = if st.clock == nil and not :queue.is_empty(st.queue), do: %{st | clock: now + @lead, next: 0}, else: st
    st = early(st)

    case :queue.out(st.queue) do
      {:empty, _} ->
        st

      {{:value, frame}, rest} ->
        due = due(st.clock, st.next, st.fps)

        cond do
          now >= due ->
            # (late: the clock goes on from this one, so the next are on
            # time; it settles past the latest, a few tens of ms at most)
            clock = if now - due > @slack, do: now - st.next * 1000 / st.fps, else: st.clock
            st = draw(%{st | queue: rest, frame: frame, dirty: true, next: st.next + 1, clock: clock})
            pace(st)

          true ->
            if st.pacer, do: Process.cancel_timer(st.pacer)
            %{st | pacer: Process.send_after(self(), :present, max(ceil(due - now), 1))}
        end
    end
  end

  # More than @most waiting: they came early (a live stream read as fast
  # as it comes), the clock is behind them: the oldest is due now.
  defp early(st) do
    if :queue.len(st.queue) > @most,
      do: %{st | clock: System.monotonic_time(:millisecond) - st.next * 1000 / st.fps},
      else: st
  end

  defp last_of(queue) do
    case :queue.peek_r(queue) do
      {:value, f} -> f
      :empty -> nil
    end
  end

  # (a new start, a stop, a new size: nothing waits, the clock starts again)
  defp unpaced(st) do
    if st.pacer, do: Process.cancel_timer(st.pacer)
    %{st | queue: :queue.new(), clock: nil, next: 0, pacer: nil}
  end

  defp stop_video(%{port: nil} = st), do: st

  defp stop_video(st) do
    port = st.port
    Port.close(port)
    flush(port)
    %{unpaced(st) | port: nil, buf: <<>>}
  catch
    _, _ -> %{unpaced(st) | port: nil, buf: <<>>}
  end

  defp flush(port) do
    receive do
      {^port, _} -> flush(port)
    after
      0 -> :ok
    end
  end

  # A new size: the pictures again, at the new size, from where it is.
  defp resized(st) do
    restart(%{unpaced(st) | frame: nil, buffer: free_buffer(st), busy: false, dirty: true, cleared: false, shown: nil})
  end

  # -- input ---------------------------------------------------------------------------------

  defp event({_, "xdg_toplevel", :configure, [w, h, _states]}, st), do: %{st | pending_size: if(w > 0 and h > 0, do: {even(w), h})}
  defp event({_, "xdg_toplevel", :close, []}, st) do
    send(self(), {:wl_closed, st.c.sock})
    st
  end

  defp event({_, "xdg_surface", :configure, [serial]}, st) do
    st = %{st | c: Client.request(st.c, st.ids.xdg, :ack_configure, [serial]), configured: true}

    case st.pending_size do
      {w, h} when {w, h} != {st.w, st.h} -> resized(%{st | w: w, h: h, pending_size: nil})
      _ -> %{st | pending_size: nil}
    end
  end

  defp event({_, "wl_seat", :capabilities, [caps]}, st) do
    st = if band(caps, 2) != 0 and st.ids.keyboard == nil, do: create_input(st, :get_keyboard, "wl_keyboard", :keyboard), else: st
    if band(caps, 1) != 0 and st.ids.pointer == nil, do: create_input(st, :get_pointer, "wl_pointer", :pointer), else: st
  end

  defp event({_, "wl_keyboard", :modifiers, [_serial, depressed, latched, locked, group]}, st), do: %{st | mods: depressed ||| latched ||| locked, group: group}

  defp event({_, "wl_keyboard", :key, [_serial, _time, code, 1]}, st) do
    case Keymap.key_name(code, st.mods, st.group) do
      nil -> st
      name -> key(st, name)
    end
  end

  defp event({_, "wl_pointer", :enter, [_serial, _surface, x, y]}, st), do: %{st | pointer: {trunc(x), trunc(y)}}
  defp event({_, "wl_pointer", :motion, [_time, x, y]}, st), do: %{st | pointer: {trunc(x), trunc(y)}}

  defp event({_, "wl_pointer", :button, [_serial, _time, 0x110, 1]}, st) do
    {x, y} = st.pointer
    click(st, x, y)
  end

  defp event({id, "wl_buffer", :release, _}, %{buffer: %{id: id}} = st), do: %{st | busy: false}
  defp event({id, "wl_callback", :done, _}, %{shown: id} = st), do: %{st | shown: nil}
  defp event(_event, st), do: st

  defp create_input(st, req, iface, key) do
    {c, id} = Client.create(st.c, st.ids.seat, req, iface)
    %{st | c: c, ids: Map.put(st.ids, key, id)}
  end

  @doc false
  # What a key does: `{:player, fun_and_args} | :volume_up | ... | :close | :fullscreen | nil`.
  def action(name) do
    case name do
      k when k in ["SPC", "p"] -> {:player, :toggle, []}
      "<left>" -> {:player, :seek, [-5]}
      "<right>" -> {:player, :seek, [5]}
      "<up>" -> {:player, :seek, [60]}
      "<down>" -> {:player, :seek, [-60]}
      k when k in ["0", "+", "="] -> {:volume, 5}
      k when k in ["9", "-"] -> {:volume, -5}
      "m" -> :mute
      "r" -> {:player, :cycle_repeat, []}
      "f" -> :fullscreen
      "v" -> :subtitles
      k when k in ["q", "ESC"] -> :close
      _ -> nil
    end
  end

  defp key(st, name) do
    case action(name) do
      {:player, fun, args} -> (if st.player, do: apply(Player, fun, [st.player | args])); st
      {:volume, d} -> Sound.change(d); %{st | dirty: true}
      :mute -> Sound.mute(:toggle); %{st | dirty: true}
      :fullscreen -> fullscreen(st, !st.fullscreen)
      :subtitles when st.subtitles != nil -> restart(%{st | subtitles_on: !st.subtitles_on, dirty: true})
      :subtitles -> st
      :close when name == "ESC" and st.fullscreen -> fullscreen(st, false)
      :close -> send(self(), {:wl_closed, st.c.sock}); st
      nil -> st
    end
  end

  defp fullscreen(st, on) do
    c = if on, do: Client.request(st.c, st.ids.top, :set_fullscreen, [0]), else: Client.request(st.c, st.ids.top, :unset_fullscreen, [])
    %{st | c: c, fullscreen: on}
  end

  @doc """
  Is a click at `now` (milliseconds, the monotonic clock) the second of a
  double click, the last one at `last` (nil: none, or it ended a double
  click)? A first click never is: the VM's monotonic clock starts far
  below 0, so measured from 0 it always was, and one click filled the
  screen.
  """
  def double?(nil, _now), do: false
  def double?(last, now), do: now - last < 400

  # The bar: a click on the progress line seeks there; on the picture,
  # pause (a double click: fill the screen).
  defp click(st, x, y) do
    now = System.monotonic_time(:millisecond)
    {_, vh} = video_size(st)

    cond do
      y >= vh ->
        case {progress_line(st), st.status.duration} do
          {{x0, x1}, d} when is_number(d) and x >= x0 and x <= x1 and st.player != nil ->
            Player.seek(st.player, {:to, d * (x - x0) / max(x1 - x0, 1)})
            st

          _ ->
            st
        end

      double?(st.last_click, now) ->
        fullscreen(%{st | last_click: nil}, !st.fullscreen)

      true ->
        if st.player, do: Player.toggle(st.player)
        %{st | last_click: now}
    end
  end

  # -- drawing -------------------------------------------------------------------------------

  defp progress_line(st) do
    time_w = Canvas.text_width("00:00:00 / 00:00:00") + 16
    {40, max(st.w - time_w - 8, 48)}
  end

  @doc false
  # The bar, as rows of pixels.
  def bar(st) do
    s = st.status
    c = Canvas.new(st.w, @bar, @bg)
    icon = case s.state do
      :playing -> "||"
      _ -> ">"
    end

    c = Canvas.text(c, 14, 8, icon, @fg, @bg, bold: true)
    {x0, x1} = progress_line(st)
    vol = Sound.status()
    vol_text = if vol.muted, do: "muted", else: "#{vol.volume}%"
    vol_text = (%{all: "repeat  ", one: "repeat one  "}[s[:repeat]] || "") <> vol_text
    # (subtitles shown: CC)
    vol_text = if(st[:subtitles] && st[:subtitles_on], do: "CC  ", else: "") <> vol_text

    c =
      if s.live || s.duration == nil do
        label = Enum.join(Enum.reject([s.title, s.now_playing, s.error], &(&1 in [nil, ""])), " - ")
        Canvas.text(c, x0, 8, label, @fg, @bg, max_w: max(x1 - x0, 10))
      else
        done = trunc((x1 - x0) * min((s.position || 0) / max(s.duration, 0.001), 1.0))
        c |> Canvas.fill(x0, 13, x1 - x0, 4, @track) |> Canvas.fill(x0, 13, done, 4, @done)
      end

    time = if s.live || s.duration == nil, do: vol_text, else: "#{Player.clock(s.position)} / #{Player.clock(s.duration)}  #{vol_text}"
    Canvas.text(c, x1 + 12, 8, time, @dim, @bg, max_w: st.w - x1 - 14)
    |> Canvas.rows()
  end

  defp draw(%{configured: false} = st), do: st
  defp draw(%{busy: true} = st), do: st
  defp draw(%{dirty: false} = st), do: st
  defp draw(%{shown: id} = st) when id != nil, do: st

  # Nothing new: no picture since the last, the bar as it was.
  defp draw(%{cleared: true, frame: nil, buffer: b} = st) when b != nil do
    if IO.iodata_to_binary(bar(st)) == st.last_bar, do: %{st | dirty: false}, else: paint(st)
  end

  defp draw(st), do: paint(st)

  defp paint(st) do
    st = ensure_buffer(%{st | dirty: false})
    {w, vh} = video_size(st)
    {bx, by, bw, bh} = box(st)
    black = <<0, 0, 0, 0xFF>>

    # The picture's rows where the box is (the whole area, without a cap),
    # the bar under it; the first time at a size, black around the box.
    rows =
      case st.frame do
        # (none yet: the black of the first time at this size)
        nil -> []
        f when bw == w -> [{by * w * 4, f}]
        f -> for r <- 0..(bh - 1)//1, do: {((by + r) * w + bx) * 4, binary_part(f, r * bw * 4, bw * 4)}
      end

    clear = if st.cleared, do: [], else: [{0, :binary.copy(black, w * vh)}]
    # (the bar only when what it shows changed: about once a second)
    bar = IO.iodata_to_binary(bar(st))
    new_bar = !st.cleared or bar != st.last_bar
    :ok = :file.pwrite(st.buffer.file, clear ++ rows ++ if(new_bar, do: [{w * vh * 4, bar}], else: []))

    c =
      if st.cleared do
        c = if st.frame, do: Client.request(st.c, st.ids.surface, :damage_buffer, [bx, by, bw, bh]), else: st.c
        if new_bar, do: Client.request(c, st.ids.surface, :damage_buffer, [0, vh, st.w, st.h - vh]), else: c
      else
        Client.request(st.c, st.ids.surface, :damage_buffer, [0, 0, st.w, st.h])
      end

    c = Client.request(c, st.ids.surface, :attach, [st.buffer.id, 0, 0])
    {c, shown} = Client.create(c, st.ids.surface, :frame, "wl_callback")
    c = Client.request(c, st.ids.surface, :commit, [])
    # (the picture is in the buffer now: drawn again only when a new one comes)
    %{st | c: c, busy: true, cleared: true, shown: shown, last_bar: bar, frame: nil}
  end

  defp ensure_buffer(%{buffer: nil} = st) do
    {c, pool, file} = Client.shm_pool(st.c, st.ids.shm, st.w * st.h * 4, st.dir)
    {c, id} = Client.create(c, pool, :create_buffer, "wl_buffer", [:new, 0, st.w, st.h, st.w * 4, 1])
    %{st | c: c, buffer: %{id: id, pool: pool, file: file}}
  end

  defp ensure_buffer(st), do: st

  defp free_buffer(%{buffer: nil}), do: nil

  defp free_buffer(%{buffer: b} = st) do
    Client.request(st.c, b.id, :destroy, [])
    Client.request(st.c, b.pool, :destroy, [])
    :file.close(b.file)
    nil
  end
end
