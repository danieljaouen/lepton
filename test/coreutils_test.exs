defmodule Lepton.CoreutilsTest do
  use ExUnit.Case
  import Lepton.TestHelpers
  import Bitwise

  setup do
    dir = tmp_dir("core")
    File.write!(Path.join(dir, "fruits.txt"), "banana\napple\ncherry\napple\n")
    File.write!(Path.join(dir, "nums.txt"), "10\n9\n100\n")
    File.mkdir_p!(Path.join(dir, "d/e"))
    File.write!(Path.join(dir, "d/e/deep.ex"), "defmodule Deep do\nend\n")
    {:ok, dir: dir}
  end

  test "ls, mkdir, touch, rm", %{dir: dir} do
    assert {out, 0} = sh("ls", cwd: dir)
    assert out == "d\nfruits.txt\nnums.txt\n"
    assert {"", 0} = sh("mkdir -p x/y/z && touch x/y/z/f", cwd: dir)
    assert File.exists?(Path.join(dir, "x/y/z/f"))
    assert {_, 1} = sh("rm x", cwd: dir)
    assert {"", 0} = sh("rm -r x", cwd: dir)
    refute File.exists?(Path.join(dir, "x"))
  end

  test "mktemp: a file (600) or folder (700) of its own, from a template, in -p DIR or $TMPDIR", %{dir: dir} do
    {path, 0} = sh("mktemp", env: %{"TMPDIR" => dir})
    path = String.trim(path)
    assert Path.dirname(path) == dir and Path.basename(path) =~ ~r/^tmp\.[A-Za-z0-9]{10}$/
    assert File.regular?(path) and Bitwise.band(File.stat!(path).mode, 0o777) == 0o600
    {d, 0} = sh("mktemp -d -p #{dir} work.XXXX")
    d = String.trim(d)
    assert File.dir?(d) and Path.basename(d) =~ ~r/^work\.[A-Za-z0-9]{4}$/ and Bitwise.band(File.stat!(d).mode, 0o777) == 0o700
    {rel, 0} = sh("mktemp sub/x.XXXXX", cwd: dir |> tap(&File.mkdir_p!(Path.join(&1, "sub"))))
    assert String.starts_with?(rel, "sub/x.") and File.exists?(Path.join(dir, String.trim(rel)))
    # each its own
    names = for _ <- 1..20, do: elem(sh("mktemp -p #{dir} n.XXX"), 0)
    assert length(Enum.uniq(names)) == 20
    assert {_, 1} = sh("mktemp a b")
    # with trap, the way scripts use it
    {out, 0} = sh("t=$(mktemp -p #{dir}); trap 'rm -f \"$t\"' EXIT; echo $t")
    refute File.exists?(String.trim(out))
  end

  test "cat, cp, mv", %{dir: dir} do
    assert {"banana\napple\ncherry\napple\n", 0} = sh("cat fruits.txt", cwd: dir)
    assert {"", 0} = sh("cp fruits.txt copy.txt && mv copy.txt moved.txt", cwd: dir)
    assert File.read!(Path.join(dir, "moved.txt")) =~ "cherry"
    assert {"", 0} = sh("cp -r d d2", cwd: dir)
    assert File.exists?(Path.join(dir, "d2/e/deep.ex"))
  end

  test "cp and mv copy in chunks, keep modes and links, and check for space first", %{dir: dir} do
    # Bigger than a chunk (8 MiB): the copy is whole, the mode kept.
    big = :crypto.strong_rand_bytes(20 * 1024 * 1024 + 123)
    File.write!(Path.join(dir, "big.bin"), big)
    File.chmod!(Path.join(dir, "big.bin"), 0o750)
    assert {"", 0} = sh("cp big.bin big2.bin", cwd: dir)
    assert File.read!(Path.join(dir, "big2.bin")) == big
    assert (File.stat!(Path.join(dir, "big2.bin")).mode &&& 0o777) == 0o750
    # Links: cp follows a link to a file; cp -r copies links as links.
    File.mkdir_p!(Path.join(dir, "t"))
    File.ln_s!("../fruits.txt", Path.join(dir, "t/l"))
    assert {"", 0} = sh("cp t/l plain.txt && cp -r t t2", cwd: dir)
    assert File.read!(Path.join(dir, "plain.txt")) =~ "cherry"
    assert File.read_link!(Path.join(dir, "t2/l")) == "../fruits.txt"
    assert {_, 1} = sh("cp t nodir", cwd: dir, stderr: StringIO.open("") |> elem(1))
    # Space: nothing fits in a full file system; the error says so. (Linux
    # only: the check reads /proc/mounts, which a Mac doesn't have.)
    if Lepton.Sys.mounts() != [], do: assert(Lepton.Copy.fits(dir, 1 <<< 62) == {:error, :enospc})
    assert Lepton.Copy.fits(dir, 1) == :ok
    assert Lepton.Copy.size(Path.join(dir, "t2")) == 0
    assert Lepton.Copy.size(dir) >= byte_size(big) * 2
  end

  test "grep", %{dir: dir} do
    assert {"apple\napple\n", 0} = sh("grep apple fruits.txt", cwd: dir)
    assert {"2\n", 0} = sh("grep -c apple fruits.txt", cwd: dir)
    assert {"2:apple\n4:apple\n", 0} = sh("grep -n app fruits.txt", cwd: dir)
    assert {"banana\ncherry\n", 0} = sh("grep -v apple fruits.txt", cwd: dir)
    assert {"BANANA\n", 0} = sh("echo BANANA | grep -i banana", cwd: dir)
    assert {_, 1} = sh("grep kiwi fruits.txt", cwd: dir)
    assert {out, 0} = sh("grep -r defmodule .", cwd: dir)
    assert out =~ "d/e/deep.ex:defmodule Deep do"
  end

  test "grep's basic regexes as GNU grep's (^ and $ only at the ends); binary files; sed on them too", %{dir: dir} do
    assert {"1\n", 0} = sh("printf 'a^b\\n' | grep -c 'a^b'", cwd: dir)
    assert {"1\n", 0} = sh("printf 'a$b\\n' | grep -c 'a$b'", cwd: dir)
    assert {"1\n", 0} = sh("printf 'ab\\n' | grep -c '^a'", cwd: dir)
    assert {"0\n", 1} = sh("printf 'a^b\\n' | grep -E -c 'a^b'", cwd: dir)
    assert {"1\n", 0} = sh("printf '(a)\\n' | grep -c '(a)'", cwd: dir)
    assert {"12\n3\n", 0} = sh("printf 'a12b3\\n' | grep -o '[0-9]\\+'", cwd: dir)

    # (a file that isn't text: a match is said, not printed; -a prints it; nothing breaks)
    File.write!(Path.join(dir, "blob.bin"), <<0xFF, 0xFE, "hello", 0, 1, "\n", "plain hello\n">>)
    assert {"Binary file blob.bin matches\n", 0} = sh("grep hello blob.bin", cwd: dir)
    assert {"2\n", 0} = sh("grep -c hello blob.bin", cwd: dir)
    assert {<<0xFF, 0xFE, "hello", 0, 1, "\n", "plain hello\n">>, 0} = sh("grep -a hello blob.bin", cwd: dir)
    assert {out, 0} = sh("grep -r hello .", cwd: dir)
    assert out =~ "Binary file ./blob.bin matches"
    assert {<<0xFF, 0xFE, "HI", 0, 1, "\n", "plain HI\n">>, 0} = sh("sed s/hello/HI/ blob.bin", cwd: dir)
  end

  test "grep context: -A, -B, -C, -NUM; -- between groups, - on context lines", %{dir: dir} do
    File.write!(Path.join(dir, "g.txt"), "1\n2\nhit a\n4\n5\n6\n7\nhit b\n9\nhit c\n11\n12\n")
    File.cp!(Path.join(dir, "g.txt"), Path.join(dir, "g2.txt"))
    assert {"hit a\n4\n--\nhit b\n9\nhit c\n11\n", 0} = sh("grep -A1 hit g.txt", cwd: dir)
    assert {"1-1\n2-2\n3:hit a\n--\n6-6\n7-7\n8:hit b\n9-9\n10:hit c\n", 0} = sh("grep -B2 -n hit g.txt", cwd: dir)
    assert {"2\nhit a\n4\n--\n7\nhit b\n9\nhit c\n11\n", 0} = sh("grep -C1 hit g.txt", cwd: dir)
    assert {"2\nhit a\n4\n--\n7\nhit b\n9\nhit c\n11\n", 0} = sh("grep --context=1 hit g.txt", cwd: dir)
    # (touching groups merge: no --)
    assert {"1\n2\nhit a\n4\n5\n6\n7\nhit b\n9\nhit c\n11\n12\n", 0} = sh("grep -2 hit g.txt", cwd: dir)
    assert {"g.txt:hit c\ng.txt-11\n--\ng2.txt:hit c\ng2.txt-11\n", 0} = sh("grep -A1 'hit c' g.txt g2.txt", cwd: dir)
    # (context is for printed lines: not for -c, -l, -o)
    assert {"3\n", 0} = sh("grep -C1 -c hit g.txt", cwd: dir)
    assert {"hit\nhit\nhit\n", 0} = sh("grep -o -A1 hit g.txt", cwd: dir)
  end

  test "grep -m: at most NUM matching lines from each file (and -c counts at most NUM)", %{dir: dir} do
    File.write!(Path.join(dir, "m.txt"), "a1\nb\na2\na3\n")
    File.cp!(Path.join(dir, "m.txt"), Path.join(dir, "m2.txt"))
    assert {"a1\n", 0} = sh("grep -m1 a m.txt", cwd: dir)
    assert {"1:a1\n3:a2\n", 0} = sh("grep -n -m 2 a m.txt", cwd: dir)
    assert {"a1\na2\n", 0} = sh("grep --max-count=2 a m.txt", cwd: dir)
    assert {"2\n", 0} = sh("grep -c -m2 a m.txt", cwd: dir)
    assert {"m.txt:a1\nm2.txt:a1\n", 0} = sh("grep -m1 a m.txt m2.txt", cwd: dir)
    # (context after the last one still printed)
    assert {"a1\nb\n", 0} = sh("grep -m1 -A1 a m.txt", cwd: dir)
    assert {"", 1} = sh("grep -m0 a m.txt", cwd: dir)
  end

  test "grep with colour enabled", %{dir: dir} do
    # Colour is on by default (unlike the other tests); matches are only
    # highlighted on a terminal, so piped output stays plain.
    assert {"BANANA\n", 0} = sh("echo BANANA | grep -i banana", cwd: dir, color: true)
    assert {"apple\napple\n", 0} = sh("grep apple fruits.txt | cat", cwd: dir, color: true)
    assert {"banana\ncherry\n", 0} = sh("grep -v apple fruits.txt", cwd: dir, color: true)
    assert {"1:banana\n", 0} = sh("grep -n ban fruits.txt", cwd: dir, color: true)
  end

  test "sort, uniq, head, tail, wc", %{dir: dir} do
    assert {"apple\napple\nbanana\ncherry\n", 0} = sh("sort fruits.txt", cwd: dir)
    assert {"      2 apple\n      1 banana\n      1 cherry\n", 0} = sh("sort fruits.txt | uniq -c", cwd: dir)
    assert {"100\n10\n9\n", 0} = sh("sort -rn nums.txt", cwd: dir)
    assert {"banana\napple\n", 0} = sh("head -n 2 fruits.txt", cwd: dir)
    assert {"apple\n", 0} = sh("tail -n 1 fruits.txt", cwd: dir)
    assert {"4\n", 0} = sh("wc -l < fruits.txt | tr -d ' '", cwd: dir)
  end

  test "an option that should be a number and isn't stops the command (exit 2), rather than using its first digits", %{dir: dir} do
    {:ok, err} = StringIO.open("")
    assert {"", 2} = sh("head -n 1x fruits.txt", cwd: dir, stderr: err)
    assert {_, "head: -n: not a number: \"1x\"\n"} = StringIO.contents(err)
    {:ok, err} = StringIO.open("")
    assert {"", 2} = sh("grep --max-count=2.5 a fruits.txt", cwd: dir, stderr: err)
    assert {_, "grep: --max-count: not a number: \"2.5\"\n"} = StringIO.contents(err)
    # whole numbers, signs and the -NUM shorthand as before
    assert {"banana\n", 0} = sh("head -n +1 fruits.txt", cwd: dir)
    assert {"banana\napple\n", 0} = sh("head -2 fruits.txt", cwd: dir)

    assert Lepton.Args.int(%{"n" => "-5"}, "n", 0) == -5
    assert Lepton.Args.int(%{}, "n", 7) == 7
    assert catch_throw(Lepton.Args.int(%{"n" => ""}, "n", 7)) == {:lepton_usage, "-n: not a number: \"\""}
    assert catch_throw(Lepton.Args.int(%{"#" => "5x"}, "#", 7)) == {:lepton_usage, "-NUM: not a number: \"5x\""}
    # decimals where a command takes them (watch -n 0.5)
    for {v, n} <- [{"0.5", 0.5}, {".5", 0.5}, {"5.", 5.0}, {"-.25", -0.25}, {"3", 3}, {"+2", 2}],
        do: assert(Lepton.Args.number(%{"n" => v}, "n", 1) == n)
    for v <- ["", ".", "1.2.3", "1e3", "x"], do: assert({:lepton_usage, _} = catch_throw(Lepton.Args.number(%{"n" => v}, "n", 1)))
  end

  test "binary and CRLF files byte for byte: head -c, tail -c, wc, lines keep their \\r", %{dir: dir} do
    # Random bytes hold "\r\n"s, which Erlang's file server read as "\n".
    bin = :binary.copy(<<0, 255, ?\r, ?\n, 0x1B, ?[, ?2, ?J, 7>>, 30_000)
    File.write!(Path.join(dir, "bin.dat"), bin)
    assert {" 270000 bin.dat\n", 0} = sh("wc -c bin.dat", cwd: dir)
    assert {" 270000\n", 0} = sh("wc -c < bin.dat", cwd: dir)
    assert {" 270000\n", 0} = sh("cat bin.dat | wc -c", cwd: dir)
    {out, 0} = sh("cat bin.dat", cwd: dir)
    assert out == bin
    {out, 0} = sh("sort bin.dat | wc -c", cwd: dir)
    # (sort ends the last line, as GNU sort does)
    assert out == " 270001\n"
    assert {"  30000   30001  270000 bin.dat\n", 0} = sh("wc bin.dat", cwd: dir)

    # head -c, tail -c: bytes, not lines (/dev/zero has no lines to end)
    {out, 0} = sh("head -c 12 bin.dat", cwd: dir)
    assert out == binary_part(bin, 0, 12)
    assert {" 300000\n", 0} = sh("head -c 300000 /dev/zero | wc -c", cwd: dir)
    assert {"abc", 0} = sh("printf abcdef | head -c 3", cwd: dir)
    assert {"ef", 0} = sh("printf abcdef | tail -c 2", cwd: dir)
    assert {"cdef", 0} = sh("printf abcdef | tail -c +3", cwd: dir)
    {out, 0} = sh("tail -c 5 bin.dat", cwd: dir)
    assert out == binary_part(bin, byte_size(bin) - 5, 5)

    # CRLF text: lines read from a file keep their \r.
    File.write!(Path.join(dir, "dos.txt"), "a\r\nb\r\n")
    assert {"a\r\n", 0} = sh("head -n 1 dos.txt", cwd: dir)
    assert {"b\r\n", 0} = sh("grep b < dos.txt", cwd: dir)
    assert {"     1\ta\r\n     2\tb\r\n", 0} = sh("cat -n dos.txt", cwd: dir)
  end

  test "a line longer than a pipe's buffer: the reader waits for its end, the writer goes on" do
    {:ok, p} = Lepton.Pipe.open(1)
    data = :binary.copy("x", 300_000) <> "\n"
    spawn(fn -> IO.binwrite(p, data); Lepton.Pipe.close_write(p) end)
    assert IO.binread(p, :line) == data
    assert {" 400000\n", 0} = sh("head -c 400000 /dev/zero | wc -c")
  end

  test "the file reader: lines, bytes, position, close" do
    path = Path.join(tmp_dir("reader"), "f")
    File.write!(path, "one\r\ntwo\nthree")
    {:ok, dev} = Lepton.FileReader.open(path)
    assert IO.binread(dev, :line) == "one\r\n"
    assert IO.binread(dev, 2) == "tw"
    assert :file.position(dev, :cur) == {:ok, 7}
    assert IO.binread(dev, :line) == "o\n"
    assert IO.binread(dev, :line) == "three"
    assert IO.binread(dev, :line) == :eof
    assert {:ok, 0} = :file.position(dev, :bof)
    assert IO.binread(dev, :eof) == "one\r\ntwo\nthree"
    assert :ok = File.close(dev)
    refute Process.alive?(dev)
    assert {:error, :enoent} = Lepton.FileReader.open(path <> ".missing")
  end

  test "cut, tr, sed, awk", %{dir: dir} do
    assert {"b\n", 0} = sh("echo a:b:c | cut -d : -f 2", cwd: dir)
    assert {"HELLO\n", 0} = sh("echo hello | tr a-z A-Z", cwd: dir)
    assert {"hexxo worxd\n", 0} = sh("echo hello world | sed s/l/x/g", cwd: dir)
    assert {"world hello\n", 0} = sh("echo hello world | awk '{print $2, $1}'", cwd: dir)
    assert {"apple\napple\n", 0} = sh("awk '/app/' fruits.txt", cwd: dir)
  end

  test "sed scripts as GNU sed reads them: ; inside s///, several -e, BRE by default, -E, \\n, \\&, s///N, y", %{dir: dir} do
    sed = fn script, input -> sh("printf '#{input}' | sed #{script}", cwd: dir) end
    assert {"X\n", 0} = sed.(~S"'s/a;b/X/'", "a;b\\n")
    assert {"c\n", 0} = sed.(~S"'/a;b/d'", "a;b\\nc\\n")
    assert {"12\n", 0} = sed.(~S"-e 's/a/1/' -e 's/b/2/'", "ab\\n")
    assert {"A\n", 0} = sed.(~S"-ne 's/a/A/p'", "a\\nb\\n")
    assert {"2\n", 0} = sed.(~S"-e 1d -e '$d'", "1\\n2\\n3\\n")
    # (basic regexes: | + ? ( ) { } are themselves, \| \+ \? \( \) \{ \} the operators)
    assert {"X\n", 0} = sed.(~S"'s/a|b/X/'", "a|b\\n")
    assert {"XX\n", 0} = sed.(~S"'s/a\|b/X/g'", "ab\\n")
    assert {"Xaa\n", 0} = sed.(~S"'s/a+/X/'", "a+aa\\n")
    assert {"Xa\n", 0} = sed.(~S"'s/a\{2\}/X/'", "aaa\\n")
    assert {"ba\n", 0} = sed.(~S"'s/\(a\)\(b\)/\2\1/'", "ab\\n")
    assert {"[(a)]\n", 0} = sed.(~S"'s/(a)/[&]/'", "(a)\\n")
    assert {"aNbN\n", 0} = sed.(~S"'s/[[:digit:]]\+/N/g'", "a1b22\\n")
    # (-E, -r: extended)
    assert {"XX\n", 0} = sed.(~S"-E 's/a|b/X/g'", "ab\\n")
    assert {"ba\n", 0} = sed.(~S"-r 's/(a)(b)/\2\1/'", "ab\\n")
    # (replacements: \n \t, \& and an escaped delimiter; the Nth match)
    assert {"1\n2\n", 0} = sed.(~S"'s/x/1\n2/'", "x\\n")
    assert {"&lit\n", 0} = sed.(~S"'s/x/\&lit/'", "x\\n")
    assert {"a|b|c\n", 0} = sed.(~S"'s/\//|/g'", "a/b/c\\n")
    assert {"/opt/bin\n", 0} = sed.(~S"'s|/usr|/opt|'", "/usr/bin\\n")
    assert {"fo0 boo\n", 0} = sed.(~S"'s/o/0/2'", "foo boo\\n")
    assert {"THE other THE\n", 0} = sed.(~S"'s/\<the\>/THE/g'", "the other the\\n")
    # (in a basic regex, ^ and $ anchor only at its ends: a^b and a$b are text)
    assert {"X X\n", 0} = sed.(~S"'s/a^b/X/;s/a\$b/X/'", "a^b a$b\\n")
    assert {"xxyyzz\n", 0} = sed.(~S"y/abc/xyz/", "aabbcc\\n")
    # (in a basic regex, ^ and $ anchor only at its ends: in a^b and a$b they're text)
    assert {"X X\n", 0} = sed.(~S"'s/a^b/X/;s/a$b/X/'", "a^b a$b\\n")
    assert {_, 1} = sed.(~S"'k' 2>&1", "a\\n")
  end

  test "sed a, i and c; options after the script", %{dir: dir} do
    sed = fn script, input -> sh("printf '#{input}' | sed #{script}", cwd: dir) end
    assert {"1\n2\nafter two\n3\n", 0} = sed.(~S"'2a after two'", "1\\n2\\n3\\n")
    assert {"1\nbefore two\n2\n3\n", 0} = sed.(~S"'2i before two'", "1\\n2\\n3\\n")
    assert {"1\nchanged\n3\n", 0} = sed.(~S"'2c changed'", "1\\n2\\n3\\n")
    # (the text runs to the line's end, ; and all; a\ and continued lines)
    assert {"1\n2\nthe end; really\n", 0} = sed.(~S"'$a the end; really'", "1\\n2\\n")
    File.write!(Path.join(dir, "two-lines.sed"), "1a\\\nfirst\\\nsecond\n")
    assert {"x\nfirst\nsecond\ny\n", 0} = sed.("-f two-lines.sed", "x\\ny\\n")
    assert {"x\n   indented\n", 0} = sed.(~S"'1a\   indented'", "x\\n")
    # (c over a range: the text once, at its end; a's text even with -n)
    assert {"a\ngone\nd\n", 0} = sed.(~S"'/b/,/c/c gone'", "a\\nb\\nc\\nd\\n")
    assert {"shown\n", 0} = sed.(~S"-n '2a shown'", "1\\n2\\n")
    assert {"top\nX\n", 0} = sed.(~S"-e '1i top' -e 's/x/X/'", "x\\n")
    assert {"2\n", 0} = sed.(~S"'1d;1a never'", "1\\n2\\n")
    assert {_, 1} = sed.(~S"a 2>&1", "x\\n")

    File.write!(Path.join(dir, "edit-me"), "abc\n")
    assert {"", 0} = sh("sed s/b/B/ -i edit-me", cwd: dir)
    assert File.read!(Path.join(dir, "edit-me")) == "aBc\n"
    assert {"x\n", 0} = sed.(~S"p -n", "x\\n")
  end

  test "sed blocks ADDR{...} (nested, with !), n, N and =", %{dir: dir} do
    sed = fn script, input -> sh("printf '#{input}' | sed #{script}", cwd: dir) end
    five = "1\\n2\\n3\\n4\\n5\\n"
    assert {"1\n>2\n>4\n5\n", 0} = sed.(~S"'/2/,/4/{s/^/>/;/3/d}'", five)
    assert {"2\n2\n", 0} = sed.(~S"-n '/2/{p;p}'", five)
    assert {"1!\n2\n3\n4\n5!\n", 0} = sed.(~S"'2,4!{s/$/!/}'", five)
    assert {"1\n2\n3three\n4\n5\n", 0} = sed.(~S"'/3/{/3/{s/$/three/}}'", five)
    assert {"a\na\na\nb\nb\nb\n", 0} = sed.(~S"'{p};{p}'", "a\\nb\\n")
    # n: the line printed, the next in its place; N: the next added; =: the line's number
    assert {"1\n2 (after 1)\n3\n4\n5\n", 0} = sed.(~S"'/1/{n;s/$/ (after 1)/}'", five)
    assert {"1\n3\n5\n", 0} = sed.(~S"'n;d'", five)
    assert {"1+2\n3+4\n5\n", 0} = sed.(~S"'$!N;s/\n/+/'", five)
    assert {"a b\n", 0} = sed.(~S"'/a/{N;s/\n/ /;}'", "a\\nb\\n")
    assert {"5\n", 0} = sed.(~S"-n '$='", five)
    assert {"1\na\n2\nb\n", 0} = sed.(~S"'='", "a\\nb\\n")
    # (a script file: a block over lines, with a\ inside)
    File.write!(Path.join(dir, "block.sed"), "/^- x/{\nn\na\\\n- added\n}\n")
    assert {"- x\n  more\n- added\n- end\n", 0} = sed.("-f block.sed", "- x\\n  more\\n- end\\n")
    assert {out, 1} = sed.(~S"'{p' 2>&1", "a\\n")
    assert out =~ "unmatched `{'"
    assert {out, 1} = sed.(~S"'p}' 2>&1", "a\\n")
    assert out =~ "unexpected `}'"
    # r FILE: its contents after the line (in a block, too); none when it can't be read
    File.write!(Path.join(dir, "extra.txt"), "- one\n- two\n")
    assert {"a\n- one\n- two\nb\n", 0} = sed.(~S"'/a/r extra.txt'", "a\\nb\\n")
    File.write!(Path.join(dir, "read.sed"), "/a/{\nr extra.txt\n}\n")
    assert {"a\n- one\n- two\nb\n", 0} = sed.("-f read.sed", "a\\nb\\n")
    assert {"a\nb\n", 0} = sed.(~S"'1r nothere'", "a\\nb\\n")
  end

  test "sed addresses: ranges (N,M  /a/,/b/  N,$  /a/,+N  0,/a/) and !", %{dir: dir} do
    File.write!(Path.join(dir, "six"), "a\nb\nc\nd\ne\nf\n")
    sed = fn script -> sh("sed #{script} six", cwd: dir) end
    assert {"a\nb\nc\n", 0} = sed.("-n 1,3p")
    assert {"d\ne\nf\n", 0} = sed.("-n '4,$p'")
    assert {"a\ne\nf\n", 0} = sed.("2,4d")
    assert {"c\nd\ne\n", 0} = sed.("-n /c/,/e/p")
    assert {"b\nc\n", 0} = sed.("-n /b/,+1p")
    # (the end regex is looked for from the next line; 0,/re/ from the first)
    assert {"a\nb\nc\nd\ne\nf\n", 0} = sed.("-n 1,/a/p")
    assert {"a\n", 0} = sed.("-n 0,/a/p")
    assert {"c\n", 0} = sed.("'3!d'")
    assert {"a\ne\nf\n", 0} = sed.("-n '2,4!p'")
    # (an end before the start: just the start line)
    assert {"a\nb\nc\nd\nf\n", 0} = sed.("5,2d")
    assert {"a\nX\nX\nd\ne\nf\n", 0} = sed.("2,3s/./X/")
    assert {"b\nd\ne\n", 0} = sed.("-n '2p;4,5p'")
    # (a range runs again when its start matches again)
    assert {"a\nb\na\nd\ne\n", 0} = sh("printf 'a\\nb\\nx\\na\\nd\\ne\\n' | sed /x/,+0d | sed -n /a/,/[be]/p", cwd: dir)
  end

  test "find and tree", %{dir: dir} do
    assert {"./d/e/deep.ex\n", 0} = sh("find . -name '*.ex'", cwd: dir)
    # -user and -group: by name or number; nothing of a user who owns none.
    me = File.lstat!(dir).uid
    {all, 0} = sh("find .", cwd: dir)
    assert {^all, 0} = sh("find . -user #{me}", cwd: dir)
    assert {^all, 0} = sh("find . -xdev -group #{File.lstat!(dir).gid}", cwd: dir)
    if me != 0, do: assert({"", 0} = sh("find . -user root", cwd: dir))
    # Something it doesn't know is an error, not a reason to list everything.
    assert {"", 1} = sh("find . -newer x", cwd: dir)

    # -print0 and xargs -0: names with spaces stay whole.
    sp = Path.join(dir, "sp")
    File.mkdir_p!(sp)
    for n <- ["two words.txt", "plain.txt"], do: File.write!(Path.join(sp, n), "x")
    assert {out, 0} = sh("find sp -type f -print0", cwd: dir)
    assert out == "sp/plain.txt\0sp/two words.txt\0"
    assert {"2\n", 0} = sh("find sp -type f -print0 | xargs -0 -n 1 echo | wc -l | tr -d ' '", cwd: dir)
    assert {"sp/two words.txt\n", 0} = sh("find sp -name 'two*' -print0 | xargs -0 ls", cwd: dir)
    # Without -0: blanks split, quotes and a backslash keep one together; -I: once a line.
    assert {"a\nmy file\nit s\n", 0} = sh(~S<printf 'a "my file" it\\ s' | xargs -n 1 echo>, cwd: dir)
    assert {"<one two>\n<three>\n", 0} = sh("printf 'one two\\nthree\\n' | xargs -I @ echo '<@>'", cwd: dir)
    assert {"", 1} = sh("find . -user nosuchuser", cwd: dir)
    assert {out, 0} = sh("tree d", cwd: dir)
    assert out =~ "└── deep.ex"
  end

  test "shasum: the algorithms (FIPS 180's \"abc\"), --tag, -b, -c and its statuses" do
    dir = tmp_dir("shasum")
    File.write!(Path.join(dir, "abc"), "abc")
    assert {"a9993e364706816aba3e25717850c26c9cd0d89d  abc\n", 0} = sh("shasum abc", cwd: dir)
    assert {"23097d223405d8228642a477bda255b32aadbce4bda0b3f7e36c9da7  abc\n", 0} = sh("shasum -a 224 abc", cwd: dir)
    assert {"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad *abc\n", 0} = sh("shasum -a 256 -b abc", cwd: dir)
    assert {"SHA512/256 (abc) = 53048e2681941ef99b2e29b76b4c7dabe4c2d0c634fc6d46e0e2f13107e7af23\n", 0} = sh("shasum -a 512256 --tag abc", cwd: dir)
    {out, 0} = sh("printf abc | shasum -a 384", cwd: dir)
    assert out =~ ~r/^cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7  -$/m
    {_, 0} = sh("shasum -a 256 abc > sums; shasum --tag -a 512 abc >> sums", cwd: dir)
    assert {"abc: OK\nabc: OK\n", 0} = sh("shasum -c sums", cwd: dir)
    File.write!(Path.join(dir, "abc"), "abd")
    assert {"abc: FAILED\nabc: FAILED\n", 1} = sh("shasum -c sums", cwd: dir)
    assert {"", 1} = sh("shasum -c -s sums", cwd: dir)
    assert {_, 2} = sh("shasum -a 999 abc", cwd: dir)
  end

  test "printf, seq, test, expr, basename" do
    assert {"x=  5|", 0} = sh("printf 'x=%3d|' 5")
    assert {"1\n2\n3\n", 0} = sh("seq 3")
    assert {"", 0} = sh("test -d /")
    assert {"7\n", 0} = sh("expr 3 + 4")
    assert {"file.txt\n", 0} = sh("basename /a/b/file.txt")
  end

  test "checksums of a large file (read a piece at a time), wc -c and stat -c", %{dir: dir} do
    data = :binary.copy("0123456789abcde\n", 200_000)
    File.write!(Path.join(dir, "big"), data)
    hex = fn algo -> Base.encode16(:crypto.hash(algo, data), case: :lower) end
    for {cmd, algo} <- [{"md5sum", :md5}, {"sha1sum", :sha}, {"sha256sum", :sha256}, {"sha512sum", :sha512}, {"shasum -a 256", :sha256}] do
      assert {out, 0} = sh("#{cmd} big", cwd: dir)
      assert out == hex.(algo) <> "  big\n"
    end

    assert {out, 0} = sh("cat big | sha256sum", cwd: dir)
    assert out == hex.(:sha256) <> "  -\n"
    assert {"big: OK\n", 0} = sh("sha256sum big > sums; shasum -c sums", cwd: dir)
    assert {"", 1} = sh("sha256sum d 2>/dev/null", cwd: dir)
    assert {"", 1} = sh("sha256sum missing 2>/dev/null", cwd: dir)

    assert {"3200000 big\n", 0} = sh("wc -c big", cwd: dir)
    assert {"3200000\n", 0} = sh("wc -c < big", cwd: dir)
    assert {"3200000 big regular file 100%\n", 0} = sh("stat -c '%s %n %F 100%%' big", cwd: dir)
    File.chmod!(Path.join(dir, "big"), 0o640)
    assert {"640 -rw-r-----\n", 0} = sh("stat -c '%a %A' big", cwd: dir)
    File.ln_s!("big", Path.join(dir, "link"))
    assert {"symbolic link\nregular file\n", 0} = sh("stat -c %F link; stat -L -c %F link", cwd: dir)
  end

  test "checksums and base64" do
    assert {"5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03  -\n", 0} = sh("echo hello | sha256sum")
    assert {"aGVsbG8K\n", 0} = sh("echo hello | base64")
    assert {"hello\n", 0} = sh("echo aGVsbG8K | base64 -d")
  end

  test "diff and xargs", %{dir: dir} do
    File.write!(Path.join(dir, "a"), "1\n2\n3\n")
    File.write!(Path.join(dir, "b"), "1\nTWO\n3\n")
    assert {out, 1} = sh("diff a b", cwd: dir)
    assert out =~ "-2\n+TWO"
    assert {"", 0} = sh("diff a a", cwd: dir)
    assert {"a b c\n", 0} = sh("printf 'a\\nb\\nc\\n' | xargs echo", cwd: dir)
  end

  test "process table and kill" do
    {pid, beam} = Lepton.Proc.spawn("sleeper", fn _ -> Process.sleep(:infinity) end)
    ref = Process.monitor(beam)
    assert {out, 0} = sh("ps")
    assert out =~ "sleeper"
    assert {"", 0} = sh("kill -9 #{pid}")
    # (a slow VM can take more than a second to say so)
    assert_receive {:DOWN, ^ref, :process, _, :killed}, 5000
  end

  test "who: the login sessions (console, SSH with its address), -q, -H, -b, am i" do
    login = fn user, line, from ->
      me = self()
      {pid, beam} = Lepton.Proc.spawn("-lsh", fn pid -> send(me, {:up, pid}); Process.sleep(:infinity) end)
      assert_receive {:up, ^pid}
      :ok = Lepton.Proc.login(pid, user, line, from)
      {pid, beam}
    end

    {alice, a_beam} = login.("alicew", "ttyAMA0", nil)
    {bob, b_beam} = login.("bobw", "pts/7", "203.0.113.9")
    on_exit(fn -> Process.exit(a_beam, :kill); Process.exit(b_beam, :kill) end)

    assert {out, 0} = sh("who")
    assert out =~ ~r/^alicew\s+ttyAMA0\s+\d{4}-\d\d-\d\d \d\d:\d\d$/m
    assert out =~ ~r/^bobw\s+pts\/7\s+\d{4}-\d\d-\d\d \d\d:\d\d \(203\.0\.113\.9\)$/m
    assert {out, 0} = sh("who -q")
    assert out =~ ~r/alicew.*bobw/ and out =~ ~r/^# users=\d+$/m
    assert {out, 0} = sh("who -H -b")
    assert out =~ ~r/^NAME\s+LINE\s+TIME\s+COMMENT$/m and out =~ ~r/^\s+system boot\s+\d{4}-/m
    assert {"who: usage: " <> _, 2} = sh("who you there 2>&1")

    # who am i: the login this command runs under (here, a process of bob's)
    me = self()
    Lepton.Proc.spawn("lsh", [ppid: bob], fn _ -> send(me, {:who, sh("who am i")}) end)
    assert_receive {:who, {out, 0}}, 5000
    assert out =~ "bobw" and not (out =~ "alicew")
    assert Enum.any?(Lepton.Proc.logins(), &(&1.pid == alice))

    # Each SSH terminal its own pts number, freed when its session ends.
    owner = spawn(fn -> Process.sleep(:infinity) end)
    n = Lepton.Proc.reserve_pts(owner)
    assert Lepton.Proc.reserve_pts(owner) == n + 1
    Process.exit(owner, :kill)
    other = spawn(fn -> Process.sleep(:infinity) end)
    # (the table hears of the exit by a monitor: give it a moment)
    Process.sleep(100)
    assert Lepton.Proc.reserve_pts(other) == n
    Process.exit(other, :kill)
  end

  test "Linux processes: read from /proc; who may signal which" do
    proc = tmp_dir("proc")
    entry = fn pid, stat, cmdline, uid ->
      dir = Path.join(proc, to_string(pid))
      File.mkdir_p!(dir)
      File.write!(Path.join(dir, "stat"), stat)
      File.write!(Path.join(dir, "cmdline"), cmdline)
      File.write!(Path.join(dir, "status"), "Name:\tx\nUid:\t#{uid}\t#{uid}\t#{uid}\t#{uid}\n")
    end

    entry.(287, "287 (speakersafetyd) S 1 287 287 0 -1 4194560\n", "/usr/libexec/lepton/speakersafetyd\0-c\0/usr/share/speakersafetyd/\0", 0)
    # (a name with spaces and parentheses; a kernel thread has no command line)
    entry.(31, "31 (a (b) c) R 2 0 0 0\n", "", 0)
    entry.(1058, "1058 (firefox) S 1 1058 1058 0\n", "/apps/firefox/firefox\0", 1000)
    File.mkdir_p!(Path.join(proc, "self"))

    assert [%{pid: 31, comm: "a (b) c", cmd: "[a (b) c]", state: "R", ppid: 2}, ssd, ff] = Lepton.Sys.os_processes(proc)
    assert ssd == %{pid: 287, ppid: 1, state: "S", uid: 0, comm: "speakersafetyd", cmd: "/usr/libexec/lepton/speakersafetyd -c /usr/share/speakersafetyd/"}
    assert ff.uid == 1000

    allowed? = &Lepton.Sys.os_signal_allowed?(&1, &2, [1, 98])
    # Root: any process but Lepton's own and kernel threads; a user: theirs.
    assert allowed?.(ssd, 0)
    refute allowed?.(ssd, 1000)
    assert allowed?.(ff, 1000)
    refute allowed?.(ff, 1001)
    refute allowed?.(%{ssd | pid: 98}, 0)
    refute allowed?.(Lepton.Sys.os_process(31, proc), 0)
  end

  test "ps -e lists Linux processes as kPID; pgrep finds them; kill kPID ends them" do
    if File.exists?("/bin/busybox") and File.dir?("/proc/self") do
      # (a length no other sleep has, and short: one left behind ends soon)
      n = "30.#{rem(System.unique_integer([:positive]), 1_000_000)}"
      port = Port.open({:spawn_executable, "/bin/busybox"}, [:binary, :exit_status, args: ["sleep", n]])
      {:os_pid, os_pid} = Port.info(port, :os_pid)
      on_exit(fn -> Lepton.Sys.shim("kill", ["-KILL", to_string(os_pid)]) end)

      assert {out, 0} = sh("ps -e")
      assert out =~ ~r/k#{os_pid} +k\d+ .* sleep #{Regex.escape(n)}\n/
      assert sh("pgrep 'sleep #{n}'") == {"k#{os_pid}\n", 0}
      assert {"", 0} = sh("kill k#{os_pid}")
      assert_receive {^port, {:exit_status, _}}, 2000
      assert {"", 1} = sh("kill k#{os_pid}")
      # (Lepton itself: never)
      assert {"", 1} = sh("kill k1")
    end
  end

  test "help lists commands from every set" do
    {out, 0} = sh("help")
    for c <- ~w(ls grep git gh le tmux iex lepton-test www), do: assert(out =~ c, "missing #{c}")
  end
end
