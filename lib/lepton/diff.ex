defmodule Lepton.Diff do
  @moduledoc "Line diffs in unified format (Myers' algorithm via `List.myers_difference/2`)."

  @context 3

  def lines(""), do: []

  def lines(text) do
    parts = String.split(text, "\n")
    if List.last(parts) == "", do: Enum.drop(parts, -1), else: parts
  end

  @doc "Unified diff of two texts; empty string when equal."
  def unified(a, b, name_a, name_b, opts \\ []) do
    la = lines(a)
    lb = lines(b)

    if la == lb do
      ""
    else
      header = opts[:header] || "--- #{name_a}\n+++ #{name_b}\n"
      header <> Enum.map_join(hunks(la, lb), &render_hunk/1)
    end
  end

  @doc "Edit script as a flat list of {:eq | :del | :ins, line}."
  def script(la, lb) do
    la
    |> List.myers_difference(lb)
    |> Enum.flat_map(fn {op, ls} -> Enum.map(ls, &{op, &1}) end)
  end

  def hunks(la, lb) do
    ops = script(la, lb) |> annotate()
    changed = for {{op, _, _, _}, i} <- Enum.with_index(ops), op != :eq, do: i

    changed
    |> Enum.chunk_while(
      [],
      fn i, acc ->
        case acc do
          [] -> {:cont, [i]}
          [last | _] when i - last <= 2 * @context -> {:cont, [i | acc]}
          _ -> {:cont, Enum.reverse(acc), [i]}
        end
      end,
      fn
        [] -> {:cont, []}
        acc -> {:cont, Enum.reverse(acc), []}
      end
    )
    |> Enum.map(fn idxs ->
      from = max(hd(idxs) - @context, 0)
      to = min(List.last(idxs) + @context, length(ops) - 1)
      Enum.slice(ops, from..to)
    end)
  end

  # Attach 1-based line numbers in a and b to each op.
  defp annotate(ops) do
    {acc, _, _} =
      Enum.reduce(ops, {[], 1, 1}, fn
        {:eq, l}, {acc, a, b} -> {[{:eq, l, a, b} | acc], a + 1, b + 1}
        {:del, l}, {acc, a, b} -> {[{:del, l, a, b} | acc], a + 1, b}
        {:ins, l}, {acc, a, b} -> {[{:ins, l, a, b} | acc], a, b + 1}
      end)

    Enum.reverse(acc)
  end

  defp render_hunk(ops) do
    {_, _, a0, b0} = hd(ops)
    a_len = Enum.count(ops, fn {op, _, _, _} -> op != :ins end)
    b_len = Enum.count(ops, fn {op, _, _, _} -> op != :del end)
    a_start = if a_len == 0, do: a0 - 1, else: a0
    b_start = if b_len == 0, do: b0 - 1, else: b0

    body =
      Enum.map_join(ops, fn
        {:eq, l, _, _} -> " " <> l <> "\n"
        {:del, l, _, _} -> "-" <> l <> "\n"
        {:ins, l, _, _} -> "+" <> l <> "\n"
      end)

    "@@ -#{a_start},#{a_len} +#{b_start},#{b_len} @@\n" <> body
  end

  def colorize(text, false), do: text

  def colorize(text, true) do
    text
    |> String.split("\n")
    |> Enum.map_join("\n", fn
      "+++" <> _ = l -> "\e[1m" <> l <> "\e[0m"
      "---" <> _ = l -> "\e[1m" <> l <> "\e[0m"
      "diff " <> _ = l -> "\e[1m" <> l <> "\e[0m"
      "+" <> _ = l -> "\e[32m" <> l <> "\e[0m"
      "-" <> _ = l -> "\e[31m" <> l <> "\e[0m"
      "@@" <> _ = l -> "\e[36m" <> l <> "\e[0m"
      l -> l
    end)
  end

  @doc """
  Three-way merge of texts: the changes from `base` to `ours` and from
  `base` to `theirs`, both applied. `{:ok, text}`, or `{:conflict,
  text}` with git's markers around each place both changed differently
  (`<<<<<<< ours_label` ... `=======` ... `>>>>>>> theirs_label`).
  """
  def merge3(base, ours, theirs, ours_label \\ "Updated upstream", theirs_label \\ "Stashed changes") do
    cond do
      ours == theirs -> {:ok, ours}
      base == ours -> {:ok, theirs}
      base == theirs -> {:ok, ours}
      true -> merge_lines(base, ours, theirs, ours_label, theirs_label)
    end
  end

  defp merge_lines(base, ours, theirs, ol, tl) do
    b = lines(base)
    bt = List.to_tuple(b)
    changes = Enum.map(changes(b, lines(ours)), &{:ours, &1}) ++ Enum.map(changes(b, lines(theirs)), &{:theirs, &1})
    changes = Enum.sort_by(changes, fn {side, {s, e, _}} -> {s, e, side} end)

    {out, pos, conflict?} =
      changes
      |> group()
      |> Enum.reduce({[], 0, false}, fn grp, {out, pos, conflict?} ->
        lo = grp |> Enum.map(fn {_, {s, _, _}} -> s end) |> Enum.min()
        hi = grp |> Enum.map(fn {_, {_, e, _}} -> e end) |> Enum.max()
        out = [slice(bt, pos, lo) | out]
        mine = for {:ours, c} <- grp, do: c
        yours = for {:theirs, c} <- grp, do: c

        cond do
          yours == [] -> {[apply_changes(bt, lo, hi, mine) | out], hi, conflict?}
          mine == [] -> {[apply_changes(bt, lo, hi, yours) | out], hi, conflict?}
          true ->
            o = apply_changes(bt, lo, hi, mine)
            t = apply_changes(bt, lo, hi, yours)

            if o == t,
              do: {[o | out], hi, conflict?},
              else: {[[["<<<<<<< " <> ol], o, ["======="], t, [">>>>>>> " <> tl]] | out], hi, true}
        end
      end)

    merged = [slice(bt, pos, tuple_size(bt)) | out] |> Enum.reverse() |> List.flatten()
    nl = if String.ends_with?(ours, "\n") or String.ends_with?(theirs, "\n"), do: "\n", else: ""
    text = if merged == [], do: "", else: Enum.join(merged, "\n") <> nl
    if conflict?, do: {:conflict, text}, else: {:ok, text}
  end

  # The changes from base lines `b` to `side`: {start, end, new lines},
  # base lines start..end-1 replaced.
  defp changes(b, side) do
    {acc, cur, _} =
      Enum.reduce(script(b, side), {[], nil, 0}, fn
        {:eq, _}, {acc, cur, i} -> {close(cur, acc), nil, i + 1}
        {:del, _}, {acc, nil, i} -> {acc, {i, i + 1, []}, i + 1}
        {:del, _}, {acc, {s, _, ins}, i} -> {acc, {s, i + 1, ins}, i + 1}
        {:ins, l}, {acc, nil, i} -> {acc, {i, i, [l]}, i}
        {:ins, l}, {acc, {s, e, ins}, i} -> {acc, {s, e, ins ++ [l]}, i}
      end)

    Enum.reverse(close(cur, acc))
  end

  defp close(nil, acc), do: acc
  defp close(c, acc), do: [c | acc]

  # Changes that overlap or touch go together.
  defp group([]), do: []

  defp group([first | rest]) do
    {groups, cur, _} =
      Enum.reduce(rest, {[], [first], elem(elem(first, 1), 1)}, fn {_, {s, e, _}} = c, {groups, cur, hi} ->
        if s <= hi, do: {groups, [c | cur], max(hi, e)}, else: {[Enum.reverse(cur) | groups], [c], e}
      end)

    Enum.reverse([Enum.reverse(cur) | groups])
  end

  defp apply_changes(bt, lo, hi, cs) do
    {out, pos} = Enum.reduce(cs, {[], lo}, fn {s, e, ins}, {out, pos} -> {[ins, slice(bt, pos, s) | out], e} end)
    Enum.reverse([slice(bt, pos, hi) | out]) |> List.flatten()
  end

  defp slice(_bt, from, to) when to <= from, do: []
  defp slice(bt, from, to), do: for(i <- from..(to - 1), do: elem(bt, i))

  @doc """
  git's `--stat` of a diff (as `git diff` writes it: `diff --git a/P
  b/P` headers, unified hunks): a line a file, its name, how many lines
  changed and a bar of `+` and `-` (scaled to fit `width`), then the
  totals. `shortstat: true`: just the totals.
  """
  def stat(diff, color?, opts \\ []) do
    files = stat_files(diff)

    if files == [] do
      ""
    else
      {ins, del} = Enum.reduce(files, {0, 0}, fn {_, i, d}, {a, b} -> {a + i, b + d} end)
      n = length(files)

      total =
        [" #{n} file#{if n == 1, do: "", else: "s"} changed"] ++
          if(ins > 0, do: [" #{ins} insertion#{if ins == 1, do: "", else: "s"}(+)"], else: []) ++
          if(del > 0, do: [" #{del} deletion#{if del == 1, do: "", else: "s"}(-)"], else: [])

      total = Enum.join(total, ",") <> "\n"
      if opts[:shortstat], do: total, else: stat_lines(files, color?, opts[:width] || 80) <> total
    end
  end

  defp stat_lines(files, color?, width) do
    name_w = files |> Enum.map(fn {p, _, _} -> String.length(p) end) |> Enum.max()
    most = files |> Enum.map(fn {_, i, d} -> i + d end) |> Enum.max()
    count_w = most |> Integer.to_string() |> String.length()
    room = max(width - name_w - count_w - 6, 10)
    paint = fn s, code -> if color? and s != "", do: "\e[#{code}m#{s}\e[0m", else: s end

    Enum.map_join(files, fn {path, i, d} ->
      # (scaled down to the room there is, keeping at least one of each)
      {bi, bd} =
        if most > room do
          {scale(i, most, room), scale(d, most, room)}
        else
          {i, d}
        end

      bar = paint.(String.duplicate("+", bi), "32") <> paint.(String.duplicate("-", bd), "31")
      " #{String.pad_trailing(path, name_w)} | #{String.pad_leading(Integer.to_string(i + d), count_w)} #{bar}" |> String.trim_trailing() |> Kernel.<>("\n")
    end)
  end

  defp scale(0, _, _), do: 0
  defp scale(n, most, room), do: max(1, div(n * room, most))

  # [{path, insertions, deletions}], in the diff's order.
  defp stat_files(diff) do
    diff
    |> String.split(~r/^diff --git /m, trim: true)
    |> Enum.flat_map(fn chunk ->
      case Regex.run(~r/^a\/(.*?) b\//, chunk) do
        [_, path] ->
          {i, d} =
            chunk
            |> String.split("\n")
            |> Enum.reduce({0, 0}, fn
              "+++" <> _, acc -> acc
              "---" <> _, acc -> acc
              "+" <> _, {a, b} -> {a + 1, b}
              "-" <> _, {a, b} -> {a, b + 1}
              _, acc -> acc
            end)

          [{path, i, d}]

        _ ->
          []
      end
    end)
  end
end
