defmodule Lepton.CliToolsTest do
  # timeout, namei, shuf, script, scriptreplay and column; printf's and tr's escapes.
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.TTY
  alias Lepton.TTY.Capture

  setup do
    dir = tmp_dir("cli")
    File.write!(Path.join(dir, "letters.txt"), "a\nb\nc\nd\ne\n")
    {:ok, dir: dir}
  end

  defp timed(fun) do
    t0 = System.monotonic_time(:millisecond)
    r = fun.()
    {r, System.monotonic_time(:millisecond) - t0}
  end

  test "timeout: 124 when the time runs out, the command's status when it doesn't; -s, -k, --preserve-status, 125-127", %{dir: dir} do
    {r, ms} = timed(fn -> sh("timeout 0.2 sleep 5; echo $?", cwd: dir) end)
    assert r == {"124\n", 0}
    assert ms < 3000
    assert {"hi\n0\n", 0} = sh("timeout 5 echo hi; echo $?", cwd: dir)
    assert {"1\n", 0} = sh("timeout 1 false; echo $?", cwd: dir)
    assert {"137\n", 0} = sh("timeout -s KILL 0.2 sleep 5; echo $?", cwd: dir)
    assert {"143\n", 0} = sh("timeout --preserve-status 0.2 sleep 5; echo $?", cwd: dir)
    assert {"124\n", 0} = sh("timeout -sHUP 0.1 sleep 2; echo $?", cwd: dir)
    assert {"124\n", 0} = sh("timeout -s INT 0.1 sleep 2; echo $?", cwd: dir)
    # (a TERM trap runs, the script goes on: as GNU's, which signals the whole group)
    assert {"caught\nwent-on\n124\n", 0} = sh(~s(timeout 0.1 sh -c 'trap "echo caught" TERM; sleep 1; echo went-on'; echo $?), cwd: dir)
    # 0: no limit; durations with units
    assert {"0\n", 0} = sh("timeout 0 true; echo $?", cwd: dir)
    assert {:ok, 90_000} = Lepton.Timeout.duration("1.5m")
    assert {:ok, 500} = Lepton.Timeout.duration(".5")
    assert {:ok, 86_400_000} = Lepton.Timeout.duration("1d")
    assert {:error, _} = Lepton.Timeout.duration("5x")
    # timeout's own failures
    assert {"125\n", 0} = sh("timeout x sleep 1; echo $?", cwd: dir)
    assert {"125\n", 0} = sh("timeout -s BOGUS 1 true; echo $?", cwd: dir)
    assert {"125\n", 0} = sh("timeout 1; echo $?", cwd: dir)
    assert {"127\n", 0} = sh("timeout 1 no-such-command; echo $?", cwd: dir)
    # -v says so; options after DURATION are the command's
    {:ok, err} = StringIO.open("")
    assert {"124\n", 0} = sh("timeout -v 0.1 sleep 2; echo $?", cwd: dir, stderr: err)
    assert StringIO.flush(err) =~ "timeout: sending signal TERM to command 'sleep'"
    assert {"-n x\n", 0} = sh("timeout 1 echo -- -n x", cwd: dir) |> then(fn {o, s} -> {String.replace(o, "-- ", ""), s} end)
  end

  test "timeout: what the command started stops with it, and with timeout itself", %{dir: dir} do
    assert {"124\n0\n", _} = sh("timeout 0.2 sh -c 'sleep 7 | cat'; echo $?; sleep 0.2; ps | grep -c '[s]leep 7'", cwd: dir)
    assert {"2\n0\n", _} = sh("timeout 30 sleep 31 & sleep 0.2; ps | grep -c '[s]leep 31'; kill -9 $!; sleep 0.3; ps | grep -c '[s]leep 31'", cwd: dir)
  end

  test "shuf: lines, -e arguments, -i ranges; -n, -r, -z, -o; --random-source repeats", %{dir: dir} do
    assert {"a\nb\nc\nd\ne\n", 0} = sh("shuf letters.txt | sort", cwd: dir)
    assert {"x\ny\nz\n", 0} = sh("shuf -e z y x | sort", cwd: dir)
    assert {"1\n2\n3\n4\n", 0} = sh("shuf -i 1-4 | sort -n", cwd: dir)
    assert {"      3\n", 0} = sh("shuf -n 3 letters.txt | wc -l", cwd: dir)
    assert {"", 0} = sh("shuf -n 0 letters.txt", cwd: dir)
    # (without building the whole range)
    {r, ms} = timed(fn -> sh("shuf -i 1-1000000000 -n 3 | wc -l", cwd: dir) end)
    assert r == {"      3\n", 0}
    assert ms < 3000
    # -r: with replacement, COUNT times, or without end
    assert {"xxxx", 0} = sh("shuf -rn 4 -e x | tr -d '\\n'", cwd: dir)
    assert {"      5\n", 0} = sh("shuf -r -e x y | head -5 | wc -l", cwd: dir)
    # the same random source, the same order
    {a, 0} = sh("shuf --random-source=letters.txt letters.txt", cwd: dir)
    assert {^a, 0} = sh("shuf --random-source=letters.txt letters.txt", cwd: dir)
    assert a |> String.split() |> Enum.sort() == ~w(a b c d e)
    # NUL-ended, and -o may name the input
    {z, 0} = sh("printf 'b\\0a\\0' | shuf -z", cwd: dir)
    assert z in ["a\0b\0", "b\0a\0"]
    assert {"a\nb\nc\nd\ne\n", 0} = sh("shuf -o letters.txt letters.txt; sort letters.txt", cwd: dir)
    # errors
    assert {"", 1} = sh("shuf -e a -i 1-3", cwd: dir)
    assert {"", 1} = sh("shuf -i 5-a", cwd: dir)
    assert {"", 1} = sh("shuf a b", cwd: dir)
  end

  test "printf and tr read octal and hex escapes: \\0 is a NUL; echo -e takes \\0NNN; one pass", %{dir: dir} do
    assert {"a\0b\0", 0} = sh("printf 'a\\0b\\0'", cwd: dir)
    assert {"\e[1m\\nAA\n", 0} = sh("printf '\\033[1m\\\\n\\x41\\101\\n'", cwd: dir)
    assert {"x,y", 0} = sh("printf 'x\\0y' | tr '\\0' ,", cwd: dir)
    assert {"aA\eb\\n\n", 0} = sh("echo -e 'a\\0101\\033b\\\\n'", cwd: dir)
  end

  test "namei: each component, links followed and indented; -m, -o, -l, -n, -v; missing parts", %{dir: dir} do
    File.mkdir_p!(Path.join(dir, "x/y"))
    File.write!(Path.join(dir, "x/y/z"), "")
    File.chmod!(Path.join(dir, "x/y/z"), 0o4755)
    File.ln_s!("y", Path.join(dir, "x/ly"))
    File.ln_s!(Path.join(dir, "x/y/z"), Path.join(dir, "abs"))
    File.ln_s!("nowhere", Path.join(dir, "dangling"))
    File.ln_s!("loop", Path.join(dir, "loop"))

    assert {"f: x/ly/z\n d x\n l ly -> y\n   d y\n - z\n", 0} = sh("namei x/ly/z", cwd: dir)
    {out, 0} = sh("namei abs", cwd: dir)
    parts = dir |> Path.split() |> tl()
    assert out == "f: abs\n l abs -> #{dir}/x/y/z\n   d /\n" <> Enum.map_join(parts ++ ["x", "y"], &"   d #{&1}\n") <> "   - z\n"
    assert {"f: abs\n l abs -> #{dir}/x/y/z\n", 0} == sh("namei -n abs", cwd: dir)
    assert {"f: x/y/z\n drwxr-xr-x x\n drwxr-xr-x y\n -rwsr-xr-x z\n", 0} = sh("namei -m x/y/z", cwd: dir)
    {long, 0} = sh("namei -l x/ly", cwd: dir)
    assert [_, "drwxr-xr-x " <> _, "lrwxrwxrwx " <> link, "drwxr-xr-x " <> target] = String.split(long, "\n", trim: true)
    assert link =~ ~r/ ly -> y$/
    # (-v: the names indented after the modes and owners)
    assert target =~ ~r/   y$/
    assert {"f: dangling\n l dangling -> nowhere\n     nowhere - No such file or directory\n", 1} = sh("namei dangling", cwd: dir)
    assert {"f: nothere/z\n   nothere - No such file or directory\n", 1} = sh("namei nothere/z", cwd: dir)
    assert {"f: x/y/z/w\n d x\n d y\n - z\n   w - Not a directory\n", 1} = sh("namei x/y/z/w", cwd: dir)
    {looped, 1} = sh("namei loop", cwd: dir)
    assert looped =~ "Too many levels of symbolic links"
    assert {"f: /\n d /\n", 0} = sh("namei /", cwd: dir)
    assert {"", 1} = sh("namei", cwd: dir)
  end

  test "column: fills columns to tab stops, down or across (-x); -c WIDTH", %{dir: dir} do
    words = "printf 'one\\ntwo\\nthree\\n\\nfour\\nfive\\nsix\\n'"
    assert {"one\tthree\tfive\ntwo\tfour\tsix\n", 0} = sh("#{words} | column -c 30", cwd: dir)
    assert {"one\ttwo\tthree\nfour\tfive\tsix\n", 0} = sh("#{words} | column -x -c 30", cwd: dir)
    assert {"one\nthree\nfive\ntwo\nfour\nsix\n", 0} = sh("#{words} | column -c 10", cwd: dir) |> then(fn {o, s} -> {o |> String.split("\n", trim: true) |> Enum.sort_by(&(&1 not in ~w(one three five))) |> Enum.map_join(&(&1 <> "\n")), s} end)
    assert {"longer-word\tb\n", 0} = sh("printf 'longer-word\\nb\\n' | column -c 80", cwd: dir)
    assert {"one\tfour\ntwo\tfive\nthree\tsix\n", 0} = sh("#{words} | COLUMNS=20 column", cwd: dir)
  end

  test "column -t: tables at whitespace or -s characters; -o, -N, -R, -H, -O, -d, -l, -L, -J", %{dir: dir} do
    assert {"a       b  c\nlonger  x\nz       y  w\n", 0} = sh("printf 'a b c\\nlonger x\\n\\nz  y  w\\n' | column -t", cwd: dir)
    assert {"a       b  c\nlonger  x\n\nz       y  w\n", 0} = sh("printf 'a b c\\nlonger x\\n\\nz  y  w\\n' | column -t -L", cwd: dir)
    # -s: each character a boundary, empty cells kept
    assert {"a       b\nccc  d  e\n", 0} = sh("printf 'a,,b\\nccc,d,e\\n' | column -t -s ,", cwd: dir)
    assert {"root:   0:/root\nme  :1000:/home/me\n", 0} = sh("printf 'root:0:/root\\nme:1000:/home/me\\n' | column -t -s : -o : -R 2", cwd: dir)
    assert {"name  num\na       1\nbb     22\n", 0} = sh("printf 'a 1\\nbb 22\\n' | column -t -N name,num -R num", cwd: dir)
    assert {"a    1\nbb  22\n", 0} = sh("printf 'a 1\\nbb 22\\n' | column -t -N name,num -R 2 -d", cwd: dir)
    assert {"C | A\nq | a\nr | bb\n", 0} = sh("printf 'a 1 q\\nbb 22 r\\n' | column -t -N A,B,C -H B -O C -o ' | '", cwd: dir)
    assert {"a   1 rest of it\nbb  22 x\n", 0} = sh("printf 'a 1 rest of it\\nbb 22 x\\n' | column -t -l 2", cwd: dir)
    # wide characters take two cells
    assert {"日本  x\nab    y\n", 0} = sh("printf '日本 x\\nab y\\n' | column -t", cwd: dir)

    json = "{\n   \"table\": [\n      {\n         \"name\": \"a\",\n         \"num\": \"1\"\n      },\n      {\n         \"name\": \"bb\",\n         \"num\": null\n      }\n   ]\n}\n"
    assert {^json, 0} = sh("printf 'a 1\\nbb\\n' | column -J -N Name,Num", cwd: dir)
    assert {"{\n   \"people\": [\n      {\n         \"n\": \"x\"\n      }\n   ]\n}\n", 0} = sh("echo x | column -J -N n -n people", cwd: dir)
    assert {"", 1} = sh("echo x | column -J", cwd: dir)
    assert {"", 1} = sh("column -c 0", cwd: dir)
  end

  test "script -c: the session's output in the file, between its start and done lines; -e, -a, -T, -I", %{dir: dir} do
    assert {"hello\r\n0\n", 0} = sh("script -q -c 'echo hello; exit 3' log; echo $?", cwd: dir)
    log = File.read!(Path.join(dir, "log"))
    assert [_, header, "hello\r\n", footer] = Regex.run(~r/^(Script started on [^\n]+\n)(.*)(\nScript done on [^\n]+\n)$/s, log)
    assert header =~ ~r/^Script started on \d{4}-\d\d-\d\d \d\d:\d\d:\d\d[+-]\d\d:\d\d \[COMMAND="echo hello; exit 3" TERM="[^"]+" TTY="\/dev\/pts\/\d+" COLUMNS="80" LINES="24"\]\n$/
    assert footer =~ ~s([COMMAND_EXIT_CODE="3"])

    assert {"3\n", 0} = sh("script -qe -c 'exit 3' log2 > /dev/null; echo $?", cwd: dir)
    # (not quiet: it says where the log goes, and when it's done)
    assert {"Script started, output log file is 'typescript'.\nx\r\nScript done.\n", 0} = sh("script -c 'echo x'", cwd: dir)
    assert File.read!(Path.join(dir, "typescript")) =~ "x\r\n"
    sh("script -a -q -c 'echo again' typescript", cwd: dir)
    assert length(Regex.scan(~r/^Script started/m, File.read!(Path.join(dir, "typescript")))) == 2

    # timing: SECONDS BYTES a line, as scriptreplay reads it
    sh("script -q -T timing -c 'echo one; sleep 0.1; echo two' tlog", cwd: dir)
    lines = dir |> Path.join("timing") |> File.read!() |> String.split("\n", trim: true)
    assert lines != [] and Enum.all?(lines, &(&1 =~ ~r/^\d+\.\d{6} \d+$/))
    assert lines |> Enum.map(&(&1 |> String.split() |> List.last() |> String.to_integer())) |> Enum.sum() == byte_size("one\r\ntwo\r\n")
  end

  test "script with piped input: typed into the session's shell, then C-d ends it", %{dir: dir} do
    home = tmp_dir("cli-home")
    assert {_, 0} = sh("echo 'echo inside-$((6 * 7))' | script -q -I in.log -O out.log > /dev/null", cwd: dir, home: home)
    assert File.read!(Path.join(dir, "out.log")) =~ "inside-42"
    assert File.read!(Path.join(dir, "in.log")) =~ "echo inside-$((6 * 7))\n\x04"
  end

  test "script on a terminal: keys go to the session (C-c too), its size and pts; the terminal is as it was after", %{dir: dir} do
    home = tmp_dir("cli-home")
    {:ok, tty} = TTY.start(backend: {Capture, nil})
    {_, agent} = :sys.get_state(tty).backend
    ctx = %Lepton.Ctx{cwd: dir, env: %{"HOME" => home, "PATH" => "/bin", "NO_COLOR" => "1"}, tty: tty, stdin: tty, stdout: tty, stderr: tty, user: "root"}
    run = Task.async(fn -> Lepton.Shell.Exec.exec("script", ["-q", "-e", "log"], %Lepton.Shell{ctx: ctx}) end)
    seen = fn text -> Enum.any?(1..100, fn _ -> Capture.output(agent) =~ text || (Process.sleep(50) && false) end) end

    assert seen.("❯") or seen.("$ ")
    TTY.input(tty, "tty; stty size\r")
    assert seen.(~r"/dev/pts/\d+\r\n24 80")
    TTY.input(tty, "sleep 30\r")
    Process.sleep(300)
    TTY.input(tty, <<3>>)
    TTY.input(tty, "echo after-$((1 + 1))\r")
    assert seen.("after-2")
    TTY.set_size(tty, {30, 100})
    Process.sleep(200)
    TTY.input(tty, "stty size\r")
    assert seen.("30 100")
    TTY.input(tty, "exit 4\r")
    assert Task.await(run, 10_000) == 4
    assert TTY.mode(tty) == :cooked
    log = File.read!(Path.join(dir, "log"))
    assert log =~ "after-2" and log =~ "30 100"
    assert log =~ ~s([COMMAND_EXIT_CODE="4"])
  end

  test "scriptreplay plays back what script recorded, at its speed (-d faster, -m at most); classic and advanced timing", %{dir: dir} do
    home = tmp_dir("cli-home")
    sh("script -q -T t -c 'echo one; sleep 0.3; echo two' log > /dev/null", cwd: dir)
    {r, ms} = timed(fn -> sh("scriptreplay t log", cwd: dir) end)
    assert r == {"one\r\ntwo\r\n", 0}
    assert ms >= 250
    {r, ms} = timed(fn -> sh("scriptreplay -d 100 t log", cwd: dir) end)
    assert r == {"one\r\ntwo\r\n", 0}
    assert ms < 200
    assert {"one\r\ntwo\r\n", 0} = sh("scriptreplay -m 0.01 -t t -s log", cwd: dir)
    assert {"one\r\ntwo\r\n", 0} = sh("scriptreplay t log 50", cwd: dir)

    # input logged: advanced timing (O and I lines), -x in replays the input
    sh("echo 'echo hi-$((2 * 3))' | script -q -B io -T t2 > /dev/null", cwd: dir, home: home)
    timing = File.read!(Path.join(dir, "t2"))
    assert timing =~ ~r/^I \d+\.\d{6} \d+$/m and timing =~ ~r/^O \d+\.\d{6} \d+$/m
    {out, 0} = sh("scriptreplay -T t2 -B io -d 1000", cwd: dir)
    assert out =~ "hi-6\r\n" and not String.contains?(out, "\x04")
    assert {"echo hi-$((2 * 3))\n\x04", 0} = sh("scriptreplay -T t2 -B io -x in -d 1000", cwd: dir)
    sh("echo 'echo hey' | script -q -I in -O out -T t3 > /dev/null", cwd: dir, home: home)
    assert {"echo hey\n\x04", 0} = sh("scriptreplay -T t3 -I in -O out -x in -d 1000", cwd: dir)
    assert Lepton.ScriptReplay.parse_timing("0.5 3\nH 0.0 TERM xterm\nO 0.25 2\nI 1 4\nS 0.1 SIGWINCH\nnonsense\n") ==
             [{:out, 0.5, 3}, {:skip, 0.0, 0}, {:out, 0.25, 2}, {:in, 1.0, 4}, {:skip, 0.1, 0}]

    # mistakes
    assert {"", 1} = sh("scriptreplay", cwd: dir)
    assert {"", 1} = sh("scriptreplay no-such-timing", cwd: dir)
    assert {"", 1} = sh("scriptreplay -d 0 t log", cwd: dir)
    assert {"", 1} = sh("script -q -m classic -B x -T tx -c true", cwd: dir)
  end

  test "scriptreplay on a terminal: Space pauses, → steps, q stops; the terminal is cooked again", %{dir: dir} do
    File.write!(Path.join(dir, "log"), "Script started on 2027-01-02 10:00:00+00:00 [TERM=\"xterm\"]\nabcdef")
    File.write!(Path.join(dir, "timing"), "0.0 2\n5.0 2\n5.0 2\n")
    {:ok, tty} = TTY.start(backend: {Capture, nil})
    {_, agent} = :sys.get_state(tty).backend
    ctx = %Lepton.Ctx{cwd: dir, env: %{"HOME" => dir}, tty: tty, stdin: tty, stdout: tty, stderr: tty, user: "root"}
    run = Task.async(fn -> Lepton.Shell.Exec.exec("scriptreplay", ["timing", "log"], %Lepton.Shell{ctx: ctx}) end)
    seen = fn text -> Enum.any?(1..60, fn _ -> Capture.output(agent) == text || (Process.sleep(25) && false) end) end

    assert seen.("ab")
    TTY.input(tty, " ")
    Process.sleep(100)
    # (paused: → shows the next step at once, not 5 s later)
    TTY.input(tty, "\e[C")
    assert seen.("abcd")
    TTY.input(tty, "q")
    assert Task.await(run, 2000) == 0
    assert Capture.output(agent) == "abcd"
    assert TTY.mode(tty) == :cooked
  end
end
