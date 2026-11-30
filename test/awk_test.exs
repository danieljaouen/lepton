defmodule Lepton.AwkTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  defp awk(prog, input, args \\ "") do
    {:ok, dev} = StringIO.open(input)
    sh("awk #{args} '#{prog}'", stdin: dev)
  end

  @people "alice 30 nyc\nbob 25 sf\ncarol 35 nyc\n"

  test "patterns: comparisons, matches, && || !, ranges, BEGIN and END" do
    assert {"alice\ncarol\n", 0} = awk(~S'$2 > 28 && $3 == "nyc" { print $1 }', @people)
    assert {"bob 25 sf\ncarol 35 nyc\n", 0} = awk(~S'$1 ~ /^b/ || $2 == 35', @people)
    assert {"bob 25 sf\n", 0} = awk(~S'$1 !~ /a/', @people)
    assert {"bob 25 sf\n", 0} = awk(~S'!($3 == "nyc")', @people)
    assert {"2: bob\n3: carol\n", 0} = awk(~S'/bob/,/carol/ { print NR ": " $1 }', @people)
    assert {"a\nb\nc\n", 0} = awk(~S'!seen[$0]++', "a\nb\na\nc\nb\n")
    assert {"start\n90 30\n", 0} = awk(~S'BEGIN { print "start" } { s += $2 } END { print s, s / NR }', @people)
    # (numbers compare as numbers, strings as strings; input that looks numeric is a number)
    assert {"10\n", 0} = awk(~S'$1 > 9', "10\n")
    assert {"0 1 1\n", 0} = awk(~S'BEGIN { print 10 < 9, "10" < "9", 1 == 1.0 }', "")
  end

  test "-F, -v, FS and OFS, NF, $NF, assigning fields" do
    assert {"root 7\n", 0} = awk(~S'{ print $1, NF }', "root:x:0:0:root:/root:/bin/sh\n", "-F:")
    assert {"c d\n", 0} = awk(~S'{ print $2 }', "a b\tc d\n", ~S"-F '\t'")
    assert {"ab|cd|ef\n", 0} = awk(~S'{ print $1 "|" $2 "|" $3 }', "ab12cd345ef\n", "-F '[0-9]+'")
    assert {"6\n", 0} = awk(~S'BEGIN { print x + 1 }', "", "-v x=5")
    assert {"b\n", 0} = awk(~S'BEGIN { FS = "," } { print $2 }', "a,b,c\n")
    assert {"c b\n", 0} = awk(~S'{ print $NF, $(NF-1) }', "a b c\n")
    assert {"alice-60-nyc\n", 0} = awk(~S'NR == 1 { $2 = $2 * 2; print }', @people, "-v OFS=-")
    assert {"a b   e\n5\n", 0} = awk(~S'{ $5 = "e"; $3 = ""; print; print NF }', "a b c\n")
    assert {"a b\n", 0} = awk(~S'{ NF = 2; print }', "a b c d\n")
  end

  test "statements: if/else, loops, break and continue, next, exit, functions, arrays" do
    assert {"1\n3\n3\n", 0} = awk(~S'BEGIN { while (i < 5) { i++; if (i == 2) continue; if (i == 4) break; print i }; do j++; while (j < 3); print j }', "")
    assert {"bob\ncarol\n3\n", 0} = awk(~S'NR == 1 { next } { print $1 } END { print NR }', @people)
    assert {"alice\n", 3} = awk(~S'{ print $1; exit 3 } END { }', @people)
    assert {"3628800\n", 0} = awk(~S'function fact(n) { return n <= 1 ? 1 : n * fact(n - 1) } BEGIN { print fact(10) }', "")
    # (arrays go to functions by reference, scalars by value; extra parameters are locals)
    assert {"set 1 \n", 0} = awk(~S'function f(a, x,  t) { a[1] = "set"; x = 2; t = 3 } BEGIN { x = 1; f(arr, x); print arr[1], x, t }', "")
    assert {"nyc 2\nsf 1\n", 0} = awk(~S'{ c[$3]++ } END { for (k in c) print k, c[k] }', @people)
    assert {"no\n1 2\n0\n", 0} = awk(~S'BEGIN { if (!(3 in a)) print "no"; a[1, 2]; for (k in a) { split(k, p, SUBSEP); print p[1], p[2] }; delete a; print length(a) }', "")
    assert {"multi\n", 0} = awk("BEGIN {\n  x = 3\n  if (x == 3 &&\n      x > 0)\n    print \"multi\"\n  else\n    print \"no\"\n}", "")
  end

  test "expressions and builtins" do
    assert {"81 8 1 -4 0.333333\n", 0} = awk(~S'BEGIN { x = 1; x += 2; x *= 3; x ^= 2; print x, 2^3, 7 % 3, -2^2, 1/3 }', "")
    assert {"3 c\n", 0} = awk(~S'BEGIN { n = split("a,b,c", arr, ","); print n, arr[3] }', "")
    assert {"ell 3 X 5\n", 0} = awk(~S'BEGIN { print substr("hello", 2, 3), index("hello", "ll"), toupper("x"), length("héllo") }', "")
    assert {"2 2 2\n", 0} = awk(~S'BEGIN { print match("foobar", /o+/), RSTART, RLENGTH }', "")
    assert {"<a>l<i>c<e>\n", 0} = awk(~S'{ gsub(/[aeiou]/, "<&>"); print $1 }', "alice\n")
    assert {"-a-b-c- f0o\n", 0} = awk(~S'BEGIN { s = "abc"; gsub(/x*/, "-", s); t = "foo"; sub(/o/, "0", t); print s, t }', "")
    assert {"5 -3 4 3\n", 0} = awk(~S'BEGIN { print length(12345), int(-3.9), sqrt(16), int("3x") }', "")
    assert {"ABC\n", 0} = awk(~S'$0 = toupper($0)', "abc\n")
  end

  test "printf and number output" do
    assert {"30.00|ab    |007|ff|1.234568e+04|0.0001234|abc|   42|+3|0xff|A|h\n", 0} =
             awk(~S'BEGIN { printf "%5.2f|%-6s|%03d|%x|%e|%g|%.3s|%*d|%+d|%#x|%c|%c\n", 30, "ab", 7, 255, 12345.678, 0.0001234, "abcdef", 5, 42, 3, 255, 65, "hi" }', "")
    assert {"1000000 1.23457e+06 0.3 100%\n", 0} = awk(~S'BEGIN { print 1e6, 1234567.5, 0.1 + 0.2, sprintf("%d%%", 100) }', "")
  end

  test "getline, pipes, files, system, RS" do
    assert {"got hi\ngot there\nsys\n", 0} = awk(~S'BEGIN { while (("echo hi; echo there" | getline line) > 0) print "got", line; system("echo sys") }', "")
    assert {"carol 35 nyc\nbob 25 sf\nalice 30 nyc\n", 0} = awk(~S'{ print | "sort -r" }', @people)
    assert {"line: one\ntwo\n", 0} = awk(~S'BEGIN { getline; print "line:", $0; getline v; print v }', "one\ntwo\n")
    assert {"read: 1 x\nread: 2 y\n-1\n", 0} =
             awk(~S'{ print NR, $0 > "out.txt" } END { close("out.txt"); while ((getline l < "out.txt") > 0) print "read:", l; print (getline l < "/nonexistent") }', "x\ny\n")
    assert {"1: a 3\n2: d 3\n", 0} = awk(~S'BEGIN { RS = "" } { print NR ": " $1 " " NF }', "a b\nc\n\n\nd e f\n")
    assert {"a\nb\n", 0} = awk(~S'1', "a;b", ~S"-v 'RS=;'")
  end

  test "files and assignments on the command line; -f; errors" do
    dir = tmp_dir("awk")
    File.write!(Path.join(dir, "d.txt"), @people)
    File.write!(Path.join(dir, "p.awk"), "# a comment\n{\n  if ($1 == \"bob\")\n    print \"found\", FILENAME, FNR\n}\n")
    assert {"found d.txt 2\n", 0} = sh("awk -f p.awk d.txt", cwd: dir)
    assert {"alice:30\n", 0} = sh(~S"awk 'NR == 1 { print $1, $2 }' OFS=: d.txt", cwd: dir)
    assert {_, 2} = sh("awk 'BEGIN { print 1' 2>&1", cwd: dir)
    assert {out, 2} = sh("awk 'BEGIN { print 1/0 }' 2>&1", cwd: dir)
    assert out =~ "division by zero"
    assert {out, 2} = sh("awk '{ print }' nonexistent 2>&1", cwd: dir)
    assert out =~ "can't open"
    assert {_, 2} = sh("awk 2>&1", cwd: dir)
  end
end
