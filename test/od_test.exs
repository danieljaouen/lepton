defmodule Lepton.ODTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  # (the expected outputs are GNU od's)
  setup do
    dir = tmp_dir("od")
    File.write!(Path.join(dir, "in"), "hello, world\n\0\x01\x7f\xff tab\there\n")
    File.write!(Path.join(dir, "zeros"), :binary.copy(<<0>>, 64))
    %{dir: dir}
  end

  test "the default (octal shorts), -c, -t x1, -b, -x, -d, -t d1, -t u4, -t a", %{dir: dir} do
    od = fn args -> sh("od #{args}", cwd: dir) end

    assert {"0000000 062550 066154 026157 073440 071157 062154 000012 077401\n0000020 020377 060564 004542 062550 062562 000012\n0000033\n", 0} = od.("in")
    assert {"0000000   h   e   l   l   o   ,       w   o   r   l   d  \\n  \\0 001 177\n0000020 377       t   a   b  \\t   h   e   r   e  \\n\n0000033\n", 0} = od.("-c in")
    assert {"0000000 68 65 6c 6c 6f 2c 20 77 6f 72 6c 64 0a 00 01 7f\n0000020 ff 20 74 61 62 09 68 65 72 65 0a\n0000033\n", 0} = od.("-t x1 in")
    assert {"0000000 150 145 154 154 157 054 040 167 157 162 154 144 012 000 001 177\n0000020 377 040 164 141 142 011 150 145 162 145 012\n0000033\n", 0} = od.("-b in")
    assert {"0000000 6568 6c6c 2c6f 7720 726f 646c 000a 7f01\n0000020 20ff 6174 0962 6568 6572 000a\n0000033\n", 0} = od.("-x in")
    assert {"0000000 25960 27756 11375 30496 29295 25708    10 32513\n0000020  8447 24948  2402 25960 25970    10\n0000033\n", 0} = od.("-d in")
    assert {out, 0} = od.("-t d1 in")
    assert out =~ "0000020   -1   32  116"
    assert {"0000000 1819043176 1998597231 1684828783 2130771978\n0000016 1635000575 1701316962     681330\n0000027\n", 0} = od.("-A d -t u4 in")
    assert {"0000000   h   e   l   l   o   ,  sp   w   o   r   l   d  nl nul soh del\n0000020 del  sp   t   a   b  ht   h   e   r   e  nl\n0000033\n", 0} = od.("-t a in")
  end

  test "several types line up; z; -A; -j, -N, -w; repeated lines as *, -v", %{dir: dir} do
    od = fn args -> sh("od #{args}", cwd: dir) end
    assert {out, 0} = od.("-c -t x1 -N 4 in")
    assert out == "0000000   h   e   l   l\n         68  65  6c  6c\n0000004\n"
    assert {out, 0} = od.("-A x -t x1z in")
    assert out =~ "000000 68 65 6c 6c 6f 2c 20 77 6f 72 6c 64 0a 00 01 7f  >hello, world....<\n"
    assert out =~ "000010 ff 20 74 61 62 09 68 65 72 65 0a                 >. tab.here.<\n00001b\n"
    assert {"0000007   w   o   r   l   d\n0000014\n", 0} = od.("-j 7 -N 5 -c in")
    assert {"0000000 68 65 6c 6c 6f 2c 20 77\n" <> _, 0} = od.("-w8 -t x1 in")
    assert {"0000000 000000 000000 000000 000000 000000 000000 000000 000000\n*\n0000100\n", 0} = od.("zeros")
    assert {out, 0} = od.("-v -A n -t x2 zeros")
    assert out == String.duplicate(" 0000 0000 0000 0000 0000 0000 0000 0000\n", 4)
    assert {"0000000 141 142\n0000002\n", 0} = sh("printf ab | od -b", cwd: dir)
  end

  test "errors" do
    assert {_, 1} = sh("od -t q 2>&1 < /dev/null")
    assert {out, 1} = sh("od nothere 2>&1")
    assert out =~ "nothere"
  end
end
