defmodule Lepton.DDTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.DD

  test "sizes, as GNU dd reads them" do
    assert DD.size("512") == 512
    assert DD.size("4M") == 4 * 1024 * 1024
    assert DD.size("1KiB") == 1024
    assert DD.size("10kB") == 10_000
    assert DD.size("2x512") == 1024
    assert DD.size("3b") == 1536
    assert DD.size("1G") == 1_073_741_824
    assert DD.size("4X") == nil
    assert DD.size("abc") == nil
  end

  test "the summary line" do
    assert DD.copied(1_048_576, 1_000_000) == "1048576 bytes (1.0 MB, 1.0 MiB) copied, 1 s, 1.0 MB/s"
    assert DD.copied(512, 2000) == "512 bytes copied, 0.002 s, 256 kB/s"
    assert DD.copied(4096, 10_000) =~ ~r/^4096 bytes \(4\.1 kB, 4\.0 KiB\) copied, 0\.01 s, 410 kB\/s$/
  end

  test "a copy: blocks in and out, the file written", %{} do
    dir = tmp_dir("dd")
    assert {out, 0} = sh("dd if=/dev/zero of=z bs=1K count=4 2>&1", cwd: dir)
    assert out =~ ~r/\A4\+0 records in\n4\+0 records out\n4096 bytes \(4\.1 kB, 4\.0 KiB\) copied, [\d.]+ s, .+\/s\n\z/
    assert File.read!(Path.join(dir, "z")) == :binary.copy(<<0>>, 4096)

    # (standard input and output; skip and count in blocks; partial blocks)
    assert {"cde", 0} = sh("printf abcdefghij | dd bs=1 skip=2 count=3 2>/dev/null", cwd: dir)
    assert {out, 0} = sh("printf abcde | dd bs=2 2>&1 >/dev/null", cwd: dir)
    assert out =~ "2+1 records in\n2+1 records out\n5 bytes copied"
    assert {out, 0} = sh("printf abcdef | dd ibs=2 obs=3 2>&1 >/dev/null", cwd: dir)
    assert out =~ "3+0 records in\n2+0 records out\n"
    assert {"", 0} = sh("printf abc | dd of=/dev/null status=none 2>&1", cwd: dir)
    assert {"2+0 records in\n2+0 records out\n", 0} = sh("printf abcd | dd bs=2 of=/dev/null status=noxfer 2>&1", cwd: dir)
  end

  test "seek, notrunc, conv=sync, count_bytes" do
    dir = tmp_dir("dd2")
    f = Path.join(dir, "f")
    File.write!(f, "aaaaaaaa")
    assert {_, 0} = sh("printf XY | dd of=f bs=1 seek=2 conv=notrunc status=none", cwd: dir)
    assert File.read!(f) == "aaXYaaaa"
    # (without notrunc: cut where writing started, then written)
    assert {_, 0} = sh("printf XY | dd of=f bs=1 seek=2 status=none", cwd: dir)
    assert File.read!(f) == "aaXY"
    assert {_, 0} = sh("printf ab | dd of=g bs=4 conv=sync status=none", cwd: dir)
    assert File.read!(Path.join(dir, "g")) == "ab\0\0"
    assert {"abcde", 0} = sh("printf abcdefgh | dd bs=4 count=5 iflag=count_bytes status=none", cwd: dir)
    assert {_, 1} = sh("printf x | dd of=g conv=excl status=none 2>&1", cwd: dir)
    assert {_, 1} = sh("printf x | dd of=nothere conv=nocreat status=none 2>&1", cwd: dir)
  end

  test "errors: a missing file, a bad operand" do
    dir = tmp_dir("dd3")
    assert {out, 1} = sh("dd if=nothere of=x 2>&1", cwd: dir)
    assert out =~ "dd: failed to open 'nothere': No such file or directory"
    assert {out, 1} = sh("dd bs=0 2>&1", cwd: dir)
    assert out =~ "invalid number"
    assert {out, 1} = sh("dd foo 2>&1", cwd: dir)
    assert out =~ "unrecognized operand"
  end
end
