defmodule Lepton.ScpTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  # Under /tmp, which every account may write to.
  setup do
    b = "/tmp/lepton-scp-#{System.unique_integer([:positive])}"
    File.rm_rf!(b)
    File.mkdir_p!(b)
    on_exit(fn -> File.rm_rf(b) end)

    System.put_env("LEPTON_STATE_DIR", Path.join(b, "state"))
    System.put_env("LEPTON_HOME_ROOT", Path.join(b, "homes"))
    on_exit(fn -> System.delete_env("LEPTON_STATE_DIR"); System.delete_env("LEPTON_HOME_ROOT") end)
    {:ok, _} = Lepton.Users.create("alice", "pw", home_root: Path.join(b, "homes"), skel: tmp_dir("skel"))
    home = Path.join(b, "homes/alice")

    client = Path.join(b, "client")
    key = Lepton.SSH.generate()
    File.mkdir_p!(Path.join(client, ".ssh"))
    File.write!(Path.join(client, ".ssh/id_ed25519"), Lepton.SSH.encode_private(key, "t"))
    File.chmod!(Path.join(client, ".ssh/id_ed25519"), 0o600)
    File.mkdir_p!(Path.join(home, ".ssh"))
    File.write!(Path.join(home, ".ssh/authorized_keys"), Lepton.SSH.public_line(Lepton.SSH.public(key), "t") <> "\n")
    File.chmod!(Path.join(home, ".ssh/authorized_keys"), 0o600)

    {:ok, d} = Lepton.SSHD.start(0, host_key: Path.join(b, "state/hostkey"), home: &Path.join(Path.join(b, "homes"), &1.name))
    {:ok, info} = :ssh.daemon_info(d)
    on_exit(fn -> Lepton.SSHD.stop(d) end)

    # neo: an alias with no User line (the login name is the local user's, as OpenSSH)
    File.write!(Path.join(client, ".ssh/config"), "Host neo\n  HostName 127.0.0.1\n  Port #{info[:port]}\n  StrictHostKeyChecking no\n")

    File.mkdir_p!(Path.join(home, "Downloads/album/inner"))
    File.write!(Path.join(home, "Downloads/touchbar.HEIC"), "heic")
    File.write!(Path.join(home, "Downloads/other.HEIC"), "other")
    File.write!(Path.join(home, "Downloads/.hidden.HEIC"), "hidden")
    File.write!(Path.join(home, "Downloads/with space.txt"), "spaced")
    File.write!(Path.join(home, "Downloads/album/1.jpg"), :binary.copy(<<0, ?\r, ?\n, 255>>, 50_000))
    File.write!(Path.join(home, "Downloads/album/inner/2.jpg"), "two")
    File.touch!(Path.join(home, "Downloads/touchbar.HEIC"), 1_700_000_000)
    File.mkdir_p!(Path.join(client, "Pictures"))
    %{b: b, home: home, client: client, port: info[:port]}
  end

  defp scp(args, ctx), do: sh("scp " <> args, home: ctx.client, user: "alice")

  test "download: host:~/path, an alias from ~/.ssh/config, wildcards matched there", ctx do
    pics = Path.join(ctx.client, "Pictures")
    assert {"", 0} = scp("neo:~/Downloads/touchbar.HEIC ~/Pictures/", ctx)
    assert File.read!(Path.join(pics, "touchbar.HEIC")) == "heic"
    # a new name; a name with a space
    assert {_, 0} = scp("'neo:Downloads/with space.txt' ~/Pictures/renamed.txt", ctx)
    assert File.read!(Path.join(pics, "renamed.txt")) == "spaced"
    # wildcards: on the other machine (hidden files only when the pattern says so)
    File.mkdir_p!(Path.join(pics, "glob"))
    assert {_, 0} = scp("'neo:~/Downloads/*.HEIC' ~/Pictures/glob/", ctx)
    assert File.ls!(Path.join(pics, "glob")) |> Enum.sort() == ["other.HEIC", "touchbar.HEIC"]
    assert {_, 1} = scp("'neo:~/Downloads/*.nope' ~/Pictures/", ctx)
  end

  test "-r copies folders, byte for byte; -p keeps times; the mode is copied", ctx do
    pics = Path.join(ctx.client, "Pictures")
    assert {_, 1} = scp("neo:Downloads/album ~/Pictures/", ctx)
    assert {_, 0} = scp("-r neo:Downloads/album ~/Pictures/", ctx)
    assert File.read!(Path.join(pics, "album/1.jpg")) == File.read!(Path.join(ctx.home, "Downloads/album/1.jpg"))
    assert File.read!(Path.join(pics, "album/inner/2.jpg")) == "two"

    assert {_, 0} = scp("-p neo:Downloads/touchbar.HEIC ~/Pictures/kept.HEIC", ctx)
    assert File.stat!(Path.join(pics, "kept.HEIC"), time: :posix).mtime == 1_700_000_000

    # up: a file into a folder, a folder with -r, -p
    File.mkdir_p!(Path.join(ctx.client, "up/deep"))
    File.write!(Path.join(ctx.client, "up/run.sh"), "#!/bin/sh\n")
    File.chmod!(Path.join(ctx.client, "up/run.sh"), 0o755)
    File.write!(Path.join(ctx.client, "up/deep/d.txt"), "d")
    File.touch!(Path.join(ctx.client, "up/deep/d.txt"), 1_600_000_000)
    assert {_, 0} = scp("~/up/run.sh neo:~/", ctx)
    assert File.read!(Path.join(ctx.home, "run.sh")) == "#!/bin/sh\n"
    assert Bitwise.band(File.stat!(Path.join(ctx.home, "run.sh")).mode, 0o777) == 0o755
    assert {_, 0} = scp("-rp ~/up neo:copied", ctx)
    assert File.read!(Path.join(ctx.home, "copied/deep/d.txt")) == "d"
    assert File.stat!(Path.join(ctx.home, "copied/deep/d.txt"), time: :posix).mtime == 1_600_000_000
  end

  test "options: -P, -o, -i; errors say what's wrong", ctx do
    assert {_, 0} = sh("scp -P #{ctx.port} -o StrictHostKeyChecking=no -i ~/.ssh/id_ed25519 alice@127.0.0.1:Downloads/other.HEIC ~/Pictures/", home: ctx.client)
    assert File.read!(Path.join(ctx.client, "Pictures/other.HEIC")) == "other"

    assert {_, 1} = scp("neo:Downloads/missing ~/Pictures/", ctx)
    assert {_, 1} = scp("neo:Downloads/other.HEIC neo:Downloads/touchbar.HEIC ~/Pictures/one.HEIC", ctx)
    assert {_, 1} = scp("~/a ~/b", ctx)
    assert {_, 1} = scp("onlyone", ctx)
    assert {_, 1} = scp("-Z neo:x .", ctx)
    assert {_, 1} = scp("neo:a other:b", ctx)
    assert Lepton.Scp.remote_path("~/x") == "x"
    assert Lepton.Scp.remote_path("~") == "."
    assert Lepton.Scp.remote_path("/etc/hosts") == "/etc/hosts"
  end
end
