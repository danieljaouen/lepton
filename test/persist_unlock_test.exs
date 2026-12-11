defmodule Lepton.Persist.UnlockTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Persist.{Convert, Crypt, UnlockSSH}

  defmodule ClientKeys do
    @moduledoc false
    @behaviour :ssh_client_key_api
    @impl true
    def add_host_key(_host, _port, _key, _opts), do: :ok
    @impl true
    def is_host_key(_key, _host, _port, _alg, _opts), do: true
    @impl true
    def user_key(:"ssh-ed25519", opts), do: {:ok, opts[:key_cb_private][:key]}
    def user_key(_alg, _opts), do: {:error, :no_key}
  end

  setup do
    on_exit(fn ->
      for k <- [{Crypt, :device}, {Crypt, :master}, {Convert, :master}, {Lepton.Setup, :disk_password}], do: :persistent_term.erase(k)
    end)
  end

  # A header on a pretend partition (a file), open as Lepton runs from it.
  defp open_disk(users) do
    path = Path.join(tmp_dir("unlock"), "part.img")
    File.write!(path, :binary.copy(<<0>>, 64 * 1024))
    master = Crypt.new_master()
    {:ok, fd} = :file.open(path, [:read, :write, :raw, :binary])
    Crypt.write_header(fd, 0, Crypt.header(master, users, Lepton.Home.new_recovery_key(), 1000))
    :file.close(fd)
    Crypt.remember(path, master)
    {path, master}
  end

  test "the header keeps unlocking over SSH: its port, host key and keys; accounts and recovery keys come and go" do
    {_path, master} = open_disk([{"alice", "pw"}])
    user_key = Lepton.SSH.generate()
    line = Lepton.SSH.public_line(Lepton.SSH.public(user_key), "alice@mac")

    assert :ok = Crypt.set_ssh([{"alice", line}])
    {:ok, h} = Crypt.current()
    assert UnlockSSH.enabled?(h) and UnlockSSH.port(h) == 2222
    assert {:ok, host} = UnlockSSH.host_key(h)
    assert UnlockSSH.authorized?(h, ~c"alice", Lepton.SSH.public(user_key))
    refute UnlockSSH.authorized?(h, ~c"bob", Lepton.SSH.public(user_key))
    refute UnlockSSH.authorized?(h, ~c"alice", Lepton.SSH.public(Lepton.SSH.generate()))
    assert Crypt.parse(Crypt.render(h)) == {:ok, h}

    # (turned on again: the same host key, so clients needn't learn another)
    assert :ok = Crypt.set_ssh([{"alice", line}], 2223)
    {:ok, h} = Crypt.current()
    assert UnlockSSH.port(h) == 2223 and UnlockSSH.host_key(h) == {:ok, host}

    assert :ok = Crypt.add("bob", "bobs")
    {:ok, h} = Crypt.current()
    assert {:ok, ^master, "bob"} = Crypt.open_key(h, "bobs")
    assert UnlockSSH.enabled?(h)

    key = Lepton.Home.new_recovery_key()
    assert :ok = Crypt.new_recovery(key)
    {:ok, h} = Crypt.current()
    assert {:ok, ^master, :recovery} = Crypt.open_key(h, key)

    assert :ok = Crypt.ssh_off()
    {:ok, h} = Crypt.current()
    refute UnlockSSH.enabled?(h)
    assert {:ok, ^master, "alice"} = Crypt.open_key(h, "pw")
  end

  test "over SSH: a key the disk knows logs in, and the disk password typed there opens it" do
    {_path, master} = open_disk([{"alice", "wonderland"}])
    user_key = Lepton.SSH.generate()
    :ok = Crypt.set_ssh([{"alice", Lepton.SSH.public_line(Lepton.SSH.public(user_key))}])
    {:ok, h} = Crypt.current()
    port = 20_000 + :rand.uniform(20_000)
    {:ok, daemon} = UnlockSSH.start(h, self(), port: port)

    try do
      connect = fn user, key ->
        :ssh.connect(~c"127.0.0.1", port, user: user, key_cb: {ClientKeys, key: key}, auth_methods: ~c"publickey", user_interaction: false, silently_accept_hosts: true, save_accepted_host: false)
      end

      # Another key, or a key under another name: refused.
      assert {:error, _} = connect.(~c"alice", Lepton.SSH.generate())
      assert {:error, _} = connect.(~c"bob", user_key)

      {:ok, conn} = connect.(~c"alice", user_key)
      {:ok, ch} = :ssh_connection.session_channel(conn, 5000)
      :success = :ssh_connection.ptty_alloc(conn, ch, term: ~c"xterm", width: 80, height: 24)
      :ok = :ssh_connection.shell(conn, ch)
      assert wait_text(conn, ch, "Disk password: ") =~ "the data on its disk is encrypted"

      :ssh_connection.send(conn, ch, "wrong\r")
      assert wait_text(conn, ch, "Disk password: ") =~ "Sorry"
      :ssh_connection.send(conn, ch, "wonderland\r")
      assert_receive {:unlocked, ^master, "alice", "wonderland"}, 10_000
      assert wait_text(conn, ch, "Log in as usual") =~ "Unlocked"
      :ssh.close(conn)
    after
      UnlockSSH.stop(daemon)
    end
  end

  defp wait_text(conn, ch, want, acc \\ "") do
    if String.contains?(acc, want) do
      acc
    else
      receive do
        {:ssh_cm, ^conn, {:data, ^ch, _, data}} -> wait_text(conn, ch, want, acc <> data)
        {:ssh_cm, ^conn, _} -> wait_text(conn, ch, want, acc)
      after
        10_000 -> flunk("waited for #{inspect(want)}; got #{inspect(acc)}")
      end
    end
  end

  test "data encrypt schedules it: the header waits, opened by the account's password" do
    state = tmp_dir("convert-state")
    assert :ok = Convert.schedule("alice", "pw", "ACDE-FGHJ", force: true, state: state, iterations: 1000)
    {:ok, h} = state |> Convert.pending_path() |> File.read!() |> Crypt.parse()
    # (the data moves 16 MiB along: the header goes before it)
    assert h.offset == div(Convert.chunk(), 512)
    assert {:ok, _, "alice"} = Crypt.open_key(h, "pw")
    assert File.stat!(Convert.pending_path(state)).mode |> Bitwise.band(0o777) == 0o600
  end

  test "a password changed before the restart is the scheduled encryption's too" do
    state = tmp_dir("convert-state")
    assert :none = Convert.rewrap("alice", "new", state: state)
    recovery = Lepton.Home.new_recovery_key()
    assert :ok = Convert.schedule("alice", "old", recovery, force: true, state: state, iterations: 1000)
    path = Convert.pending_path(state)
    {:ok, h} = path |> File.read!() |> Crypt.parse()
    {:ok, master, "alice"} = Crypt.open_key(h, "old")

    assert :none = Convert.rewrap("bob", "new", state: state)
    assert :ok = Convert.rewrap("alice", "new", state: state)
    {:ok, h} = path |> File.read!() |> Crypt.parse()
    assert {:ok, ^master, "alice"} = Crypt.open_key(h, "new")
    assert :error = Crypt.open_key(h, "old")
    # (the recovery key shown, and where the data goes, as they were)
    assert {:ok, ^master, :recovery} = Crypt.open_key(h, recovery)
    assert h.offset == div(Convert.chunk(), 512)
    assert Bitwise.band(File.stat!(path).mode, 0o777) == 0o600
    assert File.ls!(state) == ["encrypt-pending"]

    :persistent_term.erase({Convert, :master})
    assert {:error, _} = Convert.rewrap("alice", "newer", state: state)
  end

  test "a disk header that can't be changed is an error, not silence" do
    {path, _master} = open_disk([{"alice", "pw"}])
    File.write!(path, :binary.copy(<<0>>, 64 * 1024))
    assert {:error, why} = Crypt.rewrap("alice", "new")
    assert why =~ "header"
    File.rm!(path)
    assert {:error, _} = Crypt.rewrap("alice", "new")
  end

  test "a conversion stopped half-way is found by its progress record" do
    path = Path.join(tmp_dir("convert"), "part.img")
    File.write!(path, :binary.copy(<<0>>, 8192))
    assert Convert.in_progress(path) == :none

    {:ok, fd} = :file.open(path, [:read, :write, :raw, :binary])
    :ok = :file.pwrite(fd, 0, "LEPTON-CONVERT 1\nnext 7\n")
    :ok = :file.pwrite(fd, 2048, "LEPTON-CONVERT-INFO 1\nchunks 12\nLEPTON-CRYPT 1\ncipher x\n")
    :file.close(fd)
    assert {:ok, %{next: 7, chunks: 12, header: "LEPTON-CRYPT 1\ncipher x\n"}} = Convert.in_progress(path)
  end

  test "data: what the data partition is; changing it is root's" do
    # (the test machine runs live: no data partition)
    assert {out, 0} = sh("data")
    assert out =~ "no data partition"
    assert {_, 1} = sh("data ssh on", user: "nobody-here")
    assert {_, 2} = sh("data frobnicate")
  end
end
