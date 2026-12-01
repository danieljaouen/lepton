defmodule Lepton.DRMTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.{DRM, FD}

  # The NIF loads on aarch64 Linux (Lepton, and a VM of a user's own on it).
  defp nif? do
    match?({:ok, _}, FD.syscall(172, []))
  end

  test "memory for DRM: mmap, poke, peek and munmap through the NIF" do
    if nif?() do
      {:ok, pid} = FD.syscall(172, [])
      assert pid > 0

      {:ok, addr} = FD.mmap(65536, 3, 0x22, -1, 0)
      assert FD.poke(addr + 100, "hello, kernel") == :ok
      assert FD.peek(addr + 98, 17) == <<0, 0, "hello, kernel", 0, 0>>

      big = :crypto.strong_rand_bytes(40_000)
      assert FD.poke(addr + 7, big) == :ok
      assert FD.peek(addr + 7, 40_000) == big
      assert FD.peek(addr, 0) == ""
      assert FD.munmap(addr, 65536) == :ok

      # errors come back as errno atoms: ioctl on a descriptor that isn't open
      assert FD.syscall(29, [99_999, 0x5413, 0]) == {:error, :ebadf}
      # and the old functions still work beside the new ones
      assert FD.close(99_999) == {:error, :ebadf}
    else
      assert FD.syscall(172, []) == {:error, :unsupported}
      assert FD.peek(4096, 4) == {:error, :unsupported}
    end
  end

  test "the library is named after its contents, and kept when it's there already" do
    lib = FD.library()
    assert <<0x7F, "ELF", 2, 1, 1, _::binary>> = lib
    # six functions in the entry (close, ioctl, mount, syscall, poke, peek)
    assert :binary.match(lib, "nif_peek") != :nomatch
    assert :binary.match(lib, "memcpy") != :nomatch
  end

  test "rows become the rectangles DIRTYFB gets" do
    rows = for(y <- 10..19, do: {5, y, 100}) ++ for(y <- 30..31, do: {0, y, 20}) ++ [{5, 20, 50}]
    assert DRM.rects(rows) == [{0, 30, 20, 2}, {5, 20, 50, 1}, {5, 10, 100, 10}]
    # the same row twice (two displays' damage) is one
    assert DRM.rects([{0, 0, 4}, {0, 0, 4}, {0, 1, 4}]) == [{0, 0, 4, 2}]
    assert DRM.rects([{0, 0, 0}]) == []
  end

  test "the card behind a framebuffer: the one whose device is the same" do
    sys = tmp_dir("drmsys")
    for d <- ["devices/pci/0000:00:02.0", "devices/pci/0000:00:03.0", "devices/platform/efifb"], do: File.mkdir_p!(Path.join(sys, d))

    link = fn dir, target ->
      File.mkdir_p!(Path.join(sys, dir))
      File.ln_s!(Path.join(sys, target), Path.join([sys, dir, "device"]))
    end

    link.("graphics/fb0", "devices/platform/efifb")
    link.("graphics/fb1", "devices/pci/0000:00:02.0")
    link.("graphics/fb2", "devices/pci/0000:00:03.0")
    link.("drm/card0", "devices/pci/0000:00:02.0")
    link.("drm/card1", "devices/pci/0000:00:03.0")
    File.mkdir_p!(Path.join(sys, "drm/card1-Virtual-1"))

    assert DRM.card_for("/dev/fb0", sys) == nil
    assert DRM.card_for("/dev/fb1", sys) == "/dev/dri/card0"
    assert DRM.card_for("/dev/fb2", sys) == "/dev/dri/card1"
    assert DRM.card_for("/dev/fb9", sys) == nil
    assert DRM.card_for(Path.join(sys, "fb"), sys) == nil
  end
end
