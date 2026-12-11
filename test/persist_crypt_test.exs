defmodule Lepton.Persist.CryptTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Persist.Crypt
  alias Lepton.Install.GPT

  setup do
    on_exit(fn ->
      :persistent_term.erase({Crypt, :device})
      :persistent_term.erase({Crypt, :master})
    end)
  end

  test "the header: the disk's key wrapped for each account and for the recovery key" do
    master = Crypt.new_master()
    recovery = Lepton.Home.new_recovery_key()
    text = Crypt.header(master, [{"alice", "wonderland"}], recovery, 1000)
    assert text =~ ~r/\ALEPTON-CRYPT 1\ncipher aes-xts-plain64\noffset 2048\npassword alice \S+ \S+ \S+ \S+ \S+\nrecovery /
    refute text =~ Base.encode64(master)

    assert {:ok, %{offset: 2048, users: %{"alice" => _}} = h} = Crypt.parse(text)
    assert {:ok, ^master, "alice"} = Crypt.open_key(h, "wonderland")
    # (the recovery key as typed: any case, dashes or spaces)
    assert {:ok, ^master, :recovery} = Crypt.open_key(h, recovery |> String.downcase() |> String.replace("-", " "))
    assert :error = Crypt.open_key(h, "Wonderland")
    assert :error = Crypt.parse("LEPTON-CRYPT 2\n")
    assert :error = Crypt.parse(<<0, 1, 2>>)
  end

  test "the header on a disk: at the partition's start, zeros after it; seen as encrypted, never as empty" do
    path = Path.join(tmp_dir("crypt"), "part.img")
    File.write!(path, :binary.copy(<<0xAA>>, 64 * 1024))
    refute Crypt.encrypted?(path)
    assert :error = Crypt.read_header(path)

    text = Crypt.header(Crypt.new_master(), [{"alice", "pw"}], Lepton.Home.new_recovery_key(), 1000)
    {:ok, fd} = :file.open(path, [:read, :write, :raw, :binary])
    Crypt.write_header(fd, 0, text)
    :file.close(fd)

    assert Crypt.encrypted?(path)
    assert {:ok, %{users: %{"alice" => _}}} = Crypt.read_header(path)
    assert {"lepton_crypt", nil} = Lepton.Media.FS.probe(path)
    refute Lepton.Media.FS.mountable?("lepton_crypt")
    assert Lepton.Media.not_mounted_message("sda2", "lepton_crypt") =~ "another Lepton's encrypted data partition"
  end

  test "a new password wraps the key again; an account removed no longer opens it (but never the last one)" do
    path = Path.join(tmp_dir("crypt"), "part.img")
    File.write!(path, :binary.copy(<<0>>, 64 * 1024))
    master = Crypt.new_master()
    {:ok, fd} = :file.open(path, [:read, :write, :raw, :binary])
    Crypt.write_header(fd, 0, Crypt.header(master, [{"alice", "old"}, {"bob", "bobs"}], Lepton.Home.new_recovery_key(), 1000))
    :file.close(fd)

    # (not encrypted, or not open: nothing to do)
    assert :none = Crypt.rewrap("alice", "new")
    Crypt.remember(path, master)
    assert Crypt.active?() and Crypt.slot?("alice")

    assert :ok = Crypt.rewrap("alice", "new")
    {:ok, h} = Crypt.read_header(path)
    assert {:ok, ^master, "alice"} = Crypt.open_key(h, "new")
    assert {:ok, ^master, "bob"} = Crypt.open_key(h, "bobs")
    assert :error = Crypt.open_key(h, "old")
    assert :none = Crypt.rewrap("carol", "x")

    assert :ok = Crypt.remove("bob")
    {:ok, h} = Crypt.read_header(path)
    assert :error = Crypt.open_key(h, "bobs")
    refute Crypt.slot?("bob")
    # (alice is the last: removing her would leave the recovery key only)
    assert :none = Crypt.remove("alice")
    assert Crypt.slot?("alice")
  end

  # The installer, through dm-crypt on a loop device: the partition holds
  # the header and ciphertext only; its key opens an ext2 file system.
  @tag :native
  test "lepton-install --encrypt: the data partition is encrypted, and opens with the password" do
    dir = tmp_dir("crypt-install")
    image = Path.join(dir, "disk.img")
    {:ok, f} = :file.open(image, [:write, :raw, :binary])
    :ok = :file.pwrite(f, 1024 * 1024 * 1024 - 1, <<0>>)
    :file.close(f)
    Lepton.Home.load_modules()
    {:ok, loop, loop_fd} = Lepton.Home.loop_attach(image)
    mnt = Path.join(dir, "mnt")
    File.mkdir_p!(mnt)

    try do
      master = Crypt.new_master()
      crypt = %{master: master, recovery: "X", header: Crypt.header(master, [{"alice", "wonderland"}], Lepton.Home.new_recovery_key(), 1000)}
      media = Path.join(dir, "media")
      for d <- ~w(boot/grub .disk EFI/BOOT), do: File.mkdir_p!(Path.join(media, d))
      File.write!(Path.join(media, "boot/grub/grub.cfg"), "menuentry Lepton {}\n")
      File.write!(Path.join(media, ".disk/info"), "Lepton OS 0.1.0 aarch64\n")
      File.write!(Path.join(media, "EFI/BOOT/BOOTAA64.EFI"), "MZgrub")
      File.write!(Path.join(media, "boot/vmlinuz"), "KERNEL")
      File.write!(Path.join(media, "boot/initrd.img"), "INITRD")
      {:ok, out} = StringIO.open("")
      Lepton.Installer.install(%Lepton.Ctx{stdout: out, stderr: out}, %{path: loop, bytes: 1024 * 1024 * 1024, model: "test"}, media, crypt)

      {:ok, fd} = :file.open(String.to_charlist(loop), [:read, :raw, :binary])
      [_, data] = GPT.read(fd)
      # No ext2 superblock to be seen: where a plain install has it, and after the header.
      for off <- [0, Crypt.header_bytes()] do
        {:ok, <<_::binary-56, magic::little-16, _::binary>>} = :file.pread(fd, data.first * 512 + off + 1024, 64)
        refute magic == 0xEF53
      end

      :file.close(fd)

      {:ok, h} = Crypt.read_header(loop, data.first * 512)
      assert {:ok, ^master, "alice"} = Crypt.open_key(h, "wonderland")
      assert {:ok, dev} = Crypt.open(loop, master, data.first, data.last - data.first + 1, "lepton-test-data")

      try do
        assert {:ok, %{block_size: 4096}} = Lepton.Persist.Grow.superblock(dev)
        assert :ok = Lepton.Sys.mount_ext2(dev, mnt)
        File.write!(Path.join(mnt, "hello"), "secret files")
        Lepton.Sys.umount(mnt)
        assert :ok = Lepton.Sys.mount_ext2(dev, mnt)
        assert File.read!(Path.join(mnt, "hello")) == "secret files"
        Lepton.Sys.umount(mnt)
      after
        Crypt.close("lepton-test-data")
      end

      # (the words written are nowhere on the disk as they are: read a
      # piece at a time, the image's 1 GiB being more than the VM can hold)
      {:ok, f} = :file.open(String.to_charlist(image), [:read, :raw, :binary])

      try do
        for off <- 0..(1024 * 1024 * 1024 - 1)//(4 * 1024 * 1024) do
          {:ok, chunk} = :file.pread(f, max(off - 16, 0), 4 * 1024 * 1024 + 16)
          assert :binary.match(chunk, "secret files") == :nomatch
        end
      after
        :file.close(f)
      end
    after
      # (the loop device goes with the last file open on it: autoclear)
      :file.close(loop_fd)
      File.rm_rf!(dir)
    end
  end

  # Encrypting where it is: an ext2 file system with files on a loop
  # device, converted half-way, stopped (as if the power went), carried
  # on; then opened through the new header, every file as it was, and
  # none of it left to read on the device.
  @tag :native
  test "data encrypt: the partition encrypted where it is, stopped half-way and carried on, its files kept" do
    alias Lepton.Persist.Convert
    dir = tmp_dir("convert-native")
    image = Path.join(dir, "data.img")
    # (small: the VM's /tmp is in its memory)
    size = 96 * 1024 * 1024
    {:ok, f} = :file.open(String.to_charlist(image), [:read, :write, :raw, :binary])
    {:ok, _} = :file.position(f, size)
    :ok = :file.truncate(f)
    Lepton.Install.Ext2.format(f, 0, size, "data")
    :file.close(f)
    Lepton.Home.load_modules()
    {:ok, loop, loop_fd} = Lepton.Home.loop_attach(image)
    mnt = Path.join(dir, "mnt")
    File.mkdir_p!(mnt)

    try do
      # Files, one of them spread over many chunks.
      :ok = Lepton.Sys.mount_ext2(loop, mnt)
      big = :crypto.strong_rand_bytes(24 * 1024 * 1024)
      File.write!(Path.join(mnt, "big.bin"), big)
      File.mkdir_p!(Path.join(mnt, "home/alice"))
      File.write!(Path.join(mnt, "home/alice/note.txt"), String.duplicate("plain words to hide ", 1000))
      Lepton.Sys.umount(mnt)

      master = Crypt.new_master()
      header = Crypt.header(master, [{"alice", "pw"}], Lepton.Home.new_recovery_key(), 1000, div(Convert.chunk(), 512))
      assert {:error, "stopped"} = Convert.run(loop, header, master, stop_after: 3)
      assert {:ok, %{next: next, chunks: chunks} = state} = Convert.in_progress(loop)
      assert next == chunks - 3
      refute Crypt.encrypted?(loop)

      assert :ok = Convert.resume(loop, master, state)
      assert Convert.in_progress(loop) == :none
      assert Crypt.encrypted?(loop)
      {:ok, h} = Crypt.read_header(loop)
      assert {:ok, ^master, "alice"} = Crypt.open_key(h, "pw")
      assert {:ok, dev} = Crypt.open(loop, master, 0, Crypt.sectors(loop), "lepton-test-convert", h.offset)

      try do
        {_, 0} = System.cmd("/usr/libexec/lepton/e2fsck", ["-f", "-n", dev], stderr_to_stdout: true)
        :ok = Lepton.Sys.mount_ext2(dev, mnt)
        assert File.read!(Path.join(mnt, "big.bin")) == big
        assert File.read!(Path.join(mnt, "home/alice/note.txt")) =~ "plain words to hide"
        Lepton.Sys.umount(mnt)
      after
        Crypt.close("lepton-test-convert")
      end

      # (read a piece at a time: the VM can't hold much more)
      {:ok, f} = :file.open(String.to_charlist(image), [:read, :raw, :binary])

      try do
        for off <- 0..(size - 1)//(4 * 1024 * 1024) do
          {:ok, chunk} = :file.pread(f, max(off - 32, 0), 4 * 1024 * 1024 + 32)
          assert :binary.match(chunk, "plain words to hide") == :nomatch
          assert :binary.match(chunk, binary_part(big, 1_000_000, 64)) == :nomatch
        end
      after
        :file.close(f)
      end
    after
      :file.close(loop_fd)
      File.rm_rf!(dir)
    end
  end
end
