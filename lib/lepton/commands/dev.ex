defmodule Lepton.Commands.Dev do
  @moduledoc "Development tools: editor, multiplexer, git, gh, Elixir, the shell and the self-test runner."

  use Lepton.Command
  alias Lepton.Git
  alias Lepton.Git.{Config, Remote, Repo}

  # -- editor & multiplexer ---------------------------------------------------------------

  defcmd "typst", "Typst, the typesetting system: typst compile, watch, init, fonts (installs as the typst app)",
    help: false, usage: "typst compile FILE.typ [OUT.pdf] | watch FILE.typ | init TEMPLATE | fonts | query | ... (typst --help)" do
    Lepton.Typst.run(args, ctx)
  end

  defcmd "le", "the Lepton editor (Spacemacs keybindings from your dotfiles)",
    usage: "le [--typst] [FILE...]",
    aliases: ["vi", "vim", "nvim", "emacs", "emacsclient", "spacemacs", "edit"] do
    files = Enum.reject(args, &String.starts_with?(&1, ["-", "+"]))
    # --typst (the desktop's Typst Editor): a Typst file, a new one in
    # ~/Documents if none is named, begun with a few lines to start from.
    typst? = "--typst" in args
    files = if typst? and files == [], do: [Lepton.Editor.untitled_typst(ctx)], else: files
    # (the Typst Editor compiles with Typst: offered it, if it isn't there)
    if typst? && ctx.tty && !Lepton.Typst.installed?(), do: Lepton.Apps.offer_install(ctx, "typst", "The Typst Editor makes PDFs of your documents with Typst")

    if ctx.tty do
      Lepton.Editor.run(files, ctx, typst_starter: typst?)
    else
      IO.err(ctx, "le: not a terminal")
      1
    end
  end

  defcmd "tmux", "terminal multiplexer (key table from ~/.tmux.conf)", usage: "tmux [new [-s NAME] | attach [-t NAME] | ls | kill-session -t NAME | list-keys | resurrect [save|restore|ls]]" do
    Lepton.Mux.cli(args, ctx)
  end

  # -- shells ---------------------------------------------------------------------------------

  defcmd "lsh", "the Lepton shell", usage: "lsh [-euxfCvn] [-o OPTION] [-c COMMANDS | SCRIPT [ARG...]]", aliases: ["sh", "zsh", "bash"] do
    # set's options first: lsh -ex script.sh, sh -euo pipefail -c '...'
    case Lepton.Shell.Options.invocation(args) do
      {:error, msg} ->
        IO.err(ctx, "lsh: " <> msg)
        2

      {options, args} ->
        case args do
          ["-c", src | rest] ->
            Lepton.Shell.run_string(src, cwd: ctx.cwd, env: ctx.env, stdin: ctx.stdin, stdout: ctx.stdout, stderr: ctx.stderr, tty: ctx.tty, args: rest, user: ctx.user, options: options)

          [file | rest] ->
            shell = Lepton.Shell.new(ctx, args: rest, name: file, options: options)
            Lepton.Shell.run_file(Ctx.path(ctx, file), rest, shell)

          [] ->
            if ctx.tty, do: Lepton.Shell.interactive(ctx), else: Lepton.Shell.run_string(IO.read_all(ctx.stdin), cwd: ctx.cwd, env: ctx.env, stdout: ctx.stdout, user: ctx.user, options: options)
        end
    end
  end

  # -- Elixir ---------------------------------------------------------------------------------

  # (anyone but root: in a VM of their own, as themselves: Lepton.UserVM)
  defcmd "iex", "interactive Elixir (loads ~/.iex.exs)", help: false, usage: "iex" do
    if Lepton.UserVM.separate?(ctx), do: Lepton.UserVM.run(:iex, args, ctx), else: Lepton.IEx.run(ctx)
  end

  defcmd "elixir", "run Elixir code", help: false, usage: "elixir [-e CODE] [FILE.exs] [ARGS...]" do
    if Lepton.UserVM.separate?(ctx) and args not in [[], ["-v"]], do: Lepton.UserVM.run(:elixir, args, ctx), else: elixir_here(args, ctx)
  end

  # Root's elixir: in the OS's VM, with Lepton's modules (and ctx) at hand.
  defp elixir_here(args, ctx) do
    case args do
      ["-e", code | rest] -> eval(ctx, code, rest, "nofile")
      ["-v" | _] -> IO.puts(ctx, "Erlang/OTP #{System.otp_release()} [erts-#{:erlang.system_info(:version)}]\n\nElixir #{System.version()}"); 0
      [file | rest] ->
        case File.read(Ctx.path(ctx, file)) do
          {:ok, code} -> eval(ctx, code, rest, file)
          {:error, r} -> IO.err(ctx, "elixir: #{file}: #{:file.format_error(r)}"); 1
        end

      [] -> IO.err(ctx, "usage: elixir [-e CODE] [FILE.exs]"); 1
    end
  end

  defp eval(ctx, code, args, file) do
    System.argv(args)
    Code.eval_string(code, [args: args, ctx: ctx], file: file)
    0
  rescue
    e ->
      IO.err(ctx, Exception.format(:error, e, __STACKTRACE__) |> String.trim_trailing())
      1
  end

  defcmd "mix", "Elixir's build tool, in a VM of its own: projects, Hex, Phoenix (mix phx.new, mix phx.server)", help: false, usage: "mix [TASK [ARGS...]]" do
    Lepton.MixVM.run(args, ctx)
  end

  defcmd "claude", "Claude Code, Anthropic's coding agent (install it with: sudo claude-code install)",
    help: false, usage: "claude [OPTIONS] [PROMPT] | claude -p PROMPT" do
    Lepton.ClaudeCode.run(args, ctx)
  end

  defcmd "claude-code", "install, update, remove or show Claude Code (Anthropic's build, downloaded from Anthropic)",
    usage: "claude-code [status] | install | update | remove" do
    claude_code(args, ctx)
  end

  defcmd "erl", "Erlang version information", usage: "erl" do
    IO.puts(ctx, "Erlang/OTP #{System.otp_release()} [erts-#{:erlang.system_info(:version)}] [#{:erlang.system_info(:system_architecture)}] [smp:#{System.schedulers_online()}]")
    0
  end

  # -- self tests -----------------------------------------------------------------------------

  defcmd "lepton-test", "run the Lepton self-test suite (ExUnit, inside the OS)", usage: "lepton-test [--only TAG] [FILE...]" do
    Lepton.SelfTest.run(args, ctx)
  end

  # -- GitHub CLI -----------------------------------------------------------------------------

  defcmd "gh", "GitHub CLI (repos, issues, PRs, auth)", usage: "gh auth login|status|token|logout | repo view|list|clone|create | ssh-key list|add | config get|set git_protocol | issue list|view|create | pr list|view|create|merge|checkout | browse | api PATH" do
    Lepton.GH.run(args, ctx)
  end

  # -- git --------------------------------------------------------------------------------------

  defcmd "git", "distributed version control, with HTTPS and SSH remotes (Elixir implementation)", usage: "git COMMAND [ARGS]" do
    git(args, ctx)
  end

  @doc false
  def git(args, ctx) do
    {args, ctx} = git_global_opts(args, ctx)

    case args do
      [] -> git_usage(ctx)
      [cmd | rest] ->
        aliases = ctx |> Ctx.home() |> Config.global() |> Config.section("alias") |> Map.new()

        case Map.fetch(aliases, cmd) do
          {:ok, "!" <> shell} ->
            Lepton.Shell.run_string(shell <> " " <> Enum.join(rest, " "), cwd: ctx.cwd, env: ctx.env, stdout: ctx.stdout, stderr: ctx.stderr, user: ctx.user)

          {:ok, expansion} ->
            git(split_alias(expansion) ++ rest, ctx)

          :error ->
            since = System.os_time(:second)

            try do
              git_cmd(cmd, rest, ctx)
            after
              # (a command that fails part way has written too)
              adopt_git(cmd, ctx, since)
            end
        end
    end
  rescue
    e ->
      IO.err(ctx, "fatal: #{Exception.message(e)}")
      128
  end

  defp git_global_opts(["-C", dir | rest], ctx), do: git_global_opts(rest, %{ctx | cwd: Ctx.path(ctx, dir)})
  defp git_global_opts(["--no-pager" | rest], ctx), do: git_global_opts(rest, ctx)
  defp git_global_opts(args, ctx), do: {args, ctx}

  # Split an alias like a shell would: --pretty='format:%h %s' is one word.
  defp split_alias(text) do
    case Lepton.Shell.Parser.tokenize(text) do
      {:ok, tokens} ->
        for {:word, parts} <- tokens do
          Enum.map_join(parts, fn
            {:lit, t} -> t
            {:sq, t} -> t
            {:dq, ps} -> Enum.map_join(ps, fn {:lit, t} -> t; _ -> "" end)
            {:var, n} -> "$" <> n
            :tilde -> "~"
            _ -> ""
          end)
        end

      _ ->
        String.split(text)
    end
  end

  defp repo!(ctx) do
    case Git.root(ctx.cwd) do
      nil -> raise "not a git repository (or any of the parent directories): .git"
      root -> Repo.open(root, Ctx.home(ctx))
    end
  end

  defp color(ctx, code, text), do: if(colors?(ctx), do: "\e[#{code}m#{text}\e[0m", else: text)

  # Colour only for a terminal (not a pipe or a file, or through `lepton`),
  # and not with NO_COLOR, as git does by default.
  defp colors?(ctx), do: Lepton.Style.color?(ctx) and Lepton.TTY.tty?(ctx.stdout)

  # Git writes as root: what a command wrote in the repository (objects,
  # the index, checked-out files) is the user's. Commands that only read
  # are skipped (the walk costs a look at every file). In .git, all of
  # root's files become the user's, not only this command's: a command
  # stopped part way (Ctrl-C) leaves root's objects behind, which git
  # running as the user (a program of theirs, a chroot) can't add to.
  @git_readers ~w(status log diff show blame help version ls-files rev-parse clone)

  defp adopt_git(cmd, ctx, since) do
    if cmd not in @git_readers and ctx.user not in [nil, "root"] do
      if root = Lepton.Git.root(ctx.cwd) do
        Lepton.Users.adopt(ctx, root, since)
        Lepton.Users.own(ctx, Path.join(root, ".git"))
      end
    end
  end

  # `--grep PAT` and `--author PAT` as `--grep=PAT` (getopt takes a long
  # option's value only after `=`: the pattern would be taken for a revision).
  defp log_args([flag, value | rest]) when flag in ["--grep", "--author"], do: [flag <> "=" <> value | log_args(rest)]
  defp log_args([arg | rest]), do: [arg | log_args(rest)]
  defp log_args([]), do: []

  # What `git log`'s revisions name: {the commits to start from, those whose
  # history is left out}. REV, ^REV, A..B (B without A) and A...B (either,
  # but not both); a side left out is HEAD.
  defp log_revs(repo, revs) do
    {from, without} =
      Enum.reduce(revs, {[], []}, fn rev, {from, without} ->
        case {rev, String.split(rev, "...", parts: 2), String.split(rev, "..", parts: 2)} do
          {"^" <> r, _, _} ->
            {from, [known_rev!(repo, r, rev) | without]}

          {_, [a, b], _} ->
            {a, b} = {known_rev!(repo, a, rev), known_rev!(repo, b, rev)}
            {left, right} = Git.commits_apart(repo, [a], [b])
            own = MapSet.new(left ++ right)
            shared = for sha <- [a, b | left ++ right], p <- [sha | Git.read_commit(repo, sha).parents], p not in own, do: p
            {from ++ [a, b], Enum.uniq(shared) ++ without}

          {_, _, [a, b]} ->
            {from ++ [known_rev!(repo, b, rev)], [known_rev!(repo, a, rev) | without]}

          _ ->
            {from ++ [known_rev!(repo, rev, rev)], without}
        end
      end)

    # (only ^REVs: from HEAD, as git)
    {if(from == [] and without != [], do: [known_rev!(repo, "HEAD", "HEAD")], else: from), without}
  end

  # The commit REV names, or the error git gives (about `said`, what was typed).
  defp known_rev!(repo, rev, said) do
    Git.rev_parse(repo, if(rev == "", do: "HEAD", else: rev)) ||
      raise "ambiguous argument '#{said}': unknown revision or path not in the working tree."
  end

  # Where `git branch NAME [START]` and `checkout -b NAME [START]` start: nil is HEAD.
  defp start_rev!(_repo, []), do: nil
  defp start_rev!(repo, [rev | _]), do: Git.rev_parse(repo, rev) || raise("not a valid object name: '#{rev}'")

  @doc false
  # The commits `git log` shows, as git picks them: `--grep` (the message),
  # `--author` (name or email),
  # `-i` for either without regard to case, `-S STRING` (a change in how
  # often it occurs: added or removed), `-G REGEX` (a changed line
  # matching it). nil: all of them.
  def log_filter(repo, opts) do
    case_opt = if opts["i"] || opts["regexp-ignore-case"], do: "i", else: ""
    re = fn pat -> Regex.compile!(pat, case_opt) end
    grep = if is_binary(opts["grep"]), do: re.(opts["grep"])
    author = if is_binary(opts["author"]), do: re.(opts["author"])
    pickaxe = opts["S"]
    changed = if is_binary(opts["G"]), do: Regex.compile!(opts["G"])

    checks =
      [
        grep && fn c -> Regex.match?(grep, c.message) end,
        author && fn c -> Regex.match?(author, "#{c.author_name} <#{c.author_email}>") end,
        is_binary(pickaxe) && pickaxe != "" && fn c -> pickaxe_changed?(Git.commit_diff(repo, c.sha), pickaxe) end,
        changed && fn c -> c.sha |> then(&Git.commit_diff(repo, &1)) |> changed_lines() |> Enum.any?(&Regex.match?(changed, &1)) end
      ]
      |> Enum.filter(& &1)

    if checks != [], do: fn c -> Enum.all?(checks, & &1.(c)) end
  end

  defp changed_lines(diff) do
    for line <- String.split(diff, "\n"), line =~ ~r/^[+-]/, not (line =~ ~r/^(\+\+\+|---) /), do: String.slice(line, 1..-1//1)
  end

  defp pickaxe_changed?(diff, string) do
    {added, removed} =
      for line <- String.split(diff, "\n"), not (line =~ ~r/^(\+\+\+|---) /), reduce: {0, 0} do
        {a, d} ->
          count = length(:binary.matches(line, string))

          case line do
            "+" <> _ -> {a + count, d}
            "-" <> _ -> {a, d + count}
            _ -> {a, d}
          end
      end

    added != removed
  end

  defp git_cmd("init", rest, ctx) do
    {opts, dirs} = getopt(rest, "b:q")
    dir = Ctx.path(ctx, List.first(dirs) || ".")
    Lepton.Users.own_new(ctx, dir, fn -> File.mkdir_p!(dir) end)
    existed = File.dir?(Path.join(dir, ".git"))
    branch = opts["b"] || opts["initial-branch"] || "main"
    unless existed, do: Lepton.Users.own_new(ctx, Path.join(dir, ".git"), fn -> Repo.init(dir, branch) end)
    unless opts["q"], do: IO.puts(ctx, "#{if existed, do: "Reinitialized existing", else: "Initialized empty"} Git repository in #{Path.join(dir, ".git")}/")
    0
  end

  defp git_cmd("status", rest, ctx) do
    repo = repo!(ctx)
    s = Git.status(repo)
    {opts, _} = getopt(rest, "sb")

    if opts["s"] || opts["short"] do
      for {p, how} <- s.staged, do: IO.puts(ctx, color(ctx, "32", short(how)) <> "  " <> p)
      for {p, how} <- s.unstaged, do: IO.puts(ctx, " " <> color(ctx, "31", short(how)) <> " " <> p)
      for p <- s.untracked, do: IO.puts(ctx, color(ctx, "31", "??") <> " " <> p)
    else
      IO.puts(ctx, "On branch #{Git.current_branch(repo) || "(detached HEAD)"}")
      {ahead, behind} = Git.ahead_behind(repo)
      upstream = "origin/#{Git.current_branch(repo)}"

      cond do
        ahead > 0 and behind > 0 ->
          IO.puts(ctx, "Your branch and '#{upstream}' have diverged,\nand have #{ahead} and #{behind} different commits each, respectively.")
          IO.puts(ctx, "  (to start again from '#{upstream}': git reset --soft HEAD~#{ahead}, git stash, git pull, git stash pop)")

        ahead > 0 ->
          IO.puts(ctx, "Your branch is ahead of '#{upstream}' by #{ahead} commit#{if ahead > 1, do: "s"}.")

        behind > 0 ->
          IO.puts(ctx, "Your branch is behind '#{upstream}' by #{behind} commit#{if behind > 1, do: "s"}.")

        true ->
          :ok
      end
      if Git.head_sha(repo) == nil, do: IO.puts(ctx, "\nNo commits yet")

      section = fn title, hint, entries, code ->
        if entries != [] do
          IO.puts(ctx, "\n#{title}:\n  (#{hint})")
          for {p, how} <- entries, do: IO.puts(ctx, color(ctx, code, "\t#{String.pad_trailing("#{how}:", 12)}#{p}"))
        end
      end

      section.("Changes to be committed", "use \"git restore --staged <file>...\" to unstage", s.staged, "32")
      section.("Changes not staged for commit", "use \"git add <file>...\" to update what will be committed", s.unstaged, "31")

      if s.untracked != [] do
        IO.puts(ctx, "\nUntracked files:\n  (use \"git add <file>...\" to include in what will be committed)")
        for p <- s.untracked, do: IO.puts(ctx, color(ctx, "31", "\t" <> p))
      end

      if s.staged == [] and s.unstaged == [] and s.untracked == [], do: IO.puts(ctx, "nothing to commit, working tree clean")
    end

    0
  end

  defp git_cmd("add", rest, ctx) do
    repo = repo!(ctx)
    {_opts, paths} = getopt(rest, "Auv")
    paths = if paths == [] or "-A" in rest or "--all" in rest, do: (if paths == [], do: ["."], else: paths), else: paths
    paths = Enum.map(paths, &Path.relative_to(Ctx.path(ctx, &1), repo.root)) |> Enum.map(&if(&1 == repo.root, do: ".", else: &1))
    {:ok, _} = Git.add(repo, Enum.map(paths, &Path.join(repo.root, &1)))
    0
  end

  defp git_cmd("rm", rest, ctx) do
    repo = repo!(ctx)
    {opts, paths} = getopt(rest, "rf")
    Git.rm(repo, Enum.map(paths, &Ctx.path(ctx, &1)), opts["cached"] == true)
    for p <- paths, do: IO.puts(ctx, "rm '#{p}'")
    0
  end

  defp git_cmd("commit", rest, ctx) do
    repo = repo!(ctx)
    {opts, paths} = getopt(rest, "m:aF:qio")
    typed = Enum.reject(paths, &(&1 == "--"))
    paths = Enum.map(typed, &Path.expand(&1, ctx.cwd))
    include? = opts["i"] || opts["include"]
    all? = opts["a"] || opts["all"]
    if all? && paths == [], do: Git.add(repo, for({p, _} <- Git.status(repo).unstaged, do: Path.join(repo.root, p)))

    message =
      cond do
        # (several -m: paragraphs, as git makes them)
        (ms = messages(rest)) != [] -> Enum.join(ms, "\n\n")
        m = opts["m"] || opts["message"] -> m
        f = opts["F"] -> File.read!(Ctx.path(ctx, f))
        opts["amend"] -> Git.last_message(repo)
        true -> edit_message(ctx, repo)
      end

    commit_opts = [amend: opts["amend"] == true, allow_empty: opts["allow-empty"] == true]

    cond do
      all? && paths != [] ->
        IO.err(ctx, "fatal: paths with -a does not make sense")
        128

      String.trim(message || "") == "" ->
        IO.err(ctx, "Aborting commit due to empty commit message.")
        1

      true ->
        # (git commit PATH...: only those paths; -i PATH...: them too, with what's staged)
        result =
          cond do
            paths == [] -> Git.commit(repo, message, commit_opts)
            include? -> with({:ok, _} <- Git.add(repo, paths), do: Git.commit(repo, message, commit_opts))
            true -> Git.commit_only(repo, message, paths, [as: typed] ++ commit_opts)
          end

        commit_result(ctx, repo, message, opts, result)
    end
  end

  defp git_cmd("log", rest, ctx) do
    repo = repo!(ctx)
    # git log [REV] [--] [PATH...]: the commits that change those paths
    {rest, paths} = case Enum.split_while(rest, &(&1 != "--")) do
      {before, ["--" | after_]} -> {before, after_}
      {all, []} -> {all, []}
    end
    {opts, revs} = getopt(log_args(rest), "n:pS:G:i")
    # (without --, what isn't a revision but is there is a path, as in git)
    {revs, more} = Enum.split_with(revs, &(Git.rev_parse(repo, &1) != nil or not File.exists?(Path.expand(&1, ctx.cwd))))
    paths = for p <- paths ++ more, do: Git.normalize_path(repo, Path.expand(p, ctx.cwd)) |> String.trim("/") |> then(&if(&1 == ".", do: "", else: &1))
    n = Lepton.Args.int(opts, "n", Lepton.Args.int(opts, "#", 1_000_000))
    filter = log_filter(repo, opts)
    filter = case {filter, paths} do
      {f, []} -> f
      {nil, ps} -> &Git.touches?(repo, &1, ps)
      {f, ps} -> &(Git.touches?(repo, &1, ps) and f.(&1))
    end
    # (with a filter, -n counts the commits that pass it)
    want = n
    n = if filter, do: 1_000_000, else: n
    {from, without} = log_revs(repo, revs)

    commits =
      if opts["all"] do
        tips = (Git.branches(repo) |> Enum.map(&Git.resolve_ref(repo, "refs/heads/" <> &1))) ++ (Git.remote_branches(repo) |> Enum.map(&Git.resolve_ref(repo, "refs/remotes/" <> &1)))
        tips |> Enum.reject(&is_nil/1) |> Enum.flat_map(&Git.log(repo, n, &1)) |> Enum.uniq_by(& &1.sha) |> Enum.sort_by(& &1.time, :desc) |> Enum.take(n)
      else
        if revs == [], do: Git.log(repo, n), else: Git.log_between(repo, n, from, without)
      end

    commits = if filter, do: commits |> Enum.filter(filter) |> Enum.take(want), else: commits
    decorations = decorations(repo)
    graph = opts["graph"] == true
    patch = opts["p"] == true

    format =
      cond do
        opts["oneline"] -> "%C(yellow)%h%Creset %s%d"
        pretty = opts["pretty"] || opts["format"] -> pretty |> String.replace_prefix("format:", "") |> String.replace_prefix("tformat:", "")
        true -> :medium
      end

    for c <- commits do
      prefix = if graph, do: color(ctx, "31", "* "), else: ""

      text =
        case format do
          :medium ->
            date = git_date(c)
            color(ctx, "33", "commit #{c.sha}") <> decoration_text(ctx, decorations[c.sha], true) <> "\nAuthor: #{c.author_name} <#{c.author_email}>\nDate:   #{date}\n\n" <> (c.message |> String.trim_trailing() |> String.split("\n") |> Enum.map_join("\n", &("    " <> &1))) <> "\n"

          fmt ->
            pretty_format(ctx, fmt, c, decorations[c.sha])
        end

      lines = String.split(text, "\n")
      body = [prefix <> hd(lines) | Enum.map(tl(lines), &((if graph, do: color(ctx, "31", "| "), else: "") <> &1))] |> Enum.join("\n")
      IO.puts(ctx, body)
      if patch, do: IO.write(ctx, Lepton.Diff.colorize(Git.commit_diff(repo, c.sha), colors?(ctx)) <> "\n")
      if opts["stat"] || opts["shortstat"], do: IO.write(ctx, "\n" <> diff_output(Git.commit_diff(repo, c.sha), opts, ctx))
    end

    0
  end

  defp git_cmd("show", rest, ctx) do
    repo = repo!(ctx)
    {opts, revs} = getopt(rest, "")
    rev = List.first(revs) || "HEAD"
    sha = Git.rev_parse(repo, rev) || raise "bad revision '#{rev}'"

    # REV:PATH (or any blob or tree): its contents, as git show has them.
    case Lepton.Git.Object.read!(repo, sha) do
      {:blob, content} ->
        IO.write(ctx, content)

      {:tree, content} ->
        IO.puts(ctx, "tree #{rev}\n")
        for {mode, name, _} <- Lepton.Git.Object.parse_tree(content), do: IO.puts(ctx, if(mode == "40000", do: name <> "/", else: name))

      _ ->
        git_cmd("log", ["-n", "1", sha], ctx)
        IO.write(ctx, "\n" <> diff_output(Git.commit_diff(repo, sha), opts, ctx))
    end

    0
  end

  defp git_cmd("diff", rest, ctx) do
    repo = repo!(ctx)
    {opts, paths} = getopt(rest, "")
    kind = if opts["cached"] || opts["staged"], do: :staged, else: :unstaged
    paths = Enum.map(paths, &Path.relative_to(Ctx.path(ctx, &1), repo.root))
    IO.write(ctx, diff_output(Git.diff_text(repo, kind, paths), opts, ctx))
    0
  end

  defp git_cmd("branch", rest, ctx) do
    repo = repo!(ctx)
    {opts, names} = getopt(rest, "dDarvm")

    cond do
      opts["d"] || opts["D"] ->
        Enum.reduce(names, 0, fn n, st ->
          case Git.delete_branch(repo, n) do
            :ok -> IO.puts(ctx, "Deleted branch #{n}."); st
            {:error, e} -> IO.err(ctx, "error: #{e}"); 1
          end
        end)

      names != [] ->
        case Git.create_branch(repo, hd(names), start_rev!(repo, tl(names))) do
          :ok -> 0
          {:error, e} -> IO.err(ctx, "fatal: #{e}"); 128
        end

      true ->
        current = Git.current_branch(repo)
        for b <- Git.branches(repo), do: IO.puts(ctx, if(b == current, do: "* " <> color(ctx, "32", b), else: "  " <> b))
        if opts["a"] || opts["r"], do: for(b <- Git.remote_branches(repo), do: IO.puts(ctx, "  " <> color(ctx, "31", "remotes/" <> b)))
        0
    end
  end

  defp git_cmd(cmd, rest, ctx) when cmd in ["checkout", "switch"] do
    repo = repo!(ctx)
    {opts, args} = getopt(rest, "b:c:")

    cond do
      new = opts["b"] || opts["c"] ->
        with :ok <- Git.create_branch(repo, new, start_rev!(repo, args)),
             :ok <- Git.checkout(repo, new) do
          IO.puts(ctx, "Switched to a new branch '#{new}'")
          0
        else
          {:error, e} -> IO.err(ctx, "fatal: #{e}"); 128
        end

      true ->
        checkout_args(repo, cmd, args, ctx)
    end
  end

  defp git_cmd("restore", rest, ctx) do
    repo = repo!(ctx)
    {opts, paths} = getopt(rest, "S")
    full = Enum.map(paths, &Ctx.path(ctx, &1))

    cond do
      paths == [] -> IO.err(ctx, "fatal: you must specify path(s) to restore"); 128
      opts["staged"] || opts["S"] -> Git.unstage(repo, full); 0
      true -> restore_paths(repo, paths, ctx)
    end
  end

  defp git_cmd("reset", rest, ctx) do
    repo = repo!(ctx)
    {opts, args} = getopt(rest, "q")
    {args, paths} = Enum.split_while(args, &(&1 != "--"))
    paths = Enum.drop(paths, 1)
    mode? = opts["hard"] || opts["soft"] || opts["mixed"]

    cond do
      # reset [REV] [--] PATH...: unstage
      paths != [] or (args != [] && !mode? && Git.rev_parse(repo, hd(args)) == nil) ->
        files = if paths != [], do: paths, else: args
        Git.unstage(repo, Enum.map(files, &Ctx.path(ctx, &1)))
        0

      length(args) > 1 ->
        IO.err(ctx, "usage: git reset [--soft | --mixed | --hard] [COMMIT]")
        129

      true ->
        mode = cond do
          opts["hard"] -> :hard
          opts["soft"] -> :soft
          true -> :mixed
        end

        case Git.reset(repo, List.first(args) || "HEAD", mode) do
          :ok ->
            cond do
              opts["q"] -> :ok
              mode == :hard -> IO.puts(ctx, "HEAD is now at #{head_line(repo)}")
              mode == :mixed ->
                case Git.status(repo).unstaged do
                  [] -> :ok
                  files -> IO.puts(ctx, "Unstaged changes after reset:\n" <> Enum.map_join(files, "\n", fn {p, st} -> "#{status_letter(st)}\t#{p}" end))
                end
              true -> :ok
            end

            0

          {:error, e} ->
            IO.err(ctx, "fatal: #{e}")
            128
        end
    end
  end

  defp git_cmd("stash", rest, ctx) do
    repo = repo!(ctx)

    case rest do
      ["list" | _] ->
        for {{_sha, msg}, i} <- Enum.with_index(Git.stash_list(repo)), do: IO.puts(ctx, "stash@{#{i}}: #{msg}")
        0

      [sub | args] when sub in ["pop", "apply", "drop", "show"] ->
        # -q: without the "Dropped ..." line
        {quiet, args} = {Enum.any?(args, &(&1 in ["-q", "--quiet"])), Enum.reject(args, &(&1 in ["-q", "--quiet", "--index"]))}

        with {:ok, n} <- Git.stash_index(repo, List.first(args)) do
          stash_sub(sub, repo, n, ctx, quiet)
        else
          {:error, e} -> IO.err(ctx, "error: #{e}"); 1
        end

      args ->
        {opts, rest} = getopt(Enum.reject(Enum.drop_while(args, &(&1 in ["push", "save"])), &(&1 in ["-q", "--quiet"])), "m:")
        message = opts["m"] || (match?(["save", _ | _], args) && Enum.join(tl(args), " ")) || nil

        # push PATH... (or -- PATH...): just their changes, as git does
        paths =
          case {args, Enum.reject(rest, &(&1 == "--"))} do
            {["save" | _], _} -> nil
            {_, []} -> nil
            {_, ps} -> Enum.map(ps, &(Path.expand(&1, ctx.cwd) |> Path.relative_to(repo.root) |> then(fn r -> if r == ".", do: "", else: r end)))
          end

        case Git.stash(repo, message, paths) do
          {:ok, msg} -> IO.puts(ctx, msg); 0
          {:error, e} -> IO.puts(ctx, e); 1
        end
    end
  end

  # git submodule [status]: each one's recorded commit, marked - (not
  # checked out) or + (checked out at another commit);
  # git submodule update [--init] [PATH...]: check them out at it.
  defp git_cmd("submodule", rest, ctx) do
    repo = repo!(ctx)
    quiet = "-q" in rest or "--quiet" in rest
    args = Enum.reject(rest, &(&1 in ["-q", "--quiet", "--recursive", "--"]))

    case args do
      sub when sub in [[], ["status"]] ->
        for s <- Git.submodules(repo) do
          mark = cond do
            s.head == nil -> "-"
            s.head != s.sha -> "+"
            true -> " "
          end

          IO.puts(ctx, "#{mark}#{if mark == "+", do: s.head, else: s.sha} #{s.path}")
        end

        0

      ["update" | rest] ->
        {init, paths} = {"--init" in rest, Enum.reject(rest, &String.starts_with?(&1, "-"))}
        results = Git.submodule_update(repo, Enum.map(paths, &Ctx.path(ctx, &1)), init, home: Ctx.home(ctx), env: ctx.env)

        Enum.reduce(results, 0, fn
          {path, {:checked_out, sha}}, st -> quiet || IO.puts(ctx, "Submodule path '#{path}': checked out '#{sha}'"); st
          {path, {:error, e}}, _ -> IO.err(ctx, "fatal: submodule #{path}: #{e}"); 1
          {path, :skipped}, st -> quiet || IO.puts(ctx, "Submodule '#{path}' is not checked out (git submodule update --init)"); st
          _, st -> st
        end)

      _ ->
        IO.err(ctx, "usage: git submodule [status] | git submodule update [--init] [PATH...]")
        1
    end
  end

  defp git_cmd("ls-files", rest, ctx) do
    repo = repo!(ctx)

    cond do
      "-o" in rest or "--others" in rest ->
        for p <- Git.status(repo).untracked, do: IO.puts(ctx, p)

      true ->
        for {p, _} <- Enum.sort(Lepton.Git.Index.read(repo)), do: IO.puts(ctx, p)
    end

    0
  end

  defp git_cmd("rev-parse", rest, ctx) do
    repo = repo!(ctx)

    case rest do
      ["--show-toplevel"] -> IO.puts(ctx, repo.root) && 0
      ["--abbrev-ref", "HEAD"] -> IO.puts(ctx, Git.current_branch(repo) || "HEAD") && 0
      ["--git-dir"] -> IO.puts(ctx, repo.git_dir) && 0
      args -> rev_parse_revs(repo, args, ctx)
    end
  end

  defp git_cmd("cat-file", [flag, rev], ctx) do
    repo = repo!(ctx)
    sha = Git.rev_parse(repo, rev) || raise "Not a valid object name #{rev}"
    {type, content} = Lepton.Git.Object.read!(repo, sha)

    case flag do
      "-t" -> IO.puts(ctx, to_string(type))
      "-s" -> IO.puts(ctx, to_string(byte_size(content)))
      "-p" when type == :tree ->
        for {mode, name, s} <- Lepton.Git.Object.parse_tree(content) do
          kind = if mode == "40000", do: "tree", else: "blob"
          IO.puts(ctx, "#{String.pad_leading(mode, 6, "0")} #{kind} #{s}\t#{name}")
        end

      _ -> IO.write(ctx, content)
    end

    0
  end

  defp git_cmd("hash-object", rest, ctx) do
    {opts, files} = getopt(rest, "w")

    for f <- files do
      content = File.read!(Ctx.path(ctx, f))
      sha = if opts["w"], do: Lepton.Git.Object.write(repo!(ctx), :blob, content), else: Lepton.Git.Object.hash(:blob, content)
      IO.puts(ctx, sha)
    end

    0
  end

  defp git_cmd("tag", rest, ctx) do
    repo = repo!(ctx)

    case rest do
      [] -> for t <- Path.wildcard(Path.join(repo.git_dir, "refs/tags/*")), do: IO.puts(ctx, Path.basename(t))
      [name | rev] -> Git.update_ref(repo, "refs/tags/" <> name, start_rev!(repo, if(rev == [], do: ["HEAD"], else: rev)))
    end

    0
  end

  defp git_cmd("remote", rest, ctx) do
    repo = repo!(ctx)
    cfg = Config.load(repo)

    case rest do
      ["add", name, url] ->
        Config.set(repo, "remote \"#{name}\"", "url", url)
        Config.set(repo, "remote \"#{name}\"", "fetch", "+refs/heads/*:refs/remotes/#{name}/*")
        0

      ["set-url", name, url] ->
        Config.set(repo, "remote \"#{name}\"", "url", url)
        0

      ["-v" | _] ->
        for {"remote \"" <> rest, kv} <- cfg, name = String.trim_trailing(rest, "\""), url = kv["url"] do
          IO.puts(ctx, "#{name}\t#{url} (fetch)\n#{name}\t#{url} (push)")
        end

        0

      _ ->
        for {"remote \"" <> rest, _} <- cfg, do: IO.puts(ctx, String.trim_trailing(rest, "\""))
        0
    end
  end

  defp git_cmd("config", rest, ctx) do
    {opts, args} = getopt(rest, "l")
    home = Ctx.home(ctx)

    case args do
      [] when is_map_key(opts, "l") or is_map_key(opts, "list") ->
        cfg = if opts["global"], do: Config.global(home), else: (if Git.root(ctx.cwd), do: Config.load(repo!(ctx)), else: Config.global(home))
        for {section, kvs} <- Enum.sort(cfg), {k, v} <- Enum.sort(kvs), do: IO.puts(ctx, "#{config_key(section)}.#{k}=#{v}")
        0

      [key] ->
        {section, k} = split_key(key)
        cfg = if Git.root(ctx.cwd), do: Config.load(repo!(ctx)), else: Config.global(home)

        case Config.get(cfg, section, k) do
          nil -> 1
          v -> IO.puts(ctx, v); 0
        end

      [key, value] ->
        {section, k} = split_key(key)
        if opts["global"], do: Config.set_global(home, section, k, value), else: Config.set(repo!(ctx), section, k, value)
        0

      _ ->
        1
    end
  end

  defp git_cmd("clone", rest, ctx) do
    {long, rest} = clone_long_options(rest, %{}, [])
    {opts, args} = getopt(rest, "b:q")
    quiet = opts["q"] || long[:quiet]

    case args do
      [url | dir] ->
        url = expand_github_shorthand(url)
        dest = Ctx.path(ctx, List.first(dir) || url |> Path.basename() |> String.replace_suffix(".git", ""))
        IO.puts(ctx, "Cloning into '#{Path.basename(dest)}'...")
        if long[:depth] && !quiet, do: IO.err(ctx, "warning: --depth: Lepton's git has no shallow clones, so this one has the whole history")
        clone_opts = [home: Ctx.home(ctx), env: ctx.env, progress: Remote.progress(ctx, quiet)] ++ if(b = opts["b"] || long[:branch], do: [branch: b], else: [])

        # (the folders it makes on the way, as well as the repository, are the user's)
        case Lepton.Users.own_new(ctx, dest, fn -> Remote.clone(url, dest, clone_opts) end) do
          {:ok, msg} -> Lepton.Users.own(ctx, dest); IO.puts(ctx, msg); 0
          {:error, e} -> IO.err(ctx, "fatal: #{e}"); 128
        end

      [] ->
        IO.err(ctx, "usage: git clone [-q] [-b BRANCH] [--depth N] URL [DIR]")
        129
    end
  end

  defp git_cmd("fetch", rest, ctx) do
    repo = repo!(ctx)
    {quiet, rest} = quiet_flag(rest)

    case Remote.fetch(repo, List.first(rest) || "origin", home: Ctx.home(ctx), env: ctx.env, progress: Remote.progress(ctx, quiet)) do
      {:ok, msg} -> quiet || IO.puts(ctx, msg); 0
      {:error, e} -> IO.err(ctx, "fatal: #{e}"); 128
    end
  end

  defp git_cmd("pull", rest, ctx) do
    repo = repo!(ctx)
    {quiet, rest} = quiet_flag(rest)
    rebase = Enum.any?(rest, &(&1 in ["-r", "--rebase"]))
    autostash = Enum.any?(rest, &(&1 == "--autostash"))
    # (--ff-only: what a pull does without --rebase)
    rest = Enum.reject(rest, &(&1 in ["-r", "--rebase", "--ff-only", "--no-rebase", "--autostash", "--no-autostash"]))

    case Enum.find(rest, &String.starts_with?(&1, "-")) do
      nil ->
        remote = List.first(rest) || "origin"
        # --autostash: your changes put aside for the pull, and back after it
        stashed = autostash and not Git.clean?(repo) and match?({:ok, _}, Git.stash(repo, "autostash"))
        result = Remote.pull(repo, remote, Enum.at(rest, 1) || Git.current_branch(repo), home: Ctx.home(ctx), env: ctx.env, rebase: rebase, progress: Remote.progress(ctx, quiet))

        unstash = fn ->
          case stashed && Git.stash_pop(repo) do
            false -> :ok
            {:ok, _} -> quiet || IO.puts(ctx, "Applied autostash.")
            _ -> IO.err(ctx, "Applying autostash resulted in conflicts.\nYour changes are safe in the stash (git stash list).")
          end
        end

        case result do
          {:ok, msg} -> quiet || IO.puts(ctx, msg); unstash.(); 0
          {:error, e} -> IO.err(ctx, "fatal: #{e}"); unstash.(); 1
        end

      flag ->
        IO.err(ctx, "error: unknown option `#{String.trim_leading(flag, "-")}'\nusage: git pull [-q] [-r|--rebase] [--autostash] [REMOTE [BRANCH]]")
        129
    end
  end

  defp git_cmd("push", rest, ctx) do
    repo = repo!(ctx)
    {opts, args} = getopt(rest, "uf")
    remote = List.first(args) || "origin"
    branch = Enum.at(args, 1) || Git.current_branch(repo)

    case Remote.push(repo, remote, branch, force: opts["f"] == true || opts["force"] == true, home: Ctx.home(ctx), env: ctx.env) do
      {:ok, msg} ->
        if opts["u"] || opts["set-upstream"] do
          Config.set(repo, "branch \"#{branch}\"", "remote", remote)
          Config.set(repo, "branch \"#{branch}\"", "merge", "refs/heads/" <> branch)
        end

        IO.puts(ctx, msg)
        0

      {:error, e} ->
        IO.err(ctx, "error: #{e}")
        1
    end
  end

  defp git_cmd("merge", [rev | _], ctx) do
    repo = repo!(ctx)

    case Git.fast_forward(repo, Git.rev_parse(repo, rev) || raise("#{rev} - not something we can merge")) do
      {:ok, msg} -> IO.puts(ctx, msg); 0
      {:error, e} -> IO.err(ctx, e); 1
    end
  end

  defp git_cmd("ls-remote", rest, ctx) do
    {flags, names} = Enum.split_with(rest, &(String.starts_with?(&1, "-") and &1 != "-"))
    flag = fn list -> Enum.any?(flags, &(&1 in list)) end

    case flags -- Enum.filter(flags, &(&1 in ~w(-t --tags -b --branches -h --heads --refs -q --quiet --exit-code --get-url))) do
      [] ->
        {name, patterns} = List.pop_at(names, 0)
        {url, cfg} = ls_remote_url(name, ctx)
        kinds = if(flag.(~w(-b --branches -h --heads)), do: ["refs/heads/"], else: []) ++ if(flag.(~w(-t --tags)), do: ["refs/tags/"], else: [])

        if flag.(["--get-url"]) do
          IO.puts(ctx, Remote.rewrite_url(url, cfg))
          0
        else
          url = Remote.rewrite_url(url, cfg)

          case Remote.ls_remote(url, "git-upload-pack", home: Ctx.home(ctx), env: ctx.env) do
            {:ok, refs, _} ->
              # As git does: says which repository, when you didn't.
              if name == nil and !flag.(~w(-q --quiet)), do: IO.err(ctx, "From #{url}")

              shown =
                for {ref, sha} <- refs,
                    kinds == [] or String.starts_with?(ref, kinds),
                    !flag.(["--refs"]) or (String.starts_with?(ref, "refs/") and not String.ends_with?(ref, "^{}")),
                    patterns == [] or Enum.any?(patterns, &ref_matches?(ref, &1)),
                    do: IO.puts(ctx, "#{sha}\t#{ref}")

              if shown == [] and flag.(["--exit-code"]), do: 2, else: 0

            {:error, e} ->
              IO.err(ctx, "fatal: #{e}")
              128
          end
        end

      [bad | _] ->
        IO.err(ctx, "git ls-remote: unknown option #{bad}\nusage: git ls-remote [--branches] [--tags] [--refs] [-q] [--exit-code] [--get-url] [REMOTE | URL [PATTERN...]]")
        129
    end
  end

  defp git_cmd("version", _, ctx), do: (IO.puts(ctx, "git version 2.45.0 (lepton, Elixir #{System.version()})"); 0)
  defp git_cmd("--version", _, ctx), do: git_cmd("version", [], ctx)
  defp git_cmd("help", _, ctx), do: git_usage(ctx)

  defp git_cmd("rebase", [upstream], ctx) when upstream not in ["-i", "--interactive", "--continue", "--abort", "--skip"] do
    repo = repo!(ctx)

    case Git.rev_parse(repo, upstream) do
      nil -> IO.err(ctx, "fatal: invalid upstream '#{upstream}'"); 1
      sha ->
        case Git.rebase(repo, sha) do
          {:ok, msg} -> IO.puts(ctx, msg); 0
          {:error, e} -> IO.err(ctx, e); 1
        end
    end
  end

  defp git_cmd("rebase", _rest, ctx) do
    IO.err(ctx, "usage: git rebase UPSTREAM (your commits on top of UPSTREAM, when they don't change what it changed; no -i, --continue or --abort)")
    1
  end

  defp git_cmd(cmd, _rest, ctx) when cmd in ["cherry-pick", "revert"] do
    IO.err(ctx, "git: '#{cmd}' isn't available in Lepton's git (merges are fast-forward only).")
    IO.err(ctx, "To put your commits on top of the remote's: git reset --soft HEAD~N (N: your commits), git stash, git pull, git stash pop, git commit.")
    1
  end

  defp git_cmd(cmd, _rest, ctx) do
    IO.err(ctx, "git: '#{cmd}' is not a git command. See 'git help'.")
    1
  end

  # git clone's long options: --branch, --quiet, --depth (a full clone all
  # the same) and --[no-]single-branch (every branch is fetched); the rest
  # left for getopt.
  defp clone_long_options([], long, acc), do: {long, Enum.reverse(acc)}
  defp clone_long_options(["--depth", _n | rest], long, acc), do: clone_long_options(rest, Map.put(long, :depth, true), acc)
  defp clone_long_options(["--depth=" <> _ | rest], long, acc), do: clone_long_options(rest, Map.put(long, :depth, true), acc)
  defp clone_long_options(["--branch", b | rest], long, acc), do: clone_long_options(rest, Map.put(long, :branch, b), acc)
  defp clone_long_options(["--branch=" <> b | rest], long, acc), do: clone_long_options(rest, Map.put(long, :branch, b), acc)
  defp clone_long_options(["--quiet" | rest], long, acc), do: clone_long_options(rest, Map.put(long, :quiet, true), acc)
  defp clone_long_options([s | rest], long, acc) when s in ["--single-branch", "--no-single-branch"], do: clone_long_options(rest, long, acc)
  defp clone_long_options([a | rest], long, acc), do: clone_long_options(rest, long, [a | acc])

  # REV... with --short[=N] (7 by default, as log's %h), --verify, -q.
  defp rev_parse_revs(repo, args, ctx) do
    {flags, revs} = Enum.split_with(args, &String.starts_with?(&1, "-"))
    quiet = Enum.any?(flags, &(&1 in ["-q", "--quiet"]))

    len =
      Enum.reduce(flags, nil, fn
        "--short", _ -> 7
        "--short=" <> n, _ -> max(String.to_integer(n), 4)
        f, acc when f in ["--verify", "-q", "--quiet"] -> acc
        f, _ -> raise "unknown option '#{f}'"
      end)

    Enum.reduce(revs, 0, fn r, status ->
      case Git.rev_parse(repo, r) do
        nil when quiet -> 1
        nil -> raise "ambiguous argument '#{r}'"
        sha -> IO.puts(ctx, if(len, do: String.slice(sha, 0, len), else: sha)); status
      end
    end)
  end

  defp git_usage(ctx) do
    IO.puts(ctx, """
    usage: git [-C <path>] <command> [<args>]

    start a working area      init, clone
    work on the current change add, rm, restore, reset, stash
    examine the history        status, log, show, diff, ls-files, cat-file
    grow and tweak history     branch, checkout, switch, commit, merge (ff), rebase, tag
    collaborate (GitHub)       fetch, pull, push, remote, ls-remote
    aliases from ~/.gitconfig  #{ctx |> Ctx.home() |> Config.global() |> Config.section("alias") |> Enum.map_join(" ", &elem(&1, 0))}
    """)

    0
  end

  defp branch_or_rev?(repo, target, ctx) do
    target not in [".", "..", "/"] and
      (Git.resolve_ref(repo, "refs/heads/" <> target) != nil or Git.resolve_ref(repo, "refs/remotes/origin/" <> target) != nil or
         (not File.exists?(Ctx.path(ctx, target)) and Git.rev_parse(repo, target) != nil))
  end

  defp restore_paths(repo, paths, ctx) do
    case Git.restore(repo, Enum.map(paths, &Ctx.path(ctx, &1))) do
      :ok -> 0
      {:error, e} -> IO.err(ctx, "error: #{e}"); 1
    end
  end

  defp commit_result(ctx, repo, message, opts, result) do
    case result do
      {:ok, sha} ->
        files = length(Git.commit_diff(repo, sha) |> String.split("diff --git") |> tl())
        if !(opts["q"] || opts["quiet"]), do: IO.puts(ctx, "[#{Git.current_branch(repo) || "detached HEAD"} #{String.slice(sha, 0, 7)}] #{message |> String.split("\n") |> hd()}")
        if !(opts["q"] || opts["quiet"]), do: IO.puts(ctx, " #{files} file#{if files == 1, do: "", else: "s"} changed")
        0

      # (a pathspec git doesn't know: an error, on stderr)
      {:error, "error: " <> _ = msg} ->
        IO.err(ctx, msg)
        1

      # (nothing staged: the tree isn't always clean; git says what there is)
      {:error, "nothing to commit, working tree clean" = msg} ->
        s = Git.status(repo)

        IO.puts(ctx, cond do
          s.unstaged != [] -> ~s[no changes added to commit (use "git add" and/or "git commit -a")]
          s.untracked != [] -> ~s[nothing added to commit but untracked files present (use "git add" to track)]
          true -> msg
        end)

        1

      {:error, msg} ->
        IO.puts(ctx, msg)
        1
    end
  end

  defp messages(["-m", m | rest]), do: [m | messages(rest)]

  # (bundled: -am MESSAGE)
  defp messages(["-" <> flags, m | rest]) when byte_size(flags) > 1 and binary_part(flags, byte_size(flags) - 1, 1) == "m" do
    if Regex.match?(~r/^[a-z]+$/, flags), do: [m | messages(rest)], else: messages([m | rest])
  end

  defp messages(["--message", m | rest]), do: [m | messages(rest)]
  defp messages(["--message=" <> m | rest]), do: [m | messages(rest)]
  defp messages(["-m" <> m | rest]) when m != "", do: [m | messages(rest)]
  defp messages(["--" | _]), do: []
  defp messages([_ | rest]), do: messages(rest)
  defp messages([]), do: []

  # A diff as git shows it: the patch, coloured on a terminal, or with
  # --stat or --shortstat (Lepton.Diff.stat) the files changed and how much.
  defp diff_output(diff, opts, ctx) do
    cond do
      opts["shortstat"] -> Lepton.Diff.stat(diff, colors?(ctx), shortstat: true)
      opts["stat"] -> Lepton.Diff.stat(diff, colors?(ctx))
      true -> Lepton.Diff.colorize(diff, colors?(ctx))
    end
  end

  defp head_line(repo) do
    sha = Git.head_sha(repo)
    "#{String.slice(sha, 0, 7)} #{Git.read_commit(repo, sha).subject}"
  end

  defp status_letter(:deleted), do: "D"
  defp status_letter(:added), do: "A"
  defp status_letter(_), do: "M"

# -q, --quiet: no report when it goes well (errors still say so).
  defp quiet_flag(args), do: {Enum.any?(args, &(&1 in ["-q", "--quiet"])), Enum.reject(args, &(&1 in ["-q", "--quiet"]))}

  defp stash_sub("drop", repo, n, ctx, quiet) do
    {:ok, msg} = Git.stash_drop(repo, n)
    quiet || IO.puts(ctx, msg)
    0
  end

  defp stash_sub("show", repo, n, ctx, _quiet) do
    {sha, _} = Enum.at(Git.stash_list(repo), n)
    c = Git.read_commit(repo, sha)
    base = Git.flatten_tree(repo, Git.read_commit(repo, hd(c.parents)).tree)
    mine = Git.flatten_tree(repo, c.tree)

    for p <- Enum.sort(Enum.uniq(Map.keys(base) ++ Map.keys(mine))), base[p] != mine[p] do
      IO.puts(ctx, "#{cond do base[p] == nil -> "A"; mine[p] == nil -> "D"; true -> "M" end}\t#{p}")
    end

    0
  end

  defp stash_sub(sub, repo, n, ctx, quiet) do
    case Git.stash_apply(repo, n) do
      {:ok, []} ->
        if sub == "pop" do
          {:ok, msg} = Git.stash_drop(repo, n)
          quiet || IO.puts(ctx, msg)
        end

        0

      {:ok, conflicts} ->
        for p <- conflicts, do: IO.puts(ctx, "CONFLICT (content): Merge conflict in #{p}")
        IO.puts(ctx, "On #{Git.current_branch(repo)}: fix the conflicts (see the <<<<<<< markers), then git add them.")
        if sub == "pop", do: IO.puts(ctx, "The stash entry is kept in case you need it again.")
        1

      {:error, e} ->
        IO.err(ctx, e)
        if sub == "pop", do: IO.err(ctx, "The stash entry is kept in case you need it again.")
        1
    end
  end

  defp checkout_args(repo, cmd, args, ctx) do

    case args do
      ["--" | paths] when paths != [] ->
        restore_paths(repo, paths, ctx)

      [target] ->
        # A branch (or commit) first, as git does; else files: `git
        # checkout .` puts back every changed file from here down.
        if branch_or_rev?(repo, target, ctx) do
          case Git.checkout(repo, target) do
            :ok -> IO.puts(ctx, "Switched to branch '#{target}'"); 0
            {:error, e} -> IO.err(ctx, "error: #{e}"); 1
          end
        else
          restore_paths(repo, [target], ctx)
        end

      [_, _ | _] = paths when cmd == "checkout" ->
        restore_paths(repo, paths, ctx)

      _ ->
        IO.err(ctx, "usage: git #{cmd} [-b NEW] BRANCH")
        1
    end
  end

  # What `git ls-remote NAME` reads: a remote of this repository, or a URL.
  # Without NAME: the branch's own remote, or origin.
  defp ls_remote_url(name, ctx) do
    repo = if root = Git.root(ctx.cwd), do: Repo.open(root, Ctx.home(ctx))
    if name == nil and repo == nil, do: raise("No remote configured to list refs from.")
    cfg = if repo, do: Config.load(repo), else: Config.global(Ctx.home(ctx))
    remote = name || Config.get(cfg, "branch \"#{Git.current_branch(repo)}\"", "remote") || "origin"
    url = repo && Git.remote_url(repo, remote)

    cond do
      url -> {url, cfg}
      name == nil -> raise "No remote configured to list refs from."
      true -> {expand_github_shorthand(name), cfg}
    end
  end

  # A pattern matches a ref's last parts: `main` and `heads/*`, as in git.
  defp ref_matches?(ref, pattern) do
    re = pattern |> Regex.escape() |> String.replace("\\*", ".*") |> String.replace("\\?", ".")
    Regex.match?(Regex.compile!("(^|/)" <> re <> "$"), ref)
  end

  defp expand_github_shorthand(url) do
    if Regex.match?(~r{^[\w.-]+/[\w.-]+$}, url) and not File.exists?(url), do: "https://github.com/#{url}.git", else: url
  end

  defp config_key(section) do
    case String.split(section, " ", parts: 2) do
      [s, sub] -> s <> "." <> String.trim(sub, "\"")
      [s] -> s
    end
  end

  defp split_key(key) do
    parts = String.split(key, ".")

    case parts do
      [s, k] -> {s, k}
      [s | rest] -> {"#{s} \"#{rest |> Enum.drop(-1) |> Enum.join(".")}\"", List.last(rest)}
    end
  end

  defp short(:modified), do: "M"
  defp short(:deleted), do: "D"
  defp short(:"new file"), do: "A"
  defp short(_), do: "?"

  defp decorations(repo) do
    head = Git.head_sha(repo)
    current = Git.current_branch(repo)

    entries =
      Enum.map(Git.branches(repo), &{Git.resolve_ref(repo, "refs/heads/" <> &1), if(&1 == current, do: "HEAD -> " <> &1, else: &1)}) ++
        Enum.map(Git.remote_branches(repo), &{Git.resolve_ref(repo, "refs/remotes/" <> &1), &1}) ++
        Enum.map(Path.wildcard(Path.join(repo.git_dir, "refs/tags/*")), &{String.trim(File.read!(&1)), "tag: " <> Path.basename(&1)}) ++
        if(current == nil and head, do: [{head, "HEAD"}], else: [])

    Enum.group_by(entries, &elem(&1, 0), &elem(&1, 1))
  end

  defp decoration_text(_ctx, nil, _), do: ""
  defp decoration_text(ctx, names, _), do: " " <> color(ctx, "33", "(") <> color(ctx, "1;36", Enum.join(names, ", ")) <> color(ctx, "33", ")")

  # --pretty=format: placeholders used by the user's `gl`/`gll` aliases.
  defp pretty_format(ctx, fmt, c, decos) do
    now = System.os_time(:second)

    # (git's placeholders, by name: %sfoo is the subject, then "foo")
    Regex.replace(~r/%(C\([a-z]+\)|Creset|a[nedrt]|c[nedrt]|[HhsbBnDdTtPp%])/, fmt, fn _, code ->
      case code do
        "H" -> c.sha
        "h" -> String.slice(c.sha, 0, 7)
        "T" -> c.tree
        "t" -> String.slice(c.tree, 0, 7)
        "P" -> Enum.join(c.parents, " ")
        "p" -> Enum.map_join(c.parents, " ", &String.slice(&1, 0, 7))
        "s" -> c.subject
        "b" -> c.message |> String.split("\n", parts: 2) |> Enum.at(1, "") |> String.trim()
        # (the raw message: subject and body)
        "B" -> String.trim_trailing(c.message, "\n")
        "n" -> "\n"
        "%" -> "%"
        "at" -> Integer.to_string(c.time)
        "ct" -> Integer.to_string(c.time)
        "cd" -> DateTime.from_unix!(c.time) |> DateTime.to_string()
        "an" -> c.author_name
        "ae" -> c.author_email
        "cn" -> c.author_name
        "ce" -> c.author_email
        "cr" -> relative_time(now - c.time)
        "ar" -> relative_time(now - c.time)
        "ad" -> DateTime.from_unix!(c.time) |> DateTime.to_string()
        "d" -> if decos, do: " (" <> Enum.join(decos, ", ") <> ")", else: ""
        "D" -> if decos, do: Enum.join(decos, ", "), else: ""
        "Creset" -> if colors?(ctx), do: "\e[0m", else: ""
        "C(" <> name -> if colors?(ctx), do: "\e[#{color_code(String.trim_trailing(name, ")"))}m", else: ""
        other -> "%" <> other
      end
    end)
  end

  defp color_code("red"), do: "31"
  defp color_code("green"), do: "32"
  defp color_code("yellow"), do: "33"
  defp color_code("blue"), do: "34"
  defp color_code("magenta"), do: "35"
  defp color_code("cyan"), do: "36"
  defp color_code(_), do: "0"

  # A commit's date as git shows it: in the offset it was made in.
  defp git_date(c) do
    tz = Map.get(c, :tz, "+0000")
    <<sign, hh::binary-2, mm::binary-2>> = tz
    off = (String.to_integer(hh) * 3600 + String.to_integer(mm) * 60) * if(sign == ?-, do: -1, else: 1)
    (c.time + off) |> DateTime.from_unix!() |> Lepton.Commands.System.strftime("%a %b %e %H:%M:%S %Y ") |> Kernel.<>(tz)
  end

  defp relative_time(s) when s < 60, do: "#{s} seconds ago"
  defp relative_time(s) when s < 3600, do: "#{div(s, 60)} minutes ago"
  defp relative_time(s) when s < 86_400, do: "#{div(s, 3600)} hours ago"
  defp relative_time(s) when s < 86_400 * 30, do: "#{div(s, 86_400)} days ago"
  defp relative_time(s) when s < 86_400 * 365, do: "#{div(s, 86_400 * 30)} months ago"
  defp relative_time(s), do: "#{div(s, 86_400 * 365)} years ago"

  defp edit_message(ctx, repo) do
    path = Path.join(repo.git_dir, "COMMIT_EDITMSG")
    File.write!(path, "\n# Please enter the commit message for your changes. Lines starting\n# with '#' will be ignored.\n")

    if ctx.tty do
      Lepton.Editor.run([path], ctx)
      path |> File.read!() |> String.split("\n") |> Enum.reject(&String.starts_with?(&1, "#")) |> Enum.join("\n") |> String.trim()
    else
      ""
    end
  end

  # -- claude-code --------------------------------------------------------------------

  defp claude_code([cmd | _], ctx) when cmd in ["install", "update", "remove"] and ctx.user != "root",
    do: Lepton.Users.denied(ctx, "claude-code #{cmd}")

  defp claude_code(args, ctx) when args in [[], ["status"]] do
    alias Lepton.ClaudeCode

    if ClaudeCode.installed?() do
      IO.puts(ctx, "Claude Code #{ClaudeCode.version()} (#{ClaudeCode.platform()}), in #{ClaudeCode.dir()}")
      IO.puts(ctx, "  Run it with: claude. Update it with: sudo claude-code update")
      0
    else
      IO.puts(ctx, "Claude Code isn't installed. Install it with: sudo claude-code install")
      1
    end
  end

  defp claude_code([cmd], ctx) when cmd in ["install", "update"] do
    say = &IO.puts(ctx, String.trim_trailing(&1))
    if cmd == "install", do: say.("Claude Code is Anthropic's, not part of Lepton: this downloads Anthropic's build, and using it is subject to Anthropic's terms.")

    case Lepton.ClaudeCode.install(say) do
      :ok ->
        if cmd == "install", do: say.("Start it with: claude (it asks you to log in the first time).")
        0

      {:error, reason} ->
        IO.err(ctx, "claude-code: #{reason}")
        1
    end
  end

  defp claude_code(["remove"], ctx) do
    Lepton.ClaudeCode.remove()
    IO.puts(ctx, "Removed Claude Code. Your settings and sessions (~/.claude) are kept.")
    0
  end

  defp claude_code(_, ctx) do
    IO.err(ctx, "usage: claude-code [status] | install | update | remove")
    2
  end
end
