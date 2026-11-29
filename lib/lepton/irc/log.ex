defmodule Lepton.IRC.Log do
  @moduledoc """
  `irc`'s logs, as irssi's autolog keeps them: a file per channel and
  per conversation, `~/irclogs/NETWORK/NAME.log` (the settings' `logdir`
  elsewhere), each line with its date and time, plain text (no colours).
  A file starts with `--- Log opened ...` when `irc` first writes to it,
  gets `--- Day changed ...` lines, and `--- Log closed ...` when `irc`
  quits. Files and folders are yours, readable only by you.
  """

  alias Lepton.IRC.Message

  @doc "The log folder for `ctx` with settings `config`."
  def dir(ctx, config) do
    home = Lepton.Ctx.home(ctx)

    case config.logdir do
      nil -> Path.join(home, "irclogs")
      "~/" <> rest -> Path.join(home, rest)
      "~" -> home
      d -> Path.expand(d, home)
    end
  end

  @doc "The file for `net`'s window `name` under `dir`."
  def path(dir, net, name), do: Path.join([dir, clean(net), clean(name) <> ".log"])

  defp clean(name), do: name |> String.replace(~r{[/\\\x00-\x1f]}, "_") |> String.replace(~r/^\.+/, "_")

  @doc "A line of a window as it goes in a log: `2026-11-29 14:02 <nick> text`."
  def format(l, date) do
    text =
      case l.kind do
        :msg -> "<#{l.prefix}#{l.nick}> #{Message.strip(l.text)}"
        :action -> "* #{l.nick} #{Message.strip(l.text)}"
        :notice -> "-#{l.nick}- #{Message.strip(l.text)}"
        _ -> "-!- " <> Message.strip(l.text)
      end

    "#{date} #{l.time} #{text}"
  end

  @doc """
  Write `entries` (`{net, name, line}`), keeping `opened` (the files
  written to this time, each with the date last written: for `--- Day
  changed`). Returns the new `opened`.
  """
  def write(ctx, dir, entries, opened, now \\ NaiveDateTime.local_now()) do
    date = Calendar.strftime(now, "%Y-%m-%d")

    entries
    |> Enum.group_by(fn {net, name, _} -> path(dir, net, name) end, fn {_, _, l} -> l end)
    |> Enum.reduce(opened, fn {file, lines}, opened ->
      head =
        case Map.get(opened, file) do
          nil -> ["--- Log opened #{Calendar.strftime(now, "%a %b %d %H:%M:%S %Y")}"]
          ^date -> []
          _ -> ["--- Day changed #{Calendar.strftime(now, "%a %b %d %Y")}"]
        end

      text = Enum.map_join(head ++ Enum.map(lines, &format(&1, date)), "", &(&1 <> "\n"))
      append(ctx, file, text)
      Map.put(opened, file, date)
    end)
  end

  @doc "`--- Log closed` in each file written to."
  def close(ctx, opened, now \\ NaiveDateTime.local_now()) do
    for {file, _} <- opened, do: append(ctx, file, "--- Log closed #{Calendar.strftime(now, "%a %b %d %H:%M:%S %Y")}\n")
    :ok
  end

  defp append(ctx, file, text) do
    Lepton.Users.own_new(ctx, file, fn ->
      File.mkdir_p(Path.dirname(file))
      File.write(file, text, [:append])
    end)

    # (private: conversations are in there)
    File.chmod(file, 0o600)
    File.chmod(Path.dirname(file), 0o700)
    File.chmod(Path.dirname(Path.dirname(file)), 0o700)
  rescue
    _ -> :error
  end

  @doc "The last `n` lines of a log (not its `--- Log opened/closed` ones), oldest first."
  def tail(file, n \\ 100) do
    case File.open(file, [:read, :binary]) do
      {:ok, f} ->
        try do
          {:ok, size} = :file.position(f, :eof)
          from = max(size - 64 * 1024, 0)
          {:ok, data} = :file.pread(f, from, size - from)
          lines = String.split(data, "\n", trim: true)
          lines = if from > 0, do: tl(lines), else: lines

          lines
          |> Enum.reject(&String.match?(&1, ~r/^--- Log (opened|closed)/))
          |> Enum.take(-n)
        after
          File.close(f)
        end

      _ ->
        []
    end
  rescue
    _ -> []
  end

  @doc "Every log line under `dir`, as `NETWORK/NAME  line` (for /log search), newest file last."
  def all_lines(dir, limit \\ 200_000) do
    Path.wildcard(Path.join(dir, "*/*.log"))
    |> Enum.flat_map(fn file ->
      where = Path.relative_to(file, dir) |> String.replace_suffix(".log", "")

      case File.read(file) do
        {:ok, text} -> for l <- String.split(text, "\n", trim: true), not String.starts_with?(l, "--- Log"), do: where <> "  " <> l
        _ -> []
      end
    end)
    |> Enum.take(-limit)
  end
end
