defmodule Lepton.Timeout do
  @moduledoc """
  `timeout`: run a command with a time limit, as GNU coreutils' timeout.

  The command runs as a Lepton process of its own (a child of
  `timeout`'s). When the time is up it gets the signal (TERM unless
  `-s` names another) with everything it started, deepest first, as
  `Lepton.Proc.signal_tree/2` sends it; with `-k DURATION`, a KILL that
  long after, if it is still running. A native program under it is
  stopped with it (`Lepton.Sys.guard/3`).

  Exit status, as GNU's: 124 when the time ran out (the command's own
  status with `--preserve-status`), 137 when it took a KILL, 125 when
  `timeout` itself failed (a bad option or duration), 126 and 127 when the
  command couldn't run or wasn't found; else the command's status.
  """

  alias Lepton.{IO, Proc}

  @usage "timeout [-s SIGNAL] [-k DURATION] [-v] [--preserve-status] [--foreground] DURATION COMMAND [ARG...]"
  @signals %{"TERM" => :term, "15" => :term, "HUP" => :hup, "1" => :hup, "INT" => :int, "2" => :int, "KILL" => :kill, "9" => :kill}

  def usage, do: @usage

  def cli(args, ctx) do
    case parse(args, %{signal: :term, kill_after: nil, verbose: false, preserve: false}) do
      {:ok, opts, duration, [name | rest]} ->
        run(ctx, opts, duration, name, rest)

      {:ok, _opts, _duration, []} ->
        fail(ctx, "missing command\nusage: " <> @usage)

      {:error, msg} ->
        fail(ctx, msg)
    end
  end

  defp fail(ctx, msg) do
    IO.err(ctx, "timeout: " <> msg)
    125
  end

  # Options come before DURATION: what follows is the command's.
  defp parse([o, sig | rest], opts) when o in ["-s", "--signal"], do: with({:ok, s} <- signal(sig), do: parse(rest, %{opts | signal: s}))
  defp parse(["--signal=" <> sig | rest], opts), do: with({:ok, s} <- signal(sig), do: parse(rest, %{opts | signal: s}))
  defp parse(["-s" <> sig | rest], opts) when sig != "", do: with({:ok, s} <- signal(sig), do: parse(rest, %{opts | signal: s}))
  defp parse([o, d | rest], opts) when o in ["-k", "--kill-after"], do: with({:ok, ms} <- duration(d), do: parse(rest, %{opts | kill_after: ms}))
  defp parse(["--kill-after=" <> d | rest], opts), do: with({:ok, ms} <- duration(d), do: parse(rest, %{opts | kill_after: ms}))
  defp parse(["-k" <> d | rest], opts) when d != "", do: with({:ok, ms} <- duration(d), do: parse(rest, %{opts | kill_after: ms}))
  defp parse([o | rest], opts) when o in ["-v", "--verbose"], do: parse(rest, %{opts | verbose: true})
  defp parse(["--preserve-status" | rest], opts), do: parse(rest, %{opts | preserve: true})
  # (a command may always read the terminal here, and only it is timed: accepted)
  defp parse([o | rest], opts) when o in ["-f", "--foreground"], do: parse(rest, opts)
  defp parse(["--" | rest], opts), do: parse_duration(rest, opts)
  defp parse([o | _], _opts) when o in ["-s", "--signal", "-k", "--kill-after"], do: {:error, "option requires an argument -- '#{String.trim_leading(o, "-")}'"}
  defp parse(["-" <> o = arg | rest], opts) when o != "" do
    if Regex.match?(~r/^\d/, o), do: parse_duration([arg | rest], opts), else: {:error, "invalid option -- '#{o}'\nusage: " <> @usage}
  end

  defp parse(rest, opts), do: parse_duration(rest, opts)

  defp parse_duration([], _opts), do: {:error, "missing operand\nusage: " <> @usage}

  defp parse_duration([d | cmd], opts) do
    with {:ok, ms} <- duration(d), do: {:ok, opts, ms, cmd}
  end

  @doc "A GNU duration (`10`, `1.5`, `2m`, `1h`, `1d`; `0`: no limit) in milliseconds."
  def duration(text) do
    case Regex.run(~r/^(\d+(?:\.\d*)?|\.\d+)([smhd]?)$/, text) do
      [_, n, unit] ->
        {f, _} = Float.parse(if String.starts_with?(n, "."), do: "0" <> n, else: n)
        {:ok, round(f * %{"" => 1000, "s" => 1000, "m" => 60_000, "h" => 3_600_000, "d" => 86_400_000}[unit])}

      _ ->
        {:error, "invalid time interval '#{text}'"}
    end
  end

  defp signal(name) do
    key = name |> String.upcase() |> String.trim_leading("SIG")

    case @signals[key] do
      nil -> {:error, "#{name}: invalid signal (TERM, HUP, INT or KILL)"}
      s -> {:ok, s}
    end
  end

  defp signal_name(s), do: s |> to_string() |> String.upcase()

  defp run(ctx, opts, duration, name, rest) do
    me = self()

    {pid, beam, ref} =
      Proc.spawn(Enum.join([name | rest], " "), [tty: ctx.tty, ppid: ctx.pid, user: ctx.user, monitor: true], fn pid ->
        if is_pid(ctx.stdout), do: Process.group_leader(self(), ctx.stdout)
        status = Lepton.Shell.Exec.exec(name, rest, %Lepton.Shell{ctx: %{ctx | pid: pid}})
        exit({:lsh_status, status})
      end)

    # (timeout stopped, by C-c say: so is its command, with what it started)
    spawn(fn ->
      a = Process.monitor(me)
      b = Process.monitor(beam)

      receive do
        {:DOWN, ^a, _, _, _} -> Proc.signal_tree(pid, :kill)
        {:DOWN, ^b, _, _, _} -> :ok
      end
    end)

    timer = if duration > 0, do: Process.send_after(self(), :timeout_expired, duration)
    result = wait(ctx, opts, name, pid, ref, nil)
    if timer, do: Process.cancel_timer(timer)
    flush()

    case result do
      {:done, status, nil} -> status
      {:done, status, _} when opts.preserve -> status
      {:done, _, :kill} -> 137
      {:done, _, _} -> 124
    end
  end

  # `sent`: the last signal sent (nil: none, the command ended by itself).
  defp wait(ctx, opts, name, pid, ref, sent) do
    receive do
      {:DOWN, ^ref, :process, _, reason} ->
        {:done, Lepton.Shell.Exec.status_of(reason), sent}

      :timeout_expired ->
        send_signal(ctx, opts, name, pid, opts.signal)
        if opts.kill_after && opts.signal != :kill, do: Process.send_after(self(), :kill_after, opts.kill_after)
        wait(ctx, opts, name, pid, ref, opts.signal)

      :kill_after ->
        send_signal(ctx, opts, name, pid, :kill)
        wait(ctx, opts, name, pid, ref, :kill)
    end
  end

  defp send_signal(ctx, opts, name, pid, sig) do
    if opts.verbose, do: IO.err(ctx, "timeout: sending signal #{signal_name(sig)} to command '#{name}'")
    if sig == :int, do: interrupt_tree(pid), else: Proc.signal_tree(pid, sig)
  end

  # INT, as C-c ends a command: status 130.
  defp interrupt_tree(pid) do
    procs = Proc.list()
    tree = descendants([pid], procs, [pid])
    for p <- Enum.reverse(tree), %{beam: beam} <- [Proc.lookup(p)], do: Process.exit(beam, :interrupt)
  end

  defp descendants([], _procs, acc), do: acc

  defp descendants(parents, procs, acc) do
    kids = for p <- procs, p.ppid in parents, p.pid not in acc, do: p.pid
    descendants(kids, procs, acc ++ kids)
  end

  defp flush do
    receive do
      m when m in [:timeout_expired, :kill_after] -> flush()
    after
      0 -> :ok
    end
  end
end
