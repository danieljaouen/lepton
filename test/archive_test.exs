defmodule Lepton.ArchiveTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Archive.{Tar, Zip}

  defp tree(dir) do
    File.mkdir_p!(Path.join(dir, "src/sub/deep"))
    File.write!(Path.join(dir, "src/a b.txt"), "hello\n")
    File.write!(Path.join(dir, "src/sub/rand.bin"), :crypto.strong_rand_bytes(200_000))
    File.chmod!(Path.join(dir, "src/sub/rand.bin"), 0o755)
    File.ln_s!("../a b.txt", Path.join(dir, "src/sub/link"))
    long = String.duplicate("x", 120) <> ".txt"
    File.write!(Path.join(dir, "src/sub/deep/" <> long), "long\n")
    long
  end

  test "tar: create (plain and gzip), list, extract; long names, links, permissions" do
    dir = tmp_dir("tar")
    long = tree(dir)

    assert {_, 0} = sh("tar czf src.tgz src", cwd: dir, home: dir)
    assert {_, 0} = sh("tar -cf src.tar src", cwd: dir, home: dir)
    assert Tar.compression(File.read!(Path.join(dir, "src.tgz"))) == :gzip

    {names, 0} = sh("tar tzf src.tgz", cwd: dir, home: dir)
    assert String.split(names, "\n", trim: true) == ["src/", "src/a b.txt", "src/sub/", "src/sub/deep/", "src/sub/deep/" <> long, "src/sub/link", "src/sub/rand.bin"]
    # -z is optional when reading: the compression is recognised.
    assert {^names, 0} = sh("tar -tf src.tgz", cwd: dir, home: dir)
    {long_list, 0} = sh("tar -tvf src.tar", cwd: dir, home: dir)
    assert long_list =~ ~r/^-rwxr-xr-x \S+\/\S+ +200000 \d{4}-\d\d-\d\d \d\d:\d\d src\/sub\/rand.bin$/m
    assert long_list =~ "src/sub/link -> ../a b.txt"

    for {archive, flags} <- [{"src.tgz", "xzf"}, {"src.tar", "-xvf"}] do
      out = Path.join(dir, "out-" <> archive)
      File.mkdir_p!(out)
      assert {_, 0} = sh("tar #{flags} #{archive} -C out-#{archive}", cwd: dir, home: dir)
      for f <- ["src/a b.txt", "src/sub/rand.bin", "src/sub/deep/" <> long], do: assert(File.read!(Path.join(out, f)) == File.read!(Path.join(dir, f)))
      assert File.read_link!(Path.join(out, "src/sub/link")) == "../a b.txt"
      assert (File.stat!(Path.join(out, "src/sub/rand.bin")).mode &&& 0o777) == 0o755
    end

    # Members, --strip-components, -O, -k and --exclude.
    assert {_, 0} = sh("tar xzf src.tgz --strip-components=1 -C out-src.tgz src/sub", cwd: dir, home: dir)
    assert File.exists?(Path.join(dir, "out-src.tgz/sub/rand.bin")) and not File.exists?(Path.join(dir, "out-src.tgz/a b.txt"))
    assert {"hello\n", 0} = sh(~S|tar -xOzf src.tgz 'src/a b.txt'|, cwd: dir, home: dir)
    assert {_, 2} = sh("tar xzf src.tgz nothing", cwd: dir, home: dir, stderr: StringIO.open("") |> elem(1))
    assert {_, 2} = sh("tar xkf src.tar -C out-src.tar", cwd: dir, home: dir, stderr: StringIO.open("") |> elem(1))
    assert {_, 0} = sh("tar --exclude=*.bin --exclude=deep -czf small.tgz src", cwd: dir, home: dir)
    {small, 0} = sh("tar tf small.tgz", cwd: dir, home: dir)
    refute small =~ "rand.bin" or small =~ "deep"
    # -a: compressed by the name; the archive leaves itself out.
    assert {_, 0} = sh("tar -caf self.tar.gz .", cwd: dir, home: dir)
    {self_names, 0} = sh("tar tf self.tar.gz", cwd: dir, home: dir)
    refute self_names =~ "self.tar.gz"
    assert self_names =~ "./src.tgz"

    # Errors: no mode, nothing to archive, other compressors, not a tar.
    {:ok, err} = StringIO.open("")
    assert {_, 2} = sh("tar -f src.tar", cwd: dir, stderr: err)
    assert {_, 2} = sh("tar -cf x.tar", cwd: dir, stderr: err)
    File.write!(Path.join(dir, "fake.tar.xz"), <<0xFD, "7zXZ", 0, 0>>)
    assert {_, 2} = sh("tar -xf fake.tar.xz", cwd: dir, stderr: err)
    File.write!(Path.join(dir, "junk.tar"), String.duplicate("junk", 200))
    assert {_, 2} = sh("tar -tf junk.tar", cwd: dir, stderr: err)
    {:ok, {_, errors}} = StringIO.close(err)
    assert errors =~ "xz" and errors =~ "checksum"
  end

  test "tar: leading / and .. are taken out (nothing is written outside the folder)" do
    dir = tmp_dir("tar-safe")
    assert Tar.target("/etc/passwd", dir) == Path.join(dir, "etc/passwd")
    assert Tar.target("../../evil", dir) == nil
    assert Tar.target("a/../../evil", dir) == nil
    assert Tar.target("./a/b", dir, 1) == Path.join(dir, "b")
    assert Tar.member_name("/etc/hosts") == {"etc/hosts", "Removing leading '/' from member names"}
  end

  test "tar: bzip2 and xz with busybox, xz and zstd with the compressors app; recognised when reading" do
    dir = tmp_dir("tar-comp")
    tree(dir)
    {plain, 0} = sh("tar tf - < /dev/null; tar -cf src.tar src && tar tf src.tar", cwd: dir)

    if File.exists?("/bin/busybox") do
      # bzip2, both ways: -j, and -a by the name
      assert {_, 0} = sh("tar cjf src.tar.bz2 src && tar caf a.tbz2 src", cwd: dir)
      assert <<"BZh", _::binary>> = File.read!(Path.join(dir, "src.tar.bz2"))
      assert <<"BZh", _::binary>> = File.read!(Path.join(dir, "a.tbz2"))
      assert {^plain, 0} = sh("tar tf src.tar.bz2", cwd: dir)
      File.mkdir_p!(Path.join(dir, "out-bz"))
      assert {_, 0} = sh("tar xf src.tar.bz2 -C out-bz", cwd: dir)
      assert File.read!(Path.join(dir, "out-bz/src/sub/rand.bin")) == File.read!(Path.join(dir, "src/sub/rand.bin"))
      # From standard input too.
      assert {^plain, 0} = sh("cat src.tar.bz2 | tar tjf -", cwd: dir)
    end

    if Lepton.Archive.Compress.installed?() do
      for {flag, name, magic} <- [{"-J", "src.tar.xz", <<0xFD, "7zXZ">>}, {"--zstd", "src.tar.zst", <<0x28, 0xB5, 0x2F, 0xFD>>}] do
        assert {_, 0} = sh("tar -c #{flag} -f #{name} src", cwd: dir)
        assert String.starts_with?(File.read!(Path.join(dir, name)), magic)
        assert {^plain, 0} = sh("tar tf #{name}", cwd: dir)
        out = "out-" <> name
        File.mkdir_p!(Path.join(dir, out))
        assert {_, 0} = sh("tar xf #{name} -C #{out}", cwd: dir)
        assert File.read!(Path.join([dir, out, "src/a b.txt"])) == "hello\n"
      end

      assert {_, 0} = sh("tar caf auto.txz src && tar caf auto.tzst src", cwd: dir)
      assert {^plain, 0} = sh("tar tf auto.txz", cwd: dir)
      assert {^plain, 0} = sh("tar tf auto.tzst", cwd: dir)
    else
      # Without the app (and no terminal to ask in): how to install it.
      {:ok, err} = StringIO.open("")
      assert {_, 2} = sh("tar --zstd -cf src.tar.zst src", cwd: dir, stderr: err)
      {:ok, {_, text}} = StringIO.close(err)
      assert text =~ "sudo app install compressors"
    end

    # Reading .tar.xz without the app: busybox's xzcat (busybox can't make
    # one, so the archive is the one the app made above).
    if File.exists?("/bin/busybox") and Lepton.Archive.Compress.installed?() do
      Application.put_env(:lepton, :compressors_prefix, "/nonexistent")
      on_exit(fn -> Application.put_env(:lepton, :compressors_prefix, System.get_env("LEPTON_COMPRESSORS_PREFIX")) end)
      refute Lepton.Archive.Compress.installed?()
      assert {^plain, 0} = sh("tar tf src.tar.xz", cwd: dir)
    end
  end

  test "tar: reads GNU long names, pax headers and base-256 sizes" do
    # A GNU tar ././@LongLink entry, then its file.
    name = String.duplicate("n", 150)
    {tar, _} = Tar.create([], "/")
    assert {:ok, []} = Tar.entries(tar)
    dir = tmp_dir("tar-read")
    File.write!(Path.join(dir, name), "data")
    {tar, []} = Tar.create([name], dir)
    assert {:ok, [%{name: ^name, data: "data", type: :file}]} = Tar.entries(tar)
  end

  test "unzip: list, test, extract (stored and deflated), -p, -o/-n, members and -x" do
    dir = tmp_dir("unzip")
    tree(dir)
    files = [~c"src/a b.txt", ~c"src/sub/rand.bin"]
    {:ok, _} = :zip.create(String.to_charlist(Path.join(dir, "a.zip")), files, cwd: String.to_charlist(dir))
    {:ok, _} = :zip.create(String.to_charlist(Path.join(dir, "stored.zip")), files, cwd: String.to_charlist(dir), compress: [])

    {list, 0} = sh("unzip -l a.zip", cwd: dir)
    assert list =~ ~r/^ +6  \d\d-\d\d-\d{4} \d\d:\d\d   src\/a b.txt$/m
    assert list =~ ~r/^ +200006 +2 files$/m
    assert {"src/a b.txt\nsrc/sub/rand.bin\n", 0} = sh("unzip -Z1 a", cwd: dir)
    {test, 0} = sh("unzip -t a.zip", cwd: dir)
    assert test =~ "No errors detected in compressed data of a.zip."
    assert {verbose, 0} = sh("unzip -v stored.zip", cwd: dir)
    assert verbose =~ "Stored"

    for zip <- ["a.zip", "stored.zip"] do
      {out, 0} = sh("unzip -d x-#{zip} #{zip}", cwd: dir)
      assert out =~ "x-#{zip}/src/a b.txt"
      assert File.read!(Path.join(dir, "x-#{zip}/src/sub/rand.bin")) == File.read!(Path.join(dir, "src/sub/rand.bin"))
    end

    assert {"hello\n", 0} = sh(~S|unzip -p a.zip 'src/a b.txt'|, cwd: dir)
    File.write!(Path.join(dir, "x-a.zip/src/a b.txt"), "changed")
    assert {_, 0} = sh("unzip -n -d x-a.zip a.zip", cwd: dir)
    assert File.read!(Path.join(dir, "x-a.zip/src/a b.txt")) == "changed"
    # Asked (no answer: none replaced, as unzip does at the end of its input).
    {asked, 0} = sh("unzip -d x-a.zip a.zip", cwd: dir, stdin: StringIO.open("") |> elem(1))
    assert asked =~ "replace x-a.zip/src/a b.txt?"
    assert {_, 0} = sh("unzip -o -q -d x-a.zip a.zip", cwd: dir)
    assert File.read!(Path.join(dir, "x-a.zip/src/a b.txt")) == "hello\n"
    assert {_, 0} = sh("unzip -j -d flat a.zip '*.bin'", cwd: dir)
    assert File.ls!(Path.join(dir, "flat")) == ["rand.bin"]
    assert {_, 0} = sh("unzip -d ex a.zip -x '*.bin'", cwd: dir)
    refute File.exists?(Path.join(dir, "ex/src/sub/rand.bin"))

    # A damaged member: a bad CRC is reported.
    bin = File.read!(Path.join(dir, "stored.zip"))
    [{at, _}] = :binary.matches(bin, "hello\n")
    File.write!(Path.join(dir, "bad.zip"), binary_part(bin, 0, at) <> "HELLO\n" <> binary_part(bin, at + 6, byte_size(bin) - at - 6))
    {bad, 2} = sh("unzip -t bad.zip", cwd: dir)
    assert bad =~ "bad CRC"

    {:ok, err} = StringIO.open("")
    assert {_, 9} = sh("unzip nope.zip", cwd: dir, stderr: err)
    assert {_, 9} = sh("unzip src/a\\ b.txt", cwd: dir, stderr: err)
    assert {_, 11} = sh("unzip -l a.zip missing.txt", cwd: dir, stderr: err)
    assert Zip.target("../../evil", dir) == nil
  end

  defp a &&& b, do: Bitwise.band(a, b)

  test "gzip, gunzip, zcat: replace, keep, -c, stdin, -l, -t, -r, levels, names and times, several members, errors" do
    dir = tmp_dir("gzip")
    text = Enum.map_join(1..20_000, "\n", &Integer.to_string/1) <> "\n"
    File.write!(Path.join(dir, "nums.txt"), text)
    File.chmod!(Path.join(dir, "nums.txt"), 0o640)
    File.touch!(Path.join(dir, "nums.txt"), {{2024, 5, 6}, {7, 8, 9}})

    # FILE -> FILE.gz, the mode and time kept, the name and time in the header
    assert {"", 0} = sh("gzip nums.txt", cwd: dir)
    refute File.exists?(Path.join(dir, "nums.txt"))
    gz = Path.join(dir, "nums.txt.gz")
    assert (File.stat!(gz).mode &&& 0o777) == 0o640 and File.stat!(gz).mtime == {{2024, 5, 6}, {7, 8, 9}}
    assert :zlib.gunzip(File.read!(gz)) == text
    assert {:ok, %{name: "nums.txt", uncompressed: u}} = Lepton.Archive.Gzip.info(gz)
    assert u == byte_size(text)
    assert {out, 0} = sh("gzip -l nums.txt.gz", cwd: dir)
    assert out =~ ~r/uncompressed_name\n\s+\d+\s+#{byte_size(text)}\s+\d+\.\d% nums.txt\n/
    assert {"", 0} = sh("gzip -t nums.txt.gz", cwd: dir)
    assert {"19999\n20000\n", 0} = sh("zcat nums.txt.gz | tail -n 2", cwd: dir)
    assert {"20000\n", 0} = sh("gunzip -c nums.txt.gz | wc -l | tr -d ' '", cwd: dir)
    # -k keeps it; back the other way
    assert {"", 0} = sh("gunzip -k nums.txt.gz", cwd: dir)
    assert File.read!(Path.join(dir, "nums.txt")) == text and File.exists?(gz)
    assert File.stat!(Path.join(dir, "nums.txt")).mtime == {{2024, 5, 6}, {7, 8, 9}}
    # not overwritten without -f
    assert {_, 2} = sh("gzip nums.txt", cwd: dir)
    assert {"", 0} = sh("gzip -f -9 nums.txt", cwd: dir)
    assert {"", 0} = sh("gzip -d nums.txt.gz", cwd: dir)
    # -c and standard input
    assert {"", 0} = sh("gzip -c nums.txt > copy.gz && gzip -1 < nums.txt > fast.gz", cwd: dir)
    assert :zlib.gunzip(File.read!(Path.join(dir, "copy.gz"))) == text and :zlib.gunzip(File.read!(Path.join(dir, "fast.gz"))) == text
    assert File.exists?(Path.join(dir, "nums.txt"))
    assert {"hello\n", 0} = sh("echo hello | gzip | gunzip", cwd: dir)
    # several members, as cat a.gz b.gz makes
    File.write!(Path.join(dir, "two.gz"), :zlib.gzip("one\n") <> :zlib.gzip("two\n"))
    assert {"one\ntwo\n", 0} = sh("zcat two.gz", cwd: dir)
    # errors: not gzip, cut short, an unknown suffix, an existing .gz, a folder
    File.write!(Path.join(dir, "plain.gz"), "not compressed")
    assert {_, 1} = sh("gunzip plain.gz", cwd: dir)
    assert File.exists?(Path.join(dir, "plain.gz")) and not File.exists?(Path.join(dir, "plain"))
    File.write!(Path.join(dir, "cut.gz"), binary_part(File.read!(Path.join(dir, "copy.gz")), 0, 3000))
    assert {_, 1} = sh("gzip -t cut.gz", cwd: dir)
    assert {_, 2} = sh("gunzip nums.txt", cwd: dir)
    assert {_, 2} = sh("gzip copy.gz", cwd: dir)
    File.mkdir_p!(Path.join(dir, "tree/sub"))
    File.write!(Path.join(dir, "tree/a.txt"), "a")
    File.write!(Path.join(dir, "tree/sub/b.txt"), "b")
    assert {_, 0} = sh("gzip tree", cwd: dir)
    assert File.exists?(Path.join(dir, "tree/a.txt"))
    assert {"", 0} = sh("gzip -r tree", cwd: dir)
    assert File.exists?(Path.join(dir, "tree/a.txt.gz")) and File.exists?(Path.join(dir, "tree/sub/b.txt.gz"))
    assert {"", 0} = sh("gunzip -r tree", cwd: dir)
    assert File.read!(Path.join(dir, "tree/sub/b.txt")) == "b"
    # .tgz -> .tar; tar reads what gzip makes
    assert {out, 0} = sh("tar cf t.tar tree && gzip t.tar && mv t.tar.gz t.tgz && gunzip t.tgz && tar tf t.tar", cwd: dir)
    assert out =~ "tree/sub/b.txt" and File.exists?(Path.join(dir, "t.tar"))
  end

  test "zgrep: grep's options in gzip files and plain ones, names when several, standard input; zcat -f, zless" do
    dir = tmp_dir("zgrep")
    File.write!(Path.join(dir, "app.log"), "ok 200\nmissing 404\nok 200\nerror 500\n")
    File.write!(Path.join(dir, "old.log.gz"), :zlib.gzip("gone 404\nfine 200\n"))
    File.write!(Path.join(dir, "two.gz"), :zlib.gzip("a 404\n") <> :zlib.gzip("b 404\n"))
    assert {"gone 404\n", 0} = sh("zgrep 404 old.log.gz", cwd: dir)
    assert {"app.log:missing 404\nold.log.gz:gone 404\n", 0} = sh("zgrep 404 app.log old.log.gz", cwd: dir)
    assert {"app.log:1\nold.log.gz:1\n", 0} = sh("zgrep -c 404 app.log old.log.gz", cwd: dir)
    assert {"old.log.gz\ntwo.gz\n", 0} = sh("zgrep -l 404 old.log.gz two.gz app.log | grep gz", cwd: dir)
    assert {"2:fine 200\n", 0} = sh("zgrep -n -v 404 old.log.gz", cwd: dir)
    assert {"a 404\nb 404\n", 0} = sh("zgrep -i -E '4[0-9]4' two.gz", cwd: dir)
    assert {"gone 404\n", 0} = sh("cat old.log.gz | zgrep gone", cwd: dir)
    assert {"", 1} = sh("zgrep nothing old.log.gz", cwd: dir)
    # (cut short: an error, once zgrep reaches the cut; the text, hex, has no x to stop it sooner)
    File.write!(Path.join(dir, "cut.gz"), binary_part(:zlib.gzip(Base.encode16(:crypto.strong_rand_bytes(20000))), 0, 5000))
    assert {_, 2} = sh("zgrep x cut.gz", cwd: dir)
    # zcat -f: plain files as they are
    assert {"ok 200\nmissing 404\nok 200\nerror 500\ngone 404\nfine 200\n", 0} = sh("zcat -f app.log old.log.gz", cwd: dir)
    assert {_, 1} = sh("zcat app.log", cwd: dir)
    # zless, not on a terminal: the text
    assert {"gone 404\nfine 200\n", 0} = sh("zless old.log.gz", cwd: dir)
  end
end
