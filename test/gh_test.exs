defmodule Lepton.GHTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  # A stand-in for api.github.com: answers the pull request calls, and
  # tells the test what it was asked.
  defp fake_github(test, pr) do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, packet: :raw, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listen)
    spawn_link(fn -> serve(listen, test, pr) end)
    "http://127.0.0.1:#{port}"
  end

  defp serve(listen, test, pr) do
    {:ok, s} = :gen_tcp.accept(listen)
    {method, path, body} = read_request(s, "")
    send(test, {:api, method, path, body})

    {status, reply} =
      case {method, path} do
        {"GET", "/repos/o/r"} -> {200, %{default_branch: "main"}}
        {"POST", "/repos/o/r/pulls"} -> {201, Map.merge(pr, JSON.decode!(body))}
        {"GET", "/repos/o/r/pulls?state=open&head=o:feature"} -> {200, [pr]}
        {"GET", "/repos/o/r/pulls/7"} -> {200, pr}
        {"PUT", "/repos/o/r/pulls/7/merge"} -> {200, %{merged: true, sha: "abc", message: "Pull Request successfully merged"}}
        {"DELETE", "/repos/o/r/git/refs/heads/feature"} -> {204, nil}
        _ -> {404, %{message: "Not Found"}}
      end

    data = if reply == nil, do: "", else: JSON.encode!(reply)
    :gen_tcp.send(s, "HTTP/1.1 #{status} X\r\ncontent-type: application/json\r\ncontent-length: #{byte_size(data)}\r\nconnection: close\r\n\r\n" <> data)
    :gen_tcp.close(s)
    serve(listen, test, pr)
  end

  defp read_request(s, buf) do
    case :binary.split(buf, "\r\n\r\n") do
      [head, rest] ->
        [line | headers] = String.split(head, "\r\n")
        [method, path | _] = String.split(line, " ")
        len = Enum.find_value(headers, 0, fn h -> case String.split(String.downcase(h), ": ") do ["content-length", n] -> String.to_integer(n); _ -> nil end end)
        {method, path, read_body(s, rest, len)}

      [_] ->
        {:ok, more} = :gen_tcp.recv(s, 0, 5000)
        read_request(s, buf <> more)
    end
  end

  defp read_body(_s, buf, len) when byte_size(buf) >= len, do: buf

  defp read_body(s, buf, len) do
    {:ok, more} = :gen_tcp.recv(s, 0, 5000)
    read_body(s, buf <> more, len)
  end

  test "gh pr create, view, merge and checkout" do
    dir = tmp_dir("ghpr")
    run = fn cmd, api -> sh(cmd <> " 2>&1", cwd: dir, env: %{"GH_API_URL" => api, "GH_TOKEN" => ""}) end
    run.("git init && echo a > a && git add a && git commit -m one && git remote add origin https://github.com/o/r.git", "")
    {main, 0} = run.("git rev-parse HEAD", "")
    File.mkdir_p!(Path.join(dir, ".git/refs/remotes/origin"))
    File.write!(Path.join(dir, ".git/refs/remotes/origin/main"), main)

    # (a branch GitHub already has: nothing to push)
    run.("git checkout -b feature && echo b > b && git add b && git commit -m 'Add b' -m 'Because b.'", "")
    {sha, 0} = run.("git rev-parse HEAD", "")
    sha = String.trim(sha)
    File.write!(Path.join(dir, ".git/refs/remotes/origin/feature"), sha)

    pr = %{number: 7, title: "Add b", state: "open", body: "Because b.", comments: 0, user: %{login: "o"}, html_url: "https://github.com/o/r/pull/7",
           head: %{ref: "feature", sha: sha, repo: %{full_name: "o/r"}}, base: %{ref: "main"}}
    api = fake_github(self(), pr)

    # create: title and body from the branch's one commit, base the default branch
    assert {out, 0} = run.("gh pr create", api)
    assert out =~ "Created pull request #7: Add b (feature into main)"
    assert_received {:api, "POST", "/repos/o/r/pulls", body}
    assert %{"title" => "Add b", "body" => "Because b.", "head" => "feature", "base" => "main", "draft" => false} = JSON.decode!(body)
    assert {_, 1} = run.("git checkout main && gh pr create", api)
    run.("git checkout feature", "")

    # view: the current branch's pull request
    assert {out, 0} = run.("gh pr view", api)
    assert out =~ "Add b"
    assert out =~ "https://github.com/o/r/pull/7"

    # merge, squashed
    assert {out, 0} = run.("gh pr merge --squash", api)
    assert out =~ "Squashed and merged pull request #7 (Add b)"
    assert_received {:api, "PUT", "/repos/o/r/pulls/7/merge", body}
    assert JSON.decode!(body) == %{"merge_method" => "squash"}

    # checkout: the pull request's branch, made from its commit
    run.("git checkout main && git branch -d feature", "")
    assert {out, 0} = run.("gh pr checkout 7", api)
    assert out =~ "Switched to branch 'feature' (pull request #7)"
    assert {"feature\n", 0} = run.("git rev-parse --abbrev-ref HEAD", "")
    assert File.read!(Path.join(dir, "b")) == "b\n"
    assert {_, 1} = run.("gh pr checkout 8", api)
  end
end
