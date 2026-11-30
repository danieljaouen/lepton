defmodule Lepton.BurnTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Burn
  import Bitwise

  defp eventually(fun, tries) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(100); eventually(fun, tries - 1)
    end
  end

  # An image of `size` bytes: an ISO filesystem's mark and/or a partition table's.
  defp image(path, size, iso: iso, table: table) do
    data = :binary.copy(<<7>>, size)
    data = if table, do: put(data, 510, <<0x55, 0xAA>>), else: data
    data = if iso, do: put(data, 32_769, "CD001"), else: data
    File.write!(path, data)
    path
  end

  defp put(data, at, bytes), do: binary_part(data, 0, at) <> bytes <> binary_part(data, at + byte_size(bytes), byte_size(data) - at - byte_size(bytes))

  test "what an image is: hybrid ISO, CD-only ISO, disk image" do
    dir = tmp_dir("burnkind")
    assert Burn.kind(image(Path.join(dir, "a.iso"), 65_536, iso: true, table: true)) == :hybrid
    assert Burn.kind(image(Path.join(dir, "b.iso"), 65_536, iso: true, table: false)) == :cd_only
    assert Burn.kind(image(Path.join(dir, "c.img"), 65_536, iso: false, table: true)) == :disk_image
    assert Burn.kind(image(Path.join(dir, "d.iso"), 1000, iso: false, table: false)) == :unknown
    assert Burn.image?("x.ISO") and Burn.image?("y.img") and not Burn.image?("z.zip")
  end

  test "the images offered: .iso and .img, a few folders down, newest first; not hidden ones" do
    dir = tmp_dir("burnfind")
    File.mkdir_p!(Path.join(dir, "Downloads/os"))
    File.mkdir_p!(Path.join(dir, ".hidden"))
    File.write!(Path.join(dir, "Downloads/os/old.iso"), "x")
    File.touch!(Path.join(dir, "Downloads/os/old.iso"), 1_000_000)
    File.write!(Path.join(dir, "Downloads/NEW.ISO"), "xy")
    File.write!(Path.join(dir, "card.img"), "xyz")
    File.write!(Path.join(dir, ".hidden/secret.iso"), "x")
    File.write!(Path.join(dir, "notes.txt"), "x")
    File.write!(Path.join(dir, "empty.iso"), "")

    found = Burn.images(%Lepton.Ctx{env: %{"HOME" => dir}}, [{dir, 1}, {Path.join(dir, "Downloads"), 2}])
    names = Enum.map(found, &Path.basename(&1.path))
    assert Enum.sort(names) == ["NEW.ISO", "card.img", "old.iso"]
    assert List.last(names) == "old.iso"
    assert Enum.find(found, &(Path.basename(&1.path) == "card.img")).size == 3
  end

  test "writing: the image on the drive (nothing after it touched), checked, with progress" do
    dir = tmp_dir("burnwrite")
    src = Path.join(dir, "os.iso")
    dst = Path.join(dir, "drive")
    data = :crypto.strong_rand_bytes(9 * 1024 * 1024 + 123)
    File.write!(src, data)
    # (a "drive" bigger than the image, full of something else)
    File.write!(dst, :binary.copy(<<0xFF>>, 12 * 1024 * 1024))
    me = self()

    assert :ok = Burn.write_and_check(src, dst, &send(me, {:progress, &1}))
    written = File.read!(dst)
    assert byte_size(written) == 12 * 1024 * 1024
    assert binary_part(written, 0, byte_size(data)) == data
    assert binary_part(written, byte_size(data), 10) == :binary.copy(<<0xFF>>, 10)
    assert_received {:progress, {:writing, 0, _}}
    assert_received {:progress, {:writing, total, total}}
    assert_received {:progress, {:checking, ^total, ^total}}
  end

  test "a drive that can't be written, or is too small, is refused" do
    dir = tmp_dir("burnno")
    src = image(Path.join(dir, "os.iso"), 65_536, iso: true, table: true)
    drive = %{name: "sdz", path: Path.join(dir, "sdz"), size: 1 <<< 30, model: "Test", bus: :usb, mounts: [], blocked: nil}
    assert {:error, msg} = Burn.burn(src, %{drive | blocked: "Lepton's own disk"})
    assert msg =~ "Lepton's own disk"
    assert {:error, msg} = Burn.burn(src, %{drive | size: 1000})
    assert msg =~ "bigger than the drive"
  end

  test "the app on a terminal: image, drive (refusing the wrong ones), sure?, written and checked, eject" do
    home = tmp_dir("burnhome")
    File.mkdir_p!(Path.join(home, "Downloads"))
    iso = image(Path.join(home, "Downloads/test-os.iso"), 3 * 1024 * 1024, iso: true, table: true)
    stick = Path.join(home, "stick")
    File.write!(stick, :binary.copy(<<0>>, 8 * 1024 * 1024))
    drive = fn name, size, blocked -> %{name: name, path: stick, size: size, model: "Fake #{name}", bus: :usb, mounts: [], blocked: blocked} end
    drives = fn -> [drive.("sda", 1 <<< 34, "Lepton's own disk"), drive.("sdb", 1024, nil), drive.("sdc", 8 * 1024 * 1024, nil)] end

    {:ok, tty} = Lepton.TTY.start(backend: {Lepton.TTY.Capture, nil})
    ctx = %Lepton.Ctx{cwd: home, env: %{"HOME" => home, "TERM" => "xterm"}, tty: tty, stdin: tty, stdout: tty, stderr: tty}
    task = Task.async(fn -> Lepton.Burn.CLI.run(ctx, nil, drives: drives) end)

    shown = fn ->
      {_, agent} = :sys.get_state(tty).backend
      last = agent |> Lepton.TTY.Capture.output() |> String.split("\e[H\e[2J") |> List.last()
      Lepton.Screen.new(24, 100) |> Lepton.Screen.feed("\e[H\e[2J" <> last) |> Lepton.Screen.text()
    end

    key = fn k -> Lepton.TTY.input(tty, k) end

    assert eventually(fn -> shown.() =~ "1. Choose an image" and shown.() =~ "test-os.iso" end, 30)
    # (/ finds it by name too)
    key.("/")
    assert eventually(fn -> shown.() =~ "Image:" end, 30)
    for k <- String.graphemes("test-os"), do: key.(k)
    assert eventually(fn -> shown.() =~ "Downloads/test-os.iso" end, 30)
    key.("\r")
    assert eventually(fn -> shown.() =~ "2. Choose a drive" end, 30)
    s = shown.()
    assert s =~ "Fake sda" and s =~ "[Lepton's own disk]" and s =~ "[too small]"

    # the wrong ones are refused, with why
    key.("\r")
    assert eventually(fn -> shown.() =~ "sda can't be written: Lepton's own disk" end, 30)
    key.("j")
    key.("\r")
    assert eventually(fn -> shown.() =~ "sdb is too small" end, 30)
    key.("j")
    key.("\r")
    assert eventually(fn -> shown.() =~ "Everything on this drive will be erased" end, 30)

    key.("y")
    assert eventually(fn -> shown.() =~ "Done." end, 50)
    assert shown.() =~ "written and checked"
    data = File.read!(stick)
    assert binary_part(data, 0, 3 * 1024 * 1024) == File.read!(iso)
    assert byte_size(data) == 8 * 1024 * 1024

    key.("e")
    assert eventually(fn -> shown.() =~ "Ejected sdc" end, 30)
    key.("q")
    assert Task.await(task, 5000) == 0
  end

  test "burn needs a terminal" do
    assert {out, 2} = sh("burn 2>&1")
    assert out =~ "needs a terminal"
  end

end
