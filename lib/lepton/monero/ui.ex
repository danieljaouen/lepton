defmodule Lepton.Monero.UI do
  @moduledoc """
  The Monero window's contents, apart from Wayland and from the programs
  that do the work: a state, the events that change it, and a drawing of
  it, in the classic desktop's grey 3D style (as `Lepton.Vault.UI`).

  `handle/2` takes keys, clicks, and what the programs answer, and gives
  `{state, effects}`; the effects are for `Lepton.Monero.Window` to do:
  `{:wallet, tag, what}` (asked of the wallet, answered with `{:done,
  tag, result}`), `{:mine, options}`, `:stop_mining`, `:start_own` (the
  node of one's own the settings tell of: `Lepton.Monero.Node`) and
  `:stop_blocks`, `{:save, settings}`, `{:copy, text}`, `:close`.

  Sending takes two steps. **Review** has the wallet make the
  transaction, which isn't sent; the window shows the address, the
  amount and the fee that are in it, and **Send** sends that very one,
  once the wallet's password is typed, or a security key registered for
  logging in is touched (`:touched`). One that may have been sent is
  never sent again by itself.
  """

  alias Lepton.Monero
  alias Lepton.Photon.{Canvas, Render}
  alias Lepton.Wayland.Keymap

  import Bitwise

  @face "#c0c0c0"
  @white "#ffffff"
  @shadow "#808080"
  @soft "#484848"
  @dark "#000000"
  @navy "#000080"
  @red "#c00000"
  @green "#007000"
  @orange "#ff6600"

  @status 22
  @top 34
  @row 22

  @tabs [history: "Wallet", send: "Send", receive: "Receive", mine: "Mine", node: "Node", settings: "Settings"]

  def new(opts) do
    settings = opts[:settings] || Monero.defaults()
    wallets = opts[:wallets] || []
    name = if settings["wallet"] in wallets, do: settings["wallet"], else: List.first(wallets)

    %{
      w: opts[:w] || 780,
      h: opts[:h] || 540,
      home: opts[:home],
      settings: settings,
      wallets: wallets,
      # the wallet program has started
      ready: false,
      screen: if(wallets == [], do: :welcome, else: :locked),
      wallet: name,
      tab: :history,
      focus: if(wallets == [], do: nil, else: :password),
      text: %{},
      # what the wallet was asked and the person waits for: {tag, what to say}
      job: nil,
      error: nil,
      message: nil,
      words: nil,
      ask: [],
      # {salt, hash} of the open wallet's password, to approve a payment with
      check: nil,
      info: nil,
      from: nil,
      network: nil,
      address: nil,
      qr: nil,
      review: nil,
      # a payment that may or may not have gone
      warning: nil,
      # security keys registered for the user, and one plugged in is waiting
      keys: opts[:keys] || 0,
      touch: false,
      scroll: 0,
      selected: nil,
      # mining: what's wanted, and how it goes
      mining: false,
      miner: nil,
      paused: false,
      # a node of one's own: nil, :starting, or what it says (`Monero.node_info/1`);
      # and the drives it could keep the blocks on
      own: if(settings["blocks"], do: :starting),
      drives: [],
      regions: []
    }
  end

  # -- events ----------------------------------------------------------------------------------

  def handle(st, {:resize, w, h}), do: {%{st | w: max(w, 640), h: max(h, 440)}, []}

  def handle(st, {:engine, :ok}), do: {%{st | ready: true, error: nil}, []}
  def handle(st, {:engine, {:error, why}}), do: {%{st | ready: false, job: nil, error: "The wallet program: #{why}"}, []}

  # -- the wallet's answers

  def handle(st, {:done, :create, {:ok, words}}) do
    words = String.split(words)
    ask = Enum.take_random(1..length(words), 2) |> Enum.sort()
    {opened(%{st | words: words, ask: ask}) |> Map.merge(%{screen: :words, focus: nil}), [save(st)]}
  end

  def handle(st, {:done, :restore, :ok}), do: {opened(st), [save(st)]}
  def handle(st, {:done, :open, :ok}), do: {opened(st), [save(st)]}

  def handle(st, {:done, tag, {kind, why}}) when tag in [:create, :restore, :open] and kind in [:error, :unsure] do
    {%{st | job: nil, check: nil, error: explain(why), text: Map.drop(st.text, [:password, :again])}, []}
  end

  def handle(st, {:done, :seed, {:ok, words}}), do: {%{st | job: nil, words: String.split(words)}, []}

  def handle(st, {:done, :prepare, {:ok, review}}) do
    {%{st | job: nil, review: Map.put(review, :ref, make_ref()), focus: :confirm, text: Map.delete(st.text, :confirm), touch: false}, []}
  end

  def handle(st, {:done, :relay, {:ok, _ids}}) do
    said = "Sent #{Monero.format(st.review.amount)} XMR."
    {%{st | job: nil, review: nil, tab: :history, focus: nil, message: said, text: Map.drop(st.text, [:address, :amount, :confirm])}, [{:wallet, :status, :status}]}
  end

  def handle(st, {:done, :relay, {:partly, ids, why}}) do
    warning = "The payment of #{Monero.format(st.review.amount)} XMR may have been sent#{if ids != [], do: " in part"} (#{explain(why)}). Look in the list here in some minutes before sending it again."
    {%{st | job: nil, review: nil, tab: :history, focus: nil, warning: warning, text: Map.drop(st.text, [:address, :amount, :confirm])}, [{:wallet, :status, :status}]}
  end

  def handle(st, {:done, :relay, {_, why}}), do: {%{st | job: nil, review: nil, focus: :address, error: "Not sent: #{explain(why)}"}, []}
  def handle(st, {:done, :address, {:ok, a}}), do: {%{st | job: nil, address: a, qr: nil, message: "A new address. The old ones still work."}, [{:qr, a}]}
  def handle(st, {:done, :connect, :ok}), do: {%{st | job: nil}, []}
  def handle(st, {:done, :connect, {_, why}}), do: {%{st | job: nil, error: "The node: #{explain(why)}"}, []}

  def handle(%{screen: s} = st, {:done, :status, {:ok, info}}) when s in [:main, :words, :words_check] do
    address = st.address || info.receive["address"]
    {%{st | info: info, from: st.from || info.height, address: address}, if(st.address == nil, do: [{:qr, address}], else: [])}
  end

  def handle(st, {:done, :status, _}), do: {st, []}
  def handle(st, {:done, _tag, {_, why}}), do: {%{st | job: nil, error: explain(why)}, []}
  def handle(st, {:done, _tag, _}), do: {%{st | job: nil}, []}

  def handle(st, {:qr, address, rows}), do: {if(address == st.address, do: %{st | qr: rows}, else: st), []}
  def handle(st, {:network, info}), do: {%{st | network: info}, []}
  def handle(st, {:miner, status}), do: {%{st | miner: status}, []}
  def handle(st, {:paused, p}), do: {%{st | paused: p}, []}
  def handle(st, {:miner_gone, why}), do: {%{st | mining: false, miner: nil, error: "The miner stopped#{if why, do: ": " <> why}"}, []}
  def handle(st, {:own, own}), do: {%{st | own: own}, []}
  def handle(st, {:drives, drives}), do: {%{st | drives: drives}, []}

  # The node of one's own has every block: the wallet uses it, from now on.
  def handle(st, :caught_up), do: setting(%{st | network: nil}, "caught_up", true)

  # It ended by itself, or couldn't start.
  def handle(st, {:own_gone, why}), do: {%{st | own: nil, error: "Your node stopped: #{why}"}, []}
  def handle(st, {:touch, waiting}), do: {%{st | touch: waiting}, []}

  # A registered security key touched, for the payment on the screen.
  def handle(%{review: %{ref: ref}, job: nil} = st, {:touched, ref}), do: relay(st)
  def handle(st, {:touched, _}), do: {st, []}

  # -- the person

  def handle(st, {:wheel, n}), do: {%{st | scroll: min(max(st.scroll + n * 3, 0), max(length(transfers(st)) - rows(st), 0))}, []}

  def handle(st, {:click, x, y}) do
    case Enum.find(st.regions, fn {rx, ry, rw, rh, _} -> x >= rx and x < rx + rw and y >= ry and y < ry + rh end) do
      {_, _, _, _, action} -> act(%{st | message: nil}, action)
      nil -> {st, []}
    end
  end

  def handle(st, {:key, key, mods}) do
    shift? = band(mods, Keymap.shift()) != 0

    cond do
      key in ["C-w", "C-q"] -> {st, [:close]}
      key == "TAB" -> {move_focus(st, if(shift?, do: -1, else: 1)), []}
      key == "ESC" -> act(st, :escape)
      key == "RET" -> act(%{st | message: nil}, default_action(st))
      st.screen == :main and st.review == nil and key == "C-l" -> act(st, :lock)
      st.screen == :main and st.tab == :history and key in ["<down>", "<next>"] -> handle(st, {:wheel, 1})
      st.screen == :main and st.tab == :history and key in ["<up>", "<prior>"] -> handle(st, {:wheel, -1})
      true -> {type(%{st | error: nil}, key), []}
    end
  end

  def handle(st, _), do: {st, []}

  defp save(st), do: {:save, Map.put(st.settings, "wallet", st.wallet)}

  defp opened(st) do
    %{st | screen: :main, tab: :history, job: nil, error: nil, message: nil, focus: nil, info: nil, from: nil, address: nil, qr: nil, selected: nil, scroll: 0,
      settings: Map.put(st.settings, "wallet", st.wallet), wallets: Enum.sort(Enum.uniq([st.wallet | st.wallets])),
      text: %{node: st.settings["node"], pool: st.settings["pool"], blocks: st.settings["blocks"] || ""}}
  end

  # What the wallet says, as people would.
  defp explain(why) do
    cond do
      why =~ ~r/invalid password/i -> "That isn't the wallet's password."
      why =~ ~r/word list failed|failed verification/i -> "Those aren't a wallet's 25 words: check the spelling and the order."
      why =~ ~r/not enough (unlocked )?money/i -> "There isn't enough to send that and its fee."
      why =~ ~r/no connection|connection to daemon/i -> "no connection to the node"
      why == "" -> "no answer from the node"
      true -> why
    end
  end

  # -- fields ----------------------------------------------------------------------------------

  defp focusable(%{review: r}) when r != nil, do: [:confirm]
  defp focusable(%{screen: :locked}), do: [:password]
  defp focusable(%{screen: :new}), do: [:name, :password, :again]
  defp focusable(%{screen: :restore}), do: [:name, :password, :again, :words, :since]
  defp focusable(%{screen: :words_check}), do: [:first, :second]
  defp focusable(%{screen: :main, tab: :send}), do: [:address, :amount]
  defp focusable(%{screen: :main, tab: :mine, mining: false}), do: [:pool]
  defp focusable(%{screen: :main, tab: :node, own: nil}), do: [:node, :blocks]
  defp focusable(%{screen: :main, tab: :node}), do: [:node]
  defp focusable(%{screen: :main, tab: :settings, words: nil}), do: [:seed_password]
  defp focusable(_), do: []

  defp move_focus(st, d) do
    case focusable(st) do
      [] -> st
      fs -> %{st | focus: Enum.at(fs, rem((Enum.find_index(fs, &(&1 == st.focus)) || -d) + d + length(fs), length(fs)))}
    end
  end

  defp type(st, key) do
    old = get(st, st.focus)

    new =
      case key do
        _ when st.focus == nil or st.job != nil -> nil
        "DEL" -> String.slice(old, 0..-2//1)
        "C-u" -> ""
        "C-v" -> old <> pasted(st.focus)
        "SPC" -> old <> " "
        <<c::utf8>> when c >= 32 -> old <> key
        _ -> nil
      end

    if new == nil, do: st, else: %{st | text: Map.put(st.text, st.focus, String.slice(new, 0, 600))}
  end

  # (an address copied with the line's end, or split over lines, is still one)
  defp pasted(field) do
    text = Lepton.Clipboard.get()

    case field do
      f when f in [:password, :again, :confirm, :seed_password] -> String.trim_trailing(text, "\n")
      :address -> text |> String.replace(~r/\s+/, "") |> String.replace_prefix("monero:", "") |> String.split("?") |> hd()
      _ -> text |> String.replace(~r/\s+/, " ") |> String.trim()
    end
  end

  defp get(st, f), do: Map.get(st.text, f, "")

  # -- actions ---------------------------------------------------------------------------------

  defp default_action(%{review: r}) when r != nil, do: :send
  defp default_action(%{screen: :locked}), do: :open
  defp default_action(%{screen: :new}), do: :create
  defp default_action(%{screen: :restore}), do: :restore
  defp default_action(%{screen: :words}), do: :written
  defp default_action(%{screen: :words_check}), do: :check_words
  defp default_action(%{screen: :main, tab: :send}), do: :review
  defp default_action(%{screen: :main, tab: :node, focus: :node}), do: :use_node
  defp default_action(%{screen: :main, tab: :node, focus: :blocks}), do: :keep_blocks
  defp default_action(%{screen: :main, tab: :settings, focus: :seed_password}), do: :show_words
  defp default_action(_), do: nil

  # (while the wallet works on what was asked, only what can't disturb it)
  defp act(%{job: job} = st, action) when job != nil and action not in [:stop_mining], do: {st, []}

  defp act(st, {:focus, f}), do: {%{st | focus: f}, []}
  defp act(st, {:wallet, name}), do: {%{st | wallet: name, focus: :password, error: nil, text: %{}}, []}
  defp act(st, {:go, screen}), do: {%{st | screen: screen, error: nil, text: %{}, focus: List.first(focusable(%{st | screen: screen}))}, []}

  defp act(%{ready: false} = st, action) when action in [:open, :create, :restore], do: {st, []}

  defp act(st, :open) do
    pw = get(st, :password)
    ask(%{st | check: check(pw), text: %{}}, :open, "Opening #{st.wallet}...", {:open, st.wallet, pw})
  end

  defp act(st, action) when action in [:create, :restore] do
    {name, pw} = {String.trim(get(st, :name)), get(st, :password)}
    words = st |> get(:words) |> String.downcase() |> String.split() |> Enum.join(" ")

    with nil <- Monero.name_error(st.home, name),
         nil <- if(String.length(pw) < 8, do: "Choose a password of 8 characters or more."),
         nil <- if(pw != get(st, :again), do: "The two passwords aren't the same."),
         nil <- if(action == :restore and length(String.split(words)) != 25, do: "A wallet's words are 25; there are #{length(String.split(words))} here."),
         {:ok, height} <- if(action == :restore, do: Monero.restore_height(get(st, :since)), else: {:ok, 0}) do
      st = %{st | wallet: name, check: check(pw)}

      if action == :create,
        do: ask(st, :create, "Making the wallet...", {:create, name, pw}),
        else: ask(st, :restore, "Restoring the wallet...", {:restore, name, pw, words, height})
    else
      {:error, why} -> {%{st | error: why}, []}
      why -> {%{st | error: why}, []}
    end
  end

  defp act(st, :written), do: {%{st | screen: :words_check, focus: :first, text: %{}, error: nil}, []}
  defp act(st, :words_again), do: {%{st | screen: :words, focus: nil, error: nil}, []}

  defp act(st, :check_words) do
    typed = for f <- [:first, :second], do: st |> get(f) |> String.trim() |> String.downcase()

    if typed == Enum.map(st.ask, &Enum.at(st.words, &1 - 1)),
      do: {%{opened(st) | words: nil, message: "Your wallet is ready."}, [{:wallet, :status, :status}]},
      else: {%{st | error: "That isn't what the list says. Look at it again."}, []}
  end

  defp act(st, {:tab, tab}) do
    st = %{st | tab: tab, error: nil, words: nil, review: nil, text: Map.drop(st.text, [:confirm, :seed_password])}
    {%{st | focus: if(tab == :send, do: :address)}, []}
  end

  defp act(%{review: r} = st, action) when r != nil and action in [:escape, :cancel], do: {%{st | review: nil, focus: :address, error: nil, text: Map.delete(st.text, :confirm)}, []}
  defp act(%{screen: s} = st, :escape) when s in [:new, :restore], do: act(st, {:go, if(st.wallets == [], do: :welcome, else: :locked)})
  defp act(st, :escape), do: {%{st | error: nil, message: nil}, []}

  defp act(st, :lock) do
    st = %{st | screen: :locked, focus: :password, text: %{}, check: nil, info: nil, words: nil, review: nil, address: nil, qr: nil, mining: false, miner: nil, message: nil, error: nil, warning: nil}
    {st, [:stop_mining, {:wallet, :close, :close}]}
  end

  # -- sending

  defp act(st, :everything), do: {%{st | text: Map.put(st.text, :amount, "everything"), focus: :amount}, []}

  defp act(%{info: info} = st, :review) when info != nil do
    address = String.trim(get(st, :address))
    typed = st |> get(:amount) |> String.trim() |> String.downcase()
    amount = if typed == "everything", do: {:ok, :all}, else: Monero.parse(typed)

    case amount do
      _ when address == "" -> {%{st | error: "Paste or type the address to send to."}, []}
      {:error, why} -> {%{st | error: why}, []}
      {:ok, n} when is_integer(n) and n > info.unlocked -> {%{st | error: "You can send #{Monero.format(info.unlocked)} XMR now, less the fee."}, []}
      {:ok, _} when info.unlocked == 0 -> {%{st | error: "There is nothing to send yet."}, []}
      {:ok, n} -> ask(st, :prepare, "Making the transaction (not sending it)...", {:prepare, address, n})
    end
  end

  defp act(st, :review), do: {%{st | error: "The wallet is still looking at its blocks."}, []}

  defp act(%{review: r} = st, :send) when r != nil do
    if right?(st.check, get(st, :confirm)),
      do: relay(st),
      else: {%{st | error: "That isn't the wallet's password.", text: Map.delete(st.text, :confirm)}, []}
  end

  # -- the rest

  defp act(st, :new_address), do: ask(st, :address, "Making an address...", :new_address)
  defp act(st, {:copy, text, what}), do: {%{st | message: "Copied #{what}."}, [{:copy, text}]}
  defp act(st, {:select, id}), do: {%{st | selected: if(st.selected == id, do: nil, else: id)}, []}
  defp act(st, :seen), do: {%{st | warning: nil}, []}
  defp act(st, {:threads, d}), do: setting(st, "threads", min(max(st.settings["threads"] + d, 1), System.schedulers_online()))
  defp act(st, :battery), do: setting(st, "battery", not st.settings["battery"])
  defp act(st, {:pool, pool}), do: {%{st | text: Map.put(st.text, :pool, pool)}, []}
  defp act(st, {:node, node}), do: {%{st | text: Map.put(st.text, :node, node)}, []}

  defp act(%{info: info} = st, :mine) when info != nil do
    case Monero.parse_pool(get(st, :pool)) do
      {:ok, pool} ->
        {st, effects} = setting(%{st | mining: true, miner: nil, error: nil}, "pool", pool)
        {st, effects ++ [{:mine, %{address: info.address, pool: pool, threads: st.settings["threads"]}}]}

      {:error, why} ->
        {%{st | error: why}, []}
    end
  end

  defp act(st, :stop_mining), do: {%{st | mining: false, miner: nil, paused: false}, [:stop_mining]}

  defp act(st, :use_node) do
    case Monero.parse_node(get(st, :node)) do
      {:ok, node} ->
        {st, saved} = setting(%{st | text: Map.put(st.text, :node, node), network: nil}, "node", node)

        # (not while the wallet uses one's own)
        if st.own && st.settings["caught_up"] do
          {%{st | error: nil, message: "Kept, for when your own node isn't running."}, saved}
        else
          {st, effects} = ask(st, :connect, "Connecting to the node...", {:connect, node})
          {st, saved ++ effects}
        end

      {:error, why} ->
        {%{st | error: why}, []}
    end
  end

  defp act(%{own: nil} = st, :pruned), do: setting(st, "pruned", not st.settings["pruned"])
  defp act(st, {:drive, dir}), do: {%{st | text: Map.put(st.text, :blocks, dir), focus: :blocks, error: nil}, []}

  defp act(%{own: nil} = st, :keep_blocks) do
    folder = st |> get(:blocks) |> String.trim()
    folder = if folder == "/", do: folder, else: String.trim_trailing(folder, "/")

    case Monero.Node.check(folder, st.settings["pruned"]) do
      :ok ->
        # (another folder's blocks aren't these)
        same? = folder == st.settings["blocks"]
        settings = Map.merge(st.settings, %{"blocks" => folder, "caught_up" => same? and st.settings["caught_up"]})
        {%{st | settings: settings, own: :starting, error: nil}, [{:save, settings}, :start_own]}

      {:error, why} ->
        {%{st | error: why}, []}
    end
  end

  # (stopped by the person: not started by itself the next time)
  defp act(st, :stop_blocks) do
    settings = Map.merge(st.settings, %{"blocks" => nil, "caught_up" => false})
    {%{st | settings: settings, own: nil, network: nil, message: "Your node is stopping. Its blocks stay where they are."}, [{:save, settings}, :stop_blocks]}
  end

  defp act(st, :show_words) do
    ok? = right?(st.check, get(st, :seed_password))
    st = %{st | text: Map.delete(st.text, :seed_password)}
    if ok?, do: ask(st, :seed, "Reading the words...", :seed), else: {%{st | error: "That isn't the wallet's password."}, []}
  end

  defp act(st, :hide_words), do: {%{st | words: nil}, []}
  defp act(st, _), do: {st, []}

  defp ask(st, tag, saying, what), do: {%{st | job: {tag, saying}, error: nil, message: nil}, [{:wallet, tag, what}]}

  defp relay(st), do: ask(%{st | text: Map.delete(st.text, :confirm), touch: false}, :relay, "Sending...", {:relay, st.review})

  defp setting(st, key, value) do
    st = %{st | settings: Map.put(st.settings, key, value)}
    {st, [{:save, st.settings}]}
  end

  @doc "Is a payment on the screen, waiting to be approved? Its reference (a security key is asked for that one), or nil."
  def wants_touch(%{review: %{ref: ref}, job: nil, keys: n}) when n > 0, do: ref
  def wants_touch(_), do: nil

  defp check(pw) do
    salt = :crypto.strong_rand_bytes(16)
    {salt, stretch(pw, salt)}
  end

  defp right?({salt, hash}, pw), do: :crypto.hash_equals(hash, stretch(pw, salt))
  defp right?(_, _), do: false
  defp stretch(pw, salt), do: :crypto.pbkdf2_hmac(:sha256, pw, salt, 50_000, 32)

  # -- drawing ---------------------------------------------------------------------------------

  defp px(hex), do: Render.rgb(hex)

  @doc "Draw the window: `{canvas, st}` (the state keeps where things were, for clicks)."
  def render(st) do
    d = %{c: Canvas.new(st.w, st.h, px(@face)), r: []}

    d =
      cond do
        st.screen == :welcome -> welcome(d, st)
        st.screen == :locked -> locked(d, st)
        st.screen in [:new, :restore] -> make(d, st)
        st.screen == :words -> words(d, st)
        st.screen == :words_check -> words_check(d, st)
        st.review != nil -> review(d, st)
        true -> d |> tabs(st) |> tab(st, st.tab)
      end

    d = status_bar(d, st)
    {d.c, %{st | regions: d.r}}
  end

  defp region(d, x, y, w, h, action), do: %{d | r: [{x, y, w, h, action} | d.r]}
  defp fill(d, x, y, w, h, color), do: %{d | c: Canvas.fill(d.c, x, y, w, h, px(color))}
  defp box(d, x, y, w, h, style, face \\ nil), do: %{d | c: if(face, do: Canvas.bevel(d.c, x, y, w, h, style, face), else: Canvas.bevel(d.c, x, y, w, h, style))}

  defp text(d, x, y, s, opts \\ []) do
    %{d | c: Canvas.text(d.c, x, y, s, px(opts[:fg] || @dark), px(opts[:bg] || @face), Keyword.take(opts, [:bold, :max_w]))}
  end

  # Words over as many lines as they need: `{d, the y after them}`.
  defp para(d, x, y, w, s, opts \\ []) do
    s |> Lepton.Reader.UI.wrap(w, 99) |> Enum.reduce({d, y}, fn line, {d, y} -> {text(d, x, y, line, opts), y + 18} end)
  end

  defp width(label), do: Canvas.text_width(label) + 20

  defp button(d, x, y, label, action, opts \\ []) do
    w = opts[:w] || width(label)
    d = box(d, x, y, w, 24, if(opts[:pressed], do: :sunken, else: :raised))
    d = text(d, x + div(w - Canvas.text_width(label), 2), y + 4, label, fg: if(opts[:off], do: @shadow, else: @dark), bold: opts[:bold] == true)
    if opts[:off], do: d, else: region(d, x, y, w, 24, action)
  end

  defp field(d, st, x, y, w, key, opts \\ []) do
    lines = opts[:lines] || 1
    h = lines * 16 + 8
    cols = div(w - 10, 8)
    value = get(st, key)
    value = if opts[:secret], do: String.duplicate("*", String.length(value)), else: value

    shown =
      if lines > 1,
        do: (case value |> String.graphemes() |> Enum.chunk_every(cols) |> Enum.map(&Enum.join/1) |> Enum.take(-lines) do [] -> [""]; l -> l end),
        else: [String.slice(value, max(String.length(value) - cols + 1, 0)..-1//1)]

    d = box(d, x, y, w, h, :sunken, @white)
    d = shown |> Enum.with_index() |> Enum.reduce(d, fn {l, i}, d -> text(d, x + 4, y + 4 + i * 16, l, bg: @white) end)

    d =
      if st.focus == key and st.job == nil,
        do: fill(d, x + 4 + min(String.length(List.last(shown)), cols) * 8, y + 4 + (length(shown) - 1) * 16, 1, 16, @dark),
        else: d

    region(d, x, y, w, h, {:focus, key})
  end

  # Monero's M on its orange disc, `s` pixels to each of its 16.
  @logo [
    "     oooooo     ",
    "   oooooooooo   ",
    "  oooooooooooo  ",
    " oowwoooooowwoo ",
    " oowwwoooowwwoo ",
    "ooowwwwoowwwwooo",
    "ooowwwwwwwwwwooo",
    "ooowwowwwwowwooo",
    "ooowwoowwoowwooo",
    "ooowwoooooowwooo",
    "gggwwggggggwwggg",
    " ggggggggggggggg",
    " gggggggggggggg ",
    "  gggggggggggg  ",
    "   gggggggggg   ",
    "     gggggg     "
  ]

  @doc false
  def logo(c, x, y, s) do
    art = for row <- @logo, line = row |> String.graphemes() |> Enum.map_join(&String.duplicate(&1, s)), _ <- 1..s, do: line
    Canvas.art(c, x, y, art, %{"o" => @orange, "w" => @white, "g" => "#4c4c4c"})
  end

  defp dialog(d, st, w, h, title) do
    {x, y} = {div(st.w - w, 2), max(div(st.h - @status - h, 2), 6)}
    d = box(d, x, y, w, h, :raised)
    d = %{d | c: logo(d.c, x + 18, y + 14, 2)}
    {text(d, x + 62, y + 22, title, bold: true, max_w: w - 80), x, y}
  end

  defp notice(d, st, x, y, w) do
    cond do
      st.error -> elem(para(d, x, y, w, st.error, fg: @red), 0)
      st.job -> text(d, x, y, elem(st.job, 1), max_w: w)
      not st.ready -> text(d, x, y, "Starting the wallet program...", fg: @soft, max_w: w)
      true -> d
    end
  end

  defp welcome(d, st) do
    {d, x, y} = dialog(d, st, 520, 270, "Monero")
    {d, y2} = para(d, x + 20, y + 62, 480, "A wallet keeps your Monero (XMR), sends it, receives it, and is paid what this computer mines. It is yours alone: nobody can recover it for you, so keep its 25 words on paper.")
    d = notice(d, st, x + 20, y2 + 8, 480)
    d = button(d, x + 20, y + 226, "Make a new wallet", {:go, :new})
    button(d, x + 30 + width("Make a new wallet"), y + 226, "Restore from 25 words", {:go, :restore})
  end

  defp locked(d, st) do
    shown = Enum.take(st.wallets, 6)
    h = 226 + if(length(shown) > 1, do: length(shown) * 22 + 8, else: 0)
    {d, x, y} = dialog(d, st, 460, h, st.wallet || "Monero")

    {d, y0} =
      if length(shown) > 1 do
        d = shown |> Enum.with_index() |> Enum.reduce(d, fn {name, i}, d ->
          ry = y + 60 + i * 22
          sel? = name == st.wallet
          d = if sel?, do: fill(d, x + 20, ry, 420, 20, @navy), else: d
          d |> text(x + 26, ry + 2, name, fg: if(sel?, do: @white, else: @dark), bg: if(sel?, do: @navy, else: @face), max_w: 400) |> region(x + 20, ry, 420, 20, {:wallet, name})
        end)

        {d, y + 68 + length(shown) * 22}
      else
        {d, y + 60}
      end

    d = text(d, x + 20, y0 + 8, "Password:")
    d = field(d, st, x + 110, y0 + 4, 220, :password, secret: true)
    d = button(d, x + 340, y0 + 4, "Open", :open, w: 100, off: not st.ready or st.job != nil)
    d = notice(d, st, x + 20, y0 + 40, 420)
    d = button(d, x + 20, y + h - 38, "New wallet", {:go, :new})
    button(d, x + 30 + width("New wallet"), y + h - 38, "Restore from 25 words", {:go, :restore})
  end

  defp make(d, st) do
    restore? = st.screen == :restore
    h = if restore?, do: 440, else: 290
    {d, x, y} = dialog(d, st, 560, h, if(restore?, do: "Restore a wallet", else: "Make a new wallet"))

    {d, y0} =
      Enum.reduce([{"Name:", :name, false}, {"Password:", :password, true}, {"Again:", :again, true}], {d, y + 64}, fn {label, f, secret}, {d, fy} ->
        {d |> text(x + 20, fy + 4, label) |> field(st, x + 130, fy, 300, f, secret: secret), fy + 32}
      end)

    {d, y0} =
      if restore? do
        d = d |> text(x + 20, y0 + 4, "25 words:") |> field(st, x + 130, y0, 410, :words, lines: 5)
        d = d |> text(x + 20, y0 + 100, "Made on:") |> field(st, x + 130, y0 + 96, 140, :since)
        d = text(d, x + 280, y0 + 100, "2024-03-31, or a height", fg: @soft)
        para(d, x + 20, y0 + 130, 520, "The date saves looking at the years before it. Without it, every block since 2014 is read, which takes many hours.", fg: @soft)
      else
        para(d, x + 20, y0 + 4, 520, "The password locks the wallet on this computer. The 25 words, shown next, are the wallet itself.", fg: @soft)
      end

    d = notice(d, st, x + 20, y0 + 6, 520)
    label = if restore?, do: "Restore", else: "Make wallet"
    d = button(d, x + 20, y + h - 38, label, if(restore?, do: :restore, else: :create), off: not st.ready or st.job != nil)
    button(d, x + 30 + width(label), y + h - 38, "Cancel", :escape, off: st.job != nil)
  end

  defp word_grid(d, st, x, y) do
    st.words |> Enum.with_index() |> Enum.reduce(d, fn {word, i}, d ->
      {wx, wy} = {x + div(i, 9) * 180, y + rem(i, 9) * 20}
      d |> text(wx, wy, String.pad_leading("#{i + 1}.", 3), fg: @soft) |> text(wx + 32, wy, word, bold: true)
    end)
  end

  defp words(d, st) do
    {d, x, y} = dialog(d, st, 600, 410, "Write down these 25 words")
    {d, y0} = para(d, x + 20, y + 62, 560, "They are the wallet: with them you can restore it anywhere, and so can anyone else who sees them. Write them on paper, in order, and keep it safe. Don't photograph them or save them in a file.")
    d = word_grid(d, st, x + 30, y0 + 12)
    button(d, x + 20, y + 372, "I have written them down", :written)
  end

  defp words_check(d, st) do
    {d, x, y} = dialog(d, st, 460, 230, "Check what you wrote")
    [a, b] = st.ask
    d = d |> text(x + 20, y + 70, "Word #{a}:") |> field(st, x + 120, y + 66, 200, :first)
    d = d |> text(x + 20, y + 102, "Word #{b}:") |> field(st, x + 120, y + 98, 200, :second)
    d = notice(d, st, x + 20, y + 136, 420)
    d = button(d, x + 20, y + 192, "Done", :check_words, w: 90)
    button(d, x + 120, y + 192, "Show the words again", :words_again)
  end

  # -- the open wallet

  defp tabs(d, st) do
    {d, _} =
      Enum.reduce(@tabs, {d, 4}, fn {tab, label}, {d, x} ->
        label = if tab == :mine and st.mining, do: "Mining", else: label
        {button(d, x, 4, label, {:tab, tab}, pressed: st.tab == tab, bold: st.tab == tab, w: 88, off: st.job != nil and st.tab != tab), x + 92}
      end)

    d = button(d, st.w - 64, 4, "Lock", :lock, w: 60)
    box(d, 0, @top - 2, st.w, 2, :thin_sunken)
  end

  defp transfers(st), do: if(st.info, do: st.info.transfers, else: [])
  defp list_top(st), do: @top + 92 + if(st.warning, do: 62, else: 0)
  defp rows(st), do: max(div(st.h - @status - list_top(st) - 56, @row), 1)

  defp tab(d, %{info: nil} = st, t) when t in [:history, :send, :receive, :mine] do
    text(d, 20, @top + 20, if(st.error, do: st.error, else: "Looking at the wallet..."), fg: if(st.error, do: @red, else: @shadow), max_w: st.w - 40)
  end

  defp tab(d, st, :history) do
    i = st.info
    d = %{d | c: logo(d.c, 16, @top + 14, 3)}
    d = text(d, 80, @top + 14, "Balance", fg: @soft)
    d = text(d, 80, @top + 32, "#{Monero.format(i.balance)} XMR", bold: true)

    d =
      if i.unlocked != i.balance,
        do: text(d, 80, @top + 52, "#{Monero.format(i.unlocked)} can be sent now; the rest in about #{max(i.unlock_blocks, 1) * 2} minutes.", fg: @soft, max_w: st.w - 100),
        else: d

    d =
      if st.warning do
        d = box(d, 8, @top + 84, st.w - 16, 58, :raised)
        {d, _} = para(d, 16, @top + 88, st.w - 110, st.warning, fg: @red)
        button(d, st.w - 80, @top + 100, "OK", :seen, w: 60)
      else
        d
      end

    top = list_top(st)
    n = rows(st)
    d = box(d, 8, top, st.w - 16, n * @row + 8, :sunken, @white)
    shown = st |> transfers() |> Enum.drop(st.scroll) |> Enum.take(n)

    d =
      shown |> Enum.with_index() |> Enum.reduce(d, fn {t, k}, d ->
        y = top + 4 + k * @row
        sel? = st.selected == {t.id, t.kind}
        {bg, fg} = if sel?, do: {@navy, @white}, else: {@white, @dark}
        d = if sel?, do: fill(d, 10, y, st.w - 20, @row, @navy), else: d
        out? = t.kind in ["out", "pending", "failed"]
        amount = if(out?, do: "-", else: "+") <> Monero.format(t.amount)
        color = cond do sel? -> @white; t.kind == "failed" -> @shadow; out? -> @red; true -> @green end
        d = text(d, 16, y + 3, when_text(t.time), fg: fg, bg: bg)
        d = text(d, 160, y + 3, kind(t), fg: fg, bg: bg, max_w: st.w - 160 - 190)
        d = text(d, st.w - 20 - Canvas.text_width(amount), y + 3, amount, fg: color, bg: bg)
        region(d, 10, y, st.w - 20, @row, {:select, {t.id, t.kind}})
      end)

    d = if shown == [], do: text(d, 20, top + 10, "Nothing yet. What you receive, send and mine is listed here.", fg: @soft, bg: @white, max_w: st.w - 40), else: d
    detail(d, st, top + n * @row + 12)
  end

  defp tab(d, st, :send) do
    y = @top + 16
    d = text(d, 20, y, "You can send #{Monero.format(st.info.unlocked)} XMR, less the fee.")
    d = d |> text(20, y + 34, "To:") |> field(st, 110, y + 30, st.w - 130, :address, lines: 2)
    d = d |> text(20, y + 84, "Amount:") |> field(st, 110, y + 80, 180, :amount) |> text(298, y + 84, "XMR") |> button(340, y + 80, "Everything", :everything)
    d = button(d, 110, y + 124, "Review...", :review, off: st.job != nil, w: 110)
    {d, _} = para(d, 20, y + 166, st.w - 40, "Nothing is sent until you have seen the address, the amount and the fee, and approved them. A payment can't be taken back. Ctrl+V pastes an address.", fg: @soft)
    notice(d, st, 20, y + 216, st.w - 40)
  end

  defp tab(d, st, :receive) do
    y = @top + 16
    d = text(d, 20, y, "Your address, to give to whoever pays you:")
    d = box(d, 20, y + 24, st.w - 40, 46, :sunken, @white)
    cols = div(st.w - 56, 8)
    d = st.address |> String.graphemes() |> Enum.chunk_every(cols) |> Enum.with_index() |> Enum.reduce(d, fn {l, i}, d -> text(d, 28, y + 30 + i * 16, Enum.join(l), bg: @white) end)
    d = button(d, 20, y + 80, "Copy", {:copy, st.address, "the address"}, w: 80, bold: true)
    d = button(d, 110, y + 80, "New address", :new_address, off: st.job != nil)
    d = qr(d, st, 20, y + 116)
    {d, y2} = para(d, 250, y + 120, st.w - 270, "A new address for each payer keeps them from knowing they pay the same person. All of them lead to this wallet, and the old ones keep working.", fg: @soft)
    {d, y3} = para(d, 250, y2 + 10, st.w - 270, "A payment shows in the list within a minute or so, and can be sent on after 10 blocks (about 20 minutes).", fg: @soft)
    notice(d, st, 250, y3 + 10, st.w - 270)
  end

  defp tab(d, st, :mine) do
    y = @top + 16
    d = d |> text(20, y + 4, "Pool:") |> then(&if(st.mining, do: text(&1, 110, y + 4, st.settings["pool"]), else: field(&1, st, 110, y, 300, :pool)))

    {d, _} =
      if st.mining, do: {d, 0}, else: Enum.reduce(Monero.pools(), {d, 110}, fn p, {d, x} -> {button(d, x, y + 30, hd(String.split(p, ":")), {:pool, p}), x + width(hd(String.split(p, ":"))) + 6} end)

    d = text(d, 20, y + 70, "Cores:")
    d = d |> button(110, y + 66, "-", {:threads, -1}, w: 28, off: st.mining) |> text(150, y + 70, "#{st.settings["threads"]} of #{System.schedulers_online()}") |> button(210, y + 66, "+", {:threads, 1}, w: 28, off: st.mining)
    d = button(d, 270, y + 66, if(st.settings["battery"], do: "[x] On battery too", else: "[ ] On battery too"), :battery)
    d = if st.mining, do: button(d, 20, y + 104, "Stop mining", :stop_mining, w: 130, bold: true), else: button(d, 20, y + 104, "Start mining", :mine, w: 130, bold: true)
    d = box(d, 20, y + 142, st.w - 40, 92, :sunken, @white)

    {d, _} =
      Enum.reduce(mining_lines(st), {d, y + 150}, fn {a, b}, {d, ly} ->
        {d |> text(30, ly, a, fg: @soft, bg: @white) |> text(150, ly, b, bg: @white, max_w: st.w - 190), ly + 20}
      end)

    {d, y2} = para(d, 20, y + 244, st.w - 40, "A pool shares what its miners find, less a fee of about 1%, and pays this wallet once you have earned its least payment (its website says how much). It sees this wallet's main address and your IP address. XMRig, the miner, mines 1% of the time for its authors.", fg: @soft)
    {d, y3} = para(d, 20, y2 + 6, st.w - 40, "Mining uses power and makes heat; on a laptop the electricity may well cost more than it earns. It stops when this window closes.", fg: @soft)
    notice(d, %{st | ready: true}, 20, y3 + 6, st.w - 40)
  end

  defp tab(d, %{words: words} = st, :settings) when words != nil do
    d = text(d, 20, @top + 16, "This wallet's 25 words. Anyone who sees them can take what's in it.", bold: true)
    d = word_grid(d, st, 40, @top + 48)
    button(d, 20, @top + 250, "Hide them", :hide_words)
  end

  defp tab(d, st, :node) do
    y = @top + 16
    d = text(d, 20, y, "A public node", bold: true)
    {d, y2} = para(d, 20, y + 20, st.w - 40, "The computer this wallet asks for Monero's blocks, and sends payments through. It sees your IP address, but not your keys, balance or addresses. One of your own is the most private.", fg: @soft)
    d = d |> field(st, 20, y2 + 6, 420, :node) |> button(450, y2 + 6, "Use it", :use_node, off: st.job != nil)
    {d, _} = Enum.reduce(Monero.nodes(), {d, 20}, fn n, {d, x} -> {button(d, x, y2 + 38, URI.parse(n).host, {:node, n}), x + width(URI.parse(n).host) + 6} end)
    y = y2 + 84
    d = text(d, 20, y, "Your own node: the blocks on this computer, or on a drive", bold: true)
    {d, y2} = para(d, 20, y + 20, st.w - 40, "It checks every block itself, and tells nobody that you have a wallet. The first copy takes a day or more; the public node is used until then. It runs while this window is open. Stop it before you eject its drive.", fg: @soft)
    {d, y} = own_node(d, st, y2 + 6)
    notice(d, st, 20, y + 8, st.w - 40)
  end

  defp tab(d, st, :settings) do
    y = @top + 16
    d = text(d, 20, y, "The 25 words", bold: true)
    {d, y2} = para(d, 20, y + 20, st.w - 40, "They restore the wallet if this computer is lost. Type its password to see them.", fg: @soft)
    d = d |> field(st, 20, y2 + 6, 220, :seed_password, secret: true) |> button(250, y2 + 6, "Show them", :show_words, off: st.job != nil)
    y = y2 + 50
    d = text(d, 20, y, "Approving payments", bold: true)

    said =
      if st.keys > 0,
        do: "With the wallet's password, or a touch of a security key registered for logging in (you have #{st.keys}).",
        else: "With the wallet's password. A touch of a YubiKey does too, once it's registered for logging in: sudo security-key add."

    {d, y2} = para(d, 20, y + 20, st.w - 40, said, fg: @soft)
    notice(d, st, 20, y2 + 8, st.w - 40)
  end

  defp own_node(d, %{own: nil} = st, y) do
    d = d |> text(20, y + 4, "Folder:") |> field(st, 90, y, 350, :blocks) |> button(450, y, "Keep the blocks here", :keep_blocks, off: st.job != nil)

    {d, _} =
      Enum.reduce(Enum.take(st.drives, 4), {d, 90}, fn drive, {d, x} ->
        label = String.slice(Path.basename(drive.dir), 0, 20) <> if(drive.free, do: " (#{div(drive.free, 1_000_000_000)} GB free)", else: "")
        if x + width(label) < st.w - 10, do: {button(d, x, y + 34, label, {:drive, drive.dir}), x + width(label) + 6}, else: {d, x}
      end)

    y = if st.drives == [], do: y + 34, else: y + 68
    label = if st.settings["pruned"], do: "[x] Pruned: all a wallet needs, about 100 GB", else: "[ ] Pruned: every block whole, up to 300 GB"
    {button(d, 90, y, label, :pruned), y + 30}
  end

  defp own_node(d, st, y) do
    d = d |> text(20, y + 4, "Folder:") |> text(90, y + 4, st.settings["blocks"] || "", max_w: st.w - 110)
    d = d |> text(20, y + 26, "Now:") |> text(90, y + 26, own_text(st), max_w: st.w - 110)
    {button(d, 90, y + 50, "Stop it", :stop_blocks, off: st.job != nil), y + 80}
  end

  defp own_text(%{own: %{synchronized: true} = o}), do: "up to date (block #{o.height}); this wallet uses it"
  defp own_text(%{own: %{height: h, target: t}}) when t > h, do: "copying: block #{h} of #{t} (#{Float.floor(h * 100 / t, 1)}%)"
  defp own_text(_), do: "starting, and looking for other nodes..."

  defp review(d, st) do
    r = st.review
    {d, x, y} = dialog(d, st, 620, 360, if(st.job, do: "Sending...", else: "Send this?"))
    d = text(d, x + 20, y + 64, "To", fg: @soft)

    # (in fours, as it's easiest to compare)
    d =
      r.address |> String.graphemes() |> Enum.chunk_every(4) |> Enum.map(&Enum.join/1) |> Enum.chunk_every(12) |> Enum.with_index()
      |> Enum.reduce(d, fn {groups, i}, d -> text(d, x + 100, y + 64 + i * 18, Enum.join(groups, " "), bold: true) end)

    d =
      [{"Amount", r.amount, false}, {"Fee", r.fee, false}, {"In all", r.amount + r.fee, true}] |> Enum.with_index() |> Enum.reduce(d, fn {{label, n, bold}, i}, d ->
        ry = y + 130 + i * 22
        d |> text(x + 20, ry, label, fg: @soft) |> text(x + 100, ry, Monero.format(n) <> " XMR", bold: bold)
      end)

    d = d |> text(x + 20, y + 214, "Password:") |> field(st, x + 100, y + 210, 240, :confirm, secret: true)

    d =
      cond do
        st.job != nil -> d
        st.touch -> text(d, x + 352, y + 214, "or touch your security key", fg: @navy, bold: true, max_w: 260)
        st.keys > 0 -> text(d, x + 352, y + 214, "or plug in your security key", fg: @soft, max_w: 260)
        true -> d
      end

    {d, _} = para(d, x + 20, y + 246, 580, "Check the address against where you got it: a payment can't be taken back.", fg: @soft)
    d = notice(d, st, x + 20, y + 276, 580)
    d = button(d, x + 20, y + 320, "Send", :send, w: 110, bold: true, off: st.job != nil)
    button(d, x + 140, y + 320, "Cancel", :cancel, w: 90, off: st.job != nil)
  end

  # The chosen transaction: its id (for a block explorer, or the payer).
  defp detail(d, st, y) do
    case Enum.find(transfers(st), &({&1.id, &1.kind} == st.selected)) do
      nil ->
        d

      t ->
        d = text(d, 12, y + 4, String.slice(t.id, 0, 32) <> "...", max_w: 300)
        d = button(d, 290, y, "Copy the transaction's ID", {:copy, t.id, "the transaction's ID"})
        if t.kind in ["out", "pending"], do: text(d, 520, y + 4, "fee #{Monero.format(t.fee)}", fg: @soft, max_w: st.w - 530), else: d
    end
  end

  defp kind(%{kind: "failed"}), do: "Failed: not sent"
  defp kind(%{kind: "pending"}), do: "Sent: waiting for a block"
  defp kind(%{kind: "pool"}), do: "Receiving: waiting for a block"
  defp kind(%{kind: "out"}), do: "Sent"
  defp kind(%{kind: "block"} = t), do: "Mined" <> confirmations(t)
  defp kind(t), do: "Received" <> confirmations(t)
  defp confirmations(%{locked: true, confirmations: n}), do: " (#{n} blocks so far)"
  defp confirmations(_), do: ""

  defp when_text(0), do: ""

  defp when_text(t) do
    {{y, m, day}, {h, min, _}} = t |> :calendar.system_time_to_local_time(:second)
    :io_lib.format("~4..0B-~2..0B-~2..0B ~2..0B:~2..0B", [y, m, day, h, min]) |> to_string()
  end

  defp qr(d, %{qr: rows}, x, y) when is_list(rows) and rows != [] do
    s = max(div(200, length(rows) + 8), 2)
    size = (length(rows) + 8) * s
    d = fill(d, x, y, size, size, @white)

    rows |> Enum.with_index() |> Enum.reduce(d, fn {row, j}, d ->
      # (runs of dark squares, one rectangle each)
      row |> Enum.with_index() |> Enum.chunk_by(&elem(&1, 0)) |> Enum.reduce(d, fn [{dark, i} | _] = run, d ->
        if dark, do: fill(d, x + (i + 4) * s, y + (j + 4) * s, length(run) * s, s, @dark), else: d
      end)
    end)
  end

  defp qr(d, _, _, _), do: d

  defp mining_lines(%{mining: false}), do: [{"", "Not mining."}]
  defp mining_lines(%{paused: true}), do: [{"", "Paused: on battery. It goes on when the charger is in."}]
  defp mining_lines(%{miner: nil}), do: [{"", "Starting (it fills 2 GB of memory first)..."}]

  defp mining_lines(%{miner: m} = st) do
    day = case st.network do {:ok, %{difficulty: diff}} -> Monero.daily_estimate(m.hashrate, diff); _ -> nil end

    [
      {"Speed", if(m.hashrate > 0, do: "#{round(m.hashrate)} hashes a second", else: "measuring...")},
      {"Pool", if(m.connected, do: "connected for #{duration(m.seconds)}", else: "connecting...")},
      {"Shares", "#{m.good} accepted" <> if(m.total > m.good, do: ", #{m.total - m.good} refused", else: "")},
      {"Earning", if(day && m.hashrate > 0, do: "about #{short(day)} XMR a day, before the pool's fee", else: "...")}
    ]
  end

  # (an estimate: five decimals say enough)
  defp short(n), do: :erlang.float_to_binary(n / Monero.unit(), decimals: if(n < 10_000_000, do: 8, else: 5))

  defp duration(s) when s < 60, do: "#{s} seconds"
  defp duration(s) when s < 3600, do: "#{div(s, 60)} min"
  defp duration(s), do: "#{div(s, 3600)} h #{div(rem(s, 3600), 60)} min"

  defp status_bar(d, st) do
    y = st.h - @status
    d = box(d, 2, y + 2, st.w - 4, @status - 4, :thin_sunken)
    text(d, 8, y + 3, st.message || sync_text(st), max_w: st.w - 16)
  end

  @doc "How far the wallet has got with the blocks."
  def sync_text(%{info: nil}), do: ""

  def sync_text(st) do
    case st.network do
      {:ok, %{height: top}} when st.info.height >= top - 2 ->
        "Up to date: block #{top}."

      {:ok, %{height: top}} ->
        done = div(max(st.info.height - st.from, 0) * 100, max(top - st.from, 1))
        "Reading the blocks: #{st.info.height} of #{top} (#{done}%). The balance isn't complete yet."

      {:error, why} ->
        "The node can't be used (#{why}): what's shown may be old. The Node tab has others."

      nil ->
        "Asking the node..."
    end
  end
end
