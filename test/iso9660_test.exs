defmodule Lepton.ISO9660Test do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.ISO9660

  # (the writer is the build's: host only)
  @moduletag :docs

  test "files read back from an ISO the build writes, without the kernel's driver (the Asahi kernel has none)" do
    dir = tmp_dir("iso9660")
    iso = Path.join(dir, "test.iso")
    big = :crypto.strong_rand_bytes(3 * 2048 + 77)
    # (enough names that a directory takes more than one sector)
    many = for i <- 1..60, do: {"/boot/many/a-rather-long-file-name-number-#{i}.txt", {:data, "file #{i}\n"}}

    files =
      [
        {"/.disk/info", {:data, "Lepton OS test aarch64\n"}},
        {"/boot/vmlinuz", {:data, big}},
        {"/boot/asahi.img", {:data, "asahi"}},
        {"/EFI/BOOT/BOOTAA64.EFI", {:data, "efi"}}
      ] ++ many

    LeptonBuild.ISO9660.write!(iso, files, :binary.copy(<<0>>, 4096))
    {:ok, read, close} = ISO9660.reader(iso)

    try do
      assert ISO9660.iso?(read)
      assert {:ok, _, 23} = ISO9660.locate(read, ".disk/info")
      # Rock Ridge names, as written (case and all)
      assert {:ok, _, 3} = ISO9660.locate(read, "EFI/BOOT/BOOTAA64.EFI")
      assert {:ok, _, 5} = ISO9660.locate(read, "boot/asahi.img")
      assert {:ok, _, 8} = ISO9660.locate(read, "boot/many/a-rather-long-file-name-number-60.txt")
      assert ISO9660.locate(read, "boot/nothing") == :error
      assert ISO9660.locate(read, "boot") == :error

      out = Path.join(dir, "out/vmlinuz")
      assert ISO9660.extract(read, "boot/vmlinuz", out) == :ok
      assert File.read!(out) == big
      assert {:error, _} = ISO9660.extract(read, "boot/asahi", Path.join(dir, "out/asahi"))
    after
      close.()
    end

    refute ISO9660.iso?(fn _, n -> :binary.copy(<<0>>, n) end)
  end
end
