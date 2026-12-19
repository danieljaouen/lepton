defmodule Lepton.SecurityKeysTest.SoftKey do
  @moduledoc false
  # A FIDO2 authenticator in software, spoken to as `Lepton.FIDO`'s
  # function device: getInfo, clientPin (key agreement, PIN token, retries),
  # makeCredential and getAssertion with hmac-secret, over PIN/UV auth
  # protocol 1 or 2. `wait: true` makes it wait for a touch (a `:touch`
  # message to the asking process) or a cancel (`:fido_cancel`).

  import Bitwise
  alias Lepton.{CBOR, FIDO}

  def start(opts \\ []) do
    {:ok, pid} = Agent.start_link(fn -> %{creds: %{}, counter: opts[:counter] || 10, pin: opts[:pin], protocols: opts[:protocols] || [2, 1], hmac: Keyword.get(opts, :hmac, true), wait: opts[:wait] || false, ka: nil, token: nil} end)
    pid
  end

  def device(key), do: fn cmd, payload -> handle(key, cmd, payload) end

  def set(key, k, v), do: Agent.update(key, &Map.put(&1, k, v))

  defp ok(map), do: {:ok, <<0>> <> CBOR.encode(map)}
  defp status(code), do: {:ok, <<code>>}

  defp handle(key, cmd, payload) do
    params = if payload == "", do: %{}, else: elem(CBOR.decode(payload), 1)
    st = Agent.get(key, & &1)

    case cmd do
      0x04 ->
        ok(%{1 => ["U2F_V2", "FIDO_2_0", "FIDO_2_1"], 2 => if(st.hmac, do: ["credProtect", "hmac-secret"], else: ["credProtect"]), 3 => {:bytes, <<0::128>>}, 4 => %{"clientPin" => st.pin != nil, "rk" => true}, 6 => st.protocols})

      0x06 ->
        client_pin(key, st, params)

      0x01 ->
        make_credential(key, st, params)

      0x02 ->
        get_assertion(key, st, params)
    end
  end

  defp client_pin(key, st, %{2 => 1}), do: (_ = key; _ = st; ok(%{3 => 8}))

  defp client_pin(key, _st, %{2 => 2}) do
    {pub, priv} = :crypto.generate_key(:ecdh, :secp256r1)
    set(key, :ka, priv)
    ok(%{1 => FIDO.cose_key(pub, -25)})
  end

  defp client_pin(key, st, %{1 => protocol, 2 => 5, 3 => platform, 6 => {:bytes, enc}}) do
    shared = shared(st, protocol, platform)
    {:ok, hash} = FIDO.decrypt(shared, enc)

    if hash == binary_part(:crypto.hash(:sha256, st.pin || ""), 0, 16) do
      token = :crypto.strong_rand_bytes(32)
      set(key, :token, {protocol, token})
      ok(%{2 => {:bytes, FIDO.encrypt(shared, token)}})
    else
      status(0x31)
    end
  end

  defp shared(st, protocol, %{-2 => {:bytes, x}, -3 => {:bytes, y}}), do: FIDO.shared(protocol, :crypto.compute_key(:ecdh, <<4>> <> x <> y, st.ka, :secp256r1))

  defp make_credential(key, st, %{1 => {:bytes, cdh}, 2 => %{"id" => rp}} = p) do
    cond do
      st.pin && p[8] == nil ->
        status(0x36)

      st.pin && p[8] != {:bytes, FIDO.authenticate(st.token, cdh)} ->
        status(0x33)

      true ->
        {pub, priv} = :crypto.generate_key(:ecdh, :secp256r1)
        id = :crypto.strong_rand_bytes(48)
        Agent.update(key, &put_in(&1, [:creds, id], %{rp: rp, priv: priv, random: :crypto.strong_rand_bytes(32)}))
        ext = if st.hmac, do: CBOR.encode(%{"hmac-secret" => true}), else: ""
        flags = 0x41 ||| if(st.hmac, do: 0x80, else: 0)
        ad = :crypto.hash(:sha256, rp) <> <<flags, st.counter::32>> <> <<0::128>> <> <<byte_size(id)::16>> <> id <> CBOR.encode(FIDO.cose_key(pub, -7)) <> ext
        ok(%{1 => "none", 2 => {:bytes, ad}, 3 => %{}})
    end
  end

  defp get_assertion(key, st, %{1 => rp, 2 => {:bytes, cdh}, 3 => allow} = p) do
    found = Enum.find_value(allow, fn %{"id" => {:bytes, id}} -> (c = st.creds[id]) && c.rp == rp && {id, c} end)
    up? = get_in(p, [5, "up"]) != false

    cond do
      found == nil ->
        status(0x2E)

      up? and st.wait and wait_touch() == :cancelled ->
        status(0x2D)

      true ->
        {id, c} = found
        counter = st.counter + 1
        set(key, :counter, counter)

        ext =
          case p[4] do
            %{"hmac-secret" => %{1 => platform, 2 => {:bytes, salt_enc}, 3 => {:bytes, salt_auth}} = h} ->
              shared = shared(st, h[4] || 1, platform)
              true = FIDO.authenticate(shared, salt_enc) == salt_auth
              {:ok, salt} = FIDO.decrypt(shared, salt_enc)
              CBOR.encode(%{"hmac-secret" => {:bytes, FIDO.encrypt(shared, :crypto.mac(:hmac, :sha256, c.random, salt))}})

            nil ->
              ""
          end

        flags = if(up?, do: 1, else: 0) ||| if(ext != "", do: 0x80, else: 0)
        ad = :crypto.hash(:sha256, rp) <> <<flags, counter::32>> <> ext
        ok(%{1 => %{"id" => {:bytes, id}, "type" => "public-key"}, 2 => {:bytes, ad}, 3 => {:bytes, :crypto.sign(:ecdsa, :sha256, ad <> cdh, [c.priv, :secp256r1])}})
    end
  end

  defp wait_touch do
    receive do
      :touch -> :touched
      :fido_cancel -> :cancelled
    after
      5000 -> :cancelled
    end
  end
end

defmodule Lepton.SecurityKeysTest do
  use ExUnit.Case, async: false
  import Bitwise
  import Lepton.TestHelpers
  alias Lepton.{FIDO, Home, SecurityKeys, Users, Vault}
  alias Lepton.FIDO.HID
  alias Lepton.SecurityKeysTest.SoftKey

  setup do
    state = tmp_dir("seckeystate")
    System.put_env("LEPTON_STATE_DIR", state)
    Application.put_env(:lepton, :vault_kdf, {:pbkdf2, 1000})

    on_exit(fn ->
      System.delete_env("LEPTON_STATE_DIR")
      Application.delete_env(:lepton, :security_key_devices)
      Application.delete_env(:lepton, :vault_kdf)
    end)

    {:ok, state: state}
  end

  # The software keys `keys` as the keys plugged in.
  defp plug(keys) do
    devices = for {_, i} <- Enum.with_index(keys), do: %{path: "/dev/hidraw#{90 + i}", name: "Yubico YubiKey OTP+FIDO+CCID"}
    by_path = Map.new(Enum.zip(Enum.map(devices, & &1.path), keys))
    Application.put_env(:lepton, :security_key_devices, {devices, fn path -> {:ok, SoftKey.device(by_path[path])} end})
    devices
  end

  test "CTAP2: a credential with hmac-secret, signed assertions, one secret per salt, over both PIN protocols" do
    for protocol <- [1, 2] do
      key = SoftKey.start(protocols: [protocol])
      dev = SoftKey.device(key)
      {:ok, info} = FIDO.info(dev)
      assert FIDO.protocol(info) == protocol
      refute FIDO.pin_needed?(info)

      {:ok, cred} = FIDO.make_credential(dev, "lepton:test", "alice")
      assert <<4, _::binary-64>> = cred.public_key

      salt = :crypto.strong_rand_bytes(32)
      {:ok, a1} = FIDO.get_assertion(dev, "lepton:test", [cred.id], salt: salt, protocol: protocol)
      {:ok, a2} = FIDO.get_assertion(dev, "lepton:test", [cred.id], salt: salt, protocol: protocol)
      {:ok, a3} = FIDO.get_assertion(dev, "lepton:test", [cred.id], salt: :crypto.strong_rand_bytes(32), protocol: protocol)
      assert byte_size(a1.secret) == 32 and a1.secret == a2.secret and a1.secret != a3.secret
      assert a2.counter > a1.counter
      assert FIDO.verify(a1, cred.public_key, "lepton:test")
      refute FIDO.verify(a1, cred.public_key, "lepton:other")
      refute FIDO.verify(%{a1 | client_data_hash: :crypto.strong_rand_bytes(32)}, cred.public_key, "lepton:test")

      # Without a touch: only whether the key holds it.
      assert {:ok, %{credential: id, secret: nil}} = FIDO.get_assertion(dev, "lepton:test", [:crypto.strong_rand_bytes(48), cred.id], up: false)
      assert id == cred.id
      assert {:error, :no_credentials} = FIDO.get_assertion(dev, "lepton:test", [:crypto.strong_rand_bytes(48)], up: false)
    end
  end

  test "CTAP2: a key with a PIN wants it for a new credential" do
    key = SoftKey.start(pin: "123456")
    dev = SoftKey.device(key)
    {:ok, info} = FIDO.info(dev)
    assert FIDO.pin_needed?(info)
    assert {:error, :pin_required} = FIDO.make_credential(dev, "lepton:test", "alice")
    assert {:error, :pin_invalid} = FIDO.pin_token(dev, "000000", 2)
    {:ok, token} = FIDO.pin_token(dev, "123456", 2)
    assert {:ok, _} = FIDO.make_credential(dev, "lepton:test", "alice", pin_token: token)
    assert {:ok, 8} = FIDO.pin_retries(dev, 2)
  end

  test "CTAPHID: messages framed in 64-byte reports, and found among other channels'" do
    data = :crypto.strong_rand_bytes(300)
    [first | rest] = frames = HID.frames(0x01020304, 0x90, data)
    assert Enum.all?(frames, &(byte_size(&1) == 64))
    assert length(rest) == 5
    assert <<0x01020304::32, 0x90, 300::16, _::binary>> = first
    other = HID.frames(0x0A0B0C0D, 0x90, "noise")
    buf = IO.iodata_to_binary([other, first, other, rest])
    assert {:ok, 0x90, ^data, ""} = HID.take_message(buf, 0x01020304)
    assert HID.take_message(IO.iodata_to_binary([first | Enum.take(rest, 2)]), 0x01020304) == :more
    assert {:ok, 0x86, "12345678", ""} = HID.take_message(IO.iodata_to_binary(HID.frames(0xFFFFFFFF, 0x86, "12345678")), 0xFFFFFFFF)
  end

  test "the keys plugged in: FIDO's usage page, not a keyboard, not Lepton's own virtual key" do
    sys = tmp_dir("seckeysys")
    hid = fn name, desc, phys ->
      File.mkdir_p!(Path.join([sys, name, "device"]))
      File.write!(Path.join([sys, name, "device/report_descriptor"]), desc)
      File.write!(Path.join([sys, name, "device/uevent"]), "DRIVER=hid-generic\nHID_NAME=#{name}-device\nHID_PHYS=#{phys}\n")
    end

    hid.("hidraw0", <<0x05, 0x01, 0x09, 0x06, 0xA1, 0x01>>, "usb-1/input0")
    hid.("hidraw1", Lepton.Passkeys.Device.descriptor(), "usb-1/input1")
    hid.("hidraw2", Lepton.Passkeys.Device.descriptor(), "lepton")
    assert HID.devices(sys) == [%{path: "/dev/hidraw1", name: "hidraw1-device"}]
    assert HID.devices(Path.join(sys, "none")) == []
    assert {:error, :no_device} = HID.open("/dev/../etc/passwd")
  end

  test "a key registered for a login: listed, checked by its signature and counter, removed" do
    [dev] = plug([key = SoftKey.start()])
    {:ok, reg} = SecurityKeys.register(dev.path, SecurityKeys.rp(), "alice")
    assert byte_size(reg.salt) == 32 and byte_size(reg.secret) == 32
    {:ok, _} = SecurityKeys.save("alice", "Yubico YubiKey", reg)
    assert [%{name: "Yubico YubiKey", user: "alice"}] = SecurityKeys.list("alice")
    assert SecurityKeys.list("bob") == []

    # (registered already: said at once)
    assert {:error, :excluded} = SecurityKeys.register(dev.path, SecurityKeys.rp(), "alice", exclude: [reg.id])

    {:ok, entry, a} = SecurityKeys.touch(SecurityKeys.rp(), SecurityKeys.list("alice"))
    assert a.secret == reg.secret
    assert :ok = SecurityKeys.check(entry, a)
    assert SecurityKeys.verified?("alice", {:key, entry, a.secret})
    refute SecurityKeys.verified?("bob", {:key, entry, a.secret})

    # A copy of the key: its counter falls behind.
    [entry] = SecurityKeys.list("alice")
    SoftKey.set(key, :counter, 1)
    {:ok, entry2, a2} = SecurityKeys.touch(SecurityKeys.rp(), [entry])
    assert {:error, :counter} = SecurityKeys.check(entry2, a2)

    # Someone else's key: none of the credentials.
    plug([SoftKey.start()])
    assert {:error, :none} = SecurityKeys.touch(SecurityKeys.rp(), SecurityKeys.list("alice"))
    plug([])
    assert {:error, :none} = SecurityKeys.touch(SecurityKeys.rp(), SecurityKeys.list("alice"))

    assert {:error, :not_found} = SecurityKeys.remove("alice", "nope")
    assert :ok = SecurityKeys.remove("alice", "Yubico YubiKey")
    assert SecurityKeys.list("alice") == []
    assert {:ok, %{mode: mode}} = File.stat(Path.join(System.get_env("LEPTON_STATE_DIR"), "security-keys"))
    assert (mode &&& 0o777) == 0o600
  end

  test "a touch waited for: the right key of several, and a cancel stops the wait" do
    a = SoftKey.start(wait: true)
    b = SoftKey.start()
    [dev_a, _] = plug([a, b])
    SoftKey.set(a, :wait, false)
    {:ok, reg} = SecurityKeys.register(dev_a.path, SecurityKeys.rp(), "alice")
    SoftKey.set(a, :wait, true)
    {:ok, _} = SecurityKeys.save("alice", "A", reg)

    me = self()
    pid = SecurityKeys.start(SecurityKeys.rp(), SecurityKeys.list("alice"), found: fn -> send(me, :found) end)
    assert_receive :found, 2000
    # (the worker waiting on key A is the process its requests come from)
    touch_waiting()
    assert_receive {:security_key, ^pid, {:ok, %{name: "A"}, _}}, 3000

    pid = SecurityKeys.start(SecurityKeys.rp(), SecurityKeys.list("alice"), found: fn -> send(me, :found) end)
    assert_receive :found, 2000
    :ok = SecurityKeys.cancel(pid)
    refute Process.alive?(pid)
    refute_received {:security_key, ^pid, _}
  end

  test "the Monero window: a touch approves the payment on its review, once it is there; a cancel ends the wait" do
    alias Lepton.{Monero, Photon}
    key = SoftKey.start()
    [dev] = plug([key])
    {:ok, reg} = SecurityKeys.register(dev.path, SecurityKeys.rp(), "alice")
    {:ok, _} = SecurityKeys.save("alice", "Yubico YubiKey", reg)
    SoftKey.set(key, :wait, true)

    Application.put_env(:lepton, :monero_prefix, "/nowhere")
    on_exit(fn -> Application.delete_env(:lepton, :monero_prefix) end)
    dir = tmp_dir("monerotouch")
    {:ok, ph} = Photon.start(output: Photon.Output.file(Path.join(dir, "fb"), 800, 600), socket: Path.join(dir, "wayland-0"), wm: "classic")
    {:ok, win} = Monero.Window.start(env: %{"XDG_RUNTIME_DIR" => dir, "WAYLAND_DISPLAY" => "wayland-0", "HOME" => dir}, user: "alice")
    assert Monero.Window.ui(win).keys == 1
    assert :sys.get_state(win).touch == nil

    # The review of a payment, as the wallet (here: the test) answers.
    review = %{address: "4abc", amount: 1, fee: 1, parts: ["hex"]}
    me = self()
    :sys.replace_state(win, fn st -> %{st | worker: me, ui: %{st.ui | screen: :main}} end)
    send(win, {:done, :prepare, {:ok, review}})
    {waiting, _} = :sys.get_state(win).touch
    assert eventually(fn -> Enum.any?(Photon.info(ph).windows, & &1.focused) end)
    Photon.input(ph, {:key, 1, true})
    Photon.input(ph, {:key, 1, false})
    assert eventually(fn -> :sys.get_state(win).touch == nil end)
    refute Process.alive?(waiting)
    refute_received {:ask, :relay, _}

    send(win, {:done, :prepare, {:ok, review}})
    assert eventually(fn -> Monero.Window.ui(win).touch end)
    touch_waiting()
    assert_receive {:ask, :relay, {:relay, %{address: "4abc", parts: ["hex"]}}}, 3000
    refute_receive {:ask, :relay, _}, 300
    GenServer.stop(win)
    GenServer.stop(ph)
  end

  defp eventually(f, n \\ 60) do
    cond do
      f.() -> true
      n == 0 -> false
      true -> (Process.sleep(50); eventually(f, n - 1))
    end
  end

  defp waiting_touch?(pid) do
    case Process.info(pid, :current_function) do
      {:current_function, {Lepton.SecurityKeysTest.SoftKey, :wait_touch, 0}} -> true
      _ -> false
    end
  end

  test "an encrypted home's key line for a security key opens it; removing the key removes the line" do
    dir = Path.join(System.get_env("LEPTON_STATE_DIR"), "homes")
    File.mkdir_p!(dir)
    master = :crypto.strong_rand_bytes(64)
    Home.write_key("alice", master, "wonderland", Home.new_recovery_key(), 1 <<< 26)
    cred = :crypto.strong_rand_bytes(48)
    secret = :crypto.strong_rand_bytes(32)

    refute Home.security_key?("alice", cred)
    assert :ok = Home.add_security_key("alice", cred, secret, "wonderland")
    assert Home.security_key?("alice", cred)
    assert {:ok, ^master, :security_key} = Home.open_key("alice", {:security_key, cred, secret})
    assert :error = Home.open_key("alice", {:security_key, cred, :crypto.strong_rand_bytes(32)})
    assert {:ok, ^master, :password} = Home.open_key("alice", "wonderland")
    assert {:error, _} = Home.add_security_key("alice", :crypto.strong_rand_bytes(48), secret, "wrong")

    # (a new password keeps the key's line)
    assert :ok = Home.rewrap("alice", "wonderland", "looking-glass")
    assert {:ok, ^master, :security_key} = Home.open_key("alice", {:security_key, cred, secret})

    :ok = Home.remove_security_key("alice", cred)
    refute Home.security_key?("alice", cred)
    assert {:ok, ^master, :password} = Home.open_key("alice", "looking-glass")
    assert :not_encrypted = Home.add_security_key("bob", cred, secret, "x")
  end

  test "the vault: a key slot unlocks it with a touch; another key doesn't" do
    path = Path.join(tmp_dir("seckeyvault"), "vault")
    [dev] = plug([SoftKey.start()])
    :ok = Vault.create("alice", path, "correct horse")
    {:ok, _} = Vault.update("alice", path, &{:ok, &1 ++ [Vault.new_item(%{"title" => "GitHub", "password" => "pw"})], nil})

    {:ok, reg} = SecurityKeys.register(dev.path, Vault.key_rp(), "alice")
    :ok = Vault.add_key("alice", path, "Yubico YubiKey", reg)
    assert [%{name: "Yubico YubiKey"}] = Vault.keys(path)
    assert {:ok, %{mode: mode}} = File.stat(Vault.keys_path(path))
    assert (mode &&& 0o777) == 0o600

    Vault.lock("alice", path)
    assert {:error, :locked} = Vault.add_key("alice", path, "again", reg)
    {:ok, entry, a} = SecurityKeys.touch(Vault.key_rp(), Vault.keys(path))
    assert :ok = Vault.unlock_with_key("alice", path, entry, a.secret)
    assert {:ok, [%{"title" => "GitHub"}]} = Vault.items("alice", path)

    Vault.lock("alice", path)
    assert {:error, :wrong_key} = Vault.unlock_with_key("alice", path, entry, :crypto.strong_rand_bytes(32))
    # (the master password still does)
    assert :ok = Vault.unlock("alice", path, "correct horse")
    # A login key isn't a vault key.
    assert {:error, :none} = SecurityKeys.touch(Vault.key_rp(), [%{credential: :crypto.strong_rand_bytes(48), salt: reg.salt}])

    assert :ok = Vault.remove_key("alice", path, "Yubico YubiKey")
    assert Vault.keys(path) == []
    refute File.exists?(Vault.keys_path(path))
  end

  test "security-key and vault key on the command line" do
    assert {out, 0} = sh("security-key", user: "alice")
    assert out =~ "alice has no security key"
    assert {_, 2} = sh("security-key frobnicate", user: "alice")
    assert {err, 1} = sh("security-key -u bob 2>&1", user: "alice")
    assert err =~ "permission denied"
    assert {err, 1} = sh("security-key add 2>&1", user: "alice")
    assert err =~ "terminal"
    assert {err, 1} = sh("security-key add 2>&1", user: "root")
    assert err =~ "root has no password"
    assert {out, 1} = sh("vault key 2>&1", user: "alice", env: %{"VAULT_FILE" => Path.join(tmp_dir("seckeyv"), "vault")})
    assert out =~ "no vault"
    assert Lepton.SecurityKeys.CLI.default_name("Yubico YubiKey OTP+FIDO+CCID") == "Yubico YubiKey"
    assert Lepton.SecurityKeys.CLI.unique("Key", [%{name: "Key"}, %{name: "Key 2"}]) == "Key 3"
    assert SecurityKeys.clean_name(" a:b\nc ") == "abc"
  end

  test "the terminal: a touch answers the password prompt, or the password does" do
    users_dir = System.get_env("LEPTON_STATE_DIR")
    {:ok, _} = Users.create("alice", "wonderland", home_root: tmp_dir("seckeyhomes"), skel: tmp_dir("seckeyskel"), state_dir: users_dir)
    [dev] = plug([key = SoftKey.start()])
    {:ok, reg} = SecurityKeys.register(dev.path, SecurityKeys.rp(), "alice")
    {:ok, _} = SecurityKeys.save("alice", "K", reg)
    SoftKey.set(key, :wait, true)

    {:ok, tty} = Lepton.TTY.start(backend: {Lepton.TTY.Capture, nil})
    ctx = %Lepton.Ctx{cwd: "/", env: %{}, tty: tty, stdin: tty, stdout: tty, stderr: tty, user: "alice"}

    # A touch.
    me = self()
    spawn(fn -> send(me, {:answer, SecurityKeys.ask(ctx, "alice", "Password: ", "Password (or touch your security key): ")}) end)
    Process.sleep(600)
    touch_waiting()
    assert_receive {:answer, {:key, %{name: "K"}, secret}}, 3000
    assert secret == reg.secret

    # The password, typed: the key stops waiting.
    spawn(fn -> send(me, {:answer, SecurityKeys.ask(ctx, "alice", "Password: ", "Password (or touch your security key): ")}) end)
    Process.sleep(600)
    for c <- String.graphemes("wonderland") ++ ["\r"], do: (Lepton.TTY.input(tty, c); Process.sleep(30))
    assert_receive {:answer, {:password, "wonderland"} = answer}, 3000
    assert SecurityKeys.verified?("alice", answer)
    Process.sleep(100)
    refute Enum.any?(Process.list(), &waiting_touch?/1)

    {_, agent} = :sys.get_state(tty).backend
    assert Lepton.TTY.Capture.output(agent) =~ "Password (or touch your security key): "
  end

  defp touch_waiting do
    case Enum.find(Process.list(), &waiting_touch?/1) do
      nil -> (Process.sleep(100); touch_waiting())
      pid -> send(pid, :touch)
    end
  end
end
