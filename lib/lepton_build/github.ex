defmodule LeptonBuild.GitHub do
  @moduledoc """
  The GitHub token publishing uses, and git with it.

  The token comes from `GH_TOKEN` or `GITHUB_TOKEN`, else from the GitHub
  CLI that's logged in: `gh auth token` on the Mac, and inside Lepton,
  where `gh` is one of Lepton's commands rather than a program,
  `lepton gh auth token`.

  `git/2` runs git with that token for github.com over HTTPS, through a
  credential helper that reads it from the environment (it's never
  written to disk or put on a command line), so pushing works where git
  has no credentials of its own (inside Lepton, the git of Claude Code's
  app). Without a token, git runs as it is, with whatever credentials it
  has (SSH keys, a keychain).
  """

  @doc "The token, or nil."
  def token do
    case :persistent_term.get({__MODULE__, :token}, :unknown) do
      :unknown ->
        t = find_token()
        :persistent_term.put({__MODULE__, :token}, t)
        t

      t ->
        t
    end
  end

  defp find_token do
    present(System.get_env("GH_TOKEN")) || present(System.get_env("GITHUB_TOKEN")) ||
      cli_token("gh", ["auth", "token"]) || cli_token("lepton", ["gh", "auth", "token"])
  end

  defp cli_token(program, args) do
    if exe = System.find_executable(program) do
      case System.cmd(exe, args, stderr_to_stdout: false) do
        {t, 0} -> present(String.trim(t))
        _ -> nil
      end
    end
  rescue
    _ -> nil
  end

  defp present(t) when is_binary(t) and t != "", do: if(t =~ ~r/\s/, do: nil, else: t)
  defp present(_), do: nil

  @doc """
  The environment git gets the token from (empty without one): a
  credential helper for https://github.com that answers with it.
  """
  def git_env(token \\ token()) do
    if token do
      [
        {"LEPTON_GITHUB_TOKEN", token},
        {"GIT_CONFIG_COUNT", "1"},
        {"GIT_CONFIG_KEY_0", "credential.https://github.com.helper"},
        {"GIT_CONFIG_VALUE_0", ~S|!f() { echo username=x-access-token; echo "password=$LEPTON_GITHUB_TOKEN"; }; f|}
      ]
    else
      []
    end
  end

  @doc "`git -C dir args...`, with the token for github.com: `{output, status}`."
  def git(dir, args), do: System.cmd("git", ["-C", dir | args], stderr_to_stdout: true, env: git_env())
end
