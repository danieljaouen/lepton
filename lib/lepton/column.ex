defmodule Lepton.Column do
  @moduledoc """
  `column`: lay text out in columns, as util-linux's column.

  Without `-t` it fills columns with the input's entries (one a line,
  empty lines skipped), down each column first (`-x`: across each row
  first), as many columns as fit in the width (`-c WIDTH`, else
  `$COLUMNS`, the terminal's, or 80), aligned to tab stops.

  `-t` makes a table: each line split into cells at whitespace (runs of
  it count as one), or at any of the characters of `-s SEP` (each one a
  cell boundary: `a,,b` is three cells), its columns as wide as their
  widest cell, joined with `-o STR` (two spaces). `-N` names the
  columns, which gives a header line (`-d` leaves it out) and lets `-R`
  (right-align), `-H` (hide) and `-O` (order) name columns as well as
  number them; `-J` writes the table as JSON (libsmartcols' form, `-n`
  its name); `-l N` stops splitting at N columns, the last taking the
  rest of the line; `-L` keeps empty lines.
  """

  alias Lepton.{IO, Width}

  @usage "column [-t [-s SEP] [-o STR] [-N NAMES] [-R COLS] [-H COLS] [-O COLS] [-J [-n NAME]] [-d] [-l N] [-L]] [-x] [-c WIDTH] [FILE...]"

  def usage, do: @usage

  def cli(args, ctx) do
    o0 = %{table: false, sep: nil, out: "  ", width: nil, fill_rows: false, keep_empty: false, names: nil, right: [], hide: [], order: nil, json: false, name: "table", no_header: false, limit: nil, files: []}

    with {:ok, o} <- parse(args, o0),
         {:ok, o} <- check(o),
         {:ok, lines, status} <- read(ctx, o.files) do
      cond do
        o.table or o.json -> table(ctx, lines, o)
        true -> fill(ctx, lines, o)
      end

      status
    else
      {:error, msg} ->
        IO.err(ctx, "column: " <> msg)
        1
    end
  end

  @takes %{"-s" => :sep, "--separator" => :sep, "-o" => :out, "--output-separator" => :out, "-c" => :width, "--output-width" => :width,
           "-N" => :names, "--table-columns" => :names, "-R" => :right, "--table-right" => :right, "-H" => :hide, "--table-hide" => :hide,
           "-O" => :order, "--table-order" => :order, "-n" => :name, "--table-name" => :name, "-l" => :limit, "--table-columns-limit" => :limit}
  @flags %{"t" => :table, "x" => :fill_rows, "L" => :keep_empty, "J" => :json, "d" => :no_header,
           "table" => :table, "fillrows" => :fill_rows, "keep-empty-lines" => :keep_empty, "json" => :json, "table-noheadings" => :no_header}

  defp parse([], o), do: {:ok, %{o | files: Enum.reverse(o.files)}}
  defp parse(["--" | rest], o), do: {:ok, %{o | files: Enum.reverse(o.files) ++ rest}}
  defp parse([opt, v | rest], o) when is_map_key(@takes, opt), do: with({:ok, o} <- put(o, @takes[opt], v), do: parse(rest, o))
  defp parse([opt], _o) when is_map_key(@takes, opt), do: {:error, "option requires an argument -- '#{String.trim_leading(opt, "-")}'"}

  defp parse(["--" <> long | rest], o) do
    case String.split(long, "=", parts: 2) do
      [k, v] when is_map_key(@takes, "--" <> k) -> with({:ok, o} <- put(o, @takes["--" <> k], v), do: parse(rest, o))
      [k] when is_map_key(@flags, k) -> parse(rest, Map.put(o, @flags[k], true))
      _ -> {:error, "unrecognized option '--#{long}'\nusage: " <> @usage}
    end
  end

  defp parse(["-" <> flags = arg | rest], o) when flags != "" do
    [c | more] = String.graphemes(flags)

    cond do
      is_map_key(@flags, c) and more == [] -> parse(rest, Map.put(o, @flags[c], true))
      is_map_key(@flags, c) -> parse(["-" <> c, "-" <> Enum.join(more) | rest], o)
      is_map_key(@takes, "-" <> c) -> with({:ok, o} <- put(o, @takes["-" <> c], Enum.join(more)), do: parse(rest, o))
      true -> {:error, "invalid option -- '#{arg}'\nusage: " <> @usage}
    end
  end

  defp parse([f | rest], o), do: parse(rest, %{o | files: [f | o.files]})

  defp put(o, :width, v) do
    case Integer.parse(v) do
      {n, ""} when n > 0 -> {:ok, %{o | width: n}}
      _ -> {:error, "invalid columns argument: '#{v}'"}
    end
  end

  defp put(o, :limit, v) do
    case Integer.parse(v) do
      {n, ""} when n > 0 -> {:ok, %{o | limit: n}}
      _ -> {:error, "invalid columns limit argument: '#{v}'"}
    end
  end

  defp put(o, :names, v), do: {:ok, %{o | names: String.split(v, ",")}}
  defp put(o, key, v) when key in [:right, :hide, :order], do: {:ok, Map.put(o, key, String.split(v, ",", trim: true))}
  defp put(_o, :sep, ""), do: {:error, "the separator can't be empty"}
  defp put(o, key, v), do: {:ok, Map.put(o, key, unescape(v))}

  # (-s '\t', as column takes it)
  defp unescape(v), do: v |> String.replace("\\t", "\t") |> String.replace("\\n", "\n")

  defp check(%{json: true, names: nil}), do: {:error, "option --table-columns (-N) is required for --json"}
  defp check(o), do: {:ok, o}

  defp read(ctx, files) do
    files = if files == [], do: ["-"], else: files

    Enum.reduce_while(files, {:ok, [], 0}, fn f, {:ok, acc, status} ->
      case Lepton.Commands.Core.open_input(ctx, f) do
        {:ok, dev, close} ->
          lines = if dev, do: dev |> IO.lines() |> Enum.map(&String.trim_trailing(&1, "\n")) |> Enum.map(&String.trim_trailing(&1, "\r")), else: []
          close.()
          {:cont, {:ok, acc ++ lines, status}}

        {:error, msg} ->
          IO.err(ctx, "column: " <> msg)
          {:cont, {:ok, acc, 1}}
      end
    end)
  end

  defp width(ctx, o) do
    cond do
      o.width -> o.width
      match?({n, ""} when n > 0, Integer.parse(ctx.env["COLUMNS"] || "")) -> String.to_integer(ctx.env["COLUMNS"])
      ctx.tty != nil and ctx.stdout == ctx.tty -> elem(Lepton.TTY.size(ctx.tty), 1)
      true -> 80
    end
  end

  # -- filling columns (no -t) ------------------------------------------------------------

  defp fill(ctx, lines, o) do
    entries = Enum.reject(lines, &(&1 == ""))

    if entries != [] do
      widths = Enum.map(entries, &Width.string/1)
      # (the widest, to the next tab stop: as column(1) does)
      col = Bitwise.band(Enum.max(widths) + 8, Bitwise.bnot(7))
      ncols = max(div(width(ctx, o), col), 1)
      n = length(entries)
      items = Enum.zip(entries, widths)

      rows =
        if o.fill_rows do
          Enum.chunk_every(items, ncols)
        else
          nrows = div(n + ncols - 1, ncols)
          cols = Enum.chunk_every(items, nrows)
          for r <- 0..(nrows - 1), do: for(c <- cols, r < length(c), do: Enum.at(c, r))
        end

      for row <- rows, do: IO.puts(ctx, tabbed(row, col))
    end
  end

  defp tabbed(row, col) do
    {out, _} =
      row
      |> Enum.with_index()
      |> Enum.reduce({[], 0}, fn {{text, w}, i}, {acc, _} ->
        if i == length(row) - 1 do
          {[acc, text], 0}
        else
          # tabs up to the next column's start
          stop = (i + 1) * col
          pos = i * col + w
          tabs = div(stop - Bitwise.band(pos, Bitwise.bnot(7)) + 7, 8)
          {[acc, text, String.duplicate("\t", tabs)], 0}
        end
      end)

    :erlang.iolist_to_binary(out)
  end

  # -- tables (-t) ------------------------------------------------------------------------

  defp table(ctx, lines, o) do
    lines = if o.keep_empty, do: lines, else: Enum.reject(lines, &(String.trim(&1) == ""))
    rows = Enum.map(lines, &split(&1, o))
    ncols = Enum.max([length(o.names || []) | Enum.map(rows, &length/1)], fn -> 0 end)
    names = o.names || []
    names = names ++ for(i <- (length(names) + 1)..ncols//1, do: if(o.json, do: "column#{i}", else: ""))
    rows = Enum.map(rows, fn r -> r ++ List.duplicate("", ncols - length(r)) end)

    index = fn ref ->
      case Integer.parse(ref) do
        {n, ""} when n >= 1 -> n - 1
        _ -> Enum.find_index(names, &(String.downcase(&1) == String.downcase(ref)))
      end
    end

    right = o.right |> Enum.map(index) |> MapSet.new()
    hidden = o.hide |> Enum.map(index) |> MapSet.new()
    order = if o.order, do: Enum.map(o.order, index) |> Enum.reject(&is_nil/1), else: []
    shown = (order ++ Enum.to_list(0..(ncols - 1)//1)) |> Enum.uniq() |> Enum.reject(&MapSet.member?(hidden, &1))

    if o.json do
      json(ctx, o.name, Enum.map(shown, &Enum.at(names, &1)), Enum.map(rows, fn r -> Enum.map(shown, &Enum.at(r, &1)) end))
    else
      header = if o.names && !o.no_header, do: [names], else: []
      all = Enum.map(header ++ rows, fn r -> Enum.map(shown, &Enum.at(r, &1)) end)
      widths = for i <- 0..(length(shown) - 1)//1, do: all |> Enum.map(&Width.string(Enum.at(&1, i))) |> Enum.max(fn -> 0 end)
      last = length(shown) - 1

      for r <- all do
        line =
          r
          |> Enum.with_index()
          |> Enum.map(fn {cell, i} ->
            w = Enum.at(widths, i)

            cond do
              MapSet.member?(right, Enum.at(shown, i)) -> Width.pad_leading(cell, w)
              i == last -> cell
              true -> Width.pad(cell, w)
            end
          end)
          |> Enum.join(o.out)

        IO.puts(ctx, String.trim_trailing(line))
      end
    end
  end

  # One line's cells: at runs of whitespace, or at each -s character; -l N: N at most.
  defp split(line, o) do
    limit = o.limit || :infinity

    if o.sep do
      chars = String.graphemes(o.sep)
      split_at(line, chars, limit)
    else
      line |> String.trim_leading() |> split_ws(limit)
    end
  end

  defp split_at(line, chars, limit) do
    parts = String.split(line, chars)
    if limit != :infinity and length(parts) > limit, do: rejoin(line, chars, limit), else: parts
  end

  # The first N-1 cells, and the rest of the line as it was.
  defp rejoin(line, chars, limit) do
    {cells, rest} =
      Enum.reduce(1..(limit - 1)//1, {[], line}, fn _, {cells, rest} ->
        [cell, more] = String.split(rest, chars, parts: 2)
        {[cell | cells], more}
      end)

    Enum.reverse([rest | cells])
  end

  defp split_ws("", _limit), do: []

  defp split_ws(line, 1), do: [String.trim_trailing(line)]

  defp split_ws(line, limit) do
    case Regex.run(~r/^(\S+)[ \t]+(.*)$/s, line) do
      [_, cell, ""] -> [cell]
      [_, cell, rest] -> [cell | split_ws(rest, if(limit == :infinity, do: limit, else: limit - 1))]
      nil -> [String.trim_trailing(line)]
    end
  end

  defp json(ctx, name, names, rows) do
    keys = Enum.map(names, &String.downcase/1)

    body =
      rows
      |> Enum.map(fn r ->
        fields = Enum.zip(keys, r) |> Enum.map_join(",\n", fn {k, v} -> "         #{json_str(k)}: " <> if(v == "", do: "null", else: json_str(v)) end)
        "      {\n" <> fields <> "\n      }"
      end)
      |> Enum.join(",\n")

    IO.puts(ctx, "{\n   #{json_str(name)}: [\n" <> body <> (if rows == [], do: "", else: "\n") <> "   ]\n}")
  end

  defp json_str(s), do: JSON.encode!(s)
end
