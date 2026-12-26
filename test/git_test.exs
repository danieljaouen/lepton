defmodule Lepton.GitTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Git
  alias Lepton.Git.{Index, Object, Pack, Repo}

  test "object hashes match upstream git" do
    assert Object.hash(:blob, "hello\n") == "ce013625030ba8dba906f756967f9e9ca394464a"
    assert Object.hash(:blob, "") == "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391"
    assert Object.hash(:tree, "") == "4b825dc642cb6eb9a060e54bf8d69288fbee4904"
  end

  test "init, add, commit, status, log, diff via the git command" do
    dir = tmp_dir("git")
    env = %{"HOME" => dotfiles_home()}
    assert {_, 0} = sh("git init -b main", cwd: dir, env: env)
    File.write!(Path.join(dir, "README.md"), "hello\n")
    assert {out, 0} = sh("git status", cwd: dir, env: env)
    assert out =~ "Untracked files"
    assert {_, 0} = sh("git add README.md && git commit -m 'first commit'", cwd: dir, env: env)
    assert {out, 0} = sh("git status", cwd: dir, env: env)
    assert out =~ "nothing to commit"
    File.write!(Path.join(dir, "README.md"), "hello\nworld\n")
    assert {out, 0} = sh("git diff", cwd: dir, env: env)
    assert out =~ "+world"
    assert {_, 0} = sh("git commit -a -m second", cwd: dir, env: env)
    assert {out, 0} = sh("git log --oneline", cwd: dir, env: env)
    assert out =~ "second" and out =~ "first commit"
    {full, 0} = sh("git rev-parse HEAD", cwd: dir, env: env)
    assert {short, 0} = sh("git rev-parse --short HEAD", cwd: dir, env: env)
    assert short == String.slice(full, 0, 7) <> "\n"
    assert {short10, 0} = sh("git rev-parse --verify --short=10 HEAD", cwd: dir, env: env)
    assert short10 == String.slice(full, 0, 10) <> "\n"
    assert {"", 1} = sh("git rev-parse -q --verify nosuchrev", cwd: dir, env: env)
    # (colour on, but output to a pipe: none, as git does; nor in log -p, show, diff, status)
    for cmd <- ["git log --oneline", "git log -p -1", "git log '--pretty=format:%C(red)%h%Creset'", "git show", "git status", "git branch"] do
      assert {out, 0} = sh(cmd, cwd: dir, env: env, color: true)
      refute out =~ "\e[", "colour codes from #{cmd}"
    end

    repo = Repo.open(dir)
    head = Git.head_sha(repo)
    c = Git.read_commit(repo, head)
    assert c.subject == "second"
    assert [_parent] = c.parents
    assert %{"README.md" => {"100644", blob}} = Git.flatten_tree(repo, c.tree)
    assert blob == Object.hash(:blob, "hello\nworld\n")
  end

  @tag :dotfiles
  test "aliases from the user's gitconfig; identity from the file it includes (~/.gitconfig.local)" do
    dir = tmp_dir("gitalias")
    # The dotfiles' gitconfig, which includes .gitconfig.local (kept out
    # of the dotfiles: the name and email are each machine's own).
    home = tmp_dir("gitaliashome")
    File.cp!(Path.join(dotfiles_home(), ".gitconfig"), Path.join(home, ".gitconfig"))
    File.write!(Path.join(home, ".gitconfig.local"), "[user]\n\tname = Test Person\n\temail = test@example.com\n")
    gitconfig = File.read!(Path.join(home, ".gitconfig"))
    # (a dotfiles' own [user], after the include, would win over it)
    File.write!(Path.join(home, ".gitconfig"), Regex.replace(~r/^\[user\][^\[]*/m, gitconfig, ""))
    env = %{"HOME" => home}

    sh("git init && touch a && git add a && git ci -m aliased", cwd: dir, env: env)
    assert {out, 0} = sh("git st", cwd: dir, env: env)
    assert out =~ "On branch"
    assert {out, 0} = sh("git gl", cwd: dir, env: env)
    assert out =~ "aliased"
    c = Git.read_commit(Repo.open(dir), Git.head_sha(Repo.open(dir)))
    assert {c.author_name, c.author_email} == {"Test Person", "test@example.com"}
  end

  test "branches, checkout and stash" do
    dir = tmp_dir("gitbr")
    repo = Repo.init(dir)
    File.write!(Path.join(dir, "f"), "1\n")
    Git.add(repo, [dir])
    {:ok, _} = Git.commit(repo, "one")
    :ok = Git.create_branch(repo, "feature")
    :ok = Git.checkout(repo, "feature")
    File.write!(Path.join(dir, "g"), "new\n")
    Git.add(repo, [dir])
    {:ok, _} = Git.commit(repo, "two")
    :ok = Git.checkout(repo, "main")
    refute File.exists?(Path.join(dir, "g"))
    File.write!(Path.join(dir, "f"), "changed\n")
    assert {:ok, _} = Git.stash(repo)
    assert File.read!(Path.join(dir, "f")) == "1\n"
    assert {:ok, _} = Git.stash_pop(repo)
    assert File.read!(Path.join(dir, "f")) == "changed\n"
  end

  # (git pull --rebase does this with the remote's branch)
  test "rebase: your commits on top of another branch's, unless they change what it changed" do
    dir = tmp_dir("gitrb")
    repo = Repo.init(dir)
    w = fn name, text -> File.mkdir_p!(Path.dirname(Path.join(dir, name))); File.write!(Path.join(dir, name), text) end
    w.("f", "1\n")
    w.("site/x", "x\n")
    Git.add(repo, [dir])
    {:ok, _} = Git.commit(repo, "one")
    :ok = Git.create_branch(repo, "up")
    :ok = Git.checkout(repo, "up")
    w.("site/x", "x2\n")
    Git.add(repo, [dir])
    {:ok, up} = Git.commit(repo, "upstream moves site")
    :ok = Git.checkout(repo, "main")
    w.("f", "mine\n")
    w.("new/g", "g\n")
    Git.add(repo, [dir])
    {:ok, a} = Git.commit(repo, "mine: f and g")
    File.rm!(Path.join(dir, "new/g"))
    Git.rm(repo, ["new/g"], true)
    {:ok, _} = Git.commit(repo, "mine: no g")

    env = %{"HOME" => dotfiles_home()}
    assert {out, 0} = sh("git rebase up", cwd: dir, env: env)
    assert out =~ "Successfully rebased 2 commits"
    [c2, c1] = Git.log(repo, 2)
    assert {c2.subject, c1.subject} == {"mine: no g", "mine: f and g"}
    assert c1.parents == [up] and c1.author == Git.read_commit(repo, a).author
    assert File.read!(Path.join(dir, "f")) == "mine\n" and File.read!(Path.join(dir, "site/x")) == "x2\n"
    refute File.exists?(Path.join(dir, "new/g"))
    assert Git.clean?(repo)
    assert Git.resolve_ref(repo, "ORIG_HEAD") || File.exists?(Path.join(repo.git_dir, "ORIG_HEAD"))
    assert {"Current branch is up to date.\n", 0} = sh("git rebase up", cwd: dir, env: env)

    # The same file changed on both sides: refused, nothing changed.
    :ok = Git.checkout(repo, "up")
    w.("f", "theirs\n")
    Git.add(repo, [dir])
    {:ok, _} = Git.commit(repo, "upstream changes f")
    :ok = Git.checkout(repo, "main")
    head = Git.head_sha(repo)
    assert {:error, why} = Git.rebase(repo, Git.rev_parse(repo, "up"))
    assert why =~ "f was changed upstream too"
    assert Git.head_sha(repo) == head and File.read!(Path.join(dir, "f")) == "mine\n"
    assert {_, 1} = sh("git rebase -i up", cwd: dir, env: env)
  end

  # An HTTP server that sends `body` in `pieces`, `gap` milliseconds apart (chunked).
  defp trickle(body, pieces, gap) do
    {:ok, l} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(l)

    spawn_link(fn ->
      {:ok, s} = :gen_tcp.accept(l)
      {:ok, _request} = :gen_tcp.recv(s, 0, 5000)
      :gen_tcp.send(s, "HTTP/1.1 200 OK\r\nContent-Type: application/x-git-upload-pack-advertisement\r\nTransfer-Encoding: chunked\r\n\r\n")
      size = div(byte_size(body) + pieces - 1, pieces)

      for i <- 0..(pieces - 1), (start = i * size) < byte_size(body) do
        piece = binary_part(body, start, min(size, byte_size(body) - start))
        Process.sleep(gap)
        :gen_tcp.send(s, Integer.to_string(byte_size(piece), 16) <> "\r\n" <> piece <> "\r\n")
      end

      :gen_tcp.send(s, "0\r\n\r\n")
      Process.sleep(500)
      :gen_tcp.close(s)
    end)

    "http://127.0.0.1:#{port}/repo.git"
  end

  test "HTTP remotes: an answer that keeps coming takes as long as it takes; one that stops is given up" do
    alias Lepton.Git.Remote
    sha = String.duplicate("ab", 20)
    advert = Remote.pkt("# service=git-upload-pack\n") <> Remote.flush() <> Remote.pkt("#{sha} HEAD\0multi_ack\n") <> Remote.pkt("#{sha} refs/heads/main\n") <> Remote.flush()

    # 6 pieces, 300 ms apart: 1.8 s in all, longer than the 1 s allowed without a byte.
    assert {:ok, [{"HEAD", ^sha}, {"refs/heads/main", ^sha}], _caps} = Remote.ls_remote(trickle(advert, 6, 300), "git-upload-pack", idle_ms: 1000)
    # A stall longer than that: given up, saying so.
    assert {:error, "network error: nothing received for 1 second"} = Remote.ls_remote(trickle(advert, 2, 1500), "git-upload-pack", idle_ms: 1000)

    # The progress line, in a terminal: from 1 MiB, a tenth of a MiB at a time; a newline at the end.
    {:ok, tty} = Lepton.TTY.start(backend: {Lepton.TTY.Capture, nil})
    progress = Remote.progress(%Lepton.Ctx{tty: tty, stderr: tty})
    for n <- [1000, 2_000_000, 2_010_000, 3_000_000], do: progress.(n)
    progress.(:done)
    {_, agent} = :sys.get_state(tty).backend
    assert Lepton.TTY.Capture.output(agent) =~ ~r/^\rReceiving objects: 1\.9 MiB\rReceiving objects: 2\.9 MiB\r?\n$/
    assert Remote.progress(%Lepton.Ctx{tty: tty, stderr: tty}, true) == nil and Remote.progress(%Lepton.Ctx{}) == nil
  end

  test "stash push PATH...: just those changes put aside (staged ones too), the rest left as they are; pop brings them back" do
    dir = tmp_dir("gitstashpath")
    run = fn cmd, cwd -> sh(cmd <> " 2>&1", cwd: cwd) end
    File.mkdir_p!(Path.join(dir, "sub"))
    for f <- ~w(a b sub/c), do: File.write!(Path.join(dir, f), "#{f}\n")
    run.("git init && git add a b sub && git commit -m one", dir)
    for f <- ~w(a b sub/c), do: File.write!(Path.join(dir, f), "#{f} changed\n")
    run.("git add b", dir)

    # From a folder below: paths are from where you are.
    assert {"Saved working directory" <> _, 0} = run.("git stash push -m only ../b c", Path.join(dir, "sub"))
    assert File.read!(Path.join(dir, "a")) == "a changed\n"
    assert File.read!(Path.join(dir, "b")) == "b\n" and File.read!(Path.join(dir, "sub/c")) == "sub/c\n"
    assert {status, 0} = run.("git status --short", dir)
    assert status =~ "a" and not (status =~ "b") and not (status =~ "c")
    assert {"stash@{0}: On main: only\n", 0} = run.("git stash list", dir)
    # nothing changed there: nothing to save
    assert {"No local changes to save" <> _, 1} = run.("git stash push -- b", dir)

    assert {_, 0} = run.("git stash pop", dir)
    for f <- ~w(a b sub/c), do: assert(File.read!(Path.join(dir, f)) == "#{f} changed\n")
  end

  test "reset --soft / --mixed / --hard HEAD~1, ORIG_HEAD; stash, catch up with the remote, stash pop merges" do
    dir = tmp_dir("gitreset")
    run = fn cmd -> sh(cmd <> " 2>&1", cwd: dir) end
    lines = Enum.map_join(1..6, &"#{&1}\n")
    File.write!(Path.join(dir, "a"), lines)
    run.("git init && git add a && git commit -m one")
    # the remote's next commit (as if fetched): origin/main
    run.("sed -i 's/^1$/1 upstream/' a && git commit -am upstream")
    File.mkdir_p!(Path.join(dir, ".git/refs/remotes/origin"))
    {upstream, 0} = run.("git rev-parse HEAD")
    File.write!(Path.join(dir, ".git/refs/remotes/origin/main"), upstream)
    assert {"HEAD is now at " <> _, 0} = run.("git reset --hard HEAD~1")
    assert File.read!(Path.join(dir, "a")) == lines

    # a local commit: now the branches have diverged
    run.("echo local > b && sed -i 's/^6$/6 local/' a && git add . && git commit -m local")
    assert {out, 0} = run.("git status")
    assert out =~ "have diverged"

    # roll it back, keeping its changes staged; put them aside
    assert {_, 0} = run.("git reset --soft HEAD~1")
    assert {"M  a\nA  b\n", 0} = run.("git status --short")
    assert {"Saved working directory" <> _, 0} = run.("git stash")
    assert {"", 0} = run.("git status --short")
    refute File.exists?(Path.join(dir, "b"))
    assert {"stash@{0}: WIP on main:" <> _, 0} = run.("git stash list")

    # catch up, and bring them back: both changes to a, merged
    assert {_, 0} = run.("git merge origin/main")
    assert {"Dropped stash@{0}" <> _, 0} = run.("git stash pop")
    assert File.read!(Path.join(dir, "a")) == "1 upstream\n2\n3\n4\n5\n6 local\n"
    assert File.read!(Path.join(dir, "b")) == "local\n"
    assert {"A  b\n M a\n", 0} = run.("git status --short")
    assert {"", 0} = run.("git stash list")

    # --hard throws a commit away (files staged since too); ORIG_HEAD brings it back
    run.("git add . && git commit -m again")
    assert {_, 0} = run.("git reset --hard HEAD~1")
    refute File.exists?(Path.join(dir, "b"))
    assert File.read!(Path.join(dir, "a")) =~ "6\n"
    assert {_, 0} = run.("git reset --hard ORIG_HEAD")
    assert File.read!(Path.join(dir, "b")) == "local\n"
    run.("echo new > c && git add c")
    assert {_, 0} = run.("git reset --hard")
    refute File.exists?(Path.join(dir, "c"))

    # --mixed (the default): the commit's changes, unstaged
    assert {"Unstaged changes after reset:\nM\ta\n", 0} = run.("git reset HEAD~1")
    assert {" M a\n?? b\n", 0} = run.("git status --short")
    assert {_, 128} = run.("git reset --hard HEAD~9")
  end

  test "diff, show and log --stat and --shortstat" do
    dir = tmp_dir("gitstat")
    run = fn cmd -> sh(cmd, cwd: dir) end
    run.("git init && printf '1\\n2\\n3\\n' > a && echo x > long-name.txt && git add . && git commit -qm one")
    run.("printf '1\\nTWO\\n3\\n4\\n' > a && rm long-name.txt")
    stat = " a             | 3 ++-\n long-name.txt | 1 -\n 2 files changed, 2 insertions(+), 2 deletions(-)\n"
    assert {^stat, 0} = run.("git diff --stat")
    assert {" 2 files changed, 2 insertions(+), 2 deletions(-)\n", 0} = run.("git diff --shortstat")
    run.("git commit -qam two")
    assert {out, 0} = run.("git show --stat")
    assert out =~ "two\n" and String.ends_with?(out, "\n" <> stat)
    refute out =~ "@@"
    # REV:PATH: a file as a commit has it (show, cat-file); a directory lists
    assert {"1\n2\n3\n", 0} = run.("git show HEAD~1:a")
    assert {"1\nTWO\n3\n4\n", 0} = run.("git show HEAD:a")
    assert {"x\n", 0} = run.("git cat-file -p HEAD^:long-name.txt")
    assert {"tree HEAD~1:\n\na\nlong-name.txt\n", 0} = run.("git show HEAD~1:")
    assert {_, s} = sh("git show HEAD:long-name.txt 2>&1", cwd: dir)
    assert s != 0
    # stash pop -q: quietly
    run.("echo 5 >> a && git stash -q")
    assert {"", 0} = run.("git stash pop -q")
    assert File.read!(Path.join(dir, "a")) == "1\nTWO\n3\n4\n5\n"
    run.("git checkout -- a")
    assert {out, 0} = run.("git log --stat --oneline")
    assert out =~ "one\n\n a             | 3 +++\n long-name.txt | 1 +\n 2 files changed, 4 insertions(+)\n"
    # (a big change: the bar scaled to 80 columns)
    File.write!(Path.join(dir, "a"), Enum.map_join(1..300, &"#{&1}\n"))
    assert {out, 0} = run.("git diff --stat")
    [line | _] = String.split(out, "\n")
    assert String.length(line) <= 80 and line =~ ~r/^ a \| \d+ \+{10,}-+$/
  end

  test "a change in the same second as the commit, the same size, is still seen (racily clean files)" do
    dir = tmp_dir("gitracy")
    assert {_, 0} = sh("git init && echo 1 > v && git add v && git commit -qm one && echo 2 > v", cwd: dir)
    assert {" M v\n", 0} = sh("git status --short", cwd: dir)
    assert {"", 0} = sh("git commit -qam two", cwd: dir)
    assert {"two\n", 0} = sh("git log -1 --pretty=format:%s", cwd: dir)
    assert {"two\n", 0} = sh("git log -1 --pretty=format:%B", cwd: dir)
  end

  test "git log PATH: the commits that change it (after --, or a path that's there); a folder; from a subfolder" do
    dir = tmp_dir("gitlogpath")
    assert {_, 0} = sh("git init -q && echo a > f && mkdir d && echo x > d/x && git add f d && git commit -qm one", cwd: dir)
    assert {_, 0} = sh("echo b >> f && git commit -qam two", cwd: dir)
    assert {_, 0} = sh("echo y >> d/x && git commit -qam three", cwd: dir)
    assert {_, 0} = sh("echo z > g && git add g && git commit -qm four", cwd: dir)
    log = fn args, cwd -> sh("git log --pretty=format:%s " <> args, cwd: cwd) end

    assert {"two\none\n", 0} = log.("-- f", dir)
    assert {"two\none\n", 0} = log.("f", dir)
    assert {"three\none\n", 0} = log.("-- d", dir)
    assert {"four\nthree\none\n", 0} = log.("-- d g", dir)
    assert {"two\n", 0} = log.("-n 1 -- f", dir)
    assert {"two\none\n", 0} = log.("HEAD~2 -- f d/x", dir)
    assert {"three\none\n", 0} = log.("-- x", Path.join(dir, "d"))
    assert {"", 0} = log.("-- nowhere", dir)
    assert {"four\nthree\ntwo\none\n", 0} = log.("-- .", dir)
  end

  test "git log REV: a short hash, loose or packed; A..B, A...B, ^A, several; one that is not there is an error, not HEAD" do
    dir = tmp_dir("gitlogrev")
    assert {_, 0} = sh("git init -q -b main && git commit -q --allow-empty -m one && git commit -q --allow-empty -m two", cwd: dir)
    assert {_, 0} = sh("git checkout -q -b side && git commit -q --allow-empty -m side && git checkout -q main && git commit -q --allow-empty -m three", cwd: dir)
    repo = Repo.open(dir)
    log = fn args -> sh("git log --pretty=format:%s " <> args <> " 2>&1", cwd: dir) end
    first = Git.rev_parse(repo, "main~2")
    short = String.slice(first, 0, 7)
    assert {"one\n", 0} = log.("-1 #{short}")

    # Packed, as git does in time: the same (a pack and index of the one object).
    {:commit, content} = Object.read!(repo, first)
    pack = Path.join(repo.git_dir, "objects/pack/pack-test")
    name = Base.decode16!(first, case: :lower)
    fanout = for b <- 0..255, into: <<>>, do: <<if(b >= :binary.first(name), do: 1, else: 0)::32>>
    File.write!(pack <> ".pack", Pack.encode([{:commit, content}]))
    File.write!(pack <> ".idx", [<<0xFF, "tOc", 2::32>>, fanout, name, <<0::32, 12::32>>, <<0::320>>])
    # (in both places, it is still the one object)
    assert Object.matching(repo, short) == [first]
    File.rm!(Path.join([repo.git_dir, "objects", String.slice(first, 0, 2), String.slice(first, 2..-1//1)]))
    assert Object.matching(repo, short) == [first]
    assert Object.matching(repo, String.slice(first, 0, 6) <> "zz") == []
    assert {"one\n", 0} = log.("-1 #{short}")
    assert {"two\n", 0} = log.("-1 main~1")
    assert {out, 0} = sh("git show #{short}", cwd: dir)
    assert out =~ first

    # Ranges, and several revisions.
    assert {"three\ntwo\n", 0} = log.("#{short}..main")
    assert {"three\n", 0} = log.("-n 1 #{short}..")
    assert {"three\n", 0} = log.("side..main")
    assert {"side\n", 0} = log.("main..side")
    assert {"side\n", 0} = log.("side ^main")
    assert {"", 0} = log.("main..main")
    assert {out, 0} = log.("main...side")
    assert out |> String.split("\n", trim: true) |> Enum.sort() == ["side", "three"]
    assert {out, 0} = log.("main side")
    assert out |> String.split("\n", trim: true) |> Enum.sort() == ["one", "side", "three", "two"]

    # One that is not there: an error, from the commands that used HEAD instead too.
    for rev <- ["nosuch", "nosuch..main", "main...nosuch", "^nosuch", "0000000"] do
      assert {out, code} = log.("-1 " <> rev)
      assert code != 0 and out =~ "ambiguous argument" and out =~ rev
    end

    for cmd <- ["git branch new nosuch", "git checkout -b new nosuch", "git tag new nosuch"] do
      assert {out, code} = sh(cmd <> " 2>&1", cwd: dir)
      assert code != 0 and out =~ "not a valid object name: 'nosuch'"
    end

    assert Git.branches(repo) == ["main", "side"]
    assert {_, 0} = sh("git branch new #{short} && git tag v1 #{short}", cwd: dir)
    assert Git.rev_parse(repo, "new") == first and Git.rev_parse(repo, "v1") == first
  end

  test "git log picks commits: --grep, --author, -i, -S, -G; -n counts the ones it picks" do
    dir = tmp_dir("gitlogfilter")
    assert {_, 0} = sh("git init -q && echo apple > f && git add f && git commit -qm 'Add the apple'", cwd: dir)
    assert {_, 0} = sh("echo pear >> f && git commit -qam 'Pear too (fixes #12)'", cwd: dir)
    assert {_, 0} = sh("echo plum > g && git add g && git commit -qm 'A plum'", cwd: dir)
    assert {_, 0} = sh("echo apple > g && git commit -qam 'Swap the plum'", cwd: dir)
    log = fn args -> sh("git log --pretty=format:%s " <> args, cwd: dir) end

    assert {"Pear too (fixes #12)\n", 0} = log.("--grep=fixes")
    assert {"Pear too (fixes #12)\n", 0} = log.("--grep fixes")
    assert {"", 0} = log.("--grep=APPLE")
    assert {"Add the apple\n", 0} = log.("-i --grep=APPLE")
    assert {"Swap the plum\nA plum\n", 0} = log.("--grep=plum")
    assert {"Swap the plum\n", 0} = log.("-n 1 --grep=plum")
    assert {"", 0} = log.("--author=nobody-at-all")
    # -S: where the count of "plum" changed (added, then removed); -G: a changed line matching
    assert {"Swap the plum\nA plum\n", 0} = log.("-S plum")
    assert {"Swap the plum\nAdd the apple\n", 0} = log.("-G ^app")
    assert {"Pear too (fixes #12)\n", 0} = log.("-G pear --grep=fix")
    # Unfiltered, all four.
    assert {out, 0} = log.("")
    assert length(String.split(out, "\n", trim: true)) == 4
  end

  test "git submodule: status, update to the recorded commit; a .git file pointing elsewhere" do
    dir = tmp_dir("gitsubmod")
    run = fn cmd, cwd -> sh(cmd <> " 2>&1", cwd: cwd) end
    sub = Path.join(dir, "lib")
    File.mkdir_p!(sub)
    run.("git init && echo 1 > v && git add v && git commit -m one && echo 2 > v && git commit -qam two", sub)
    {first, 0} = run.("git rev-parse HEAD~1", sub)
    first = String.trim(first)

    # (the parent records lib at its first commit)
    repo = Repo.init(dir)
    File.write!(Path.join(dir, ".gitmodules"), "[submodule \"lib\"]\n\tpath = lib\n\turl = https://example.com/lib.git\n")
    Git.add(repo, [Path.join(dir, ".gitmodules")])
    Lepton.Git.Index.write(repo, Map.put(Lepton.Git.Index.read(repo), "lib", Lepton.Git.Index.gitlink_entry("lib", first)))
    {:ok, _} = Git.commit(repo, "with lib")

    assert {"+" <> rest, 0} = run.("git submodule", dir)
    assert rest =~ " lib\n"
    assert {"Submodule path 'lib': checked out '#{first}'\n", 0} == run.("git submodule update", dir)
    assert {" #{first} lib\n", 0} == run.("git submodule status", dir)
    assert File.read!(Path.join(sub, "v")) == "1\n"
    assert {"", 0} = run.("git submodule update -q", dir)

    # (its git directory elsewhere, as git keeps a submodule's: .git a file)
    File.rename!(Path.join(sub, ".git"), Path.join(dir, "lib-git"))
    File.write!(Path.join(sub, ".git"), "gitdir: ../lib-git\n")
    assert {"#{first}\n", 0} == run.("git rev-parse HEAD", sub)
    assert {" #{first} lib\n", 0} == run.("git submodule", dir)

    # not checked out: -, and update leaves it unless --init
    File.rm_rf!(sub)
    File.mkdir_p!(sub)
    assert {"-#{first} lib\n", 0} == run.("git submodule", dir)
    assert {out, 0} = run.("git submodule update", dir)
    assert out =~ "not checked out"
  end

  # git commit mix.lock committed what was staged (nothing: "nothing to
  # commit, working tree clean"), not mix.lock.
  test "commit PATH: only those paths, as they are; what else is staged stays staged; -i, -a, unknown paths" do
    dir = tmp_dir("gitcommitpaths")
    run = fn cmd -> sh(cmd <> " 2>&1", cwd: dir) end
    {_, 0} = run.("git init -b main && mkdir -p sub && echo a > a && echo b > b && echo c > sub/c && echo d > sub/d && git add . && git commit -qm one")
    files = fn rev -> {out, 0} = run.("git show --stat --format=%s #{rev}"); out end

    {out, 0} = run.("echo a2 > a && echo b2 > b && git add b && git commit -m 'only a' a")
    assert out =~ "only a" and out =~ "1 file changed"
    assert {"a2\n", 0} = run.("git show HEAD:a")
    assert {"b\n", 0} = run.("git show HEAD:b")
    # (b, staged before, is still staged; a is as committed)
    assert {"M  b\n", 0} = run.("git status --short")

    # A folder: its tracked files, a deletion too, not the untracked.
    {_, 0} = run.("echo c2 > sub/c && rm sub/d && echo new > sub/new && git commit -qm sub --message=ignored-not-a-path sub")
    assert {"c2\n", 0} = run.("git show HEAD:sub/c")
    assert {_, n} = run.("git show HEAD:sub/d")
    assert n != 0
    assert {_, n} = run.("git show HEAD:sub/new")
    assert n != 0
    assert {"M  b\n?? sub/new\n", 0} = run.("git status --short")

    # --message TEXT, a path after it; -i: the path and what's staged.
    {_, 0} = run.("echo a3 > a && git commit -q --message 'long form' -i a")
    assert files.("HEAD") =~ "long form" and files.("HEAD") =~ "a " and files.("HEAD") =~ "b "
    assert {"?? sub/new\n", 0} = run.("git status --short")

    {out, 1} = run.("git commit -m x nothere")
    assert out =~ "error: pathspec 'nothere' did not match any file(s) known to git"
    {out, 1} = run.("git commit -m x sub/new")
    assert out =~ "did not match any file(s) known to git"
    {out, 128} = run.("echo a4 > a && git commit -a -m x a")
    assert out =~ "paths with -a does not make sense"
    {out, 1} = run.("git checkout -q a && git commit -m x b")
    assert out =~ "nothing added to commit but untracked files present"
    {out, 1} = run.("echo a5 > a && git commit -m x")
    assert out =~ ~s[no changes added to commit (use "git add" and/or "git commit -a")]
    {_, 0} = run.("git checkout -q a && rm sub/new")
    {out, 1} = run.("git commit -m x")
    assert out =~ "nothing to commit, working tree clean"
  end

  test "a push sends what the server lacks, and only that, walking only the new commits" do
    dir = tmp_dir("gitpush")
    run = fn cmd -> sh(cmd <> " 2>&1", cwd: dir) end
    run.("git init && mkdir -p docs/deep && echo a > a && echo b > docs/b && echo c > docs/deep/c && git add . && git commit -m one")
    for i <- 1..30, do: run.("echo #{i} >> a && git commit -qam c#{i}")
    repo = Repo.open(dir)
    sha = fn rev -> Git.rev_parse(repo, rev) end

    # Everything reachable from a commit, the slow way, to check against.
    tree_objects = fn tree_objects, t ->
      {:tree, content} = Lepton.Git.Object.read!(repo, t)

      [t | Enum.flat_map(Lepton.Git.Object.parse_tree(content), fn
        {"40000", _, s} -> tree_objects.(tree_objects, s)
        {_, _, s} -> [s]
      end)]
    end

    all = fn tip ->
      Git.log(repo, 1000, tip) |> Enum.flat_map(&[&1.sha | tree_objects.(tree_objects, &1.tree)]) |> MapSet.new()
    end

    sent = fn local, haves -> Git.Remote.objects_to_send(repo, local, haves) |> Enum.map(fn {t, c} -> Lepton.Git.Object.hash(t, c) end) |> MapSet.new() end

    # one new commit changing a: the commit, the root tree, the new a; docs/ is skipped whole
    s = sent.(sha.("HEAD"), [sha.("HEAD~1")])
    assert MapSet.size(s) == 3

    # a change deep down: the trees on the way, and the file
    run.("echo cc >> docs/deep/c && git commit -qam deep")
    s = sent.(sha.("HEAD"), [sha.("HEAD~1")])
    assert MapSet.size(s) == 5

    # several commits, a file back to an old content: what the server lacks is all there
    run.("echo b > a && echo bb > docs/b && git commit -qam back && echo x > new && git add new && git commit -qm new")
    for {local, have} <- [{"HEAD", "HEAD~3"}, {"HEAD", "HEAD~20"}, {"HEAD~1", "HEAD~2"}] do
      missing = MapSet.difference(all.(sha.(local)), all.(sha.(have)))
      s = sent.(sha.(local), [sha.(have)])
      assert MapSet.subset?(missing, s), "#{local} over #{have}: #{MapSet.size(MapSet.difference(missing, s))} objects missing"
    end

    # a new branch: the server's other refs count as what it has
    run.("git checkout -b feature && echo f > f && git add f && git commit -qm feature")
    assert MapSet.size(sent.(sha.("HEAD"), ["0000000000000000000000000000000000000000", sha.("main")])) == 3
  end

  test "ahead and behind count right however long the history (not just the last 200 commits)" do
    repo = Repo.init(tmp_dir("gitcount"))
    tree = Lepton.Git.Object.write(repo, :tree, "")

    commit = fn parents, t ->
      who = "T <t@t> #{t} +0000"
      Lepton.Git.Object.write(repo, :commit, "tree #{tree}\n" <> Enum.map_join(parents, &"parent #{&1}\n") <> "author #{who}\ncommitter #{who}\n\nc#{t}\n")
    end

    base = Enum.reduce(1..250, nil, fn t, prev -> commit.(if(prev, do: [prev], else: []), t) end)
    mine = commit.([commit.([base], 1001)], 1002)
    theirs = commit.([commit.([commit.([base], 1003)], 1004)], 1005)
    assert Git.count_apart(repo, commit.([base], 2000), base) == {1, 0}
    assert Git.count_apart(repo, mine, theirs) == {2, 3}
    assert Git.count_apart(repo, base, theirs) == {0, 3}
    # (a merge: both sides' commits, once each)
    merged = commit.([mine, theirs], 3000)
    assert Git.count_apart(repo, merged, theirs) == {3, 0}
  end

  test "stash: a stack (stash@{N}, -m, list, show, drop), and pop keeps an entry that conflicts" do
    dir = tmp_dir("gitstash")
    run = fn cmd -> sh(cmd <> " 2>&1", cwd: dir) end
    run.("printf 'x\\ny\\n' > f && git init && git add f && git commit -m one")
    run.("echo first >> f && git stash -m first")
    run.("echo second >> f && git stash")
    assert {"stash@{0}: WIP on main:" <> rest, 0} = run.("git stash list")
    assert rest =~ "stash@{1}: On main: first"
    assert {"M\tf\n", 0} = run.("git stash show stash@{1}")
    assert {_, 0} = run.("git stash pop stash@{1}")
    assert File.read!(Path.join(dir, "f")) == "x\ny\nfirst\n"
    assert {_, 1} = run.("git stash pop")
    # (local changes to a file the stash changes: refused, kept)
    assert {"stash@{0}: WIP" <> _, 0} = run.("git stash list")
    run.("git commit -am first")
    assert {out, 1} = run.("git stash pop")
    assert out =~ "CONFLICT (content): Merge conflict in f"
    assert File.read!(Path.join(dir, "f")) =~ "<<<<<<< Updated upstream\nfirst\n=======\nsecond\n>>>>>>> Stashed changes\n"
    assert {"stash@{0}: WIP" <> _, 0} = run.("git stash list")
    assert {"Dropped stash@{0}" <> _, 0} = run.("git stash drop")
    assert {_, 1} = run.("git stash pop")
  end

  test "git checkout . (and restore): every tracked file from here down back as committed" do
    dir = tmp_dir("gitco")
    sh("git init && mkdir -p sub/deep && echo a > a && echo b > sub/b && echo c > sub/deep/c && git add . && git commit -m one", cwd: dir)
    File.write!(Path.join(dir, "a"), "changed\n")
    File.write!(Path.join(dir, "sub/b"), "changed\n")
    File.rm!(Path.join(dir, "sub/deep/c"))
    File.write!(Path.join(dir, "sub/new"), "untracked\n")

    # (from a subdirectory: only what's under it)
    assert {_, 0} = sh("cd sub && git checkout .", cwd: dir)
    assert File.read!(Path.join(dir, "sub/b")) == "b\n"
    assert File.read!(Path.join(dir, "sub/deep/c")) == "c\n"
    assert File.read!(Path.join(dir, "a")) == "changed\n"
    # (untracked files stay, as with git)
    assert File.read!(Path.join(dir, "sub/new")) == "untracked\n"

    assert {_, 0} = sh("git checkout .", cwd: dir)
    assert File.read!(Path.join(dir, "a")) == "a\n"
    assert {out, 0} = sh("git status --short", cwd: dir)
    refute out =~ " M "
    refute out =~ " D "

    File.write!(Path.join(dir, "a"), "x\n")
    File.write!(Path.join(dir, "sub/b"), "x\n")
    assert {_, 0} = sh("git checkout a sub/b", cwd: dir)
    assert {File.read!(Path.join(dir, "a")), File.read!(Path.join(dir, "sub/b"))} == {"a\n", "b\n"}
    File.rm!(Path.join(dir, "a"))
    assert {_, 0} = sh("git restore a", cwd: dir)
    assert File.read!(Path.join(dir, "a")) == "a\n"
    assert {_, 1} = sh("git checkout -- nothing-here", cwd: dir)
  end

  # The lepton repository's site/ is a submodule: its tree entry is the
  # site repository's commit, which a clone of lepton doesn't have.
  test "a submodule checks out as an empty directory, and stays in the index, status, diffs and new trees" do
    dir = tmp_dir("gitsub")
    repo = Repo.init(dir)
    sub = "1bb7a7ddf038f478673a3bd325c1f56548b2491e"
    file = Object.write(repo, :blob, "hello\n")
    tree = Object.write(repo, :tree, Object.encode_tree([{"100644", "README.md", file}, {"160000", "site", sub}]))
    who = "A <a@example.com> 0 +0000"
    commit = Object.write(repo, :commit, "tree #{tree}\nauthor #{who}\ncommitter #{who}\n\nwith a submodule\n")
    Git.update_ref(repo, "refs/heads/main", commit)

    # What clone does after fetching: no "object 1bb7a7d... not found".
    files = Git.flatten_tree(repo, tree)
    assert files["site"] == {"160000", sub}
    Git.write_worktree(repo, %{}, files)
    assert File.read!(Path.join(dir, "README.md")) == "hello\n"
    assert File.dir?(Path.join(dir, "site")) and File.ls!(Path.join(dir, "site")) == []
    assert Index.read(repo)["site"].mode == 0o160000

    # Clean, even with files in the submodule's directory.
    File.write!(Path.join([dir, "site", "index.html"]), "x")
    assert %{staged: [], unstaged: [], untracked: []} = Git.status(repo)
    {:ok, _} = Git.add(repo, ["."])
    assert Index.read(repo)["site"].sha == sub
    refute Map.has_key?(Index.read(repo), "site/index.html")
    # A new tree keeps the submodule.
    assert {"160000", "site", ^sub} = Enum.find(Object.parse_tree(elem(Object.read!(repo, Git.write_tree(repo, Index.read(repo))), 1)), &(elem(&1, 1) == "site"))
    # A diff shows its commit, as git does.
    assert Git.commit_diff(repo, commit) =~ "+Subproject commit #{sub}"
  end

  test "symlinks check out as links (even dangling ones), stay links in the index and new trees, and are clean" do
    dir = tmp_dir("gitlink")
    repo = Repo.init(dir)
    file = Object.write(repo, :blob, "brew 'git'\n")
    # A link to a file checked out after it ("locations" sorts before "topics"), and one to nothing.
    later = Object.write(repo, :blob, "../topics/Brewfile")
    nowhere = Object.write(repo, :blob, "/nonexistent/vimrc")
    files = %{"locations/Brewfile.symlink" => {"120000", later}, "locations/vimrc.symlink" => {"120000", nowhere}, "topics/Brewfile" => {"100644", file}}

    # What clone does after fetching (it crashed: no match of right hand side value: {:error, :enoent}).
    Git.write_worktree(repo, %{}, files)
    assert File.read_link!(Path.join(dir, "locations/Brewfile.symlink")) == "../topics/Brewfile"
    assert File.read_link!(Path.join(dir, "locations/vimrc.symlink")) == "/nonexistent/vimrc"
    index = Index.read(repo)
    assert index["locations/Brewfile.symlink"].mode == 0o120000
    assert index["locations/vimrc.symlink"].mode == 0o120000
    assert index["topics/Brewfile"].mode == 0o100644

    assert %{staged: _, unstaged: [], untracked: []} = Git.status(repo)
    {:ok, _} = Git.add(repo, ["."])
    assert Git.flatten_tree(repo, Git.write_tree(repo, Index.read(repo))) == files
  end

  test "index round trip" do
    dir = tmp_dir("gitidx")
    repo = Repo.init(dir)
    File.write!(Path.join(dir, "x"), "x")
    Git.add(repo, [dir])
    idx = Index.read(repo)
    Index.write(repo, idx)
    assert Index.read(repo) == idx
  end

  test "pack encode/decode and deltas" do
    objects = [{:blob, "hello\n"}, {:tree, ""}, {:blob, String.duplicate("abc", 1000)}]
    decoded = objects |> Pack.encode() |> Pack.decode()
    assert Enum.map(decoded, fn {_sha, t, c} -> {t, c} end) == objects
    assert Enum.map(decoded, &elem(&1, 0)) == Enum.map(objects, fn {t, c} -> Object.hash(t, c) end)
    # delta: base 5, target 10, copy 5 bytes from 0, insert "world"
    delta = <<5, 10, 0x90, 5, 5>> <> "world"
    assert Pack.apply_delta("hello", delta) == "helloworld"
  end

  test "gitignore rules" do
    dir = tmp_dir("gitign")
    repo = Repo.init(dir)
    File.write!(Path.join(dir, ".gitignore"), "_build/\n*.log\n!keep.log\n")
    File.mkdir_p!(Path.join(dir, "_build"))
    for f <- ~w(a.ex b.log keep.log _build/out), do: File.write!(Path.join(dir, f), "")
    assert Enum.sort(Git.worktree_files(repo)) == [".gitignore", "a.ex", "keep.log"]

    # A subdirectory's .gitignore, for what is under it (and its ! over the top one's).
    File.mkdir_p!(Path.join(dir, "sub/deep"))
    File.write!(Path.join(dir, "sub/.gitignore"), "secret.txt\n/only-here.txt\n!b.log\n")
    for f <- ~w(sub/secret.txt sub/deep/secret.txt sub/only-here.txt sub/deep/only-here.txt sub/b.log secret.txt), do: File.write!(Path.join(dir, f), "")
    assert Enum.sort(Git.worktree_files(repo)) == [".gitignore", "a.ex", "keep.log", "secret.txt", "sub/.gitignore", "sub/b.log", "sub/deep/only-here.txt"]
  end

  @tag :network
  test "clone a small public repository from GitHub" do
    dir = Path.join(tmp_dir("clone"), "hello")
    assert {:ok, _} = Lepton.Git.Remote.clone("https://github.com/octocat/Hello-World.git", dir)
    assert File.exists?(Path.join(dir, "README"))
    assert Git.log(Repo.open(dir), 1) != []
  end

  test "the GitHub token comes from the user's environment, or gh's hosts.yml in the user's home" do
    home = tmp_dir("ghhome")
    File.mkdir_p!(Path.join(home, ".config/gh"))
    File.write!(Path.join(home, ".config/gh/hosts.yml"), "github.com:\n    oauth_token: from-hosts\n    user: me\n")

    unless System.get_env("GH_TOKEN") || System.get_env("GITHUB_TOKEN") do
      assert Lepton.Git.Remote.token(home: home) == "from-hosts"
      assert Lepton.Git.Remote.token(home: tmp_dir("ghempty")) == nil
    end

    assert Lepton.Git.Remote.token(home: home, env: %{"GH_TOKEN" => "from-env"}) == "from-env"
  end
end
