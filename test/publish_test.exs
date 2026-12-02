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
