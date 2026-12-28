defmodule Lepton.Photon do
  @moduledoc """
  Photon, Lepton's Wayland compositor.

  A Wayland server written in Elixir: clients connect to a Unix socket
  (`$XDG_RUNTIME_DIR/wayland-0`) and speak the real protocol
  (`Lepton.Wayland.Protocol`: the core interfaces and `xdg-shell`). Any
  client that draws with `wl_shm` buffers can use it, Lepton's own
  terminal (`Lepton.Photon.Term`) included.

  * **Output**: the display through DRM/KMS, else its framebuffer
    device (`Lepton.Photon.Output`; `kms: false` keeps to the latter);
    only damaged rectangles are recomposed (each part from the window on
    top there: `Lepton.Photon.Render.compose/4`) and written, as soon as
    damage comes but at most once a frame (16 ms from the last one's
    start). The last ten seconds of frames are timed (`stats/1`).
    With more than one display (a second virtual display, a USB display
    adapter), the desktop extends across them or is mirrored on them
    (`Lepton.Photon.Screen`); displays that come and go are picked up
    every two seconds.
  * **Windows**: server-side decorations (title bar, close button,
    border), click to focus and raise, drag the title bar (or Alt+drag
    anywhere) to move, drag the bottom-right corner (or Alt+right-drag) to
    resize.
  * **Input**: evdev keyboards, mice and tablets (`Lepton.Photon.Input`),
    delivered to clients as `wl_keyboard`/`wl_pointer` events with a US
    XKB keymap (`Lepton.Wayland.Keymap`).
  * **Keys**: Alt+Return opens a terminal, Alt+Tab cycles windows, Alt+F4
    closes one, Ctrl+Alt+F maximizes, Ctrl+Alt+H/L/K/J fill a half of
    the display, Ctrl+Alt+Left/Right move to the display beside,
    Ctrl+Alt+Backspace quits.

  Buffers are copied when committed (from the client's memory file) and
  released at once, so clients never wait on Photon. Lepton's own clients
  pass their memory files by path (`lepton_shm`, see
  `Lepton.Wayland.Protocol`), other clients by descriptor (`wl_shm`).
  """

  use GenServer

  require Logger

  alias Lepton.Photon.{Notices, Output, Render, Scales, Screen, WM}
  alias Lepton.Wayland.{Conn, Keymap, Protocol, Wire}
  alias Lepton.Photon.Shot

  import Bitwise

  @frame_ms 16
  @display_check 2_000
  @stats_ms 10_000
  @double_click_ms 400

  @globals [
    {1, "wl_compositor"},
    {2, "wl_shm"},
    {3, "wl_seat"},
    {4, "wl_output"},
    {5, "xdg_wm_base"},
    {6, "lepton_shm"},
    {7, "wl_subcompositor"},
    {8, "wl_data_device_manager"},
    {9, "org_kde_kwin_server_decoration_manager"},
    {10, "zwp_text_input_manager_v3"}
  ]

  # With a GPU (Lepton.GPU): linux-dmabuf, for programs that draw with it.
  @dmabuf_global {11, "zwp_linux_dmabuf_v1"}

  # wl_shm formats: ARGB8888 and XRGB8888 (alpha is ignored: windows are opaque).
  @formats [0, 1]

  # xdg_toplevel states
  @maximized 1
  @fullscreen 2
  @resizing 3
  @activated 4

  defmodule Client do
    @moduledoc false
    # lepton: the client uses lepton_shm (no descriptors, no keymap)
    # next_server_id: for objects Photon makes (wl_data_offer)
    defstruct [:sock, :reader, buf: "", fds: [], objects: %{}, pools: %{}, lepton: false, next_server_id: 0xFF000000]
  end

  defmodule Surface do
    @moduledoc false
    defstruct pending: %{buffer: :unchanged, damage: [], frames: [], geometry: nil},
              content: nil,
              w: 0,
              h: 0,
              role: nil,
              xdg: nil,
              configured: false,
              title: nil,
              app_id: nil,
              geometry: nil,
              # subsurfaces: the parent's ID and position; children, bottom to top
              parent: nil,
              position: {0, 0},
              children: []
  end

  defmodule Win do
    @moduledoc false
    # x, y: the frame's top-left (toplevels) or the content's (popups)
    # seq: the order windows opened in (taskbars keep it)
    # fullscreen: nil, or where the window was and its size, to go back to
    defstruct [:key, :kind, :x, :y, :title_rows, :parent, :seq, maximized: nil, tile: nil, fullscreen: nil, minimized: false]
  end

  defstruct [
    :output,
    :scales,
    :socket_path,
    :listener,
    :keymap,
    :dmabuf,
    :spawn,
    :background,
    clients: %{},
    windows: [],
    serial: 0,
    pointer: {0.0, 0.0},
    pointer_focus: nil,
    keyboard_focus: nil,
    buttons: MapSet.new(),
    grab: nil,
    mods: 0,
    locked: 0,
    bound_keys: MapSet.new(),
    damage: [],
    repaint: nil,
    # (when the last repaint began, ms: schedule/1)
    last_repaint: nil,
    frame_callbacks: [],
    slow_logged: nil,
    frames: [],
    kms: true,
    place: 0,
    started: 0,
    owner: nil,
    console: false,
    wm: WM.Default,
    wm_state: nil,
    wm_sig: nil,
    wm_layers: {[], []},
    last_click: nil,
    auto_displays: false,
    # displays whose monitor was unplugged at the last look
    unplugged: [],
    # the clipboard: nil, {:client, {sock, wl_data_source}} or :lepton
    # (Lepton.Clipboard's text); the text last read from a client, and the
    # read under way ({token, source, mime})
    selection: nil,
    selection_text: nil,
    selection_fetch: nil,
    # input sources (Lepton.Keyboard's state), what is being composed
    # ({Lepton.Hangul or Lepton.Japanese, its state}; the candidates list
    # showing, and the Japanese dictionary being downloaded),
    # the accent waiting for its letter (Lepton.Accents)
    # and the keys they took (their releases go nowhere)
    kb: %{sources: ["us"], current: "us", native: true, accents: true, caps: :lock, swap_alt: false},
    compose: nil,
    ime_layer: nil,
    ime_fetching: false,
    accent: nil,
    consumed: MapSet.new(),
    # screenshots: the function that saves one taken with the keys
    # (`:screenshot`), the region being picked (%{to, start, rect}),
    # and the notifications (Lepton.Photon.Notices): those showing (newest
    # first), their boxes ([{id, layer}]), timers, who to tell when one
    # goes (%{id => pid}), the history (newest first), the last id
    shot_save: nil,
    selecting: nil,
    showing: [],
    notice_layers: [],
    notice_timers: %{},
    notice_watchers: %{},
    notice_history: [],
    notice_id: 0,
    notice_click: false,
    hide_cursor: false,
    # windows coming back after a restart (expect/2): where each goes, by app,
    # and the function that keeps the windows' places at power-off (save_session/0)
    placements: [],
    session_save: nil,
    # windows placed so: their stacking (session/1's stack), and the one to have the focus
    restored: %{},
    restore_focus: nil
  ]

  # -- API ---------------------------------------------------------------------------------

  @doc """
  Start Photon. Options:

    * `:output` - a `Lepton.Photon.Output` (required): the primary display
    * `:displays` - more displays: a list of `Output`s, or `:auto` for
      every framebuffer, including ones plugged in later (default: none)
    * `:mode` - `:extend` (default) or `:mirror` for more than one display
    * `:scales` - a file that keeps the displays' scales (`Lepton.Photon.Scales`;
      default: they aren't kept)
    * `:socket` - the socket path (required)
    * `:input` - `:evdev` to read the kernel's input devices (default: none)
    * `:spawn` - a function of options (`:command`) that opens a terminal
      (Alt+Return, and the window manager's menus)
    * `:wm` - the window manager: `"photon"` (default) or `"classic"`
      (`Lepton.Photon.WM`)
    * `:name` - register under this name
    * `:console` - take the display from the text console: stop fbcon
      drawing and mute `/dev/tty1` while Photon runs
    * `:session` - stop when this process exits (the `photon` command;
      C-c kills it)
    * `:screenshot` - a function of a PNG that saves a screenshot taken
      with the keys (`Lepton.Photon.Shot`), returning `{:ok, where}` or
      `{:error, message}` (shown as a notice); without it they say where
      to set one up
  """
  def start_link(opts), do: GenServer.start_link(__MODULE__, Keyword.put(opts, :owner, self()), name: opts[:name])
  def start(opts), do: GenServer.start(__MODULE__, Keyword.put(opts, :owner, self()), name: opts[:name])

  def stop(server), do: GenServer.stop(server)

  @doc "Inject an input event (see `Lepton.Photon.Input`)."
  def input(server, event), do: send(server, {:input, event})

  @doc "Clients, windows and the output, for `photon info`."
  def info(server), do: GenServer.call(server, :info)

  @doc """
  The frames of the last ten seconds, oldest first, for `photon stats`:
  each `%{at: ms, compose: us, write: us, pixels: n}` (`at` since
  Photon started), and the displays (`displays/1`).
  """
  def stats(server), do: GenServer.call(server, :stats)

  @doc """
  The app windows as they are (`app_id`, `display`, `x`, `y` on it,
  `width`, `height` when not maximized, `maximized`, `tile`,
  `fullscreen`, `minimized`), the order they opened in.
  """
  def session(server \\ __MODULE__), do: GenServer.call(server, :session)

  @doc """
  Windows expected back (after a restart): each a map as `session/1`
  gives; the next window of each `app_id` to open goes where its was, if
  it opens within `ttl` ms.
  """
  def expect(server \\ __MODULE__, placements, ttl \\ 180_000), do: GenServer.cast(server, {:expect, placements, ttl})

  @doc "At power-off: the desktop's app windows kept (its `:save_session` function), to come back."
  def save_session do
    case Process.whereis(__MODULE__) do
      nil -> :ok
      pid -> GenServer.call(pid, :save_session, 10_000)
    end
  catch
    :exit, _ -> :ok
  end

  @doc """
  Bring the window titled `title` forward, as clicking its taskbar
  button does (restored if minimized, raised, focused): `:ok`, or
  `:none` when no window has that title.
  """
  def activate(server, title), do: GenServer.call(server, {:activate, title})

  @doc "The composed screen as a PNG."
  def screenshot(server), do: GenServer.call(server, :screenshot, 30_000)

  @doc """
  What's on the screen now, for sharing it (`Lepton.ScreenCast`): `{w, h,
  pixels}`, 4 bytes a pixel (blue, green, red, then a byte that doesn't
  count), as iodata; what's there already, not repainted. `source` is
  `:screen`, `{:window, key}` (the window with its frame, where it is
  now, as it shows: what's over it too; nil while it's minimized or
  gone) or `{:rect, x, y, w, h}`. What's off the screen is black.
  """
  def frame(server, source \\ :screen), do: GenServer.call(server, {:frame, source}, 5_000)

  @doc """
  Let the user pick what to share in a call (`Lepton.Photon.ScreenCastPortal`):
  a click on a window takes it, a drag a region, Enter (or a click on the
  desktop) the whole screen. Returns `{:ok, :screen}`, `{:ok, {:window,
  key, title}}`, `{:ok, {:rect, x, y, w, h}}`, or `:cancel` (Esc).
  """
  def pick_share(server), do: GenServer.call(server, :pick_share, :infinity)

  @doc "A window's place on the desktop, with its frame: `{:ok, {x, y, w, h}}`, or `:error` (gone)."
  def window_rect(server, key), do: GenServer.call(server, {:window_rect, key})

  @doc """
  A screenshot of `target` as a PNG: `:screen` (the whole desktop),
  `:window` (the focused window, with its frame), `{:display, n}` or
  `{:rect, x, y, w, h}` (cut to the desktop). Returns `{:ok, png, {x, y,
  w, h}}` or `{:error, message}`.
  """
  def capture(server, target \\ :screen), do: GenServer.call(server, {:capture, target}, 30_000)

  @doc """
  Let the user pick a region with the pointer (drag; a click takes the
  window under it). Returns `{:ok, {x, y, w, h}}`, or `:cancel` (Esc).
  """
  def select(server), do: GenServer.call(server, :select, :infinity)

  @doc "Show `text` at the top right of the desktop for a few seconds (a notification without a title)."
  def notice(server, text), do: send(server, {:notify, text, [], nil})

  @doc """
  What dictation (`Lepton.Dictation`) asks of the desktop: `{:keys,
  ["ctrl+l", "enter"]}` (pressed as if typed: Photon's own keys too,
  Alt+Tab), `{:type, text}` (`:typed`, or `:copied` when no text field has
  the focus), `:windows` (`[%{key, title, focused}]`), `{:focus, key}`,
  `{:open, words}` (the app or window those words name, as the search
  finds it: `{:ok, label}` or `:none`).
  """
  def voice(server, op), do: GenServer.call(server, {:voice, op}, 10_000)

  # Keys as dictation names them: evdev codes.
  @voice_keys %{
    "ctrl" => 29, "shift" => 42, "alt" => 56, "super" => 125, "escape" => 1, "backspace" => 14, "tab" => 15, "enter" => 28,
    "space" => 57, "minus" => 12, "equal" => 13, "apostrophe" => 40, "slash" => 53, "home" => 102, "up" => 103, "pageup" => 104,
    "left" => 105, "right" => 106, "end" => 107, "down" => 108, "pagedown" => 109, "delete" => 111,
    "f1" => 59, "f2" => 60, "f3" => 61, "f4" => 62, "f5" => 63, "f6" => 64, "f7" => 65, "f8" => 66, "f9" => 67, "f10" => 68, "f11" => 87, "f12" => 88,
    "0" => 11, "1" => 2, "2" => 3, "3" => 4, "4" => 5, "5" => 6, "6" => 7, "7" => 8, "8" => 9, "9" => 10,
    "q" => 16, "w" => 17, "e" => 18, "r" => 19, "t" => 20, "y" => 21, "u" => 22, "i" => 23, "o" => 24, "p" => 25,
    "a" => 30, "s" => 31, "d" => 32, "f" => 33, "g" => 34, "h" => 35, "j" => 36, "k" => 37, "l" => 38,
    "z" => 44, "x" => 45, "c" => 46, "v" => 47, "b" => 48, "n" => 49, "m" => 50
  }

  @doc false
  # "ctrl+shift+tab": `{[modifier codes], key code}`, or nil.
  def combo(name) do
    parts = name |> String.downcase() |> String.split("+")
    codes = Enum.map(parts, &@voice_keys[&1])
    if Enum.all?(codes, & &1) and codes != [], do: {Enum.drop(codes, -1), List.last(codes)}
  end

  @doc """
  A desktop notification (`Lepton.Photon.Notices`): `summary` in bold;
  `opts` `:body`, `:app`, `:urgency` (`:low`, `:normal`, `:critical`),
  `:timeout` (ms; `-1` the default, `0` until clicked), `:replaces` (the
  id of one to update), `:notify` (a pid told `{:notice_closed, id,
  reason}` when it goes: 1 it expired, 2 clicked, 3 closed). Returns its id.
  """
  def notify(server, summary, opts \\ []), do: GenServer.call(server, {:notify, summary, opts})

  @doc "After the machine woke from sleep: draw the whole desktop again."
  def resumed(server \\ __MODULE__)
  def resumed(pid) when is_pid(pid), do: send(pid, :resumed)

  def resumed(name) do
    if pid = Process.whereis(name), do: send(pid, :resumed)
    :ok
  end

  @doc "Take notification `id` down."
  def close_notice(server, id), do: send(server, {:close_notice, id, 3})

  @doc "The notifications shown lately, newest first (at most 100)."
  def notifications(server), do: GenServer.call(server, :notifications)

  @doc "Forget the notifications shown (the history)."
  def clear_notifications(server), do: GenServer.call(server, :clear_notifications)

  @doc """
  The displays: `%{mode, displays: [%{path, name, driver, width, height,
  scale, x, y, desktop}]}` (`name`: `Output.monitor_name/2`; `desktop`:
  the size of the part of the desktop on it).
  """
  def displays(server), do: GenServer.call(server, :displays)

  @doc """
  Whether the running desktop draws every display through KMS (false
  when it isn't running). In a virtual machine, programs that redraw a
  big area every frame (video, games) keep it to 768x672 otherwise: UTM
  stopped showing bigger moving pictures written through the
  framebuffer device, and shows them through KMS.
  """
  def kms? do
    case Process.whereis(__MODULE__) do
      nil -> false
      pid -> Enum.all?(displays(pid).displays, &(&1.via == :kms))
    end
  catch
    :exit, _ -> false
  end

  @doc "Extend the desktop across the displays (`:extend`) or mirror it (`:mirror`)."
  def display_mode(server, mode) when mode in [:extend, :mirror], do: GenServer.call(server, {:display_mode, mode}, 30_000)

  @doc """
  Show the desktop on display `n` (0 the primary) at `pct` percent:
  `{:ok, displays}` (as `displays/1`) or `{:error, message}`.
  """
  def display_scale(server, n, pct), do: GenServer.call(server, {:display_scale, n, pct}, 30_000)

  @doc "Wait until everything damaged so far is on the output."
  def sync(server), do: GenServer.call(server, :sync, 10_000)

  # -- server ------------------------------------------------------------------------------

  @impl true
  def init(opts) do
    Process.flag(:trap_exit, true)
    kms = Keyword.get(opts, :kms, true)
    out = Output.open(Keyword.fetch!(opts, :output), kms: kms)
    extra =
      case opts[:displays] do
        :auto -> (Output.framebuffers() -- [out.path]) |> Enum.filter(&Output.connected?/1) |> open_displays(kms)
        list when is_list(list) -> Enum.map(list, &Output.open(&1, kms: kms))
        nil -> []
      end

    screen = [out | extra] |> Enum.map(&Scales.apply(&1, opts[:scales])) |> Screen.new(opts[:mode] || :extend) |> Screen.open()
    path = Keyword.fetch!(opts, :socket)

    case Conn.listen(path) do
      {:ok, listener} ->
        me = self()
        spawn_link(fn -> Conn.accept_loop(listener, fn sock -> send(me, {:accepted, sock}) end) end)
        if opts[:input] == :evdev, do: (Lepton.Photon.Input.start(me); Lepton.VDAgent.watch_pointer(me))
        if opts[:session], do: Process.monitor(opts[:session])

        if opts[:displays] == :auto, do: Process.send_after(self(), :displays, @display_check)
        Enum.each(extra, &Output.clear/1)

        if opts[:console] do
          Output.text_console(false)
          if tty = Lepton.TTY.whereis("/dev/tty1"), do: Lepton.TTY.mute(tty, me)
        end

        kb = Lepton.Keyboard.state()
        Lepton.Keyboard.watch(me)
        # The classic desktop's theme and wallpaper (Lepton.Look); the Pictures offered as wallpapers.
        Lepton.Photon.Theme.use(Lepton.Look.state().theme)
        Lepton.Look.watch(me)
        if opts[:pictures], do: Process.put(:lepton_pictures, opts[:pictures])
        # (the desktop's user: dictation reads their phrases)
        if opts[:user], do: Process.put(:lepton_user, opts[:user])

        st = %__MODULE__{
          output: screen,
          kms: kms,
          scales: opts[:scales],
          auto_displays: opts[:displays] == :auto,
          socket_path: path,
          listener: listener,
          keymap: keymap_file(path, Lepton.Keyboard.groups(kb.sources)),
          dmabuf: dmabuf_setup(path, opts),
          kb: kb,
          spawn: opts[:spawn],
          wm: WM.get(opts[:wm]),
          wm_state: WM.get(opts[:wm]).init(screen.width, screen.height, Screen.rects(screen)),
          pointer: middle(hd(Screen.rects(screen))),
          started: System.monotonic_time(:millisecond),
          owner: opts[:owner],
          console: opts[:console] == true,
          shot_save: opts[:screenshot],
          session_save: opts[:save_session]
        }

        st = %{st | background: st.wm.background(st.wm_state)}
        Process.send_after(self(), :wm_tick, 5000)
        Lepton.Clipboard.watch(self())
        {:ok, damage(st, {0, 0, screen.width, screen.height})}

      {:error, reason} ->
        {:stop, "cannot listen on #{path}: #{inspect(reason)}"}
    end
  end

  defp middle({x, y, w, h}), do: {x + w / 2, y + h / 2}

  # linux-dmabuf, with a GPU (opts[:gpu]: a render node's %{dev}, or false;
  # by default Lepton.GPU.render_node/0): its device and the format table
  # clients map (a file next to the socket, as the keymap is).
  defp dmabuf_setup(socket, opts) do
    case if(Keyword.has_key?(opts, :gpu), do: opts[:gpu], else: Lepton.GPU.render_node()) do
      %{dev: dev} ->
        path = socket <> ".dmabuf"
        table = Lepton.GPU.format_table()
        File.write!(path, table)
        {:ok, f} = :file.open(String.to_charlist(path), [:raw, :read, :binary])
        File.rm(path)
        %{dev: dev, table: {f, Conn.file_fd(f), byte_size(table)}}

      _ ->
        nil
    end
  end

  defp globals(%{dmabuf: nil}), do: @globals
  defp globals(_st), do: @globals ++ [@dmabuf_global]

  # The XKB keymap clients map with wl_keyboard.keymap: a file next to the socket.
  defp keymap_file(socket, groups) do
    path = socket <> ".xkb"
    text = Keymap.xkb(groups) <> <<0>>
    File.write!(path, text)
    {:ok, f} = :file.open(String.to_charlist(path), [:raw, :read, :binary])
    File.rm(path)
    {f, Conn.file_fd(f), byte_size(text)}
  end

  @impl true
  def terminate(_reason, st) do
    for {sock, _} <- st.clients, do: :socket.close(sock)
    :socket.close(st.listener)
    File.rm(st.socket_path)
    # The other displays go dark; the console comes back as it was (the TTY unmutes when we exit).
    if st.auto_displays, do: Enum.each(tl(Screen.outputs(st.output)), &Output.clear/1)
    # (a display driven through DRM shows the console's framebuffer again)
    Enum.each(Screen.outputs(st.output), &Output.close/1)
    Screen.close(st.output)
    if st.console, do: Output.text_console(true)
    :ok
  end

  @impl true
  def handle_call(:info, _from, st) do
    clients = map_size(st.clients)

    windows =
      for w <- Enum.reverse(st.windows) do
        s = surface(st, w.key)
        %{title: s.title, app_id: s.app_id, kind: w.kind, x: w.x, y: w.y, width: s.w, height: s.h, focused: w.key == st.keyboard_focus, minimized: w.minimized, maximized: w.maximized != nil, tile: w.tile, fullscreen: w.fullscreen != nil}
      end

    {:reply, %{socket: st.socket_path, clients: clients, windows: windows, output: {st.output.width, st.output.height}, pointer: st.pointer, wm: st.wm}, st}
  end

  def handle_call({:voice, op}, _from, st) do
    {reply, st} = voice_op(st, op)
    {:reply, reply, schedule(st)}
  end

  def handle_call(:stats, _from, st) do
    now = System.monotonic_time(:millisecond) - st.started
    frames = st.frames |> Enum.filter(&(&1.at > now - @stats_ms)) |> Enum.reverse()
    {:reply, %{frames: frames, seconds: min(div(@stats_ms, 1000), max(div(now, 1000), 1)), displays: displays_info(st.output)}, st}
  end

  def handle_call(:session, _from, st), do: {:reply, windows_session(st), st}

  def handle_call(:save_session, _from, %{session_save: save} = st) when is_function(save, 1) do
    save.(windows_session(st))
    {:reply, :ok, st}
  end

  def handle_call(:save_session, _from, st), do: {:reply, :ok, st}

  def handle_call({:activate, title}, _from, st) do
    case Enum.find(Enum.reverse(st.windows), &(&1.kind != :popup and match?(%{title: ^title}, surface(st, &1.key)))) do
      nil -> {:reply, :none, st}
      w -> {:reply, :ok, st |> run_actions([{:focus, w.key}]) |> repaint()}
    end
  end

  def handle_call(:screenshot, _from, st) do
    st = repaint(st)
    %{width: w, height: h} = st.output
    {:reply, Output.png(Screen.read(st.output, 0, 0, w, h), w, h), st}
  end

  def handle_call({:frame, {:window, key}}, _from, st) do
    case {window(st, key), surface(st, key)} do
      {%Win{minimized: false} = win, %Surface{} = s} ->
        {x, y, w, h} = window_rect(st, win, s)
        {:reply, {w, h, Screen.read(st.output, x, y, w, h)}, st}

      _ ->
        {:reply, nil, st}
    end
  end

  def handle_call({:window_rect, key}, _from, st) do
    case {window(st, key), surface(st, key)} do
      {%Win{} = win, %Surface{} = s} -> {:reply, {:ok, window_rect(st, win, s)}, st}
      _ -> {:reply, :error, st}
    end
  end

  def handle_call({:frame, {:rect, x, y, w, h}}, _from, st), do: {:reply, {w, h, Screen.read(st.output, x, y, w, h)}, st}

  def handle_call({:frame, :screen}, _from, st) do
    %{width: w, height: h} = st.output
    {:reply, {w, h, Screen.read(st.output, 0, 0, w, h)}, st}
  end

  def handle_call({:capture, target}, _from, st) do
    {reply, st} = capture_shot(st, target)
    {:reply, reply, st}
  end

  def handle_call(:select, from, st) do
    if st.selecting,
      do: {:reply, {:error, "a region is already being picked"}, st},
      else: {:noreply, start_selecting(st, from)}
  end

  def handle_call(:pick_share, from, st) do
    if st.selecting,
      do: {:reply, {:error, "something is already being picked"}, st},
      else: {:noreply, start_selecting(st, {:share, from})}
  end

  def handle_call(:displays, _from, st), do: {:reply, displays_info(st.output), st}

  def handle_call({:notify, summary, opts}, _from, st) do
    {st, id} = add_notice(st, summary, opts)
    {:reply, id, st}
  end

  def handle_call(:notifications, _from, st), do: {:reply, st.notice_history, st}
  def handle_call(:clear_notifications, _from, st), do: {:reply, :ok, %{st | notice_history: []}}

  def handle_call({:display_mode, mode}, _from, st) do
    st = set_screen(st, Screen.relayout(st.output, mode)) |> repaint()
    {:reply, displays_info(st.output), st}
  end

  def handle_call({:display_scale, n, pct}, _from, st) do
    with %Output{} = out <- Enum.at(Screen.outputs(st.output), n) || {:error, "no display #{n + 1}"},
         :ok <- Scales.check(out, pct) do
      Scales.save(%{out | scale: pct}, st.scales)
      st = if out.scale == pct, do: st, else: set_screen(st, Screen.rescale(st.output, n, pct)) |> repaint()
      {:reply, {:ok, displays_info(st.output)}, st}
    else
      {:error, _} = error -> {:reply, error, st}
    end
  end

  def handle_call(:sync, _from, st), do: {:reply, :ok, repaint(st)}

  @impl true
  def handle_cast({:expect, placements, ttl}, st) do
    until = System.monotonic_time(:millisecond) + ttl
    {:noreply, %{st | placements: st.placements ++ Enum.map(placements, &Map.put(&1, :until, until))}}
  end

  @impl true
  def handle_info({:accepted, sock}, st) do
    reader = Conn.start_reader(sock, self())
    {:noreply, put_in(st.clients[sock], %Client{sock: sock, reader: reader})}
  end

  def handle_info({:wl_data, sock, data, fds}, st) do
    case st.clients[sock] do
      nil ->
        Enum.each(fds, &Conn.close_fd/1)
        {:noreply, st}

      c ->
        c = %{c | buf: c.buf <> data, fds: c.fds ++ fds}
        st = put_in(st.clients[sock], c)
        {:noreply, process(st, sock)}
    end
  end

  def handle_info({:wl_closed, sock}, st), do: {:noreply, disconnect(st, sock)}

  def handle_info({:input, event}, st), do: {:noreply, handle_input(event, st)}

  def handle_info(:repaint, st), do: {:noreply, repaint(%{st | repaint: nil})}

  # Something the taskbar shows changed (dictation listening): drawn again.
  def handle_info(:wm_changed, st), do: {:noreply, schedule(st)}

  # The machine woke from sleep (Lepton.Power): the whole desktop again.
  def handle_info(:resumed, st), do: {:noreply, st |> damage({0, 0, st.output.width, st.output.height}) |> schedule()}

  def handle_info({:notice, text}, st), do: {:noreply, show_notice(st, text)}
  def handle_info({:notify, summary, opts, _}, st), do: {:noreply, add_notice(st, summary, opts) |> elem(0)}

  def handle_info({:notice_off, id, timer}, st) do
    if match?({_, ^timer}, Map.get(st.notice_timers, id)), do: {:noreply, remove_notice(st, id, 1)}, else: {:noreply, st}
  end

  def handle_info({:close_notice, id, reason}, st), do: {:noreply, remove_notice(st, id, reason)}
  def handle_info(:quit, st), do: {:stop, :normal, st}

  # The window manager's clock.
  def handle_info(:wm_tick, st) do
    Process.send_after(self(), :wm_tick, 5000)
    {:noreply, schedule(st)}
  end

  # Displays plugged in or out (a USB display adapter, the monitor on one,
  # a second virtual display). A monitor is gone when it is at two looks in
  # a row: one bad answer doesn't move every window off it.
  def handle_info(:displays, st) do
    Process.send_after(self(), :displays, @display_check)
    [primary | others] = Screen.outputs(st.output)
    found = Output.framebuffers()
    unplugged = Enum.reject(found -- [primary.path], &Output.connected?/1)
    keep = Enum.filter(others, &(&1.path in found and not (&1.path in unplugged and &1.path in st.unplugged)))
    added = open_displays((found -- unplugged) -- [primary.path | Enum.map(others, & &1.path)], st.kms) |> Enum.map(&Scales.apply(&1, st.scales))
    gone = others -- keep
    st = %{st | unplugged: unplugged}

    if added == [] and gone == [] do
      {:noreply, st}
    else
      Enum.each(gone, &Output.close/1)
      Enum.each(added, &Output.clear/1)
      for o <- added, do: Logger.info("photon: display #{o.path} (#{o.width}x#{o.height}) connected")
      for o <- gone, do: Logger.info("photon: display #{o.path} disconnected")
      {:noreply, set_screen(st, Screen.new([primary | keep ++ added], st.output.mode))}
    end
  end

  # The clipboard: a client's text, read through a named pipe (see
  # read_selection/4), goes to Lepton.Clipboard; Lepton's own new text
  # (pbcopy, tmux, the editor) becomes the clipboard Wayland programs paste.
  def handle_info({:selection_fifo, token, pid, fd}, st) do
    st =
      case st.selection_fetch do
        {^token, source, mime} -> source_event(st, source, :send, [mime, fd])
        _ -> st
      end

    send(pid, {:sent, token})
    {:noreply, st}
  end

  def handle_info({:selection_text, token, text}, st) do
    case st.selection_fetch do
      {^token, _, _} when text != "" ->
        st = %{st | selection_text: text, selection_fetch: nil}
        Lepton.Clipboard.put(text)
        {:noreply, st}

      _ ->
        {:noreply, st}
    end
  end

  def handle_info({:keyboard, kb}, st), do: {:noreply, set_keyboard(st, kb)}
  def handle_info(:ime_fetched, st), do: {:noreply, %{st | ime_fetching: false}}

  # The theme or the wallpaper changed: the desktop, the taskbar and the frames are drawn again.
  # (the wallpaper in a process of its own: a picture takes ffmpeg a moment)
  def handle_info({:look, look}, st) do
    Lepton.Photon.Theme.use(look.theme)
    me = self()
    {wm, wm_state} = {st.wm, st.wm_state}
    spawn(fn -> send(me, {:background, look.wallpaper, wm.background(wm_state)}) end)
    st = Enum.reduce(st.windows, %{st | wm_sig: nil}, fn w, st -> if w.kind == :toplevel, do: redecorate(st, w.key), else: st end)
    {:noreply, damage(st, {0, 0, st.output.width, st.output.height})}
  end

  # (the icons too: drawn on the wallpaper)
  # (one made for a wallpaper chosen since is dropped: a picture takes longer than a colour)
  def handle_info({:background, wallpaper, bg}, st) do
    if wallpaper == Lepton.Look.state().wallpaper,
      do: {:noreply, damage(%{st | background: bg, wm_sig: nil}, {0, 0, st.output.width, st.output.height})},
      else: {:noreply, st}
  end

  def handle_info({:clipboard, text}, st) do
    if text == st.selection_text,
      do: {:noreply, st},
      else: {:noreply, %{replace_selection(st, :lepton) | selection_text: nil} |> send_selection(st.keyboard_focus)}
  end

  def handle_info({:EXIT, _pid, _reason}, st), do: {:noreply, st}
  def handle_info({:DOWN, _, :process, _session, _}, st), do: {:stop, :normal, st}

  def handle_info(_msg, st), do: {:noreply, st}

  # -- requests ----------------------------------------------------------------------------

  defp process(st, sock) do
    c = st.clients[sock]

    {msgs, rest} =
      try do
        Wire.split(c.buf)
      rescue
        ArgumentError -> {:error, nil}
      end

    if msgs == :error do
      disconnect(st, sock)
    else
      st = put_in(st.clients[sock].buf, rest)
      Enum.reduce_while(msgs, st, fn msg, st ->
        st = dispatch(st, sock, msg)
        if Map.has_key?(st.clients, sock), do: {:cont, st}, else: {:halt, st}
      end)
    end
  end

  defp dispatch(st, sock, {id, opcode, payload}) do
    c = st.clients[sock]

    case c.objects[id] || if(id == 1, do: %{iface: "wl_display", version: 1, data: nil}) do
      nil ->
        protocol_error(st, sock, 1, 0, "invalid object #{id}")

      obj ->
        case Protocol.request(obj.iface, opcode) do
          nil ->
            protocol_error(st, sock, id, 1, "invalid method #{opcode} on #{obj.iface}@#{id}")

          {name, types} ->
            try do
              {args, fds} = Wire.decode(types, payload, c.fds)
              st = put_in(st.clients[sock].fds, fds)
              st = request(st, sock, id, obj, name, args)

              if Protocol.destructor?(obj.iface, name) and Map.has_key?(st.clients, sock),
                do: destroy(st, sock, id),
                else: st
            rescue
              e in ArgumentError ->
                protocol_error(st, sock, 1, 1, "#{obj.iface}.#{name}: #{Exception.message(e)}")

              # A request Photon fails on closes that client, not Photon (and every window with it).
              e ->
                Logger.warning("photon: #{obj.iface}.#{name} failed, closing the client: #{Exception.message(e)}")
                protocol_error(st, sock, 1, 1, "#{obj.iface}.#{name}: internal error")
            end
        end
    end
  end

  defp request(st, sock, _id, _obj, :sync, [cb]) do
    emit(st, sock, cb, "wl_callback", :done, [st.serial])
    emit(st, sock, 1, "wl_display", :delete_id, [cb])
    st
  end

  defp request(st, sock, _id, _obj, :get_registry, [reg]) do
    st = new_object(st, sock, reg, "wl_registry", 1)
    for {name, iface} <- globals(st), do: emit(st, sock, reg, "wl_registry", :global, [name, iface, Protocol.version(iface)])
    st
  end

  defp request(st, sock, _id, %{iface: "wl_registry"}, :bind, [name, {iface, version, new}]) do
    case List.keyfind(globals(st), name, 0) do
      {^name, ^iface} when version >= 1 ->
        if version > Protocol.version(iface) do
          protocol_error(st, sock, 1, 0, "#{iface} v#{version} is not supported (max #{Protocol.version(iface)})")
        else
          st |> new_object(sock, new, iface, version) |> bound(sock, new, iface, version)
        end

      _ ->
        protocol_error(st, sock, 1, 0, "invalid global #{name} (#{iface})")
    end
  end

  # wl_compositor
  # zwp_text_input_v3: the program says when a text field has focus
  # (enable) and Photon sends it composed text (Korean: Lepton.Hangul).
  defp request(st, sock, _id, _obj, :get_text_input, [new, _seat]) do
    st = new_object(st, sock, new, "zwp_text_input_v3", 1, %{enabled: false, pending: nil, commits: 0})

    case st.keyboard_focus do
      {^sock, sid} -> emit(st, sock, new, "zwp_text_input_v3", :enter, [sid])
      _ -> st
    end
  end

  defp request(st, sock, id, %{iface: "zwp_text_input_v3"}, op, []) when op in [:enable, :disable],
    do: update_in(st.clients[sock].objects[id].data, &(%{&1 | pending: op} |> Map.delete(:latin)))

  defp request(st, sock, id, %{iface: "zwp_text_input_v3"} = obj, :commit, []) do
    # A field enabled anew (or turned off) takes what is being composed first.
    st = if obj.data.pending && match?({^sock, _}, st.keyboard_focus), do: flush_compose(st), else: st

    update_in(st.clients[sock].objects[id].data, fn d ->
      enabled = case d.pending do :enable -> true; :disable -> false; nil -> d.enabled end
      %{d | commits: d.commits + 1, enabled: enabled, pending: nil}
    end)
  end

  # Where the text cursor is (surface coordinates): Japanese candidates go below it.
  defp request(st, sock, id, %{iface: "zwp_text_input_v3"}, :set_cursor_rectangle, [x, y, w, h]),
    do: update_in(st.clients[sock].objects[id].data, &Map.put(&1, :rect, {x, y, w, h}))

  # What the field takes: only Latin letters (the hint 0x100) means no
  # Korean or Japanese there (le's commands, in a terminal window).
  defp request(st, sock, id, %{iface: "zwp_text_input_v3"}, :set_content_type, [hint, _purpose]) do
    latin? = band(hint, 0x100) != 0
    st = if latin? && match?({^sock, _}, st.keyboard_focus), do: flush_compose(st), else: st
    update_in(st.clients[sock].objects[id].data, &Map.put(&1, :latin, latin?))
  end

  defp request(st, _sock, _id, %{iface: "zwp_text_input_v3"}, op, _args)
       when op in [:set_surrounding_text, :set_text_change_cause],
       do: st

  defp request(st, sock, _id, obj, :create_surface, [new]), do: new_object(st, sock, new, "wl_surface", obj.version, %Surface{})
  defp request(st, sock, _id, obj, :create_region, [new]), do: new_object(st, sock, new, "wl_region", obj.version, [])

  # wl_region (input and opaque regions are not used: windows are opaque rectangles)
  defp request(st, _sock, _id, %{iface: "wl_region"}, _op, _args), do: st

  # zwp_linux_dmabuf_v1: buffers a GPU drew, one plane, linear (Lepton.GPU).
  defp request(st, sock, _id, %{iface: "zwp_linux_dmabuf_v1"} = obj, :create_params, [new]),
    do: new_object(st, sock, new, "zwp_linux_buffer_params_v1", obj.version, %{planes: %{}, used: false})

  defp request(st, sock, _id, %{iface: "zwp_linux_dmabuf_v1"} = obj, op, [new | _]) when op in [:get_default_feedback, :get_surface_feedback] do
    st |> new_object(sock, new, "zwp_linux_dmabuf_feedback_v1", obj.version) |> dmabuf_feedback(sock, new)
  end

  defp request(st, sock, id, %{iface: "zwp_linux_buffer_params_v1", data: p}, :add, [fd, plane, offset, stride, hi, lo]) do
    cond do
      p.used -> Conn.close_fd(fd); protocol_error(st, sock, id, 0, "these parameters were used already")
      plane > 0 -> Conn.close_fd(fd); protocol_error(st, sock, id, 1, "plane #{plane}: only one-plane formats are taken")
      Map.has_key?(p.planes, plane) -> Conn.close_fd(fd); protocol_error(st, sock, id, 2, "plane #{plane} was set already")
      true -> put_in(st.clients[sock].objects[id].data.planes[plane], %{fd: fd, offset: offset, stride: stride, modifier: hi <<< 32 ||| lo})
    end
  end

  defp request(st, sock, id, %{iface: "zwp_linux_buffer_params_v1", data: p}, :create_immed, [new, w, h, format, _flags]) do
    case dmabuf_buffer(p, w, h, format) do
      {:ok, b} -> st |> params_used(sock, id) |> new_object(sock, new, "wl_buffer", 1, b)
      {code, why} -> protocol_error(st, sock, id, code, why)
    end
  end

  defp request(st, sock, id, %{iface: "zwp_linux_buffer_params_v1", data: p}, :create, [w, h, format, _flags]) do
    case dmabuf_buffer(p, w, h, format) do
      {:ok, b} ->
        st = params_used(st, sock, id)
        {st, bid} = server_object(st, sock, "wl_buffer", 1, b)
        emit(st, sock, id, "zwp_linux_buffer_params_v1", :created, [bid])

      {_code, why} ->
        Logger.info("photon: a GPU buffer was refused: #{why}")
        emit(st, sock, id, "zwp_linux_buffer_params_v1", :failed, [])
    end
  end

  # wl_shm
  defp request(st, sock, _id, %{iface: "wl_shm"}, :create_pool, [new, fd, size]) do
    case Conn.open_fd(fd) do
      {:ok, file} -> new_pool(st, sock, new, file, size)
      {:error, reason} -> protocol_error(st, sock, 1, 2, "wl_shm.create_pool: cannot open the pool: #{inspect(reason)}")
    end
  end

  # lepton_shm: the pool is a file in our runtime directory, which we open and remove.
  defp request(st, sock, id, %{iface: "lepton_shm"}, :create_pool, [new, path, size]) do
    path = Path.expand(path)

    with true <- Path.dirname(path) == Path.dirname(st.socket_path),
         {:ok, %File.Stat{type: :regular}} <- File.lstat(path),
         {:ok, file} <- :file.open(String.to_charlist(path), [:raw, :binary, :read]) do
      File.rm(path)
      st = put_in(st.clients[sock].lepton, true)
      new_pool(st, sock, new, file, size)
    else
      _ -> protocol_error(st, sock, id, 0, "lepton_shm.create_pool: #{path} is not a file in #{Path.dirname(st.socket_path)}")
    end
  end

  # wl_shm_pool
  defp request(st, sock, id, obj, :create_buffer, [new, offset, w, h, stride, format]) do
    pool = st.clients[sock].pools[obj.data]

    cond do
      format not in @formats ->
        protocol_error(st, sock, id, 0, "unsupported format #{format}")

      w <= 0 or h <= 0 or stride < w * 4 or offset < 0 or offset + stride * h > pool.size ->
        protocol_error(st, sock, id, 2, "invalid buffer #{w}x#{h} stride #{stride} offset #{offset} in a #{pool.size}-byte pool")

      true ->
        st = update_in(st.clients[sock].pools[obj.data].buffers, &(&1 + 1))
        new_object(st, sock, new, "wl_buffer", 1, %{pool: obj.data, offset: offset, w: w, h: h, stride: stride})
    end
  end

  defp request(st, sock, _id, obj, :resize, [size]), do: put_in(st.clients[sock].pools[obj.data].size, size)

  # wl_surface
  defp request(st, sock, id, _obj, :attach, [buffer, _x, _y]), do: update_surface(st, sock, id, &put_in(&1.pending.buffer, buffer))

  defp request(st, sock, id, %{iface: "wl_surface"}, op, [x, y, w, h]) when op in [:damage, :damage_buffer],
    do: update_surface(st, sock, id, &update_in(&1.pending.damage, fn d -> [{x, y, w, h} | d] end))

  defp request(st, sock, id, _obj, :frame, [cb]) do
    st = new_object(st, sock, cb, "wl_callback", 1)
    update_surface(st, sock, id, &update_in(&1.pending.frames, fn f -> [cb | f] end))
  end

  defp request(st, sock, id, _obj, :commit, []), do: commit(st, sock, id)

  defp request(st, _sock, _id, %{iface: "wl_surface"}, op, _args) when op in [:set_opaque_region, :set_input_region, :set_buffer_transform, :set_buffer_scale], do: st

  # wl_seat
  defp request(st, sock, _id, obj, :get_pointer, [new]), do: new_object(st, sock, new, "wl_pointer", obj.version)

  defp request(st, sock, _id, obj, :get_keyboard, [new]) do
    st = new_object(st, sock, new, "wl_keyboard", obj.version)
    {_f, fd, size} = st.keymap
    unless st.clients[sock].lepton, do: emit(st, sock, new, "wl_keyboard", :keymap, [1, fd, size])
    if obj.version >= 4, do: emit(st, sock, new, "wl_keyboard", :repeat_info, [25, 400])

    case st.keyboard_focus do
      {^sock, sid} ->
        emit(st, sock, new, "wl_keyboard", :enter, [next_serial(st), sid, ""])
        emit(st, sock, new, "wl_keyboard", :modifiers, [st.serial, st.mods, 0, st.locked, group(st)])
        bump(st)

      _ ->
        st
    end
  end

  defp request(st, sock, _id, obj, :get_touch, [new]), do: new_object(st, sock, new, "wl_touch", obj.version)
  defp request(st, _sock, _id, %{iface: "wl_pointer"}, :set_cursor, _args), do: st
  defp request(st, _sock, _id, _obj, :release, []), do: st

  # xdg_wm_base
  defp request(st, sock, _id, _obj, :create_positioner, [new]), do: new_object(st, sock, new, "xdg_positioner", 1, %{size: {1, 1}, anchor_rect: {0, 0, 1, 1}, anchor: 0, gravity: 0, offset: {0, 0}, adjust: 0})

  defp request(st, sock, _id, _obj, :get_xdg_surface, [new, sid]) do
    case surface(st, {sock, sid}) do
      %Surface{role: nil, content: nil} ->
        st = new_object(st, sock, new, "xdg_surface", 1, %{surface: sid})
        update_surface(st, sock, sid, &%{&1 | xdg: new})

      %Surface{} ->
        protocol_error(st, sock, new, 2, "wl_surface@#{sid} already has a role or a buffer")
    end
  end

  defp request(st, _sock, _id, _obj, :pong, _), do: st

  # xdg_positioner
  defp request(st, sock, id, %{iface: "xdg_positioner"}, op, args) do
    {key, value} =
      case {op, args} do
        {:set_size, [w, h]} -> {:size, {w, h}}
        {:set_anchor_rect, [x, y, w, h]} -> {:anchor_rect, {x, y, w, h}}
        {:set_anchor, [a]} -> {:anchor, a}
        {:set_gravity, [g]} -> {:gravity, g}
        {:set_offset, [x, y]} -> {:offset, {x, y}}
        {:set_constraint_adjustment, [a]} -> {:adjust, a}
        {_, _} -> {:ignored, nil}
      end

    update_in(st.clients[sock].objects[id].data, &Map.put(&1, key, value))
  end

  # xdg_surface
  defp request(st, sock, id, obj, :get_toplevel, [new]) do
    st = new_object(st, sock, new, "xdg_toplevel", 1, %{xdg: id, surface: obj.data.surface})
    update_surface(st, sock, obj.data.surface, &%{&1 | role: {:toplevel, new}})
  end

  defp request(st, sock, id, obj, :get_popup, [new, parent, positioner]) do
    pos = st.clients[sock].objects[positioner].data
    parent_sid = parent && st.clients[sock].objects[parent] && st.clients[sock].objects[parent].data.surface
    st = new_object(st, sock, new, "xdg_popup", 1, %{xdg: id, surface: obj.data.surface})
    update_surface(st, sock, obj.data.surface, &%{&1 | role: {:popup, new, parent_sid, pos}})
  end

  defp request(st, sock, _id, obj, :set_window_geometry, [x, y, w, h]),
    do: update_surface(st, sock, obj.data.surface, &put_in(&1.pending.geometry, {x, y, w, h}))

  defp request(st, _sock, _id, _obj, :ack_configure, [_serial]), do: st

  # xdg_toplevel
  defp request(st, sock, _id, obj, :set_title, [title]) do
    st = update_surface(st, sock, obj.data.surface, &%{&1 | title: title})
    redecorate(st, {sock, obj.data.surface})
  end

  defp request(st, sock, _id, obj, :set_app_id, [app_id]), do: update_surface(st, sock, obj.data.surface, &%{&1 | app_id: app_id})

  defp request(st, sock, _id, obj, :move, [_seat, _serial]) do
    key = {sock, obj.data.surface}

    case {window(st, key), st.buttons != MapSet.new()} do
      {%Win{} = w, true} ->
        {px, py} = st.pointer
        %{st | grab: {:move, key, px - w.x, py - w.y}}

      _ ->
        st
    end
  end

  defp request(st, sock, _id, obj, :resize, [_seat, _serial, _edges]) do
    if st.buttons != MapSet.new(), do: start_resize(st, {sock, obj.data.surface}), else: st
  end

  defp request(st, sock, _id, obj, :set_maximized, []), do: maximize(st, {sock, obj.data.surface}, true)
  defp request(st, sock, _id, obj, :unset_maximized, []), do: maximize(st, {sock, obj.data.surface}, false)
  defp request(st, sock, _id, obj, :set_fullscreen, [_output]), do: fullscreen(st, {sock, obj.data.surface}, true)
  defp request(st, sock, _id, obj, :unset_fullscreen, []), do: fullscreen(st, {sock, obj.data.surface}, false)

  defp request(st, _sock, _id, %{iface: "xdg_toplevel"}, op, _args) when op in [:set_parent, :show_window_menu, :set_max_size, :set_min_size, :set_minimized], do: st
  defp request(st, _sock, _id, %{iface: "xdg_popup"}, :grab, _args), do: st

  # wl_subcompositor: a surface becomes part of another's window.
  defp request(st, sock, _id, _obj, :get_subsurface, [new, sid, parent]) do
    cond do
      sid == parent or surface(st, {sock, sid}) == nil or surface(st, {sock, parent}) == nil ->
        protocol_error(st, sock, new, 0, "wl_subcompositor.get_subsurface: bad surface or parent")

      surface(st, {sock, sid}).role != nil ->
        protocol_error(st, sock, new, 0, "wl_surface@#{sid} already has a role")

      true ->
        st = new_object(st, sock, new, "wl_subsurface", 1, %{surface: sid, parent: parent})
        st = update_surface(st, sock, sid, &%{&1 | role: {:subsurface, new}, parent: parent})
        update_surface(st, sock, parent, &%{&1 | children: &1.children ++ [sid]})
    end
  end

  # wl_subsurface (state applies at once: Photon has no synchronized mode)
  defp request(st, sock, _id, obj, :set_position, [x, y]) do
    st = damage_tree(st, sock, obj.data.surface)
    update_surface(st, sock, obj.data.surface, &%{&1 | position: {x, y}}) |> damage_tree(sock, obj.data.surface)
  end

  defp request(st, sock, _id, obj, op, [sibling]) when op in [:place_above, :place_below] do
    %{surface: sid, parent: parent} = obj.data

    st =
      update_surface(st, sock, parent, fn p ->
        rest = List.delete(p.children, sid)

        children =
          case {op, Enum.find_index(rest, &(&1 == sibling))} do
            # Relative to the parent: just above it (bottom of the children) or below (not drawn under it: also the bottom).
            {_, nil} -> [sid | rest]
            {:place_above, i} -> List.insert_at(rest, i + 1, sid)
            {:place_below, i} -> List.insert_at(rest, i, sid)
          end

        %{p | children: children}
      end)

    damage_tree(st, sock, sid)
  end

  defp request(st, _sock, _id, %{iface: "wl_subsurface"}, op, []) when op in [:set_sync, :set_desync], do: st

  # wl_data_device_manager: drag and drop, between windows and within one
  # (Firefox moves its tabs this way). No clipboard yet.
  defp request(st, sock, _id, obj, :create_data_source, [new]), do: new_object(st, sock, new, "wl_data_source", obj.version, %{mimes: [], actions: 0})
  defp request(st, sock, _id, obj, :get_data_device, [new, _seat]) do
    st = new_object(st, sock, new, "wl_data_device", obj.version)
    if match?({^sock, _}, st.keyboard_focus), do: send_selection(st, st.keyboard_focus), else: st
  end

  defp request(st, sock, id, %{iface: "wl_data_source"} = obj, :offer, [mime]), do: put_in(st.clients[sock].objects[id].data, %{obj.data | mimes: obj.data.mimes ++ [mime]})
  defp request(st, sock, id, %{iface: "wl_data_source"} = obj, :set_actions, [actions]), do: put_in(st.clients[sock].objects[id].data, %{obj.data | actions: actions})
  defp request(st, sock, _id, %{iface: "wl_data_device"}, :set_selection, [source, _serial]) do
    cond do
      source != nil -> st |> replace_selection({:client, {sock, source}}) |> read_selection({sock, source}) |> send_selection(st.keyboard_focus)
      match?({:client, {^sock, _}}, st.selection) -> st |> replace_selection(nil) |> send_selection(st.keyboard_focus)
      true -> st
    end
  end

  defp request(st, sock, _id, %{iface: "wl_data_device"}, :start_drag, [source, _origin, icon, _serial]) do
    if st.buttons != MapSet.new() and st.grab == nil do
      drag = %{client: sock, source: source && {sock, source}, icon: icon && {sock, icon}, target: nil}
      %{leave_pointer(st) | grab: {:drag, drag}} |> drag_motion()
    else
      # (no button is held: there's nothing to drag with)
      source_event(st, source && {sock, source}, :cancelled, [])
    end
  end

  defp request(st, sock, id, %{iface: "wl_data_offer"} = obj, :accept, [_serial, mime]) do
    st = put_in(st.clients[sock].objects[id].data, %{obj.data | accepted: mime})
    source_event(st, obj.data.source, :target, [mime])
  end

  defp request(st, _sock, _id, %{iface: "wl_data_offer", data: %{source: :lepton}}, :receive, [_mime, fd]) do
    text = Lepton.Clipboard.get()

    spawn(fn ->
      with {:ok, f} <- Conn.open_fd(fd, [:write]) do
        :file.write(f, text)
        :file.close(f)
      end
    end)

    st
  end

  defp request(st, _sock, _id, %{iface: "wl_data_offer"} = obj, :receive, [mime, fd]) do
    # The data goes from the source's client to the descriptor directly.
    st = source_event(st, obj.data.source, :send, [mime, fd])
    Conn.close_fd(fd)
    st
  end

  defp request(st, sock, id, %{iface: "wl_data_offer"} = obj, :set_actions, [actions, preferred]) do
    both = band(actions, obj.data.source_actions)
    action = if band(both, preferred) != 0, do: preferred, else: band(both, -both)
    st = put_in(st.clients[sock].objects[id].data, %{obj.data | action: action})
    emit(st, sock, id, "wl_data_offer", :action, [action])
    source_event(st, obj.data.source, :action, [action])
  end

  defp request(st, _sock, _id, %{iface: "wl_data_offer"} = obj, :finish, []), do: source_event(st, obj.data.source, :dnd_finished, [])
  defp request(st, _sock, _id, %{iface: "wl_data_offer"}, :destroy, []), do: st

  # Decorations are always Photon's ("server", mode 2), whatever a client asks.
  defp request(st, sock, _id, _obj, :create, [new, _surface]) do
    st = new_object(st, sock, new, "org_kde_kwin_server_decoration", 1)
    emit(st, sock, new, "org_kde_kwin_server_decoration", :mode, [2])
  end

  defp request(st, sock, id, _obj, :request_mode, [_mode]), do: emit(st, sock, id, "org_kde_kwin_server_decoration", :mode, [2])

  # destructors: the object goes in destroy/3
  defp request(st, _sock, _id, _obj, :destroy, []), do: st

  defp request(st, sock, id, obj, name, _args), do: protocol_error(st, sock, id, 1, "#{obj.iface}.#{name} is not implemented")

  # Initial events after binding a global.
  defp bound(st, sock, id, "wl_shm", _v) do
    for f <- @formats, do: emit(st, sock, id, "wl_shm", :format, [f])
    st
  end

  defp bound(st, sock, id, "wl_seat", v) do
    emit(st, sock, id, "wl_seat", :capabilities, [3])
    if v >= 2, do: emit(st, sock, id, "wl_seat", :name, ["seat0"])
    st
  end

  defp bound(st, sock, id, "wl_output", v) do
    %{width: w, height: h} = st.output
    emit(st, sock, id, "wl_output", :geometry, [0, 0, round(w / 3.78), round(h / 3.78), 0, "Lepton", "Photon display", 0])
    emit(st, sock, id, "wl_output", :mode, [3, w, h, 60_000])

    if v >= 2 do
      emit(st, sock, id, "wl_output", :scale, [1])
      emit(st, sock, id, "wl_output", :done, [])
    end

    st
  end

  defp bound(st, sock, id, "org_kde_kwin_server_decoration_manager", _v), do: emit(st, sock, id, "org_kde_kwin_server_decoration_manager", :default_mode, [2])
  # (before version 4: the formats as events, not a table)
  defp bound(st, sock, id, "zwp_linux_dmabuf_v1", v) when v < 4 do
    Enum.reduce(Lepton.GPU.formats(), st, fn {f, m}, st ->
      if v >= 3,
        do: emit(st, sock, id, "zwp_linux_dmabuf_v1", :modifier, [f, m >>> 32, m &&& 0xFFFFFFFF]),
        else: emit(st, sock, id, "zwp_linux_dmabuf_v1", :format, [f])
    end)
  end

  defp bound(st, _sock, _id, _iface, _v), do: st

  # The GPU, and the formats Photon takes from it: one tranche, all of them.
  defp dmabuf_feedback(st, sock, id) do
    %{dev: dev, table: {_f, fd, size}} = st.dmabuf
    dev = Lepton.GPU.dev_array(dev)
    indices = for i <- 0..(length(Lepton.GPU.formats()) - 1), into: <<>>, do: <<i::native-16>>
    fb = "zwp_linux_dmabuf_feedback_v1"

    st
    |> emit(sock, id, fb, :format_table, [fd, size])
    |> emit(sock, id, fb, :main_device, [dev])
    |> emit(sock, id, fb, :tranche_target_device, [dev])
    |> emit(sock, id, fb, :tranche_flags, [0])
    |> emit(sock, id, fb, :tranche_formats, [indices])
    |> emit(sock, id, fb, :tranche_done, [])
    |> emit(sock, id, fb, :done, [])
  end

  # A wl_buffer's data from linux-dmabuf parameters: {:ok, data} or {error, why}.
  defp dmabuf_buffer(%{used: true}, _w, _h, _format), do: {0, "these parameters were used already"}

  defp dmabuf_buffer(%{planes: %{0 => pl} = planes}, w, h, format) when map_size(planes) == 1 do
    case Lepton.GPU.check(format, pl.modifier, w, h, pl.offset, pl.stride, Lepton.GPU.size(pl.fd)) do
      :ok -> {:ok, %{dmabuf: pl.fd, offset: pl.offset, stride: pl.stride, w: w, h: h}}
      error -> error
    end
  end

  defp dmabuf_buffer(_p, _w, _h, _format), do: {3, "no plane was added"}

  # The plane's descriptor now belongs to the buffer.
  defp params_used(st, sock, id), do: put_in(st.clients[sock].objects[id].data, %{planes: %{}, used: true})

  defp new_pool(st, sock, id, file, size) do
    ref = make_ref()
    st = put_in(st.clients[sock].pools[ref], %{file: file, size: size, buffers: 0, alive: true})
    new_object(st, sock, id, "wl_shm_pool", 1, ref)
  end

  # -- objects -----------------------------------------------------------------------------

  # An object Photon makes for a client (IDs from 0xFF000000 up).
  defp server_object(st, sock, iface, version, data) do
    id = st.clients[sock].next_server_id
    st = update_in(st.clients[sock], &%{&1 | next_server_id: id + 1, objects: Map.put(&1.objects, id, %{iface: iface, version: version, data: data})})
    {st, id}
  end

  defp new_object(st, sock, id, iface, version, data \\ nil) do
    cond do
      id == 0 or id >= 0xFF000000 -> protocol_error(st, sock, 1, 0, "invalid new id #{id}")
      Map.has_key?(st.clients[sock].objects, id) -> protocol_error(st, sock, 1, 0, "id #{id} already in use")
      true -> put_in(st.clients[sock].objects[id], %{iface: iface, version: version, data: data})
    end
  end

  defp destroy(st, sock, id) do
    obj = st.clients[sock].objects[id]
    st = release_object(st, sock, id, obj)
    st = update_in(st.clients[sock].objects, &Map.delete(&1, id))
    # (the IDs of objects Photon made aren't the client's to reuse)
    if id < 0xFF000000, do: emit(st, sock, 1, "wl_display", :delete_id, [id])
    st
  end

  defp release_object(st, sock, _id, %{iface: "wl_shm_pool", data: ref}) do
    st = put_in(st.clients[sock].pools[ref].alive, false)
    maybe_close_pool(st, sock, ref)
  end

  defp release_object(st, _sock, _id, %{iface: "wl_buffer", data: %{dmabuf: fd}}) do
    Conn.close_fd(fd)
    st
  end

  defp release_object(st, _sock, _id, %{iface: "zwp_linux_buffer_params_v1", data: %{planes: planes}}) do
    for {_, pl} <- planes, do: Conn.close_fd(pl.fd)
    st
  end

  defp release_object(st, sock, _id, %{iface: "wl_buffer", data: %{pool: ref}}) do
    st = update_in(st.clients[sock].pools[ref].buffers, &(&1 - 1))
    maybe_close_pool(st, sock, ref)
  end

  defp release_object(st, sock, id, %{iface: "wl_surface"}) do
    st = damage_tree(st, sock, id) |> detach_subsurface(sock, id)
    # Its subsurfaces lose their parent (and stop being drawn).
    st = Enum.reduce(surface(st, {sock, id}).children, st, fn child, st -> update_surface(st, sock, child, &%{&1 | parent: nil}) end)
    unmap(st, {sock, id})
  end

  defp release_object(st, sock, _id, %{iface: "wl_subsurface", data: %{surface: sid}}) do
    st = damage_tree(st, sock, sid) |> detach_subsurface(sock, sid)
    update_surface(st, sock, sid, &%{&1 | role: nil, parent: nil, position: {0, 0}})
  end
  defp release_object(st, sock, _id, %{iface: "xdg_toplevel", data: %{surface: sid}}), do: unmap(st, {sock, sid}) |> clear_role(sock, sid)
  defp release_object(st, sock, _id, %{iface: "xdg_popup", data: %{surface: sid}}), do: unmap(st, {sock, sid}) |> clear_role(sock, sid)
  defp release_object(st, sock, id, %{iface: "wl_data_source"}) do
    st = if st.selection == {:client, {sock, id}}, do: %{st | selection: nil} |> send_selection(st.keyboard_focus), else: st

    case st.grab do
      {:drag, %{source: {^sock, ^id}}} -> %{drag_leave(st) | grab: nil} |> pointer_motion()
      _ -> st
    end
  end

  defp release_object(st, _sock, _id, _obj), do: st

  defp clear_role(st, sock, sid), do: update_surface(st, sock, sid, &%{&1 | role: nil, configured: false, content: nil})

  defp detach_subsurface(st, sock, sid) do
    case surface(st, {sock, sid}) do
      %Surface{parent: parent} when parent != nil -> update_surface(st, sock, parent, &%{&1 | children: List.delete(&1.children, sid)})
      _ -> st
    end
  end

  # The window a surface belongs to, and the surface's offset in it: `{root_sid, {dx, dy}}`.
  defp root(st, sock, sid, {dx, dy} \\ {0, 0}, depth \\ 0) do
    case surface(st, {sock, sid}) do
      %Surface{parent: parent, position: {x, y}} when parent != nil and depth < 32 -> root(st, sock, parent, {dx + x, dy + y}, depth + 1)
      _ -> {sid, {dx, dy}}
    end
  end

  # Damage everything a surface (and its subsurfaces) covers in its window.
  defp damage_tree(st, sock, sid) do
    case surface(st, {sock, sid}) do
      %Surface{} = s ->
        {root_sid, {dx, dy}} = root(st, sock, sid)
        st = if root_sid != sid, do: damage_content(st, {sock, root_sid}, {dx, dy, s.w, s.h}), else: damage_window(st, {sock, sid})
        Enum.reduce(s.children, st, &damage_tree(&2, sock, &1))

      nil ->
        st
    end
  end

  defp maybe_close_pool(st, sock, ref) do
    case st.clients[sock].pools[ref] do
      %{alive: false, buffers: n, file: f} when n <= 0 ->
        :file.close(f)
        update_in(st.clients[sock].pools, &Map.delete(&1, ref))

      _ ->
        st
    end
  end

  defp surface(st, {sock, sid}) do
    with %Client{objects: objs} <- st.clients[sock], %{data: %Surface{} = s} <- objs[sid], do: s, else: (_ -> nil)
  end

  defp update_surface(st, sock, sid, fun) do
    case st.clients[sock] && st.clients[sock].objects[sid] do
      %{data: %Surface{}} -> update_in(st.clients[sock].objects[sid].data, fun)
      _ -> st
    end
  end

  defp window(st, key), do: Enum.find(st.windows, &(&1.key == key))

  # -- commit ------------------------------------------------------------------------------

  defp commit(st, sock, sid) do
    key = {sock, sid}
    old = surface(st, key)
    p = old.pending
    {st, s, area} = apply_buffer(st, sock, old, p)
    {s, area} = if p.geometry && p.geometry != s.geometry, do: {%{s | geometry: p.geometry}, :all}, else: {s, area}
    s = %{s | pending: %{buffer: :unchanged, damage: [], frames: [], geometry: nil}}

    # A frame that changes size is damaged before and after.
    st = if area == :all, do: damage_window(st, key), else: st
    st = put_in(st.clients[sock].objects[sid].data, s)
    st = %{st | frame_callbacks: Enum.map(Enum.reverse(p.frames), &{sock, &1}) ++ st.frame_callbacks}

    st =
      case {area, root(st, sock, sid)} do
        {nil, _} -> st
        {:all, {^sid, _}} -> st |> redecorate(key) |> keep_in_work_area(key) |> damage_window(key)
        {rects, {^sid, _}} when is_list(rects) -> Enum.reduce(rects, st, &damage_content(&2, key, &1))
        {rects, {root_sid, {dx, dy}}} when is_list(rects) -> Enum.reduce(rects, st, fn {x, y, w, h}, st -> damage_content(st, {sock, root_sid}, {dx + x, dy + y, w, h}) end)
        # A subsurface: damage its part of the window (all of it when its size changed).
        {:all, {root_sid, {dx, dy}}} -> damage_content(st, {sock, root_sid}, {dx, dy, max(s.w, old.w), max(s.h, old.h)})
      end

    st = role_commit(st, sock, sid, s)
    if p.frames != [], do: schedule(st), else: st
  end

  # Copies the attached buffer's pixels (the damaged rows) and releases it.
  # Returns `{st, surface, damaged}` with damaged :all, a rectangle or nil.
  defp apply_buffer(st, _sock, s, %{buffer: :unchanged}), do: {st, s, nil}
  defp apply_buffer(st, _sock, s, %{buffer: nil}), do: {st, %{s | content: nil, w: 0, h: 0}, :all}

  defp apply_buffer(st, sock, s, %{buffer: bid, damage: damage}) do
    c = st.clients[sock]

    case c.objects[bid] do
      %{iface: "wl_buffer", data: b} ->
        resized = s.content == nil or b.w != s.w or b.h != s.h

        {y0, y1} =
          if resized or damage == [] do
            {0, b.h}
          else
            ys = Enum.flat_map(damage, fn {_x, y, _w, h} -> [max(y, 0), min(y + h, b.h)] end)
            {Enum.min(ys), max(Enum.max(ys), Enum.min(ys))}
          end

        content =
          if y1 > y0 do
            # (a pool the client made smaller reads short, or not at all: black)
            data = buffer_rows(c, b, y0, y1)

            data = pad_to(data, (y1 - y0) * b.stride)
            stride = b.stride
            rows = if stride == b.w * 4, do: data, else: (for <<row::binary-size(^stride) <- data>>, into: <<>>, do: binary_part(row, 0, b.w * 4))

            if resized, do: rows, else: binary_part(s.content, 0, y0 * b.w * 4) <> rows <> binary_part(s.content, y1 * b.w * 4, (b.h - y1) * b.w * 4)
          else
            s.content
          end

        emit(st, sock, bid, "wl_buffer", :release, [])
        {st, %{s | content: content, w: b.w, h: b.h}, if(resized, do: :all, else: damaged_areas(damage, b.w, b.h, y0, y1))}

      _ ->
        {st, s, nil}
    end
  end

  # Rows y0..y1 of a buffer: from its shm pool, or a GPU's dma-buf (mapped).
  defp buffer_rows(_c, %{dmabuf: fd} = b, y0, y1) do
    case Lepton.GPU.read(fd, b.offset, b.stride, b.h, y0, y1) do
      {:ok, data} -> data
      _ -> ""
    end
  end

  defp buffer_rows(c, b, y0, y1) do
    case :file.pread(c.pools[b.pool].file, b.offset + y0 * b.stride, (y1 - y0) * b.stride) do
      {:ok, data} -> data
      _ -> ""
    end
  end

  # The parts of the surface its damage covers, each rectangle on its own
  # (a video in the middle of a full screen and its bar at the bottom are
  # two, not the whole width from one to the other: UTM's display stopped
  # showing a moving area that big). No damage given: all the rows read.
  defp damaged_areas([], w, _h, y0, y1), do: [{0, y0, w, y1 - y0}]

  defp damaged_areas(damage, w, h, _y0, _y1) do
    for {x, y, dw, dh} <- damage,
        x0 = x |> max(0) |> min(w),
        x1 = (x + dw) |> max(0) |> min(w),
        ya = y |> max(0) |> min(h),
        yb = (y + dh) |> max(0) |> min(h),
        x1 > x0 and yb > ya,
        do: {x0, ya, x1 - x0, yb - ya}
  end

  defp pad_to(data, n) when byte_size(data) >= n, do: data
  defp pad_to(data, n), do: data <> :binary.copy(<<0>>, n - byte_size(data))

  defp role_commit(st, sock, sid, s) do
    key = {sock, sid}

    case s.role do
      {kind, role_id, _, _} when kind == :popup -> xdg_commit(st, sock, key, s, :popup, role_id)
      {:toplevel, role_id} -> xdg_commit(st, sock, key, s, :toplevel, role_id)
      _ -> st
    end
  end

  defp xdg_commit(st, sock, key, s, kind, role_id) do
    cond do
      not s.configured ->
        st = update_surface(st, sock, elem(key, 1), &%{&1 | configured: true})

        if kind == :toplevel do
          configure(st, key, 0, 0, [@activated])
        else
          {_, _, _, pos} = s.role
          {w, h} = pos.size
          {x, y} = place_popup(st, sock, s.role, w, h)
          emit(st, sock, role_id, "xdg_popup", :configure, [x, y, w, h])
          emit(st, sock, s.xdg, "xdg_surface", :configure, [next_serial(st)])
          bump(st)
        end

      s.content != nil and window(st, key) == nil ->
        map_window(st, key, kind)

      s.content == nil and window(st, key) != nil ->
        unmap(st, key)

      true ->
        # Geometry or size changes move the frame's edges.
        st
    end
  end

  defp configure(st, {sock, _sid} = key, w, h, states) do
    s = surface(st, key)
    {:toplevel, top} = s.role
    emit(st, sock, top, "xdg_toplevel", :configure, [w, h, for(x <- states, into: <<>>, do: <<x::native-32>>)])
    emit(st, sock, s.xdg, "xdg_surface", :configure, [next_serial(st)])
    bump(st)
  end

  defp map_window(st, key, :toplevel), do: st |> map_toplevel(key) |> place_expected(key)

  defp map_window(st, key, :popup), do: map_popup(st, key)

  defp map_toplevel(st, key) do
    s = surface(st, key)
    {cw, ch} = content_size(s)
    {fw, fh} = st.wm.frame_size(cw, ch)
    {ax, ay, aw, ah} = display_area(st, {0, 0})
    n = st.place
    x = ax + max(div(aw - fw, 2) + rem(n, 8) * 32, 0)
    y = ay + max(div(ah - fh, 2) + rem(n, 8) * 32, 0)
    win = %Win{key: key, kind: :toplevel, x: x, y: y, seq: n}
    st = %{st | windows: st.windows ++ [win], place: n + 1}
    # (the cascade must not push it past the work area's edge)
    st = st |> keep_in_work_area(key) |> focus(key) |> redecorate(key) |> damage_window(key)

    # A window bigger than the work area is asked to fit it.
    if fw > aw or fh > ah do
      {bw, bh} = st.wm.frame_size(0, 0)
      st = put_window(st, %{win | x: ax, y: ay})
      configure(st, key, min(cw, aw - bw), min(ch, ah - bh), [@activated])
    else
      st
    end
  end

  # -- windows that come back ----------------------------------------------------------------

  # The app windows (toplevels) as they are, for coming back after a
  # restart: the app, the display (its device) and where on it the
  # window is when neither maximized nor fullscreen (what it goes back
  # to), and whether it is maximized (tiled), fullscreen or minimized.
  # In the order they opened.
  defp windows_session(st) do
    # (bottom to top: the window on top of each display is the one you see)
    stack = st.windows |> Enum.filter(&(&1.kind == :toplevel)) |> Enum.with_index() |> Map.new(fn {w, i} -> {w.key, i} end)

    for w <- Enum.sort_by(st.windows, & &1.seq), w.kind == :toplevel, s = surface(st, w.key), s != nil, s.app_id do
      {cw, ch} = content_size(s)

      {nx, ny, nw, nh} =
        cond do
          w.maximized -> w.maximized
          w.fullscreen -> w.fullscreen
          true -> {w.x, w.y, cw, ch}
        end

      d = display_at(st, {w.x + 40, w.y + 8})
      {dx, dy, _, _} = d.rect
      %{app_id: s.app_id, title: s.title, display: d.out.path, x: nx - dx, y: ny - dy, width: nw, height: nh, maximized: w.maximized != nil, tile: w.tile, fullscreen: w.fullscreen != nil, minimized: w.minimized, stack: stack[w.key], focused: w.key == st.keyboard_focus}
    end
  end

  defp display_at(st, {x, y}) do
    ds = st.output.displays
    Enum.find(ds, fn %{rect: {dx, dy, dw, dh}} -> x >= dx and x < dx + dw and y >= dy and y < dy + dh end) || hd(ds)
  end

  # A new window of an app expected back (expect/2) goes where it was:
  # on the same display if it's there (else the primary), at its place
  # and size, maximized, fullscreen or minimized as it was.
  defp place_expected(st, key) do
    now = System.monotonic_time(:millisecond)
    pending = Enum.filter(st.placements, &(&1.until > now))
    app = surface(st, key) && surface(st, key).app_id

    case app && Enum.find_index(pending, &(&1.app_id == app)) do
      nil -> %{st | placements: pending}
      i -> place(%{st | placements: List.delete_at(pending, i)}, key, Enum.at(pending, i))
    end
  end

  defp place(st, key, p) do
    w = window(st, key)

    {dx, dy, _, _} =
      case Enum.find(st.output.displays, &(&1.out.path == p.display)) do
        %{rect: r} -> r
        nil -> hd(st.output.displays).rect
      end

    st = damage_window(st, key) |> put_window(%{w | x: dx + p.x, y: dy + p.y})
    w = window(st, key)

    st =
      if p.maximized do
        # (its place and size before, to go back to)
        {ax, ay, _, _} = tile_rect(display_area(st, w), p.tile)
        st |> put_window(%{w | maximized: {w.x, w.y, p.width, p.height}, tile: p.tile, x: ax, y: ay}) |> reconfigure(key) |> redecorate(key)
      else
        st |> keep_in_work_area(key) |> configure(key, p.width, p.height, [@activated]) |> redecorate(key)
      end

    st =
      if p.fullscreen do
        st = fullscreen(st, key, true)
        w = window(st, key)
        if p.maximized, do: st, else: put_window(st, %{w | fullscreen: {dx + p.x, dy + p.y, p.width, p.height}})
      else
        st
      end

    st = st |> restack(key, p[:stack]) |> refocus(key, p[:focused] == true)
    st = if p.minimized, do: minimize(st, key), else: st
    damage_window(st, key)
  end

  # A window that comes back goes under those back already that were
  # above it (so each display's top window is the one it was).
  defp restack(st, _key, nil), do: st

  defp restack(st, key, stack) do
    st = %{st | restored: st.restored |> Map.filter(fn {k, _} -> window(st, k) end) |> Map.put(key, stack)}
    win = window(st, key)
    rest = List.delete(st.windows, win)

    case Enum.find_index(rest, &(&1.kind == :toplevel and Map.get(st.restored, &1.key, -1) > stack)) do
      nil -> st
      i -> %{st | windows: List.insert_at(rest, i, win)}
    end
  end

  # The window that had the focus has it again, once it's back (a later
  # one opening doesn't take it).
  defp refocus(st, key, focused?) do
    st = if focused?, do: %{st | restore_focus: key}, else: st

    case st.restore_focus && window(st, st.restore_focus) do
      %Win{} -> focus(st, st.restore_focus)
      _ -> st
    end
  end

  defp map_popup(st, key) do
    s = surface(st, key)
    {:popup, _, parent, _pos} = s.role
    {cw, ch} = content_size(s)

    {x, y} =
      case window(st, {elem(key, 0), parent}) do
        nil ->
          {0, 0}

        pw ->
          {ox, oy} = content_origin(st, pw)
          {dx, dy} = place_popup(st, elem(key, 0), s.role, cw, ch)
          {ox + dx, oy + dy}
      end

    win = %Win{key: key, kind: :popup, x: x, y: y, parent: parent}
    damage_window(%{st | windows: st.windows ++ [win]}, key)
  end

  # Where a popup goes, relative to its parent's content: where the
  # positioner says, then, when that leaves the display's work area (a
  # menu opened near the right or bottom edge), flipped to the other
  # side or slid back onto it, as the positioner allows (Firefox's menus
  # allow both): xdg_positioner's constraint adjustment.
  @slide_x 1
  @slide_y 2
  @flip_x 4
  @flip_y 8

  defp place_popup(st, sock, {:popup, _, parent, pos}, w, h) do
    {x, y} = popup_position(pos, w, h)

    with adjust when adjust > 0 <- Map.get(pos, :adjust, 0),
         %Win{} = pw <- window(st, {sock, parent}) do
      {ox, oy} = content_origin(st, pw)
      {rx, ry, rw, rh} = pos.anchor_rect
      area = display_area(st, {ox + rx + div(rw, 2), oy + ry + div(rh, 2)})
      x = constrain(x, ox, w, area, :x, adjust, fn -> elem(popup_position(flip(pos, :x), w, h), 0) end)
      y = constrain(y, oy, h, area, :y, adjust, fn -> elem(popup_position(flip(pos, :y), w, h), 1) end)
      {x, y}
    else
      _ -> {x, y}
    end
  end

  defp place_popup(_st, _sock, _role, _w, _h), do: {0, 0}

  # One axis: `v` (relative to the parent's origin `o`), `size` long, in
  # the area's span; flipped when that fits better, else slid in.
  defp constrain(v, o, size, {ax, ay, aw, ah}, axis, adjust, flipped) do
    {lo, len, flip_bit, slide_bit} = if axis == :x, do: {ax, aw, @flip_x, @slide_x}, else: {ay, ah, @flip_y, @slide_y}
    fits? = fn v -> o + v >= lo and o + v + size <= lo + len end

    cond do
      fits?.(v) -> v
      band(adjust, flip_bit) != 0 and fits?.(flipped.()) -> flipped.()
      band(adjust, slide_bit) != 0 -> (v + o) |> min(lo + len - size) |> max(lo) |> Kernel.-(o)
      true -> v
    end
  end

  # The positioner mirrored on one axis: anchor and gravity on the other side, the offset negated.
  @flip_x_map %{3 => 4, 4 => 3, 5 => 7, 7 => 5, 6 => 8, 8 => 6}
  @flip_y_map %{1 => 2, 2 => 1, 5 => 6, 6 => 5, 7 => 8, 8 => 7}

  defp flip(pos, axis) do
    map = if axis == :x, do: @flip_x_map, else: @flip_y_map
    {dx, dy} = pos.offset
    offset = if axis == :x, do: {-dx, dy}, else: {dx, -dy}
    %{pos | anchor: Map.get(map, pos.anchor, pos.anchor), gravity: Map.get(map, pos.gravity, pos.gravity), offset: offset}
  end

  defp popup_position(pos, w, h) do
    {rx, ry, rw, rh} = pos.anchor_rect

    ax = cond do
      pos.anchor in [3, 5, 6] -> rx
      pos.anchor in [4, 7, 8] -> rx + rw
      true -> rx + div(rw, 2)
    end

    ay = cond do
      pos.anchor in [1, 5, 7] -> ry
      pos.anchor in [2, 6, 8] -> ry + rh
      true -> ry + div(rh, 2)
    end

    x = cond do
      pos.gravity in [3, 5, 6] -> ax - w
      pos.gravity in [4, 7, 8] -> ax
      true -> ax - div(w, 2)
    end

    y = cond do
      pos.gravity in [1, 5, 7] -> ay - h
      pos.gravity in [2, 6, 8] -> ay
      true -> ay - div(h, 2)
    end

    {ox, oy} = pos.offset
    {x + ox, y + oy}
  end

  defp unmap(st, key) do
    case window(st, key) do
      nil ->
        st

      _w ->
        st = damage_window(st, key)
        st = %{st | windows: Enum.reject(st.windows, &(&1.key == key or (&1.kind == :popup and {elem(&1.key, 0), &1.parent} == key)))}
        st = if match?({:move, ^key, _, _}, st.grab) or match?({:resize, ^key, _, _}, st.grab), do: %{st | grab: nil}, else: st
        st = if st.pointer_focus == key, do: %{st | pointer_focus: nil}, else: st

        if st.keyboard_focus == key do
          next = st.windows |> Enum.filter(&(&1.kind == :toplevel and not &1.minimized)) |> List.last()
          %{st | keyboard_focus: nil} |> focus(next && next.key)
        else
          st
        end
    end
  end

  defp content_size(%Surface{geometry: {_, _, gw, gh}, w: w, h: h}) when gw > 0 and gh > 0, do: {min(gw, w), min(gh, h)}
  defp content_size(%Surface{w: w, h: h}), do: {w, h}

  defp content_origin(_st, %Win{kind: :popup, x: x, y: y}), do: {x, y}
  defp content_origin(_st, %Win{fullscreen: f, x: x, y: y}) when f != nil, do: {x, y}
  defp content_origin(st, %Win{x: x, y: y}) do
    {dx, dy} = st.wm.content_offset()
    {x + dx, y + dy}
  end

  # -- focus and decorations ----------------------------------------------------------------

  defp focus(st, key) when key == st.keyboard_focus, do: st

  defp focus(st, key) do
    # What is being composed goes to the program losing focus.
    st = flush_compose(st)
    old = st.keyboard_focus
    st = %{st | keyboard_focus: key, accent: nil}

    st =
      case old && surface(st, old) do
        %Surface{} ->
          {sock, sid} = old
          for k <- keyboards(st, sock), do: emit(st, sock, k, "wl_keyboard", :leave, [next_serial(st), sid])
          for t <- text_inputs(st, sock), do: emit(st, sock, t, "zwp_text_input_v3", :leave, [sid])
          # The border changes colour too.
          st |> bump() |> reconfigure(old) |> redecorate(old) |> damage_window(old)

        _ ->
          st
      end

    case key && surface(st, key) do
      %Surface{} ->
        {sock, sid} = key

        for k <- keyboards(st, sock) do
          emit(st, sock, k, "wl_keyboard", :enter, [next_serial(st), sid, ""])
          emit(st, sock, k, "wl_keyboard", :modifiers, [next_serial(st), st.mods, 0, st.locked, group(st)])
        end

        for t <- text_inputs(st, sock), do: emit(st, sock, t, "zwp_text_input_v3", :enter, [sid])

        st = raise_window(st, key) |> raise_popups(key) |> send_selection(key)
        announce(st, key)
        st |> bump() |> reconfigure(key) |> redecorate(key) |> damage_window(key)

      _ ->
        st
    end
  end

  # The window that got the focus, said aloud while dictation answers aloud
  # (a toplevel's title; not a popup's).
  defp announce(st, key) do
    with %Win{kind: :toplevel} <- window(st, key),
         true <- Lepton.Dictation.answers_aloud?(),
         %Surface{} = s <- surface(st, key) do
      title = s.title || s.app_id || ""
      if title != "", do: Lepton.Speech.speak(title, language: Lepton.Speech.detect(title, "en"))
    end
  end

  defp raise_window(st, key) do
    case window(st, key) do
      nil -> st
      win -> %{st | windows: List.delete(st.windows, win) ++ [win]}
    end
  end

  defp raise_popups(st, {sock, sid}) do
    {popups, rest} = Enum.split_with(st.windows, &(&1.kind == :popup and elem(&1.key, 0) == sock and &1.parent == sid))
    %{st | windows: rest ++ popups}
  end

  defp reconfigure(st, key) do
    case surface(st, key) do
      %Surface{role: {:toplevel, _}} ->
        w = window(st, key)
        states = if(key == st.keyboard_focus, do: [@activated], else: []) ++ if(w && w.maximized, do: [@maximized], else: []) ++ if(w && w.fullscreen, do: [@fullscreen], else: [])
        # A maximized window must be told its size every time: for GTK,
        # "maximized" with 0x0 means "pick a size", and it picks 1x1.
        {cw, ch} =
          cond do
            w && w.fullscreen -> fullscreen_size(st, w)
            w && w.maximized -> maximized_size(st, w)
            true -> {0, 0}
          end

        configure(st, key, cw, ch, states)

      _ ->
        st
    end
  end

  defp redecorate(st, key) do
    case {window(st, key), surface(st, key)} do
      {%Win{kind: :toplevel} = w, %Surface{} = s} ->
        {cw, ch} = content_size(s)
        {fw, _} = st.wm.frame_size(cw, ch)
        rows = st.wm.decorations(s.title || s.app_id || "", fw, key == st.keyboard_focus, w.maximized != nil)
        st = put_window(st, %{w | title_rows: {fw, rows}})
        damage(st, {w.x, w.y, fw, length(rows)})

      _ ->
        st
    end
  end

  # A window that grew past the bottom or right of the work area moves back into it.
  defp keep_in_work_area(st, key) do
    case {window(st, key), surface(st, key)} do
      {%Win{kind: :toplevel, maximized: nil, fullscreen: nil} = w, %Surface{} = s} ->
        {_, _, fw, fh} = window_rect(st, w, s)
        # (across displays side by side it may stay; up and down, the display's its title bar is on)
        x = w.x |> min(st.output.width - fw) |> max(0)
        {_, ay, _, ah} = display_area(st, {x + 40, w.y + 8})
        y = w.y |> min(ay + ah - fh) |> max(ay)
        if {x, y} == {w.x, w.y}, do: st, else: st |> damage_window(key) |> put_window(%{w | x: x, y: y})

      _ ->
        st
    end
  end

  defp put_window(st, w), do: %{st | windows: Enum.map(st.windows, &if(&1.key == w.key, do: w, else: &1))}

  # Where windows maximize to: the work area on the display a window is on
  # (with several displays side by side, the one its title bar is on).
  defp display_area(st, {_, _} = point), do: st.wm.work_area(st.wm_state, Screen.rect_at(st.output, point))
  defp display_area(st, %Win{x: x, y: y}), do: display_area(st, {x + 40, y + 8})

  # The part of a display's work area a maximized window fills: all of it
  # (tile nil), or a half (Ctrl+Alt+h, l, k, j).
  defp tile_rect({x, y, w, h}, nil), do: {x, y, w, h}
  defp tile_rect({x, y, w, h}, :left), do: {x, y, div(w, 2), h}
  defp tile_rect({x, y, w, h}, :right), do: {x + div(w, 2), y, w - div(w, 2), h}
  defp tile_rect({x, y, w, h}, :top), do: {x, y, w, div(h, 2)}
  defp tile_rect({x, y, w, h}, :bottom), do: {x, y + div(h, 2), w, h - div(h, 2)}

  defp maximized_rect(st, w), do: tile_rect(display_area(st, w), w.tile)

  # The content size of a window that fills its display's work area (or its half of it).
  defp maximized_size(st, w) do
    {_ax, _ay, aw, ah} = maximized_rect(st, w)
    {bw, bh} = st.wm.frame_size(0, 0)
    {aw - bw, ah - bh}
  end

  # A maximized window goes back to its place on its display (after a move
  # to another display, or a new screen) and is told its size.
  defp replace_maximized(st, key) do
    w = window(st, key)
    {ax, ay, _, _} = maximized_rect(st, w)
    st |> put_window(%{w | x: ax, y: ay}) |> reconfigure(key) |> redecorate(key)
  end

  # Ctrl+Alt+f (tile nil), h, l, k, j: the window fills its display's work
  # area, or a half of it; again (the same key) puts it back where it was.
  defp arrange(st, key, tile) do
    case window(st, key) do
      %Win{kind: :toplevel, fullscreen: nil, maximized: m, tile: ^tile} when m != nil ->
        maximize(st, key, false)

      %Win{kind: :toplevel, fullscreen: nil} = w ->
        restore =
          w.maximized ||
            (
              {cw, ch} = content_size(surface(st, key))
              {w.x, w.y, cw, ch}
            )

        {ax, ay, _, _} = tile_rect(display_area(st, w), tile)
        st = damage_window(st, key) |> put_window(%{w | maximized: restore, tile: tile, x: ax, y: ay})
        st |> reconfigure(key) |> redecorate(key) |> damage_window(key)

      _ ->
        st
    end
  end

  defp maximize(st, key, on?) do
    case window(st, key) do
      %Win{fullscreen: f} when f != nil ->
        st

      %Win{} = w ->
        {ax, ay, _, _} = display_area(st, w)
        {cw, ch} = content_size(surface(st, key))

        if on? do
          st = damage_window(st, key) |> put_window(%{w | maximized: {w.x, w.y, cw, ch}, tile: nil, x: ax, y: ay})
          {mw, mh} = maximized_size(st, window(st, key))
          configure(st, key, mw, mh, [@maximized, @activated]) |> redecorate(key) |> damage_window(key)
        else
          case w.maximized do
            {x, y, pw, ph} ->
              st = damage_window(st, key) |> put_window(%{w | maximized: nil, tile: nil, x: x, y: y})
              configure(st, key, pw, ph, [@activated]) |> redecorate(key) |> damage_window(key)

            nil ->
              st
          end
        end

      nil ->
        st
    end
  end

  # Fullscreen (a video's fullscreen button in Firefox): the whole display
  # the window is on, no frame, over the taskbar while it has the focus.
  # Leaving it puts the window back where it was, maximized if it was.
  defp fullscreen(st, key, on?) do
    case window(st, key) do
      %Win{kind: :toplevel, fullscreen: nil} = w when on? ->
        {dx, dy, _, _} = Screen.rect_at(st.output, {w.x + 40, w.y + 8})
        {cw, ch} = content_size(surface(st, key))
        st = damage_window(st, key) |> put_window(%{w | fullscreen: {w.x, w.y, cw, ch}, x: dx, y: dy})
        st |> raise_window(key) |> focus(key) |> reconfigure(key) |> damage_window(key)

      %Win{kind: :toplevel, fullscreen: {x, y, pw, ph}} = w when not on? ->
        st = damage_window(st, key) |> put_window(%{w | fullscreen: nil, x: x, y: y})

        if w.maximized do
          st |> reconfigure(key) |> redecorate(key) |> damage_window(key)
        else
          configure(st, key, pw, ph, if(key == st.keyboard_focus, do: [@activated], else: [])) |> redecorate(key) |> damage_window(key)
        end

      _ ->
        st
    end
  end

  # The display a fullscreen window covers: its size.
  defp fullscreen_size(st, %Win{x: x, y: y}) do
    {_, _, dw, dh} = Screen.rect_at(st.output, {x, y})
    {dw, dh}
  end

  # -- displays ------------------------------------------------------------------------------

  defp open_displays(paths, kms) do
    for path <- paths, {:ok, o} <- [Output.framebuffer(path)] do
      Output.activate(o)
      Output.open(o, kms: kms)
    end
  end

  defp displays_info(%Screen{mode: mode, displays: ds}) do
    list =
      for %{out: o, rect: {x, y, w, h}} <- ds,
          do: %{path: o.path, name: Output.monitor_name(o.path), driver: Output.driver(o.path), width: o.width, height: o.height, scale: o.scale, x: x, y: y, desktop: {w, h}, via: Output.via(o)}

    %{mode: mode, displays: list}
  end

  # A new screen (displays added or removed, another mode or scale). When
  # the displays' places on the desktop change, the window manager starts
  # over, windows go along with their display, maximized ones fill it
  # again and the rest stay on screen.
  defp set_screen(st, screen) do
    old = st.output
    Screen.close(old)
    screen = Screen.open(screen)
    Screen.clear(screen)
    # (damage so far is in the old desktop's coordinates: all of it is redrawn below)
    st = %{st | output: screen, damage: []}

    st =
      if Screen.rects(old) == Screen.rects(screen) do
        st
      else
        wm_state = st.wm.init(screen.width, screen.height, Screen.rects(screen))
        {px, py} = st.pointer
        {px, py} = Screen.clamp(screen, {px + moved(old, screen, st.pointer), py})
        st = %{st | wm_state: wm_state, wm_sig: nil, wm_layers: {[], []}, pointer: {px / 1, py / 1}}
        st = %{st | background: st.wm.background(st.wm_state), windows: Enum.map(st.windows, &along(&1, old, screen))}

        Enum.reduce(st.windows, st, fn
          %Win{kind: :toplevel, fullscreen: f} = w, st when f != nil ->
            {dx, dy, _, _} = Screen.rect_at(st.output, {min(w.x, screen.width - 1), min(w.y, screen.height - 1)})
            st = put_window(st, %{w | x: dx, y: dy})
            reconfigure(st, w.key)

          %Win{kind: :toplevel, maximized: m} = w, st when m != nil ->
            {ax, ay, _, _} = display_area(st, %{w | x: min(w.x, screen.width - 1)})
            st |> put_window(%{w | x: ax, y: ay}) |> replace_maximized(w.key)

          %Win{kind: :toplevel} = w, st ->
            keep_in_work_area(st, w.key)

          _, st ->
            st
        end)
      end

    damage(st, {0, 0, screen.width, screen.height})
  end

  # How far the display that shows `point` moved along the desktop (the one
  # before it got another scale, or was unplugged); 0 when it's gone.
  defp moved(%Screen{mode: :extend} = old, %Screen{mode: :extend} = screen, point) do
    rect = Screen.rect_at(old, point)
    %{out: out} = Enum.find(old.displays, &(&1.rect == rect))

    case Enum.find(screen.displays, &(&1.out.path == out.path)) do
      %{rect: {x, _, _, _}} -> x - elem(rect, 0)
      nil -> 0
    end
  end

  defp moved(_old, _new, _point), do: 0

  # A window moved along with its display (and the place it goes back to).
  defp along(%Win{} = w, old, screen) do
    dx = moved(old, screen, {w.x + 40, w.y + 8})
    back = fn {x, y, pw, ph} -> {x + dx, y, pw, ph}; other -> other end
    %{w | x: w.x + dx, maximized: back.(w.maximized), fullscreen: back.(w.fullscreen)}
  end

  # -- damage and painting -------------------------------------------------------------------

  defp damage(st, {x, y, w, h}) do
    %{width: ow, height: oh} = st.output
    x0 = max(x, 0)
    y0 = max(y, 0)
    x1 = min(x + w, ow)
    y1 = min(y + h, oh)
    if x1 > x0 and y1 > y0, do: schedule(%{st | damage: [{x0, y0, x1 - x0, y1 - y0} | st.damage]}), else: st
  end

  defp damage_window(st, key) do
    case {window(st, key), surface(st, key)} do
      {%Win{} = w, %Surface{} = s} -> damage(st, window_rect(st, w, s))
      _ -> st
    end
  end

  defp window_rect(_st, %Win{kind: :popup, x: x, y: y}, s), do: Tuple.insert_at(Tuple.insert_at(content_size(s), 0, y), 0, x)

  defp window_rect(_st, %Win{fullscreen: f, x: x, y: y}, s) when f != nil, do: Tuple.insert_at(Tuple.insert_at(content_size(s), 0, y), 0, x)

  defp window_rect(st, %Win{x: x, y: y}, s) do
    {cw, ch} = content_size(s)
    {fw, fh} = st.wm.frame_size(cw, ch)
    {x, y, fw, fh}
  end

  # Damage in surface coordinates, on screen.
  defp damage_content(st, key, {x, y, w, h}) do
    case {window(st, key), surface(st, key)} do
      {%Win{} = win, %Surface{} = s} ->
        {ox, oy} = content_origin(st, win)
        {gx, gy} = geometry_origin(s)
        damage(st, {ox + x - gx, oy + y - gy, w, h})

      _ ->
        st
    end
  end

  defp geometry_origin(%Surface{geometry: {gx, gy, _, _}}), do: {gx, gy}
  defp geometry_origin(_), do: {0, 0}

  # A repaint as soon as something changed, but at most one a frame (16
  # ms from the last one began): what's already waiting (other commits)
  # is taken first. (A repaint always 16 ms after the first damage made a
  # video's frames wait on that as well as on composing: a full-screen
  # one got 20 of its 30 frames a second, unevenly spaced.)
  defp schedule(%{repaint: nil} = st) do
    since = if st.last_repaint, do: System.monotonic_time(:millisecond) - st.last_repaint, else: @frame_ms
    %{st | repaint: Process.send_after(self(), :repaint, max(@frame_ms - since, 0))}
  end

  defp schedule(st), do: st

  defp repaint(st) do
    st = refresh_wm(st)
    if st.repaint, do: Process.cancel_timer(st.repaint)
    {below, above} = st.wm_layers
    # The focused window, fullscreen, covers the taskbar too (and its popups it).
    {windows, top} = layers(st) |> Enum.split_with(&(not &1.top))
    layers = below ++ windows ++ above ++ top ++ shot_layers(st)
    cursor = if st.hide_cursor, do: nil, else: cursor(st)

    t0 = System.monotonic_time(:microsecond)
    st = %{st | last_repaint: div(t0, 1000)}
    rows = Enum.flat_map(merge(st.damage), &Render.compose(&1, st.background, layers, cursor))
    t1 = System.monotonic_time(:microsecond)
    if rows != [], do: Screen.write(st.output, rows)
    t2 = System.monotonic_time(:microsecond)
    st = st |> slow_repaint(div(t0, 1000), div(t1, 1000), div(t2, 1000), length(rows)) |> count_frame(rows, t1 - t0, t2 - t1)

    now = System.monotonic_time(:millisecond) - st.started
    st = Enum.reduce(st.frame_callbacks, st, fn {sock, cb}, st ->
      if Map.has_key?(st.clients, sock) and Map.has_key?(st.clients[sock].objects, cb) do
        emit(st, sock, cb, "wl_callback", :done, [band(now, 0xFFFFFFFF)])
        update_in(st.clients[sock].objects, &Map.delete(&1, cb)) |> tap(&emit(&1, sock, 1, "wl_display", :delete_id, [cb]))
      else
        st
      end
    end)

    %{st | damage: [], frame_callbacks: [], repaint: nil}
  end

  # A repaint over 200 ms (the desktop stops answering for that long) is
  # logged, at most every 10 s: how long composing and writing to the
  # displays took, and how many rows changed.
  defp slow_repaint(st, t0, t1, t2, rows) do
    last = st.slow_logged

    if t2 - t0 > 200 and (last == nil or t2 - last > 10_000) do
      Logger.warning("photon: a repaint took #{t2 - t0} ms (composing #{t1 - t0} ms, writing to the displays #{t2 - t1} ms; #{rows} rows)")
      %{st | slow_logged: t2}
    else
      st
    end
  end

  # Each frame written, for `photon stats`: kept for ten seconds.
  defp count_frame(st, [], _compose, _write), do: st

  defp count_frame(st, rows, compose, write) do
    now = System.monotonic_time(:millisecond) - st.started
    pixels = Enum.reduce(rows, 0, fn {_, _, px}, n -> n + div(byte_size(px), 4) end)
    frames = [%{at: now, compose: compose, write: write, pixels: pixels} | st.frames]
    frames = if length(frames) > 1200, do: Enum.take_while(frames, &(&1.at > now - @stats_ms)), else: frames
    %{st | frames: frames}
  end

  # The window manager's own surfaces are redrawn when what they show changes.
  defp refresh_wm(st) do
    sig = st.wm.signature(st.wm_state, wm_info(st))

    if sig == st.wm_sig do
      st
    else
      {below, above} = st.wm.layers(st.wm_state, wm_info(st))
      {old_below, old_above} = st.wm_layers
      rects = for l <- old_below ++ old_above ++ below ++ above, do: {l.x, l.y, l.w, l.h}
      Enum.reduce(rects, %{st | wm_sig: sig, wm_layers: {below, above}}, &damage(&2, &1))
    end
  end

  defp wm_info(st) do
    for %Win{kind: :toplevel} = w <- Enum.sort_by(st.windows, & &1.seq), s = surface(st, w.key), s != nil do
      %{key: w.key, title: s.title || s.app_id || "", app_id: s.app_id, focused: w.key == st.keyboard_focus, minimized: w.minimized}
    end
  end

  # Overlapping or touching rectangles become their bounding box.
  defp merge(rects) do
    Enum.reduce(rects, [], fn r, acc ->
      {overlapping, rest} = Enum.split_with(acc, &touch?(&1, r))
      [Enum.reduce(overlapping, r, &union/2) | rest]
    end)
    |> then(fn merged -> if length(merged) < length(rects), do: merge(merged), else: merged end)
  end

  defp touch?({x1, y1, w1, h1}, {x2, y2, w2, h2}), do: x1 <= x2 + w2 and x2 <= x1 + w1 and y1 <= y2 + h2 and y2 <= y1 + h1

  defp union({x1, y1, w1, h1}, {x2, y2, w2, h2}) do
    x = min(x1, x2)
    y = min(y1, y2)
    {x, y, max(x1 + w1, x2 + w2) - x, max(y1 + h1, y2 + h2) - y}
  end

  defp layers(st) do
    top = fullscreen_top(st)

    for w <- st.windows, not w.minimized, s = surface(st, w.key), s != nil and s.content != nil do
      {cw, ch} = content_size(s)
      {gx, gy} = case s.geometry do
        {gx, gy, gw, gh} when gw > 0 and gh > 0 -> {min(max(gx, 0), s.w - cw), min(max(gy, 0), s.h - ch)}
        _ -> {0, 0}
      end

      row = content_rows(st, w.key, s, gx, gy, cw)

      on_top = top != nil and (w.key == top or (w.kind == :popup and elem(w.key, 0) == elem(top, 0)))

      layer =
        cond do
          # Popups, and a fullscreen window: no frame.
          w.kind == :popup or w.fullscreen != nil ->
            %{x: w.x, y: w.y, w: cw, h: ch, row: row}

          true ->
            {fw, rows} = w.title_rows || {0, nil}
            {need, _} = st.wm.frame_size(cw, ch)
            rows = if fw == need and rows, do: rows, else: st.wm.decorations(s.title || "", need, w.key == st.keyboard_focus, w.maximized != nil)
            st.wm.frame_layer(w.x, w.y, cw, ch, rows, w.key == st.keyboard_focus, row)
        end

      Map.put(layer, :top, on_top)
    end
  end

  # The focused window, if it is fullscreen: it is drawn over the taskbar.
  defp fullscreen_top(st) do
    case window(st, st.keyboard_focus) do
      %Win{fullscreen: f, minimized: false} = w when f != nil -> w.key
      _ -> nil
    end
  end

  # Row `r` of a window's content (`cw` wide from `{gx, gy}` of its root
  # surface), with its subsurfaces drawn over it.
  defp content_rows(st, {sock, _} = key, s, gx, gy, cw) do
    content = s.content
    stride = s.w * 4
    base = fn r -> binary_part(content, (gy + r) * stride + gx * 4, cw * 4) end

    case subsurfaces(st, sock, elem(key, 1), {0, 0}) do
      [] ->
        base

      subs ->
        fn r ->
          y = gy + r

          Enum.reduce(subs, base.(r), fn {sx, sy, sub}, row ->
            a = max(sx, gx)
            b = min(sx + sub.w, gx + cw)

            if y >= sy and y < sy + sub.h and a < b do
              seg = binary_part(sub.content, (y - sy) * sub.w * 4 + (a - sx) * 4, (b - a) * 4)
              off = (a - gx) * 4
              len = byte_size(seg)
              <<pre::binary-size(^off), _::binary-size(^len), post::binary>> = row
              <<pre::binary, seg::binary, post::binary>>
            else
              row
            end
          end)
        end
    end
  end

  # A surface's mapped subsurfaces, bottom to top, with positions relative to the root.
  defp subsurfaces(st, sock, sid, {ox, oy}, depth \\ 0) do
    case surface(st, {sock, sid}) do
      %Surface{children: children} when depth < 32 ->
        Enum.flat_map(children, fn child ->
          case surface(st, {sock, child}) do
            %Surface{content: c, position: {x, y}} = sub when c != nil ->
              [{ox + x, oy + y, sub} | subsurfaces(st, sock, child, {ox + x, oy + y}, depth + 1)]

            _ ->
              []
          end
        end)

      _ ->
        []
    end
  end

  defp cursor(st) do
    {x, y} = st.pointer
    {trunc(x), trunc(y)}
  end

  defp damage_cursor(st) do
    {x, y} = cursor(st)
    {w, h} = Render.cursor_size()
    damage(st, {x, y, w, h})
  end

  # -- input ---------------------------------------------------------------------------------

  # A mouse or touchpad moved: by the pointer's speed (`mouse speed`), and
  # faster on a wide display (Lepton.Photon.Input.speed_factor/2).
  defp handle_input({:motion, dx, dy}, st) do
    {x, y} = st.pointer
    {_, _, width, _} = Screen.rect_at(st.output, st.pointer)
    f = Lepton.Photon.Input.speed_factor(Map.get(st.kb, :speed, 5), width)
    move_pointer(st, x + dx * f, y + dy * f)
  end

  defp handle_input({:abs, fx, fy}, st) do
    {x, y} = st.pointer
    move_pointer(st, if(fx, do: fx * (st.output.width - 1), else: x), if(fy, do: fy * (st.output.height - 1), else: y))
  end

  # A tablet points at its own display (the primary's, if it has none).
  defp handle_input({:abs, fx, fy, n}, st) do
    rects = Screen.rects(st.output)
    {rx, ry, rw, rh} = Enum.at(rects, n) || hd(rects)
    {x, y} = st.pointer
    move_pointer(st, if(fx, do: rx + fx * (rw - 1), else: x), if(fy, do: ry + fy * (rh - 1), else: y))
  end

  # The SPICE agent's mouse: pixels on display n (Lepton.VDAgent).
  defp handle_input({:abs_px, px, py, n}, st) do
    {x, y} = Screen.from_display(st.output, n, {px, py})
    move_pointer(st, x, y)
  end

  # The wheel arrives as it turns (positive: down, or right); natural
  # scrolling (Lepton.Keyboard's, the default) turns it around, as a Mac does.
  defp handle_input({:wheel, steps}, st), do: scroll(st, 0, natural(st, steps))
  defp handle_input({:hwheel, steps}, st), do: scroll(st, 1, natural(st, steps))

  # Picking a region: the pointer is the screenshot's, not the windows'.
  defp handle_input({:button, code, pressed?}, %{selecting: %{}} = st), do: select_button(st, code, pressed?)

  # A click on a notification dismisses it: the window under it gets
  # neither the press nor its release.
  defp handle_input({:button, 0x110, true} = ev, %{notice_layers: [_ | _]} = st) do
    case Notices.at_point(st.notice_layers, st.pointer) do
      nil -> button(ev, st)
      id -> %{st | notice_click: true} |> remove_notice(id, 2)
    end
  end

  defp handle_input({:button, 0x110, false}, %{notice_click: true} = st), do: %{st | notice_click: false}
  defp handle_input({:button, _, _} = ev, st), do: button(ev, st)

  defp handle_input({:key, code, pressed?}, st), do: key(st, swap_alt(st, code), pressed?)
  defp handle_input(_event, st), do: st

  defp button({:button, code, pressed?}, st) do
    st = %{st | buttons: if(pressed?, do: MapSet.put(st.buttons, code), else: MapSet.delete(st.buttons, code))}
    # A click (moving the cursor, say) finishes what is being composed.
    if pressed?, do: st |> flush_compose() |> press(code), else: release(st, code)
  end


  defp natural(st, steps), do: if(Map.get(st.kb, :scroll, :natural) == :natural, do: -steps, else: steps)

  # wl_pointer.axis: 0 vertical, 1 horizontal.
  defp scroll(st, axis, steps) do
    case st.pointer_focus do
      {sock, _} ->
        for p <- pointers(st, sock) do
          emit(st, sock, p, "wl_pointer", :axis, [now(st), axis, steps * 10.0])
          pointer_frame(st, sock, p)
        end

        st

      nil ->
        st
    end
  end

  defp move_pointer(st, x, y) do
    {x, y} = Screen.clamp(st.output, {x, y})
    st = damage_cursor(st)
    st = %{st | pointer: {x / 1, y / 1}} |> damage_cursor()

    case st.grab do
      _ when st.selecting != nil ->
        select_motion(st)

      {:move, key, dx, dy} ->
        case window(st, key) do
          nil -> %{st | grab: nil}
          w -> st |> damage_window(key) |> put_window(%{w | x: round(x - dx), y: round(y - dy)}) |> damage_window(key)
        end

      {:resize, key, {px, py}, {w0, h0}} ->
        w = max(round(w0 + x - px), 64)
        h = max(round(h0 + y - py), 32)
        configure(st, key, w, h, [@resizing, @activated])

      {:drag, _} ->
        drag_motion(st)

      _ ->
        %{st | wm_state: st.wm.motion(st.wm_state, wm_info(st), st.pointer)} |> pointer_motion()
    end
  end

  # Which window, and which part of it, is at the pointer.
  defp under_pointer(st) do
    {px, py} = st.pointer

    st.windows
    |> Enum.reverse()
    |> Enum.reject(& &1.minimized)
    |> Enum.find_value(fn w ->
      s = surface(st, w.key)
      {x, y, ww, wh} = window_rect(st, w, s)

      if px >= x and px < x + ww and py >= y and py < y + wh do
        part = if w.kind == :popup or w.fullscreen != nil, do: :content, else: st.wm.frame_part(ww, wh, trunc(px - x), trunc(py - y))
        {ox, oy} = content_origin(st, w)
        {gx, gy} = geometry_origin(s)
        {w, part, {px - ox + gx, py - oy + gy}}
      end
    end)
  end

  defp pointer_motion(st) do
    # While a button is held, the client that got the press keeps the pointer.
    target =
      case {st.buttons != MapSet.new() and st.pointer_focus, under_pointer(st)} do
        {key, _} when is_tuple(key) -> {key, local(st, key)}
        {_, {w, :content, pos}} -> {w.key, pos}
        _ -> nil
      end

    case target do
      nil ->
        leave_pointer(st)

      {key, {sx, sy}} ->
        st = if st.pointer_focus != key, do: st |> leave_pointer() |> enter_pointer(key, sx, sy), else: st
        {sock, _} = key

        for p <- pointers(st, sock) do
          emit(st, sock, p, "wl_pointer", :motion, [now(st), sx, sy])
          pointer_frame(st, sock, p)
        end

        st
    end
  end

  defp local(st, key) do
    case window(st, key) do
      nil ->
        {0.0, 0.0}

      w ->
        {px, py} = st.pointer
        {ox, oy} = content_origin(st, w)
        {gx, gy} = geometry_origin(surface(st, key))
        {px - ox + gx, py - oy + gy}
    end
  end

  defp enter_pointer(st, {sock, sid} = key, sx, sy) do
    for p <- pointers(st, sock) do
      emit(st, sock, p, "wl_pointer", :enter, [next_serial(st), sid, sx, sy])
      pointer_frame(st, sock, p)
    end

    %{bump(st) | pointer_focus: key}
  end

  defp leave_pointer(%{pointer_focus: nil} = st), do: st

  defp leave_pointer(%{pointer_focus: {sock, sid}} = st) do
    if surface(st, {sock, sid}) do
      for p <- pointers(st, sock) do
        emit(st, sock, p, "wl_pointer", :leave, [next_serial(st), sid])
        pointer_frame(st, sock, p)
      end
    end

    %{bump(st) | pointer_focus: nil}
  end

  defp pointer_frame(st, sock, p) do
    if st.clients[sock].objects[p].version >= 5, do: emit(st, sock, p, "wl_pointer", :frame, [])
  end

  @btn_left 0x110
  @btn_right 0x111

  defp press(st, code) do
    alt? = band(st.mods, Keymap.alt()) != 0
    {double?, st} = double_click(st, code)

    # The window manager's own surfaces (taskbar, menus) come first, unless
    # a fullscreen window covers them.
    wm_click = if over_fullscreen?(st), do: {:pass, st.wm_state, []}, else: st.wm.click(st.wm_state, wm_info(st), st.pointer, code, double?)

    case wm_click do
      {:handled, wm_state, actions} ->
        run_actions(%{st | wm_state: wm_state}, actions)

      {:pass, wm_state, actions} ->
        st = run_actions(%{st | wm_state: wm_state}, actions)

        case under_pointer(st) do
          nil ->
            st = dismiss_popups(st, nil)

            {wm_state, actions} =
              if code == @btn_right and function_exported?(st.wm, :desktop_menu, 3),
                do: st.wm.desktop_menu(st.wm_state, wm_info(st), st.pointer),
                else: st.wm.desktop_click(st.wm_state, wm_info(st), st.pointer, double?)

            run_actions(%{st | wm_state: wm_state}, actions)

          {w, part, _pos} ->
            st = dismiss_popups(st, w)
            st = if w.kind == :toplevel, do: focus(st, w.key), else: st

            cond do
              w.fullscreen != nil -> st |> pointer_motion() |> send_button(code, 1)
              alt? and code == @btn_left and w.kind == :toplevel -> start_move(st, w)
              alt? and code == @btn_right and w.kind == :toplevel -> start_resize(st, w.key)
              part == :title and code == @btn_left and double? -> maximize(st, w.key, w.maximized == nil)
              part == :title and code == @btn_left -> start_move(st, w)
              part == :corner and code == @btn_left -> start_resize(st, w.key)
              part == :close and code == @btn_left -> close(st, w.key)
              part == :maximize and code == @btn_left -> maximize(st, w.key, w.maximized == nil)
              part == :minimize and code == @btn_left -> minimize(st, w.key)
              part == :content -> st |> pointer_motion() |> send_button(code, 1)
              true -> st
            end
        end
    end
  end

  defp over_fullscreen?(st) do
    with key when key != nil <- fullscreen_top(st),
         w = window(st, key),
         {x, y, ww, wh} = window_rect(st, w, surface(st, key)) do
      {px, py} = st.pointer
      px >= x and px < x + ww and py >= y and py < y + wh
    else
      _ -> false
    end
  end

  # A second press of the same button, close by and soon after the first.
  defp double_click(st, code) do
    now = System.monotonic_time(:millisecond)
    {px, py} = st.pointer

    double? =
      case st.last_click do
        {t, ^code, {lx, ly}} -> now - t < @double_click_ms and abs(px - lx) < 5 and abs(py - ly) < 5
        _ -> false
      end

    {double?, %{st | last_click: if(double?, do: nil, else: {now, code, st.pointer})}}
  end

  defp run_actions(st, actions) do
    Enum.reduce(actions, st, fn
      {:focus, key}, st -> st |> restore(key) |> focus(key)
      {:minimize, key}, st -> minimize(st, key)
      {:spawn, opts}, st -> launch(st, opts)
      {:type, text}, st -> type_text(st, text)
      {:keyboard, id}, st -> pick_source(st, id)
      {:wallpaper, id}, st -> look(st, "Wallpaper", fn -> Lepton.Look.set_wallpaper(id) end)
      {:theme, theme}, st -> look(st, "Dark mode", fn -> Lepton.Look.set_theme(theme) end)
      {:eject, dir}, st -> eject(st, dir)
      :quit, st -> run_binding(st, :quit)
      :dictation, st -> run_binding(st, :dictation)
    end)
  end

  # The theme or wallpaper chosen on the desktop, set from a process of its
  # own (a picture is decoded meanwhile); Lepton.Look tells Photon, which
  # draws it all again. A notice says why not, when it can't be.
  defp look(st, what, set) do
    me = self()

    spawn(fn ->
      case set.() do
        {:error, why} -> send(me, {:notify, what <> ": " <> why, [], nil})
        _ -> :ok
      end
    end)

    st
  end

  # A drive's Eject (its desktop icon's menu): synced and unmounted, in a
  # process of its own; a notice says it is safe to remove, or why not.
  defp eject(st, dir) do
    me = self()

    spawn(fn ->
      msg =
        case Lepton.Media.eject(dir) do
          {:ok, _} -> Path.basename(dir) <> " ejected: you can remove it now."
          {:error, why} -> "Eject: " <> why
        end

      send(me, {:notify, msg, [], nil})
    end)

    st
  end

  # A source picked in the taskbar's keyboard menu: used, after adding it
  # when it isn't one of the sources (a notice says why not, when it can't be).
  defp pick_source(st, id) do
    case Lepton.Keyboard.pick(id) do
      {:ok, kb} -> set_keyboard(st, kb)
      {:error, why} -> (send(self(), {:notify, "Keyboard: " <> why, [], nil}); st)
    end
  end

  # Text from the desktop (the emoji picker) for the focused window: into
  # its text field (zwp_text_input_v3's commit_string; Lepton's terminals
  # take it without turning a field on), or else onto the clipboard to
  # paste. The window manager hears which (`typed/3`).
  defp type_text(st, text), do: st |> type_into(text) |> elem(0)

  defp type_into(st, text) do
    st = flush_compose(st)

    inputs =
      case st.keyboard_focus do
        {sock, _} ->
          Enum.map(compose_inputs(st, sock), &{sock, &1})

        nil ->
          []
      end

    for {sock, id} <- inputs do
      emit(st, sock, id, "zwp_text_input_v3", :commit_string, [text])
      emit(st, sock, id, "zwp_text_input_v3", :done, [st.clients[sock].objects[id].data.commits])
    end

    how = if inputs == [], do: :copied, else: :typed
    if how == :copied, do: Lepton.Clipboard.put(text)

    st = if function_exported?(st.wm, :typed, 3), do: %{st | wm_state: st.wm.typed(st.wm_state, how, text)}, else: st
    {st, how}
  end

  # -- dictation's requests (voice/2) ---------------------------------------------------------------

  defp voice_op(st, {:keys, names}) do
    st =
      Enum.reduce(names, st, fn name, st ->
        case combo(name) do
          nil ->
            st

          {mods, code} ->
            st = Enum.reduce(mods, st, &key_event(&2, &1, true))
            st = st |> key_event(code, true) |> key_event(code, false)
            Enum.reduce(Enum.reverse(mods), st, &key_event(&2, &1, false))
        end
      end)

    {:ok, st}
  end

  defp voice_op(st, {:type, text}) do
    {st, how} = type_into(st, text)
    {how, st}
  end

  defp voice_op(st, :windows), do: {wm_info(st), st}
  defp voice_op(st, {:focus, key}), do: {:ok, run_actions(st, [{:focus, key}])}

  defp voice_op(st, {:open, words}) do
    items =
      if function_exported?(st.wm, :spot_items, 2),
        do: st.wm.spot_items(wm_info(st), words),
        else: if(String.downcase(words) =~ "terminal", do: [%{label: "Terminal", action: {:spawn, []}}], else: [])

    case items do
      [item | _] -> {{:ok, item.label}, run_actions(st, [item.action])}
      [] -> {:none, st}
    end
  end

  defp voice_op(st, _), do: {{:error, :unknown}, st}

  defp minimize(st, key) do
    case window(st, key) do
      %Win{minimized: false} = w ->
        st = damage_window(st, key) |> put_window(%{w | minimized: true})

        if st.keyboard_focus == key do
          next = st.windows |> Enum.filter(&(&1.kind == :toplevel and not &1.minimized)) |> List.last()
          st |> focus(next && next.key) |> then(&if(next, do: &1, else: unfocus(&1)))
        else
          st
        end

      _ ->
        st
    end
  end

  # No window has the keyboard (the last one was minimized).
  defp unfocus(%{keyboard_focus: nil} = st), do: st

  defp unfocus(st) do
    {sock, sid} = old = st.keyboard_focus
    for k <- keyboards(st, sock), do: emit(st, sock, k, "wl_keyboard", :leave, [next_serial(st), sid])
    %{bump(st) | keyboard_focus: nil} |> reconfigure(old) |> redecorate(old)
  end

  defp restore(st, key) do
    case window(st, key) do
      %Win{minimized: true} = w -> st |> put_window(%{w | minimized: false}) |> damage_window(key)
      _ -> st
    end
  end

  defp release(st, code) do
    case st.grab do
      {:resize, key, _, _} ->
        st = %{st | grab: nil}
        if MapSet.size(st.buttons) == 0, do: reconfigure(st, key), else: st

      {:move, _, _, _} ->
        %{st | grab: nil}

      {:drag, drag} ->
        if MapSet.size(st.buttons) == 0, do: drop(st, drag), else: st

      nil ->
        st = send_button(st, code, 0)
        if MapSet.size(st.buttons) == 0, do: pointer_motion(st), else: st
    end
  end

  # -- drag and drop ---------------------------------------------------------------------------

  # While dragging, the window under the pointer is offered the data: a
  # wl_data_offer with the source's types, then enter and motion on its
  # wl_data_device. (Without a source, the drag stays in its own client.)
  defp drag_motion(%{grab: {:drag, drag}} = st) do
    target =
      case under_pointer(st) do
        {w, :content, pos} -> if drag.source != nil or elem(w.key, 0) == drag.client, do: {w.key, pos}
        _ -> nil
      end

    case {target, drag.target} do
      {{key, {sx, sy}}, %{key: key, sock: sock, device: dev}} ->
        emit(st, sock, dev, "wl_data_device", :motion, [now(st), sx, sy])

      _ ->
        st |> drag_leave() |> drag_enter(target)
    end
  end

  defp drag_enter(st, nil), do: st

  defp drag_enter(%{grab: {:drag, drag}} = st, {{sock, sid} = key, {sx, sy}}) do
    case objects_of(st, sock, "wl_data_device") do
      [] ->
        st

      [dev | _] ->
        version = st.clients[sock].objects[dev].version

        {st, offer} =
          case drag.source && source(st, drag.source) do
            nil ->
              {st, nil}

            src ->
              {st, offer} = server_object(st, sock, "wl_data_offer", version, %{source: drag.source, source_actions: src.actions, accepted: nil, action: 0})
              emit(st, sock, dev, "wl_data_device", :data_offer, [offer])
              for mime <- src.mimes, do: emit(st, sock, offer, "wl_data_offer", :offer, [mime])
              if version >= 3, do: emit(st, sock, offer, "wl_data_offer", :source_actions, [src.actions])
              {st, offer}
          end

        emit(st, sock, dev, "wl_data_device", :enter, [next_serial(st), sid, sx, sy, offer])
        %{bump(st) | grab: {:drag, %{drag | target: %{key: key, sock: sock, device: dev, offer: offer}}}}
    end
  end

  defp drag_leave(%{grab: {:drag, %{target: %{sock: sock, device: dev}} = drag}} = st) do
    emit(st, sock, dev, "wl_data_device", :leave, [])
    %{st | grab: {:drag, %{drag | target: nil}}}
  end

  defp drag_leave(st), do: st

  # The button is let go: drop where the data was accepted (a type, and an
  # action from version 3), else cancel.
  defp drop(st, drag) do
    st =
      case drag.target do
        %{sock: sock, device: dev, offer: offer} ->
          o = offer && st.clients[sock].objects[offer]

          if offer == nil or (o && o.data.accepted != nil and (o.version < 3 or o.data.action != 0)) do
            emit(st, sock, dev, "wl_data_device", :drop, [])
            st |> drag_leave() |> source_event(drag.source, :dnd_drop_performed, [])
          else
            st |> drag_leave() |> source_event(drag.source, :cancelled, [])
          end

        nil ->
          source_event(st, drag.source, :cancelled, [])
      end

    pointer_motion(%{st | grab: nil})
  end

  defp source(st, {sock, id}) do
    case st.clients[sock] && st.clients[sock].objects[id] do
      %{iface: "wl_data_source", data: data} -> data
      _ -> nil
    end
  end

  # -- the clipboard ---------------------------------------------------------------------------

  @text_mimes ["text/plain;charset=utf-8", "UTF8_STRING", "text/plain", "TEXT", "STRING"]

  # A new clipboard: the program whose source it was is told (cancelled),
  # or it would go on pasting its own copy.
  defp replace_selection(st, new) do
    st =
      case st.selection do
        {:client, ref} when new != st.selection -> source_event(st, ref, :cancelled, [])
        _ -> st
      end

    %{st | selection: new}
  end

  # The focused client's data devices are told what the clipboard holds: a
  # wl_data_offer with its types (or none), then wl_data_device.selection.
  defp send_selection(st, nil), do: st

  defp send_selection(st, {sock, _sid}) do
    offered =
      case st.selection do
        :lepton -> {:lepton, @text_mimes}
        {:client, ref} -> if src = source(st, ref), do: {ref, src.mimes}
        nil -> nil
      end

    Enum.reduce(objects_of(st, sock, "wl_data_device"), st, fn dev, st ->
      case offered do
        nil ->
          emit(st, sock, dev, "wl_data_device", :selection, [nil])

        {source, mimes} ->
          version = st.clients[sock].objects[dev].version
          {st, offer} = server_object(st, sock, "wl_data_offer", version, %{source: source, source_actions: 0, accepted: nil, action: 0})
          emit(st, sock, dev, "wl_data_device", :data_offer, [offer])
          for mime <- mimes, do: emit(st, sock, offer, "wl_data_offer", :offer, [mime])
          emit(st, sock, dev, "wl_data_device", :selection, [offer])
      end
    end)
  end

  # A client's new clipboard text goes to Lepton.Clipboard too: read
  # through a named pipe next to the socket, in a process of its own (the
  # client writes when it gets to it).
  defp read_selection(st, ref) do
    case source(st, ref) && Enum.find(@text_mimes, &(&1 in source(st, ref).mimes)) do
      nil ->
        st

      mime ->
        token = make_ref()
        me = self()
        dir = Path.dirname(st.socket_path)
        spawn(fn -> read_selection(me, token, dir) end)
        %{st | selection_fetch: {token, ref, mime}}
    end
  end

  @selection_max 16 * 1024 * 1024

  defp read_selection(photon, token, dir) do
    path = Path.join(dir, "selection-#{System.unique_integer([:positive])}")

    with :ok <- Lepton.Sys.mkfifo(path),
         {:ok, both} <- :file.open(String.to_charlist(path), [:raw, :binary, :read, :write]) do
      # The client gets the writing end (a copy of ours); with ours open,
      # opening the reading end doesn't wait, and once ours is closed the
      # read ends when the client closes its copy.
      send(photon, {:selection_fifo, token, self(), Conn.file_fd(both)})
      receive do: ({:sent, ^token} -> :ok), after: (5000 -> :ok)
      {:ok, r} = :file.open(String.to_charlist(path), [:raw, :binary, :read])
      :file.close(both)
      File.rm(path)
      text = read_all(r, [], 0)
      :file.close(r)
      send(photon, {:selection_text, token, text})
    end
  end

  defp read_all(f, acc, n) do
    case :file.read(f, 65536) do
      {:ok, data} when n + byte_size(data) <= @selection_max -> read_all(f, [acc, data], n + byte_size(data))
      _ -> IO.iodata_to_binary(acc)
    end
  end

  # An event for a drag's wl_data_source (action and dnd_* need version 3).
  defp source_event(st, nil, _event, _args), do: st
  defp source_event(st, :lepton, _event, _args), do: st

  defp source_event(st, {sock, id}, event, args) do
    case st.clients[sock] && st.clients[sock].objects[id] do
      %{iface: "wl_data_source", version: v} when v >= 3 or event in [:target, :send, :cancelled] -> emit(st, sock, id, "wl_data_source", event, args)
      _ -> st
    end
  end

  defp send_button(st, code, state) do
    case st.pointer_focus do
      {sock, _} ->
        for p <- pointers(st, sock) do
          emit(st, sock, p, "wl_pointer", :button, [next_serial(st), now(st), code, state])
          pointer_frame(st, sock, p)
        end

        bump(st)

      nil ->
        st
    end
  end

  defp start_move(st, w) do
    {px, py} = st.pointer
    %{st | grab: {:move, w.key, px - w.x, py - w.y}}
  end

  defp start_resize(st, key) do
    case surface(st, key) do
      %Surface{role: {:toplevel, _}} = s -> %{st | grab: {:resize, key, st.pointer, content_size(s)}}
      _ -> st
    end
  end

  defp close(st, {sock, _} = key) do
    case surface(st, key) do
      %Surface{role: {:toplevel, top}} -> emit(st, sock, top, "xdg_toplevel", :close, [])
      _ -> :ok
    end

    st
  end

  defp dismiss_popups(st, clicked) do
    {popups, _} = Enum.split_with(st.windows, &(&1.kind == :popup))

    Enum.reduce(popups, st, fn p, st ->
      if clicked && (p.key == clicked.key or elem(p.key, 0) == elem(clicked.key, 0)) do
        st
      else
        case surface(st, p.key) do
          %Surface{role: {:popup, id, _, _}} ->
            emit(st, elem(p.key, 0), id, "xdg_popup", :popup_done, [])
            unmap(st, p.key)

          _ ->
            st
        end
      end
    end)
  end

  @key_backspace 14
  @key_tab 15
  @key_return 28
  @key_f4 62
  @key_esc 1
  @key_left 105
  @key_mute 113
  @key_volumedown 114
  @key_volumeup 115
  @key_right 106

  @key_space 57
  @key_alt_r 100
  @key_print 99
  @key_3 4
  @key_4 5
  @key_5 6
  @key_up 103
  @key_down 108
  @key_h 35
  @key_ctrl_r 97
  # (KEY_DICTATE, KEY_VOICECOMMAND: a keyboard's microphone key)
  @key_dictate 0x24A
  @key_voicecommand 0x246
  # (a Korean keyboard's 한/영 and 한자; a Japanese Mac's かな and 英数;
  # a Japanese PC's 半角/全角, 変換, ひらがな and 無変換)
  @key_hangeul 122
  @key_hanja 123
  @key_zenkaku 85
  @key_henkan 92
  @key_hiragana 93
  @key_muhenkan 94
  @ime_keys [@key_hangeul, @key_hanja, @key_zenkaku, @key_henkan, @key_hiragana, @key_muhenkan]

  @key_capslock 58
  @key_ctrl_l 29
  # Ctrl+Alt+f: maximize; h, l, k, j: the left, right, top, bottom half
  @arrange_keys %{33 => nil, 35 => :left, 38 => :right, 37 => :top, 36 => :bottom}

  # `keyboard swap-alt on`: Left Alt and Left Super trade places, and the
  # right ones, before anything else sees the key (Photon's shortcuts and
  # programs alike): a Mac's Cmd, beside the space bar, is Alt.
  @alt_swap %{56 => 125, 125 => 56, 100 => 126, 126 => 100}
  defp swap_alt(st, code), do: if(Map.get(st.kb, :swap_alt), do: Map.get(@alt_swap, code, code), else: code)

  # `keyboard caps ctrl`: Caps Lock is another (left) Ctrl, for Photon's
  # shortcuts and for programs alike.
  defp key(st, @key_capslock, pressed?) when :erlang.map_get(:caps, st.kb) == :ctrl, do: key(st, @key_ctrl_l, pressed?)

  # Esc while picking a region: no screenshot.
  defp key(%{selecting: %{}} = st, @key_esc, true), do: %{st | consumed: MapSet.put(st.consumed, @key_esc)} |> finish_selecting(:cancel)

  # Enter while picking what to share: the whole screen.
  defp key(%{selecting: %{to: {:share, _}}} = st, @key_return, true), do: %{st | consumed: MapSet.put(st.consumed, @key_return)} |> finish_selecting({:pick, :screen})

  defp key(st, code, pressed?) do
    ime? = Lepton.Keyboard.ime(st.kb.current) != nil

    cond do
      # In Korean and Japanese, the input method keys and Right Alt (where
      # a Korean keyboard has its 한/영 key) switch to its script or English.
      code == @key_hangeul or (ime? and (code in @ime_keys or code == @key_alt_r)) ->
        if pressed? and ime?, do: native_key(st, code), else: st

      # The keys composition took: their releases go nowhere too.
      not pressed? and MapSet.member?(st.consumed, code) ->
        %{st | consumed: MapSet.delete(st.consumed, code)}

      true ->
        key_event(st, code, pressed?)
    end
  end

  defp key_event(st, code, pressed?) do
    # Ctrl silences what the desktop is saying, as in a screen reader.
    if pressed? and code in [@key_ctrl_l, @key_ctrl_r] and Lepton.Speech.speaking?(), do: spawn(&Lepton.Speech.stop/0)

    st =
      case Keymap.modifier(code) do
        nil when code == 58 and pressed? -> %{st | locked: bxor(st.locked, Keymap.caps())}
        nil -> st
        bit -> %{st | mods: if(pressed?, do: bor(st.mods, bit), else: band(st.mods, bnot(bit)))}
      end

    alt? = band(st.mods, Keymap.alt() ||| Keymap.super()) != 0
    ctrl? = band(st.mods, Keymap.ctrl()) != 0
    shift? = band(st.mods, Keymap.shift()) != 0
    ctrl_alt? = ctrl? and band(st.mods, Keymap.alt()) != 0 and not shift?

    binding =
      cond do
        not pressed? -> nil
        ctrl? and band(st.mods, Keymap.alt()) != 0 and code == @key_backspace -> :quit
        alt? and code == @key_return -> :terminal
        alt? and code == @key_tab -> :next
        alt? and code == @key_f4 -> :close
        code == @key_print and alt? -> {:shot, :window}
        code == @key_print and shift? -> {:shot, :region}
        code == @key_print -> {:shot, :screen}
        super_shift?(st) and code == @key_3 -> {:shot, :screen}
        super_shift?(st) and code == @key_4 -> {:shot, :region}
        super_shift?(st) and code == @key_5 -> {:shot, :window}
        code == @key_mute -> {:volume, :mute}
        code == @key_volumedown -> {:volume, -5}
        code == @key_volumeup -> {:volume, 5}
        alt? and shift? and code == @key_right -> {:display, 1}
        alt? and shift? and code == @key_left -> {:display, -1}
        ctrl_alt? and code == @key_right -> {:display, {:beside, :right}}
        ctrl_alt? and code == @key_left -> {:display, {:beside, :left}}
        ctrl_alt? and Map.has_key?(@arrange_keys, code) -> {:arrange, @arrange_keys[code]}
        ctrl? and code == @key_esc -> :menu
        ctrl_alt? and code == @key_space -> :search
        band(st.mods, Keymap.super()) != 0 and code == @key_space -> :next_source
        # Super+H (as on Windows), or a keyboard's dictation key: dictation on or off.
        band(st.mods, Keymap.super()) != 0 and not ctrl? and code == @key_h -> :dictation
        code in [@key_dictate, @key_voicecommand] -> :dictation
        # (Shift+Space: in Japanese, while converting, the candidate before)
        shift? and not ctrl? and not alt? and code == @key_space and Lepton.Keyboard.ime(st.kb.current) != nil and st.compose == nil -> :toggle_native
        true -> nil
      end

    # (the window manager's own keys first: classic's search, while it's open)
    wm = if pressed? and binding == nil, do: wm_key(st, code)

    cond do
      binding != nil ->
        %{st | bound_keys: MapSet.put(st.bound_keys, code)} |> run_binding(binding)

      not pressed? and MapSet.member?(st.bound_keys, code) ->
        %{st | bound_keys: MapSet.delete(st.bound_keys, code)}

      wm != nil ->
        {wm_state, actions} = wm
        %{st | wm_state: wm_state, bound_keys: MapSet.put(st.bound_keys, code)} |> run_actions(actions) |> schedule()

      true ->
        case pressed? && ((composing?(st) && compose(st, code)) || accent(st, code)) do
          %__MODULE__{} = st -> st
          _ -> send_key(st, code, pressed?)
        end
    end
  end

  # A key for the window manager (`key/3`, as `Keymap.key_name/3` names
  # it): `{wm_state, actions}` when it takes it, nil when it goes on.
  defp wm_key(st, code) do
    with true <- function_exported?(st.wm, :key, 3),
         name when name != nil <- Keymap.key_name(code, st.mods, group(st)),
         {:handled, wm_state, actions} <- st.wm.key(st.wm_state, wm_info(st), name) do
      {wm_state, actions}
    else
      _ -> nil
    end
  end

  # An evdev code the keymap doesn't have: no character, no shortcut.
  @key_unknown 240

  # Accents (Alt+e e: é; Lepton.Accents) in a program with a text field on:
  # the accent waits as preedit and the letter is committed with it.
  # Lepton's own windows get them from their terminal (Lepton.TTY).
  # A layout's dead keys (Greek's ΄ ¨) compose the same way, accents on or off.
  # nil: the key goes to the program as it is.
  defp accent(st, code) do
    mods = bor(st.mods, st.locked)
    dead = Keymap.dead_key(code, mods, group(st))

    with {sock, _} <- st.keyboard_focus,
         true <- dead != nil or st.accent != nil or Map.get(st.kb, :accents, true),
         false <- Keymap.modifier(code) != nil or code == Keymap.capslock(),
         0 <- band(st.mods, Keymap.ctrl() ||| Keymap.super()),
         key when key != nil <- dead || Keymap.key_name(code, mods, group(st)),
         true <- st.accent != nil or Lepton.Accents.accent_key?(key),
         [_ | _] <- enabled_inputs(st, sock) do
      {accent, keys} = Lepton.Accents.feed(st.accent, key)
      texts = Enum.map(keys, &Lepton.Keys.text/1)
      st = %{st | accent: accent}

      cond do
        # A key that isn't text ends the accent and goes on.
        nil in texts ->
          st |> text_input_send(sock, "", "") |> send_key(code, true)

        true ->
          preedit = if accent, do: Lepton.Accents.accent(accent), else: ""
          st = %{st | consumed: MapSet.put(st.consumed, code)} |> text_input_send(sock, Enum.join(texts), preedit)
          # With Alt held, a key the program sees: a lone Alt press and
          # release would open Firefox's menu bar.
          if band(st.mods, Keymap.alt()) != 0, do: st |> send_key(@key_unknown, true) |> send_key(@key_unknown, false), else: st
      end
    else
      _ -> nil
    end
  end

  # -- input sources and Korean ------------------------------------------------------------

  defp group(st), do: Lepton.Keyboard.group(st.kb)

  # Input sources changed (Super+Space, the taskbar, `keyboard`): a new
  # keymap when the layouts did, and the group for the focused program.
  defp set_keyboard(st, kb) do
    old = st.kb
    st = if kb != old, do: flush_compose(st), else: st
    st = %{st | kb: kb}
    # Caps Lock made a Ctrl: a Caps Lock that was on goes off.
    st = if Map.get(kb, :caps) == :ctrl, do: %{st | locked: band(st.locked, bnot(Keymap.caps()))}, else: st
    groups = Lepton.Keyboard.groups(kb.sources)

    st =
      if groups != Lepton.Keyboard.groups(old.sources) do
        {f, _, _} = st.keymap
        st = %{st | keymap: keymap_file(st.socket_path, groups)}
        {_, fd, size} = st.keymap

        for {sock, c} <- st.clients, not c.lepton, k <- keyboards(st, sock),
            do: emit(st, sock, k, "wl_keyboard", :keymap, [1, fd, size])

        :file.close(f)
        st
      else
        st
      end

    st =
      case st.keyboard_focus do
        {sock, _} ->
          for k <- keyboards(st, sock), do: emit(st, sock, k, "wl_keyboard", :modifiers, [next_serial(st), st.mods, 0, st.locked, group(st)])
          bump(st)

        nil ->
          st
      end

    # (the classic taskbar's indicator)
    st |> japanese_dictionary() |> schedule()
  end

  # Japanese converts with SKK's dictionary: fetched when Japanese is one
  # of the sources and it isn't here yet (`keyboard add ja` fetches it
  # too), and read before the first conversion.
  defp japanese_dictionary(st) do
    cond do
      "ja" not in st.kb.sources or st.ime_fetching ->
        st

      Lepton.Japanese.Dict.installed?() ->
        if st.kb.current == "ja", do: spawn(&Lepton.Japanese.Dict.preload/0)
        st

      true ->
        me = self()

        spawn(fn ->
          msg =
            case Lepton.Japanese.Dict.install() do
              :ok -> "Japanese: the dictionary is ready (Space converts to kanji)."
              {:error, why} -> "Japanese: couldn't download the dictionary (#{inspect(why)}): kana only. Try keyboard add ja."
            end

          send(me, {:notify, msg, [], nil})
          send(me, :ime_fetched)
        end)

        %{st | ime_fetching: true}
    end
  end

  defp text_inputs(st, sock), do: objects_of(st, sock, "zwp_text_input_v3")
  defp enabled_inputs(st, sock), do: Enum.filter(text_inputs(st, sock), &st.clients[sock].objects[&1].data.enabled)

  # The text inputs composed text goes to: those turned on, or a Lepton
  # terminal window's (it takes text without turning a field on, and
  # shows the preedit at its cursor: Lepton.Photon.Term).
  defp compose_inputs(st, sock) do
    case enabled_inputs(st, sock) do
      [] -> if st.clients[sock].lepton, do: text_inputs(st, sock), else: []
      ids -> ids
    end
  end

  # Korean and Japanese compose when the focused program has a text field
  # on, and in terminal windows; elsewhere (shortcuts) the keys are the US ones.
  defp composing?(st) do
    case st.keyboard_focus do
      {sock, _} ->
        Lepton.Keyboard.ime(st.kb.current) != nil and Map.get(st.kb, :native, true) and
          Enum.any?(compose_inputs(st, sock), &(not Map.get(st.clients[sock].objects[&1].data, :latin, false)))

      nil -> false
    end
  end

  # A key while composing, for the input method (Lepton.Hangul,
  # Lepton.Japanese: `key/2`), which uses it or finishes what it has and
  # lets it go on to the program (nil: the key goes on as it is).
  defp compose(st, code) do
    {sock, _} = st.keyboard_focus
    mod = Lepton.Keyboard.ime(st.kb.current)
    state = case st.compose do {^mod, s} -> s; _ -> mod.new() end

    case ime_event(st, code) do
      nil ->
        nil

      ev ->
        case mod.key(state, ev) do
          {:ok, new, done, preedit} ->
            %{st | compose: if(mod.empty?(new), do: nil, else: {mod, new}), consumed: MapSet.put(st.consumed, code)}
            |> text_input_send(sock, done, preedit)
            |> show_candidates()

          {:pass, _new, done} ->
            st = if st.compose != nil or done != "", do: text_input_send(st, sock, done, ""), else: st
            %{st | compose: nil} |> show_candidates() |> send_key(code, true)
        end
    end
  end

  # A key as the input methods take it: `{:text, "a"}`, `:space`, ... (`Lepton.Japanese`).
  defp ime_event(st, code) do
    shift? = band(st.mods, Keymap.shift()) != 0

    cond do
      Keymap.modifier(code) != nil or code == Keymap.capslock() -> nil
      band(st.mods, Keymap.ctrl() ||| Keymap.alt() ||| Keymap.super()) != 0 -> :other
      code == @key_space -> if shift?, do: :shift_space, else: :space
      code == @key_return -> :enter
      code == @key_backspace -> :backspace
      code == @key_esc -> :esc
      code == @key_left -> if shift?, do: :shift_left, else: :left
      code == @key_right -> if shift?, do: :shift_right, else: :right
      code == @key_up -> :up
      code == @key_down -> :down
      code in 59..68 -> {:f, code - 58}
      (text = Keymap.text(code, band(st.mods, Keymap.shift()))) && not control?(text) -> {:text, text}
      true -> :other
    end
  end

  # (Tab, Return and the like: keys, not text)
  defp control?(text), do: String.match?(text, ~r/[\x00-\x1f\x7f]/)

  defp flush_compose(%{compose: nil} = st), do: st

  defp flush_compose(%{compose: {mod, state}} = st) do
    st = %{st | compose: nil} |> show_candidates()

    case st.keyboard_focus do
      {sock, _} -> text_input_send(st, sock, mod.text(state), "")
      nil -> st
    end
  end

  # The input method keys: Korean's 한/영 (the Hangul key), 半角/全角 and Right
  # Alt switch between its script and English; a Japanese keyboard's かな
  # (the same key as 한/영), ひらがな and 変換 type kana, 英数 and 無変換 English.
  defp native_key(st, code) do
    japanese? = st.kb.current == "ja"

    cond do
      japanese? and code in [@key_hangeul, @key_hiragana, @key_henkan] -> run_binding(st, {:native, true})
      japanese? and code in [@key_hanja, @key_muhenkan] -> run_binding(st, {:native, false})
      code in [@key_hangeul, @key_zenkaku, @key_alt_r] -> run_binding(st, :toggle_native)
      true -> st
    end
  end

  # The Japanese candidates, while their list is open (Lepton.Photon.Candidates),
  # under the text field's cursor.
  defp show_candidates(st) do
    layer =
      with {mod, state} <- st.compose,
           {_, _, _} = c <- mod.candidates(state),
           {sock, _} = key <- st.keyboard_focus do
        at = candidate_place(st, sock, key)
        Lepton.Photon.Candidates.layer(c, at, Screen.rect_at(st.output, at))
      else
        _ -> nil
      end

    # (where the old list was, and where the new one is, drawn again)
    if layer == st.ime_layer, do: st, else: st |> damage_overlays() |> Map.put(:ime_layer, layer) |> damage_overlays() |> schedule()
  end

  # Below the text field's cursor (as the program said, set_cursor_rectangle),
  # in screen coordinates; without one, near the window's top-left.
  defp candidate_place(st, sock, key) do
    with %Win{} = win <- window(st, key),
         %Surface{} = s <- surface(st, key) do
      {ox, oy} = content_origin(st, win)
      {gx, gy} = geometry_origin(s)

      case Enum.find_value(compose_inputs(st, sock), &st.clients[sock].objects[&1].data[:rect]) do
        {x, y, _w, h} -> {ox - gx + x, oy - gy + y + h + 2}
        nil -> {ox + 16, oy + 32}
      end
    else
      _ -> {16, 16}
    end
  end

  # (preedit: "", the text with the cursor after it, or {text, from, to}:
  # the bytes from..to are the word being converted, highlighted)
  defp text_input_send(st, sock, done, preedit) do
    {text, from, to} =
      case preedit do
        {_, _, _} = p -> p
        "" -> {nil, 0, 0}
        p -> {p, byte_size(p), byte_size(p)}
      end

    for id <- compose_inputs(st, sock) do
      if done != "", do: emit(st, sock, id, "zwp_text_input_v3", :commit_string, [done])
      emit(st, sock, id, "zwp_text_input_v3", :preedit_string, [text, from, to])
      emit(st, sock, id, "zwp_text_input_v3", :done, [st.clients[sock].objects[id].data.commits])
    end

    st
  end

  defp run_binding(st, :quit) do
    send(self(), :quit)
    if st.owner, do: send(st.owner, {:photon_quit, self()})
    st
  end

  defp run_binding(st, :terminal), do: launch(st, [])

  # Dictation on or off (from a process of its own: it starts ffmpeg, it may speak).
  defp run_binding(st, :dictation) do
    user = Process.get(:lepton_user)
    me = self()

    spawn(fn ->
      case Lepton.Dictation.toggle(user) do
        {:error, why} ->
          send(me, {:notify, "Dictation: " <> why, [app: "Dictation"], nil})
          Lepton.Speech.speak("Dictation: " <> why, language: "en")

        _ ->
          :ok
      end
    end)

    st
  end

  defp run_binding(st, {:shot, :region}), do: if(st.selecting, do: st, else: start_selecting(st, :key))
  defp run_binding(st, {:shot, target}), do: shoot(st, target)

  defp run_binding(st, :next_source) do
    {:ok, kb} = Lepton.Keyboard.next()
    set_keyboard(st, kb)
  end

  defp run_binding(st, :toggle_native) do
    {:ok, kb} = Lepton.Keyboard.toggle_native()
    set_keyboard(st, kb)
  end

  defp run_binding(st, {:native, on?}) do
    {:ok, kb} = Lepton.Keyboard.set_native(on?)
    set_keyboard(st, kb)
  end
  defp run_binding(st, :menu), do: %{st | wm_state: st.wm.menu(st.wm_state, wm_info(st))} |> schedule()

  # Ctrl+Alt+Space: the window manager's search (classic: find an app or a window).
  defp run_binding(st, :search) do
    if function_exported?(st.wm, :search, 2), do: %{st | wm_state: st.wm.search(st.wm_state, wm_info(st))} |> schedule(), else: st
  end

  defp run_binding(st, :next) do
    case Enum.filter(st.windows, &(&1.kind == :toplevel)) do
      [first | _] = all when length(all) > 1 -> st |> restore(first.key) |> focus(first.key)
      [only] -> st |> restore(only.key) |> focus(only.key)
      _ -> st
    end
  end


  # The volume keys set the system's volume (Lepton.Sound).
  defp run_binding(st, {:volume, :mute}), do: tap(st, fn _ -> Lepton.Sound.mute(:toggle) end) |> schedule()
  defp run_binding(st, {:volume, delta}), do: tap(st, fn _ -> Lepton.Sound.change(delta) end) |> schedule()

  # The focused window moves to the next (or previous) display, at the same
  # place on it; a maximized window fills the new display.
  # (Alt+Shift+Right/Left: the next display in order, round and round;
  # Ctrl+Alt+Right/Left: the display to the right or left of this one, if any)
  defp run_binding(st, {:display, how}) do
    rects = Screen.rects(st.output)

    with key when key != nil <- st.keyboard_focus,
         %Win{kind: :toplevel} = w <- window(st, key),
         true <- length(rects) > 1,
         from = Screen.rect_at(st.output, {w.x + 40, w.y + 8}),
         {tx, ty, tw, th} <- next_display(rects, from, how) do
      {fx, fy, _, _} = from
      st = damage_window(st, key)

      st =
        cond do
          w.fullscreen ->
            st |> put_window(%{w | x: tx, y: ty}) |> reconfigure(key)

          w.maximized ->
            st |> put_window(%{w | x: tx, y: ty}) |> replace_maximized(key)

          true ->
            # (at the same place on the new display, but all of its title bar on it)
            {_, _, fw, _} = window_rect(st, w, surface(st, key))
            x = (w.x - fx + tx) |> min(tx + tw - fw) |> max(tx)
            y = (w.y - fy + ty) |> min(ty + th - 20) |> max(ty)
            st |> put_window(%{w | x: x, y: y}) |> keep_in_work_area(key)
        end

      damage_window(st, key)
    else
      _ -> st
    end
  end

  defp run_binding(st, {:arrange, tile}), do: if(st.keyboard_focus, do: arrange(st, st.keyboard_focus, tile), else: st)

  defp run_binding(st, :close), do: if(st.keyboard_focus, do: close(st, st.keyboard_focus), else: st)

  # The display a window moves to from `from`: `step` along the list, or the
  # nearest one beside it (`{:beside, :left | :right}`; those overlapping
  # it vertically first), nil when there's none that way.
  defp next_display(rects, from, step) when is_integer(step) do
    i = Enum.find_index(rects, &(&1 == from)) || 0
    Enum.at(rects, rem(i + step + length(rects), length(rects)))
  end

  defp next_display(rects, {fx, fy, fw, fh}, {:beside, side}) do
    rects
    |> Enum.filter(fn {x, _, w, _} -> if side == :left, do: x + w <= fx, else: x >= fx + fw end)
    |> Enum.min_by(
      fn {x, y, w, h} ->
        apart = if side == :left, do: fx - (x + w), else: x - (fx + fw)
        {if(y < fy + fh and y + h > fy, do: 0, else: 1), apart, abs(y - fy)}
      end,
      fn -> nil end
    )
  end

  # The new client talks to us: start it from another process.
  defp launch(st, opts) do
    if st.spawn, do: spawn(fn -> st.spawn.(opts) end)
    st
  end

  defp send_key(st, code, pressed?) do
    case st.keyboard_focus do
      {sock, _} ->
        for k <- keyboards(st, sock) do
          emit(st, sock, k, "wl_keyboard", :key, [next_serial(st), now(st), code, if(pressed?, do: 1, else: 0)])
          if Keymap.modifier(code) || code == 58, do: emit(st, sock, k, "wl_keyboard", :modifiers, [next_serial(st), st.mods, 0, st.locked, group(st)])
        end

        bump(st)

      nil ->
        st
    end
  end

  defp pointers(st, sock), do: objects_of(st, sock, "wl_pointer")
  defp keyboards(st, sock), do: objects_of(st, sock, "wl_keyboard")

  defp objects_of(st, sock, iface) do
    case st.clients[sock] do
      nil -> []
      c -> for {id, %{iface: ^iface}} <- c.objects, do: id
    end
  end

  defp now(st), do: band(System.monotonic_time(:millisecond) - st.started, 0xFFFFFFFF)
  defp next_serial(st), do: st.serial + 1
  defp bump(st), do: %{st | serial: st.serial + 1}

  # -- clients ---------------------------------------------------------------------------------

  defp emit(st, sock, id, iface, event, args) do
    {op, types} = Protocol.event_op(iface, event)
    {data, fds} = Wire.encode(id, op, types, args)

    if Map.has_key?(st.clients, sock) do
      case Conn.send_data(sock, data, fds) do
        :ok -> :ok
        {:error, _} -> send(self(), {:wl_closed, sock})
      end
    end

    st
  end

  defp protocol_error(st, sock, id, code, message) do
    Logger.debug("photon: protocol error: #{message}")
    emit(st, sock, 1, "wl_display", :error, [id, code, message])
    disconnect(st, sock)
  end

  defp disconnect(st, sock) do
    case st.clients[sock] do
      nil ->
        st

      c ->
        st = Enum.reduce(st.windows, st, fn w, st -> if elem(w.key, 0) == sock, do: unmap(st, w.key), else: st end)
        for {_, %{file: f}} <- c.pools, do: :file.close(f)
        Enum.each(c.fds, &Conn.close_fd/1)
        :socket.close(sock)
        st = %{st | clients: Map.delete(st.clients, sock), frame_callbacks: Enum.reject(st.frame_callbacks, &(elem(&1, 0) == sock))}
        st = if match?({^sock, _}, st.pointer_focus), do: %{st | pointer_focus: nil}, else: st

        st = if match?({:client, {^sock, _}}, st.selection), do: %{st | selection: nil}, else: st

        st =
          case st.grab do
            {:drag, %{client: ^sock}} -> %{st | grab: nil}
            {:drag, %{target: %{sock: ^sock}} = drag} -> %{st | grab: {:drag, %{drag | target: nil}}}
            _ -> st
          end

        if match?({^sock, _}, st.keyboard_focus), do: %{st | keyboard_focus: nil, compose: nil, accent: nil} |> show_candidates(), else: st
    end
  end

  # -- screenshots (Lepton.Photon.Shot) ------------------------------------------------------

  defp super_shift?(st), do: band(st.mods, Keymap.super()) != 0 and band(st.mods, Keymap.shift()) != 0

  # The overlays: the region being picked, and the notice. Neither is in a
  # screenshot: they go before one is read back.
  defp shot_layers(st) do
    outline = with(%{rect: r} when r != nil <- st.selecting, do: Shot.outline(r), else: (_ -> []))
    outline ++ Enum.map(Enum.reverse(st.notice_layers), &elem(&1, 1)) ++ List.wrap(st.ime_layer)
  end

  defp rect_of(l), do: {l.x, l.y, l.w, l.h}

  # Read back from the displays without the overlays or the pointer, which
  # comes back with the next frame.
  defp capture_shot(st, target) do
    st = damage_overlays(st) |> damage_cursor()
    # (the notifications come back after it)
    layers = st.notice_layers
    st = %{st | notice_layers: [], hide_cursor: true} |> repaint()
    st = %{st | hide_cursor: false, notice_layers: layers} |> damage_overlays() |> damage_cursor() |> schedule()

    case shot_rect(st, target) do
      {:ok, {x, y, w, h} = r} -> {{:ok, Output.png(Screen.read(st.output, x, y, w, h), w, h), r}, st}
      {:error, _} = e -> {e, st}
    end
  end

  defp damage_overlays(st) do
    rects = for l <- shot_layers(st), do: rect_of(l)
    Enum.reduce(rects, st, &damage(&2, &1))
  end

  defp shot_rect(st, :screen), do: {:ok, {0, 0, st.output.width, st.output.height}}

  defp shot_rect(st, {:display, n}) do
    case Enum.at(Screen.rects(st.output), n) do
      nil -> {:error, "no display #{n}"}
      r -> {:ok, r}
    end
  end

  defp shot_rect(st, :window) do
    with key when key != nil <- st.keyboard_focus,
         %Win{} = w <- window(st, key),
         %Surface{} = s <- surface(st, key),
         r when r != nil <- Shot.clip(window_rect(st, w, s), st.output.width, st.output.height) do
      {:ok, r}
    else
      _ -> {:error, "no window has the focus"}
    end
  end

  defp shot_rect(st, {:rect, x, y, w, h}) do
    case Shot.clip({x, y, w, h}, st.output.width, st.output.height) do
      nil -> {:error, "the region is outside the desktop"}
      r -> {:ok, r}
    end
  end

  # A screenshot from the keys: saved by the session's function, out of
  # Photon's way, which then says where (a notice).
  defp shoot(st, target) do
    case capture_shot(st, target) do
      {{:ok, png, _}, st} ->
        me = self()

        case st.shot_save do
          nil -> show_notice(st, "Screenshots are saved by the photon command")
          save -> tap(st, fn _ -> spawn(fn -> send(me, {:notice, shot_message(save.(png))}) end) end)
        end

      {{:error, msg}, st} ->
        show_notice(st, "Screenshot: " <> msg)
    end
  end

  defp shot_message({:ok, where}), do: "Screenshot saved: " <> where
  defp shot_message({:error, msg}), do: "Screenshot not saved: " <> msg

  defp show_notice(st, text), do: st |> add_notice(text, []) |> elem(0)

  # A notification up (or one updated: `:replaces`), newest on top; the
  # oldest beyond five go (they're in the history).
  defp add_notice(st, summary, opts) do
    replaces = opts[:replaces]
    existing = replaces not in [nil, 0] && Enum.any?(st.showing, &(&1.id == replaces))
    {id, st} = if existing, do: {replaces, st}, else: {st.notice_id + 1, %{st | notice_id: st.notice_id + 1}}
    n = Notices.new(id, summary, opts)

    showing = if existing, do: Enum.map(st.showing, &if(&1.id == id, do: n, else: &1)), else: [n | st.showing]
    {showing, gone} = Enum.split(showing, Notices.max_showing())
    history = Enum.take([n | Enum.reject(st.notice_history, &(&1.id == id))], Notices.history_size())
    watchers = if opts[:notify], do: Map.put(st.notice_watchers, id, opts[:notify]), else: st.notice_watchers

    if t = st.notice_timers[id], do: Process.cancel_timer(elem(t, 0))

    timers =
      case Notices.duration(n) do
        :infinity ->
          Map.delete(st.notice_timers, id)

        ms ->
          ref = make_ref()
          Map.put(st.notice_timers, id, {Process.send_after(self(), {:notice_off, id, ref}, ms), ref})
      end

    st = %{st | showing: showing, notice_history: history, notice_watchers: watchers, notice_timers: timers}
    st = Enum.reduce(gone, st, &forget_notice(&2, &1.id, 1))
    {relayout_notices(st), id}
  end

  # Take one down: the ones below move up.
  defp remove_notice(st, id, reason) do
    if Enum.any?(st.showing, &(&1.id == id)) do
      %{st | showing: Enum.reject(st.showing, &(&1.id == id))} |> forget_notice(id, reason) |> relayout_notices()
    else
      st
    end
  end

  defp forget_notice(st, id, reason) do
    if t = st.notice_timers[id], do: Process.cancel_timer(elem(t, 0))
    if pid = st.notice_watchers[id], do: send(pid, {:notice_closed, id, reason})
    %{st | notice_timers: Map.delete(st.notice_timers, id), notice_watchers: Map.delete(st.notice_watchers, id)}
  end

  defp relayout_notices(st) do
    st = damage_overlays(st)
    %{st | notice_layers: Notices.layout(st.showing, st.output.width)} |> damage_overlays() |> schedule()
  end

  # Picking a region: `to` is a caller of select/1 or :key (then the
  # screenshot is taken and saved as with Print).
  defp start_selecting(st, to) do
    st = damage_overlays(st)

    text =
      case to do
        {:share, _} -> "Share in the call: click a window, drag a region, or press Enter for the whole screen (Esc: cancel)"
        _ -> "Drag to pick a region, or click a window (Esc: cancel)"
      end

    %{st | selecting: %{to: to, start: nil, rect: nil}} |> show_notice(text)
  end

  defp select_motion(%{selecting: %{start: nil}} = st), do: st

  defp select_motion(%{selecting: sel} = st) do
    st = damage_overlays(st)
    st = %{st | selecting: %{sel | rect: Shot.rect(sel.start, st.pointer)}}
    damage_overlays(st) |> schedule()
  end

  @btn_left 0x110

  defp select_button(st, @btn_left, true) do
    sel = st.selecting
    st = damage_overlays(st)
    %{st | selecting: %{sel | start: st.pointer, rect: Shot.rect(st.pointer, st.pointer)}} |> schedule()
  end

  defp select_button(%{selecting: %{start: start}} = st, @btn_left, false) when start != nil do
    {_, _, w, h} = rect = Shot.rect(start, st.pointer)

    click? = w < 4 and h < 4

    case {st.selecting.to, click? && under_pointer(st)} do
      # Sharing, a click: the window under the pointer, or the whole screen.
      {{:share, _}, {win, _, _}} -> finish_selecting(st, {:pick, {:window, win.key, (surface(st, win.key) || %{title: nil}).title || ""}})
      {{:share, _}, nil} -> finish_selecting(st, {:pick, :screen})
      # A click, not a drag: the window under the pointer (or the display).
      {_, {win, _, _}} -> finish_selecting(st, Shot.clip(window_rect(st, win, surface(st, win.key)), st.output.width, st.output.height) || :cancel)
      {_, nil} -> finish_selecting(st, Shot.clip(Screen.rect_at(st.output, st.pointer), st.output.width, st.output.height) || :cancel)
      {_, false} -> finish_selecting(st, Shot.clip(rect, st.output.width, st.output.height) || :cancel)
    end
  end

  # Another button cancels.
  defp select_button(st, _code, true), do: finish_selecting(st, :cancel)
  defp select_button(st, _code, false), do: st

  defp finish_selecting(st, result) do
    to = st.selecting.to
    st = damage_overlays(st)
    st = %{st | selecting: nil} |> schedule()

    case {to, result} do
      # (sharing: what was picked; a dragged region as a rectangle)
      {{:share, from}, :cancel} -> tap(st, fn _ -> GenServer.reply(from, :cancel) end)
      {{:share, from}, {:pick, target}} -> tap(st, fn _ -> GenServer.reply(from, {:ok, target}) end)
      {{:share, from}, {x, y, w, h}} -> tap(st, fn _ -> GenServer.reply(from, {:ok, {:rect, x, y, w, h}}) end)
      {:key, :cancel} -> show_notice(st, "Screenshot canceled")
      {:key, rect} -> shoot(st, Tuple.insert_at(rect, 0, :rect))
      {from, :cancel} -> tap(st, fn _ -> GenServer.reply(from, :cancel) end)
      {from, rect} -> tap(st, fn _ -> GenServer.reply(from, {:ok, rect}) end)
    end
  end
end
