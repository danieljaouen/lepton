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
    assert params == "aes-xts-plain64 #{String.duplicate("ab", 64)} 0 /dev/loop3 0 1 allow_discards"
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

  test "room on the disk: what the image may still take against what is free; warned once, until there is room" do
    g = 1 <<< 30
    assert Home.short(%{size: 80 * g, on_disk: 10 * g, avail: 90 * g}) == nil
    assert Home.short(%{size: 80 * g, on_disk: 10 * g, avail: 70 * g}) == nil
    assert Home.short(%{size: 80 * g, on_disk: 10 * g, avail: 60 * g}) == 10 * g
    # (more on the disk than its size: blocks of the filesystem's own; never negative)
    assert Home.short(%{size: 1 * g, on_disk: 2 * g, avail: 0}) == nil
    assert Home.short(%{size: 80 * g, on_disk: nil, avail: 60 * g}) == nil
    text = Home.short_text("alice", %{size: 80 * g, on_disk: 10 * g, avail: 60 * g}, 10 * g)
    assert text =~ "can grow by 70.0 GiB more, but the disk has only 60.0 GiB free"
    assert text =~ "free 10.0 GiB outside the home"

    if File.exists?("/bin/busybox") do
      # An image far bigger than any disk: short, warned, and kept in the set (not warned again).
      recovery = Home.new_recovery_key()
      :ok = Home.write_key("alice", :crypto.strong_rand_bytes(64), "wonderland", recovery, 1 <<< 50)
      File.write!(Home.image_path("alice"), :binary.copy(<<1>>, 8192))
      s = Home.status("alice")
      assert s.on_disk >= 8192 and is_integer(s.avail)
      assert MapSet.to_list(Home.check_space(MapSet.new())) == ["alice"]
      assert MapSet.to_list(Home.check_space(MapSet.new(["alice"]))) == ["alice"]
      assert {out, err, 0} = run("home alice", user: "root")
      assert out =~ "  on the disk: "
      assert err =~ "warning: alice's encrypted home can grow by"
      # Room enough: no longer short.
      :ok = Home.write_key("alice", :crypto.strong_rand_bytes(64), "wonderland", recovery, 1 <<< 20)
      assert MapSet.to_list(Home.check_space(MapSet.new(["alice"]))) == []
    end
  end

  test "the shell keeps no history file in a locked home (it would be hidden once it opens)", %{home: home} do
    alias Lepton.TTY
    lock_alice()

    session = fn lines ->
      {:ok, tty} = TTY.start(backend: {Lepton.TTY.Capture, nil})
      env = %{"HOME" => home, "TERM" => "dumb", "NO_COLOR" => "1", "PATH" => "/bin"}
      ctx = %Lepton.Ctx{cwd: "/", env: env, stdin: tty, stdout: tty, stderr: tty, tty: tty, user: "alice"}
      shell = Task.async(fn -> Lepton.Shell.interactive(ctx) end)
      for l <- lines ++ ["exit"], do: (Process.sleep(250); TTY.input(tty, l <> "\r"))
      Task.await(shell, 10_000)
    end

    session.(["echo locked"])
    refute File.exists?(Path.join(home, ".lsh_history"))
    # Not encrypted (any more): kept as before.
    File.rm!(Home.key_path("alice"))
    session.(["echo open"])
    assert File.read!(Path.join(home, ".lsh_history")) =~ "echo open"
  end

  test "the programs using a home: a file open there, or their working directory" do
    proc = tmp_dir("homeproc")
    pretend = fn pid, comm, cwd, fds ->
      dir = Path.join(proc, pid)
      File.mkdir_p!(Path.join(dir, "fd"))
      File.write!(Path.join(dir, "comm"), comm <> "\n")
      File.ln_s!(cwd, Path.join(dir, "cwd"))
      for {fd, target} <- fds, do: File.ln_s!(target, Path.join([dir, "fd", fd]))
    end

    pretend.("10", "firefox", "/", [{"3", "/home/alice/.mozilla/places.sqlite"}, {"4", "/dev/null"}])
    pretend.("11", "firefox", "/", [{"3", "/home/alice/.cache/x"}])
    pretend.("12", "bash", "/home/alice/src", [])
    pretend.("13", "sh", "/home/alicesmith", [{"1", "/home/alicesmith/log"}])
    pretend.("14", "radio", "/", [{"5", "socket:[123]"}])
    File.mkdir_p!(Path.join(proc, "self"))
    assert Home.programs_using("/home/alice", proc) == ["bash", "firefox"]
    assert Home.programs_using("/home/bob", proc) == []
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
    # The state directory (where the image goes) on an ext2 file system,
    # as on an installed system's data partition, mounted as Lepton mounts
    # that: a deleted file's room must come back through both.
    outer = Path.join(tmp_dir("homeouter"), "data.img")
    {:ok, f} = :file.open(String.to_charlist(outer), [:read, :write, :raw, :binary])
    {:ok, _} = :file.position(f, 256 <<< 20)
    :ok = :file.truncate(f)
    Lepton.Install.Ext2.format(f, 0, 256 <<< 20, "data")
    :file.close(f)
    {:ok, dev, loop_fd} = Home.loop_attach(outer)
    data = tmp_dir("homedata")
    assert :ok = Lepton.Sys.mount_ext2(dev, data)
    # (loop_fd closes with the test's process: the loop device goes once unmounted)
    _ = loop_fd
    on_exit(fn -> Lepton.Sys.umount(data) end)
    state = Path.join(data, "lepton")
    File.cp_r!(ctx.state, state)
    System.put_env("LEPTON_STATE_DIR", state)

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

    # A file deleted gives its room back to the disk (discards through
    # dm-crypt and the loop device: holes in the image).
    junk = Path.join(home, "junk")
    File.write!(junk, :crypto.strong_rand_bytes(16 <<< 20))
    Lepton.Sys.sync()
    full = Home.status("alice").on_disk
    assert full >= 16 <<< 20
    File.rm!(junk)
    Lepton.Sys.sync()
    _ = Home.trim(home)
    Lepton.Sys.sync()
    assert Home.status("alice").on_disk < full - (12 <<< 20)

    assert :ok = Home.lock("alice")
    assert Home.locked?("alice")
    assert File.ls!(home) == []
    refute File.read!("/proc/mounts") =~ " #{home} "
    assert {:error, "wrong password"} = Home.unlock("alice", "nope")

    # A home whose file system the kernel marked as having errors is
    # repaired when it is unlocked, before it's mounted (1.134.0 and
    # before mounted it unchecked: the errors piled up).
    if Lepton.Persist.Check.available?() do
      {:ok, master, _} = Home.open_key("alice", "wonderland")
      {:ok, dev} = Home.open_image("alice", master)
      {:ok, f} = :file.open(String.to_charlist(dev), [:read, :write, :raw, :binary])
      {:ok, <<st::little-16>>} = :file.pread(f, 1024 + 58, 2)
      :ok = :file.pwrite(f, 1024 + 58, <<Bitwise.bor(st, 2)::little-16>>)
      :file.close(f)
      assert Lepton.Persist.Check.state(dev) == :errors
      Home.close_device("alice")
    end

    assert :ok = Home.unlock_on_login("alice", "wonderland")
    assert File.read!(Path.join(home, "diary.txt")) == "dear diary\n"

    if Lepton.Persist.Check.available?() do
      [dev] = for line <- String.split(File.read!("/proc/mounts"), "\n"), [d, ^home | _] <- [String.split(line, " ")], do: d
      # (mounted: the kernel would keep it marked; the check cleared it first)
      refute Lepton.Persist.Check.state(dev) == :errors
    end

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

    # Something written in the home's folder while it was locked (hidden
    # once it opened): the folder can't simply go (:eexist, before).
    assert :ok = Home.lock("alice")
    File.write!(Path.join(home, "stray"), "written while locked\n")
    assert {:ok, :password} = Home.unlock("alice", "looking-glass")
    refute File.exists?(Path.join(home, "stray"))

    assert Home.unlocked?("alice")
    # A copy left by a decrypt that stopped half-way (its link already
    # made: :eexist, the second time, before): started again.
    File.ln_s!("diary.txt", Path.join(home, "link"))
    stale = Path.join(Path.dirname(home), ".alice.decrypted")
    File.mkdir_p!(stale)
    File.ln_s!("diary.txt", Path.join(stale, "link"))
    # In use (a program with a file open there): refused before copying.
    {:ok, f} = File.open(Path.join(home, "diary.txt"), [:read])
    assert {:error, msg} = Home.decrypt("alice")
    assert msg =~ "in use by "
    File.close(f)
    assert {:ok, aside} = Home.decrypt("alice")
    on_exit(fn -> File.rm_rf(aside) end)
    assert aside == Path.join(Path.dirname(home), ".alice.while-locked")
    assert File.read!(Path.join(aside, "stray")) == "written while locked\n"
    refute File.exists?(Path.join(home, "stray"))
    refute File.exists?(stale)
    assert File.read_link!(Path.join(home, "link")) == "diary.txt"
    refute Home.encrypted?("alice")
    refute File.exists?(Home.image_path("alice"))
    assert File.read!(Path.join(home, "diary.txt")) == "dear diary\n"
    refute File.read!("/proc/mounts") =~ " #{home} "
  end
end
