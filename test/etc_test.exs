defmodule Lepton.EtcTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Persist.Etc

  defp layers do
    dir = tmp_dir("etclayers")
    lower = Path.join(dir, "lower")
    upper = Path.join(dir, "upper")
    for d <- [lower, upper, Path.join(lower, "ssh"), Path.join(upper, "ssh"), Path.join(upper, "nginx")], do: File.mkdir_p!(d)
    File.write!(Path.join(lower, "motd"), "Welcome\n")
    File.write!(Path.join(lower, "ssh/ssh_config"), "Host *\n")
    File.write!(Path.join(lower, "hosts"), "127.0.0.1 localhost\n")
    File.write!(Path.join(lower, "same.conf"), "x\n")
    # yours: an edit, a new file, one edited back to the release's, and Lepton's own (passwd)
    File.write!(Path.join(upper, "motd"), "Hello from me\n")
    File.write!(Path.join(upper, "nginx/nginx.conf"), "worker_processes 1;\n")
    File.write!(Path.join(upper, "same.conf"), "x\n")
    File.write!(Path.join(upper, "passwd"), "root:x:0:0::/root:/bin/lsh\n")
    {lower, upper}
  end

  test "what differs from the release: changed, added (not edited back, not Lepton's own files)" do
    {lower, upper} = layers()
    assert Etc.changes(lower, upper) == [{:changed, "motd"}, {:added, "nginx/nginx.conf"}]
  end

  test "reset: the release's file back over yours; yours removed where the release has none" do
    {lower, target} = layers()
    assert :ok = Etc.reset("/etc/motd", lower, target)
    assert File.read!(Path.join(target, "motd")) == "Welcome\n"
    assert :ok = Etc.reset("nginx/nginx.conf", lower, target)
    refute File.exists?(Path.join(target, "nginx/nginx.conf"))
    assert :ok = Etc.reset("ssh", lower, target)
    assert File.read!(Path.join(target, "ssh/ssh_config")) == "Host *\n"
    assert {:error, _} = Etc.reset("nothing-here", lower, target)
    assert {:error, _} = Etc.reset("../outside", lower, target)
    assert Etc.active?([%{dir: "/etc", type: "overlay"}]) and not Etc.active?([%{dir: "/", type: "rootfs"}])
  end

  test "a package's settings files go to /etc, never over one that's there" do
    state = tmp_dir("etcpkg")
    prev = System.get_env("LEPTON_STATE_DIR")
    System.put_env("LEPTON_STATE_DIR", state)

    try do
      app = Lepton.Apps.dir("nginx")
      File.mkdir_p!(Path.join(app, "etc/nginx/conf.d"))
      File.write!(Path.join(app, "etc/nginx/nginx.conf"), "package default\n")
      File.write!(Path.join(app, "etc/nginx/conf.d/default.conf"), "server {}\n")
      File.write!(Path.join(app, "etc/hosts"), "package hosts\n")
      target = tmp_dir("etctarget")
      File.write!(Path.join(target, "hosts"), "Lepton's hosts\n")
      copied = Lepton.Apps.Packages.install_etc("nginx", target) |> Enum.sort()
      assert copied == ["nginx/conf.d/default.conf", "nginx/nginx.conf"]
      assert File.read!(Path.join(target, "hosts")) == "Lepton's hosts\n"
      File.write!(Path.join(target, "nginx/nginx.conf"), "mine\n")
      assert Lepton.Apps.Packages.install_etc("nginx", target) == []
      assert File.read!(Path.join(target, "nginx/nginx.conf")) == "mine\n"
    after
      if prev, do: System.put_env("LEPTON_STATE_DIR", prev), else: System.delete_env("LEPTON_STATE_DIR")
    end
  end

  test "a package's data is linked where its programs look (/usr/share/fortune), never over what's there" do
    state = tmp_dir("sharepkg")
    prev = System.get_env("LEPTON_STATE_DIR")
    System.put_env("LEPTON_STATE_DIR", state)

    try do
      app = Lepton.Apps.dir("fortune")
      File.mkdir_p!(Path.join(app, "usr/share/fortune"))
      File.write!(Path.join(app, "usr/share/fortune/fortunes"), "A cookie.\n%\n")
      File.mkdir_p!(Path.join(app, "usr/share/man/man6"))
      File.write!(Path.join(app, "usr/share/man/man6/fortune.6"), ".TH FORTUNE 6\n")
      File.mkdir_p!(Path.join(app, "usr/share/doc"))
      share = tmp_dir("sharetarget")
      # (Lepton's own: a folder looked into, a file left alone)
      File.mkdir_p!(Path.join(share, "man"))
      File.mkdir_p!(Path.join(share, "doc"))
      File.write!(Path.join(share, "doc/README"), "Lepton's\n")
      File.write!(Path.join(app, "usr/share/doc/README"), "the package's\n")

      linked = Lepton.Apps.Packages.link_share("fortune", share) |> Enum.sort()
      assert linked == Enum.sort([Path.join(share, "fortune"), Path.join(share, "man/man6")])
      assert File.read!(Path.join(share, "fortune/fortunes")) == "A cookie.\n%\n"
      assert File.read!(Path.join(share, "man/man6/fortune.6")) == ".TH FORTUNE 6\n"
      assert File.read!(Path.join(share, "doc/README")) == "Lepton's\n"
      # again (each start): nothing new
      assert Lepton.Apps.Packages.link_share("fortune", share) == []

      # removed: its links go, Lepton's own stay
      Lepton.Apps.Packages.unlink_share("fortune", share)
      refute File.exists?(Path.join(share, "fortune")) or match?({:ok, _}, File.lstat(Path.join(share, "fortune")))
      refute match?({:ok, _}, File.lstat(Path.join(share, "man/man6")))
      assert File.dir?(Path.join(share, "man"))
      assert File.read!(Path.join(share, "doc/README")) == "Lepton's\n"
    after
      if prev, do: System.put_env("LEPTON_STATE_DIR", prev), else: System.delete_env("LEPTON_STATE_DIR")
    end
  end

  # Inside Lepton (root): a real overlay, its upper layer on ext2 made by
  # Lepton's mkfs (as the data partition is), loop-mounted.
  @tag :native
  test "overlay on ext2: writes go to the upper layer, the lower is untouched, a deletion leaves a whiteout" do
    dir = tmp_dir("etcoverlay")
    img = Path.join(dir, "data.img")
    {:ok, fd} = Lepton.Install.Disk.open(img)
    Lepton.Install.Disk.zero(fd, 0, 32 * 1024 * 1024)
    Lepton.Install.Ext2.format(fd, 0, 32 * 1024 * 1024)
    :file.close(fd)

    data = Path.join(dir, "persist")
    lower = Path.join(dir, "image")
    merged = Path.join(dir, "etc")
    for d <- [data, lower, merged], do: File.mkdir_p!(d)
    File.write!(Path.join(lower, "motd"), "Welcome\n")
    File.write!(Path.join(lower, "gone.conf"), "old\n")
    Lepton.Kmod.modprobe("loop")
    Lepton.Kmod.modprobe("ext4")
    Lepton.Kmod.modprobe("overlay")
    assert {_, 0} = Lepton.Sys.shim("mount", ["-o", "loop", "-t", "ext2", img, data])

    try do
      upper = Path.join(data, "upper")
      work = Path.join(data, "work")
      File.mkdir_p!(upper)
      File.mkdir_p!(work)
      assert :ok = Lepton.Sys.mount("overlay", "overlay", merged, "lowerdir=#{lower},upperdir=#{upper},workdir=#{work}")

      try do
        assert File.read!(Path.join(merged, "motd")) == "Welcome\n"
        File.write!(Path.join(merged, "motd"), "Mine\n")
        File.mkdir_p!(Path.join(merged, "nginx"))
        File.write!(Path.join(merged, "nginx/nginx.conf"), "worker_processes 1;\n")
        File.rm!(Path.join(merged, "gone.conf"))

        assert File.read!(Path.join(lower, "motd")) == "Welcome\n" and File.exists?(Path.join(lower, "gone.conf"))
        assert File.read!(Path.join(upper, "motd")) == "Mine\n"
        refute File.exists?(Path.join(merged, "gone.conf"))
        assert Etc.changes(lower, upper) == [{:deleted, "gone.conf"}, {:changed, "motd"}, {:added, "nginx/nginx.conf"}]
        # reset through the overlay: the release's file again
        assert :ok = Etc.reset("motd", lower, merged)
        assert File.read!(Path.join(merged, "motd")) == "Welcome\n"
        assert Etc.changes(lower, upper) == [{:deleted, "gone.conf"}, {:added, "nginx/nginx.conf"}]
        assert :ok = Etc.reset("gone.conf", lower, merged)
        assert File.read!(Path.join(merged, "gone.conf")) == "old\n"
      after
        Lepton.Sys.umount(merged)
      end

      # what was kept, after unmounting and mounting again (a restart)
      assert :ok = Lepton.Sys.mount("overlay", "overlay", merged, "lowerdir=#{lower},upperdir=#{upper},workdir=#{work}")
      assert File.read!(Path.join(merged, "nginx/nginx.conf")) == "worker_processes 1;\n"
      Lepton.Sys.umount(merged)
    after
      Lepton.Sys.umount(data)
    end
  end
end
