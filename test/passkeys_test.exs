defmodule Lepton.PasskeysTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.{CBOR, Passkeys, Vault}
  alias Lepton.Passkeys.Device
  alias Lepton.Vault.UI

  setup_all do
    old = Application.get_env(:lepton, :vault_kdf)
    Application.put_env(:lepton, :vault_kdf, {:argon2id, 1, 1, 1})
    on_exit(fn -> if old, do: Application.put_env(:lepton, :vault_kdf, old), else: Application.delete_env(:lepton, :vault_kdf) end)
    :ok
  end

  defp vault do
    path = Path.join(tmp_dir("passkeys"), ".vault/vault")
    :ok = Vault.create("root", path, "master password")
    on_exit(fn -> Vault.lock("root", path) end)
    path
  end

  # A context whose user always says `answer` (and the test hears what was asked).
  defp ctx(path, answer) do
    me = self()
    grants = :ets.new(:grants, [:public])

    %{
      user: "root",
      path: path,
      confirm: fn req -> send(me, {:asked, Map.delete(req, :find)}); if(is_function(answer), do: answer.(req), else: answer) end,
      granted?: &(:ets.lookup(grants, &1) != []),
      grant: &:ets.insert(grants, {&1})
    }
  end

  defp call(cmd, args, ctx) do
    case Passkeys.handle(cmd, CBOR.encode(args), ctx) do
      <<0, body::binary>> -> {:ok, elem(CBOR.decode(body), 1)}
      <<status>> -> {:error, status}
    end
  end

  defp cdh(text \\ "client data"), do: {:bytes, :crypto.hash(:sha256, text)}

  defp make(ctx, opts \\ []) do
    call(1, %{
      1 => opts[:cdh] || cdh(),
      2 => %{"id" => "example.com", "name" => "Example"},
      3 => %{"id" => {:bytes, opts[:user_id] || "user-1"}, "name" => opts[:name] || "alice", "displayName" => "Alice"},
      4 => opts[:algs] || [%{"alg" => -7, "type" => "public-key"}],
      5 => opts[:exclude],
      7 => %{"rk" => Keyword.get(opts, :rk, true)}
    } |> Map.reject(fn {_, v} -> v == nil end), ctx)
  end

  # What a site does with the answer: the authenticator data's parts, and the public key.
  defp parse_attestation(%{1 => "packed", 2 => {:bytes, auth}, 3 => %{"alg" => -7, "sig" => {:bytes, sig}}}) do
    <<rp_hash::binary-32, flags, count::32, aaguid::binary-16, len::16, cred::binary-size(len), cose::binary>> = auth
    {:ok, %{-2 => {:bytes, x}, -3 => {:bytes, y}, 1 => 2, 3 => -7}, ""} = CBOR.decode(cose)
    %{rp_hash: rp_hash, flags: flags, count: count, aaguid: aaguid, cred: cred, pub: <<4>> <> x <> y, auth: auth, sig: sig}
  end

  defp verify?(pub, data, sig), do: :crypto.verify(:ecdsa, :sha256, data, sig, [pub, :secp256r1])

  test "CBOR: CTAP2's canonical form (keys by their encoding), bytes and text, and back" do
    value = %{3 => [1, -1, true, nil], 1 => {:bytes, <<0, 255>>}, "rk" => false, 2 => "café", -1 => 1_000_000}
    bin = CBOR.encode(value)
    # 1, 2, 3, then -1 (0x20), then "rk"
    assert <<0xA5, 0x01, _::binary>> = bin
    assert {:ok, ^value, ""} = CBOR.decode(bin)
    assert CBOR.encode(%{"b" => 1, "aa" => 2, "a" => 3}) == <<0xA3, 0x61, ?a, 3, 0x61, ?b, 1, 0x62, ?a, ?a, 2>>
    assert CBOR.encode(1_000_000_000_000) == <<0x1B, 1_000_000_000_000::64>>
    assert {:error, :invalid} = CBOR.decode(<<0x5F>>)
    assert {:error, :invalid} = CBOR.decode(<<0x45, 1, 2>>)
    assert {:ok, 1.5, ""} = CBOR.decode(<<0xF9, 0x3E, 0x00>>)
  end

  test "CTAPHID: a message as 64-byte reports, an initialization packet then continuations" do
    [one] = Device.frames(0x01020304, 0x10, "hi")
    assert <<1, 2, 3, 4, 0x90, 0, 2, "hi", 0::size(55)-unit(8)>> = one
    frames = Device.frames(7, 0x10, :binary.copy("x", 200))
    assert length(frames) == 4 and Enum.all?(frames, &(byte_size(&1) == 64))
    assert <<7::32, 0::1, 2::7, _::binary>> = List.last(frames)
    assert <<0x06, 0xD0, 0xF1, _::binary>> = Device.descriptor()
    assert byte_size(Device.create2("Lepton Passkeys", "u")) == 4376
  end

  test "getInfo: FIDO 2.0, discoverable, user presence and verification, no PIN, ES256" do
    {:ok, info} = call(4, %{}, ctx(vault(), :allow))
    assert info[1] == ["FIDO_2_0"] and info[3] == {:bytes, Passkeys.aaguid()}
    assert info[4] == %{"rk" => true, "up" => true, "uv" => true, "plat" => false}
    refute Map.has_key?(info[4], "clientPin")
    assert info[10] == [%{"alg" => -7, "type" => "public-key"}]
  end

  test "make a passkey (asked first; kept in the vault, its key never shown), then sign in with it: the signatures check out" do
    path = vault()
    c = ctx(path, :allow)
    {:ok, att} = make(c)
    assert_received {:asked, %{kind: :register, rp: "example.com", rp_name: "Example", account: "alice"}}
    a = parse_attestation(att)
    assert a.rp_hash == :crypto.hash(:sha256, "example.com")
    # user present, verified, attested credential data; the counter stays 0
    assert a.flags == 0x45 and a.count == 0 and a.aaguid == Passkeys.aaguid()
    assert verify?(a.pub, a.auth <> elem(cdh(), 1), a.sig)

    {:ok, [item]} = Vault.items("root", path)
    assert %{"kind" => "passkey", "title" => "Example", "site" => "example.com", "username" => "alice", "passkey_discoverable" => "yes"} = item
    assert Vault.shown_fields(item) == ["site", "username"]

    # Signing in, the site naming the credential.
    {:ok, as} = call(2, %{1 => "example.com", 2 => cdh("sign in"), 3 => [%{"id" => {:bytes, a.cred}, "type" => "public-key"}]}, ctx(path, {:allow, item["id"]}))
    assert_received {:asked, %{kind: :sign_in, rp: "example.com"}}
    assert %{1 => %{"id" => {:bytes, cred}}, 2 => {:bytes, auth}, 3 => {:bytes, sig}} = as
    assert cred == a.cred and not Map.has_key?(as, 4)
    assert <<_::binary-32, 0x05, 0::32>> = auth
    assert verify?(a.pub, auth <> elem(cdh("sign in"), 1), sig)

    # Discoverable: no list; the account comes back with it.
    {:ok, as} = call(2, %{1 => "example.com", 2 => cdh("again")}, ctx(path, {:allow, item["id"]}))
    assert as[4] == %{"id" => {:bytes, "user-1"}, "name" => "alice", "displayName" => "Alice"}
    assert verify?(a.pub, elem(as[2], 1) <> elem(cdh("again"), 1), elem(as[3], 1))

    # Another site: none.
    assert {:error, 0x2E} = call(2, %{1 => "other.example", 2 => cdh()}, ctx(path, :none))
  end

  test "no: denied, excluded, an algorithm it hasn't, no such passkey; a new one for the same account replaces the old" do
    path = vault()
    assert {:error, 0x27} = make(ctx(path, :deny))
    assert {:ok, []} = Vault.items("root", path)
    assert {:error, 0x26} = make(ctx(path, :allow), algs: [%{"alg" => -257, "type" => "public-key"}])
    assert {:error, 0x14} = call(1, %{1 => cdh()}, ctx(path, :allow))
    assert {:error, 0x12} = {:error, :binary.first(Passkeys.handle(1, <<0xFF>>, ctx(path, :allow)))}

    {:ok, att} = make(ctx(path, :allow))
    a = parse_attestation(att)
    assert {:error, 0x19} = make(ctx(path, :allow), exclude: [%{"id" => {:bytes, a.cred}, "type" => "public-key"}])
    {:ok, _} = make(ctx(path, :allow))
    {:ok, items} = Vault.items("root", path)
    assert length(items) == 1
    {:ok, _} = make(ctx(path, :allow), user_id: "user-2", name: "bob", rk: false)
    {:ok, items} = Vault.items("root", path)
    assert length(items) == 2
    # bob's isn't discoverable: without a list, only alice's
    me = self()
    {:ok, _} = call(2, %{1 => "example.com", 2 => cdh()}, ctx(path, fn req -> send(me, {:found, Enum.map(req.find.(), & &1["username"])}); {:allow, hd(req.find.())["id"]} end))
    assert_received {:found, ["alice"]}
    # Reset isn't for web pages.
    assert {:error, 0x30} = call(7, %{}, ctx(path, :allow))
  end

  test "Firefox's silent check (up: false): answered without asking; with the vault locked, unlocked for it, and the sign-in that follows isn't asked again" do
    path = vault()
    {:ok, att} = make(ctx(path, :allow))
    a = parse_attestation(att)
    list = [%{"id" => {:bytes, a.cred}, "type" => "public-key"}]
    assert_received {:asked, %{kind: :register}}
    c = ctx(path, fn _ -> flunk("asked") end)
    {:ok, as} = call(2, %{1 => "example.com", 2 => cdh(), 3 => list, 5 => %{"up" => false}}, c)
    # not present, not verified
    assert <<_::binary-32, 0x00, 0::32>> = elem(as[2], 1)

    Vault.lock("root", path)
    c = ctx(path, fn %{kind: :unlock} -> :ok = Vault.unlock("root", path, "master password"); :allow end)
    {:ok, _} = call(2, %{1 => "example.com", 2 => cdh("ceremony"), 3 => list, 5 => %{"up" => false}}, c)
    assert_received {:asked, %{kind: :unlock, rp: "example.com"}}
    {:ok, as} = call(2, %{1 => "example.com", 2 => cdh("ceremony"), 3 => list}, c)
    refute_received {:asked, _}
    assert <<_::binary-32, 0x05, 0::32>> = elem(as[2], 1)
    # Another ceremony asks.
    {:ok, _} = call(2, %{1 => "example.com", 2 => cdh("next"), 3 => list}, %{c | confirm: fn _ -> send(self(), :asked_again); {:allow, hd(Passkeys.candidates(c, "example.com", [Base.url_encode64(a.cred, padding: false)]))["id"]} end})
    assert_received :asked_again
  end

  describe "the Passwords window, asked" do
    defp ui(path, req), do: UI.new(user: "root", path: path, request: req)
    defp keys(st, text), do: text |> String.graphemes() |> Enum.reduce(st, &UI.handle(&2, {:key, &1, 0}))
    defp key(st, k), do: UI.handle(st, {:key, k, 0})
    defp job(st), do: UI.handle(st, {:job_done, st.job, UI.run_job(st, st.job)})

    defp items(path, names) do
      {:ok, _} = Vault.update("root", path, &{:ok, Enum.map(names, fn n -> Vault.new_item(%{"kind" => "passkey", "title" => "Example", "site" => "example.com", "username" => n, "passkey_key" => "x"}) end) ++ &1, nil})
      {:ok, items} = Vault.items("root", path)
      items
    end

    test "make one: locked, the master password unlocks it and says yes; Escape says no; the screen says what and for whom" do
      path = vault()
      Vault.lock("root", path)
      req = %{kind: :register, rp: "example.com", rp_name: "Example", account: "alice"}
      st = ui(path, req)
      assert st.screen == :passkey and st.focus == :master
      {_canvas, st} = UI.render(st)
      st = st |> keys("master password") |> key("RET")
      assert st.job != nil
      st = job(st)
      assert st.answer == :allow
      assert ui(path, req) |> key("ESC") |> Map.get(:answer) == :deny
      # A wrong password: says so, no answer yet.
      Vault.lock("root", path)
      st = ui(path, req) |> keys("wrong one") |> key("RET") |> job()
      assert st.answer == nil and st.error =~ ~r/wrong/i
    end

    test "sign in: the site's passkeys to choose from; none, it says so" do
      path = vault()
      [_a, b] = items(path, ["alice", "bob"]) |> Enum.sort_by(& &1["username"])
      find = fn -> Enum.sort_by(Enum.filter(elem(Vault.items("root", path), 1), &(&1["site"] == "example.com")), & &1["username"]) end
      st = ui(path, %{kind: :sign_in, rp: "example.com", find: find})
      assert Enum.map(st.accounts, & &1["username"]) == ["alice", "bob"]
      {_canvas, st} = UI.render(st)
      assert (st |> key("<down>") |> key("RET")).answer == {:allow, b["id"]}
      st = ui(path, %{kind: :sign_in, rp: "example.com", find: fn -> [] end})
      {_canvas, st} = UI.render(st)
      assert key(st, "RET").answer == :none
    end
  end

  # The real thing: a uhid device, and a client on its /dev/hidrawN, as
  # Firefox is (a report written with its number, 0, first; 64 bytes read).
  @tag :native
  test "the virtual key: a hidraw node, its descriptor, CTAPHID's INIT, PING and CBOR; a passkey made and used through the kernel" do
    path = vault()
    me = self()
    confirm = fn req -> send(me, {:asked, req.kind}); if(req.kind == :sign_in, do: {:allow, hd(req.find.())["id"]}, else: :allow) end
    {:ok, dev} = Device.ensure(%{Lepton.Users.get("root") | uid: 4242}, %{"VAULT_FILE" => path}, confirm: confirm)
    on_exit(fn -> if Process.alive?(dev), do: Device.stop(dev) end)
    node = Enum.find_value(1..50, fn _ -> Process.sleep(100); Device.hidraw(dev) end)
    assert node, "no hidraw node"
    assert File.stat!(node).uid == 4242
    sys = "/sys/class/hidraw/#{Path.basename(node)}/device/report_descriptor"
    assert File.read!(sys) == Device.descriptor()

    client =
      Task.async(fn ->
        {:ok, f} = :file.open(String.to_charlist(node), [:raw, :binary, :read, :write])
        send_msg = fn cid, cmd, data -> for fr <- Device.frames(cid, cmd, data), do: :ok = :file.write(f, <<0>> <> fr) end

        # A message's reports (keepalives skipped), put back together.
        recv = fn recv, cid ->
          {:ok, <<^cid::32, 1::1, cmd::7, len::16, first::binary>>} = :file.read(f, 64)

          if cmd == 0x3B do
            recv.(recv, cid)
          else
            # (continuations only while the message isn't all here: a read past it would wait forever)
            rest = fn rest, acc ->
              if byte_size(acc) >= len do
                acc
              else
                {:ok, <<^cid::32, 0::1, _::7, d::binary>>} = :file.read(f, 64)
                rest.(rest, acc <> d)
              end
            end

            {cmd, binary_part(rest.(rest, first), 0, len)}
          end
        end

        cbor = fn cid, cmd, args ->
          send_msg.(cid, 0x10, <<cmd>> <> CBOR.encode(args))
          {0x10, <<0, body::binary>>} = recv.(recv, cid)
          elem(CBOR.decode(body), 1)
        end

        send_msg.(0xFFFFFFFF, 0x06, "12345678")
        {0x06, <<"12345678", cid::32, 2, _::binary>>} = recv.(recv, 0xFFFFFFFF)
        ping = :binary.copy("ping!", 40)
        send_msg.(cid, 0x01, ping)
        {0x01, ^ping} = recv.(recv, cid)
        info = cbor.(cid, 4, %{})
        att = cbor.(cid, 1, %{1 => cdh(), 2 => %{"id" => "example.com", "name" => "Example"}, 3 => %{"id" => {:bytes, "u1"}, "name" => "alice", "displayName" => "Alice"}, 4 => [%{"alg" => -7, "type" => "public-key"}], 7 => %{"rk" => true}})
        as = cbor.(cid, 2, %{1 => "example.com", 2 => cdh("sign in")})
        :file.close(f)
        {info, att, as}
      end)

    {info, att, as} = Task.await(client, 30_000)
    assert info[1] == ["FIDO_2_0"]
    a = parse_attestation(att)
    assert verify?(a.pub, a.auth <> elem(cdh(), 1), a.sig)
    assert verify?(a.pub, elem(as[2], 1) <> elem(cdh("sign in"), 1), elem(as[3], 1))
    assert as[4]["name"] == "alice"
    assert_received {:asked, :register}
    assert_received {:asked, :sign_in}

    # The log: each request, and its answer; no secrets.
    log = Enum.join(Lepton.Passkeys.Log.lines(path), "\n")
    assert log =~ "the virtual key is ready: " <> node
    assert log =~ "makeCredential rp=example.com user=alice algs=-7 exclude=0 rk=true"
    assert log =~ ~r/  makeCredential: ok \(\d+ bytes\) after \d+ ms/
    assert log =~ "getAssertion rp=example.com allow=0"
    refute log =~ "passkey_key"
    Device.stop(dev)
    assert Enum.any?(1..30, fn _ -> Process.sleep(100); not File.exists?(node) end), "the device stayed"
  end

  test "Firefox's blink request (make.me.blink): answered at once, nothing asked or kept; one kept by 1.90.0 goes" do
    path = vault()
    # (what 1.90.0 did when allowed: a passkey for the dummy site)
    {:ok, _} = Vault.update("root", path, fn items -> {:ok, [Vault.new_item(%{"kind" => "passkey", "title" => "make.me.blink", "site" => "make.me.blink", "passkey_key" => "x"}) | items], nil} end)
    {:ok, _} = make(ctx(path, :allow))
    assert_received {:asked, %{kind: :register}}

    blink = %{1 => cdh("blink"), 2 => %{"id" => "make.me.blink"}, 3 => %{"id" => {:bytes, <<1>>}, "name" => "make.me.blink"}, 4 => [%{"alg" => -7, "type" => "public-key"}]}
    {:ok, att} = call(1, blink, ctx(path, :deny))
    refute_received {:asked, _}
    a = parse_attestation(att)
    assert a.rp_hash == :crypto.hash(:sha256, "make.me.blink") and a.flags == 0x41
    assert verify?(a.pub, a.auth <> elem(cdh("blink"), 1), a.sig)
    {:ok, items} = Vault.items("root", path)
    assert Enum.map(items, & &1["site"]) == ["example.com"]

    # Locked: still no question, and the vault left alone.
    Vault.lock("root", path)
    assert {:ok, _} = call(1, blink, ctx(path, :deny))
    refute_received {:asked, _}
  end

  test "the log: requests and answers in words, no secrets; kept short; cleared" do
    alias Lepton.Passkeys.Log
    params = CBOR.encode(%{1 => cdh(), 2 => %{"id" => "x.com", "name" => "X"}, 3 => %{"id" => {:bytes, "u"}, "name" => "bob"}, 4 => [%{"alg" => -8, "type" => "public-key"}, %{"alg" => -7, "type" => "public-key"}], 5 => [%{"id" => {:bytes, "c"}}], 6 => %{"credProtect" => 2, "hmac-secret" => true}, 7 => %{"rk" => true}, 8 => {:bytes, "t"}, 9 => 1})
    line = Log.request(1, params)
    assert line == "makeCredential rp=x.com user=bob algs=-8,-7 exclude=1 ext=credProtect,hmac-secret rk=true pinUvAuthParam (protocol 1)"
    assert Log.request(2, CBOR.encode(%{1 => "x.com", 2 => cdh(), 3 => [%{}, %{}], 5 => %{"up" => false}})) == "getAssertion rp=x.com allow=2 up=false"
    assert Log.request(4, "") == "getInfo"
    assert Log.request(0x0B, "") == "selection"
    assert Log.request(1, "\xff\xff") =~ "not CBOR"
    assert Log.answer(<<0, 1, 2, 3>>) == "ok (3 bytes)"
    assert Log.answer(<<0x2E>>) == "no credentials (0x2E)"
    assert Log.answer(<<0x99>>) == "status 0x99 (0x99)"

    path = Path.join(tmp_dir("passkeys-log"), ".vault/vault")
    assert Log.lines(path) == []
    :ok = Log.add(path, "first")
    assert [l] = Log.lines(path)
    assert l =~ ~r/^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d first$/
    assert Bitwise.band(File.stat!(Log.path(path)).mode, 0o777) == 0o600
    big = String.duplicate("y", 1000)
    for _ <- 1..300, do: Log.add(path, big)
    assert File.stat!(Log.path(path)).size <= 256 * 1024
    assert Enum.all?(Log.lines(path), &String.ends_with?(&1, big))
    assert length(Log.lines(path, 5)) == 5

    # `vault passkeys`
    env = %{"VAULT_FILE" => path}
    {out, 0} = sh("vault passkeys", env: env)
    assert out =~ "Virtual security key:" and out =~ "the last 40"
    {_, 0} = sh("vault passkeys clear", env: env)
    {out, 0} = sh("vault passkeys", env: env)
    assert out =~ "Nothing logged yet"
  end
end
