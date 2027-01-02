defmodule Lepton.Coreutils.Text do
  @moduledoc """
  GNU coreutils' text tools: `paste`, `comm`, `join`, `fold`, `fmt`,
  `expand`, `unexpand`, `tsort`, `pr`, `ptx`, `numfmt` and `factor`.
  Each `NAME(args, ctx)` returns the exit status.
  """

  alias Lepton.{Coreutils, IO, Width}

  # -- paste -----------------------------------------------------------------------------

  @paste %{"-s" => {:serial, true}, "--serial" => {:serial, true}, "-d" => {:delims, :value}, "--delimiters" => {:delims, :value},
           "-z" => {:zero, true}, "--zero-terminated" => {:zero, true}}

  def paste(args, ctx) do
    with {:ok, o, files} <- Coreutils.parse(args, @paste, %{serial: false, delims: "\t", zero: false}),
         files = if(files == [], do: ["-"], else: files),
         {:ok, inputs} <- Coreutils.read_all(ctx, Enum.uniq(files)) do
      sep = if o.zero, do: <<0>>, else: "\n"
      data = Map.new(inputs)
      delims = delim_list(o.delims)
      k = Enum.count(files, &(&1 == "-"))
      stdin_lines = if k > 0, do: Coreutils.lines(data["-"], sep), else: []

      # (several -: standard input's lines go to them in turn, as GNU's)
      {columns, _} =
        Enum.map_reduce(files, 0, fn
          # (-s: the first - reads it all)
          "-", i when o.serial -> {if(i == 0, do: stdin_lines, else: []), i + 1}
          "-", i -> {stdin_lines |> Enum.drop(i) |> Enum.take_every(k), i + 1}
          f, i -> {Coreutils.lines(data[f], sep), i}
        end)

      if o.serial do
        for col <- columns, do: IO.write(ctx, [join_delims(col, delims), sep])
      else
        rows = columns |> Enum.map(&length/1) |> Enum.max(fn -> 0 end)

        for r <- 0..(rows - 1)//1 do
          IO.write(ctx, [join_delims(Enum.map(columns, &(Enum.at(&1, r) || "")), delims), sep])
        end
      end

      0
    else
      {:error, msg} -> Coreutils.fail(ctx, "paste", msg)
    end
  end

  defp delim_list(text) do
    Regex.scan(~r/\\(.)|(.)/su, text)
    |> Enum.map(fn
      [_, "n"] -> "\n"
      [_, "t"] -> "\t"
      [_, "0"] -> ""
      [_, c] -> c
      [_, "", c] -> c
    end)
    |> then(&if(&1 == [], do: [""], else: &1))
  end

  defp join_delims([], _), do: ""

  defp join_delims([first | rest], delims) do
    {out, _} = Enum.reduce(rest, {[first], 0}, fn cell, {acc, i} -> {[acc, Enum.at(delims, rem(i, length(delims))), cell], i + 1} end)
    out
  end

  # -- comm ------------------------------------------------------------------------------

  @comm %{"-1" => {:no1, true}, "-2" => {:no2, true}, "-3" => {:no3, true}, "--check-order" => {:check, :strict}, "--nocheck-order" => {:check, :none},
          "--output-delimiter" => {:delim, :value}, "--total" => {:total, true}, "-z" => {:zero, true}, "--zero-terminated" => {:zero, true}}

  def comm(args, ctx) do
    with {:ok, o, files} <- Coreutils.parse(args, @comm, %{no1: false, no2: false, no3: false, check: :default, delim: "\t", total: false, zero: false}),
         [f1, f2] <- files,
         {:ok, a} <- Coreutils.read(ctx, f1),
         {:ok, b} <- Coreutils.read(ctx, f2) do
      sep = if o.zero, do: <<0>>, else: "\n"
      {out, counts, unsorted} = comm_merge(Coreutils.lines(a, sep), Coreutils.lines(b, sep), [], {0, 0, 0}, MapSet.new(), nil, nil)
      pre2 = if o.no1, do: "", else: o.delim
      pre3 = pre2 <> if(o.no2, do: "", else: o.delim)

      for {col, line} <- Enum.reverse(out) do
        case col do
          1 -> unless o.no1, do: IO.write(ctx, [line, sep])
          2 -> unless o.no2, do: IO.write(ctx, [pre2, line, sep])
          3 -> unless o.no3, do: IO.write(ctx, [pre3, line, sep])
        end
      end

      {n1, n2, n3} = counts
      if o.total, do: IO.write(ctx, [Enum.join([n1, n2, n3, "total"], o.delim), sep])

      if o.check != :none and MapSet.size(unsorted) > 0 do
        for n <- Enum.sort(unsorted), do: IO.err(ctx, "comm: file #{n} is not in sorted order")
        1
      else
        0
      end
    else
      {:error, msg} -> Coreutils.fail(ctx, "comm", msg)
      files when is_list(files) -> Coreutils.fail(ctx, "comm", "two files needed: comm [-123] FILE1 FILE2")
    end
  end

  defp comm_merge([], [], out, counts, unsorted, _, _), do: {out, counts, unsorted}

  defp comm_merge(a, b, out, {n1, n2, n3}, unsorted, last_a, last_b) do
    unsorted = if last_a && a != [] && hd(a) < last_a, do: MapSet.put(unsorted, 1), else: unsorted
    unsorted = if last_b && b != [] && hd(b) < last_b, do: MapSet.put(unsorted, 2), else: unsorted

    case {a, b} do
      {[x | ra], []} -> comm_merge(ra, [], [{1, x} | out], {n1 + 1, n2, n3}, unsorted, x, last_b)
      {[], [y | rb]} -> comm_merge([], rb, [{2, y} | out], {n1, n2 + 1, n3}, unsorted, last_a, y)
      {[x | ra], [y | _]} when x < y -> comm_merge(ra, b, [{1, x} | out], {n1 + 1, n2, n3}, unsorted, x, last_b)
      {[x | _], [y | rb]} when x > y -> comm_merge(a, rb, [{2, y} | out], {n1, n2 + 1, n3}, unsorted, last_a, y)
      {[x | ra], [_ | rb]} -> comm_merge(ra, rb, [{3, x} | out], {n1, n2, n3 + 1}, unsorted, x, x)
    end
  end

  # -- join ------------------------------------------------------------------------------

  @join %{"-1" => {:f1, :value}, "-2" => {:f2, :value}, "-j" => {:j, :value}, "-t" => {:t, :value}, "-i" => {:icase, true}, "--ignore-case" => {:icase, true},
          "-a" => {:a, :list}, "-v" => {:v, :list}, "-e" => {:e, :value}, "-o" => {:o, :value}, "--header" => {:header, true},
          "--check-order" => {:check, :strict}, "--nocheck-order" => {:check, :none}, "-z" => {:zero, true}, "--zero-terminated" => {:zero, true}}

  def join(args, ctx) do
    defaults = %{f1: nil, f2: nil, j: nil, t: nil, icase: false, a: [], v: [], e: nil, o: nil, header: false, check: :default, zero: false}

    with {:ok, o, files} <- Coreutils.parse(args, @join, defaults),
         [file1, file2] <- files,
         {:ok, k1} <- Coreutils.int(o.f1 || o.j || "1", "field number", 1),
         {:ok, k2} <- Coreutils.int(o.f2 || o.j || "1", "field number", 1),
         {:ok, fmt} <- join_format(o.o),
         {:ok, d1} <- Coreutils.read(ctx, file1),
         {:ok, d2} <- Coreutils.read(ctx, file2) do
      sep = if o.zero, do: <<0>>, else: "\n"
      split = fn line -> if o.t, do: String.split(line, o.t), else: String.split(line) end
      r1 = d1 |> Coreutils.lines(sep) |> Enum.map(split)
      r2 = d2 |> Coreutils.lines(sep) |> Enum.map(split)
      key = fn fields, k -> (Enum.at(fields, k - 1) || "") |> then(&if(o.icase, do: String.downcase(&1), else: &1)) end
      out_sep = o.t || " "

      # -o auto: as many fields as each file's first line
      fmt =
        if fmt == :auto do
          n1 = length(List.first(r1) || [])
          n2 = length(List.first(r2) || [])
          [{0, 0}] ++ for(i <- 1..n1//1, i != k1, do: {1, i}) ++ for(i <- 1..n2//1, i != k2, do: {2, i})
        else
          fmt
        end

      show = fn side, fields, other_side? ->
        line =
          case fmt do
            nil ->
              k = if side == 1, do: k1, else: k2
              [Enum.at(fields, k - 1) || "" | List.delete_at(fields, k - 1)]

            list ->
              Enum.map(list, fn
                {0, 0} -> Enum.at(fields, if(side == 1, do: k1, else: k2) - 1) || o.e || ""
                {^side, n} -> Enum.at(fields, n - 1) || o.e || ""
                {_, _} -> if other_side?, do: "", else: o.e || ""
              end)
          end

        IO.write(ctx, [Enum.join(line, out_sep), sep])
      end

      pair = fn a, b ->
        line =
          case fmt do
            nil -> [Enum.at(a, k1 - 1) || "" | List.delete_at(a, k1 - 1)] ++ List.delete_at(b, k2 - 1)
            list -> Enum.map(list, fn {0, 0} -> Enum.at(a, k1 - 1) || ""; {1, n} -> Enum.at(a, n - 1) || o.e || ""; {2, n} -> Enum.at(b, n - 1) || o.e || "" end)
          end

        IO.write(ctx, [Enum.join(line, out_sep), sep])
      end

      {r1, r2} =
        if o.header and r1 != [] and r2 != [] do
          pair.(hd(r1), hd(r2))
          {tl(r1), tl(r2)}
        else
          {r1, r2}
        end

      unpaired1 = "1" in o.a or "1" in o.v
      unpaired2 = "2" in o.a or "2" in o.v
      paired = o.v == []
      st = %{key: key, k1: k1, k2: k2, pair: pair, show: show, u1: unpaired1, u2: unpaired2, paired: paired, bad: MapSet.new()}
      bad = join_merge(r1, r2, st)

      if o.check != :none and MapSet.size(bad) > 0 do
        for n <- Enum.sort(bad), do: IO.err(ctx, "join: #{if n == 1, do: file1, else: file2}:#{n}: is not sorted")
        1
      else
        0
      end
    else
      {:error, msg} -> Coreutils.fail(ctx, "join", msg)
      files when is_list(files) -> Coreutils.fail(ctx, "join", "two files needed: join [OPTION]... FILE1 FILE2")
    end
  end

  defp join_format(nil), do: {:ok, nil}
  defp join_format("auto"), do: {:ok, :auto}

  defp join_format(spec) do
    spec
    |> String.split([",", " "], trim: true)
    |> Enum.reduce_while({:ok, []}, fn
      "0", {:ok, acc} -> {:cont, {:ok, acc ++ [{0, 0}]}}
      item, {:ok, acc} ->
        case Regex.run(~r/^([12])\.(\d+)$/, item) do
          [_, f, n] when n != "0" -> {:cont, {:ok, acc ++ [{String.to_integer(f), String.to_integer(n)}]}}
          _ -> {:halt, {:error, "invalid field specifier: '#{item}'"}}
        end
    end)
  end

  defp join_merge(r1, r2, st), do: join_merge(r1, r2, st, nil, nil)

  defp join_merge([], [], st, _, _), do: st.bad

  defp join_merge(r1, r2, st, p1, p2) do
    k1 = r1 != [] && st.key.(hd(r1), st.k1)
    k2 = r2 != [] && st.key.(hd(r2), st.k2)
    st = if k1 && p1 && k1 < p1, do: %{st | bad: MapSet.put(st.bad, 1)}, else: st
    st = if k2 && p2 && k2 < p2, do: %{st | bad: MapSet.put(st.bad, 2)}, else: st

    cond do
      r2 == [] or (k1 && k1 < k2) ->
        if st.u1, do: st.show.(1, hd(r1), false)
        join_merge(tl(r1), r2, st, k1, p2)

      r1 == [] or k1 > k2 ->
        if st.u2, do: st.show.(2, hd(r2), false)
        join_merge(r1, tl(r2), st, p1, k2)

      true ->
        {g1, rest1} = Enum.split_while(r1, &(st.key.(&1, st.k1) == k1))
        {g2, rest2} = Enum.split_while(r2, &(st.key.(&1, st.k2) == k2))
        if st.paired, do: for(a <- g1, b <- g2, do: st.pair.(a, b))
        join_merge(rest1, rest2, st, k1, k2)
    end
  end

  # -- fold ------------------------------------------------------------------------------

  @fold %{"-w" => {:width, :value}, "--width" => {:width, :value}, "-b" => {:bytes, true}, "--bytes" => {:bytes, true},
          "-s" => {:spaces, true}, "--spaces" => {:spaces, true}, "-#" => {:width, :value}}

  def fold(args, ctx) do
    with {:ok, o, files} <- Coreutils.parse(args, @fold, %{width: "80", bytes: false, spaces: false}),
         {:ok, width} <- Coreutils.int(o.width, "number of columns", 1),
         {:ok, inputs} <- Coreutils.read_all(ctx, files) do
      for {_, data} <- inputs do
        data
        |> String.split("\n")
        |> then(fn parts -> if List.last(parts) == "", do: {Enum.drop(parts, -1), true}, else: {parts, false} end)
        |> then(fn {lines, nl} ->
          last = length(lines) - 1

          lines
          |> Enum.with_index()
          |> Enum.each(fn {line, i} -> IO.write(ctx, [fold_line(line, width, o), if(i < last or nl, do: "\n", else: "")]) end)
        end)
      end

      0
    else
      {:error, msg} -> Coreutils.fail(ctx, "fold", msg)
    end
  end

  defp fold_line(line, width, o) do
    units = if o.bytes, do: for(<<b <- line>>, do: <<b>>), else: String.graphemes(line)
    fold_units(units, width, o, [], 0, [])
  end

  defp fold_units([], _w, _o, cur, _col, out), do: Enum.reverse([Enum.reverse(cur) | out]) |> Enum.intersperse("\n") |> :erlang.iolist_to_binary()

  defp fold_units([u | rest] = all, w, o, cur, col, out) do
    ncol =
      cond do
        o.bytes -> col + 1
        u == "\t" -> col + 8 - rem(col, 8)
        u == "\b" -> max(col - 1, 0)
        u == "\r" -> 0
        true -> col + Width.string(u)
      end

    cond do
      ncol <= w or cur == [] ->
        fold_units(rest, w, o, [u | cur], ncol, out)

      o.spaces and Enum.any?(cur, &(&1 in [" ", "\t"])) ->
        # (break after the last blank: what follows it starts the next line)
        {after_blank, upto} = Enum.split_while(cur, &(&1 not in [" ", "\t"]))
        line = Enum.reverse(upto)
        carry = Enum.reverse(after_blank)
        fold_units(carry ++ all, w, o, [], 0, [line | out])

      true ->
        fold_units(all, w, o, [], 0, [Enum.reverse(cur) | out])
    end
  end

  # -- fmt -------------------------------------------------------------------------------

  @fmt %{"-w" => {:width, :value}, "--width" => {:width, :value}, "-s" => {:split, true}, "--split-only" => {:split, true},
         "-u" => {:uniform, true}, "--uniform-spacing" => {:uniform, true}, "-p" => {:prefix, :value}, "--prefix" => {:prefix, :value},
         "-c" => {:crown, true}, "--crown-margin" => {:crown, true}, "-t" => {:crown, true}, "--tagged-paragraph" => {:crown, true},
         "-g" => {:goal, :value}, "--goal" => {:goal, :value}, "-#" => {:width, :value}}

  def fmt(args, ctx) do
    with {:ok, o, files} <- Coreutils.parse(args, @fmt, %{width: "75", split: false, uniform: false, prefix: "", crown: false, goal: nil}),
         {:ok, width} <- Coreutils.int(o.width, "width", 1),
         {:ok, inputs} <- Coreutils.read_all(ctx, files) do
      for {_, data} <- inputs do
        data
        |> Coreutils.lines()
        |> paragraphs(o)
        |> Enum.each(fn
          {:raw, line} -> IO.puts(ctx, line)
          {:para, indent1, indent2, lines} -> Enum.each(fill(indent1, indent2, lines, width, o), &IO.puts(ctx, &1))
        end)
      end

      0
    else
      {:error, msg} -> Coreutils.fail(ctx, "fmt", msg)
    end
  end

  # Paragraphs: runs of lines with the prefix, not blank, the same indentation
  # (with -c, the first line's may differ); other lines as they are.
  defp paragraphs(lines, o) do
    lines
    |> Enum.map(fn line ->
      {lead, rest} = split_indent(line)

      if String.starts_with?(rest, o.prefix) and String.trim(String.replace_prefix(rest, o.prefix, "")) != "" do
        body = String.replace_prefix(rest, o.prefix, "")
        {inner, text} = split_indent(body)
        {:text, lead <> o.prefix <> inner, text}
      else
        {:raw, line}
      end
    end)
    |> Enum.chunk_while(
      nil,
      fn
        {:raw, line}, nil -> {:cont, {:raw, line}, nil}
        {:raw, line}, para -> {:cont, finish(para), {:pending_raw, line}} |> raw_after()
        {:text, ind, text}, nil -> {:cont, {ind, nil, [text]}}
        {:text, ind, text}, {ind1, ind2, acc} = para ->
          cond do
            o.split -> {:cont, finish(para), {ind, nil, [text]}}
            ind2 == nil and (o.crown or ind == ind1) -> {:cont, {ind1, ind, [text | acc]}}
            ind == ind2 -> {:cont, {ind1, ind2, [text | acc]}}
            true -> {:cont, finish(para), {ind, nil, [text]}}
          end
      end,
      fn
        nil -> {:cont, nil}
        para -> {:cont, finish(para), nil}
      end
    )
    |> List.flatten()
  end

  # (a raw line ends the paragraph before it and is emitted in its turn)
  defp raw_after({:cont, para, {:pending_raw, line}}), do: {:cont, [para, {:raw, line}], nil}

  defp finish({ind1, ind2, acc}), do: {:para, ind1, ind2 || ind1, Enum.reverse(acc)}

  defp split_indent(line) do
    [_, lead, rest] = Regex.run(~r/^([ \t]*)(.*)$/s, line)
    {lead, rest}
  end

  defp fill(ind1, ind2, lines, width, o) do
    words =
      lines
      |> Enum.flat_map(fn line ->
        tokens = Regex.scan(~r/(\S+)(\s*)/, line)
        last = length(tokens) - 1

        tokens
        |> Enum.with_index()
        |> Enum.map(fn {[_, w, gap], i} ->
          sentence = Regex.match?(~r/[.?!]["')\]]*$/, w) and (o.uniform or i == last or String.length(gap) >= 2)
          {w, sentence}
        end)
      end)

    # (-s: each line is a paragraph of its own, so long lines split and short ones stay)
    fill_words(words, ind1, ind2, width, [], "", true)
  end

  defp fill_words([], _i1, _i2, _w, out, "", _first), do: Enum.reverse(out)
  defp fill_words([], _i1, _i2, _w, out, cur, _first), do: Enum.reverse([cur | out])

  defp fill_words([{word, sentence} | rest], i1, i2, width, out, cur, first) do
    indent = if first, do: i1, else: i2
    gap = if cur == "", do: "", else: if(String.ends_with?(cur, "\u0000"), do: "  ", else: " ")
    base = String.trim_trailing(cur, "\u0000")
    candidate = if cur == "", do: indent <> word, else: base <> gap <> word
    mark = if sentence, do: "\u0000", else: ""

    cond do
      cur == "" -> fill_words(rest, i1, i2, width, out, candidate <> mark, first)
      Width.string(candidate) <= width -> fill_words(rest, i1, i2, width, out, candidate <> mark, first)
      true -> fill_words([{word, sentence} | rest], i1, i2, width, [base | out], "", false)
    end
  end

  # -- expand / unexpand -----------------------------------------------------------------

  @expand %{"-t" => {:tabs, :value}, "--tabs" => {:tabs, :value}, "-i" => {:initial, true}, "--initial" => {:initial, true}}

  def expand(args, ctx) do
    with {:ok, o, files} <- Coreutils.parse(args, @expand, %{tabs: "8", initial: false}),
         {:ok, stops} <- tab_stops(o.tabs),
         {:ok, inputs} <- Coreutils.read_all(ctx, files) do
      for {_, data} <- inputs do
        data |> String.split("\n") |> Enum.map(&expand_line(&1, stops, o.initial)) |> Enum.join("\n") |> then(&IO.write(ctx, &1))
      end

      0
    else
      {:error, msg} -> Coreutils.fail(ctx, "expand", msg)
    end
  end

  defp tab_stops(spec) do
    parts = String.split(spec, [",", " "], trim: true)

    case Enum.map(parts, &Integer.parse/1) do
      [{n, ""}] when n > 0 -> {:ok, {:every, n}}
      list when list != [] ->
        if Enum.all?(list, &match?({n, ""} when n > 0, &1)) do
          ns = Enum.map(list, &elem(&1, 0))
          if ns == Enum.sort(Enum.uniq(ns)), do: {:ok, {:list, ns}}, else: {:error, "tab sizes must be ascending"}
        else
          {:error, "tab size contains invalid character(s): '#{spec}'"}
        end

      _ ->
        {:error, "invalid tab size: '#{spec}'"}
    end
  end

  defp next_stop(col, {:every, n}), do: col + n - rem(col, n)
  defp next_stop(col, {:list, ns}), do: Enum.find(ns, col + 1, &(&1 > col))

  defp expand_line(line, stops, initial) do
    {out, _, _} =
      line
      |> String.graphemes()
      |> Enum.reduce({[], 0, true}, fn
        "\t", {acc, col, lead} when not initial or lead ->
          stop = next_stop(col, stops)
          {[acc, String.duplicate(" ", stop - col)], stop, lead}

        "\b", {acc, col, lead} ->
          {[acc, "\b"], max(col - 1, 0), lead}

        g, {acc, col, lead} ->
          {[acc, g], col + Width.string(g), lead and g in [" ", "\t"]}
      end)

    :erlang.iolist_to_binary(out)
  end

  @unexpand %{"-t" => {:tabs, :value}, "--tabs" => {:tabs, :value}, "-a" => {:all, true}, "--all" => {:all, true}, "--first-only" => {:first, true}}

  def unexpand(args, ctx) do
    with {:ok, o, files} <- Coreutils.parse(args, @unexpand, %{tabs: nil, all: false, first: false}),
         {:ok, stops} <- tab_stops(o.tabs || "8"),
         {:ok, inputs} <- Coreutils.read_all(ctx, files) do
      # (-t means -a, unless --first-only)
      all = (o.all or o.tabs != nil) and not o.first

      for {_, data} <- inputs do
        data |> String.split("\n") |> Enum.map(&unexpand_line(&1, stops, all)) |> Enum.join("\n") |> then(&IO.write(ctx, &1))
      end

      0
    else
      {:error, msg} -> Coreutils.fail(ctx, "unexpand", msg)
    end
  end

  # Blanks reaching a tab stop become a tab (one space alone stays a space).
  defp unexpand_line(line, stops, all) do
    {out, pending, _col, _lead} =
      line
      |> String.graphemes()
      |> Enum.reduce({[], [], 0, true}, fn g, {acc, pend, col, lead} ->
        convert = lead or all

        cond do
          g == " " and convert ->
            col = col + 1
            pend = pend ++ [" "]
            if stop?(col, stops), do: {[acc, blanks_to_tab(pend)], [], col, lead}, else: {acc, pend, col, lead}

          g == "\t" and convert ->
            stop = next_stop(col, stops)
            {[acc, "\t"], [], stop, lead}

          true ->
            {[acc, pend, g], [], col + Width.string(g), false}
        end
      end)

    :erlang.iolist_to_binary([out, pending])
  end

  defp stop?(col, {:every, n}), do: rem(col, n) == 0
  defp stop?(col, {:list, ns}), do: col in ns

  defp blanks_to_tab([" "]), do: " "
  defp blanks_to_tab(_), do: "\t"

  # -- tsort -----------------------------------------------------------------------------

  def tsort(args, ctx) do
    file =
      case args do
        [] -> "-"
        [f] -> f
        _ -> nil
      end

    with true <- file != nil || {:error, "extra operand '#{Enum.at(args, 1)}'"},
         {:ok, data} <- Coreutils.read(ctx, file) do
      tokens = String.split(data)

      if rem(length(tokens), 2) == 1 do
        Coreutils.fail(ctx, "tsort", "#{file}: input contains an odd number of tokens")
      else
        pairs = Enum.chunk_every(tokens, 2)
        order = tokens |> Enum.uniq()
        edges = for [a, b] <- pairs, a != b, uniq: true, do: {a, b}
        succ = Enum.group_by(edges, &elem(&1, 0), &elem(&1, 1))
        indeg = Enum.reduce(edges, Map.new(order, &{&1, 0}), fn {_, b}, m -> Map.update!(m, b, &(&1 + 1)) end)
        {out, looped} = kahn(order, succ, indeg, [], false, ctx, file)
        Enum.each(out, &IO.puts(ctx, &1))
        if looped, do: 1, else: 0
      end
    else
      {:error, msg} -> Coreutils.fail(ctx, "tsort", msg)
    end
  end

  defp kahn([], _succ, _indeg, out, looped, _ctx, _file), do: {Enum.reverse(out), looped}

  defp kahn(remaining, succ, indeg, out, looped, ctx, file) do
    case Enum.find(remaining, &(indeg[&1] == 0)) do
      nil ->
        # a loop: say which, then carry on from its first member
        start = hd(remaining)
        cycle = find_cycle(start, succ, MapSet.new(remaining))
        IO.err(ctx, "tsort: #{file}: input contains a loop:")
        for n <- cycle, do: IO.err(ctx, "tsort: #{n}")
        kahn(remaining, succ, Map.put(indeg, start, 0), out, true, ctx, file)

      node ->
        indeg = Enum.reduce(Map.get(succ, node, []), indeg, fn s, m -> Map.update!(m, s, &(&1 - 1)) end)
        kahn(List.delete(remaining, node), succ, indeg, [node | out], looped, ctx, file)
    end
  end

  defp find_cycle(start, succ, alive) do
    walk = fn walk, node, path ->
      if node in path do
        Enum.drop_while(Enum.reverse(path), &(&1 != node))
      else
        case Enum.find(Map.get(succ, node, []), &MapSet.member?(alive, &1)) do
          nil -> [start]
          next -> walk.(walk, next, [node | path])
        end
      end
    end

    walk.(walk, start, [])
  end

  # -- pr --------------------------------------------------------------------------------

  @pr %{"-h" => {:header, :value}, "--header" => {:header, :value}, "-l" => {:length, :value}, "--length" => {:length, :value},
        "-w" => {:width, :value}, "--width" => {:width, :value}, "-t" => {:omit, true}, "--omit-header" => {:omit, true},
        "-T" => {:omit, true}, "--omit-pagination" => {:omit, true}, "-n" => {:number, :optional, "\t5"}, "--number-lines" => {:number, :optional, "\t5"},
        "-d" => {:double, true}, "--double-space" => {:double, true}, "-o" => {:offset, :value}, "--indent" => {:offset, :value},
        "-a" => {:across, true}, "--across" => {:across, true}, "-m" => {:merge, true}, "--merge" => {:merge, true},
        "-s" => {:sep, :optional, "\t"}, "--separator" => {:sep, :optional, "\t"}, "-F" => {:ff, true}, "-f" => {:ff, true}, "--form-feed" => {:ff, true},
        "--columns" => {:columns, :value}, "-#" => {:columns, :value}}

  def pr(args, ctx) do
    defaults = %{header: nil, length: "66", width: "72", omit: false, number: nil, double: false, offset: "0", across: false, merge: false, sep: nil, ff: false, columns: "1"}

    with {:ok, o, files} <- Coreutils.parse(args, @pr, defaults),
         {:ok, plen} <- Coreutils.int(o.length, "page length", 1),
         {:ok, width} <- Coreutils.int(o.width, "page width", 1),
         {:ok, offset} <- Coreutils.int(o.offset, "indent"),
         {:ok, cols} <- Coreutils.int(o.columns, "number of columns", 1),
         {:ok, inputs} <- Coreutils.read_all(ctx, files) do
      # (pages too short for the header and trailer have neither)
      omit = o.omit or plen <= 10
      body = if omit, do: plen, else: plen - 10
      st = %{o | omit: omit} |> Map.merge(%{body: body, width: width, offset: offset, cols: cols, plen: plen})

      if o.merge do
        columns = Enum.map(inputs, fn {_, d} -> number(Coreutils.lines(d), o.number) end)
        rows = columns |> Enum.map(&length/1) |> Enum.max(fn -> 0 end)
        lines = for r <- 0..(rows - 1)//1, do: Enum.map(columns, &(Enum.at(&1, r) || ""))
        pages(ctx, lines |> Enum.chunk_every(body) |> Enum.map(&{:rows, &1}), o.header || "", now_stamp(ctx), %{st | cols: length(columns)})
      else
        for {f, d} <- inputs do
          lines = d |> Coreutils.lines() |> number(o.number) |> then(&if(o.double, do: Enum.flat_map(&1, fn l -> [l, ""] end), else: &1))
          per_page = body * cols

          chunks =
            lines
            |> Enum.chunk_every(max(per_page, 1))
            |> Enum.map(fn page ->
              if cols == 1 do
                {:rows, Enum.map(page, &[&1])}
              else
                # (down each column, or across with -a)
                rows = if o.across, do: Enum.chunk_every(page, cols), else: transpose(Enum.chunk_every(page, div(length(page) + cols - 1, cols)))
                {:rows, rows}
              end
            end)

          stamp = if f == "-", do: now_stamp(ctx), else: mtime_stamp(ctx, f)
          pages(ctx, if(chunks == [], do: [{:rows, []}], else: chunks), o.header || if(f == "-", do: "", else: f), stamp, st)
        end
      end

      0
    else
      {:error, msg} -> Coreutils.fail(ctx, "pr", msg)
    end
  end

  defp transpose(cols) do
    rows = cols |> Enum.map(&length/1) |> Enum.max(fn -> 0 end)
    for r <- 0..(rows - 1)//1, do: for(c <- cols, r < length(c), do: Enum.at(c, r))
  end

  defp number(lines, nil), do: lines

  defp number(lines, spec) do
    {sep, digits} =
      case Regex.run(~r/^(\D?)(\d*)$/, spec) do
        [_, s, d] -> {if(s == "", do: "\t", else: s), if(d == "", do: 5, else: String.to_integer(d))}
        _ -> {"\t", 5}
      end

    lines |> Enum.with_index(1) |> Enum.map(fn {l, i} -> String.pad_leading(to_string(i), digits) <> sep <> l end)
  end

  defp pages(ctx, chunks, name, stamp, st) do
    pad = String.duplicate(" ", st.offset)

    chunks
    |> Enum.with_index(1)
    |> Enum.each(fn {{:rows, rows}, n} ->
      unless st.omit do
        page = "Page #{n}"
        space = max(st.width - String.length(stamp) - Width.string(name) - String.length(page), 2)
        l = div(space, 2)
        IO.write(ctx, "\n\n" <> stamp <> String.duplicate(" ", l) <> name <> String.duplicate(" ", space - l) <> page <> "\n\n\n")
      end

      colw = if st.cols > 1, do: div(st.width - (st.cols - 1) * String.length(st.sep || ""), st.cols), else: st.width

      for row <- rows do
        line =
          case row do
            [one] when st.cols == 1 -> one
            cells ->
              last = length(cells) - 1

              cells
              |> Enum.with_index()
              |> Enum.map(fn {c, i} ->
                c = Width.cut(c, if(st.sep, do: colw, else: colw - 1))
                if i == last, do: c, else: if(st.sep, do: Width.pad(c, colw) <> st.sep, else: Width.pad(c, colw))
              end)
              |> Enum.join()
              |> String.trim_trailing()
          end

        IO.puts(ctx, if(line == "", do: "", else: pad <> line))
      end

      unless st.omit do
        if st.ff, do: IO.write(ctx, "\f"), else: IO.write(ctx, String.duplicate("\n", st.body - length(rows) + 5))
      end
    end)
  end

  defp now_stamp(ctx), do: Calendar.strftime(Lepton.Time.local(System.os_time(:second), Lepton.Time.zone(ctx)), "%Y-%m-%d %H:%M")

  defp mtime_stamp(ctx, f) do
    case File.stat(Lepton.Ctx.path(ctx, f), time: :posix) do
      {:ok, s} -> Calendar.strftime(Lepton.Time.local(s.mtime, Lepton.Time.zone(ctx)), "%Y-%m-%d %H:%M")
      _ -> now_stamp(ctx)
    end
  end

  # -- ptx -------------------------------------------------------------------------------

  @ptx %{"-w" => {:width, :value}, "--width" => {:width, :value}, "-g" => {:gap, :value}, "--gap-size" => {:gap, :value},
         "-f" => {:fold, true}, "--ignore-case" => {:fold, true}, "-i" => {:ignore, :value}, "--ignore-file" => {:ignore, :value},
         "-o" => {:only, :value}, "--only-file" => {:only, :value}, "-W" => {:word, :value}, "--word-regexp" => {:word, :value},
         "-A" => {:auto_ref, true}, "--auto-reference" => {:auto_ref, true}, "-R" => {:right_ref, true}, "--right-side-refs" => {:right_ref, true}}

  def ptx(args, ctx) do
    defaults = %{width: "72", gap: "3", fold: false, ignore: nil, only: nil, word: nil, auto_ref: false, right_ref: false}

    with {:ok, o, files} <- Coreutils.parse(args, @ptx, defaults),
         {:ok, width} <- Coreutils.int(o.width, "line width", 1),
         {:ok, gap} <- Coreutils.int(o.gap, "gap size", 1),
         {:ok, re} <- word_regex(o.word),
         {:ok, ignore} <- word_file(ctx, o.ignore),
         {:ok, only} <- word_file(ctx, o.only),
         {:ok, inputs} <- Coreutils.read_all(ctx, files) do
      norm = fn w -> if o.fold, do: String.downcase(w), else: w end
      ignore = ignore && MapSet.new(ignore, norm)
      only = only && MapSet.new(only, norm)

      entries =
        for {f, data} <- inputs,
            {line, n} <- data |> Coreutils.lines() |> Enum.with_index(1),
            [{start, len}] <- Regex.scan(re, line, return: :index),
            word = binary_part(line, start, len),
            !(ignore && MapSet.member?(ignore, norm.(word))),
            !(only && !MapSet.member?(only, norm.(word))),
            do: %{word: word, key: norm.(word), before: binary_part(line, 0, start), after: binary_part(line, start, byte_size(line) - start), ref: if(o.auto_ref, do: "#{f}:#{n}")}

      refw = entries |> Enum.map(&String.length(&1.ref || "")) |> Enum.max(fn -> 0 end)
      refw = if refw > 0, do: refw + gap, else: 0
      half = div(width - gap - refw, 2)

      for e <- Enum.sort_by(entries, &{&1.key, &1.word, &1.before}) do
        left = e.before |> String.trim() |> keep_right(half)
        right = e.after |> String.trim_trailing() |> Width.cut(half)
        body = Width.pad_leading(left, half) <> String.duplicate(" ", gap) <> right
        ref = if e.ref, do: e.ref, else: ""

        line =
          cond do
            ref == "" -> body
            o.right_ref -> Width.pad(body, half * 2 + gap) <> String.duplicate(" ", gap) <> ref
            true -> String.pad_trailing(ref, refw) <> body
          end

        IO.puts(ctx, String.trim_trailing(line))
      end

      0
    else
      {:error, msg} -> Coreutils.fail(ctx, "ptx", msg)
    end
  end

  defp keep_right(text, width) do
    if Width.string(text) <= width, do: text, else: text |> String.reverse() |> Width.cut(width) |> String.reverse()
  end

  defp word_regex(nil), do: {:ok, ~r/[[:alnum:]]+/u}

  defp word_regex(src) do
    case Regex.compile(src, "u") do
      {:ok, re} -> {:ok, re}
      _ -> {:error, "invalid word regexp: '#{src}'"}
    end
  end

  defp word_file(_ctx, nil), do: {:ok, nil}

  defp word_file(ctx, f) do
    with {:ok, d} <- Coreutils.read(ctx, f), do: {:ok, String.split(d)}
  end

  # -- numfmt ----------------------------------------------------------------------------

  @numfmt %{"--from" => {:from, :value}, "--to" => {:to, :value}, "--suffix" => {:suffix, :value}, "--padding" => {:padding, :value},
            "--round" => {:round, :value}, "--field" => {:field, :value}, "-d" => {:delim, :value}, "--delimiter" => {:delim, :value},
            "--header" => {:header, :optional, "1"}, "--format" => {:format, :value}, "--invalid" => {:invalid, :value},
            "--from-unit" => {:from_unit, :value}, "--to-unit" => {:to_unit, :value}, "-z" => {:zero, true}, "--zero-terminated" => {:zero, true},
            "--grouping" => {:grouping, true}}

  @units ~w(K M G T P E Z Y R Q)

  def numfmt(args, ctx) do
    defaults = %{from: "none", to: "none", suffix: "", padding: nil, round: "from-zero", field: "1", delim: nil, header: "0",
                 format: nil, invalid: "abort", from_unit: "1", to_unit: "1", zero: false, grouping: false}

    with {:ok, o, numbers} <- Coreutils.parse(args, @numfmt, defaults, stop_at_operand: false),
         :ok <- check_choice(o.from, ~w(none auto si iec iec-i), "--from"),
         :ok <- check_choice(o.to, ~w(none si iec iec-i), "--to"),
         :ok <- check_choice(o.round, ~w(up down from-zero towards-zero nearest), "--round"),
         :ok <- check_choice(o.invalid, ~w(abort fail warn ignore), "--invalid"),
         {:ok, header} <- Coreutils.int(o.header, "header value"),
         {:ok, fields} <- field_list(o.field),
         {:ok, fmt} <- num_format(o.format),
         {:ok, padding} <- if(o.padding, do: padding(o.padding), else: {:ok, nil}) do
      st = Map.merge(o, %{fields: fields, fmt: fmt, padding: padding, from_unit: to_number(o.from_unit), to_unit: to_number(o.to_unit), bad: false})

      if numbers != [] do
        Enum.reduce_while(numbers, st, fn n, st ->
          case num_line(n, st, ctx) do
            {:ok, out, st} -> IO.puts(ctx, out); {:cont, st}
            {:abort, st} -> {:halt, %{st | bad: :abort}}
          end
        end)
        |> status()
      else
        sep = if o.zero, do: <<0>>, else: "\n"

        case Coreutils.read(ctx, "-") do
          {:ok, data} ->
            {head, rest} = Enum.split(Coreutils.lines(data, sep), header)
            for h <- head, do: IO.write(ctx, [h, sep])

            Enum.reduce_while(rest, st, fn line, st ->
              case num_line(line, st, ctx) do
                {:ok, out, st} -> IO.write(ctx, [out, sep]); {:cont, st}
                {:abort, st} -> {:halt, %{st | bad: :abort}}
              end
            end)
            |> status()

          {:error, msg} ->
            Coreutils.fail(ctx, "numfmt", msg, 2)
        end
      end
    else
      {:error, msg} -> Coreutils.fail(ctx, "numfmt", msg, 1)
    end
  end

  defp status(%{bad: :abort}), do: 2
  defp status(%{bad: true, invalid: i}) when i in ["fail"], do: 2
  defp status(_), do: 0

  defp check_choice(v, ok, opt), do: if(v in ok, do: :ok, else: {:error, "invalid argument '#{v}' for '#{opt}'"})

  defp to_number(v) do
    case Float.parse(v) do
      {f, ""} -> f
      _ -> 1.0
    end
  end

  defp padding(v) do
    case Integer.parse(v) do
      {n, ""} when n != 0 -> {:ok, n}
      _ -> {:error, "invalid padding value '#{v}'"}
    end
  end

  # FIELDS: N, N-M, -M, N-, lists, or -
  defp field_list("-"), do: {:ok, :all}

  defp field_list(spec) do
    spec
    |> String.split(",")
    |> Enum.reduce_while({:ok, []}, fn part, {:ok, acc} ->
      case Regex.run(~r/^(\d*)-?(\d*)$/, part) do
        [_, a, ""] when a != "" and not is_nil(a) ->
          if String.contains?(part, "-"), do: {:cont, {:ok, acc ++ [{String.to_integer(a), :inf}]}}, else: {:cont, {:ok, acc ++ [{String.to_integer(a), String.to_integer(a)}]}}

        [_, "", b] when b != "" -> {:cont, {:ok, acc ++ [{1, String.to_integer(b)}]}}
        [_, a, b] when a != "" and b != "" -> {:cont, {:ok, acc ++ [{String.to_integer(a), String.to_integer(b)}]}}
        _ -> {:halt, {:error, "invalid field value '#{spec}'"}}
      end
    end)
  end

  defp field?(:all, _), do: true
  defp field?(ranges, i), do: Enum.any?(ranges, fn {a, b} -> i >= a and (b == :inf or i <= b) end)

  # --format: %[']['-'][0][WIDTH][.PREC]f, with text around it
  defp num_format(nil), do: {:ok, nil}

  defp num_format(f) do
    case Regex.run(~r/^(.*?)%(')?(-)?(0)?(\d*)(?:\.(\d+))?f(.*)$/s, f) do
      [_, pre, group, left, zero, w, prec, post] ->
        {:ok, %{pre: pre, group: group == "'", left: left == "-", zero: zero == "0", width: if(w == "", do: 0, else: String.to_integer(w)), prec: if(prec == "", do: nil, else: String.to_integer(prec)), post: post}}

      _ ->
        {:error, "invalid format '#{f}', directive must be %[0]['][-][N][.][N]f"}
    end
  end

  defp num_line(line, st, ctx) do
    parts = if st.delim, do: String.split(line, st.delim), else: Regex.split(~r/(?<=\S)(?=\s)|(?<=\s)(?=\S)/, line)
    sep_mode = if st.delim, do: :delim, else: :ws

    {out, st} =
      if sep_mode == :delim do
        parts
        |> Enum.with_index(1)
        |> Enum.map_reduce(st, fn {p, i}, st -> if field?(st.fields, i), do: convert_field(p, st, ctx), else: {p, st} end)
        |> then(fn {ps, st} -> {Enum.join(ps, st.delim), st} end)
      else
        {ps, {st, _}} =
          Enum.map_reduce(parts, {st, 0}, fn p, {st, i} ->
            if String.trim(p) == "" do
              {p, {st, i}}
            else
              i = i + 1
              if field?(st.fields, i), do: convert_field(p, st, ctx) |> then(fn {v, st} -> {v, {st, i}} end), else: {p, {st, i}}
            end
          end)

        {Enum.join(ps), st}
      end

    if st.bad == :abort, do: {:abort, st}, else: {:ok, out, st}
  end

  defp convert_field(text, st, ctx) do
    case parse_number(text, st) do
      {:ok, value} ->
        {render_number(value, st), st}

      :error ->
        case st.invalid do
          "abort" -> IO.err(ctx, "numfmt: invalid number: '#{text}'"); {text, %{st | bad: :abort}}
          "fail" -> IO.err(ctx, "numfmt: invalid number: '#{text}'"); {text, %{st | bad: true}}
          "warn" -> IO.err(ctx, "numfmt: invalid number: '#{text}'"); {text, st}
          "ignore" -> {text, st}
        end
    end
  end

  defp parse_number(text, st) do
    t = text |> String.trim() |> String.replace_suffix(st.suffix, "")

    case Regex.run(~r/^([+-]?(?:\d+\.?\d*|\.\d+))([KMGTPEZYRQk]?)(i?)$/, t) do
      [_, n, unit, i] ->
        {f, _} = Float.parse(if String.starts_with?(n, ".") or String.starts_with?(n, "-.") or String.starts_with?(n, "+."), do: String.replace(n, ".", "0.", global: false), else: n)
        base =
          case {st.from, unit, i} do
            {_, "", _} -> nil
            {"si", _, ""} -> 1000
            {"iec", _, ""} -> 1024
            {"iec-i", _, "i"} -> 1024
            {"auto", _, "i"} -> 1024
            {"auto", _, ""} -> 1000
            _ -> :bad
          end

        cond do
          base == :bad -> :error
          base == nil -> {:ok, f * st.from_unit}
          true ->
            p = Enum.find_index(@units, &(&1 == String.upcase(unit))) + 1
            {:ok, f * :math.pow(base, p) * st.from_unit}
        end

      _ ->
        :error
    end
  end

  defp render_number(value, st) do
    value = value / st.to_unit

    text =
      case st.to do
        "none" ->
          prec = st.fmt && st.fmt.prec

          cond do
            prec != nil -> :erlang.float_to_binary(round_to(value, prec, st.round) / 1, decimals: prec)
            true -> value |> round_by(st.round) |> Integer.to_string()
          end

        to ->
          base = if to == "si", do: 1000, else: 1024
          scaled(value, base, if(to == "iec-i", do: "i", else: ""), st)
      end

    text = if st.fmt && st.fmt.group, do: group_digits(text), else: text
    text = text <> st.suffix

    text =
      case st.fmt do
        nil -> text
        f ->
          padded = cond do
            f.width == 0 -> text
            f.left -> String.pad_trailing(text, f.width)
            f.zero -> zero_pad(text, f.width)
            true -> String.pad_leading(text, f.width)
          end

          f.pre <> padded <> f.post
      end

    case st.padding do
      nil -> text
      n when n > 0 -> String.pad_leading(text, n)
      n -> String.pad_trailing(text, -n)
    end
  end

  defp zero_pad("-" <> rest, w), do: "-" <> String.pad_leading(rest, w - 1, "0")
  defp zero_pad(t, w), do: String.pad_leading(t, w, "0")

  defp group_digits(text) do
    case Regex.run(~r/^(-?)(\d+)(.*)$/, text) do
      [_, sign, digits, rest] -> sign <> (digits |> String.reverse() |> String.graphemes() |> Enum.chunk_every(3) |> Enum.map(&Enum.join/1) |> Enum.join(",") |> String.reverse()) <> rest
      _ -> text
    end
  end

  # As GNU: under 10 with one decimal (1.5K), else whole (15K, 150K); rounded as --round says.
  defp scaled(value, base, i, st) do
    {v, p} = Enum.reduce_while(1..length(@units), {value, 0}, fn _, {v, p} -> if abs(v) >= base, do: {:cont, {v / base, p + 1}}, else: {:halt, {v, p}} end)

    cond do
      p == 0 -> value |> round_by(st.round) |> Integer.to_string()
      abs(v) < 10 ->
        r = round_to(v, 1, st.round)

        if abs(r) >= 10 do
          if abs(r) >= base, do: "1.0" <> Enum.at(@units, p) <> i, else: "#{round(r)}" <> Enum.at(@units, p - 1) <> i
        else
          :erlang.float_to_binary(r / 1, decimals: 1) <> Enum.at(@units, p - 1) <> i
        end

      true ->
        r = round_by(v, st.round)
        if abs(r) >= base, do: "1.0" <> Enum.at(@units, p) <> i, else: "#{r}" <> Enum.at(@units, p - 1) <> i
    end
  end

  defp round_to(v, prec, mode) do
    m = :math.pow(10, prec)
    round_by(v * m, mode) / m
  end

  defp round_by(v, "up"), do: ceil(v)
  defp round_by(v, "down"), do: floor(v)
  defp round_by(v, "towards-zero"), do: trunc(v)
  defp round_by(v, "nearest"), do: round(v)
  defp round_by(v, "from-zero"), do: if(v < 0, do: -ceil(-v), else: ceil(v))


  # -- factor ----------------------------------------------------------------------------

  def factor(args, ctx) do
    {exp, args} = Enum.split_with(args, &(&1 in ["-h", "--exponents"]))
    exp = exp != []

    numbers =
      case args do
        [] ->
          case Coreutils.read(ctx, "-") do
            {:ok, d} -> String.split(d)
            _ -> []
          end

        list ->
          list
      end

    Enum.reduce(numbers, 0, fn text, status ->
      case Integer.parse(String.trim_leading(text, "+")) do
        {n, ""} when n >= 0 ->
          fs = factors(n)

          shown =
            if exp,
              do: fs |> Enum.chunk_by(& &1) |> Enum.map(fn [p | _] = g -> if length(g) > 1, do: "#{p}^#{length(g)}", else: "#{p}" end),
              else: Enum.map(fs, &Integer.to_string/1)

          IO.puts(ctx, Enum.join(["#{n}:" | shown], " "))
          status

        _ ->
          Coreutils.fail(ctx, "factor", "'#{text}' is not a valid positive integer")
      end
    end)
  end

  @doc "The prime factors of `n`, smallest first, with repeats."
  def factors(n) when n < 2, do: []

  def factors(n) do
    {fs, rest} = trial(n, 2, [])
    (fs ++ big_factors(rest)) |> Enum.sort()
  end

  # (small primes by trial division, up to 10 000)
  defp trial(1, _d, acc), do: {Enum.reverse(acc), 1}
  defp trial(n, d, acc) when d > 10_000 or d * d > n, do: if(d * d > n and n > 1, do: {Enum.reverse([n | acc]), 1}, else: {Enum.reverse(acc), n})
  defp trial(n, d, acc) when rem(n, d) == 0, do: trial(div(n, d), d, [d | acc])
  defp trial(n, 2, acc), do: trial(n, 3, acc)
  defp trial(n, d, acc), do: trial(n, d + 2, acc)

  defp big_factors(1), do: []

  defp big_factors(n) do
    if prime?(n) do
      [n]
    else
      d = rho(n, 1)
      big_factors(d) ++ big_factors(div(n, d))
    end
  end

  # Miller-Rabin: these bases are exact below 3.3 * 10^24, and very nearly so above.
  @bases [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41]
  def prime?(n) when n < 2, do: false
  def prime?(n) when n in @bases, do: true

  def prime?(n) do
    if Enum.any?(@bases, &(rem(n, &1) == 0)) do
      false
    else
      {d, s} = odd_part(n - 1, 0)
      Enum.all?(@bases, &witness?(&1, d, s, n))
    end
  end

  defp odd_part(d, s) when rem(d, 2) == 0, do: odd_part(div(d, 2), s + 1)
  defp odd_part(d, s), do: {d, s}

  defp witness?(a, d, s, n) do
    x = pow_mod(a, d, n)
    x == 1 or x == n - 1 or Enum.reduce_while(1..(s - 1)//1, x, fn _, x -> x = rem(x * x, n); if x == n - 1, do: {:halt, true}, else: {:cont, x} end) == true
  end

  defp pow_mod(b, e, m), do: :crypto.mod_pow(b, e, m) |> :binary.decode_unsigned()

  # Pollard's rho (Brent's cycle finding), c = 1, 2, ... until it splits n.
  defp rho(n, c) do
    f = fn x -> rem(x * x + c, n) end

    case rho_loop(f, 2, 2, 1, n) do
      d when d == n -> rho(n, c + 1)
      d -> d
    end
  end

  defp rho_loop(f, x, y, 1, n) do
    x = f.(x)
    y = f.(f.(y))
    rho_loop(f, x, y, Integer.gcd(abs(x - y), n), n)
  end

  defp rho_loop(_f, _x, _y, d, _n), do: d
end
