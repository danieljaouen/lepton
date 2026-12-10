defmodule Lepton.HomeTest do
  use ExUnit.Case
  import Lepton.TestHelpers
  import Bitwise

  alias Lepton.{Home, SSH, SSHD, Users}

  setup do
    state = tmp_dir("homestate")
    homes = tmp_dir("homehomes")
    System.put_env("LEPTON_STATE_DIR", state)
    System.put_env("LEPTON_HOME_ROOT", homes)
    on_exit(fn -> System.delete_env("LEPTON_STATE_DIR"); System.delete_env("LEPTON_HOME_ROOT") end)
    {:ok, alice} = Users.create("alice", "wonderland", gecos: "Alice", home_root: homes, skel: tmp_dir("skel"))
    %{state: state, homes: homes, alice: alice, home: Path.join(homes, "alice")}
  end

  defp run(cmd, opts) do
    {:ok, err} = StringIO.open("")
    {out, status} = sh(cmd, Keyword.put(opts, :stderr, err))
    {out, StringIO.flush(err), status}
  end

  # A key file for alice as `home encrypt` writes it (no image: the host
  # can't open one), so her home is encrypted and locked.
  defp lock_alice(master \\ :crypto.strong_rand_bytes(64)) do
    recovery = Home.new_recovery_key()
    :ok = Home.write_key("alice", master, "wonderland", recovery, 256 <<< 20)
    {master, recovery}
  end

  test "the key is wrapped by the password and by the recovery key; only they open it" do
    master = :crypto.strong_rand_bytes(64)
    line = Home.wrap(master, "secret", 1000)
    assert {:ok, ^master} = Home.unwrap(line, "secret")
    assert :error = Home.unwrap(line, "Secret")
    assert :error = Home.unwrap("garbage", "secret")
    refute line =~ Base.encode64(master)

    key = Home.new_recovery_key()
    assert key =~ ~r/^[A-Z2-9]{4}(-[A-Z2-9]{4}){7}$/
    assert Home.normalize_recovery(key |> String.downcase() |> String.replace("-", " ")) == key

    # No characters that look like others (B and 8, O and 0, I, L and 1),
    # and every one of the rest turns up.
    seen = for _ <- 1..200, c <- String.graphemes(String.replace(Home.new_recovery_key(), "-", "")), into: MapSet.new(), do: c
    assert MapSet.equal?(seen, MapSet.new(String.graphemes(Home.recovery_alphabet())))
    for c <- ~w(B 8 O 0 I L 1), do: refute(MapSet.member?(seen, c), c)

    # A key of 1.112 or 1.113 (base32, with B and O in it) still opens its home.
    master = :crypto.strong_rand_bytes(64)
    old = "BOAB-OB23-QWER-TYUI-OPAS-DFGH-JKLZ-XCVB"
    line = Home.wrap(master, Home.normalize_recovery(old), 1000)
    assert {:ok, ^master} = Home.unwrap(line, Home.normalize_recovery(String.downcase(old)))
  end

  test "a key file opens with the password or the recovery key, and a new password wraps it again" do
    {master, recovery} = lock_alice()
    assert Home.encrypted?("alice") and Home.locked?("alice")
    refute Home.encrypted?("bob")
    assert {:ok, ^master, :password} = Home.open_key("alice", "wonderland")
    assert {:ok, ^master, :recovery} = Home.open_key("alice", String.downcase(recovery))
    assert :error = Home.open_key("alice", "nope")
    assert Bitwise.band(File.stat!(Home.key_path("alice")).mode, 0o777) == 0o600
    refute File.read!(Home.key_path("alice")) =~ Base.encode16(master, case: :lower)

    # passwd: the old password unwraps it, the new one wraps it.
    assert :ok = Home.rewrap("alice", "wonderland", "looking-glass")
    assert {:ok, ^master, :password} = Home.open_key("alice", "looking-glass")
    assert {:ok, ^master, :recovery} = Home.open_key("alice", recovery)
    assert :error = Home.open_key("alice", "wonderland")

    # Root resetting the password of a locked home: it can't be rewrapped.
    assert {:error, msg} = Home.rewrap("alice", nil, "new-one")
    assert msg =~ "locked"
    assert :not_encrypted = Home.rewrap("bob", "a", "b")

    # A new recovery key: the password (or the old key) makes it; the old one no longer opens.
    assert {:error, _} = Home.new_recovery("alice", "nope")
    assert {:ok, fresh} = Home.new_recovery("alice", "looking-glass")
    assert fresh != recovery and not String.contains?(fresh, ~w(B 8 O 0 I L 1))
    assert {:ok, ^master, :recovery} = Home.open_key("alice", fresh)
    assert :error = Home.open_key("alice", recovery)
    assert {:ok, again} = Home.new_recovery("alice", fresh)
    assert {:ok, ^master, :recovery} = Home.open_key("alice", again)
    assert {:ok, ^master, :password} = Home.open_key("alice", "looking-glass")
    assert Bitwise.band(File.stat!(Home.key_path("alice")).mode, 0o777) == 0o600
    assert {:error, _} = Home.new_recovery("bob", "x")
  end

  test "a locked home can't be written to (it would be hidden once it opens)", %{alice: alice} do
    ctx = %Lepton.Ctx{user: "alice"}
    assert :ok = Users.check_write(ctx, Path.join(alice.home, "notes.txt"))
    lock_alice()
    assert {:error, :eacces} = Users.check_write(ctx, Path.join(alice.home, "notes.txt"))
    assert {:error, :eacces} = Users.check_write(ctx, alice.home)
    assert :ok = Users.check_write(ctx, "/tmp/x")
  end

  test "the kernel's structures: dm_ioctl, a crypt target, loop_config" do
    s = Home.dm_ioctl_struct("lepton-home-alice")
    assert byte_size(s) == 312
    assert <<4::native-32, 0::native-32, 0::native-32, 312::native-32, 312::native-32, _::binary-28, name::binary-128, _::binary>> = s
    assert String.trim_trailing(name, <<0>>) == "lepton-home-alice"

    master = :binary.copy(<<0xAB>>, 64)
    params = Home.crypt_params(master, "/dev/loop3")
    assert params == "aes-xts-plain64 #{String.duplicate("ab", 64)} 0 /dev/loop3 0"
    t = Home.dm_target("crypt", 2048, params)
    assert rem(byte_size(t), 8) == 0
    assert <<0::native-64, 2048::native-64, 0::native-32, next::native-32, "crypt", 0::size(11 * 8), _::binary>> = t
    assert next == byte_size(t)
    with_target = Home.dm_ioctl_struct("x", t, 1)
    assert <<_::binary-12, size::native-32, 312::native-32, 1::native-32, _::binary>> = with_target
    assert size == 312 + byte_size(t)

    c = Home.loop_config(7, "/var/lib/lepton/homes/alice.img")
    assert byte_size(c) == 304
    assert <<7::native-32, 0::native-32, _::binary-52, 4::native-32, path::binary-64, _::binary>> = c
    assert String.trim_trailing(path, <<0>>) == "/var/lib/lepton/homes/alice.img"
  end

  test "sizes: as typed, and never smaller than the home" do
    assert Home.parse_size("8G") == {:ok, 8 <<< 30}
    assert Home.parse_size("500M") == {:ok, 500 <<< 20}
    assert Home.parse_size("1024") == {:ok, 1024 <<< 20}
    assert Home.parse_size("lots") == :error
    assert Home.choose_size(1 <<< 30, 10 <<< 20) == {:ok, 1 <<< 30}
    assert {:error, msg} = Home.choose_size(70 <<< 20, 10 <<< 20)
    assert msg =~ "too small"
  end

  test "home: status, and only root may change another user's" do
    assert {"alice: not encrypted" <> _, "", 0} = run("home status alice", user: "root")
    assert {_, err, 1} = run("home lock root", user: "alice")
    assert err =~ "permission denied"
    lock_alice()
    assert {"alice: encrypted, locked (256 MiB image" <> _, "", 0} = run("home alice", user: "root")
    assert {_, err, 2} = run("home frobnicate alice too", user: "root")
    assert err =~ "usage"

    # A new recovery key, even while locked: after the password.
    assert {_, err, 1} = run("echo nope | home recovery --password-stdin", user: "alice")
    assert err =~ "wrong password"
    assert {out, "", 0} = run("echo wonderland | home recovery --password-stdin", user: "alice")
    [fresh] = Regex.run(~r/[A-Z2-9]{4}(?:-[A-Z2-9]{4}){7}/, out)
    assert out =~ "no longer opens"
    assert {:ok, _, :recovery} = Home.open_key("alice", fresh)
    assert {_, err, 1} = run("home recovery --password-stdin bob", user: "alice")
    assert err =~ "permission denied"

    unless Lepton.Sys.native?() do
      File.rm!(Home.key_path("alice"))
      assert {_, err, 1} = run("echo wonderland | home encrypt --password-stdin alice", user: "root")
      assert err =~ "own kernel"
    end
  end

  # SSH: keys only, so a locked home waits for the password; the keys are
  # read from the copy kept beside it.
  describe "SSH and a locked home" do
    setup %{state: state, home: home} do
      client = tmp_dir("homeclient")
      key = SSH.generate()
      File.mkdir_p!(Path.join(client, ".ssh"))
      File.write!(Path.join(client, ".ssh/id_ed25519"), SSH.encode_private(key, "me@mac"))
      File.chmod!(Path.join(client, ".ssh/id_ed25519"), 0o600)
      line = SSH.public_line(SSH.public(key), "me@mac") <> "\n"

      {:ok, daemon} = SSHD.start(0, host_key: Path.join(state, "ssh/ssh_host_ed25519_key"), home: fn a -> Path.join(Path.dirname(home), a.name) end, log: self())
      {:ok, info} = :ssh.daemon_info(daemon)
      on_exit(fn -> SSHD.stop(daemon) end)
      %{port: info[:port], client: client, key_line: line}
    end

    defp connect(%{port: port, client: client}), do: SSH.connect("alice@127.0.0.1", home: client, port: port, strict: "no")

    test "the key comes from the copy; a command without a terminal is refused", ctx do
      lock_alice()
      # (in the locked home's folder only: not read)
      File.mkdir_p!(Path.join(ctx.home, ".ssh"))
      File.write!(Path.join(ctx.home, ".ssh/authorized_keys"), ctx.key_line)
      File.chmod!(Path.join(ctx.home, ".ssh/authorized_keys"), 0o600)
      assert {:error, _} = connect(ctx)

      File.write!(Home.keys_copy_path("alice"), ctx.key_line)
      assert {:ok, conn, _} = connect(ctx)
      {:ok, ch} = SSH.exec(conn, "echo hi")
      assert {"", err, 1} = SSH.recv_all(conn, ch, 20_000)
      assert err =~ "encrypted and locked"
      SSH.close(conn)
    end

    test "a terminal session asks for the password before the shell", ctx do
      lock_alice()
      File.write!(Home.keys_copy_path("alice"), ctx.key_line)
      {:ok, conn, _} = connect(ctx)
      {:ok, ch} = :ssh_connection.session_channel(conn, 10_000)
      :success = :ssh_connection.ptty_alloc(conn, ch, [term: ~c"xterm", width: 80, height: 24], 10_000)
      :ok = :ssh_connection.shell(conn, ch)
      assert {:ok, out} = SSH.recv_until(conn, ch, &(&1 =~ "Password to unlock it: "), 20_000)
      assert out =~ "Your home is encrypted and locked."
      :ssh_connection.send(conn, ch, "not-it\r")
      assert {:ok, _} = SSH.recv_until(conn, ch, &(&1 =~ "Sorry, try again."), 20_000)
      SSH.close(conn)
    end
  end

  # The whole life of an encrypted home, with the kernel's dm-crypt: a
  # loop device, a crypt mapping, ext2 inside.
  @tag :native
  test "encrypt, lock, unlock (password, recovery key), passwd, SSH, decrypt", %{alice: alice, home: home} = ctx do
    on_exit(fn -> System.put_env("LEPTON_HOME_ROOT", ctx.homes); System.put_env("LEPTON_STATE_DIR", ctx.state); Home.lock("alice"); Home.remove("alice") end)
    File.write!(Path.join(home, "diary.txt"), "dear diary\n")
    File.mkdir_p!(Path.join(home, ".ssh"))

    assert {:error, msg} = Home.encrypt(alice, "wrong", size: 80 <<< 20)
    assert msg =~ "password"
    assert {:ok, recovery} = Home.encrypt(alice, "wonderland", size: 80 <<< 20)
    assert Home.unlocked?("alice")
    assert {:error, _} = Home.encrypt(alice, "wonderland", size: 80 <<< 20)
    mounts = File.read!("/proc/mounts")
    assert mounts =~ ~r{^/dev/(dm-\d+|mapper/\S+) #{Regex.escape(home)} ext[24] }m
    assert File.read!(Path.join(home, "diary.txt")) == "dear diary\n"
    assert File.stat!(home).uid == alice.uid
    # (sparse: the image takes only what was written)
    assert File.stat!(Home.image_path("alice")).size == 80 <<< 20
    # (and nothing of the diary in it, as it is on the disk)
    refute :binary.match(File.read!(Home.image_path("alice")), "dear diary") != :nomatch
    assert {:ok, :already} = Home.unlock("alice", "anything")

    assert :ok = Home.lock("alice")
    assert Home.locked?("alice")
    assert File.ls!(home) == []
    refute File.read!("/proc/mounts") =~ " #{home} "
    assert {:error, "wrong password"} = Home.unlock("alice", "nope")
    assert :ok = Home.unlock_on_login("alice", "wonderland")
    assert File.read!(Path.join(home, "diary.txt")) == "dear diary\n"

    # passwd while unlocked; then the new password opens it, the old doesn't.
    Users.set_password("alice", "looking-glass")
    assert :ok = Home.rewrap("alice", nil, "looking-glass")
    assert :ok = Home.lock("alice")
    assert {:error, _} = Home.unlock("alice", "wonderland")
    assert {:ok, :recovery} = Home.unlock("alice", String.downcase(recovery))
    assert :ok = Home.lock("alice")

    # SSH: the key from the copy; the password typed opens the home.
    client = tmp_dir("homesshclient")
    key = SSH.generate()
    File.mkdir_p!(Path.join(client, ".ssh"))
    File.write!(Path.join(client, ".ssh/id_ed25519"), SSH.encode_private(key, "me"))
    File.chmod!(Path.join(client, ".ssh/id_ed25519"), 0o600)
    File.write!(Home.keys_copy_path("alice"), SSH.public_line(SSH.public(key), "me") <> "\n")
    {:ok, daemon} = SSHD.start(0, host_key: Path.join(ctx.state, "ssh/host_key"), home: fn a -> Path.join(ctx.homes, a.name) end)
    {:ok, info} = :ssh.daemon_info(daemon)

    try do
      {:ok, conn, _} = SSH.connect("alice@127.0.0.1", home: client, port: info[:port], strict: "no")
      {:ok, ch} = :ssh_connection.session_channel(conn, 10_000)
      :success = :ssh_connection.ptty_alloc(conn, ch, [term: ~c"xterm", width: 80, height: 24], 10_000)
      :ok = :ssh_connection.shell(conn, ch)
      assert {:ok, _} = SSH.recv_until(conn, ch, &(&1 =~ "Password to unlock it: "), 20_000)
      :ssh_connection.send(conn, ch, "looking-glass\r")
      assert {:ok, _} = SSH.recv_until(conn, ch, &(&1 =~ "❯" or &1 =~ ">"), 20_000)
      :ssh_connection.send(conn, ch, "cat diary.txt; exit\r")
      assert {:closed, out, _, _} = SSH.recv_until(conn, ch, fn _ -> false end, 20_000)
      assert out =~ "dear diary"
      SSH.close(conn)
    after
      SSHD.stop(daemon)
    end

    assert Home.unlocked?("alice")
    assert :ok = Home.decrypt("alice")
    refute Home.encrypted?("alice")
    refute File.exists?(Home.image_path("alice"))
    assert File.read!(Path.join(home, "diary.txt")) == "dear diary\n"
    refute File.read!("/proc/mounts") =~ " #{home} "
  end
end
