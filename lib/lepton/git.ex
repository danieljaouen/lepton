defmodule Lepton.Git do
  @moduledoc """
  Git, implemented in Elixir and compatible with upstream git's on-disk
  format (repositories can be moved between Lepton and any other git).

  This module holds the porcelain operations used by the `git` command
  and the editor's magit buffer; storage lives in `Lepton.Git.Object`,
  `Lepton.Git.Index` and `Lepton.Git.Pack`, networking in
  `Lepton.Git.Remote`.
  """

  alias Lepton.Git.{Config, Index, Object, Repo}

  # -- discovery -----------------------------------------------------------------------

  def root(nil), do: nil

  def root(dir) do
    cond do
      File.dir?(Path.join(dir, ".git")) -> dir
      # (a submodule: .git is a file naming its git directory)
      File.regular?(Path.join(dir, ".git")) and match?({:ok, "gitdir: " <> _}, File.read(Path.join(dir, ".git"))) -> dir
      dir in ["/", "."] or Path.dirname(dir) == dir -> nil
      true -> root(Path.dirname(dir))
    end
  end

  def branch(dir) do
    case root(dir) do
      nil -> nil
      r -> current_branch(Repo.open(r))
    end
  end

  @doc "Summary for the prompt (starship git_branch/git_status)."
  def prompt_info(cwd) do
    case root(cwd) do
      nil ->
        nil

      r ->
        repo = Repo.open(r)
        s = status(repo)
        count = fn list, how -> Enum.count(list, fn {_, h} -> h == how end) end
        {ahead, behind} = ahead_behind(repo)

        %{
          root: r,
          branch: current_branch(repo) || String.slice(head_sha(repo) || "", 0, 7),
          staged: length(s.staged),
          modified: count.(s.unstaged, :modified),
          deleted: count.(s.unstaged, :deleted) + count.(s.staged, :deleted),
          untracked: length(s.untracked),
          renamed: 0,
          conflicted: 0,
          ahead: ahead,
          behind: behind
        }
    end
  rescue
    _ -> nil
  end

  # -- refs --------------------------------------------------------------------------------

  def head_ref(repo) do
    case File.read(Path.join(repo.git_dir, "HEAD")) do
      {:ok, "ref: " <> ref} -> {:ref, String.trim(ref)}
      {:ok, sha} -> {:detached, String.trim(sha)}
      _ -> nil
    end
  end

  def current_branch(repo) do
    case head_ref(repo) do
      {:ref, "refs/heads/" <> b} -> b
      _ -> nil
    end
  end

  def head_sha(repo) do
    case head_ref(repo) do
      {:ref, ref} -> resolve_ref(repo, ref)
      {:detached, sha} -> sha
      nil -> nil
    end
  end

  def resolve_ref(repo, ref) do
    case File.read(Path.join(repo.git_dir, ref)) do
      {:ok, "ref: " <> other} -> resolve_ref(repo, String.trim(other))
      {:ok, sha} -> String.trim(sha)
      _ -> Map.get(packed_refs(repo), ref)
    end
  end

  def packed_refs(repo) do
    case File.read(Path.join(repo.git_dir, "packed-refs")) do
      {:ok, text} ->
        for line <- String.split(text, "\n", trim: true), not String.starts_with?(line, ["#", "^"]), into: %{} do
          [sha, ref] = String.split(line, " ", parts: 2)
          {ref, sha}
        end

      _ ->
        %{}
    end
  end

  def update_ref(repo, ref, sha) do
    path = Path.join(repo.git_dir, ref)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, sha <> "\n")
  end

  def update_head(repo, sha) do
    case head_ref(repo) do
      {:ref, ref} -> update_ref(repo, ref, sha)
      _ -> File.write!(Path.join(repo.git_dir, "HEAD"), sha <> "\n")
    end
  end

  def branches(repo) do
    loose =
      Path.wildcard(Path.join(repo.git_dir, "refs/heads/**/*"))
      |> Enum.filter(&File.regular?/1)
      |> Enum.map(&Path.relative_to(&1, Path.join(repo.git_dir, "refs/heads")))

    packed = for "refs/heads/" <> b <- Map.keys(packed_refs(repo)), do: b
    Enum.uniq(loose ++ packed) |> Enum.sort()
  end

  def remote_branches(repo) do
    loose =
      Path.wildcard(Path.join(repo.git_dir, "refs/remotes/**/*"))
      |> Enum.filter(&File.regular?/1)
      |> Enum.map(&Path.relative_to(&1, Path.join(repo.git_dir, "refs/remotes")))

    packed = for "refs/remotes/" <> b <- Map.keys(packed_refs(repo)), do: b
    Enum.uniq(loose ++ packed) |> Enum.reject(&String.ends_with?(&1, "/HEAD")) |> Enum.sort()
  end

  @doc "Resolve a revision: sha prefix, branch, tag, HEAD, HEAD~N, HEAD^."
  def rev_parse(repo, rev) do
    case String.split(rev, ":", parts: 2) do
      [base, path] when base != "" -> with sha when is_binary(sha) <- rev_parse(repo, base), do: tree_path(repo, sha, path)
      _ -> rev_parse_commit(repo, rev)
    end
  end

  # REV:PATH: the blob (or tree) at PATH in REV's tree.
  defp tree_path(repo, sha, path) do
    tree =
      case Object.read(repo, sha) do
        {:ok, {:commit, content}} -> Object.parse_commit(content).tree
        {:ok, {:tree, _}} -> sha
        _ -> nil
      end

    path
    |> String.split("/", trim: true)
    |> Enum.reduce_while(tree, fn name, at ->
      with s when is_binary(s) <- at,
           {:ok, {:tree, content}} <- Object.read(repo, s),
           {_mode, _name, found} <- Enum.find(Object.parse_tree(content), &(elem(&1, 1) == name)) do
        {:cont, found}
      else
        _ -> {:halt, nil}
      end
    end)
  end

  defp rev_parse_commit(repo, rev) do
    case Regex.run(~r/^(.+?)(~(\d*)|\^+)$/, rev) do
      [_, base, "~" <> _, n] ->
        n = if n == "", do: 1, else: String.to_integer(n)
        with sha when is_binary(sha) <- rev_parse(repo, base), do: nth_parent(repo, sha, n)

      [_, base, carets] ->
        with sha when is_binary(sha) <- rev_parse(repo, base), do: nth_parent(repo, sha, String.length(carets))

      nil ->
        cond do
          rev in ["HEAD", "@"] -> head_sha(repo)
          sha = resolve_ref(repo, "refs/heads/" <> rev) -> sha
          sha = resolve_ref(repo, "refs/tags/" <> rev) -> peel(repo, sha)
          sha = resolve_ref(repo, "refs/remotes/" <> rev) -> sha
          sha = resolve_ref(repo, rev) -> sha
          Regex.match?(~r/^[0-9a-f]{4,40}$/, rev) -> expand_sha(repo, rev)
          true -> nil
        end
    end
  end

  defp peel(repo, sha) do
    case Object.read(repo, sha) do
      {:ok, {:tag, content}} -> content |> String.split("\n") |> hd() |> String.replace_prefix("object ", "")
      _ -> sha
    end
  end

  defp nth_parent(_repo, sha, 0), do: sha

  defp nth_parent(repo, sha, n) do
    case read_commit(repo, sha).parents do
      [p | _] -> nth_parent(repo, p, n - 1)
      [] -> nil
    end
  end

  defp expand_sha(repo, prefix) when byte_size(prefix) == 40, do: if(Object.exists?(repo, prefix), do: prefix)

  defp expand_sha(repo, prefix) do
    case Object.matching(repo, prefix) do
      [one] ->
        one

      # (several objects: the commit, if only one of them is)
      several ->
        case Enum.filter(several, &match?({:ok, {:commit, _}}, Object.read(repo, &1))) do
          [one] -> one
          _ -> nil
        end
    end
  end

  # -- trees ---------------------------------------------------------------------------------

  # A submodule's tree entry (a gitlink): the commit of another repository.
  @gitlink "160000"

  @doc "Is this a submodule's entry (tree mode, or index mode)?"
  def gitlink?(mode), do: mode in [@gitlink, 0o160000]

  # The submodules' paths in an index or flattened tree.
  defp gitlinks(entries) do
    for {path, e} <- entries, gitlink?(if(is_map(e), do: e.mode, else: elem(e, 0))), do: path
  end

  defp inside?(path, dirs), do: Enum.any?(dirs, &String.starts_with?(path, &1 <> "/"))

  def read_commit(repo, sha) do
    {:commit, content} = Object.read!(repo, sha)
    content |> Object.parse_commit() |> Map.put(:sha, sha)
  end

  @doc "Flatten a tree to %{path => {mode, sha}}."
  def flatten_tree(repo, sha, prefix \\ "") do
    {:tree, content} = Object.read!(repo, sha)

    content
    |> Object.parse_tree()
    |> Enum.reduce(%{}, fn {mode, name, s}, acc ->
      path = if prefix == "", do: name, else: prefix <> "/" <> name
      if mode == "40000", do: Map.merge(acc, flatten_tree(repo, s, path)), else: Map.put(acc, path, {mode, s})
    end)
  end

  @doc "The object at `path` (\"lib/x.ex\", a file or a folder) in tree `sha`: its sha, or nil."
  def tree_entry(_repo, sha, ""), do: sha

  def tree_entry(repo, sha, path) do
    [name | rest] = String.split(path, "/", parts: 2)

    with {:tree, content} <- Object.read!(repo, sha),
         {_, _, s} <- Enum.find(Object.parse_tree(content), fn {_, n, _} -> n == name end) do
      case rest do
        [] -> s
        [more] -> tree_entry(repo, s, more)
      end
    else
      _ -> nil
    end
  end

  @doc """
  Does commit `c` change any of `paths` (repository-relative; "" is all)?
  As git log PATH shows them: what's at the path differs from what each
  parent has (a merge that kept one parent's is left out), or a first
  commit has it.
  """
  def touches?(repo, c, paths) do
    parents = Enum.map(c.parents, &read_commit(repo, &1).tree)

    Enum.any?(paths, fn p ->
      mine = tree_entry(repo, c.tree, p)
      if parents == [], do: mine != nil, else: Enum.all?(parents, &(tree_entry(repo, &1, p) != mine))
    end)
  end

  def head_tree(repo) do
    case head_sha(repo) do
      nil -> %{}
      sha -> flatten_tree(repo, read_commit(repo, sha).tree)
    end
  end

  @doc "Write tree objects for an index; returns the root tree sha."
  def write_tree(repo, index) do
    files = for {path, e} <- index, do: {String.split(path, "/"), e}
    build_tree(repo, files)
  end

  defp build_tree(repo, files) do
    {blobs, dirs} = Enum.split_with(files, fn {parts, _} -> length(parts) == 1 end)

    blob_entries = for {[name], e} <- blobs, do: {Integer.to_string(e.mode, 8), name, e.sha}

    dir_entries =
      dirs
      |> Enum.group_by(fn {[d | _], _} -> d end, fn {[_ | rest], e} -> {rest, e} end)
      |> Enum.map(fn {d, children} -> {"40000", d, build_tree(repo, children)} end)

    Object.write(repo, :tree, Object.encode_tree(blob_entries ++ dir_entries))
  end

  # -- worktree ---------------------------------------------------------------------------

  @doc """
  Worktree files (relative paths), honouring .gitignore (the top one, and
  those in subdirectories, for what is under them), .git/info/exclude and
  core.excludesfile.
  """
  def worktree_files(repo) do
    ignore = ignore_rules(repo)
    walk(repo.root, "", ignore)
  end

  defp walk(root, rel, ignore) do
    dir = if rel == "", do: root, else: Path.join(root, rel)
    # A subdirectory's own .gitignore: its patterns, for paths under it (later rules win).
    ignore = if rel != "", do: ignore ++ ignore_file(Path.join(dir, ".gitignore"), rel), else: ignore

    case File.ls(dir) do
      {:ok, names} ->
        Enum.flat_map(Enum.sort(names), fn name ->
          path = if rel == "", do: name, else: rel <> "/" <> name
          full = Path.join(root, path)

          cond do
            name == ".git" -> []
            ignored?(ignore, path, File.dir?(full)) -> []
            File.dir?(full) and not symlink?(full) -> walk(root, path, ignore)
            true -> [path]
          end
        end)

      _ ->
        []
    end
  end

  defp symlink?(p), do: match?({:ok, %{type: :symlink}}, File.lstat(p))
  # There, or a symlink (whose target may not be: a dangling link is still a file to git).
  defp present?(p), do: File.exists?(p) or symlink?(p)

  defp ignore_rules(repo) do
    global = Config.get(Config.load(repo), "core", "excludesfile")
    global = global && String.replace_prefix(global, "~", System.get_env("HOME") || "/root")

    [Path.join(repo.root, ".gitignore"), Path.join(repo.git_dir, "info/exclude"), global]
    |> Enum.reject(&is_nil/1)
    |> Enum.flat_map(&ignore_file(&1, ""))
  end

  # The rules of one ignore file, for paths under `base` ("" for the top).
  defp ignore_file(file, base) do
    case File.read(file) do
      {:ok, text} ->
        text
        |> String.split("\n")
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == "" or String.starts_with?(&1, "#")))
        |> Enum.map(&compile_ignore(&1, base))

      _ ->
        []
    end
  end

  defp compile_ignore(pattern, base) do
    {negate, pattern} = if String.starts_with?(pattern, "!"), do: {true, String.slice(pattern, 1..-1//1)}, else: {false, pattern}
    {dir_only, pattern} = if String.ends_with?(pattern, "/"), do: {true, String.trim_trailing(pattern, "/")}, else: {false, pattern}
    anchored = String.contains?(String.trim_leading(pattern, "/"), "/") or String.starts_with?(pattern, "/")
    pattern = String.trim_leading(pattern, "/")

    re =
      pattern
      |> Regex.escape()
      |> String.replace("\\*\\*/", "(?:.*/)?")
      |> String.replace("\\*\\*", ".*")
      |> String.replace("\\*", "[^/]*")
      |> String.replace("\\?", "[^/]")

    re =
      cond do
        base == "" and anchored -> "^" <> re <> "$"
        base == "" -> "(?:^|/)" <> re <> "$"
        anchored -> "^" <> Regex.escape(base) <> "/" <> re <> "$"
        true -> "^" <> Regex.escape(base) <> "/(?:.*/)?" <> re <> "$"
      end

    {Regex.compile!(re), negate, dir_only}
  end

  defp ignored?(rules, path, dir?) do
    Enum.reduce(rules, false, fn {re, negate, dir_only}, acc ->
      if (not dir_only or dir?) and Regex.match?(re, path), do: not negate, else: acc
    end)
  end

  defp blob_sha_of_file(full) do
    case File.lstat(full) do
      {:ok, %{type: :symlink}} -> {:ok, target} = File.read_link(full); Object.hash(:blob, target)
      _ -> Object.hash(:blob, File.read!(full))
    end
  end

  # -- status --------------------------------------------------------------------------------

  def status(repo) do
    index = Index.read(repo)
    head = head_tree(repo)
    subs = gitlinks(index)
    # Files inside a submodule's directory are the submodule's.
    files = Enum.reject(worktree_files(repo), &inside?(&1, subs))
    file_set = MapSet.new(files)
    # (when the index was written: a file changed in that same second, or
    # later, may look unchanged by its size and time; it gets hashed)
    written = case File.stat(Path.join(repo.git_dir, "index"), time: :posix) do
      {:ok, st} -> st.mtime
      _ -> 0
    end

    staged =
      (for {path, e} <- index, not match?({_, sha} when sha == e.sha, head[path]) do
         {path, if(Map.has_key?(head, path), do: :modified, else: :"new file")}
       end ++ for(path <- Map.keys(head), not Map.has_key?(index, path), do: {path, :deleted}))
      |> Enum.sort()

    unstaged =
      for {path, e} <- Enum.sort(index), reduce: [] do
        acc ->
          full = Path.join(repo.root, path)

          cond do
            gitlink?(e.mode) -> acc
            not MapSet.member?(file_set, path) and not present?(full) -> acc ++ [{path, :deleted}]
            not present?(full) -> acc
            unchanged_stat?(full, e, written) -> acc
            blob_sha_of_file(full) != e.sha -> acc ++ [{path, :modified}]
            true -> acc
          end
      end

    untracked = Enum.reject(files, &Map.has_key?(index, &1))
    %{staged: staged, unstaged: unstaged, untracked: untracked}
  end

  defp unchanged_stat?(full, e, written) do
    case File.lstat(full, time: :posix) do
      {:ok, st} -> st.size == e.size and {st.mtime, 0} == e.mtime and e.size > 0 and st.mtime < written
      _ -> false
    end
  end

  def clean?(repo) do
    s = status(repo)
    s.staged == [] and s.unstaged == []
  end

  # -- staging ------------------------------------------------------------------------------

  def add(repo, paths) do
    index = Index.read(repo)
    subs = gitlinks(index)
    files = Enum.reject(worktree_files(repo), &inside?(&1, subs))

    targets =
      Enum.flat_map(paths, fn p ->
        rel = normalize_path(repo, p)

        cond do
          rel in ["", "."] -> files ++ deleted_in_index(repo, index, "")
          true ->
            matched = Enum.filter(files, &(&1 == rel or String.starts_with?(&1, rel <> "/")))
            missing = if matched == [] and Map.has_key?(index, rel), do: [rel], else: []
            missing2 = deleted_in_index(repo, index, rel)
            matched ++ missing ++ missing2
        end
      end)
      |> Enum.uniq()

    index =
      Enum.reduce(targets, index, fn rel, idx ->
        full = Path.join(repo.root, rel)

        cond do
          rel in subs ->
            idx

          File.exists?(full) or symlink?(full) ->
            content = if symlink?(full), do: elem(File.read_link(full), 1), else: File.read!(full)
            sha = Object.write(repo, :blob, content)
            Map.put(idx, rel, Index.entry_for(full, rel, sha))

          true ->
            Map.delete(idx, rel)
        end
      end)

    Index.write(repo, index)
    {:ok, targets}
  end

  defp deleted_in_index(repo, index, prefix) do
    for {path, _} <- index,
        prefix == "" or path == prefix or String.starts_with?(path, prefix <> "/"),
        not present?(Path.join(repo.root, path)),
        do: path
  end

  def normalize_path(repo, p) do
    full = Path.expand(p, repo.root)
    if full == repo.root, do: "", else: Path.relative_to(full, repo.root)
  end

  def rm(repo, paths, cached \\ false) do
    index = Index.read(repo)

    index =
      Enum.reduce(paths, index, fn p, idx ->
        rel = normalize_path(repo, p)
        unless cached, do: File.rm(Path.join(repo.root, rel))
        Map.delete(idx, rel)
      end)

    Index.write(repo, index)
  end

  @doc "Reset index entries to HEAD (git restore --staged / reset PATH)."
  def unstage(repo, :all), do: unstage(repo, Map.keys(Index.read(repo)) ++ Map.keys(head_tree(repo)))

  def unstage(repo, paths) do
    head = head_tree(repo)
    index = Index.read(repo)

    index =
      Enum.reduce(paths, index, fn p, idx ->
        rel = normalize_path(repo, p)

        case head[rel] do
          nil -> Map.delete(idx, rel)
          {mode, sha} ->
            full = Path.join(repo.root, rel)
            # (a file deleted from the worktree: an entry with no stat info, as git keeps it)
            base = if present?(full), do: Index.entry_for(full, rel, sha), else: %{path: rel, sha: sha, mode: 0, size: 0, mtime: {0, 0}, ctime: {0, 0}, ino: 0, dev: 0}
            Map.put(idx, rel, %{base | sha: sha, mode: String.to_integer(mode, 8), mtime: {0, 0}})
        end
      end)

    Index.write(repo, index)
  end

  @doc """
  Discard worktree changes (git restore PATH, git checkout -- PATH): each
  tracked file under PATH (a file or a directory: `.` is all of them, from
  there down) back as the index has it, deleted ones too. Untracked
  files are left alone, as git does. `{:error, path}` for a path that
  matches nothing git knows.
  """
  def restore(repo, paths) do
    index = Index.read(repo)
    rels = Enum.map(paths, &normalize_path(repo, &1))

    case Enum.find(Enum.zip(paths, rels), fn {_, rel} -> matching(index, rel) == [] end) do
      {p, _} ->
        {:error, "pathspec '#{p}' did not match any file(s) known to git"}

      nil ->
        chosen = rels |> Enum.flat_map(&matching(index, &1)) |> Enum.uniq()

        refreshed =
          # (not over a directory that has taken a file's place: that's the user's)
          for rel <- chosen, e = index[rel], e.mode != 0o160000, not real_dir?(Path.join(repo.root, rel)), into: %{} do
            full = Path.join(repo.root, rel)
            {:blob, content} = Object.read!(repo, e.sha)
            File.mkdir_p!(Path.dirname(full))

            if e.mode == 0o120000 do
              File.rm(full)
              File.ln_s!(content, full)
            else
              File.rm(full)
              File.write!(full, content)
              File.chmod(full, if(e.mode == 0o100755, do: 0o755, else: 0o644))
            end

            # (fresh stat info, so status is fast and accurate)
            {rel, %{Index.entry_for(full, rel, e.sha) | mode: e.mode}}
          end

        Index.write(repo, Map.merge(index, refreshed))
        :ok
    end
  end

  # The index's paths at or under `rel` ("" is the whole tree).
  defp matching(index, ""), do: Map.keys(index)
  defp matching(index, rel), do: for(p <- Map.keys(index), p == rel or String.starts_with?(p, rel <> "/"), do: p)

  defp real_dir?(path), do: match?({:ok, %{type: :directory}}, File.lstat(path))

  # -- commits ---------------------------------------------------------------------------------

  def identity(repo) do
    cfg = Config.load(repo)
    name = Config.get(cfg, "user", "name") || "root"
    email = Config.get(cfg, "user", "email") || "root@lepton"
    ts = System.os_time(:second)
    "#{name} <#{email}> #{ts} #{Lepton.Time.offset(Lepton.Time.local(ts))}"
  end

  def commit(repo, message, opts \\ []) do
    index = Index.read(repo)

    if index == %{} && !opts[:allow_empty] do
      {:error, "nothing to commit"}
    else
      tree = write_tree(repo, index)
      head = head_sha(repo)

      parents =
        cond do
          opts[:amend] && head -> read_commit(repo, head).parents
          head -> [head]
          true -> []
        end

      if !opts[:amend] && head && read_commit(repo, head).tree == tree && !opts[:allow_empty] do
        {:error, "nothing to commit, working tree clean"}
      else
        who = identity(repo)
        message = String.trim_trailing(message) <> "\n"
        body = ["tree #{tree}\n", Enum.map(parents, &"parent #{&1}\n"), "author #{who}\n", "committer #{who}\n", "\n", message]
        sha = Object.write(repo, :commit, IO.iodata_to_binary(body))
        update_head(repo, sha)
        {:ok, sha}
      end
    end
  end

  @doc """
  `git commit PATH...`: a commit of only those paths as they are in the
  worktree (the tracked files at or under each, deleted ones too), on
  top of HEAD; whatever else is staged stays staged, not in it. The
  index then has those paths as committed. `{:error, msg}` for a path
  git doesn't know, as git says it.
  """
  def commit_only(repo, message, paths, opts \\ []) do
    orig = Index.read(repo)
    head = head_tree(repo)
    known = Map.merge(head, orig)
    rels = Enum.map(paths, &(normalize_path(repo, &1) |> String.trim("/")))

    # (the paths' names as typed, for the error: opts[:as])
    case Enum.find(Enum.zip(opts[:as] || paths, rels), fn {_, rel} -> matching(known, if(rel == ".", do: "", else: rel)) == [] end) do
      {p, _} ->
        {:error, "error: pathspec '#{p}' did not match any file(s) known to git"}

      nil ->
        rels = Enum.map(rels, &if(&1 == ".", do: "", else: &1))
        under? = fn path -> Enum.any?(rels, &(&1 == "" or path == &1 or String.starts_with?(path, &1 <> "/"))) end

        # (HEAD's tree, the paths' worktree files over it: not the untracked ones)
        unstage(repo, :all)
        add(repo, Enum.map(rels, &Path.join(repo.root, &1)))
        staged = Index.read(repo) |> Map.filter(fn {path, _} -> not under?.(path) or Map.has_key?(known, path) end)
        Index.write(repo, staged)

        case commit(repo, message, opts) do
          {:ok, _} = ok ->
            Index.write(repo, Map.merge(Map.reject(orig, fn {path, _} -> under?.(path) end), Map.filter(staged, fn {path, _} -> under?.(path) end)))
            ok

          error ->
            Index.write(repo, orig)
            error
        end
    end
  end

  def last_message(repo) do
    case head_sha(repo) do
      nil -> ""
      sha -> read_commit(repo, sha).message
    end
  end

  def head_summary(repo) do
    branch = current_branch(repo) || "(detached)"

    case head_sha(repo) do
      nil -> "#{branch}  (no commits yet)"
      sha -> "#{branch}  #{String.slice(sha, 0, 7)} #{read_commit(repo, sha).subject}"
    end
  end

  def log(repo, n, from \\ nil) do
    case from || head_sha(repo) do
      nil -> []
      sha -> walk_log(repo, [sha], MapSet.new(), n, [])
    end
  end

  @doc """
  The newest `n` commits reachable from any of `from` but none of `without`
  (`git log A..B`: from B, without A), newest first.
  """
  def log_between(repo, n, from, []), do: walk_log(repo, Enum.uniq(from), MapSet.new(), n, [])

  def log_between(repo, n, from, without) do
    {own, _} = commits_apart(repo, Enum.uniq(from), without)
    own = MapSet.new(own)
    walk_log(repo, from |> Enum.uniq() |> Enum.filter(&(&1 in own)), MapSet.new(), n, [], own)
  end

  # Newest-first traversal (by commit time) across merges; with `within`,
  # only those commits.
  defp walk_log(repo, queue, seen, n, acc, within \\ nil)
  defp walk_log(_repo, [], _seen, _n, acc, _within), do: Enum.reverse(acc)
  defp walk_log(_repo, _queue, _seen, 0, acc, _within), do: Enum.reverse(acc)

  defp walk_log(repo, queue, seen, n, acc, within) do
    commits = Enum.map(queue, &read_commit(repo, &1))
    newest = Enum.max_by(commits, & &1.time)
    rest = Enum.reject(queue, &(&1 == newest.sha))
    seen = MapSet.put(seen, newest.sha)
    parents = Enum.reject(newest.parents, &(MapSet.member?(seen, &1) or &1 in rest or (within != nil and &1 not in within)))
    walk_log(repo, rest ++ parents, seen, n - 1, [newest | acc], within)
  end

  def ahead_behind(repo) do
    with b when is_binary(b) <- current_branch(repo),
         local when is_binary(local) <- head_sha(repo),
         remote when is_binary(remote) <- resolve_ref(repo, "refs/remotes/origin/" <> b) do
      if local == remote, do: {0, 0}, else: count_apart(repo, local, remote)
    else
      _ -> {0, 0}
    end
  rescue
    _ -> {0, 0}
  end

  @doc """
  How many commits `a` has that `b` doesn't, and `b` that `a` doesn't:
  `{ahead, behind}`. As git does it: the commits are walked newest
  first from both, each marked with which side reaches it (1 a, 2 b, 3
  both), until all that's left is reached by both, however long the
  history.
  """
  def count_apart(repo, a, b) do
    {ahead, behind} = commits_apart(repo, [a], [b])
    {length(ahead), length(behind)}
  end

  @doc """
  The commits reachable from any of `as` but none of `bs`, and the other
  way round: `{only_as, only_bs}` (shas, newest first). The walk stops
  where the histories meet, so it reads only the commits that differ
  (and a few shared ones), however long the history.
  """
  def commits_apart(repo, as, bs) do
    marks = Enum.reduce(bs, Map.new(as, &{&1, 1}), fn b, m -> Map.update(m, b, 2, &Bitwise.bor(&1, 2)) end)
    times = Map.new(Map.keys(marks), &{&1, commit_time(repo, &1)})
    queue = Enum.reduce(Map.keys(marks), :gb_sets.empty(), &:gb_sets.add({-times[&1], &1}, &2))
    {marks, times, seen} = walk_apart(repo, queue, marks, times, MapSet.new())

    # (each side's own, by their final marks: a commit first reached from
    # one side may turn out to be the other's too)
    side = fn m -> seen |> Enum.filter(&(marks[&1] == m)) |> Enum.sort_by(&{-times[&1], &1}) end
    {side.(1), side.(2)}
  end

  # Newest first. Commits can share a time (made in the same second), so
  # a commit may be walked before a child of it: when its mark grows
  # after it was walked, it's walked again, passing the new mark on. The
  # walk ends when all that's left is both sides' and older than every
  # commit found on only one side.
  defp walk_apart(repo, queue, marks, times, seen) do
    oldest_own = seen |> Enum.filter(&(marks[&1] != 3)) |> Enum.map(&times[&1]) |> Enum.min(fn -> nil end)

    done =
      :gb_sets.is_empty(queue) or
        (Enum.all?(:gb_sets.to_list(queue), fn {_, sha} -> marks[sha] == 3 end) and
           (oldest_own == nil or -elem(:gb_sets.smallest(queue), 0) < oldest_own))

    if done do
      {marks, times, seen}
    else
      {{_, sha}, queue} = :gb_sets.take_smallest(queue)
      mark = marks[sha]
      seen = MapSet.put(seen, sha)

      {queue, marks, times} =
        Enum.reduce(read_commit(repo, sha).parents, {queue, marks, times}, fn p, {q, m, t} ->
          old = Map.get(m, p, 0)
          new = Bitwise.bor(old, mark)

          if new == old do
            {q, m, t}
          else
            t = Map.put_new_lazy(t, p, fn -> commit_time(repo, p) end)
            {:gb_sets.add({-t[p], p}, q), Map.put(m, p, new), t}
          end
        end)

      walk_apart(repo, queue, marks, times, seen)
    end
  end

  defp commit_time(repo, sha) do
    c = read_commit(repo, sha)

    # (the committer's time, as git orders by; else the author's)
    case c[:committer] && Regex.run(~r/ (\d+) [-+]\d{4}$/, c.committer) do
      [_, t] -> String.to_integer(t)
      _ -> c[:time] || 0
    end
  end

  # -- diffs ----------------------------------------------------------------------------------

  defp blob(repo, sha) do
    {:blob, c} = Object.read!(repo, sha)
    c
  end

  # What a diff shows for an entry: the file, or for a submodule its
  # commit, as git does ("Subproject commit SHA").
  defp shown(repo, mode, sha), do: if(gitlink?(mode), do: "Subproject commit #{sha}\n", else: blob(repo, sha))

  def file_diff(repo, path, kind) do
    index = Index.read(repo)
    head = head_tree(repo)
    full = Path.join(repo.root, path)

    {old, new} =
      case kind do
        :untracked -> {"", File.read!(full)}
        :unstaged -> {(index[path] && shown(repo, index[path].mode, index[path].sha)) || "", if(File.regular?(full), do: File.read!(full), else: "")}
        :staged -> {(head[path] && shown(repo, elem(head[path], 0), elem(head[path], 1))) || "", (index[path] && shown(repo, index[path].mode, index[path].sha)) || ""}
      end

    Lepton.Diff.unified(old, new, "a/" <> path, "b/" <> path, header: "")
  end

  @doc "Full unified diff: :unstaged (worktree vs index) or :staged (index vs HEAD)."
  def diff_text(repo, kind, paths \\ []) do
    s = status(repo)

    entries =
      case kind do
        :unstaged -> s.unstaged
        :staged -> s.staged
      end

    entries
    |> Enum.filter(fn {p, _} -> paths == [] or Enum.any?(paths, &(p == &1 or String.starts_with?(p, &1 <> "/"))) end)
    |> Enum.map_join(fn {path, _} ->
      body = file_diff(repo, path, kind)
      if body == "", do: "", else: "diff --git a/#{path} b/#{path}\n--- a/#{path}\n+++ b/#{path}\n" <> body
    end)
  end

  def commit_diff(repo, sha) do
    c = read_commit(repo, sha)
    new = flatten_tree(repo, c.tree)
    old = case c.parents do
      [p | _] -> flatten_tree(repo, read_commit(repo, p).tree)
      [] -> %{}
    end

    (Map.keys(new) ++ Map.keys(old))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.map_join(fn path ->
      a = if old[path], do: shown(repo, elem(old[path], 0), elem(old[path], 1)), else: ""
      b = if new[path], do: shown(repo, elem(new[path], 0), elem(new[path], 1)), else: ""
      body = Lepton.Diff.unified(a, b, "", "", header: "")
      if body == "", do: "", else: "diff --git a/#{path} b/#{path}\n--- a/#{path}\n+++ b/#{path}\n" <> body
    end)
  end

  # -- branches & checkout ------------------------------------------------------------------------

  def create_branch(repo, name, start \\ nil) do
    cond do
      resolve_ref(repo, "refs/heads/" <> name) -> {:error, "a branch named '#{name}' already exists"}
      sha = start || head_sha(repo) -> update_ref(repo, "refs/heads/" <> name, sha); :ok
      true -> {:error, "not a valid object name: 'HEAD'"}
    end
  end

  def delete_branch(repo, name) do
    if current_branch(repo) == name do
      {:error, "cannot delete branch '#{name}' checked out"}
    else
      case File.rm(Path.join(repo.git_dir, "refs/heads/" <> name)) do
        :ok -> :ok
        _ -> {:error, "branch '#{name}' not found"}
      end
    end
  end

  def checkout(repo, target) do
    cond do
      resolve_ref(repo, "refs/heads/" <> target) ->
        with :ok <- switch_tree(repo, rev_parse(repo, target)) do
          File.write!(Path.join(repo.git_dir, "HEAD"), "ref: refs/heads/#{target}\n")
          :ok
        end

      remote = resolve_ref(repo, "refs/remotes/origin/" <> target) ->
        # Like git: create a local tracking branch from origin/<name>.
        with :ok <- switch_tree(repo, remote) do
          update_ref(repo, "refs/heads/" <> target, remote)
          File.write!(Path.join(repo.git_dir, "HEAD"), "ref: refs/heads/#{target}\n")
          Config.set(repo, "branch \"#{target}\"", "remote", "origin")
          Config.set(repo, "branch \"#{target}\"", "merge", "refs/heads/" <> target)
          :ok
        end

      sha = rev_parse(repo, target) ->
        with :ok <- switch_tree(repo, sha) do
          File.write!(Path.join(repo.git_dir, "HEAD"), sha <> "\n")
          :ok
        end

      true ->
        {:error, "pathspec '#{target}' did not match any file(s) known to git"}
    end
  end

  @doc "Make the worktree and index match commit `sha` (refuses to clobber changes)."
  def switch_tree(repo, sha, force \\ false) do
    if not force and not clean?(repo) do
      {:error, "Your local changes would be overwritten. Commit or stash them first."}
    else
      old = head_tree(repo)
      new = flatten_tree(repo, read_commit(repo, sha).tree)
      write_worktree(repo, old, new)
      :ok
    end
  end

  @doc """
  Make the worktree match tree `new`, given that it currently matches `old`.
  With `force`, every file of `new` is rewritten even if unchanged in the
  trees (discarding local modifications).
  """
  def write_worktree(repo, old, new, force \\ false) do
    for {path, _} <- old, not Map.has_key?(new, path) do
      File.rm(Path.join(repo.root, path))
      prune_empty(repo, Path.dirname(Path.join(repo.root, path)))
    end

    index =
      for {path, {mode, sha}} <- new, into: %{} do
        full = Path.join(repo.root, path)

        cond do
          # A submodule: its commit is another repository's. Like git
          # without --recurse-submodules, an empty directory stands for it.
          mode == @gitlink ->
            File.mkdir_p!(full)

          not force and match?({^mode, ^sha}, old[path]) and present?(full) ->
            :ok

          true ->
            File.mkdir_p!(Path.dirname(full))
            content = blob(repo, sha)

            if mode == "120000" do
              File.rm(full)
              File.ln_s(content, full)
            else
              File.write!(full, content)
              if mode == "100755", do: File.chmod(full, 0o755)
            end
        end

        {path, if(mode == @gitlink, do: Index.gitlink_entry(path, sha), else: Index.entry_for(full, path, sha))}
      end

    Index.write(repo, index)
  end

  defp prune_empty(repo, dir) do
    if dir != repo.root and File.ls(dir) == {:ok, []} do
      File.rmdir(dir)
      prune_empty(repo, Path.dirname(dir))
    end
  end

  @doc """
  Move the current branch to `rev` (`HEAD~1`, `origin/main`, a sha ...),
  remembering where it was in ORIG_HEAD (so `reset --hard ORIG_HEAD`
  undoes it). `:soft` keeps the index and working tree, so the commits
  undone become staged changes; `:mixed` resets the index, keeping the
  changes in the working tree; `:hard` resets both, discarding them
  (files staged since are removed too).
  """
  def reset(repo, rev, mode) do
    case rev_parse(repo, rev) do
      nil ->
        {:error, "ambiguous argument '#{rev}': unknown revision or path not in the working tree."}

      sha ->
        old = Map.merge(index_tree(Index.read(repo)), head_tree(repo))
        if orig = head_sha(repo), do: File.write!(Path.join(repo.git_dir, "ORIG_HEAD"), orig <> "\n")
        update_head(repo, sha)
        new = flatten_tree(repo, read_commit(repo, sha).tree)

        case mode do
          :hard -> write_worktree(repo, old, new, true)
          :mixed -> Index.write(repo, tree_index(repo, new))
          :soft -> :ok
        end

        :ok
    end
  end

  # An index as a flattened tree ({mode, sha} by path), and back.
  defp index_tree(index), do: Map.new(index, fn {p, e} -> {p, {Integer.to_string(e.mode, 8), e.sha}} end)

  defp tree_index(repo, tree) do
    for {path, {mode, s}} <- tree, into: %{} do
      full = Path.join(repo.root, path)
      m = String.to_integer(mode, 8)

      # (stat info kept for a file that matches, so status stays quick)
      entry =
        if not gitlink?(mode) and present?(full) and File.regular?(full) and Object.hash(:blob, File.read!(full)) == s,
          do: Index.entry_for(full, path, s),
          else: %{path: path, sha: s, mode: m, size: 0, mtime: {0, 0}}

      {path, %{entry | mode: m}}
    end
  end

  @doc "Fast-forward the current branch to `sha` if possible."
  def fast_forward(repo, sha) do
    head = head_sha(repo)

    cond do
      head == sha -> {:ok, "Already up to date."}
      head == nil ->
        :ok = switch_tree(repo, sha, true)
        update_head(repo, sha)
        {:ok, "Fast-forward"}

      true ->
        # (which side has commits the other lacks: walked only as far as
        # the two histories differ, not the whole history)
        case commits_apart(repo, [head], [sha]) do
          {[], _} ->
            case switch_tree(repo, sha) do
              :ok -> update_head(repo, sha); {:ok, "Fast-forward #{String.slice(head, 0, 7)}..#{String.slice(sha, 0, 7)}"}
              err -> err
            end

          {_, []} ->
            {:ok, "Already up to date (local branch is ahead)."}

          _ ->
            {:error, "Not possible to fast-forward: the branches have diverged, and Lepton's git merges by fast-forward only.\nTo put your commits on top: git pull --rebase.\n(Or merge on GitHub: gh pr create, gh pr merge.)"}
        end
    end
  end

  # -- rebase ---------------------------------------------------------------------------------

  @doc """
  Put the current branch's own commits on top of `upstream` (a sha),
  as `git rebase` does when they don't clash: each is made again on
  `upstream` (its author and message kept), with the files it changed.
  A commit changing a file `upstream` changed too (differently) stops
  it before anything is changed: `{:error, why}`. Merges aren't
  replayed. ORIG_HEAD keeps where the branch was.
  """
  def rebase(repo, upstream) do
    head = head_sha(repo)

    cond do
      head == nil or head == upstream ->
        fast_forward(repo, upstream)

      not clean?(repo) ->
        {:error, "cannot rebase: You have unstaged changes. Commit or stash them first."}

      true ->
        case commits_apart(repo, [head], [upstream]) do
          {[], _} -> fast_forward(repo, upstream)
          {_, []} -> {:ok, "Current branch is up to date."}
          {mine, _} -> replay(repo, head, upstream, chain(repo, head, MapSet.new(mine), []))
        end
    end
  end

  # The branch's own commits oldest first, by their parents (commits made
  # in the same second can't be ordered by time).
  defp chain(repo, sha, mine, acc) do
    if MapSet.member?(mine, sha) do
      case read_commit(repo, sha).parents do
        [parent] -> chain(repo, parent, mine, [sha | acc])
        _ -> [sha | acc]
      end
    else
      acc
    end
  end

  defp replay(repo, head, upstream, mine) do
    commits = Enum.map(mine, &read_commit(repo, &1))
    base = hd(commits).parents

    with true <- Enum.all?(commits, &(length(&1.parents) == 1)) || {:error, "cannot rebase: the commits to move include a merge"},
         [base] <- base do
      tree_of = fn sha -> flatten_tree(repo, read_commit(repo, sha).tree) end
      base_tree = tree_of.(base)
      theirs = tree_of.(upstream)
      changed_upstream = tree_changes(base_tree, theirs)

      result =
        Enum.reduce_while(commits, {:ok, upstream, theirs}, fn c, {:ok, parent, tree} ->
          changes = tree_changes(tree_of.(hd(c.parents)), tree_of.(c.sha))
          clash = Enum.find(changes, fn {path, new} -> Map.has_key?(changed_upstream, path) and changed_upstream[path] != new end)

          if clash do
            {:halt, {:error, "could not apply #{String.slice(c.sha, 0, 7)}... #{c.subject}: #{elem(clash, 0)} was changed upstream too\nNothing was changed. Merge by hand: git reset --soft HEAD~#{length(commits)}, git stash, git pull, git stash pop, git commit."}}
          else
            tree = Enum.reduce(changes, tree, fn {path, :deleted}, t -> Map.delete(t, path); {path, v}, t -> Map.put(t, path, v) end)
            sha = write_tree(repo, Map.new(tree, fn {p, {mode, s}} -> {p, %{mode: String.to_integer(mode, 8), sha: s}} end))
            body = ["tree #{sha}\n", "parent #{parent}\n", "author #{c.author}\n", "committer #{identity(repo)}\n", "\n", c.message]
            {:cont, {:ok, Object.write(repo, :commit, IO.iodata_to_binary(body)), tree}}
          end
        end)

      case result do
        {:ok, new_head, tree} ->
          File.write!(Path.join(repo.git_dir, "ORIG_HEAD"), head <> "\n")
          write_worktree(repo, tree_of.(head), tree)
          update_head(repo, new_head)
          {:ok, "Successfully rebased #{length(commits)} commit#{if length(commits) == 1, do: "", else: "s"} onto #{String.slice(upstream, 0, 7)}."}

        err ->
          err
      end
    else
      {:error, _} = err -> err
      _ -> {:error, "cannot rebase: no common history"}
    end
  end

  # What changed from tree `a` to tree `b`: %{path => {mode, sha} | :deleted}.
  defp tree_changes(a, b) do
    gone = for {p, _} <- a, not Map.has_key?(b, p), into: %{}, do: {p, :deleted}
    for({p, v} <- b, a[p] != v, into: gone, do: {p, v})
  end

  # -- stash ----------------------------------------------------------------------------------

  @doc """
  Put the local changes (staged and not, to tracked files) aside on the
  stash stack and return the tree to HEAD. Untracked files stay, as with
  git. The stack is git's: refs/stash and its log, so `stash@{N}`.
  With `paths` (from the top of the tree: files, or folders, "" the
  whole tree), just their changes: the rest stay as they are.
  """
  def stash(repo, message \\ nil, paths \\ nil)

  def stash(repo, message, paths) when is_list(paths) do
    head = head_sha(repo) || raise "You do not have the initial commit yet"
    in? = fn p -> Enum.any?(paths, &(&1 == "" or p == &1 or String.starts_with?(p, &1 <> "/"))) end
    tree = head_tree(repo)
    index = Index.read(repo)
    # (HEAD, with the changes to those paths: staged ones in the index; the working tree's)
    keep = for {p, e} <- tree_index(repo, tree), not in?.(p), into: %{}, do: {p, e}
    sel_index = Map.merge(keep, for({p, e} <- index, in?.(p), into: %{}, do: {p, e}))
    sel_work = worktree_index(repo, sel_index, in?)
    head_tree_sha = read_commit(repo, head).tree

    if write_tree(repo, sel_index) == head_tree_sha and write_tree(repo, sel_work) == head_tree_sha do
      {:error, "No local changes to save"}
    else
      msg = save_stash(repo, head, sel_index, sel_work, message)
      # those paths back to HEAD, in the working tree and the index; the rest as they were
      old = for {p, v} <- Map.merge(index_tree(index), tree), in?.(p), into: %{}, do: {p, v}
      new = for {p, v} <- tree, in?.(p), into: %{}, do: {p, v}
      write_worktree(repo, old, new, true)
      Index.write(repo, Map.merge(for({p, e} <- index, not in?.(p), into: %{}, do: {p, e}), Index.read(repo)))
      {:ok, "Saved working directory and index state #{msg}"}
    end
  end

  def stash(repo, message, nil) do
    if clean?(repo) do
      {:error, "No local changes to save"}
    else
      head = head_sha(repo) || raise "You do not have the initial commit yet"
      index = Index.read(repo)
      msg = save_stash(repo, head, index, worktree_index(repo, index, fn _ -> true end), message)

      # back to HEAD, files staged since included
      tree = head_tree(repo)
      write_worktree(repo, Map.merge(index_tree(index), tree), tree, true)
      {:ok, "Saved working directory and index state #{msg}"}
    end
  end

  # `index` with the working tree's version of each tracked file `in?` takes.
  defp worktree_index(repo, index, in?) do
    Enum.reduce(index, index, fn {path, e}, acc ->
      full = Path.join(repo.root, path)

      cond do
        gitlink?(e.mode) or not in?.(path) -> acc
        present?(full) and not File.dir?(full) -> Map.put(acc, path, %{e | sha: Object.write(repo, :blob, read_file(full))})
        true -> Map.delete(acc, path)
      end
    end)
  end

  # The stash commits (the index's, then the working tree's, on top of
  # HEAD) and refs/stash's log: the message.
  defp save_stash(repo, head, index, work, message) do
    index_tree = write_tree(repo, index)
    who = identity(repo)
    branch = current_branch(repo) || "(no branch)"
    msg = if message, do: "On #{branch}: #{message}", else: "WIP on #{branch}: #{String.slice(head, 0, 7)} #{read_commit(repo, head).subject}"
    i_commit = Object.write(repo, :commit, "tree #{index_tree}\nparent #{head}\nauthor #{who}\ncommitter #{who}\n\nindex on #{msg}\n")
    w_tree = write_tree(repo, work)
    w_commit = Object.write(repo, :commit, "tree #{w_tree}\nparent #{head}\nparent #{i_commit}\nauthor #{who}\ncommitter #{who}\n\n#{msg}\n")
    old = resolve_ref(repo, "refs/stash") || String.duplicate("0", 40)
    update_ref(repo, "refs/stash", w_commit)
    log = Path.join(repo.git_dir, "logs/refs/stash")
    File.mkdir_p!(Path.dirname(log))
    File.write!(log, "#{old} #{w_commit} #{who}\t#{msg}\n", [:append])
    msg
  end

  defp read_file(full) do
    case File.lstat(full) do
      {:ok, %{type: :symlink}} -> File.read_link!(full)
      _ -> File.read!(full)
    end
  end

  @doc "The stash stack, newest first: [{sha, message}] (stash@{0} first)."
  def stash_list(repo) do
    case File.read(Path.join(repo.git_dir, "logs/refs/stash")) do
      {:ok, text} ->
        text
        |> String.split("\n", trim: true)
        |> Enum.map(fn line ->
          [head, msg] = String.split(line, "\t", parts: 2) |> then(fn [h] -> [h, ""]; l -> l end)
          [_old, new | _] = String.split(head, " ")
          {new, msg}
        end)
        |> Enum.reverse()

      _ ->
        case resolve_ref(repo, "refs/stash") do
          nil -> []
          sha -> [{sha, read_commit(repo, sha).subject}]
        end
    end
  end

  @doc "Which stash entry `ref` names (`stash@{N}`, `N`, nil for the newest): its index or an error."
  def stash_index(repo, ref) do
    n =
      case ref do
        nil -> 0
        "stash@{" <> rest -> rest |> String.trim_trailing("}") |> Integer.parse() |> then(fn {n, ""} -> n; _ -> -1 end)
        other -> other |> Integer.parse() |> then(fn {n, ""} -> n; _ -> -1 end)
      end

    cond do
      stash_list(repo) == [] -> {:error, "No stash entries found."}
      n < 0 or n >= length(stash_list(repo)) -> {:error, "#{ref} is not a valid reference"}
      true -> {:ok, n}
    end
  end

  @doc "Drop stash entry `n` from the stack."
  def stash_drop(repo, n) do
    list = stash_list(repo)
    {sha, _} = Enum.at(list, n)
    rest = List.delete_at(list, n)
    log = Path.join(repo.git_dir, "logs/refs/stash")

    case rest do
      [] ->
        File.rm(Path.join(repo.git_dir, "refs/stash"))
        File.rm(log)

      [{top, _} | _] ->
        update_ref(repo, "refs/stash", top)
        who = identity(repo)

        {lines, _} =
          rest
          |> Enum.reverse()
          |> Enum.map_reduce(String.duplicate("0", 40), fn {s, msg}, prev -> {"#{prev} #{s} #{who}\t#{msg}\n", s} end)

        File.write!(log, lines)
    end

    {:ok, "Dropped stash@{#{n}} (#{String.slice(sha, 0, 7)})"}
  end

  @doc """
  Apply stash entry `n` to the working tree: each file it changed gets
  that change merged in, line by line, with what has changed since it
  was stashed (a pull, say). Refuses when one of those files has local
  changes. `{:ok, conflicts}` (paths left with conflict markers) or
  `{:error, message}`.
  """
  def stash_apply(repo, n) do
    {sha, _} = Enum.at(stash_list(repo), n)
    c = read_commit(repo, sha)
    base = flatten_tree(repo, read_commit(repo, hd(c.parents)).tree)
    theirs = flatten_tree(repo, c.tree)
    head = head_tree(repo)
    index = Index.read(repo)
    changed = (Map.keys(base) ++ Map.keys(theirs)) |> Enum.uniq() |> Enum.filter(&(base[&1] != theirs[&1])) |> Enum.reject(&gitlink?(elem(theirs[&1] || base[&1], 0)))

    content = fn path ->
      full = Path.join(repo.root, path)
      if present?(full) and not File.dir?(full), do: read_file(full)
    end

    blob_of = fn
      nil -> nil
      {_, s} -> blob(repo, s)
    end

    dirty =
      Enum.filter(changed, fn p ->
        cur = content.(p)
        staged = index[p] && {Integer.to_string(index[p].mode, 8), index[p].sha}
        cur != blob_of.(head[p]) or staged != head[p]
      end)

    if dirty != [] do
      {:error,
       "error: Your local changes to the following files would be overwritten by merge:\n" <>
         Enum.map_join(dirty, "\n", &("\t" <> &1)) <> "\nPlease commit your changes or stash them before you merge."}
    else
      {index, conflicts} =
        Enum.reduce(changed, {index, []}, fn p, {index, conflicts} ->
          full = Path.join(repo.root, p)
          b = blob_of.(base[p])
          t = blob_of.(theirs[p])
          cur = content.(p)

          write = fn text ->
            File.mkdir_p!(Path.dirname(full))
            File.write!(full, text)
            if match?({"100755", _}, theirs[p]), do: File.chmod(full, 0o755)
          end

          cond do
            cur == t ->
              {index, conflicts}

            # deleted in the stash
            t == nil ->
              if cur == b do
                File.rm(full)
                {Map.delete(index, p), conflicts}
              else
                {index, [p | conflicts]}
              end

            # added in the stash (staged again, as git does)
            cur == nil and b == nil ->
              write.(t)
              {Map.put(index, p, Index.entry_for(full, p, Object.write(repo, :blob, t))), conflicts}

            cur == b ->
              write.(t)
              {index, conflicts}

            true ->
              case Lepton.Diff.merge3(b || "", cur || "", t) do
                {:ok, text} -> write.(text); {index, conflicts}
                {:conflict, text} -> write.(text); {index, [p | conflicts]}
              end
          end
        end)

      Index.write(repo, index)
      {:ok, Enum.reverse(conflicts)}
    end
  end

  @doc "Apply the newest stash entry (or `ref`) and drop it, unless it conflicted."
  def stash_pop(repo, ref \\ nil) do
    with {:ok, n} <- stash_index(repo, ref) do
      case stash_apply(repo, n) do
        {:ok, []} -> stash_drop(repo, n)
        {:ok, conflicts} -> {:conflict, conflicts}
        error -> error
      end
    end
  end

  def remote_url(repo, name), do: Config.get(Config.load(repo), "remote \"#{name}\"", "url")

  # -- submodules -------------------------------------------------------------------------------

  @doc """
  The submodules: `[%{path, sha (the commit recorded), url (from
  .gitmodules), head (the one checked out, or nil if not)}]`.
  """
  def submodules(repo) do
    urls =
      case File.read(Path.join(repo.root, ".gitmodules")) do
        {:ok, text} ->
          cfg = Config.parse(text)
          for {"submodule " <> _, kv} <- cfg, kv["path"], into: %{}, do: {kv["path"], kv["url"]}

        _ ->
          %{}
      end

    for {path, e} <- Index.read(repo), gitlink?(e.mode) do
      dir = Path.join(repo.root, path)
      head = if Lepton.Git.root(dir) == dir, do: head_sha(Repo.open(dir))
      %{path: path, sha: e.sha, url: urls[path], head: head}
    end
    |> Enum.sort_by(& &1.path)
  end

  @doc """
  Check out each submodule (or those under `paths`) at the commit this
  repository records, fetching it if it isn't there; with `init`, clone
  one that isn't checked out yet (from .gitmodules). Returns
  `[{path, :ok | :skipped | {:checked_out, sha} | {:error, msg}}]`.
  """
  def submodule_update(repo, paths, init, remote_opts) do
    rels = Enum.map(paths, &normalize_path(repo, &1))

    for s <- submodules(repo), rels == [] or Enum.any?(rels, &(&1 == "" or s.path == &1 or String.starts_with?(s.path, &1 <> "/"))) do
      dir = Path.join(repo.root, s.path)

      result =
        cond do
          s.head == s.sha ->
            :ok

          s.head == nil and not init ->
            :skipped

          s.head == nil and s.url == nil ->
            {:error, "no url for #{s.path} in .gitmodules"}

          true ->
            with :ok <- (if s.head, do: :ok, else: clone_submodule(s.url, dir, remote_opts)),
                 sub = Repo.open(dir),
                 :ok <- fetch_if_missing(sub, s.sha, remote_opts),
                 :ok <- checkout(sub, s.sha) do
              {:checked_out, s.sha}
            end
        end

      {s.path, result}
    end
  end

  defp clone_submodule(url, dir, opts) do
    case Lepton.Git.Remote.clone(url, dir, opts) do
      {:ok, _} -> :ok
      err -> err
    end
  end

  defp fetch_if_missing(sub, sha, opts) do
    if Object.exists?(sub, sha) do
      :ok
    else
      case Lepton.Git.Remote.fetch(sub, "origin", opts) do
        {:ok, _} -> if Object.exists?(sub, sha), do: :ok, else: {:error, "commit #{String.slice(sha, 0, 7)} not found in its remote"}
        err -> err
      end
    end
  end
end

defmodule Lepton.Git.Config do
  @moduledoc """
  git-config files: `~/.gitconfig` (with `[include] path = ...`, as the
  user's dotfiles use for `.gitconfig.local`) and `.git/config`.
  Stored as `%{"section" | "section \\"sub\\"" => %{key => value}}`; keys
  are case-insensitive.
  """

  def parse(text, base_dir \\ nil) do
    {cfg, _} =
      text
      |> String.split("\n")
      |> Enum.reduce({%{}, nil}, fn raw, {cfg, section} ->
        line = raw |> String.trim() |> strip_comment()

        cond do
          line == "" ->
            {cfg, section}

          m = Regex.run(~r/^\[\s*([A-Za-z0-9.\-]+)(?:\s+"([^"]*)")?\s*\]$/, line) ->
            sec = case m do
              [_, s, sub] -> "#{String.downcase(s)} \"#{sub}\""
              [_, s] -> String.downcase(s)
            end

            {Map.put_new(cfg, sec, %{}), sec}

          section != nil ->
            {k, v} =
              case String.split(line, "=", parts: 2) do
                [k, v] -> {String.trim(k) |> String.downcase(), unquote_value(String.trim(v))}
                [k] -> {String.trim(k) |> String.downcase(), "true"}
              end

            cfg = Map.update(cfg, section, %{k => v}, &Map.put(&1, k, v))
            cfg = if section == "include" and k == "path" and base_dir, do: include(cfg, Path.expand(v, base_dir)), else: cfg
            {cfg, section}

          true ->
            {cfg, section}
        end
      end)

    cfg
  end

  defp include(cfg, path) do
    case File.read(path) do
      {:ok, text} -> deep_merge(cfg, parse(text, Path.dirname(path)))
      _ -> cfg
    end
  end

  defp deep_merge(a, b), do: Map.merge(a, b, fn _k, x, y -> Map.merge(x, y) end)

  defp strip_comment(line) do
    if String.starts_with?(line, ["#", ";"]), do: "", else: Regex.replace(~r/\s+[#;](?=(?:[^"]*"[^"]*")*[^"]*$).*$/, line, "")
  end

  defp unquote_value("\"" <> rest), do: rest |> String.trim_trailing("\"") |> String.replace("\\\"", "\"")
  defp unquote_value(v), do: v

  def global(home \\ nil) do
    home = home || System.get_env("HOME") || "/root"
    path = Path.join(home, ".gitconfig")

    case File.read(path) do
      {:ok, text} -> parse(text, home)
      _ -> %{}
    end
  end

  def load(repo) do
    local =
      case File.read(Path.join(repo.git_dir, "config")) do
        {:ok, text} -> parse(text, repo.git_dir)
        _ -> %{}
      end

    # (the session's ~/.gitconfig: Lepton's processes all have root's $HOME)
    deep_merge(global(repo.home), local)
  end

  def get(cfg, section, key), do: cfg |> Map.get(section, %{}) |> Map.get(String.downcase(key))
  def section(cfg, section), do: Map.get(cfg, section, %{}) |> Enum.sort()

  @doc "Set a key in the repository's .git/config."
  def set(repo, section, key, value) do
    path = Path.join(repo.git_dir, "config")
    cfg = case File.read(path) do
      {:ok, text} -> parse(text)
      _ -> %{}
    end

    cfg = Map.update(cfg, section, %{key => value}, &Map.put(&1, key, value))
    File.write!(path, encode(cfg))
  end

  def set_global(home, section, key, value) do
    path = Path.join(home, ".gitconfig")
    text = case File.read(path) do
      {:ok, t} -> t
      _ -> ""
    end

    # Append to preserve the user's file layout and comments.
    File.write!(path, text <> "\n[#{section}]\n\t#{key} = #{value}\n")
  end

  def encode(cfg) do
    Enum.map_join(cfg, fn {section, kvs} ->
      header =
        case String.split(section, " ", parts: 2) do
          [s, sub] -> "[#{s} #{sub}]"
          [s] -> "[#{s}]"
        end

      header <> "\n" <> Enum.map_join(kvs, fn {k, v} -> "\t#{k} = #{v}\n" end)
    end)
  end
end
