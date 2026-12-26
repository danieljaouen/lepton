defmodule Lepton.PublishTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  # Publishing's tools (host only, like the docs and the build).
  @moduletag :docs

  alias LeptonBuild.GitHub

  test "git gets the token for github.com from the environment, never on a command line" do
    env = Map.new(GitHub.git_env("ghp_example"))
    assert env["LEPTON_GITHUB_TOKEN"] == "ghp_example"
    assert env["GIT_CONFIG_COUNT"] == "1" and env["GIT_CONFIG_KEY_0"] == "credential.https://github.com.helper"
    refute env["GIT_CONFIG_VALUE_0"] =~ "ghp_example"

    # The helper answers git's question with it.
    {out, 0} = System.cmd("sh", ["-c", String.trim_leading(env["GIT_CONFIG_VALUE_0"], "!")], env: [{"LEPTON_GITHUB_TOKEN", "ghp_example"}])
    assert out == "username=x-access-token\npassword=ghp_example\n"

    # Without a token, git is left as it is.
    assert GitHub.git_env(nil) == []
  end

  # The site said Linux 6.18 and OTP 29.1.3 long after Lepton moved to 7.3 and 29.2.
  test "the site's page gets the ISO's checksum, size and versions in its marked elements" do
    html = ~S"""
    <div class="layer"><strong data-linux>Linux 6.18</strong><span>Alpine</span></div>
    <dd><span data-iso-size>1&nbsp;MB</span></dd>
    <dd data-iso-contents>Linux 6.18 &middot; Erlang/OTP 29.1.3 &middot; Elixir 1.20.4</dd>
    <code class="hash" data-iso-sha256>old</code>
    """

    out = Mix.Tasks.Lepton.Publish.site_html(html, "abc123", "184.7 MB", {"7.3.11", "29.2", "1.20.5"})
    assert out =~ ~s(<strong data-linux>Linux 7.3</strong><span>Alpine</span>)
    assert out =~ ~s(<dd data-iso-contents>Linux 7.3 &middot; Erlang/OTP 29.2 &middot; Elixir 1.20.5</dd>)
    assert out =~ ~s(<span data-iso-size>184.7&nbsp;MB</span>) and out =~ ~s(data-iso-sha256>abc123</code>)

    # (no kernel known: the versions are left alone, the checksum still updated)
    out = Mix.Tasks.Lepton.Publish.site_html(html, "abc123", "184.7 MB", {"?", "29.2", "1.20.5"})
    assert out =~ "Linux 6.18 &middot; Erlang/OTP 29.1.3" and out =~ "abc123"
  end

  test "the site submodule: only a checkout of its own counts, not a folder inside this repository" do
    root = tmp_dir("publish-root")
    {_, 0} = System.cmd("git", ["init", "-q", root])
    empty = Path.join(root, "site")
    File.mkdir_p!(empty)
    # (an empty folder: git there is the parent repository's)
    refute Mix.Tasks.Lepton.Publish.submodule_checkout?(empty)

    sub = Path.join(root, "other")
    {_, 0} = System.cmd("git", ["init", "-q", sub])
    assert Mix.Tasks.Lepton.Publish.submodule_checkout?(sub)
    refute Mix.Tasks.Lepton.Publish.submodule_checkout?(Path.join(root, "missing"))
  end
end
