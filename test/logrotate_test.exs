defmodule Lepton.LogrotateTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Logrotate

  defp at(y, mo, d, h \\ 12), do: NaiveDateTime.new!(y, mo, d, h, 0, 0)

  test "the configuration: globals inherited by blocks, several paths, include of a folder, scripts, errors" do
    dir = tmp_dir("lrconf")
    File.mkdir_p!(Path.join(dir, "d"))
    File.write!(Path.join(dir, "d/app"), """
    /var/log/app/*.log "/var/log/with space.log" {
        daily
        rotate 7
        size 10M
        postrotate
            kill -HUP $(cat /run/app.pid)
        endscript
    }
    """)
    File.write!(Path.join(dir, "d/skipped~"), "garbage {")
    File.write!(Path.join(dir, "main.conf"), """
    # comment
    weekly
    rotate 4
    compress
    include #{dir}/d

    /var/log/other.log {
        nocompress
        create 0640 root adm
    }
    """)

    assert {:ok, [app, other]} = Logrotate.read([Path.join(dir, "main.conf")])
    assert app.patterns == ["/var/log/app/*.log", "/var/log/with space.log"]
    assert %{interval: :daily, rotate: 7, size: 10_485_760, compress: true} = app.opts
    assert app.opts.postrotate =~ "kill -HUP $(cat /run/app.pid)"
    assert %{interval: :weekly, rotate: 4, compress: false, create: %{mode: 0o640, owner: "root", group: "adm"}} = other.opts
    File.write!(Path.join(dir, "bad.conf"), "frobnicate\n/x {\nrotate many\n}\n")
    assert {:error, msg} = Logrotate.read([Path.join(dir, "bad.conf")])
    assert msg =~ "bad.conf:1: unknown directive frobnicate" and msg =~ "bad.conf:3: many isn't a number"
    assert Logrotate.strftime("-%Y%m%d-%H", at(2026, 3, 4, 5)) == "-20260304-05"
  end

  test "when a log is due: the interval since the last rotation, size, minsize, maxsize, empty, first seen" do
    dir = tmp_dir("lrdue")
    f = Path.join(dir, "a.log")
    File.write!(f, String.duplicate("x", 2000))
    base = Map.merge(Logrotate.directive(["weekly"]) |> elem(1) |> Map.new(), %{size: nil, minsize: nil, maxsize: nil, ifempty: true})
    o = Map.merge(%{interval: :weekly, rotate: 4, size: nil, minsize: nil, maxsize: nil, ifempty: true}, base)
    state = %{f => at(2026, 11, 23)}
    # same ISO week: not due; the next week: due
    refute Logrotate.due?(f, o, state, at(2026, 11, 29), false)
    assert Logrotate.due?(f, o, state, at(2026, 11, 30), false)
    refute Logrotate.due?(f, %{o | interval: :daily}, state, at(2026, 11, 23, 23), false)
    assert Logrotate.due?(f, %{o | interval: :daily}, state, at(2026, 11, 24, 0), false)
    assert Logrotate.due?(f, %{o | interval: :monthly}, state, at(2026, 12, 1), false)
    # first seen: not rotated
    refute Logrotate.due?(f, o, %{}, at(2026, 11, 30), false)
    assert Logrotate.due?(f, %{o | size: 1000}, %{}, at(2026, 11, 23), false)
    refute Logrotate.due?(f, %{o | size: 5000}, state, at(2026, 11, 30), false)
    assert Logrotate.due?(f, %{o | maxsize: 1000}, state, at(2026, 11, 24), false)
    refute Logrotate.due?(f, %{o | minsize: 5000}, state, at(2026, 11, 30), false)
    File.write!(f, "")
    refute Logrotate.due?(f, %{o | ifempty: false}, state, at(2026, 11, 30), true)
    assert Logrotate.due?(f, o, state, at(2026, 11, 24), true)
  end

  defp entry(patterns, opts), do: %{patterns: patterns, opts: Map.merge(%{interval: :daily, rotate: 3, size: nil, minsize: nil, maxsize: nil, maxage: nil, missingok: false, ifempty: true, compress: false, delaycompress: false, create: nil, copytruncate: false, copy: false, dateext: false, dateformat: "-%Y%m%d", extension: "", olddir: nil, start: 1, sharedscripts: false, prerotate: nil, postrotate: nil, firstaction: nil, lastaction: nil}, opts)}

  test "rotating: numbered and compressed, the oldest dropped; delaycompress; create; copytruncate; state" do
    dir = tmp_dir("lrrun")
    log = Path.join(dir, "app.log")
    state = Path.join(dir, "state")
    e = entry([log], %{compress: true, create: %{mode: 0o640, owner: nil, group: nil}})

    for day <- 1..5 do
      File.write!(log, "day #{day}\n")
      assert {:ok, _} = Logrotate.run([e], state: state, now: at(2026, 11, day), force: day > 1)
    end

    # day 1 was noted (first seen), days 2-5 rotated: 3 kept, compressed
    assert File.read!(log) == ""
    assert (File.stat!(log).mode |> Bitwise.band(0o777)) == 0o640
    assert :zlib.gunzip(File.read!(log <> ".1.gz")) == "day 5\n"
    assert :zlib.gunzip(File.read!(log <> ".3.gz")) == "day 3\n"
    refute File.exists?(log <> ".4.gz")
    assert File.read!(state) =~ ~r/^logrotate state -- version 2\n"#{Regex.escape(log)}" 2026-11-5-12:0:0\n$/

    # delaycompress: the newest left plain, the one before compressed
    log2 = Path.join(dir, "d.log")
    e2 = entry([log2], %{compress: true, delaycompress: true})
    File.write!(log2, "one\n")
    {:ok, _} = Logrotate.run([e2], state: state, now: at(2026, 11, 1), force: true)
    File.write!(log2, "two\n")
    {:ok, _} = Logrotate.run([e2], state: state, now: at(2026, 11, 2), force: true)
    assert File.read!(log2 <> ".1") == "two\n" and :zlib.gunzip(File.read!(log2 <> ".2.gz")) == "one\n"

    # copytruncate: the same file, emptied
    log3 = Path.join(dir, "keep.log")
    File.write!(log3, "lines\n")
    {:ok, f} = File.open(log3, [:append])
    {:ok, _} = Logrotate.run([entry([log3], %{copytruncate: true})], state: state, now: at(2026, 11, 1), force: true)
    IO.binwrite(f, "after\n")
    File.close(f)
    assert File.read!(log3 <> ".1") == "lines\n" and File.read!(log3) =~ "after"
  end

  test "dateext (one a period), olddir, globs, missingok, scripts with the log as $1, -d changes nothing" do
    dir = tmp_dir("lrdate")
    state = Path.join(dir, "state")
    File.mkdir_p!(Path.join(dir, "logs"))
    for n <- ["a", "b"], do: File.write!(Path.join(dir, "logs/#{n}.log"), "#{n}\n")
    ran = :ets.new(:ran, [:public, :bag])
    run = fn script, arg -> :ets.insert(ran, {script, arg}) && 0 end
    e = entry([Path.join(dir, "logs/*.log"), Path.join(dir, "missing.log")], %{dateext: true, compress: true, missingok: true, olddir: "old", postrotate: "reload", rotate: 2})

    # -d: what would happen, nothing done
    lines = :ets.new(:lines, [:public, :bag])
    assert {:ok, _} = Logrotate.run([e], state: state, now: at(2026, 11, 29), force: true, debug: true, run: run, say: &:ets.insert(lines, {&1}))
    assert File.exists?(Path.join(dir, "logs/a.log")) and not File.exists?(state) and :ets.tab2list(ran) == []
    assert Enum.any?(:ets.tab2list(lines), fn {l} -> l =~ "renaming #{dir}/logs/a.log to #{dir}/logs/old/a.log-20261129" end)

    assert {:ok, rotated} = Logrotate.run([e], state: state, now: at(2026, 11, 29), force: true, run: run)
    assert length(rotated) == 2
    assert :zlib.gunzip(File.read!(Path.join(dir, "logs/old/a.log-20261129.gz"))) == "a\n"
    assert Enum.sort(for {"reload", arg} <- :ets.tab2list(ran), do: Path.basename(arg)) == ["a.log", "b.log"]
    # the same day again: already rotated, an error for each; another day: kept to `rotate 2`
    File.write!(Path.join(dir, "logs/a.log"), "again\n")
    assert {:error, [msg | _], _} = Logrotate.run([entry([Path.join(dir, "logs/a.log")], %{dateext: true, compress: true, olddir: "old"})], state: state, now: at(2026, 11, 29), force: true)
    assert msg =~ "already exists"
    for d <- [30] do
      {:ok, _} = Logrotate.run([entry([Path.join(dir, "logs/a.log")], %{dateext: true, compress: true, olddir: "old", rotate: 2})], state: state, now: at(2026, 11, d), force: true)
    end

    File.write!(Path.join(dir, "logs/a.log"), "dec\n")
    {:ok, _} = Logrotate.run([entry([Path.join(dir, "logs/a.log")], %{dateext: true, compress: true, olddir: "old", rotate: 2})], state: state, now: at(2026, 12, 1), force: true)
    assert Path.wildcard(Path.join(dir, "logs/old/a.log-*")) |> Enum.map(&Path.basename/1) |> Enum.sort() == ["a.log-20261130.gz", "a.log-20261201.gz"]
    # not missingok: an error
    assert {:error, [m], _} = Logrotate.run([entry([Path.join(dir, "nope.log")], %{})], state: state, now: at(2026, 12, 2))
    assert m =~ "no such file"
  end

  test "the logrotate command and Lepton's own configuration; the system crontab runs it as root" do
    dir = tmp_dir("lrcmd")
    File.write!(Path.join(dir, "app.log"), "hello\n")
    File.write!(Path.join(dir, "lr.conf"), "#{dir}/app.log {\n  rotate 2\n  compress\n}\n")
    assert {_, 0} = sh("logrotate -s #{dir}/st lr.conf", cwd: dir)
    assert File.exists?(Path.join(dir, "app.log")) and not File.exists?(Path.join(dir, "app.log.1.gz"))
    assert {out, 0} = sh("logrotate -v -f -s #{dir}/st lr.conf", cwd: dir)
    assert out =~ "considering log #{dir}/app.log" and out =~ "compressing log with gzip"
    assert :zlib.gunzip(File.read!(Path.join(dir, "app.log.1.gz"))) == "hello\n"
    File.write!(Path.join(dir, "app.log"), "again\n")
    assert {out, 0} = sh("logrotate -d -f -s #{dir}/st lr.conf", cwd: dir)
    assert out =~ "debug"
    File.write!(Path.join(dir, "bad.conf"), "oops\n")
    assert {_, 1} = sh("logrotate bad.conf", cwd: dir)

    # Lepton's: /etc/logrotate.conf including /etc/logrotate.d (as shipped in rootfs/)
    etc = if File.exists?("/etc/logrotate.conf"), do: "/etc", else: "rootfs/etc"
    conf = File.read!(Path.join(etc, "logrotate.conf")) |> String.replace("include /etc/logrotate.d", "include #{Path.expand(etc)}/logrotate.d")
    File.write!(Path.join(dir, "lepton.conf"), conf)
    assert {:ok, entries} = Logrotate.read([Path.join(dir, "lepton.conf")])
    assert Enum.any?(entries, &("/var/log/messages" in &1.patterns and &1.opts.dateext and &1.opts.create == nil))
    assert {:ok, jobs} = Lepton.Cron.parse_system(File.read!(Path.join(etc, "crontab")))
    assert Enum.any?(jobs, fn {"root", j} -> j.command =~ "logrotate" and j.reboot == true end)
    assert Enum.any?(jobs, fn {"root", j} -> j.command =~ "logrotate" and j.minute == MapSet.new([17]) end)
  end

  test "the system crontab's lines name their user" do
    assert {:ok, [{"root", a}, {"alice", b}]} = Lepton.Cron.parse_system("""
    # comment
    PATH=/bin
    5 4 * * * root echo hi
    @daily alice backup --now
    """)
    assert a.command == "echo hi" and a.minute == MapSet.new([5]) and a.env == %{"PATH" => "/bin"}
    assert b.command == "backup --now"
  end

  # (Linux: flock(2) as Lepton takes it)
  @tag :native
  test "flock: runs the command holding the lock; -n and -w give up, -E sets the status; shared; the file made" do
    dir = tmp_dir("flock")
    assert {"held\n", 0} = sh("flock new.lock echo held", cwd: dir)
    assert File.exists?(Path.join(dir, "new.lock"))
    holder = Task.async(fn -> sh("flock busy.lock sleep 1.5", cwd: dir) end)
    Process.sleep(500)
    assert {"", 1} = sh("flock -n busy.lock echo no", cwd: dir)
    assert {"", 9} = sh("flock -n -E 9 busy.lock echo no", cwd: dir)
    t0 = System.monotonic_time(:millisecond)
    assert {"", 1} = sh("flock -w 0.3 busy.lock echo no", cwd: dir)
    assert System.monotonic_time(:millisecond) - t0 in 250..1200
    # without -n: waits, then runs
    assert {"after\n", 0} = sh("flock busy.lock echo after", cwd: dir)
    Task.await(holder, 10_000)
    # the command's status; -c; shared locks together
    assert {"", 3} = sh("flock x.lock lsh -c 'exit 3'", cwd: dir)
    assert {"a b\n", 0} = sh("flock x.lock -c 'echo a b'", cwd: dir)
    s1 = Task.async(fn -> sh("flock -s sh.lock sleep 0.8", cwd: dir) end)
    Process.sleep(300)
    assert {"also\n", 0} = sh("flock -s -n sh.lock echo also", cwd: dir)
    Task.await(s1, 10_000)
    assert {_, 64} = sh("flock", cwd: dir)
    assert {_, 64} = sh("flock 9", cwd: dir)
  end
end
