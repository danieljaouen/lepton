defmodule Lepton.Shell.Options do
  @moduledoc """
  `set` and its options, as in sh and bash: `set -e`, `set +x`,
  `set -o pipefail`, `set -euo pipefail`, also as `lsh`'s own options
  (`lsh -ex script.sh`).

    * `-e` (`errexit`): a command that fails ends the shell (or script),
      except a condition (`if`, `while`, `until`), a command before the
      last of a `&&` / `||` list, and one negated with `!`.
    * `-x` (`xtrace`): each command is printed before it runs, expanded,
      after `$PS4` (`+ `), on standard error.
    * `-u` (`nounset`): using a variable that isn't set is an error
      (`${X:-default}`, `$@` and `$*` are still fine).
    * `-o pipefail`: a pipeline's status is that of its last command to
      fail (0 when all succeed), not just of its last command.
    * `-f` (`noglob`): `*`, `?` and `[...]` aren't patterns.
    * `-C` (`noclobber`): `>` won't overwrite a file that's there (`>|`
      will).
    * `-v` (`verbose`): commands are printed as they're read.
    * `-n` (`noexec`): commands are read, not run (a script's syntax
      checked; ignored at a prompt).

  `set -o` lists them, `set +o` as the commands that set them again;
  `$-` holds the letters of those that are on. The shell keeps them in
  its `options` map, by name.
  """

  @letters %{"e" => "errexit", "x" => "xtrace", "u" => "nounset", "f" => "noglob", "C" => "noclobber", "v" => "verbose", "n" => "noexec"}
  @names ~w(errexit noclobber noexec noglob nounset pipefail verbose xtrace)

  def names, do: @names

  @doc "Whether option `name` is on in `shell`."
  def on?(shell, name), do: Map.get(shell.options, name) == true

  @doc "`$-`: the letters of the options that are on (and `i` in an interactive shell)."
  def flags(shell) do
    letters = for {l, name} <- Enum.sort(@letters), on?(shell, name), do: l
    Enum.join(letters) <> if(shell.interactive, do: "i", else: "")
  end

  @doc """
  `set ARGS`: `{:ok, shell}`, `{:print, text, shell}` (`set`, `set -o`,
  `set +o`) or `{:error, message}`.
  """
  def set([], shell), do: {:print, variables(shell), shell}
  def set(args, shell), do: set(args, shell, false)

  defp set([], shell, _seen), do: {:ok, shell}
  defp set(["--" | rest], shell, _seen), do: {:ok, %{shell | positional: rest}}
  # (`-` alone: the end of the options, and -x and -v off, as in sh)
  defp set(["-" | rest], shell, _seen), do: shell |> put("xtrace", false) |> put("verbose", false) |> then(&positional(rest, &1))

  defp set(["-o"], shell, _seen), do: {:print, listing(shell), shell}
  defp set(["+o"], shell, _seen), do: {:print, commands(shell), shell}

  defp set([sign, name | rest], shell, seen) when sign in ["-o", "+o"] do
    if name in @names, do: set(rest, put(shell, name, sign == "-o"), seen), else: {:error, "set: #{name}: invalid option name"}
  end

  defp set([<<sign, letters::binary>> | rest], shell, seen) when sign in [?-, ?+] and letters != "" do
    letters
    |> String.graphemes()
    |> Enum.reduce_while({:ok, shell, rest}, fn
      # (`-o NAME` inside a group: -euo pipefail)
      "o", {:ok, shell, [name | more]} when name in @names -> {:cont, {:ok, put(shell, name, sign == ?-), more}}
      "o", _ -> {:halt, {:error, "set: -o: an option name is needed (set -o lists them)"}}
      l, {:ok, shell, rest} ->
        case @letters[l] do
          nil -> {:halt, {:error, "set: #{<<sign>>}#{l}: invalid option"}}
          name -> {:cont, {:ok, put(shell, name, sign == ?-), rest}}
        end
    end)
    |> case do
      {:ok, shell, rest} -> set(rest, shell, seen)
      error -> error
    end
  end

  # the rest: the positional parameters
  defp set(rest, shell, _seen), do: positional(rest, shell)

  defp positional(rest, shell), do: {:ok, %{shell | positional: rest}}

  defp put(shell, name, value), do: %{shell | options: Map.put(shell.options, name, value)}

  defp listing(shell), do: Enum.map_join(@names, "", &"#{String.pad_trailing(&1, 16)}#{if on?(shell, &1), do: "on", else: "off"}\n")
  defp commands(shell), do: Enum.map_join(@names, "", &"set #{if on?(shell, &1), do: "-o", else: "+o"} #{&1}\n")

  defp variables(shell) do
    shell.ctx.env
    |> Enum.sort()
    |> Enum.map_join("", fn {k, v} -> "#{k}=#{quote_value(v)}\n" end)
  end

  @doc "A word as the shell would read it back (single quotes when it needs them)."
  def quote_value(v) do
    if v != "" and Regex.match?(~r/^[A-Za-z0-9_@%+=:,.\/-]+$/, v), do: v, else: "'" <> String.replace(v, "'", "'\\''") <> "'"
  end

  @doc """
  `lsh`'s own options before its script or `-c`: `{options, rest}`
  (`-e`, `-x`, `-euo pipefail`, `+x`, ...), or `{:error, message}`.
  """
  def invocation(args) do
    take(args, %{})
  end

  defp take([<<sign, letters::binary>> | rest] = args, acc) when sign in [?-, ?+] and letters != "" and letters != "c" and letters != "-" do
    shell = %{options: acc, positional: [], ctx: %{env: %{}}, interactive: false}

    case set([hd(args)] ++ option_args(letters, rest), shell, false) do
      {:ok, %{options: opts}} -> take(Enum.drop(rest, if(String.contains?(letters, "o"), do: 1, else: 0)), opts)
      {:error, msg} -> {:error, msg}
      _ -> {acc, args}
    end
  end

  defp take(["--" | rest], acc), do: {acc, rest}
  defp take(rest, acc), do: {acc, rest}

  defp option_args(letters, rest), do: if(String.contains?(letters, "o"), do: Enum.take(rest, 1), else: [])
end
