defmodule Lepton.BackupTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Backup
  alias Lepton.Backup.Rollback

  # A data partition (as /persist is laid out), the backups' state, and a drive.
  setup do
    root = tmp_dir("bkpersist")
    state = tmp_dir("bkstate")
    drive = tmp_dir("bkdrive")
    System.put_env("LEPTON_PERSIST_ROOT", root)
    System.put_env("LEPTON_STATE_DIR", state)
    on_exit(fn -> System.delete_env("LEPTON_PERSIST_ROOT"); System.delete_env("LEPTON_STATE_DIR") end)

    for d <- ~w(lepton/homes lepton/backup root home/alice/notes srv/empty lost+found), do: File.mkdir_p!(Path.join(root, d))
    File.write!(Path.join(root, "lepton/passwd"), "alice:x:1000:1000::/home/alice:/bin/lsh\n")
    File.write!(Path.join(root, "home/alice/notes/today.txt"), "hello alice, a secret plan\n")
    File.write!(Path.join(root, "root/run.sh"), "#!/bin/sh\necho hi\n")
    File.chmod!(Path.join(root, "root/run.sh"), 0o750)
    File.touch!(Path.join(root, "root/run.sh"), 1_700_000_000)
    File.ln_s!("notes/today.txt", Path.join(root, "home/alice/today"))
    # (a sparse file: 5 MiB of nothing, then a word)
    {:ok, fd} = :file.open(Path.join(root, "home/alice/disk.raw"), [:write, :raw, :binary])
    :ok = :file.pwrite(fd, 5 * 1024 * 1024, "end")
    :file.close(fd)
    # Never backed up: images, the backups' own state, lost+found.
    File.write!(Path.join(root, "lepton/homes/bob.img"), "IMAGE")
    File.write!(Path.join(root, "lepton/backup/keys"), "KEYS")
    File.write!(Path.join(root, "lost+found/x"), "lost")
    %{root: root, drive: drive, state: state}
  end

  defp files(dir) do
    for p <- Path.wildcard(Path.join(dir, "**"), match_dot: true), File.regular?(p), do: p
  end

  defp tree(dir) do
    for p <- Path.wildcard(Path.join(dir, "**"), match_dot: true), into: %{} do
      {:ok, st} = File.lstat(p, time: :posix)
      what = case st.type do
        :regular -> {:file, File.read!(p)}
        :symlink -> {:link, File.read_link!(p)}
        :directory -> :dir
      end
      {Path.relative_to(p, dir), what}
    end
  end

  test "a snapshot and its files back: contents, modes, links, times, holes; encrypted; only what changed is stored", %{root: root, drive: drive} do
    {:ok, repo, recovery} = Backup.init(drive, "correct horse")
    assert recovery =~ ~r/^[A-Z0-9]{4}(-[A-Z0-9]{4})+$/
    assert File.dir?(Path.join(drive, "lepton-backups/data"))

    {:ok, s1} = Backup.snapshot_data(repo)
    {:ok, %{entries: entries}} = Backup.load(repo, s1)
    paths = Enum.map(entries, &elem(&1, 0))
    assert "home/alice/notes/today.txt" in paths and "root/run.sh" in paths and "srv/empty" in paths
    refute Enum.any?(paths, &(&1 =~ ~r/bob\.img|lepton\/backup|lost\+found/))

    # Encrypted: no file's text, nor its name, is on the drive.
    for f <- files(drive), do: refute(File.read!(f) =~ "secret plan" or f =~ "today")
    # The sparse file's 5 MiB of zeros take no room.
    assert s1.stored < 100_000

    # Nothing changed: nothing new stored. One file changed: just it.
    {:ok, s2} = Backup.snapshot_data(repo)
    assert s2.stored == 0
    File.write!(Path.join(root, "home/alice/notes/today.txt"), "hello alice, a new plan\n")
    {:ok, s3} = Backup.snapshot_data(repo)
    assert s3.stored == byte_size("hello alice, a new plan\n")
    assert Enum.map(Backup.list(repo), & &1.name) == [s1.name, s2.name, s3.name]

    # The first one, back as it was.
    dest = tmp_dir("bkout")
    {:ok, _} = Backup.write_entries(repo, entries, &Path.join(dest, &1))
    assert File.read!(Path.join(dest, "home/alice/notes/today.txt")) == "hello alice, a secret plan\n"
    assert File.read_link!(Path.join(dest, "home/alice/today")) == "notes/today.txt"
    {:ok, st} = File.stat(Path.join(dest, "root/run.sh"), time: :posix)
    assert Bitwise.band(st.mode, 0o777) == 0o750 and st.mtime == 1_700_000_000
    assert File.dir?(Path.join(dest, "srv/empty"))
    raw = File.read!(Path.join(dest, "home/alice/disk.raw"))
    assert byte_size(raw) == 5 * 1024 * 1024 + 3 and binary_part(raw, 5 * 1024 * 1024, 3) == "end"
  end

  test "a repository opens with its password or its recovery key on another machine; nothing else does", %{drive: drive, state: state} do
    {:ok, repo, recovery} = Backup.init(drive, "correct horse")
    {:ok, _} = Backup.snapshot_data(repo)
    assert {:ok, %{id: id}} = Backup.open(drive)

    # Another machine: no key kept.
    File.rm_rf!(Path.join(state, "backup/keys"))
    assert {:locked, _} = Backup.open(drive)
    assert {:error, "wrong password" <> _} = Backup.unlock(drive, "battery staple")
    assert {:ok, %{id: ^id} = again} = Backup.unlock(drive, "correct horse")
    assert [%{kind: :data}] = Backup.list(again)
    # (kept from then on)
    assert {:ok, _} = Backup.open(drive)

    File.rm_rf!(Path.join(state, "backup/keys"))
    typed = recovery |> String.downcase() |> String.replace("-", " ")
    assert {:ok, %{id: ^id}} = Backup.unlock(drive, typed)

    # A key that isn't the repository's reads nothing.
    other = %{again | key: :crypto.strong_rand_bytes(64)}
    assert Backup.list(other) == []
  end

  test "rolling back: staged while it runs, swapped in at the next start; homes' images and the backups kept; undo swaps back", %{root: root, drive: drive} do
    {:ok, repo, _} = Backup.init(drive, "pw")
    {:ok, s} = Backup.snapshot_data(repo)
    before = tree(root) |> Map.drop(Enum.filter(Map.keys(tree(root)), &String.starts_with?(&1, "lost+found")))

    # Changed since: a file edited, one deleted, one made, an image grown.
    File.write!(Path.join(root, "home/alice/notes/today.txt"), "changed\n")
    File.rm!(Path.join(root, "root/run.sh"))
    File.write!(Path.join(root, "home/alice/new.txt"), "new\n")
    File.write!(Path.join(root, "lepton/homes/bob.img"), "IMAGE, GROWN")
    changed = tree(root)

    {:ok, %{files: n, locked: []}} = Rollback.stage(repo, s)
    assert n > 5
    assert {_, _} = Rollback.pending(root)
    # Nothing in use changed yet.
    assert Map.drop(tree(root), Enum.filter(Map.keys(tree(root)), &String.starts_with?(&1, ".lepton-restore"))) == changed

    assert {:ok, {name, _}, []} = Rollback.swap(root, ["lepton/homes", "lepton/backup"])
    assert name == s.name
    assert Rollback.pending(root) == nil
    now = tree(root)
    assert now["home/alice/notes/today.txt"] == {:file, "hello alice, a secret plan\n"}
    assert now["root/run.sh"] == {:file, "#!/bin/sh\necho hi\n"}
    refute Map.has_key?(now, "home/alice/new.txt")
    # (kept as they are now)
    assert now["lepton/homes/bob.img"] == {:file, "IMAGE, GROWN"}
    assert now["lepton/backup/keys"] == {:file, "KEYS"}
    assert now["lost+found/x"] == {:file, "lost"}
    for {k, v} <- before, not String.starts_with?(k, "lepton/homes"), not String.starts_with?(k, ".lepton"), do: assert(now[k] == v, k)

    # Undo: what was replaced, at the next start again.
    assert {:ok, _} = Rollback.undo()
    assert {:ok, _, _} = Rollback.swap(root, ["lepton/homes", "lepton/backup"])
    after_undo = tree(root)
    assert after_undo["home/alice/notes/today.txt"] == {:file, "changed\n"}
    assert after_undo["home/alice/new.txt"] == {:file, "new\n"}
    refute Map.has_key?(after_undo, "root/run.sh")

    # A staged rollback can be cancelled; an unfinished one is never swapped in.
    {:ok, _} = Rollback.stage(repo, s)
    assert :ok = Rollback.cancel()
    assert Rollback.swap(root) == :none
    File.mkdir_p!(Path.join(root, ".lepton-restore/half"))
    assert Rollback.swap(root) == :none
    refute File.exists?(Path.join(root, ".lepton-restore"))
  end

  test "pruning keeps the last of each day, week and month, and frees what no snapshot uses", %{root: root, drive: drive} do
    day = 86_400
    t0 = 1_780_000_000
    snaps = for i <- 0..59, do: %{name: "d#{i}", kind: :data, host: "h", time: t0 + i * day}
    oses = for i <- 1..12, do: %{name: "o#{i}", kind: :os, host: "h", time: t0 + i}
    kept = Backup.keep(snaps ++ oses)
    # The last 7 days all kept; old ones only as their week's or month's last.
    for i <- 53..59, do: assert(MapSet.member?(kept, "d#{i}"))
    # (and all of the last 24 hours)
    hourly = for i <- 1..5, do: %{name: "h#{i}", kind: :data, host: "h", time: t0 + 59 * day + i * 3600}
    kept_h = Backup.keep(snaps ++ hourly)
    for i <- 1..5, do: assert(MapSet.member?(kept_h, "h#{i}"))
    assert MapSet.member?(kept_h, "d59")
    refute MapSet.member?(kept, "d1")
    assert Enum.count(kept, &String.starts_with?(&1, "d")) < 25
    assert Enum.count(kept, &String.starts_with?(&1, "o")) == 10

    {:ok, repo, _} = Backup.init(drive, "pw")
    File.write!(Path.join(root, "root/big.bin"), :crypto.strong_rand_bytes(300_000))
    {:ok, s1} = Backup.snapshot_data(repo)
    File.rm!(Path.join(root, "root/big.bin"))
    {:ok, s2} = Backup.snapshot_data(repo)
    assert {:ok, 1, freed} = Backup.prune(repo, only: [s1.name])
    assert freed > 300_000
    assert [%{name: n}] = Backup.list(repo)
    assert n == s2.name
    {:ok, %{entries: e}} = Backup.load(repo, s2)
    assert {:ok, _} = Backup.write_entries(repo, e, &Path.join(tmp_dir("bkout2"), &1))
  end

  test "OS snapshots: one per build, and a kept release written back to the OS partition", %{drive: drive} do
    alias Lepton.Install.GPT
    {:ok, repo, _} = Backup.init(drive, "pw")
    files = fn r -> [{"BOOT/INFO", "Lepton OS 1.#{r}.0 aarch64\nbuild b#{r}\n"}, {"BOOT/VMLINUZ", "KERNEL-#{r}"}, {"BOOT/INITRD.IMG", "INITRD-#{r}" <> :crypto.strong_rand_bytes(2_500_000)}, {"EFI/BOOT/BOOTAA64.EFI", "MZgrub"}] end
    one = files.(1)
    assert {:ok, %{release: "1.1.0", build: "b1"} = s} = Backup.snapshot_os(repo, one)
    assert {:ok, :kept_already, _} = Backup.snapshot_os(repo, one)
    assert {:ok, ^one} = Backup.os_files(repo, s)

    # A disk with release "two" installed; the kept one goes back on it.
    path = Path.join(tmp_dir("bkimg"), "disk.img")
    {:ok, fd} = :file.open(path, [:read, :write, :raw, :binary])
    :ok = :file.pwrite(fd, 1024 * 1024 * 1024 - 1, <<0>>)
    media = tmp_dir("bkmedia")
    for d <- ~w(boot/grub .disk EFI/BOOT), do: File.mkdir_p!(Path.join(media, d))
    File.write!(Path.join(media, "boot/grub/grub.cfg"), "menuentry Lepton {}\n")
    File.write!(Path.join(media, ".disk/info"), "Lepton OS 1.2.0 aarch64\n")
    File.write!(Path.join(media, "EFI/BOOT/BOOTAA64.EFI"), "MZgrub")
    File.write!(Path.join(media, "boot/vmlinuz"), "KERNEL-two")
    File.write!(Path.join(media, "boot/initrd.img"), "INITRD-two")
    {:ok, out} = StringIO.open("")
    ctx = %Lepton.Ctx{stdout: out, stderr: out}
    disk = %{path: path, bytes: 1024 * 1024 * 1024, model: "test"}
    Lepton.Installer.install(ctx, disk, media)
    existing = Lepton.Installer.existing(disk)
    region = fn -> {:ok, d} = :file.pread(fd, existing.os.first * 512, 8 * 1024 * 1024); d end
    assert region.() =~ "INITRD-two"

    {:ok, kept} = Backup.os_files(repo, s)
    assert {:ok, "b1"} = Lepton.Installer.write_os_files(ctx, disk, existing, kept)
    assert region.() =~ "INITRD-1" and region.() =~ "build b1"
    refute region.() =~ "INITRD-two"
    assert [_, %{name: "LEPTON-DATA"}] = GPT.read(fd)
  end

  test "the backup command: init, back up, list, files out of a snapshot", %{drive: drive} do
    run = fn cmd, stdin ->
      {:ok, err} = StringIO.open("")
      {:ok, input} = StringIO.open(stdin)
      {out, status} = sh(cmd, stdin: input, stderr: err)
      {out, StringIO.flush(err), status}
    end

    assert {out, "", 0} = run.("backup init #{drive} --password-stdin", "correct horse\n")
    assert out =~ "recovery key" and out =~ "backup on"
    assert {_, err, 1} = run.("backup init #{drive} --password-stdin", "x\n")
    assert err =~ "is a backup repository already"

    assert {out, "", 0} = run.("backup -r #{drive}", "")
    assert out =~ ~r/Backed up \d+ files and folders/
    assert {"", "", 0} = run.("backup -q -r #{drive}", "")
    assert {out, _, 0} = run.("backup list -r #{drive}", "")
    assert out =~ ~r/   1  \d{4}-\d\d-\d\d \d\d:\d\d  data  /
    assert out =~ ~r/   2  /

    dest = tmp_dir("bkcli")
    assert {out, "", 0} = run.("backup restore 1 /home/alice/notes -t #{dest} -r #{drive}", "")
    assert out =~ "Restored"
    assert File.read!(Path.join(dest, "home/alice/notes/today.txt")) == "hello alice, a secret plan\n"
    assert {_, err, 1} = run.("backup restore 1 /nowhere -t #{dest} -r #{drive}", "")
    assert err =~ "nothing in that snapshot"
    # (rolling the whole partition back asks first; without a terminal, -y)
    assert {_, err, 1} = run.("backup restore latest -r #{drive}", "")
    assert err =~ "-y"
    assert {_, err, 2} = run.("backup frobnicate", "")
    assert err =~ "usage: backup"

    # A release: Lepton itself put back (here, running live, there's no OS partition to put it on).
    {:ok, repo} = Backup.open(drive)
    {:ok, _} = Backup.snapshot_os(repo, [{"BOOT/INFO", "Lepton OS 1.1.0 aarch64\nbuild b1\n"}, {"BOOT/VMLINUZ", "K"}])
    assert {_, err, 1} = run.("backup restore 1.1.0 -y -r #{drive}", "")
    assert err =~ "Lepton isn't installed here"
    assert {_, err, 1} = run.("backup restore 9.9.9 -y -r #{drive}", "")
    assert err =~ "no release 9.9.9 is kept"

    # Off by default: the hourly run (cron) makes none.
    count = fn -> {:ok, repo} = Backup.open(drive); length(Backup.list(repo)) end
    n = count.()
    assert {out, _, 0} = run.("backup status", "")
    assert out =~ "Backups are off"
    assert {"", "", 0} = run.("backup --scheduled", "")
    assert count.() == n

    # On: one when a day has passed since the last; not again until then.
    assert {out, _, 0} = run.("backup on -r #{drive}", "")
    assert out =~ "Backups are on, to #{drive}/lepton-backups"
    File.rm(Path.join(Backup.state_dir(), "last"))
    assert {"", "", 0} = run.("backup --scheduled", "")
    assert count.() == n + 1
    assert {"", "", 0} = run.("backup --scheduled", "")
    assert count.() == n + 1
    Backup.set_last(System.os_time(:second) - 25 * 3600)
    assert {"", "", 0} = run.("backup --scheduled", "")
    assert count.() == n + 2
    assert {out, _, 0} = run.("backup status", "")
    assert out =~ "Backups are on" and out =~ "The last backup:"

    assert {out, _, 0} = run.("backup off", "")
    assert out =~ "Backups are off"
    Backup.set_last(0)
    assert {"", "", 0} = run.("backup --scheduled", "")
    assert count.() == n + 2
  end

  test "paths as they are now, as a snapshot names them" do
    entries = [{"home/alice/a.txt", :file}, {"notes", :dir}]
    assert Lepton.Backup.CLI.in_snapshot("/home/alice/a.txt", "/", entries) == "home/alice/a.txt"
    assert Lepton.Backup.CLI.in_snapshot("a.txt", "/home/alice", entries) == "home/alice/a.txt"
    assert Lepton.Backup.CLI.in_snapshot("/var/lib/lepton/passwd", "/", entries) == "lepton/passwd"
    assert Lepton.Backup.CLI.in_snapshot("/root", "/", entries) == "root"
    assert Lepton.Backup.CLI.in_snapshot("notes", "/tmp", entries) == "notes"
    assert Lepton.Backup.CLI.in_snapshot("/persist/srv/x", "/", entries) == "srv/x"
  end
end
