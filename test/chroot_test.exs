defmodule Lepton.ChrootTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Chroot

  test "Alpine's list of releases: the minimal root file system's name and SHA-256" do
    yaml = """
    ---
    -
      title: "Netboot"
      flavor: alpine-netboot
      file: alpine-netboot-3.24.4-aarch64.tar.gz
      sha256: #{String.duplicate("a", 64)}
    -
      title: "Mini root filesystem"
      flavor: alpine-minirootfs
      file: alpine-minirootfs-3.24.4-aarch64.tar.gz
      sha256: #{String.duplicate("b", 64)}
    """

    assert Chroot.minirootfs(yaml) == {:ok, "alpine-minirootfs-3.24.4-aarch64.tar.gz", String.duplicate("b", 64)}
    assert {:error, _} = Chroot.minirootfs("- flavor: alpine-netboot\n")
  end

  test "unpacking a root (links kept), and what chroot says before it changes root" do
    src = tmp_dir("chrootsrc")
    File.mkdir_p!(Path.join(src, "bin"))
    File.write!(Path.join(src, "bin/busybox"), "#!/bin/sh\n")
    File.ln_s!("/bin/busybox", Path.join(src, "bin/sh"))
    {tar, _} = Lepton.Archive.Tar.create(["bin"], src)
    root = tmp_dir("chrootroot")
    assert :ok = Chroot.unpack(:zlib.gzip(tar), root)
    assert File.read_link!(Path.join(root, "bin/sh")) == "/bin/busybox"

    # (an absolute link inside points into the root: /bin/sh is there)
    assert {_, 125} = sh("chroot /no/such/root echo hi")
    assert {out, 127} = sh_err("chroot #{root} /bin/nothing")
    assert out =~ "/bin/nothing isn't in"
    assert {_, 125} = sh("chroot")
  end

  defp sh_err(cmd) do
    {:ok, io} = StringIO.open("")
    {_out, status} = sh(cmd, stderr: io)
    {elem(StringIO.contents(io), 1), status}
  end

  # Inside Lepton (root): a root made of busybox; a command in it, and
  # -m's /proc, /dev and resolv.conf there while it runs, gone after.
  @tag :native
  test "chroot runs the root's programs as root, with -m the system's folders bound in and taken out after" do
    root = tmp_dir("chrootreal")
    File.mkdir_p!(Path.join(root, "bin"))
    File.cp!("/bin/busybox", Path.join(root, "bin/busybox"))
    File.chmod!(Path.join(root, "bin/busybox"), 0o755)
    for a <- ~w(sh ls cat), do: File.ln_s!("busybox", Path.join(root, "bin/" <> a))
    File.write!(Path.join(root, "inside.txt"), "from inside\n")

    assert {"from inside\nbin\ninside.txt\n", 0} = sh("chroot #{root} /bin/sh -c 'cat /inside.txt; ls /'")
    assert {"", 3} = sh("chroot #{root} /bin/sh -c 'exit 3'")
    assert {out, 0} = sh("chroot -m #{root} /bin/sh -c 'ls /proc/self/status; ls /dev/null; cat /etc/resolv.conf > /dev/null && echo resolv'")
    assert out =~ "/proc/self/status" and out =~ "/dev/null" and out =~ "resolv"
    mounts = File.read!("/proc/mounts")
    refute mounts =~ Path.join(root, "proc")
    refute mounts =~ Path.join(root, "dev")
    assert File.ls!(Path.join(root, "proc")) == []
    # standard input reaches the program
    assert {"piped\n", 0} = sh("echo piped | chroot #{root} /bin/cat")
  end
end
