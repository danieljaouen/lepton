defmodule Lepton.Reader.Window do
  @moduledoc """
  The Reader's window: a Wayland client (as `Lepton.Vault.App` is)
  showing `Lepton.Reader.UI`, with two MuPDFs (`Lepton.Reader.Engine`)
  running as the user: one for the book open, one reading the library's
  titles, authors and covers, so a book opens while the covers come.

  It asks for whatever the UI wants and isn't there: the book laid out
  for the window (EPUB), then the page (`UI.wanted/1`), one request of
  each at a time, so that holding a key down turns pages as fast as
  MuPDF draws them. Pages come back as PPM files in the user's runtime
  folder. Where you are in each book, and the settings, are written
  every few seconds while they change, and when the window closes.
  """

  use GenServer, restart: :temporary

  import Bitwise

  alias Lepton.Reader
  alias Lepton.Reader.{Engine, UI}
  alias Lepton.Wayland.{Client, Keymap}

  @repeat_delay 400
  @repeat_rate 40

  @doc """
  Open the window. Options: `:env` (`WAYLAND_DISPLAY`, `XDG_RUNTIME_DIR`,
  `HOME`), `:user`, `:size` (`{w, h}`), `:open` (a book to open first).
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
    user = opts[:user] || "root"
    home = env["HOME"] || "/root"
    {c, globals} = Client.registry(c)
    {c, compositor} = Client.bind(c, "wl_compositor", 4)
    {c, shm} = if Map.has_key?(globals, "lepton_shm"), do: Client.bind(c, "lepton_shm", 1), else: Client.bind(c, "wl_shm", 1)
    {c, wm} = Client.bind(c, "xdg_wm_base", 1)
    {c, seat} = if Map.has_key?(globals, "wl_seat"), do: Client.bind(c, "wl_seat", 5), else: {c, nil}
    {c, surface} = Client.create(c, compositor, :create_surface, "wl_surface")
    {c, xdg} = Client.create(c, wm, :get_xdg_surface, "xdg_surface", [:new, surface])
    {c, top} = Client.create(c, xdg, :get_toplevel, "xdg_toplevel")
    c = c |> Client.request(top, :set_title, ["Reader"]) |> Client.request(top, :set_app_id, ["lepton.reader"])
    c = Client.request(c, surface, :commit, [])
    {w, h} = opts[:size] || {1000, 760}
    :timer.send_interval(2000, :tick)
    dir = env["XDG_RUNTIME_DIR"] || System.tmp_dir!()

    st = %{
      c: c,
      ids: %{shm: shm, wm: wm, seat: seat, surface: surface, xdg: xdg, top: top, keyboard: nil, pointer: nil},
      ui: UI.new(w: w, h: h, user: user, home: home, settings: Reader.load_settings(home)),
      user: user,
      home: home,
      env: env,
      dir: dir,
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
      title: "Reader",
      # the book's MuPDF and what it was asked, in order; the library's
      doc: nil,
      doc_q: :queue.new(),
      lib: nil,
      lib_q: :queue.new(),
      rendering: nil,
      laying_out: nil,
      page_file: Path.join(dir, "lepton-reader-#{System.unique_integer([:positive])}.ppm"),
      covers: %{},
      cache: nil,
      cache_dirty: false,
      scanned: false
    }

    case opts[:open] do
      nil -> scan(st)
      path -> effect(%{st | ui: %{st.ui | busy: "Opening #{Path.basename(path)}..."}}, {:open, path})
    end
  end

  # -- events ----------------------------------------------------------------------------------

  @impl true
  def handle_call(:ui, _from, st), do: {:reply, st.ui, st}

  @impl true
  def handle_info({:wl_data, sock, data, fds}, %{c: %{sock: sock}} = st) do
    {events, c} = Client.handle_data(st.c, data, fds)
    {:noreply, Enum.reduce(events, %{st | c: c}, &event/2) |> after_change()}
  end

  def handle_info({:wl_closed, _}, st), do: {:stop, :normal, st}

  def handle_info({:library, books, covers, cache}, st) do
    st = %{st | covers: Map.merge(covers, st.covers), cache: cache}
    st = ui(st, {:books, books})
    {:noreply, read_meta(st, books) |> after_change()}
  end

  def handle_info(:tick, st), do: {:noreply, save(st)}

  def handle_info({:repeat, code}, %{repeat: {code, _}} = st) do
    st = key(st, code)
    {:noreply, %{st | repeat: {code, Process.send_after(self(), {:repeat, code}, @repeat_rate)}} |> after_change()}
  end

  def handle_info({port, _} = msg, %{doc: port} = st) when port != nil do
    case Engine.message(msg, port) do
      {:answer, a} -> {:noreply, doc_answer(st, a) |> after_change()}
      :exit -> {:noreply, doc_gone(st) |> after_change()}
      nil -> {:noreply, st}
    end
  end

  def handle_info({port, _} = msg, %{lib: port} = st) when port != nil do
    case Engine.message(msg, port) do
      {:answer, a} -> {:noreply, lib_answer(st, a) |> after_change()}
      :exit -> {:noreply, %{st | lib: nil, lib_q: :queue.new()}}
      nil -> {:noreply, st}
    end
  end

  def handle_info(_msg, st), do: {:noreply, st}

  @impl true
  def terminate(_reason, st) do
    save(st)
    Engine.stop(st.doc)
    Engine.stop(st.lib)
    File.rm(st.page_file)
    Client.close(st.c)
    :ok
  end

  # -- the UI ----------------------------------------------------------------------------------

  defp ui(st, event) do
    {new, effects} = UI.handle(st.ui, event)
    st = %{st | ui: new, dirty: true}
    Enum.reduce(effects, st, &effect(&2, &1))
  end

  defp effect(st, {:open, path}) do
    l = UI.layout(st.ui)
    lcp = Lepton.Reader.lcp(path)

    case lcp == nil && doc_engine(st) do
      false -> ui(st, {:open_failed, path, Lepton.Reader.lcp_reason(lcp)})
      {:ok, st} -> ask_doc(st, %{op: "open", path: path, w: l.w, h: l.h, em: l.em}, {:open, path, l})
      {:error, why} -> ui(st, {:open_failed, path, why})
    end
  end

  defp effect(st, {:find, text, from, dir}), do: ask_doc(st, %{op: "find", text: text, from: from, dir: dir}, :find)

  defp effect(st, {:url, url}) do
    ctx = %Lepton.Ctx{user: st.user, env: st.env, cwd: st.home}

    spawn(fn ->
      {:ok, out} = StringIO.open("")
      {_, cmd} = Lepton.Commands.lookup("firefox")
      Lepton.Commands.invoke(cmd, [url], %{ctx | stdout: out, stderr: out})
    end)

    st
  end

  defp effect(st, :close) do
    send(self(), {:wl_closed, st.c.sock})
    st
  end

  defp effect(st, _), do: st

  # After each change: the library looked for the first time it's shown;
  # the book laid out for the window; the page it wants drawn; the title.
  defp after_change(st) do
    st = if st.ui.screen == :library and not st.scanned, do: scan(st), else: st
    st |> sync() |> title() |> maybe_draw()
  end

  defp sync(%{doc: nil} = st), do: st

  defp sync(st) do
    ui = st.ui
    opening? = Enum.any?(:queue.to_list(st.doc_q), &match?({:open, _, _}, &1))

    cond do
      opening? or st.laying_out != nil ->
        st

      ui.screen == :book and match?(%{reflow: true}, ui.book) and UI.layout(ui) != ui.laid_out ->
        l = UI.layout(ui)
        %{ask_doc(st, %{op: "layout", w: l.w, h: l.h, em: l.em}, {:layout, l}) | laying_out: l}

      st.rendering != nil ->
        st

      true ->
        shown = ui.image && ui.image.key

        case UI.wanted(ui) do
          %{key: key} = want when key != shown ->
            File.rm(st.page_file)
            %{ask_doc(st, %{op: "render", page: want.page, scale: want.scale, dark: want.dark, out: st.page_file}, {:render, want}) | rendering: key}

          _ ->
            st
        end
    end
  end

  defp title(st) do
    t = if st.ui.screen == :book && st.ui.book, do: st.ui.book.title <> " - Reader", else: "Reader"
    if t == st.title, do: st, else: %{st | c: Client.request(st.c, st.ids.top, :set_title, [t]), title: t}
  end

  # -- MuPDF -----------------------------------------------------------------------------------

  defp doc_engine(%{doc: nil} = st) do
    if Reader.installed?() do
      with {:ok, port} <- Engine.start(st.user, st.dir), do: {:ok, %{st | doc: port}}
    else
      {:error, "MuPDF isn't installed (sudo app install mupdf)"}
    end
  end

  defp doc_engine(st), do: {:ok, st}

  defp ask_doc(st, request, tag) do
    Engine.ask(st.doc, request)
    %{st | doc_q: :queue.in(tag, st.doc_q)}
  end

  defp doc_answer(st, a) do
    case :queue.out(st.doc_q) do
      {{:value, tag}, q} -> doc_answer(%{st | doc_q: q}, tag, a)
      {:empty, _} -> st
    end
  end

  defp doc_answer(st, {:open, path, _l}, %{"error" => why}), do: ui(st, {:open_failed, path, clean(why)})
  defp doc_answer(st, {:open, path, l}, a), do: ui(st, {:opened, path, Map.put(a, "layout", l)})
  defp doc_answer(st, {:layout, l}, %{"pages" => n}), do: ui(%{st | laying_out: nil}, {:laid_out, n, l})
  defp doc_answer(st, {:layout, _}, a), do: ui(%{st | laying_out: nil}, {:error, clean(a["error"])})

  defp doc_answer(st, {:render, want}, %{"w" => _} = a) do
    st = %{st | rendering: nil}

    case Reader.read_ppm(st.page_file) do
      {w, h, rows} ->
        links = for [x0, y0, x1, y1, to] <- a["links"] || [], do: [x0, y0, x1, y1, to]
        ui(st, {:rendered, %{page: want.page, key: want.key, w: w, h: h, rows: rows, links: links, scale: a["scale"] || want.scale}})

      nil ->
        ui(st, {:error, "MuPDF drew no page"})
    end
  end

  defp doc_answer(st, {:render, _}, a), do: ui(%{st | rendering: nil}, {:error, clean(a["error"])})
  defp doc_answer(st, :find, %{"page" => p, "hits" => hits}) when p >= 0, do: ui(st, {:found, p, hits})
  defp doc_answer(st, :find, %{"page" => _}), do: ui(st, :not_found)
  defp doc_answer(st, :find, a), do: ui(st, {:error, clean(a["error"])})
  defp doc_answer(st, _, _), do: st

  # MuPDF's error, without where in the script it came from.
  defp clean(nil), do: "MuPDF failed"
  defp clean(why), do: why |> String.split("\n") |> hd() |> String.replace_prefix("Error: ", "")

  # MuPDF stopped: the book closes (the next one starts another).
  defp doc_gone(st) do
    st = %{st | doc: nil, doc_q: :queue.new(), rendering: nil, laying_out: nil}
    path = st.ui.book && st.ui.book.path
    ui(%{st | ui: %{st.ui | book: nil, image: nil}}, {:open_failed, path || "the book", "MuPDF stopped"})
  end

  # The library: found in a task (a big home takes a moment), with the
  # covers already drawn; then MuPDF reads the books it hasn't yet.
  defp scan(st) do
    me = self()
    home = st.home

    spawn(fn ->
      cache = Reader.load_cache(home)
      books = Reader.library(home, cache)

      covers =
        for b <- books, Map.has_key?(cache, b.path), img = Reader.cover(Reader.cover_file(home, b.path)), into: %{}, do: {b.path, img}

      send(me, {:library, books, covers, cache})
    end)

    %{st | scanned: true}
  end

  defp read_meta(st, books) do
    todo = for b <- books, stale?(st, b.path), do: b.path

    cond do
      todo == [] or not Reader.installed?() ->
        st

      true ->
        covers = Path.join(Reader.cache_dir(st.home), "covers")
        Lepton.Users.own_new(%Lepton.Ctx{user: st.user}, covers, fn -> File.mkdir_p(covers) end)

        case if(st.lib, do: {:ok, st.lib}, else: Engine.start(st.user, st.dir)) do
          {:ok, port} ->
            Enum.reduce(todo, %{st | lib: port}, fn path, st ->
              Engine.ask(port, %{op: "meta", path: path, cover: Reader.cover_file(st.home, path), w: 240})
              %{st | lib_q: :queue.in(path, st.lib_q)}
            end)

          {:error, _} ->
            st
        end
    end
  end

  defp stale?(st, path) do
    case st.cache[path] do
      %{"key" => key} -> key != Reader.file_key(path) or not Map.has_key?(st.covers, path)
      _ -> true
    end
  end

  # (each answer names its book; one MuPDF couldn't read is kept with no
  # title, so it isn't asked again until it changes)
  defp lib_answer(st, a) do
    case :queue.out(st.lib_q) do
      {{:value, asked}, q} ->
        path = a["path"] || asked
        st = %{st | lib_q: q}
        title = a["title"] || ""
        author = a["author"] || ""
        cache = Map.put(st.cache || %{}, path, %{"key" => Reader.file_key(path), "title" => title, "author" => author})
        covers = case Reader.cover(Reader.cover_file(st.home, path)) do
          nil -> st.covers
          img -> Map.put(st.covers, path, img)
        end

        st = %{st | cache: cache, covers: covers, cache_dirty: true}
        st = ui(st, {:meta, path, title, author})
        # (done: MuPDF isn't needed until the next library)
        if :queue.is_empty(q), do: (Engine.stop(st.lib); save(%{st | lib: nil})), else: st

      {:empty, _} ->
        st
    end
  end

  defp save(st) do
    st = if st.ui.unsaved, do: (Reader.save_settings(st.home, UI.settings(st.ui), st.user); %{st | ui: %{st.ui | unsaved: false}}), else: st
    if st.cache_dirty, do: (Reader.save_cache(st.home, st.cache, st.user); %{st | cache_dirty: false}), else: st
  end

  # -- Wayland ---------------------------------------------------------------------------------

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
  defp event({_, "wl_pointer", :motion, [_time, x, y]}, st), do: %{st | pointer: {trunc(x), trunc(y)}}

  defp event({_, "wl_pointer", :button, [_serial, _time, 0x110, 1]}, st) do
    {x, y} = st.pointer
    ui(st, {:click, x, y})
  end

  # Scrolling: a step for each 10 units (a wheel's notch; a touchpad sends
  # many small amounts, which add up, so a swipe isn't a page each).
  defp event({_, "wl_pointer", :axis, [_time, 0, v]}, st) when v != 0 do
    acc = if st.axis * v < 0, do: v, else: st.axis + v
    n = trunc(acc / 10)
    st = %{st | axis: acc - n * 10}
    Enum.reduce(List.duplicate(if(n > 0, do: 1, else: -1), abs(n)), st, &ui(&2, {:wheel, &1}))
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

  # -- drawing ---------------------------------------------------------------------------------

  defp maybe_draw(%{configured: false} = st), do: st
  defp maybe_draw(%{busy: true} = st), do: st
  defp maybe_draw(%{dirty: false} = st), do: st

  defp maybe_draw(st) do
    {rows, ui} = UI.frame(st.ui, st.covers)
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
