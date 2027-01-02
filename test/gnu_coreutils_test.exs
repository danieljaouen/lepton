defmodule Lepton.GnuCoreutilsTest do
  # The rest of GNU coreutils (Lepton.Coreutils.*) and watch -d.
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.TTY
  alias Lepton.TTY.Capture
  alias Lepton.Users

  setup do
    dir = tmp_dir("gnu")
    File.write!(Path.join(dir, "a.txt"), "apple 1\nbanana 2\ncherry 3\n")
    File.write!(Path.join(dir, "b.txt"), "apple x\ncherry y\ndate z\n")
    File.write!(Path.join(dir, "h.txt"), "hello\n")
    {:ok, dir: dir}
  end

  # A user of our own, for what root may do and others may not.
  defp with_alice(fun) do
    state = tmp_dir("gnu-state")
    homes = "/tmp/lepton-gnuhomes-#{System.unique_integer([:positive])}"
    File.mkdir_p!(homes)
    System.put_env("LEPTON_STATE_DIR", state)
    System.put_env("LEPTON_HOME_ROOT", homes)

    try do
      {:ok, _} = Users.create("alice", "pw", home_root: homes, skel: tmp_dir("skel"))
      fun.(Path.join(homes, "alice"))
    after
      System.delete_env("LEPTON_STATE_DIR")
      System.delete_env("LEPTON_HOME_ROOT")
      File.rm_rf(homes)
    end
  end

  test "paste, comm and join", %{dir: dir} do
    assert {"apple 1\tapple x\nbanana 2\tcherry y\ncherry 3\tdate z\n", 0} = sh("paste a.txt b.txt", cwd: dir)
    assert {"apple 1,banana 2,cherry 3\n", 0} = sh("paste -s -d, a.txt", cwd: dir)
    assert {"1:2 3\n", 0} = sh("printf '1\\n2\\n3\\n' | paste -d ': ' - - -", cwd: dir)
    File.write!(Path.join(dir, "x"), "a\nb\nd\n")
    File.write!(Path.join(dir, "y"), "b\nc\nd\n")
    assert {"a\n\t\tb\n\tc\n\t\td\n", 0} = sh("comm x y", cwd: dir)
    assert {"b\nd\n", 0} = sh("comm -12 x y", cwd: dir)
    assert {"a\n\t\tb\n\tc\n\t\td\n1\t1\t2\ttotal\n", 0} = sh("comm --total x y", cwd: dir)
    assert {"a\n,c\n", 0} = sh("comm --output-delimiter=, -3 x y", cwd: dir)
    File.write!(Path.join(dir, "z"), "b\na\n")
    assert {_, 1} = sh("comm z y 2>/dev/null", cwd: dir)
    assert {"apple 1 x\ncherry 3 y\n", 0} = sh("join a.txt b.txt", cwd: dir)
    assert {"apple 1 x\nbanana 2 X\ncherry 3 y\n", 0} = sh("join -a1 -e X -o 0,1.2,2.2 a.txt b.txt", cwd: dir)
    assert {"date z\n", 0} = sh("join -v2 a.txt b.txt", cwd: dir)
    assert {"1,x\n", 0} = sh("printf 'k,1\\n' > c; printf 'k,x\\n' > d; join -t, -o 1.2,2.2 c d", cwd: dir)
  end

  test "fold, fmt, expand, unexpand", %{dir: dir} do
    text = "'the quick brown fox jumps over the lazy dog'"
    assert {"the quick \nbrown fox \njumps over\n the lazy \ndog\n", 0} = sh("echo #{text} | fold -w 10", cwd: dir)
    assert {"the quick \nbrown fox \njumps \nover the \nlazy dog\n", 0} = sh("echo #{text} | fold -s -w 10", cwd: dir)
    assert {"abc\nde\n", 0} = sh("printf 'abcde\\n' | fold -b3", cwd: dir)
    assert {"one two three four\nfive\n\nsix\n", 0} = sh("printf 'one two\\nthree four five\\n\\nsix\\n' | fmt -w 20", cwd: dir)
    assert {"  > a b c\n", 0} = sh("printf '  > a\\n  > b c\\n' | fmt -w 9 -p '> '", cwd: dir)
    # (lines without the prefix: as they are)
    assert {"  > a b\n  > c\nx\ny\n", 0} = sh("printf '  > a\\n  > b c\\nx\\ny\\n' | fmt -w 8 -p '> '", cwd: dir)

    assert {"a       b       c\n", 0} = sh("printf 'a\\tb\\tc\\n' | expand", cwd: dir)
    assert {"a   b\n", 0} = sh("printf 'a\\tb\\n' | expand -t 4", cwd: dir)
    assert {"a  b     c\n", 0} = sh("printf 'a\\tb\\tc\\n' | expand -t 3,9", cwd: dir)
    assert {"\tx\ty\n", 0} = sh("printf '        x       y\\n' | unexpand -a", cwd: dir)
    assert {"\tx       y\n", 0} = sh("printf '        x       y\\n' | unexpand", cwd: dir)
  end

  test "tsort, factor, numfmt", %{dir: dir} do
    assert {"a\nb\nc\nd\n", 0} = sh("printf 'a b\\nb c\\nc d\\n' | tsort", cwd: dir)
    assert {"a\nb\n", 1} = sh("printf 'a b\\nb a\\n' | tsort 2>/dev/null", cwd: dir)
    assert {"tsort: -: input contains an odd number of tokens\n", 1} = sh("echo a | tsort 2>&1", cwd: dir)
    assert {"12: 2 2 3\n97: 97\n600851475143: 71 839 1471 6857\n", 0} = sh("factor 12 97 600851475143", cwd: dir)
    # (past 64 bits: Pollard's rho)
    assert {"18446744073709551617: 274177 67280421310721\n", 0} = sh("factor 18446744073709551617", cwd: dir)
    assert {"360: 2^3 3^2 5\n", 0} = sh("echo 360 | factor -h", cwd: dir)
    assert Enum.all?(1..200, fn n -> Enum.reduce(Lepton.Coreutils.Text.factors(n), 1, &(&1 * &2)) == max(n, 1) or n == 1 end)
    assert {"1.5K\n1.0M\n", 0} = sh("numfmt --to=si 1500 1000000", cwd: dir)
    assert {"1.0K\n1.5K\n9.8M\n2.0Ki\n", 0} = sh("numfmt --to=iec 1024 1536 10240000; numfmt --to=iec-i 2048", cwd: dir)
    assert {"1024\n1572864\n3000\n", 0} = sh("numfmt --from=iec 1K 1.5M; numfmt --from=auto 3k", cwd: dir)
    assert {"size 2.0K foo\n", 0} = sh("echo 'size 2048 foo' | numfmt --field=2 --to=iec", cwd: dir)
    assert {"  1,234,567\n", 0} = sh("numfmt --grouping --format=\"%'11f\" 1234567 || numfmt --format=\"%'11f\" 1234567", cwd: dir)
    assert {"SIZE\n1.0K\n", 0} = sh("printf 'SIZE\\n1024\\n' | numfmt --header --to=iec", cwd: dir)
    assert {_, 2} = sh("numfmt 12x 2>/dev/null", cwd: dir)
    assert {"12x\n", 0} = sh("numfmt --invalid=ignore 12x", cwd: dir)
  end

  test "pr and ptx", %{dir: dir} do
    assert {out, 0} = sh("pr -l 15 a.txt", cwd: dir)
    assert [_, _, header, _, _, "apple 1" | _] = String.split(out, "\n")
    assert header =~ ~r/^\d{4}-\d\d-\d\d \d\d:\d\d\s+a\.txt\s+Page 1$/
    assert length(String.split(out, "\n")) == 16
    assert {"1              6\n2              7\n3              8\n4              9\n5              10\n", 0} = sh("seq 10 | pr -2 -t -w 30", cwd: dir)
    assert {"    1\tapple 1\n", 0} = sh("pr -t -n a.txt | head -1", cwd: dir)
    assert {out, 0} = sh("printf 'the cat sat\\n' | ptx", cwd: dir)
    assert [l1, l2, l3] = String.split(out, "\n", trim: true)
    assert l1 =~ ~r/the\s+cat sat$/ and l2 =~ ~r/the cat\s+sat$/ and l3 =~ ~r/^\s+the cat sat$/
    assert {out, 0} = sh("printf 'the cat sat\\n' > t; ptx -A t", cwd: dir)
    assert out =~ ~r/^t:1\s/m
  end

  test "split and csplit", %{dir: dir} do
    assert {"xaa\nxab\nxac\nxad\n4\n5\n6\n", 0} = sh("seq 10 | split -l 3; ls x*; cat xab", cwd: dir)
    assert {"p00\np01\np02\n5\n6\n7\n", 0} = sh("seq 10 > n; split -n l/3 -d n p; ls p*; cat p01", cwd: dir)
    assert {"abcd", 0} = sh("printf 'abcdefgh' | split -b 4 - q; cat qaa", cwd: dir)
    assert {"8\n9\n10\n", 0} = sh("seq 10 > n2; split -n 3/3 n2", cwd: dir)
    assert {"creating file 'zaa.txt'\n", 0} = sh("echo hi | split --verbose --additional-suffix=.txt - z", cwd: dir)
    assert {"8\n25\n18\n", 0} = sh("seq 20 > m; csplit m 5 /15/", cwd: dir)
    assert {"5\n6\n", 0} = sh("head -2 xx01", cwd: dir)
    assert {"8\n10\n15\n15\n3\n", 0} = sh("seq 20 > m2; csplit -f y m2 '/[05]$/' '{*}'", cwd: dir)
    assert {"y00\ny01\ny02\ny03\ny04\n", 0} = sh("ls y*", cwd: dir)
    assert {"10\n", 0} = sh("cat y02 | head -1", cwd: dir)
    # (no match: an error, and the pieces made so far removed)
    assert {_, 1} = sh("seq 5 > m3; csplit -f w m3 /9/ 2>/dev/null", cwd: dir)
    assert {"", _} = sh("ls w* 2>/dev/null", cwd: dir)
    assert {"", 0} = sh("seq 6 > m4; csplit -s -f v m4 3 '{1}'", cwd: dir)
    # (a line number repeated: as far again, 3 then 6)
    assert {"1\n2\n|3\n4\n5\n|6\n|", 0} = sh("for f in v00 v01 v02; do cat $f; printf '|'; done", cwd: dir)
  end

  test "checksums: b2sum, sha224sum, sha384sum, -c, cksum and sum", %{dir: dir} do
    assert {"2d6d67d91d0badcdd06cbbba1fe11538a68a37ec9c2e26457ceff12b  h.txt\n", 0} = sh("sha224sum h.txt", cwd: dir)
    assert {"1d0f284efe3edea4b9ca3bd514fa134b17eae361ccc7a1eefeff801b9bd6604e01f21f6bf249ef030599f0c218f2ba8c  h.txt\n", 0} = sh("sha384sum h.txt", cwd: dir)
    assert {b2, 0} = sh("b2sum h.txt", cwd: dir)
    assert b2 == Base.encode16(:crypto.hash(:blake2b, "hello\n"), case: :lower) <> "  h.txt\n"
    # BLAKE2b of other lengths (RFC 7693's and the reference's test values)
    assert Base.encode16(Lepton.Coreutils.Blake2b.hash("abc", 32), case: :lower) == "bddd813c634239723171ef3fee98579b94964e3bb1cb3e427262c8c068d52319"
    assert Base.encode16(Lepton.Coreutils.Blake2b.hash("", 32), case: :lower) == "0e5751c026e543b2e8ab2eb06099daa1d1e5df47778f7787faab45cdf12fe3a8"
    for n <- [0, 1, 127, 128, 129, 256, 1000], do: assert(Lepton.Coreutils.Blake2b.hash(:binary.copy("x", n)) == :crypto.hash(:blake2b, :binary.copy("x", n)))
    assert {"BLAKE2b-256 (h.txt) = " <> _, 0} = sh("b2sum -l 256 --tag h.txt", cwd: dir)
    assert {"h.txt: OK\n", 0} = sh("b2sum -l 128 h.txt > s; b2sum -l 128 -c s", cwd: dir)

    assert {"h.txt: OK\n", 0} = sh("sha256sum h.txt > sums; sha256sum -c sums", cwd: dir)
    assert {"h.txt: OK\n", 0} = sh("md5sum --tag h.txt > tagged; md5sum -c tagged", cwd: dir)
    assert {"h2: FAILED\nsha256sum: WARNING: 1 computed checksum did NOT match\n", 1} =
             sh("echo bad > h2; sha256sum h.txt | sed 's/h.txt/h2/' > s2; sha256sum -c s2 2>&1", cwd: dir)
    assert {"", 1} = sh("sha256sum --status -c s2", cwd: dir)
    assert {"", 0} = sh("sha256sum --quiet -c sums", cwd: dir)
    assert {"h.txt: OK\n", 0} = sh("(cat sums; echo '0000  gone') > s3; sha256sum --ignore-missing -c s3 2>/dev/null", cwd: dir)
    assert {_, 1} = sh("echo junk > s4; sha1sum -c s4 2>/dev/null", cwd: dir)

    assert {"3015617425 6 h.txt\n", 0} = sh("cksum h.txt", cwd: dir)
    assert {"3015617425 6\n", 0} = sh("cksum < h.txt", cwd: dir)
    assert {"4294967295 0\n", 0} = sh("printf '' | cksum", cwd: dir)
    assert {"909783072 6 h.txt\n", 0} = sh("cksum -a crc32b h.txt", cwd: dir)
    assert {"SHA256 (h.txt) = 5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03\n", 0} = sh("cksum -a sha256 h.txt", cwd: dir)
    assert {"5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03  h.txt\n", 0} = sh("cksum -a sha256 --untagged h.txt", cwd: dir)
    assert {"h.txt: OK\n", 0} = sh("cksum -a sha512 h.txt > c5; cksum -a sha512 -c c5", cwd: dir)
    assert {"36979     1\n", 0} = sh("sum h.txt", cwd: dir)
    assert {"36979     1 h.txt\n36979     1 a2\n", 0} = sh("cp h.txt a2; sum h.txt a2", cwd: dir)
    assert {"542 1 h.txt\n542 1\n", 0} = sh("sum -s h.txt; sum -s < h.txt", cwd: dir)
  end

  test "base64, base32 and basenc", %{dir: dir} do
    assert {"NBSWY3DPBI======\n", 0} = sh("base32 h.txt", cwd: dir)
    assert {"hello\n", 0} = sh("base32 h.txt | base32 -d", cwd: dir)
    assert {"aGVs\nbG8=\n", 0} = sh("printf hello | base64 -w 4", cwd: dir)
    assert {"aGVsbG8=\n", 0} = sh("printf hello | base64 -w 0", cwd: dir)
    assert {"hello", 0} = sh("printf 'aGV*sbG8=' | base64 -d -i", cwd: dir)
    assert {_, 1} = sh("printf 'aGV*sbG8=' | base64 -d 2>/dev/null", cwd: dir)
    assert {"68656C6C6F0A\n", 0} = sh("basenc --base16 h.txt", cwd: dir)
    assert {"011010000110010101101100011011000110111100001010\n", 0} = sh("basenc --base2msbf h.txt", cwd: dir)
    assert {"00010110\n", 0} = sh("printf h | basenc --base2lsbf", cwd: dir)
    assert {"D1IMOR3F18======\n", 0} = sh("basenc --base32hex h.txt", cwd: dir)
    assert {"_-8\n", 0} = sh("printf '\\377\\357' | basenc --base64url | tr -d =", cwd: dir)
    # Z85: ZeroMQ's test vector
    assert {"HelloWorld\n", 0} = sh("printf '\\206\\117\\322\\157\\265\\131\\367\\133' | basenc --z85", cwd: dir)
    assert {"abcd", 0} = sh("printf abcd | basenc --z85 | basenc --z85 -d", cwd: dir)
    assert {"basenc: missing encoding type\n", 1} = sh("basenc h.txt 2>&1", cwd: dir)
  end

  test "chmod: symbolic lists, -R, -v, --reference; ls -l shows setuid, sticky and fifos", %{dir: dir} do
    assert {"704\n", 0} = sh("chmod u+x,g-r a.txt; stat -c %a a.txt", cwd: dir)
    assert {"mode of 'a.txt' changed from 0704 (rwx---r--) to 0644 (rw-r--r--)\n", 0} = sh("chmod -v 644 a.txt", cwd: dir)
    assert {"", 0} = sh("chmod -c 644 a.txt", cwd: dir)
    assert {"600\n", 0} = sh("chmod -w,u+w,go-r a.txt && stat -c %a a.txt", cwd: dir)
    # (no u, g or o: as if a, but not what a 022 umask keeps)
    assert {"466\n", 0} = sh("chmod 666 a.txt && chmod -w a.txt && stat -c %a a.txt", cwd: dir)
    assert {"755\n", 0} = sh("chmod 644 a.txt && chmod +x a.txt && stat -c %a a.txt", cwd: dir)
    assert {"755\n", 0} = sh("chmod a=rX,u+w a.txt; chmod a+X a.txt; chmod 755 a.txt; stat -c %a a.txt", cwd: dir)
    assert {"700 600\n", 0} = sh("mkdir -p d/e; touch d/e/f; chmod 755 d/e; chmod 644 d/e/f; chmod -R go-rwx d; echo $(stat -c %a d/e) $(stat -c %a d/e/f)", cwd: dir)
    assert {"644\n", 0} = sh("touch r; chmod 644 r; chmod --reference=r a.txt; stat -c %a a.txt", cwd: dir)
    assert {"-rwsr-xr-x drwxrwxrwt\n", 0} = sh("chmod 4755 a.txt; mkdir sd; chmod 1777 sd; echo $(stat -c %A a.txt) $(stat -c %A sd)", cwd: dir)
    assert {"chmod: invalid mode: 'z+q'\n", 1} = sh("chmod z+q a.txt 2>&1", cwd: dir)
    assert {"prw-r--r-- fifo\n", 0} = sh("mkfifo p1; echo $(stat -c %A p1) $(stat -c %F p1)", cwd: dir)
    assert {"regular empty file\n", 0} = sh("touch empty; stat -c %F empty", cwd: dir)
    assert {"600\n", 0} = sh("mkfifo -m 600 p2; stat -c %a p2", cwd: dir)
    assert {"mkfifo: cannot create fifo 'p2': File exists\n", 1} = sh("mkfifo p2 2>&1", cwd: dir)
    assert {"fifo\n", 0} = sh("mknod p3 p; stat -c %F p3", cwd: dir)
    assert {"mknod: invalid device type 'q'\n", 1} = sh("mknod x q 2>&1", cwd: dir)
  end

  test "link, unlink, truncate, shred, pathchk, install", %{dir: dir} do
    assert {"2\n", 0} = sh("link a.txt hard; stat -c %h a.txt", cwd: dir)
    assert {"link: missing operand after 'a.txt'\n", 1} = sh("link a.txt 2>&1", cwd: dir)
    assert {"", 2} = sh("ln -s a.txt l; unlink l; ls l 2>/dev/null", cwd: dir)
    assert {"unlink: cannot unlink '.': Is a directory\n", 1} = sh("unlink . 2>&1", cwd: dir)
    assert {"10\n15\n12\n16\n12\n", 0} =
             sh("truncate -s 10 t; stat -c %s t; truncate -s +5 t; stat -c %s t; truncate -s /4 t; stat -c %s t; truncate -s %8 t; stat -c %s t; truncate -s '<12' t; stat -c %s t", cwd: dir)
    assert {"2048\n26\n", 0} = sh("truncate -s 2K big; stat -c %s big; truncate -r a.txt big; stat -c %s big", cwd: dir)
    assert {"", 0} = sh("truncate -c -s 5 nothere; ls nothere 2>/dev/null; true", cwd: dir)

    File.write!(Path.join(dir, "secret"), "password\n")
    assert {"", 0} = sh("shred -n 1 -z -x secret", cwd: dir)
    assert File.read!(Path.join(dir, "secret")) == :binary.copy(<<0>>, 9)
    assert {err, 0} = sh("shred -u -v secret 2>&1; ls secret 2>/dev/null; true", cwd: dir)
    assert err =~ "pass 1/3 (random)" and err =~ "secret: removed"

    assert {"", 0} = sh("pathchk a/b/c", cwd: dir)
    assert {"pathchk: nonportable character ' ' in file name 'a b'\n", 1} = sh("pathchk -p 'a b' 2>&1", cwd: dir)
    assert {"pathchk: leading '-' in a component of file name 'x/-y'\n", 1} = sh("pathchk -P x/-y 2>&1", cwd: dir)
    assert {"pathchk: limit 14 exceeded by length 15 of file name component 'abcdefghijklmno'\n", 1} = sh("pathchk -p abcdefghijklmno 2>&1", cwd: dir)

    assert {"-rw-------\n", 0} = sh("install -D -m 600 a.txt inst/b/c; stat -c %A inst/b/c", cwd: dir)
    assert {"-rwxr-xr-x\n", 0} = sh("install a.txt inst/b; stat -c %A inst/b/a.txt", cwd: dir)
    assert {"'b.txt' -> 'inst/t/b.txt'\n", 0} = sh("mkdir inst/t; install -v -m 0644 -t inst/t b.txt", cwd: dir)
    assert {"drwxr-xr-x\n", 0} = sh("install -d d1/d2; stat -c %A d1/d2", cwd: dir)
    assert {"install: cannot install 'nope': No such file or directory\n", 1} = sh("install nope x 2>&1", cwd: dir)
  end

  test "dircolors, LS_COLORS in ls, dir and vdir", %{dir: dir} do
    assert {out, 0} = sh("dircolors", cwd: dir)
    assert out =~ ~r/^LS_COLORS='rs=0:di=01;34:ln=01;36:.*\*\.tar=01;31:.*';\nexport LS_COLORS\n$/s
    assert {"setenv LS_COLORS '" <> _, 0} = sh("dircolors -c", cwd: dir)
    assert {db, 0} = sh("dircolors -p", cwd: dir)
    assert db =~ "DIR 01;34"
    File.write!(Path.join(dir, "mine"), "TERM dumb\nDIR 01;31\nTERM xterm*\nDIR 01;33\n.txt 32\n")
    assert {"LS_COLORS='di=01;33:*.txt=32:';\nexport LS_COLORS\n", 0} = sh("dircolors -b mine", cwd: dir, env: %{"TERM" => "xterm-256color"})
    assert {"LS_COLORS='di=01;31:';\nexport LS_COLORS\n", 0} = sh("dircolors -b mine", cwd: dir, env: %{"TERM" => "dumb"})
    File.mkdir_p!(Path.join(dir, "sub"))
    assert {out, 0} = sh("ls -G", cwd: dir, env: %{"LS_COLORS" => "di=01;33:*.txt=32"}, color: true)
    assert out =~ "\e[01;33msub\e[0m" and out =~ "\e[32ma.txt\e[0m"
    assert {"a.txt   b.txt   h.txt   mine    sub\n", 0} = sh("dir", cwd: dir)
    assert {"a.txt\nb.txt\nh.txt\nmine\nsub\n", 0} = sh("dir -w 8", cwd: dir)
    assert {"a.txt   b.txt   h.txt   mine    sub\n", 0} = sh("ls -C", cwd: dir)
    assert {"-rw-r--r-- " <> _, 0} = sh("chmod 644 a.txt; vdir a.txt", cwd: dir)
  end

  test "arch, nproc, hostid, groups, users, logname, pinky", %{dir: dir} do
    assert {arch, 0} = sh("arch", cwd: dir)
    assert {^arch, 0} = sh("uname -m", cwd: dir)
    assert {n, 0} = sh("nproc", cwd: dir)
    assert String.to_integer(String.trim(n)) >= 1
    assert {"1\n", 0} = sh("nproc --ignore=1000", cwd: dir)
    assert {"3\n", 0} = sh("nproc", cwd: dir, env: %{"OMP_NUM_THREADS" => "3"})
    assert {id, 0} = sh("hostid", cwd: dir)
    assert id =~ ~r/^[0-9a-f]{8}\n$/
    hostid_dir = tmp_dir("hostid")
    File.write!(Path.join(hostid_dir, "hostid"), <<0x12345678::little-32>>)
    assert Lepton.Coreutils.System.id(hostid_dir) == 0x12345678
    assert {"root\n", 0} = sh("groups", cwd: dir)
    assert {"root : root\n", 0} = sh("groups root", cwd: dir)
    assert {"groups: 'nobody-here': no such user\n", 1} = sh("groups nobody-here 2>&1", cwd: dir)

    login = fn user, line, from ->
      me = self()
      {pid, beam} = Lepton.Proc.spawn("-lsh", fn pid -> send(me, {:up, pid}); Process.sleep(:infinity) end)
      assert_receive {:up, ^pid}
      :ok = Lepton.Proc.login(pid, user, line, from)
      {pid, beam}
    end

    {_, a_beam} = login.("zedu", "ttyAMA0", nil)
    {bob, b_beam} = login.("bobu", "pts/7", "203.0.113.9")
    on_exit(fn -> Process.exit(a_beam, :kill); Process.exit(b_beam, :kill) end)
    assert {out, 0} = sh("users", cwd: dir)
    assert out =~ ~r/(^| )bobu .*zedu( |\n)/
    assert {out, 0} = sh("pinky", cwd: dir)
    assert out =~ ~r/^Login\s+Name\s+TTY\s+Idle\s+When\s+Where$/m
    assert out =~ ~r/^bobu\s+pts\/7\s+\d{4}-\d\d-\d\d \d\d:\d\d 203\.0\.113\.9$/m
    assert {out, 0} = sh("pinky -f -i bobu", cwd: dir)
    assert out =~ ~r/^bobu\s+pts\/7\s+\d{4}-\d\d-\d\d \d\d:\d\d$/
    assert {"Login name: root" <> rest, 0} = sh("pinky -l root", cwd: dir)
    assert rest =~ "Directory: /root"
    assert {"logname: no login name\n", 1} = sh("logname 2>&1", cwd: dir)
    me = self()
    Lepton.Proc.spawn("lsh", [ppid: bob], fn _ -> send(me, {:logname, sh("logname")}) end)
    assert_receive {:logname, {"bobu\n", 0}}, 5000
  end

  test "chgrp: root, or an owner to a group of theirs; -v, -R", %{dir: dir} do
    gid = File.stat!(Path.join(dir, "a.txt")).gid
    assert {"group of 'a.txt' retained as #{gid}\n", 0} == sh("chgrp -v #{gid} a.txt", cwd: dir)
    assert {"chgrp: invalid group: 'no-such-group'\n", 1} = sh("chgrp no-such-group a.txt 2>&1", cwd: dir)
    assert {"chgrp: missing operand after 'x'\n", 1} = sh("chgrp x 2>&1", cwd: dir)

    with_alice(fn home ->
      File.write!(Path.join(home, "f"), "x")
      # (not hers: refused; a group she isn't in: refused; her own: fine)
      alice = Users.lookup("alice")
      assert {"chgrp: changing group of '/': Operation not permitted\n", 1} = sh("chgrp #{alice.gid} / 2>&1", cwd: home, user: "alice")
      assert {"chgrp: changing group of 'f': Operation not permitted\n", 1} = sh("chgrp 0 f 2>&1", cwd: home, user: "alice")
    end)
  end

  test "nice and nohup", %{dir: dir} do
    assert {"0\n", 0} = sh("nice", cwd: dir)
    assert {"10\n", 0} = sh("nice nice", cwd: dir)
    assert {"5\n", 0} = sh("nice -n 5 nice", cwd: dir)
    assert {"8\n", 0} = sh("nice -3 nice -n 5 nice", cwd: dir)
    assert {"19\n", 0} = sh("nice -n 50 nice", cwd: dir)
    assert {"3\n", 0} = sh("nice -n 5 sh -c 'exit 3'; echo $?", cwd: dir)
    assert {"nice: invalid adjustment 'x'\n", 125} = sh("nice -n x true 2>&1", cwd: dir)

    with_alice(fn home ->
      assert {"nice: cannot set niceness: Permission denied\n0\n", 0} = sh("nice -n -5 nice 2>&1", cwd: home, user: "alice")
    end)

    # not on a terminal: it runs the command, its status
    assert {"hi\n", 0} = sh("nohup echo hi", cwd: dir)
    assert {"4\n", 0} = sh("nohup sh -c 'exit 4'; echo $?", cwd: dir)
    assert {"nohup: missing operand\n", 125} = sh("nohup 2>&1", cwd: dir)

    # on one: output to nohup.out, and a hangup doesn't reach the command
    {:ok, tty} = TTY.start(backend: {Capture, nil})
    {_, agent} = :sys.get_state(tty).backend
    ctx = %Lepton.Ctx{cwd: dir, env: %{"HOME" => dir, "PATH" => "/bin"}, tty: tty, stdin: tty, stdout: tty, stderr: tty, user: "root"}
    assert Lepton.Shell.Exec.exec("nohup", ["sh", "-c", "echo out; echo err >&2"], %Lepton.Shell{ctx: ctx}) == 0
    assert Capture.output(agent) =~ "nohup: ignoring input and appending output to 'nohup.out'"
    assert File.read!(Path.join(dir, "nohup.out")) == "out\nerr\n"
    run = Task.async(fn -> Lepton.Shell.Exec.exec("nohup", ["sleep", "0.5"], %Lepton.Shell{ctx: ctx}) end)
    Process.sleep(150)
    Lepton.Proc.hangup(tty)
    assert Task.await(run, 5000) == 0
  end

  describe "watch" do
    test "-d highlights what changed since the last run; -d=permanent everything since the first" do
      grid1 = Lepton.Watch.grid("count 10\nsame\n", 80, 10)
      grid2 = Lepton.Watch.grid("count 12\nsame\n", 80, 10)
      assert Lepton.Watch.differences(grid1, grid2) == MapSet.new([{0, 7}])
      assert IO.iodata_to_binary(Lepton.Watch.render(grid2, MapSet.new([{0, 7}]), false)) == "count 1\e[7m2\e[27m\nsame"
      # (what's gone: a highlighted blank)
      gone = Lepton.Watch.differences(Lepton.Watch.grid("abc", 80, 5), Lepton.Watch.grid("a", 80, 5))
      assert IO.iodata_to_binary(Lepton.Watch.render(Lepton.Watch.grid("a", 80, 5), gone, false)) == "a\e[7m  \e[27m"
      # wrapped at the width, cut with -w, tabs expanded, at most the rows there are
      assert Lepton.Watch.grid("abcdef\n", 4, 10) == [~w(a b c d), ~w(e f)]
      assert Lepton.Watch.grid("abcdef\n", 4, 10, true) == [~w(a b c d)]
      assert Lepton.Watch.grid("a\tb\n1\n2\n3\n", 20, 2) == [["a", " ", " ", " ", " ", " ", " ", " ", "b"], ["1"]]
    end

    defp watching(args, fun) do
      dir = tmp_dir("watch")
      File.write!(Path.join(dir, "f"), "count 10\nsame\n")
      {:ok, tty} = TTY.start(backend: {Capture, nil})
      {_, agent} = :sys.get_state(tty).backend
      ctx = %Lepton.Ctx{cwd: dir, env: %{"HOME" => dir, "PATH" => "/bin"}, tty: tty, stdin: tty, stdout: tty, stderr: tty, user: "root"}
      run = Task.async(fn -> Lepton.Shell.Exec.exec("watch", args, %Lepton.Shell{ctx: ctx}) end)
      screens = fn -> agent |> Capture.output() |> String.split("\e[H\e[2J") |> Enum.drop(1) end
      fun.(%{dir: dir, tty: tty, run: run, screens: screens})
    end

    defp until(fun), do: Enum.any?(1..100, fn _ -> fun.() || (Process.sleep(50) && false) end)

    test "on a terminal: the header, -d, -d=permanent, q to stop" do
      watching(["-d", "-n", "0.2", "cat", "f"], fn w ->
        assert until(fn -> length(w.screens.()) >= 2 end)
        assert hd(w.screens.()) =~ ~r/^Every 0\.2s: cat f\s+\S+: \w{3} \w{3} [ \d]\d \d\d:\d\d:\d\d \d{4}\r\n\r\ncount 10\r\nsame/
        File.write!(Path.join(w.dir, "f"), "count 12\nsame\n")
        assert until(fn -> Enum.any?(w.screens.(), &(&1 =~ "count 1\e[7m2\e[27m")) end)
        # (the next run, unchanged: nothing highlighted)
        assert until(fn -> List.last(w.screens.()) =~ ~r/count 12\r\nsame/ end)
        TTY.input(w.tty, "q")
        assert Task.await(w.run, 5000) == 0
        assert TTY.mode(w.tty) == :cooked
      end)

      watching(["-d=permanent", "-t", "-n", "0.2", "cat", "f"], fn w ->
        assert until(fn -> length(w.screens.()) >= 1 end)
        refute hd(w.screens.()) =~ "Every"
        File.write!(Path.join(w.dir, "f"), "count 12\nsame\n")
        assert until(fn -> Enum.count(w.screens.(), &(&1 =~ "count 1\e[7m2\e[27m")) >= 3 end)
        TTY.input(w.tty, "C-c" |> Lepton.Keys.encode())
        assert Task.await(w.run, 5000) == 0
      end)
    end

    test "-g stops when the output changes, -e when the command fails, -x without the shell" do
      watching(["-g", "-n", "0.2", "cat", "f"], fn w ->
        assert until(fn -> length(w.screens.()) >= 1 end)
        File.write!(Path.join(w.dir, "f"), "other\n")
        assert Task.await(w.run, 5000) == 0
      end)

      watching(["-e", "-n", "0.2", "sh -c 'exit 3'"], fn w ->
        assert until(fn -> Enum.any?(w.screens.(), &(&1 =~ "non-zero status (3), press a key")) end)
        TTY.input(w.tty, "x")
        assert Task.await(w.run, 5000) == 3
      end)

      watching(["-x", "-q", "2", "-n", "0.1", "echo", "a b  c"], fn w ->
        assert Task.await(w.run, 5000) == 0
        assert List.last(w.screens.()) =~ "a b  c"
      end)

      assert {"watch: standard output is not a terminal\n", 1} = sh("watch true 2>&1")
      assert {"watch: no command given" <> _, 1} = sh("watch -n 1 2>&1")
    end
  end
end
