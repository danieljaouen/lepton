defmodule Lepton.Camera.Window do
  @moduledoc """
  The Camera app: a Wayland client (as the media player's window,
  `Lepton.Player.Window`, is) showing what the camera sees, mirrored as
  a mirror would, with a bar under it: **Photo**, **Record** (**Stop**
  while recording, with the time so far) and what happened last.

  An ffmpeg of its own (`Lepton.Camera`) reads the camera and sends the
  pictures, scaled to the window, as `bgr0` frames; the newest is drawn,
  so a slow machine drops frames rather than falls behind. One program
  has the camera at a time, so:

    * **a photo** stops the pictures for the moment it takes (about two
      seconds: the camera sets its exposure and colours first) and saves
      a JPEG at the camera's full size in `~/Pictures`;
    * **a video** is one ffmpeg that writes the file (H.264 and AAC in
      MP4, in `~/Videos`) and sends the pictures too. Stop sends it `q`,
      which finishes the file. A microphone that won't open doesn't cost
      the video: it starts again without sound, and says so.

  Keys: Space (or `p`) takes a photo, `r` starts and stops recording,
  `q` or Esc closes (a video being recorded is finished first).
  """

  use GenServer, restart: :temporary

  import Bitwise

  require Logger
  alias Lepton.{Camera, FFmpeg}
  alias Lepton.Photon.Canvas
  alias Lepton.Wayland.{Client, Keymap}

  @bar 40
  # How often a video being finished is looked at, to see that it goes on.
  @finishing_ms 4_000
  @starting "Starting the camera..."
  @hint "Space: photo   R: record   Q: close"
  @bg <<0x2B, 0x2B, 0x2B, 0xFF>>
  @fg <<0xEE, 0xEE, 0xEE, 0xFF>>
  @dim <<0x99, 0x99, 0x99, 0xFF>>
  @button <<0x44, 0x44, 0x44, 0xFF>>
  @red <<0x22, 0x22, 0xD0, 0xFF>>
  @black <<0, 0, 0, 0xFF>>
  @white <<0xFF, 0xFF, 0xFF, 0xFF>>

  @doc "Open the window. Options: `:env` (`WAYLAND_DISPLAY`, `XDG_RUNTIME_DIR`, `HOME`), `:user`."
  def start(opts), do: GenServer.start(__MODULE__, opts)

  @impl true
  def init(opts) do
    env = opts[:env] || %{}

    case Client.connect(Lepton.Wayland.Conn.socket_path(env)) do
      {:ok, c} -> {:ok, setup(c, opts), {:continue, :camera}}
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
    c = c |> Client.request(top, :set_title, ["Camera"]) |> Client.request(top, :set_app_id, ["lepton.camera"])
    c = Client.request(c, surface, :commit, [])
    :timer.send_interval(500, :tick)
    home = env["HOME"] || "/root"

    %{
      c: c,
      ids: %{shm: shm, wm: wm, seat: seat, surface: surface, xdg: xdg, top: top, keyboard: nil, pointer: nil},
      w: 640,
      h: 360 + @bar,
      configured: false,
      pending_size: nil,
      buffer: nil,
      busy: false,
      shown: nil,
      dirty: true,
      frame: nil,
      frame_size: nil,
      buf: <<>>,
      port: nil,
      # :starting | :preview | :photo | :recording | :finishing | :error
      mode: :starting,
      node: nil,
      cam: nil,
      mic: nil,
      file: nil,
      file_retry: nil,
      recorded_at: nil,
      flash: 0,
      status: @starting,
      closing: false,
      mods: 0,
      group: 0,
      pointer: {0, 0},
      home: home,
      dir: env["XDG_RUNTIME_DIR"] || System.tmp_dir!(),
      user: opts[:user],
      log: Path.join([home, ".cache", "lepton", "camera.log"])
    }
  end

  # The camera, asked what it gives (which takes a moment), then its pictures.
  @impl true
  def handle_continue(:camera, st) do
    Camera.share()

    st =
      with nil <- Camera.problem(),
           %{node: node} <- Camera.default(),
           mode when mode != nil <- Camera.formats(node, st.user) do
        Lepton.Users.own_new_in_home(Path.dirname(st.log), fn -> File.mkdir_p(Path.dirname(st.log)) end)
        start_preview(%{st | node: node, cam: mode})
      else
        why when is_binary(why) -> failed(st, why)
        _ -> failed(st, "the camera didn't say what pictures it gives")
      end

    {:noreply, draw(st)}
  end

  # -- messages ------------------------------------------------------------------------------

  @impl true
  def handle_info({:wl_data, sock, data, fds}, %{c: %{sock: sock}} = st) do
    {events, c} = Client.handle_data(st.c, data, fds)
    {:noreply, Enum.reduce(events, %{st | c: c}, &event/2) |> draw()}
  end

  def handle_info({:wl_closed, _}, st), do: close(st)

  # Pictures: whole frames are taken; only the newest is kept for drawing.
  def handle_info({port, {:data, data}}, %{port: port, frame_size: {fw, fh}} = st) when st.mode in [:preview, :recording, :finishing] do
    size = fw * fh * 4
    buf = st.buf <> data
    n = div(byte_size(buf), size)

    if n == 0 do
      {:noreply, %{st | buf: buf}}
    else
      frame = binary_part(buf, (n - 1) * size, size)
      rest = binary_part(buf, n * size, byte_size(buf) - n * size)
      status = if st.status == @starting, do: @hint, else: st.status
      {:noreply, draw(%{st | buf: rest, frame: frame, status: status, dirty: true})}
    end
  end

  def handle_info({port, {:exit_status, status}}, %{port: port} = st), do: {:noreply, st |> exited(status) |> draw()}
  def handle_info({_port, {:data, _}}, st), do: {:noreply, st}

  # Is the video still being finished? A recorder that reads and writes
  # nothing more is stuck: it's stopped, or the window would wait forever.
  def handle_info({:finishing, port, before}, %{mode: :finishing, port: port} = st) do
    os_pid = with {:os_pid, pid} <- Port.info(port, :os_pid), do: pid, else: (_ -> nil)
    now = progress(os_pid)

    if now != nil and now == before do
      Logger.warning("camera: the recorder was stuck: stopped")
      Lepton.Sys.shim("kill", ["-KILL", to_string(os_pid)])
    else
      Process.send_after(self(), {:finishing, port, now}, @finishing_ms)
    end

    {:noreply, st}
  end

  def handle_info(:tick, st) do
    st = if st.flash > 0, do: %{st | flash: st.flash - 1}, else: st
    {:noreply, draw(%{st | dirty: true})}
  end

  def handle_info(_msg, st), do: {:noreply, st}

  @impl true
  def terminate(_reason, st) do
    finish_recording(st)
    stop_port(st)
    Client.close(st.c)
    :ok
  end

  @doc false
  # What a program has read and written so far, in bytes; nil if that can't be told.
  def progress(nil), do: nil

  def progress(os_pid) do
    with {:ok, text} <- File.read("/proc/#{os_pid}/io"),
         [_, r, w] <- Regex.run(~r/rchar: (\d+)\nwchar: (\d+)/, text) do
      String.to_integer(r) + String.to_integer(w)
    else
      _ -> nil
    end
  end

  # Closing while a video is recorded: it's finished first.
  defp close(%{mode: :recording} = st), do: {:noreply, stop_recording(%{st | closing: true})}
  defp close(%{mode: :finishing} = st), do: {:noreply, %{st | closing: true}}
  defp close(st), do: {:stop, :normal, st}

  # -- the camera ------------------------------------------------------------------------------

  defp failed(st, why), do: %{st | mode: :error, status: why, dirty: true}

  # The pictures' size: the camera's shape, as big as fits above the bar.
  defp fit(st) do
    {_, {cw, ch}} = st.cam
    {aw, ah} = {st.w, max(st.h - @bar, 2)}
    {w, h} = if aw * ch <= ah * cw, do: {aw, div(aw * ch, cw)}, else: {div(ah * cw, ch), ah}
    {max(even(w), 2), max(even(h), 2)}
  end

  defp even(x), do: trunc(x / 2) * 2

  # (guarded: the window's end, however it ends, stops its ffmpeg)
  defp open(st, args, extra \\ %{}) do
    port = FFmpeg.open("ffmpeg", args, log: st.log, user: st.user, env: extra)
    Lepton.Sys.guard(port, self(), 2_000)
    port
  end

  defp start_preview(st) do
    {w, h} = fit(st)
    port = open(st, Camera.preview_args(st.node, st.cam, w, h))
    %{st | port: port, mode: :preview, frame_size: {w, h}, buf: <<>>, frame: nil, dirty: true}
  end

  defp stop_port(%{port: nil} = st), do: st

  # Stopped, and gone: closing its pipes alone leaves it holding the
  # camera a while, and the next ffmpeg would find it busy.
  defp stop_port(st) do
    port = st.port
    os_pid = with {:os_pid, pid} <- Port.info(port, :os_pid), do: pid, else: (_ -> nil)
    if os_pid, do: Lepton.Sys.shim("kill", ["-TERM", to_string(os_pid)])
    catch_close(port)
    if os_pid, do: Enum.find(1..30, fn _ -> not Lepton.Sys.os_alive?(os_pid) || (Process.sleep(100) && false) end)
    flush(port)
    %{st | port: nil, buf: <<>>}
  end

  defp catch_close(port) do
    Port.close(port)
  catch
    _, _ -> :ok
  end

  defp flush(port) do
    receive do
      {^port, _} -> flush(port)
    after
      0 -> :ok
    end
  end

  defp folder(st, kind) do
    dir = Camera.folder(st.home, kind)
    Lepton.Users.own_new_in_home(dir, fn -> File.mkdir_p(dir) end)
    dir
  end

  defp photo(%{mode: :preview} = st) do
    st = stop_port(st)
    file = Camera.new_file(folder(st, :photo), "Photo", ".jpg")
    port = open(st, Camera.photo_args(st.node, st.cam, file))
    %{st | port: port, mode: :photo, file: file, status: "Taking a photo...", dirty: true}
  end

  defp photo(%{mode: :recording} = st), do: %{st | status: "Stop recording to take a photo", dirty: true}
  defp photo(st), do: st

  defp record(%{mode: :preview} = st), do: start_recording(stop_port(st), Camera.mic())
  defp record(%{mode: :recording} = st), do: stop_recording(st)
  defp record(st), do: st

  defp start_recording(st, mic) do
    file = st.file_retry || Camera.new_file(folder(st, :video), "Video", ".mp4")
    {w, h} = fit(st)
    extra = if mic, do: Camera.mic_env(mic), else: %{}
    port = open(st, Camera.record_args(st.node, st.cam, mic, file, preview: {w, h}), extra)
    sound = if mic, do: "with sound from the #{mic.name}", else: "without sound (no microphone)"

    %{st | port: port, mode: :recording, mic: mic, file: file, file_retry: nil, frame_size: {w, h}, buf: <<>>,
           recorded_at: System.monotonic_time(:millisecond), status: "Recording " <> sound, dirty: true}
  end

  defp stop_recording(st) do
    Port.command(st.port, "q")
    Process.send_after(self(), {:finishing, st.port, nil}, @finishing_ms)
    %{st | mode: :finishing, status: "Finishing the video...", dirty: true}
  catch
    _, _ -> st
  end

  # A window closed mid-recording (terminate): `q`, and its end awaited.
  defp finish_recording(%{mode: mode, port: port}) when mode in [:recording, :finishing] and port != nil do
    if mode == :recording, do: Port.command(port, "q")

    receive do
      {^port, {:exit_status, _}} -> :ok
    after
      10_000 -> :ok
    end
  catch
    _, _ -> :ok
  end

  defp finish_recording(_st), do: :ok

  defp exited(%{mode: :photo} = st, 0), do: %{st | port: nil, flash: 1, status: "Saved " <> shown_path(st, st.file)} |> start_preview()
  defp exited(%{mode: :photo} = st, _), do: %{st | port: nil, status: "The photo didn't work (see ~/.cache/lepton/camera.log)"} |> start_preview()

  # A microphone that won't open stops ffmpeg at once: the video again, without it.
  defp exited(%{mode: :recording, mic: mic} = st, status) when status != 0 and mic != nil do
    if System.monotonic_time(:millisecond) - st.recorded_at < 5_000 do
      File.rm(st.file)
      st = start_recording(%{st | port: nil, file_retry: st.file}, nil)
      %{st | status: "Recording without sound (the #{mic.name} didn't open)"}
    else
      saved(%{st | port: nil}, status)
    end
  end

  defp exited(%{mode: mode} = st, status) when mode in [:recording, :finishing], do: saved(%{st | port: nil}, status)

  # (the pictures stopped: the camera went away, or ffmpeg failed)
  defp exited(%{mode: :preview} = st, _status), do: failed(%{st | port: nil}, "The camera stopped (see ~/.cache/lepton/camera.log)")
  defp exited(st, _status), do: %{st | port: nil}

  defp saved(st, status) do
    st = %{st | status: if(File.exists?(st.file) and status in [0, 255], do: "Saved " <> shown_path(st, st.file), else: "The video didn't work (see ~/.cache/lepton/camera.log)")}

    if st.closing do
      send(self(), {:wl_closed, st.c.sock})
      %{st | mode: :preview, closing: false}
    else
      start_preview(st)
    end
  end

  defp shown_path(st, path), do: String.replace_prefix(path, st.home <> "/", "~/")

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

    case button_at(st, x, y) do
      :photo -> photo(st)
      :record -> record(st)
      nil -> st
    end
  end

  defp event({id, "wl_buffer", :release, _}, %{buffer: %{id: id}} = st), do: %{st | busy: false}
  defp event({id, "wl_callback", :done, _}, %{shown: id} = st), do: %{st | shown: nil}
  defp event(_event, st), do: st

  defp create_input(st, req, iface, key) do
    {c, id} = Client.create(st.c, st.ids.seat, req, iface)
    %{st | c: c, ids: Map.put(st.ids, key, id)}
  end

  @doc false
  # What a key does: `:photo | :record | :close | nil`.
  def action(name) do
    case name do
      k when k in ["SPC", "p", "RET"] -> :photo
      "r" -> :record
      k when k in ["q", "ESC"] -> :close
      _ -> nil
    end
  end

  defp key(st, name) do
    case action(name) do
      :photo -> photo(st)
      :record -> record(st)
      :close -> send(self(), {:wl_closed, st.c.sock}); st
      nil -> st
    end
  end

  # A new size: the pictures again at it (a video being recorded keeps
  # the size it started with: they're drawn in the middle).
  defp resized(st) do
    st = %{st | buffer: free_buffer(st), busy: false, frame: nil, dirty: true}

    case st.mode do
      :preview -> st |> stop_port() |> start_preview()
      _ -> st
    end
  end

  # -- drawing -------------------------------------------------------------------------------

  @doc false
  # The bar's buttons: `[{action, x, w, label}]`, from the right.
  def buttons(w, mode) do
    rec = if mode in [:recording, :finishing], do: "Stop", else: "Record"
    [{:record, w - 96, 88, rec}, {:photo, w - 192, 88, "Photo"}]
  end

  defp button_at(st, x, y) do
    vh = st.h - @bar

    if y >= vh + 6 and y < st.h - 6 do
      Enum.find_value(buttons(st.w, st.mode), fn {action, bx, bw, _} -> if x >= bx and x < bx + bw, do: action end)
    end
  end

  @doc false
  # The bar, as rows of pixels.
  def bar(st) do
    c = Canvas.new(st.w, @bar, @bg)

    c =
      Enum.reduce(buttons(st.w, st.mode), c, fn {action, x, w, label}, c ->
        active = st.mode in [:preview] or (action == :record and st.mode == :recording)
        fill = if action == :record and st.mode == :recording, do: @red, else: @button
        fg = if active, do: @fg, else: @dim

        c
        |> Canvas.fill(x, 6, w, @bar - 12, fill)
        |> Canvas.text(x + div(w - Canvas.text_width(label), 2), 12, label, fg, fill, bold: true)
      end)

    {left, color} =
      case st.mode do
        :recording -> {"● " <> clock(System.monotonic_time(:millisecond) - st.recorded_at) <> "  " <> st.status, @fg}
        :error -> {st.status, @fg}
        _ -> {st.status, @dim}
      end

    c
    |> Canvas.text(12, 12, left, color, @bg, max_w: max(st.w - 216, 10))
    |> Canvas.rows()
  end

  @doc "A recording's time so far: `0:07`, `12:30`, `1:02:03`."
  def clock(ms) do
    s = div(max(ms, 0), 1000)
    {h, m, s} = {div(s, 3600), rem(div(s, 60), 60), rem(s, 60)}
    if h > 0, do: "#{h}:#{pad(m)}:#{pad(s)}", else: "#{m}:#{pad(s)}"
  end

  defp pad(n), do: String.pad_leading(Integer.to_string(n), 2, "0")

  defp draw(%{configured: false} = st), do: st
  defp draw(%{busy: true} = st), do: st
  defp draw(%{dirty: false} = st), do: st
  defp draw(%{shown: id} = st) when id != nil, do: st
  defp draw(st), do: paint(st)

  # The whole window: the picture (or black, or a message) in the middle
  # of its area, the bar under it. A photo just taken flashes white.
  defp paint(st) do
    st = ensure_buffer(%{st | dirty: false})
    {w, vh} = {st.w, st.h - @bar}
    area = :binary.copy(if(st.flash > 0, do: @white, else: @black), w * vh)

    area =
      case {st.frame, st.frame_size} do
        {nil, _} -> area
        {frame, {fw, fh}} -> place(area, w, vh, frame, fw, fh)
      end

    area =
      if st.mode == :error and st.frame == nil do
        msg = Canvas.new(w, 24, @black) |> Canvas.text(12, 4, st.status, @fg, @black, max_w: w - 24) |> Canvas.rows() |> IO.iodata_to_binary()
        y = max(div(vh - 24, 2), 0)
        if vh >= 24, do: binary_part(area, 0, y * w * 4) <> msg <> binary_part(area, (y + 24) * w * 4, (vh - y - 24) * w * 4), else: area
      else
        area
      end

    :ok = :file.pwrite(st.buffer.file, 0, [area, bar(st)])
    c = Client.request(st.c, st.ids.surface, :damage_buffer, [0, 0, st.w, st.h])
    c = Client.request(c, st.ids.surface, :attach, [st.buffer.id, 0, 0])
    {c, shown} = Client.create(c, st.ids.surface, :frame, "wl_callback")
    c = Client.request(c, st.ids.surface, :commit, [])
    %{st | c: c, busy: true, shown: shown}
  end

  @doc false
  # `frame` (`fw`x`fh`) in the middle of `area` (`w`x`h`), cut to fit.
  def place(area, w, h, frame, fw, fh) do
    {cw, ch} = {min(fw, w), min(fh, h)}
    {x, y} = {div(w - cw, 2), div(h - ch, 2)}
    {sx, sy} = {div(fw - cw, 2), div(fh - ch, 2)}

    rows =
      for r <- 0..(h - 1)//1 do
        line = binary_part(area, r * w * 4, w * 4)

        if r >= y and r < y + ch do
          src = binary_part(frame, ((sy + r - y) * fw + sx) * 4, cw * 4)
          [binary_part(line, 0, x * 4), src, binary_part(line, (x + cw) * 4, (w - x - cw) * 4)]
        else
          line
        end
      end

    IO.iodata_to_binary(rows)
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
