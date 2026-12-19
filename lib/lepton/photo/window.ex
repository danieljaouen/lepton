defmodule Lepton.Photo.Window do
  @moduledoc """
  Photo's window: a Wayland client (as `Lepton.Reader.Window` is) showing
  `Lepton.Photo.UI`. The slow work is done by processes of their own, so
  the window always answers: a picture is decoded (`Lepton.Photo.load/2`;
  asking for another stops it), the part in sight drawn
  (`Lepton.Photo.view/5`), its QR codes looked for, a folder listed, its
  thumbnails made, a few at a time.
  """

  use GenServer, restart: :temporary

  import Bitwise

  alias Lepton.Photo
  alias Lepton.Photo.UI
  alias Lepton.Wayland.{Client, Keymap}

  @repeat_delay 400
  @repeat_rate 40
  @thumbs_at_once 4

  @doc """
  Open the window. Options: `:env` (`WAYLAND_DISPLAY`, `XDG_RUNTIME_DIR`,
  `HOME`), `:user`, `:size` (`{w, h}`), `:open` (files, or a folder, to show).
  """
  def start(opts), do: GenServer.start(__MODULE__, opts)

  @doc false
  def ui(pid), do: GenServer.call(pid, :ui)

  @impl true
  def init(opts) do
    env = Keyword.fetch!(opts, :env)

    case Client.connect(Lepton.Wayland.Conn.socket_path(env)) do
      {:ok, c} -> {:ok, setup(c, opts)}
      {:error, reason} -> {:stop, {:connect, reason}}
    end
  end

  defp setup(c, opts) do
    env = opts[:env]
    home = env["HOME"] || "/root"
    {c, globals} = Client.registry(c)
    {c, compositor} = Client.bind(c, "wl_compositor", 4)
    {c, shm} = if Map.has_key?(globals, "lepton_shm"), do: Client.bind(c, "lepton_shm", 1), else: Client.bind(c, "wl_shm", 1)
    {c, wm} = Client.bind(c, "xdg_wm_base", 1)
    {c, seat} = if Map.has_key?(globals, "wl_seat"), do: Client.bind(c, "wl_seat", 5), else: {c, nil}
    {c, surface} = Client.create(c, compositor, :create_surface, "wl_surface")
    {c, xdg} = Client.create(c, wm, :get_xdg_surface, "xdg_surface", [:new, surface])
    {c, top} = Client.create(c, xdg, :get_toplevel, "xdg_toplevel")
    c = c |> Client.request(top, :set_title, ["Photo"]) |> Client.request(top, :set_app_id, ["lepton.photo"])
    c = Client.request(c, surface, :commit, [])
    {w, h} = opts[:size] || {1000, 760}
    {ui, effects} = UI.new(w: w, h: h, home: home, open: opts[:open])

    st = %{
      c: c,
      ids: %{shm: shm, wm: wm, seat: seat, surface: surface, xdg: xdg, top: top, keyboard: nil, pointer: nil},
      ui: ui,
      user: opts[:user] || "root",
      home: home,
      env: env,
      dir: env["XDG_RUNTIME_DIR"] || System.tmp_dir!(),
      configured: false,
      pending_size: nil,
      buffer: nil,
      busy: false,
      dirty: true,
      mods: 0,
      group: 0,
      repeat: nil,
      pointer: {0, 0},
      axis: 0,
      title: "Photo",
      # the processes at work: decoding a picture, looking for its codes,
      # drawing (what), and making thumbnails (`%{path => pid}`)
      loader: nil,
      scanner: nil,
      drawing: nil,
      making: %{},
      thumbs: %{},
      tick: nil
    }

    Enum.reduce(effects, st, &effect(&2, &1)) |> after_change()
  end

  # A process for slow work: what `fun` gives is sent here as `{tag, result}`.
  # It ends with the window; trouble in it is an answer too.
  defp work(tag, fun) do
    me = self()

    spawn(fn ->
      worker = self()

      spawn(fn ->
        w = Process.monitor(worker)
        p = Process.monitor(me)

        receive do
          # (one that broke down is an answer too; `:killed`: no longer wanted)
          {:DOWN, ^w, _, _, reason} -> if reason not in [:normal, :killed], do: send(me, {tag, {:error, "it went wrong"}})
          {:DOWN, ^p, _, _, _} -> Process.exit(worker, :kill)
        end
      end)

      result =
        try do
          fun.()
        rescue
          e -> {:error, Exception.message(e)}
        end

      send(me, {tag, result})
    end)
  end

  # -- events ------------------------------------------------------------------------------------

  @impl true
  def handle_call(:ui, _from, st), do: {:reply, st.ui, st}

  @impl true
  def handle_info({:wl_data, sock, data, fds}, %{c: %{sock: sock}} = st) do
    {events, c} = Client.handle_data(st.c, data, fds)
    {:noreply, Enum.reduce(events, %{st | c: c}, &event/2) |> after_change()}
  end

  def handle_info({:wl_closed, _}, st), do: {:stop, :normal, st}

  def handle_info({:repeat, code}, %{repeat: {code, _}} = st) do
    st = key(st, code)
    {:noreply, %{st | repeat: {code, Process.send_after(self(), {:repeat, code}, @repeat_rate)}} |> after_change()}
  end

  def handle_info({{:list, dir}, result}, st), do: {:noreply, st |> ui({:listed, dir, result}) |> after_change()}

  def handle_info({{:load, path, turn}, result}, st) do
    if path == st.ui.loading and turn == st.ui.turn do
      st = %{ui(st, {:loaded, path, result}) | loader: nil, drawing: nil}
      # (the last one's pixels are let go of now, not when this process next tidies up)
      :erlang.garbage_collect()

      st =
        case result do
          {:ok, img} -> %{st | scanner: work({:codes, path, turn}, fn -> Photo.codes(img) end)}
          _ -> st
        end

      {:noreply, st |> animate() |> after_change()}
    else
      {:noreply, st}
    end
  end

  def handle_info({{:codes, path, turn}, codes}, st) do
    codes = if is_list(codes), do: codes, else: []
    {:noreply, %{ui(st, {:codes, path, turn, codes}) | scanner: nil} |> after_change()}
  end

  def handle_info({{:view, key, at}, rows}, %{drawing: key} = st) do
    st = %{st | drawing: nil}
    # (one that couldn't be drawn is left empty, not tried again and again)
    view = if match?({:error, _}, rows), do: %{key: key, rows: {}, x: 0, y: 0, w: 0, h: 0}, else: Map.merge(at, %{key: key, rows: rows})
    {:noreply, st |> ui({:view, view}) |> after_change()}
  end

  def handle_info({{:thumb, path}, result}, st) do
    {tw, th} = UI.thumb()

    thumb =
      case result do
        {:ok, %{w: w, h: h, frames: frames}} when w <= tw and h <= th -> (p = elem(frames, 0); {w, h, for(y <- 0..(h - 1), do: binary_part(p, y * w * 4, w * 4)) |> List.to_tuple()})
        _ -> :none
      end

    {:noreply, %{st | thumbs: Map.put(st.thumbs, path, thumb), making: Map.delete(st.making, path), dirty: true} |> after_change()}
  end

  def handle_info({:frame, ref}, %{tick: ref} = st), do: {:noreply, st |> ui(:next_frame) |> animate() |> after_change()}
  def handle_info(_msg, st), do: {:noreply, st}

  @impl true
  def terminate(_reason, st) do
    Client.close(st.c)
    :ok
  end

  # -- the UI ------------------------------------------------------------------------------------

  defp ui(st, event) do
    {new, effects} = UI.handle(st.ui, event)
    Enum.reduce(effects, %{st | ui: new, dirty: true}, &effect(&2, &1))
  end

  defp effect(st, {:list, dir}) do
    user = st.user
    work({:list, dir}, fn -> Photo.list(dir, user) end)
    st
  end

  # (the picture being decoded, or looked through, isn't wanted any more)
  defp effect(st, {:load, path, turn}) do
    # (asked, as it may be in the middle of starting ImageMagick)
    if st.loader, do: send(st.loader, :stop)
    if st.scanner, do: Process.exit(st.scanner, :kill)
    user = st.user
    %{st | scanner: nil, loader: work({:load, path, turn}, fn -> if(Photo.installed?(), do: Photo.load(path, user: user, turn: turn), else: {:error, "ImageMagick isn't installed (sudo app install imagemagick)"}) end)}
  end

  defp effect(st, {:copy, text}) do
    Lepton.Clipboard.put(text)
    st
  end

  # A link: in Firefox; to install it first, in a terminal window.
  defp effect(st, {:url, url}) do
    ctx = %Lepton.Ctx{user: st.user, env: st.env, cwd: st.home}

    if Lepton.Apps.installed?("firefox") do
      spawn(fn ->
        {:ok, out} = StringIO.open("")
        {_, cmd} = Lepton.Commands.lookup("firefox")
        Lepton.Commands.invoke(cmd, [url], %{ctx | stdout: out, stderr: out})
      end)
    else
      command = "firefox '" <> String.replace(url, "'", "'\\''") <> "' || read -p 'Press Enter to close this window. ' answer"
      Lepton.Photon.Term.start(env: st.env, user: st.user, cwd: st.home, command: command, title: "Firefox")
    end

    st
  end

  defp effect(st, :close) do
    send(self(), {:wl_closed, st.c.sock})
    st
  end

  # A picture that moves: its next frame, when this one has had its time.
  defp animate(%{ui: %{image: %{frames: frames, delays: delays}} = ui} = st) when tuple_size(frames) > 1 do
    ref = make_ref()
    Process.send_after(self(), {:frame, ref}, elem(delays, ui.frame))
    %{st | tick: ref}
  end

  defp animate(st), do: %{st | tick: nil}

  # After each change: the part of the picture in sight drawn, if it isn't
  # the one shown; thumbnails made; the title.
  defp after_change(st), do: st |> draw_view() |> make_thumbs() |> title() |> maybe_draw()

  defp draw_view(%{drawing: nil} = st) do
    shown = st.ui.view && st.ui.view.key

    case UI.wanted(st.ui) do
      %{key: key} = want when key != shown ->
        %{w: w, h: h, frames: frames} = st.ui.image
        pixels = elem(frames, want.frame)
        {vw, vh} = want.size
        {x, y} = UI.drawn_at(st.ui)
        work({:view, key, %{x: x, y: y, w: vw, h: vh}}, fn -> Photo.view(pixels, {w, h}, want.scale, want.from, want.size) end)
        %{st | drawing: key}

      _ ->
        st
    end
  end

  defp draw_view(st), do: st

  defp make_thumbs(st) do
    room = @thumbs_at_once - map_size(st.making)

    if room > 0 and st.ui.screen == :folder do
      user = st.user
      size = UI.thumb()

      st.ui
      |> UI.in_sight()
      |> Enum.reject(&(Map.has_key?(st.thumbs, &1) or Map.has_key?(st.making, &1)))
      |> Enum.take(room)
      |> Enum.reduce(st, fn path, st ->
        pid = work({:thumb, path}, fn -> if(Photo.installed?(), do: Photo.load(path, user: user, thumb: size), else: {:error, "ImageMagick isn't installed"}) end)
        %{st | making: Map.put(st.making, path, pid)}
      end)
    else
      st
    end
  end

  defp title(st) do
    t = if st.ui.screen == :picture, do: Photo.visible(Path.basename(Enum.at(st.ui.list, st.ui.index))) <> " - Photo", else: "Photo"
    if t == st.title, do: st, else: %{st | c: Client.request(st.c, st.ids.top, :set_title, [t]), title: t}
  end

  # -- Wayland -----------------------------------------------------------------------------------

  defp event({_, "xdg_toplevel", :configure, [w, h, _states]}, st), do: %{st | pending_size: if(w > 0 and h > 0, do: {w, h})}

  defp event({_, "xdg_toplevel", :close, []}, st) do
    send(self(), {:wl_closed, st.c.sock})
    st
  end

  defp event({_, "xdg_surface", :configure, [serial]}, st) do
    st = %{st | c: Client.request(st.c, st.ids.xdg, :ack_configure, [serial]), configured: true}

    case st.pending_size do
      {w, h} when {w, h} != {st.ui.w, st.ui.h} -> %{ui(st, {:resize, w, h}) | buffer: free_buffer(st), busy: false, dirty: true, pending_size: nil}
      _ -> %{st | pending_size: nil}
    end
  end

  defp event({_, "wl_seat", :capabilities, [caps]}, st) do
    st = if band(caps, 2) != 0 and st.ids.keyboard == nil, do: create_input(st, :get_keyboard, "wl_keyboard", :keyboard), else: st
    if band(caps, 1) != 0 and st.ids.pointer == nil, do: create_input(st, :get_pointer, "wl_pointer", :pointer), else: st
  end

  defp event({_, "wl_keyboard", :modifiers, [_serial, depressed, latched, locked, group]}, st), do: %{st | mods: depressed ||| latched ||| locked, group: group}

  defp event({_, "wl_keyboard", :key, [_serial, _time, code, 1]}, st) do
    st = cancel_repeat(st)
    st = key(st, code)
    if Keymap.modifier(code) == nil and code != Keymap.capslock(), do: %{st | repeat: {code, Process.send_after(self(), {:repeat, code}, @repeat_delay)}}, else: st
  end

  defp event({_, "wl_keyboard", :key, [_serial, _time, code, 0]}, st) do
    if match?({^code, _}, st.repeat), do: cancel_repeat(st), else: st
  end

  defp event({_, "wl_keyboard", :leave, _}, st), do: cancel_repeat(st)
  defp event({_, "wl_pointer", :enter, [_serial, _surface, x, y]}, st), do: %{st | pointer: {trunc(x), trunc(y)}}

  defp event({_, "wl_pointer", :motion, [_time, x, y]}, st) do
    st = %{st | pointer: {trunc(x), trunc(y)}}
    if st.ui.drag, do: ui(st, {:motion, trunc(x), trunc(y)}), else: st
  end

  defp event({_, "wl_pointer", :button, [_serial, _time, 0x110, down]}, st) do
    {x, y} = st.pointer
    ui(st, {if(down == 1, do: :press, else: :release), x, y})
  end

  # Scrolling: a step for each 10 units (a wheel's notch; a touchpad sends
  # many small amounts, which add up).
  defp event({_, "wl_pointer", :axis, [_time, 0, v]}, st) when v != 0 do
    acc = if st.axis * v < 0, do: v, else: st.axis + v
    n = trunc(acc / 10)
    {x, y} = st.pointer
    Enum.reduce(List.duplicate(if(n > 0, do: 1, else: -1), abs(n)), %{st | axis: acc - n * 10}, &ui(&2, {:wheel, &1, x, y}))
  end

  defp event({id, "wl_buffer", :release, _}, %{buffer: %{id: id}} = st), do: %{st | busy: false}
  defp event(_event, st), do: st

  defp create_input(st, req, iface, key) do
    {c, id} = Client.create(st.c, st.ids.seat, req, iface)
    %{st | c: c, ids: Map.put(st.ids, key, id)}
  end

  defp cancel_repeat(%{repeat: {_, ref}} = st) do
    Process.cancel_timer(ref)
    %{st | repeat: nil}
  end

  defp cancel_repeat(st), do: st

  defp key(st, code) do
    case Keymap.key_name(code, st.mods, st.group) do
      nil -> st
      name -> ui(st, {:key, name, st.mods})
    end
  end

  # -- drawing -----------------------------------------------------------------------------------

  defp maybe_draw(%{configured: false} = st), do: st
  defp maybe_draw(%{busy: true} = st), do: st
  defp maybe_draw(%{dirty: false} = st), do: st

  defp maybe_draw(st) do
    {rows, ui} = UI.frame(st.ui, st.thumbs)
    st = ensure_buffer(%{st | ui: ui, dirty: false})
    :ok = :file.pwrite(st.buffer.file, 0, rows)
    c = Client.request(st.c, st.ids.surface, :damage_buffer, [0, 0, ui.w, ui.h])
    c = Client.request(c, st.ids.surface, :attach, [st.buffer.id, 0, 0])
    c = Client.request(c, st.ids.surface, :commit, [])
    %{st | c: c, busy: true}
  end

  defp ensure_buffer(%{buffer: nil} = st) do
    %{w: w, h: h} = st.ui
    {c, pool, file} = Client.shm_pool(st.c, st.ids.shm, w * h * 4, st.dir)
    {c, id} = Client.create(c, pool, :create_buffer, "wl_buffer", [:new, 0, w, h, w * 4, 1])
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
