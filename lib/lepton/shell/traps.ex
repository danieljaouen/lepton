defmodule Lepton.Shell.Traps do
  @moduledoc """
  `trap`: commands the shell runs when something happens.

    * `EXIT` (or `0`): when the shell ends: the end of a script or of
      `lsh -c`, `exit`, `set -e` stopping it, a subshell ending, the
      prompt's `exit` or C-d.
    * `ERR`: after a command fails, where `set -e` would stop (not in a
      condition, before `&&`/`||`, or after `!`).
    * `INT` (`2`, C-c): when a command the shell waits for is
      interrupted; `trap '' INT` ignores C-c, and the command carries on.
    * `TERM` (`15`) and `HUP` (`1`): `kill`, or the terminal closing: with
      a trap, the shell isn't ended; the trap runs after the command
      running then.
    * `QUIT` (`3`).

  `trap - SIGNAL...` puts one back as it was, `trap` or `trap -p` shows
  the traps (as the commands that set them), `trap -l` the signals.
  Subshells start without their parent's traps (ignored signals stay
  ignored). The shell keeps them in its `traps` map, by name.
  """

  @signals [{"EXIT", 0}, {"HUP", 1}, {"INT", 2}, {"QUIT", 3}, {"TERM", 15}, {"ERR", nil}]

  @doc "A signal's name as the shell keeps it (`EXIT`, `INT`, ...), from `SIGINT`, `int`, `2`; or nil."
  def name(spec) do
    up = spec |> String.upcase() |> String.replace_prefix("SIG", "")

    Enum.find_value(@signals, fn {name, n} ->
      if up == name or (n != nil and up == Integer.to_string(n)), do: name
    end)
  end

  @doc "The builtin: `{status, shell}`."
  def trap(args, shell) do
    case args do
      a when a in [[], ["-p"]] ->
        print(shell, Map.keys(shell.traps))

      ["-p" | sigs] ->
        print(shell, Enum.map(sigs, &(name(&1) || &1)))

      ["-l"] ->
        text = Enum.map_join(@signals, "\n", fn {name, n} -> if n, do: "#{String.pad_leading(Integer.to_string(n), 2)}) #{name}", else: "    #{name}" end)
        Lepton.IO.write(shell.ctx.stdout, text <> "\n")
        {0, shell}

      ["--" | rest] ->
        trap(rest, shell)

      [_cmd] ->
        Lepton.IO.write(shell.ctx.stderr, "lsh: trap: usage: trap [COMMANDS | - | ''] SIGNAL...\n")
        {2, shell}

      [cmd | sigs] ->
        set(shell, cmd, sigs)
    end
  end

  defp set(shell, cmd, sigs) do
    {good, bad} = Enum.split_with(sigs, &name/1)
    for b <- bad, do: Lepton.IO.write(shell.ctx.stderr, "lsh: trap: #{b}: invalid signal specification\n")

    traps =
      Enum.reduce(good, shell.traps, fn sig, traps ->
        if cmd == "-", do: Map.delete(traps, name(sig)), else: Map.put(traps, name(sig), cmd)
      end)

    shell = %{shell | traps: traps}
    catch_signals(shell)
    {if(bad == [], do: 0, else: 1), shell}
  end

  # TERM and HUP with a trap: Lepton.Proc sends them rather than ending the shell.
  defp catch_signals(shell) do
    if pid = shell.ctx.pid do
      sigs = for {name, sig} <- [{"TERM", :term}, {"HUP", :hup}], Map.has_key?(shell.traps, name), do: sig
      if is_integer(pid), do: Lepton.Proc.handle_signals(pid, sigs)
    end
  end

  defp print(shell, names) do
    order = Enum.map(@signals, &elem(&1, 0))

    text =
      names
      |> Enum.filter(&Map.has_key?(shell.traps, &1))
      |> Enum.sort_by(&Enum.find_index(order, fn n -> n == &1 end))
      |> Enum.map_join("", &"trap -- #{Lepton.Shell.Options.quote_value(shell.traps[&1])} #{&1}\n")

    Lepton.IO.write(shell.ctx.stdout, text)
    {0, shell}
  end
end
