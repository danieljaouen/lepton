defmodule Lepton.Monero.Window do
  @moduledoc """
  The Monero window: a Wayland client (as `Lepton.Vault.App` is) showing
  `Lepton.Monero.UI`, with the programs that do the work:

    * a worker process with the wallet (`Lepton.Monero.Wallet`), which is
      asked one thing at a time, so the window never waits for it. It
      outlives the window by the moment the wallet takes to be saved;
    * the miner (`Lepton.Monero.Miner`), while mining is on, and (unless
      the settings say otherwise) not while the computer runs on battery;
    * a node of one's own (`Lepton.Monero.Node`), if the settings have a
      folder for its blocks. Once it has them all the wallet uses it, and
      from then on only it: not even for the minute it takes to catch up
      after a start is a public node told about.

  Every few seconds the worker is asked how the wallet is, and now and
  then the node for the network's height; when the wallet lags behind a
  node that answers, it is connected again (the node was away when the
  wallet started, or has a new certificate).

  While a payment waits to be approved, a security key registered for
  the user's login (`Lepton.SecurityKeys`) is asked for a touch; the
  asking ends with that payment, so that a touch is never for another.
  """

  use GenServer, restart: :temporary

  import Bitwise

  alias Lepton.{Monero, SecurityKeys}
  alias Lepton.Monero.{Miner, Node, UI, Wallet}
  alias Lepton.Photon.Canvas
  alias Lepton.Wayland.{Client, Keymap}

  @repeat_delay 400
  @repeat_rate 33
  @tick 3000

  @doc """
  Open the window. Options: `:env` (`WAYLAND_DISPLAY`, `XDG_RUNTIME_DIR`,
  `HOME`), `:user`, `:size`; for tests, `:wallet_args`, `:node_args` and `:pool_options`.
  """
  def start(opts), do: GenServer.start(__MODULE__, opts)

  @doc false
  def ui(pid), do: GenServer.call(pid, :ui)

  @impl true
  def init(opts) do
    case Client.connect(Lepton.Wayland.Conn.socket_path(Keyword.fetch!(opts, :env))) do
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
    c = c |> Client.request(top, :set_title, ["Monero"]) |> Client.request(top, :set_app_id, ["lepton.monero"])
    c = Client.request(c, surface, :commit, [])
    {w, h} = opts[:size] || {780, 560}
    dir = env["XDG_RUNTIME_DIR"] || System.tmp_dir!()
    settings = Monero.load_settings(home)
    send(self(), :tick)

    own = if settings["blocks"], do: start_own(settings, user, home, opts)
    node = if own && settings["caught_up"], do: own.url, else: settings["node"]

    %{
      c: c,
      ids: %{shm: shm, wm: wm, seat: seat, surface: surface, xdg: xdg, top: top, keyboard: nil, pointer: nil},
      ui: UI.new(w: w, h: h, home: home, settings: settings, wallets: Monero.wallets(home), keys: length(SecurityKeys.list(user))),
      user: user,
      home: home,
      dir: dir,
      opts: opts,
      worker: start_worker(user: user, home: home, node: node, dir: dir, extra: opts[:wallet_args]),
      own: own,
      own_asked: false,
      own_said: nil,
      # (the worker has been asked how the wallet is, and not answered)
      asked: false,
      # the wallet's height when last looked at, and since when it's that
      still: nil,
      node_asked: nil,
      # the miner wanted, the one running, what it last complained of
      mine: nil,
      miner: nil,
      said: nil,
      miner_asked: false,
      # {process, the payment's reference}, and when to look for a key again
      touch: nil,
      touch_after: nil,
      configured: false,
      pending_size: nil,
      buffer: nil,
      busy: false,
      dirty: true,
      mods: 0,
      group: 0,
      repeat: nil,
      pointer: {0, 0},
      axis: 0
    }
  end

  # The node of one's own, if it starts; when the last one is still
  # writing what it had, a little later.
  defp start_own(settings, user, home, opts) do
    case Node.start(folder: settings["blocks"], pruned: settings["pruned"], user: user, home: home, extra: opts[:node_args]) do
      {:ok, own} -> own
      {:error, :busy} -> (Process.send_after(self(), :start_own, 2000); nil)
      {:error, why} -> (send(self(), {:own_gone, why}); nil)
    end
  end

  # -- the wallet's worker ---------------------------------------------------------------------

  defp start_worker(opts) do
    window = self()

    spawn(fn ->
      ref = Process.monitor(window)

      case Wallet.start(opts) do
        {:ok, s} ->
          send(window, {:engine, :ok})
          work(s, window, ref)

        {:error, why} ->
          send(window, {:engine, {:error, why}})
      end
    end)
  end

  defp work(%{program: port} = s, window, ref) do
    receive do
      {:ask, tag, what} ->
        send(window, {:done, tag, ask(s, what)})
        work(s, window, ref)

      {^port, {:exit_status, _}} ->
        send(window, {:engine, {:error, "it stopped. Close this window and open it again."}})

      {^port, _} ->
        work(s, window, ref)

      # (the window closed: the wallet saves itself, and ends)
      {:DOWN, ^ref, _, _, _} ->
        Wallet.stop(s)
    end
  end

  defp ask(s, {:create, name, pw}), do: Wallet.create(s, name, pw)
  defp ask(s, {:restore, name, pw, words, height}), do: Wallet.restore(s, name, pw, words, height)
  defp ask(s, {:open, name, pw}), do: Wallet.open(s, name, pw)
  defp ask(s, :close), do: Wallet.close(s)
  defp ask(s, :seed), do: Wallet.seed(s)
  defp ask(s, :status), do: Wallet.status(s)
  defp ask(s, :new_address), do: Wallet.new_address(s)
  defp ask(s, {:connect, node}), do: Wallet.connect(s, node)
  defp ask(s, {:prepare, address, amount}), do: Wallet.prepare(s, address, amount)
  defp ask(s, {:relay, review}), do: Wallet.relay(s, review)

  # -- events ----------------------------------------------------------------------------------

  @impl true
  def handle_call(:ui, _from, st), do: {:reply, st.ui, st}

  @impl true
  def handle_info({:wl_data, sock, data, fds}, %{c: %{sock: sock}} = st) do
    {events, c} = Client.handle_data(st.c, data, fds)
    {:noreply, Enum.reduce(events, %{st | c: c}, &event/2) |> after_change()}
  end

  def handle_info({:wl_closed, _}, st), do: {:stop, :normal, st}

  def handle_info(:tick, st) do
    Process.send_after(self(), :tick, @tick)
    {:noreply, st |> ask_status() |> ask_node() |> ask_own() |> drives() |> mining() |> after_change()}
  end

  def handle_info({:engine, r}, st), do: {:noreply, ui(st, {:engine, r}) |> after_change()}

  # (how the wallet was, asked before another was opened or this one
  # locked, is dropped by the UI's screen; the next one isn't far)
  def handle_info({:done, :status, r}, st), do: {:noreply, %{st | asked: false} |> ui({:done, :status, r}) |> reconnect() |> after_change()}
  def handle_info({:done, :reconnect, _}, st), do: {:noreply, st}
  def handle_info({:done, :close, _}, st), do: {:noreply, %{st | still: nil}}

  def handle_info({:done, tag, r}, st) do
    st = ui(st, {:done, tag, r})
    {:noreply, if(tag in [:create, :open, :restore], do: ask_status(%{st | still: nil}), else: st) |> after_change()}
  end

  def handle_info({:network, node, r}, st), do: {:noreply, if(node == node_url(st), do: ui(st, {:network, r}), else: st) |> after_change()}
  def handle_info({:qr, a, rows}, st), do: {:noreply, ui(st, {:qr, a, rows}) |> after_change()}

  # the miner
  def handle_info({:miner, os_pid, r}, st) do
    st = %{st | miner_asked: false}
    {:noreply, if(match?({:ok, _}, r) and st.miner && st.miner.os_pid == os_pid, do: ui(st, {:miner, elem(r, 1)}), else: st) |> after_change()}
  end

  def handle_info({port, {:data, {_, line}}}, %{miner: %{program: port}} = st) do
    line = line |> String.replace(~r/\e\[[0-9;]*m/, "") |> String.replace(~r/^\[[^\]]*\]\s*/, "")
    {:noreply, if(line =~ ~r/error|fail|invalid|denied/i, do: %{st | said: String.slice(line, 0, 160)}, else: st)}
  end

  def handle_info({port, {:exit_status, _}}, %{miner: %{program: port, conf: conf}} = st) do
    File.rm(conf)
    {:noreply, ui(%{st | miner: nil, mine: nil}, {:miner_gone, st.said}) |> after_change()}
  end

  # the node of one's own
  def handle_info(:start_own, %{own: nil, ui: %{settings: %{"blocks" => folder}}} = st) when is_binary(folder), do: {:noreply, st |> effect(:start_own) |> after_change()}
  def handle_info({:own_gone, why}, st), do: {:noreply, ui(st, {:own_gone, why}) |> after_change()}

  def handle_info({:own, url, r}, %{own: %{url: url}} = st) do
    st = %{st | own_asked: false}

    st =
      case r do
        {:ok, %{synchronized: true} = info} ->
          st = ui(st, {:own, info})
          if st.ui.settings["caught_up"], do: st, else: st |> ui(:caught_up) |> use_node()

        {:ok, info} ->
          ui(st, {:own, info})

        _ ->
          st
      end

    {:noreply, after_change(st)}
  end

  def handle_info({:own, _, _}, st), do: {:noreply, st}

  def handle_info({port, {:data, {_, line}}}, %{own: %{program: port}} = st) do
    line = line |> String.replace(~r/\e\[[0-9;]*m/, "") |> String.replace(~r/^\S+ \S+\s+/, "")
    {:noreply, if(line =~ ~r/^E\s|error|failed|no space/i, do: %{st | own_said: line |> String.replace(~r/^E\s+/, "") |> String.slice(0, 160)}, else: st)}
  end

  def handle_info({port, {:exit_status, _}}, %{own: %{program: port}} = st) do
    {:noreply, %{st | own: nil, own_asked: false} |> ui({:own_gone, st.own_said || "it ended."}) |> use_node() |> after_change()}
  end

  # a security key
  def handle_info({:touch_found, ref}, %{touch: {_, ref}} = st), do: {:noreply, ui(st, {:touch, true}) |> after_change()}

  def handle_info({:security_key, pid, r}, %{touch: {pid, ref}} = st) do
    st = ui(%{st | touch: nil, touch_after: System.monotonic_time(:millisecond) + 3000}, {:touch, false})

    st =
      with {:ok, entry, a} <- r, :ok <- SecurityKeys.check(entry, a) do
        ui(st, {:touched, ref})
      else
        _ -> st
      end

    {:noreply, after_change(st)}
  end

  def handle_info({:repeat, code}, %{repeat: {code, _}} = st) do
    st = key(st, code)
    {:noreply, %{st | repeat: {code, Process.send_after(self(), {:repeat, code}, @repeat_rate)}} |> after_change()}
  end

  def handle_info(_msg, st), do: {:noreply, st}

  @impl true
  def terminate(_reason, st) do
    if st.touch, do: SecurityKeys.cancel(elem(st.touch, 0))
    Miner.stop(st.miner)
    Node.stop(st.own)
    Client.close(st.c)
    :ok
  end

  # -- what there is to do ---------------------------------------------------------------------

  defp open?(st), do: st.ui.screen in [:main, :words, :words_check]

  defp ask_status(st) do
    if open?(st) and not st.asked, do: (send(st.worker, {:ask, :status, :status}); %{st | asked: true}), else: st
  end

  # The node the wallet uses: one's own, once it has had every block.
  defp node_url(%{own: %{url: url}, ui: %{settings: %{"caught_up" => true}}}), do: url
  defp node_url(st), do: st.ui.settings["node"]

  defp use_node(st) do
    send(st.worker, {:ask, :reconnect, {:connect, node_url(st)}})
    %{st | still: nil}
  end

  defp ask_own(%{own: %{url: url}, own_asked: false} = st) do
    me = self()
    spawn(fn -> send(me, {:own, url, Monero.node_info(url)}) end)
    %{st | own_asked: true}
  end

  defp ask_own(st), do: st

  # (the drives to choose from, while they are on the screen)
  defp drives(%{ui: %{screen: :main, tab: :node, own: nil}} = st) do
    case Node.drives() do
      same when same == st.ui.drives -> st
      drives -> ui(st, {:drives, drives})
    end
  end

  defp drives(st), do: st

  # The network's height and difficulty: every half a minute (sooner after no answer).
  defp ask_node(st) do
    now = System.monotonic_time(:millisecond)
    node = node_url(st)
    every = if match?({:ok, _}, st.ui.network), do: 30_000, else: 10_000

    if open?(st) and (st.node_asked == nil or elem(st.node_asked, 0) != node or now - elem(st.node_asked, 1) >= every) do
      me = self()
      spawn(fn -> send(me, {:network, node, Monero.node_info(node)}) end)
      %{st | node_asked: {node, now}}
    else
      st
    end
  end

  # The node answers, and the wallet stays behind it for 20 seconds: its
  # connection is made again.
  defp reconnect(%{ui: %{info: %{height: h}, network: {:ok, %{height: top}}}} = st) when h < top - 2 do
    now = System.monotonic_time(:millisecond)

    case st.still do
      {^h, since} when now - since > 20_000 ->
        send(st.worker, {:ask, :reconnect, {:connect, node_url(st)}})
        %{st | still: {h, now}}

      {^h, _} ->
        st

      _ ->
        %{st | still: {h, now}}
    end
  end

  defp reconnect(st), do: %{st | still: nil}

  # The miner running when it's wanted, and not on battery (unless it may).
  defp mining(%{mine: nil} = st), do: st

  defp mining(st) do
    rest? = not st.ui.settings["battery"] and match?(%{ac: false}, Lepton.Battery.status())
    st = if rest? != st.ui.paused, do: ui(st, {:paused, rest?}), else: st

    cond do
      rest? ->
        Miner.stop(st.miner)
        %{st | miner: nil, miner_asked: false}

      st.miner == nil ->
        opts = [address: st.mine.address, pool: st.mine.pool, threads: st.mine.threads, user: st.user, home: st.home, dir: st.dir, pool_options: st.opts[:pool_options]]

        case Miner.start(opts) do
          {:ok, m} -> %{st | miner: m, said: nil}
          {:error, why} -> ui(%{st | mine: nil}, {:miner_gone, inspect(why)})
        end

      st.miner_asked ->
        st

      true ->
        {me, m} = {self(), st.miner}
        spawn(fn -> send(me, {:miner, m.os_pid, Miner.status(m)}) end)
        %{st | miner_asked: true}
    end
  end

  # A key asked for the payment on the screen, for as long as it is there.
  defp watch_touch(st) do
    ref = UI.wants_touch(st.ui)

    cond do
      st.touch != nil and elem(st.touch, 1) != ref ->
        SecurityKeys.cancel(elem(st.touch, 0))
        watch_touch(ui(%{st | touch: nil}, {:touch, false}))

      st.touch == nil and ref != nil and (st.touch_after == nil or System.monotonic_time(:millisecond) >= st.touch_after) ->
        me = self()
        %{st | touch: {SecurityKeys.start(SecurityKeys.rp(), SecurityKeys.list(st.user), found: fn -> send(me, {:touch_found, ref}) end), ref}}

      true ->
        st
    end
  end

  defp after_change(st), do: st |> watch_touch() |> maybe_draw()

  defp ui(st, event) do
    {new, effects} = UI.handle(st.ui, event)
    Enum.reduce(effects, %{st | ui: new, dirty: true}, &effect(&2, &1))
  end

  defp effect(st, {:wallet, tag, what}) do
    send(st.worker, {:ask, tag, what})
    if tag == :status, do: %{st | asked: true}, else: st
  end

  defp effect(st, {:mine, what}), do: mining(%{st | mine: what})

  defp effect(st, :stop_mining) do
    Miner.stop(st.miner)
    %{st | mine: nil, miner: nil, miner_asked: false}
  end

  defp effect(st, :start_own) do
    st = %{st | own: start_own(st.ui.settings, st.user, st.home, st.opts), own_said: nil, own_asked: false}
    if st.own && st.ui.settings["caught_up"], do: use_node(st), else: st
  end

  defp effect(st, :stop_blocks) do
    Node.stop(st.own)
    use_node(%{st | own: nil, own_asked: false})
  end

  defp effect(st, {:save, settings}) do
    Monero.save_settings(st.home, settings, st.user)
    st
  end

  defp effect(st, {:copy, text}) do
    Lepton.Clipboard.put(text)
    st
  end

  defp effect(st, {:qr, address}) do
    me = self()
    spawn(fn -> send(me, {:qr, address, Monero.qr("monero:" <> address)}) end)
    st
  end

  defp effect(st, :close) do
    send(self(), {:wl_closed, st.c.sock})
    st
  end

  # -- Wayland ---------------------------------------------------------------------------------

  defp event({_, "xdg_toplevel", :configure, [w, h, _states]}, st), do: %{st | pending_size: if(w > 0 and h > 0, do: {w, h})}

  defp event({_, "xdg_toplevel", :close, []}, st), do: effect(st, :close)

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

  # (Return doesn't repeat: a held key must not approve what comes next)
  defp event({_, "wl_keyboard", :key, [_serial, _time, code, 1]}, st) do
    st = st |> cancel_repeat() |> key(code)
    repeats? = Keymap.modifier(code) == nil and code != Keymap.capslock() and Keymap.key_name(code, st.mods, st.group) != "RET"
    if repeats?, do: %{st | repeat: {code, Process.send_after(self(), {:repeat, code}, @repeat_delay)}}, else: st
  end

  defp event({_, "wl_keyboard", :key, [_serial, _time, code, 0]}, st), do: if(match?({^code, _}, st.repeat), do: cancel_repeat(st), else: st)
  defp event({_, "wl_keyboard", :leave, _}, st), do: cancel_repeat(st)
  defp event({_, "wl_pointer", :enter, [_serial, _surface, x, y]}, st), do: %{st | pointer: {trunc(x), trunc(y)}}
  defp event({_, "wl_pointer", :motion, [_time, x, y]}, st), do: %{st | pointer: {trunc(x), trunc(y)}}

  defp event({_, "wl_pointer", :button, [_serial, _time, 0x110, 1]}, st) do
    {x, y} = st.pointer
    ui(st, {:click, x, y})
  end

  defp event({_, "wl_pointer", :axis, [_time, 0, v]}, st) when v != 0 do
    acc = if st.axis * v < 0, do: v, else: st.axis + v
    n = trunc(acc / 10)
    st = %{st | axis: acc - n * 10}
    if n == 0, do: st, else: ui(st, {:wheel, n})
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
    {canvas, ui} = UI.render(st.ui)
    st = ensure_buffer(%{st | ui: ui, dirty: false})
    :ok = :file.pwrite(st.buffer.file, 0, Canvas.rows(canvas))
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
