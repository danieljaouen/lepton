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
    # seven functions in the entry (close, ioctl, mount, syscall, poke, peek, scale)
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

  describe "Scaler (a display at another scale)" do
    alias Lepton.Photon.Scaler

    test "what each display pixel covers: 256 in all, the edges shared" do
      assert Scaler.axis(3, 1, 2, 6) == {2, [{0, [128, 128]}, {2, [128, 128]}, {4, [128, 128]}]}
      assert Scaler.axis(4, 2, 1, 2) == {1, [{0, [256]}, {0, [256]}, {1, [256]}, {1, [256]}]}
      assert Scaler.axis(3, 3, 2, 2) == {2, [{0, [256, 0]}, {0, [128, 128]}, {0, [0, 256]}]}

      for {num, den} <- [{1, 2}, {3, 4}, {17, 20}, {5, 4}, {9, 5}, {3, 1}, {27, 64}], size <- [10, 37] do
        n = div(size * num + den - 1, den)
        {taps, entries} = Scaler.axis(n, num, den, size)
        assert length(entries) == n
        for {first, ws} <- entries, do: assert(length(ws) == taps and Enum.sum(ws) == 256 and Enum.min(ws) >= 0 and first >= 0 and first + taps <= size)
      end
    end

    test "the pixels: the same sums as in Elixir, whole, in part and in bands" do
      if nif?() do
        for {w, h, {num, den} = scale} <- [{40, 30, {1, 2}}, {41, 31, {1, 2}}, {20, 15, {2, 1}}, {37, 23, {3, 2}}, {32, 24, {3, 4}}, {77, 41, {17, 20}}] do
          {ow, oh} = {div(w * num + den - 1, den), div(h * num + den - 1, den)}
          src = :crypto.strong_rand_bytes(w * h * 4)
          s = Scaler.open(w, h, ow, oh, scale)
          Scaler.put(s, for(y <- 0..(h - 1), do: {0, y, binary_part(src, y * w * 4, w * 4)}))
          assert Scaler.read(s, 0, 0, w, h) == src
          assert Scaler.read(s, 3, 2, 2, 1) == binary_part(src, (2 * w + 3) * 4, 8)

          {_, xs} = Scaler.axis(ow, num, den, w)
          {_, ys} = Scaler.axis(oh, num, den, h)

          want =
            for {y0, wy} <- ys, {x0, wx} <- xs, ch <- 0..3, into: <<>> do
              sum = for {a, j} <- Enum.with_index(wy), {b, i} <- Enum.with_index(wx), reduce: 0, do: (t -> t + a * b * :binary.at(src, ((y0 + j) * w + x0 + i) * 4 + ch))
              <<div(sum + 32768, 65536)>>
            end

          assert for({0, _, px} <- Scaler.pixels(s, {0, 0, ow, oh}), into: <<>>, do: px) == want
          for {3, y, px} <- Scaler.pixels(s, {3, 5, 7, 4}), do: assert(px == binary_part(want, (y * ow + 3) * 4, 28))
          assert Scaler.pixels(s, {0, 0, 0, 5}) == []
          Scaler.close(s)
        end

        # a whole display: made in bands, every row there once, in order
        s = Scaler.open(960, 540, 1920, 1080, {2, 1})
        Scaler.put(s, for(y <- 0..539, do: {0, y, :binary.copy(<<rem(y, 256), div(y, 256), 7, 255>>, 960)}))
        rows = Scaler.pixels(s, {0, 0, 1920, 1080})
        assert Enum.map(rows, &elem(&1, 1)) == Enum.to_list(0..1079)
        assert Enum.all?(rows, fn {0, y, px} -> px == :binary.copy(<<rem(div(y, 2), 256), div(div(y, 2), 256), 7, 255>>, 1920) end)
        Scaler.close(s)
      else
        assert Scaler.open(10, 10, 5, 5, {1, 2}) == nil
      end
    end
  end

  test "a display's scale is kept by its device and its monitor's identity" do
    alias Lepton.Photon.{Output, Scales}
    sys = tmp_dir("edidsys")
    File.mkdir_p!(Path.join(sys, "devices/usb1"))
    for d <- ["graphics/fb1", "drm/card1", "drm/card1-HDMI-A-1"], do: File.mkdir_p!(Path.join(sys, d))
    for d <- ["graphics/fb1", "drm/card1"], do: File.ln_s!(Path.join(sys, "devices/usb1"), Path.join([sys, d, "device"]))
    out = %Output{path: "/dev/fb1", width: 1920, height: 1080}
    edid = Path.join(sys, "drm/card1-HDMI-A-1/edid")
    File.write!(edid, "")
    assert Output.id(out, sys) == "fb1"
    File.write!(edid, <<0, 255, 255, 255, 255, 255, 255, 0, 0x10, 0xAC, 1, 2, 3, 4, 5, 6, 0::size(112 * 8)>>)
    assert Output.id(out, sys) == "fb1-10ac010203040506"

    # Its name (plain characters only), and whether it's plugged in at all.
    name = fn text -> <<0, 0, 0, 0xFC, 0, String.pad_trailing(text, 13)::binary>> end
    plain = fn d -> <<0, 255, 255, 255, 255, 255, 255, 0, 0::size(46 * 8), 1::size(18 * 8), d::binary, 0::size(38 * 8)>> end
    assert Output.monitor_name("/dev/fb1", sys) == nil
    File.write!(edid, plain.(name.("DELL U2720Q\n")))
    assert Output.monitor_name("/dev/fb1", sys) == "DELL U2720Q"
    File.write!(edid, plain.(name.("\e[31mred\n")))
    assert Output.monitor_name("/dev/fb1", sys) == "[31mred"
    status = Path.join(sys, "drm/card1-HDMI-A-1/status")
    assert Output.connected?("/dev/fb1", sys)
    File.write!(status, "connected\n")
    assert Output.connected?("/dev/fb1", sys)
    File.write!(status, "disconnected\n")
    refute Output.connected?("/dev/fb1", sys)
    assert Output.monitor_name("/dev/fb1", sys) == nil
    # (two connectors: one with a monitor is enough; no card to ask: plugged in)
    File.mkdir_p!(Path.join(sys, "drm/card1-eDP-1"))
    File.write!(Path.join(sys, "drm/card1-eDP-1/status"), "connected\n")
    assert Output.connected?("/dev/fb1", sys)
    assert Output.monitor_name("/dev/fb1", sys) == "Built-in"
    assert Output.connected?("/dev/fb7", sys)

    file = Path.join(sys, "state/displays")
    out = %{out | path: "fbX"}
    assert Scales.apply(out, file).scale == 100
    Scales.save(%{out | scale: 75}, file)
    assert Scales.apply(out, file).scale == 75
    # A monitor that doesn't say which it is: the only one known on its device, until it's set anew.
    File.write!(file, "scale fbX-10ac010203040506 125\nscale fbY-1 50\n")
    assert Scales.apply(out, file).scale == 125
    Scales.save(%{out | scale: 150}, file)
    assert File.read!(file) == "scale fbX 150\nscale fbY-1 50\n"
    File.write!(file, "scale fbX-1 125\nscale fbX-2 75\n")
    assert Scales.apply(out, file).scale == 100
    # (one that no longer fits the display is left out)
    File.write!(file, "scale fbX 300\nnonsense\n")
    assert Scales.apply(%{out | width: 1280, height: 800}, file).scale == 100
    Scales.save(out, file)
    assert File.read!(file) == ""
  end
end
