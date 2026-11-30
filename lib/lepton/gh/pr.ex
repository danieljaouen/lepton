defmodule Lepton.GH.PR do
  @moduledoc """
  `gh pr create`, `gh pr merge` and `gh pr checkout`: the pull request
  round trip from the terminal. Create pushes the branch first if
  GitHub doesn't have it yet; merge with `-d` also deletes the branch
  (on GitHub and here) and brings the base branch up to date, as
  GitHub's own `gh` does.
  """

  alias Lepton.{Ctx, Git, IO}
  alias Lepton.Git.{Config, Remote, Repo}
  alias Lepton.GH

  def create(args, ctx) do
    {opts, _} = Lepton.Args.getopt(args, "t:b:B:H:d")

    with {:ok, repo} <- repo(ctx),
         nwo when nwo != nil <- GH.nwo(ctx),
         branch when branch != nil <- opts["H"] || opts["head"] || Git.current_branch(repo),
         {:ok, base} <- base_branch(ctx, nwo, opts["B"] || opts["base"]),
         :ok <- if(branch == base, do: {:error, "you're on #{base}, the base branch: make a branch for the change first (git checkout -b NAME)"}, else: :ok),
         :ok <- ensure_pushed(repo, branch, ctx) do
      {title, body} = describe(repo, branch, base, opts)

      case GH.request(ctx, :post, "/repos/#{nwo}/pulls", %{title: title, body: body, head: branch, base: base, draft: (opts["d"] || opts["draft"]) == true}) do
        {:ok, pr} ->
          IO.puts(ctx, "Created pull request ##{pr["number"]}: #{pr["title"]} (#{branch} into #{base})")
          IO.puts(ctx, pr["html_url"])
          0

        {:error, e} ->
          IO.err(ctx, "gh: #{e}")
          1
      end
    else
      nil -> IO.err(ctx, "gh: not inside a GitHub repository (on a branch)"); 1
      {:error, e} -> IO.err(ctx, "gh: #{e}"); 1
    end
  end

  def merge(args, ctx) do
    {opts, rest} = Lepton.Args.getopt(args, "msrd")

    method =
      cond do
        opts["s"] || opts["squash"] -> "squash"
        opts["r"] || opts["rebase"] -> "rebase"
        true -> "merge"
      end

    delete? = (opts["d"] || opts["delete-branch"]) == true

    GH.with_pr(ctx, List.first(rest), fn nwo, pr ->
      n = pr["number"]

      cond do
        pr["merged"] == true or pr["merged_at"] != nil ->
          IO.err(ctx, "gh: pull request ##{n} is already merged")
          1

        pr["state"] != "open" ->
          IO.err(ctx, "gh: pull request ##{n} is closed")
          1

        true ->
          case GH.request(ctx, :put, "/repos/#{nwo}/pulls/#{n}/merge", %{merge_method: method}) do
            {:ok, _} ->
              verb = %{"merge" => "Merged", "squash" => "Squashed and merged", "rebase" => "Rebased and merged"}[method]
              IO.puts(ctx, "#{verb} pull request ##{n} (#{pr["title"]})")
              if delete?, do: delete_branch(nwo, pr, ctx)
              0

            {:error, e} ->
              IO.err(ctx, "gh: #{e}")
              1
          end
      end
    end)
  end

  # After a merge: the branch gone from GitHub and from here, and the
  # base branch checked out and pulled (fast-forward: it has the merge).
  defp delete_branch(nwo, pr, ctx) do
    head = pr["head"]["ref"]
    base = pr["base"]["ref"]

    if pr["head"]["repo"] && pr["head"]["repo"]["full_name"] == nwo do
      case GH.request(ctx, :delete, "/repos/#{nwo}/git/refs/heads/#{head}") do
        {:ok, _} -> IO.puts(ctx, "Deleted branch #{head} on GitHub")
        {:error, e} -> IO.err(ctx, "gh: couldn't delete #{head} on GitHub: #{e}")
      end
    end

    with {:ok, repo} <- repo(ctx) do
      File.rm(Path.join(repo.git_dir, "refs/remotes/origin/" <> head))

      if Git.current_branch(repo) == head do
        if Git.clean?(repo) do
          :ok = Git.checkout(repo, base)
          IO.puts(ctx, "Switched to branch '#{base}'")
        else
          IO.err(ctx, "gh: local changes: staying on #{head} (git stash, then git checkout #{base} && git pull)")
        end
      end

      if Git.current_branch(repo) == base do
        case Remote.pull(repo, "origin", base, home: Ctx.home(ctx), env: ctx.env) do
          {:ok, msg} -> IO.puts(ctx, msg)
          {:error, e} -> IO.err(ctx, "gh: git pull: #{e}")
        end
      end

      if Git.current_branch(repo) != head and Git.resolve_ref(repo, "refs/heads/" <> head) do
        Git.delete_branch(repo, head)
        IO.puts(ctx, "Deleted branch #{head}")
      end
    end
  end

  def checkout(n, ctx) do
    GH.with_pr(ctx, n, fn nwo, pr ->
      head = pr["head"]["ref"]
      sha = pr["head"]["sha"]
      from = pr["head"]["repo"] && pr["head"]["repo"]["full_name"]

      with {:ok, repo} <- repo(ctx),
           :ok <- if(from == nwo, do: :ok, else: {:error, "pull request ##{pr["number"]} is from a fork (#{from || "deleted"}): not supported"}),
           :ok <- fetch_if_needed(repo, sha, ctx) do
        local = Git.resolve_ref(repo, "refs/heads/" <> head)

        result =
          cond do
            Git.current_branch(repo) == head -> :ok
            local -> Git.checkout(repo, head)
            true -> with(:ok <- Git.create_branch(repo, head, sha), do: Git.checkout(repo, head))
          end

        with :ok <- result,
             {:ok, _} <- (if Git.head_sha(repo) == sha, do: {:ok, nil}, else: Git.fast_forward(repo, sha)) do
          Config.set(repo, "branch \"#{head}\"", "remote", "origin")
          Config.set(repo, "branch \"#{head}\"", "merge", "refs/heads/" <> head)
          IO.puts(ctx, "Switched to branch '#{head}' (pull request ##{pr["number"]})")
          0
        else
          {:error, e} -> IO.err(ctx, "gh: #{e}"); 1
        end
      else
        {:error, e} -> IO.err(ctx, "gh: #{e}"); 1
      end
    end)
  end

  defp repo(ctx) do
    case Git.root(ctx.cwd) do
      nil -> {:error, "not a git repository"}
      root -> {:ok, Repo.open(root)}
    end
  end

  defp base_branch(_ctx, _nwo, base) when is_binary(base), do: {:ok, base}

  defp base_branch(ctx, nwo, nil) do
    with {:ok, r} <- GH.request(ctx, :get, "/repos/#{nwo}"), do: {:ok, r["default_branch"] || "main"}
  end

  # The branch on GitHub as it is here; pushed if not.
  defp ensure_pushed(repo, branch, ctx) do
    local = Git.resolve_ref(repo, "refs/heads/" <> branch)

    cond do
      local == nil ->
        {:error, "no branch #{branch}"}

      Git.resolve_ref(repo, "refs/remotes/origin/" <> branch) == local ->
        :ok

      true ->
        IO.puts(ctx, "Pushing #{branch} to origin...")

        case Remote.push(repo, "origin", branch, home: Ctx.home(ctx), env: ctx.env) do
          {:ok, _} ->
            Config.set(repo, "branch \"#{branch}\"", "remote", "origin")
            Config.set(repo, "branch \"#{branch}\"", "merge", "refs/heads/" <> branch)
            :ok

          {:error, e} ->
            {:error, "git push: #{e}"}
        end
    end
  end

  defp fetch_if_needed(repo, sha, ctx) do
    if Lepton.Git.Object.exists?(repo, sha) do
      :ok
    else
      case Remote.fetch(repo, "origin", home: Ctx.home(ctx), env: ctx.env) do
        {:ok, _} -> :ok
        {:error, e} -> {:error, "git fetch: #{e}"}
      end
    end
  end

  # Title and body: as given, else (as gh --fill) from the branch's one
  # commit, or its name when it has several.
  defp describe(repo, branch, base, opts) do
    commits = branch_commits(repo, branch, base)

    {title, body} =
      case commits do
        [c] -> {c.subject, c.message |> String.split("\n", parts: 2) |> Enum.at(1, "") |> String.trim()}
        _ -> {branch |> String.replace(~r/[-_]+/, " ") |> String.capitalize(), Enum.map_join(Enum.reverse(commits), "\n", &("- " <> &1.subject))}
      end

    {opts["t"] || opts["title"] || title, opts["b"] || opts["body"] || body}
  end

  # The branch's commits not on the base (as far as this clone knows it).
  defp branch_commits(repo, branch, base) do
    base_sha = Git.resolve_ref(repo, "refs/remotes/origin/" <> base) || Git.resolve_ref(repo, "refs/heads/" <> base)
    on_base = if base_sha, do: Git.log(repo, 1000, base_sha) |> MapSet.new(& &1.sha), else: MapSet.new()
    Git.log(repo, 100, Git.resolve_ref(repo, "refs/heads/" <> branch)) |> Enum.take_while(&(not MapSet.member?(on_base, &1.sha)))
  end
end
