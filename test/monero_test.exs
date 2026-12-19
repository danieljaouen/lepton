defmodule Lepton.MoneroTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Monero
  alias Lepton.Monero.{Miner, Node, UI}

  @xmr 1_000_000_000_000
  @to "44AFFq5kSiGBoZ4NMDwYtN18obc8AemS33DBLWs3H7otXft3XjrpDtQGv7SqSsaBYBb98uNbr2VBBEt7f2wfn3RVGQBEP3A"
  @words String.duplicate("word ", 24) <> "last"

  defp keys(st, list), do: Enum.reduce(list, {st, []}, fn k, {st, fx} -> {st, more} = UI.handle(st, {:key, k, 0}); {st, fx ++ more} end)
  defp typed(st, text), do: st |> keys(text |> String.graphemes() |> Enum.map(&if(&1 == " ", do: "SPC", else: &1))) |> elem(0)
  defp event(st, e), do: UI.handle(st, e)

  # A click on what does `action`, where it is drawn.
  defp click(st, action) do
    {_, st} = UI.render(st)
    {x, y, w, h, _} = Enum.find(st.regions, &(elem(&1, 4) == action)) || flunk("nothing does #{inspect(action)}")
    UI.handle(st, {:click, x + div(w, 2), y + div(h, 2)})
  end

  defp info(more \\ %{}) do
    Map.merge(%{balance: 5 * @xmr, unlocked: 3 * @xmr, unlock_blocks: 4, height: 100, address: "4main", receive: %{"address" => "8sub"}, transfers: []}, more)
  end

  # A wallet open, with the password "correct horse".
  defp open(opts \\ []) do
    st = UI.new([wallets: ["main"], home: "/nowhere"] ++ opts)
    {st, []} = event(st, {:engine, :ok})
    {st, [{:wallet, :open, {:open, "main", "correct horse"}}]} = st |> typed("correct horse") |> keys(["RET"])
    {st, [{:save, %{"wallet" => "main"}}]} = event(st, {:done, :open, :ok})
    {st, [{:qr, "8sub"}]} = event(st, {:done, :status, {:ok, info()}})
    st
  end

  # ... with a payment made, and shown to be approved.
  defp reviewing(opts \\ []) do
    {st, []} = click(open(opts), {:tab, :send})
    st = typed(st, @to) |> keys(["TAB"]) |> elem(0) |> typed("1.5")
    amount = div(3 * @xmr, 2)
    {st, [{:wallet, :prepare, {:prepare, @to, ^amount}}]} = keys(st, ["RET"])
    {st, []} = event(st, {:done, :prepare, {:ok, %{address: @to, amount: amount, fee: 30_000_000, parts: ["hex"]}}})
    st
  end

  test "amounts: exact, as integers; what isn't one is refused" do
    assert Monero.parse("1.5") == {:ok, 1_500_000_000_000}
    assert Monero.parse("0.000000000001") == {:ok, 1}
    assert Monero.parse("1.234567890123") == {:ok, 1_234_567_890_123}
    for bad <- ["", "0", "-1", "1e3", "1.0000000000001", "abc", "1.2.3"], do: assert({:error, _} = Monero.parse(bad), bad)
    for n <- [1, 10_000_000_000, @xmr, 1_234_567_890_123, 18_000_000 * @xmr], do: assert(Monero.parse(Monero.format(n)) == {:ok, n})
  end

  test "nodes, pools, dates and wallets' names; the settings are kept" do
    assert {:ok, "https://node.example.org:443"} = Monero.parse_node("https://node.example.org:443")
    assert {:ok, "http://127.0.0.1:18081"} = Monero.parse_node("http://127.0.0.1:18081")
    for bad <- ["", "ftp://x", "http://a b", "http://x\nrpc-login=a:b"], do: assert({:error, _} = Monero.parse_node(bad), bad)
    assert {:ok, "pool.example.org:3333"} = Monero.parse_pool("pool.example.org:3333")
    for bad <- ["", "pool", "pool:99999999", "a b:1"], do: assert({:error, _} = Monero.parse_pool(bad), bad)
    assert Monero.restore_height("") == {:ok, 0}
    assert Monero.restore_height("3000000") == {:ok, 3_000_000}
    {:ok, h} = Monero.restore_height("2024-03-31")
    # (block 3,117,000 or so; a few days before it, to be sure)
    assert h > 3_050_000 and h <= 3_117_500
    assert {:error, _} = Monero.restore_height("yesterday")

    home = tmp_dir("monerohome")
    assert Monero.name_error(home, "main") == nil
    for bad <- ["", "../x", "a/b", ".hidden"], do: assert(is_binary(Monero.name_error(home, bad)), bad)
    assert Monero.load_settings(home)["pool"] == hd(Monero.pools())
    refute Monero.load_settings(home)["battery"]
    Monero.save_settings(home, %{Monero.defaults() | "threads" => 1, "wallet" => "main"}, nil)
    assert %{"threads" => 1, "wallet" => "main"} = Monero.load_settings(home)
    assert Monero.daily_estimate(6_000_000_000, 720_000_000_000) == 432 * @xmr
  end

  test "a new wallet: its password typed twice, its 25 words shown, and two of them asked for" do
    {st, []} = click(UI.new(wallets: [], home: "/nowhere"), {:go, :new})
    st = st |> typed("main") |> keys(["TAB"]) |> elem(0) |> typed("correct horse") |> keys(["TAB"]) |> elem(0)
    # (the wallet program hasn't started)
    assert {_, []} = keys(st, ["RET"])
    {st, []} = event(st, {:engine, :ok})
    {st, []} = st |> typed("correct house") |> keys(["RET"])
    assert st.error =~ "aren't the same"
    {st, _} = keys(st, ["C-u"])
    {st, fx} = st |> typed("correct horse") |> keys(["RET"])
    assert [{:wallet, :create, {:create, "main", "correct horse"}}] = fx
    # (nothing while it's being made)
    assert {_, []} = keys(st, ["RET"])

    words = for i <- 1..25, do: "w#{i}"
    {st, [{:save, _}]} = event(st, {:done, :create, {:ok, Enum.join(words, " ")}})
    assert st.screen == :words and st.words == words
    {st, []} = keys(st, ["RET"])
    {st, []} = st |> typed("nope") |> keys(["RET"])
    assert st.screen == :words_check and st.error
    [a, b] = st.ask
    {st, _} = keys(st, ["C-u"])
    {st, _} = st |> typed("w#{a}") |> keys(["TAB"])
    {st, _} = st |> typed("w#{b}") |> keys(["RET"])
    assert st.screen == :main and st.words == nil and st.wallets == ["main"]
  end

  test "restoring takes 25 words; a wrong password opens nothing" do
    {st, _} = event(UI.new(wallets: ["main"], home: "/nowhere"), {:engine, :ok})
    {r, []} = click(st, {:go, :restore})
    fill = fn words -> Enum.reduce(["old", "correct horse", "correct horse", words, "2024-03-31"], r, fn t, st -> st |> typed(t) |> keys(["TAB"]) |> elem(0) end) end
    assert {%{error: "A wallet's words are 25; there are 3 here."}, []} = keys(fill.("one two three"), ["RET"])
    assert {_, [{:wallet, :restore, {:restore, "old", "correct horse", @words, height}}]} = keys(fill.(@words), ["RET"])
    assert height > 3_000_000

    {st, _} = st |> typed("nope") |> keys(["RET"])
    {st, []} = event(st, {:done, :open, {:error, "Invalid password"}})
    assert st.screen == :locked and st.error == "That isn't the wallet's password." and st.check == nil
  end

  test "sending: nothing is sent before the review is approved with the password, and then only what it shows" do
    {st, []} = click(open(), {:tab, :send})
    assert {%{error: "Paste or type" <> _}, []} = keys(st, ["RET"])
    st = typed(st, @to) |> keys(["TAB"]) |> elem(0)
    # (more than can be spent now)
    assert {%{error: "You can send 3" <> _}, []} = st |> typed("4") |> keys(["RET"])
    assert {_, [{:wallet, :prepare, {:prepare, @to, :all}}]} = st |> typed("everything") |> keys(["RET"])

    st = reviewing()
    {st, []} = keys(st, ["RET"])
    assert st.error == "That isn't the wallet's password."
    {st, []} = st |> typed("wrong") |> keys(["RET"])
    {st, fx} = st |> typed("correct horse") |> keys(["RET"])
    assert [{:wallet, :relay, {:relay, %{address: @to, amount: 1_500_000_000_000, parts: ["hex"]}}}] = fx
    # (again, while it is being sent: once is enough)
    assert {_, []} = st |> typed("correct horse") |> keys(["RET"])
    {st, [{:wallet, :status, :status}]} = event(st, {:done, :relay, {:ok, ["id"]}})
    assert st.review == nil and st.message =~ "Sent 1.5" and st.text[:amount] == nil

    # Cancelled: gone, and the wallet isn't asked for anything.
    assert {%{review: nil}, []} = keys(reviewing(), ["ESC"])

    # It may have been sent: said until it's read, not sent again.
    {st, _} = reviewing() |> typed("correct horse") |> keys(["RET"])
    {st, [{:wallet, :status, :status}]} = event(st, {:done, :relay, {:partly, [], "timeout"}})
    assert st.review == nil and st.warning =~ "may have been sent"
    assert {%{warning: nil}, []} = click(st, :seen)
  end

  test "a security key's touch approves the payment it was asked for, and no other" do
    # Without a key registered none is asked for.
    assert UI.wants_touch(reviewing()) == nil
    assert UI.wants_touch(open(keys: 1)) == nil
    st = reviewing(keys: 1)
    ref = UI.wants_touch(st)
    assert is_reference(ref)
    assert {_, []} = event(st, {:touched, make_ref()})
    # (the payment cancelled, and another made: the first one's touch is for nothing)
    {gone, []} = keys(st, ["ESC"])
    assert {_, []} = event(gone, {:touched, ref})
    assert {sending, [{:wallet, :relay, {:relay, %{address: @to}}}]} = event(st, {:touched, ref})
    assert UI.wants_touch(sending) == nil
    assert {_, []} = event(sending, {:touched, ref})
  end

  test "mining: to the wallet's address, with the cores chosen; locking stops it and forgets the wallet" do
    {st, []} = click(open(), {:tab, :mine})
    {st, [{:save, %{"threads" => n}}]} = click(st, {:threads, -1})
    {st, fx} = click(st, :mine)
    pool = hd(Monero.pools())
    assert {:mine, %{address: "4main", pool: ^pool, threads: ^n}} = List.last(fx)
    {st, []} = event(st, {:miner, %{hashrate: 2000, good: 3, total: 4, connected: true, seconds: 70}})
    {_, st} = UI.render(st)
    {st, []} = event(st, {:paused, true})
    {_, st} = UI.render(st)
    {locked, fx} = click(st, :lock)
    assert fx == [:stop_mining, {:wallet, :close, :close}]
    assert %{screen: :locked, info: nil, check: nil, address: nil, mining: false} = locked
    # (how it was, answered late)
    assert {%{info: nil}, []} = event(locked, {:done, :status, {:ok, info()}})

    conf = Miner.config(%{port: 1, token: "t"}, address: "4main", pool: pool, threads: 2)
    assert %{"donate-level" => 1, "http" => %{"host" => "127.0.0.1", "restricted" => true}, "pools" => [%{"tls" => true, "user" => "4main"}]} = conf
    assert conf["cpu"]["priority"] == 0
  end

  test "the 25 words again, for the password; every screen draws at every size" do
    {st, []} = click(open(), {:tab, :settings})
    {st, []} = click(st, {:focus, :seed_password})
    assert {%{error: "That isn't" <> _}, []} = st |> typed("nope") |> keys(["RET"])
    {st, [{:wallet, :seed, :seed}]} = st |> typed("correct horse") |> keys(["RET"])
    {shown, []} = event(st, {:done, :seed, {:ok, @words}})
    assert length(shown.words) == 25
    assert {%{words: nil}, []} = click(shown, {:tab, :send})

    transfers = for {k, i} <- Enum.with_index(~w(in out pending pool failed block)), do: %{id: "id#{i}", kind: k, amount: @xmr, fee: 1, time: 1_700_000_000, height: 9, confirmations: 2, locked: k == "in"}
    {st, []} = event(open(), {:done, :status, {:ok, info(%{transfers: transfers})}})
    {st, []} = event(st, {:qr, "8sub", for(_ <- 1..41, do: for(j <- 1..41, do: rem(j, 2) == 0))})
    {st, []} = click(st, {:select, {"id1", "out"}})
    assert {_, [{:copy, "id1"}]} = click(st, {:copy, "id1", "the transaction's ID"})
    tabs = for t <- [:history, :send, :receive, :mine, :node, :settings], do: %{st | tab: t, drives: [%{dir: "/media/a", free: 5_000_000_000, type: "exfat"}]}
    closed = for s <- [:welcome, :locked, :new, :restore, :words, :words_check], do: %{UI.new(wallets: ["a", "b"]) | screen: s, words: String.split(@words), ask: [3, 25]}

    for s <- [shown, %{st | tab: :node, own: :starting}, %{st | tab: :node, own: %{height: 5, target: 9, synchronized: false}}, %{st | warning: "It may have been sent."}, reviewing(keys: 1)] ++ tabs ++ closed, {w, h} <- [{780, 560}, {100, 100}, {1728, 1000}] do
      {s, []} = event(s, {:resize, w, h})
      {c, s} = UI.render(s)
      assert IO.iodata_length(Lepton.Photon.Canvas.rows(c)) == s.w * s.h * 4
    end

    for {net, said} <- [{nil, "Asking"}, {{:error, "x"}, "can't be used"}, {{:ok, %{height: 101}}, "Up to date"}, {{:ok, %{height: 300}}, "isn't complete"}],
        do: assert(UI.sync_text(%{st | network: net}) =~ said)
  end

  test "the blocks on a drive: only where it is plugged in, with room, and not on FAT32" do
    home = tmp_dir("moneroblocks")
    m = fn dir, type, opts -> %{device: "/dev/x", dir: dir, type: type, options: opts} end
    root = m.("/", "ext4", "rw")
    big = fn _ -> 500_000_000_000 end
    assert Node.check(home, true, [root], big) == :ok
    assert {:error, "The blocks need about 110 GB; 60 GB are free there."} = Node.check(home, true, [root], fn _ -> 60_000_000_000 end)
    assert {:error, "The blocks need about 300" <> _} = Node.check(home, false, [root], fn _ -> 200_000_000_000 end)
    # (unplugged: its folder would be on the computer's own disk)
    assert {:error, "The drive isn't plugged in" <> _} = Node.check("/media/usb", true, [root, m.("/media/other", "exfat", "rw")], big)
    assert {:error, "The drive isn't plugged in" <> _} = Node.check("/media", true, [root], big)
    assert {:error, "There is no folder" <> _} = Node.check("/media/usb/none", true, [root, m.("/media/usb", "exfat", "rw")], big)
    assert {:error, "Type the whole path" <> _} = Node.check("Backup", true, [root], big)
    assert {:error, "That drive is FAT32" <> _} = Node.check(home, true, [root, m.(home, "vfat", "rw")], big)
    assert {:error, "That drive can only be read."} = Node.check(home, true, [root, m.(home, "exfat", "ro,relatime")], big)
    assert [%{dir: "/media/My Disk", type: "exfat"}] = Node.drives([root, m.("/media/My\\040Disk", "exfat", "rw"), m.("/media/cd", "iso9660", "ro")])

    # Blocks there already need no more room, wherever they are in it.
    assert Node.data_dir(home) == Path.join(home, "monero")
    File.mkdir_p!(Path.join(home, "monero/lmdb"))
    assert Node.check(home, true, [root], fn _ -> 0 end) == :ok
    assert Node.data_dir(Path.join(home, "monero")) == Path.join(home, "monero")

    {st, []} = click(open(), {:tab, :node})
    {st, []} = event(st, {:drives, [%{dir: home, free: 5, type: "exfat"}]})
    {st, []} = click(st, {:drive, home})
    {st, fx} = keys(st, ["RET"])
    assert [{:save, %{"blocks" => ^home, "pruned" => true, "caught_up" => false}}, :start_own] = fx
    {st, []} = event(st, {:own, %{height: 10, target: 100, synchronized: false}})
    {st, [{:save, %{"caught_up" => true}}]} = event(st, :caught_up)
    # (a public node chosen meanwhile is for later)
    {st, []} = click(st, {:node, List.last(Monero.nodes())})
    assert {_, [{:save, %{"node" => _}}]} = click(st, :use_node)
    assert {%{own: nil}, [{:save, %{"blocks" => nil, "caught_up" => false}}, :stop_blocks]} = click(st, :stop_blocks)
    {st, []} = event(st, {:own_gone, "no space left"})
    assert st.error =~ "no space left"
  end

  test "the app: Monero and its miner, from Alpine, without another shell" do
    app = Lepton.Apps.get("monero")
    assert "monero" in app.packages and "xmrig" in app.packages
    assert "busybox" =~ app.exclude and "bash" =~ app.exclude
    # (readline and what it needs: the wallet program doesn't start without)
    for p <- ["monero", "readline", "libncursesw"], do: refute(p =~ app.exclude)
  end

  # (needs the programs: an unpacked Monero, LEPTON_MONERO_PREFIX=DIR, or the app)
  if System.get_env("LEPTON_MONERO_PREFIX") do
    test "the real wallet: made, locked, opened, refused; an address as a QR code" do
      alias Lepton.Monero.Wallet
      home = tmp_dir("monerowallet")
      {:ok, s} = Wallet.start(user: nil, home: home, node: "http://127.0.0.1:1", dir: home)
      on_exit(fn -> Lepton.Sys.shim("kill", ["-TERM", to_string(s.os_pid)]) end)
      {:ok, words} = Wallet.create(s, "main", "correct horse")
      assert length(String.split(words)) == 25
      {:ok, %{balance: 0, address: "4" <> _ = address}} = Wallet.status(s)
      Wallet.close(s)
      assert {:error, _} = Wallet.open(s, "main", "nope")
      assert :ok = Wallet.open(s, "main", "correct horse")
      assert {:ok, ^words} = Wallet.seed(s)
      assert {:error, _} = Wallet.prepare(s, "nonsense", 1)
      assert Monero.wallets(home) == ["main"]
      assert {:ok, %{mode: mode}} = File.stat(Path.join(home, "Monero/wallets/main.keys"))
      assert Bitwise.band(mode, 0o077) == 0
      assert length(Monero.qr("monero:" <> address)) == 41
      Wallet.stop(s)
    end
  end
end
