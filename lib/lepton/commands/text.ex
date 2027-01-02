defmodule Lepton.Commands.Text do
  @moduledoc "Text processing utilities."

  use Lepton.Command
  alias Lepton.Commands.Core

  # Iterate the lines of each FILE operand (or stdin).
  defp each_input(ctx, name, files, fun) do
    files = if files == [], do: ["-"], else: files

    Enum.reduce(files, 0, fn f, status ->
      case Core.open_input(ctx, f) do
        {:ok, dev, close} ->
          fun.(f, IO.lines(dev))
          close.()
          status

        {:error, msg} ->
          IO.err(ctx, "#{name}: #{msg}")
          2
      end
    end)
  end

  # Each FILE operand (or stdin) as a device, for reading bytes.
  defp each_device(ctx, name, files, fun) do
    files = if files == [], do: ["-"], else: files

    Enum.reduce(files, 0, fn f, status ->
      case Core.open_input(ctx, f) do
        {:ok, dev, close} ->
          fun.(f, dev)
          close.()
          status

        {:error, msg} ->
          IO.err(ctx, "#{name}: #{msg}")
          2
      end
    end)
  end

  defp all_lines(ctx, name, files) do
    acc = :ets.new(:lines, [:ordered_set, :private])

    status =
      each_input(ctx, name, files, fn _f, lines ->
        Enum.each(lines, fn l -> :ets.insert(acc, {:ets.info(acc, :size), l}) end)
      end)

    lines = acc |> :ets.tab2list() |> Enum.map(&elem(&1, 1))
    :ets.delete(acc)
    {lines, status}
  end

  defp chomp(l), do: String.trim_trailing(l, "\n")

  # -- grep ------------------------------------------------------------------------------

  defcmd "grep", "print lines that match patterns", usage: "grep [-ivnclrHhoqEFwa] [-A N] [-B N] [-C N] [-m N] PATTERN [FILE...]" do
    grep_cmd(args, ctx, "grep", &each_input/4)
  end

  defcmd "zgrep", "grep in gzip files (and plain ones): print lines that match patterns", usage: "zgrep [-ivnclrHhoqEFwa] [-A N] [-B N] [-C N] [-m N] PATTERN [FILE...]" do
    grep_cmd(args, ctx, "zgrep", &each_input_gz/4)
  end

  defcmd "zless", "page through gzip files (and plain ones), as less", usage: "zless FILE..." do
    case args do
      [] ->
        IO.err(ctx, "usage: zless FILE...")
        2

      files ->
        Lepton.Shell.run_string("zcat -f " <> Enum.map_join(files, " ", &Lepton.Shell.Options.quote_value/1) <> " | less",
          cwd: ctx.cwd, env: ctx.env, stdin: ctx.stdin, stdout: ctx.stdout, stderr: ctx.stderr, tty: ctx.tty, user: ctx.user)
    end
  end

  # Inputs decompressed when they're gzip (Lepton.Archive.Gzip.lines/1)
  defp each_input_gz(ctx, name, files, fun) do
    files = if files == [], do: ["-"], else: files

    Enum.reduce(files, 0, fn f, status ->
      case Core.open_input(ctx, f) do
        {:ok, dev, close} ->
          try do
            fun.(f, Lepton.Archive.Gzip.lines(fn -> Lepton.IO.read_chars(dev, 256 * 1024) end))
            status
          rescue
            e in ArgumentError ->
              IO.err(ctx, "#{name}: #{f}: #{Exception.message(e)}")
              2
          after
            close.()
          end

        {:error, msg} ->
          IO.err(ctx, "#{name}: #{msg}")
          2
      end
    end)
  end

  defp grep_cmd(args, ctx, me, each_input) do
    # (-NUM: -C NUM, as GNU grep has it)
    args = Enum.map(args, fn a -> if Regex.match?(~r/^-\d+$/, a), do: "-C" <> String.slice(a, 1..-1//1), else: a end)
    {opts, operands} = getopt(args, "ivnclrRHhoqEFwsae:A:B:C:m:")
    # -m NUM: stop reading a file after NUM matching lines (-c counts at most NUM)
    max = Lepton.Args.int(opts, "m", Lepton.Args.int(opts, "max-count", nil))
    context = Lepton.Args.int(opts, "C", Lepton.Args.int(opts, "context", 0))
    after_n = Lepton.Args.int(opts, "A", Lepton.Args.int(opts, "after-context", context))
    before_n = Lepton.Args.int(opts, "B", Lepton.Args.int(opts, "before-context", context))
    # (the last line printed, across files, for the -- between groups)
    last = :atomics.new(1, [])

    {pattern, files} =
      case {opts["e"], operands} do
        {nil, [p | f]} -> {p, f}
        {p, f} -> {p, f}
      end

    if pattern == nil do
      IO.err(ctx, "usage: #{me} [OPTION...] PATTERN [FILE...]")
      2
    else
      re = grep_regex(pattern, opts)
      recursive = opts["r"] || opts["R"]
      files = if recursive, do: expand_recursive(ctx, if(files == [], do: ["."], else: files)), else: files
      show_name = (length(files) > 1 || recursive) && !opts["h"] || opts["H"]
      matched = :counters.new(1, [])

      status =
        each_input.(ctx, me, files, fn f, lines ->
          # (context: lines before a match, kept; how many after it to print)
          contextual = (after_n > 0 or before_n > 0) and !(opts["o"] || opts["c"] || opts["l"] || opts["q"])
          prefix = fn n, sep -> (if show_name, do: magenta(ctx, f) <> sep, else: "") <> (if opts["n"], do: green(ctx, to_string(n)) <> sep, else: "") end

          # A context group starting at line n: "--" first, unless it
          # follows the last line printed (in this file).
          group = fn n, file_last ->
            if contextual and :atomics.get(last, 1) > 0 and (file_last == nil or n > file_last + 1), do: IO.puts(ctx, "--")
            :atomics.put(last, 1, 1)
          end

          {count, _, _, _} =
            lines
            |> Stream.with_index(1)
            |> Enum.reduce_while({0, [], 0, nil}, fn {line, n}, {count, before, after_left, file_last} ->
              text = chomp(line)
              hit = Regex.match?(pick(re, text), text) != (opts["v"] == true)

              cond do
                not hit and contextual and after_left > 0 ->
                  IO.puts(ctx, prefix.(n, "-") <> text)
                  {:cont, {count, [], after_left - 1, n}}

                not hit and contextual ->
                  {:cont, {count, Enum.take([{n, text} | before], before_n), 0, file_last}}

                not hit -> {:cont, {count, before, after_left, file_last}}
                max != nil and count >= max -> {:halt, {count, [], 0, file_last}}
                opts["q"] -> {:halt, {count + 1, [], 0, n}}
                opts["l"] -> {:halt, {count + 1, [], 0, n}}
                opts["c"] -> if(max != nil and count + 1 >= max, do: {:halt, {count + 1, [], 0, n}}, else: {:cont, {count + 1, [], 0, n}})
                # (a match in a binary file: said, not printed, unless -a)
                !opts["a"] and String.contains?(text, <<0>>) ->
                  IO.puts(ctx, "Binary file #{f} matches")
                  {:halt, {count + 1, [], 0, n}}

                true ->
                  before = Enum.reverse(before)

                  if contextual do
                    group.(case before do
                      [{b, _} | _] -> b
                      [] -> n
                    end, file_last)
                  end

                  for {b, t} <- before, do: IO.puts(ctx, prefix.(b, "-") <> t)

                  if opts["o"] do
                    for [m | _] <- Regex.scan(pick(re, text), text), do: IO.puts(ctx, prefix.(n, ":") <> m)
                  else
                    IO.puts(ctx, prefix.(n, ":") <> highlight(ctx, pick(re, text), text, opts["v"]))
                  end

                  # (the NUM-th match with nothing after it to print: done with this file)
                  if max != nil and count + 1 >= max and after_n == 0,
                    do: {:halt, {count + 1, [], 0, n}},
                    else: {:cont, {count + 1, [], after_n, n}}
              end
            end)

          if count > 0, do: :counters.add(matched, 1, count)
          if opts["l"] && count > 0, do: IO.puts(ctx, f)
          if opts["c"], do: IO.puts(ctx, (if show_name, do: f <> ":", else: "") <> to_string(count))
        end)

      cond do
        status == 2 && opts["s"] -> if :counters.get(matched, 1) > 0, do: 0, else: 1
        status == 2 -> 2
        :counters.get(matched, 1) > 0 -> 0
        true -> 1
      end
    end
  end

  # The pattern as a regex, twice: for text (Unicode) and for lines that
  # aren't valid UTF-8 (a binary file's), byte by byte; `pick/2` chooses.
  # A basic regex (no -E) reads as GNU grep's: \( \| \+ \? \{ the
  # operators, and ^ and $ anchors only at its ends (Lepton.Sed's).
  defp grep_regex(pattern, opts) do
    source =
      cond do
        opts["F"] -> Regex.escape(pattern)
        opts["E"] -> Lepton.Sed.from_ere(pattern)
        true -> Lepton.Sed.from_bre(pattern)
      end

    source = if opts["w"], do: "\\b(?:" <> source <> ")\\b", else: source
    flags = if opts["i"], do: "i", else: ""

    case {Regex.compile(source, flags <> "u"), Regex.compile(source, flags)} do
      {{:ok, text}, {:ok, bytes}} -> {text, bytes}
      {{:error, {why, _}}, _} -> raise ArgumentError, "invalid regular expression '#{pattern}': #{why}"
      {_, {:error, {why, _}}} -> raise ArgumentError, "invalid regular expression '#{pattern}': #{why}"
    end
  end

  defp pick({text, bytes}, line), do: if(String.valid?(line), do: text, else: bytes)

  defp highlight(ctx, re, text, invert) do
    if Lepton.Style.color?(ctx) && !invert && Lepton.TTY.tty?(ctx.stdout) do
      Regex.replace(re, text, fn m -> "\e[1;31m" <> m <> "\e[0m" end)
    else
      text
    end
  end

  defp magenta(ctx, s), do: if(Lepton.Style.color?(ctx) and Lepton.TTY.tty?(ctx.stdout), do: "\e[35m#{s}\e[0m", else: s)
  defp green(ctx, s), do: if(Lepton.Style.color?(ctx) and Lepton.TTY.tty?(ctx.stdout), do: "\e[32m#{s}\e[0m", else: s)

  defp expand_recursive(ctx, paths) do
    Enum.flat_map(paths, fn p ->
      full = Ctx.path(ctx, p)

      if File.dir?(full) do
        Path.wildcard(Path.join(full, "**/*"))
        |> Enum.filter(&File.regular?/1)
        |> Enum.reject(&String.contains?(&1, "/.git/"))
        |> Enum.map(&Path.join(p, Path.relative_to(&1, full)))
      else
        [p]
      end
    end)
  end

  # -- head / tail -------------------------------------------------------------------------

  defcmd "head", "output the first part of files", usage: "head [-n N | -c BYTES] [FILE...]" do
    {opts, files} = getopt(args, "n:c:q")
    n = Lepton.Args.int(opts, "n", Lepton.Args.int(opts, "#", 10))
    bytes = opts["c"] && Lepton.Args.int(opts, "c", 0)
    multi = length(files) > 1

    if bytes do
      each_device(ctx, "head", files, fn f, dev ->
        if multi, do: IO.puts(ctx, "==> #{f} <==")
        head_bytes(ctx, dev, bytes)
      end)
    else
      each_input(ctx, "head", files, fn f, lines ->
        if multi, do: IO.puts(ctx, "==> #{f} <==")
        lines |> Stream.take(n) |> Enum.each(&IO.write(ctx, &1))
      end)
    end
  end

  # -c: the first `n` bytes, read as bytes, not lines (binary too:
  # `head -c 16 /dev/urandom`; /dev/zero has no lines to end).
  defp head_bytes(_ctx, _dev, n) when n <= 0, do: :ok

  defp head_bytes(ctx, dev, n) do
    case IO.read_chars(dev, min(n, 65_536)) do
      :eof -> :ok
      data -> IO.write(ctx, data); head_bytes(ctx, dev, n - byte_size(data))
    end
  end

  defcmd "tail", "output the last part of files", usage: "tail [-n N | -c BYTES] [-f] [FILE...]" do
    {opts, files} = getopt(args, "n:c:fq")
    spec = Map.get(opts, "n", Map.get(opts, "#", "10"))

    if opts["c"] do
      each_device(ctx, "tail", files, fn f, dev ->
        tail_bytes(ctx, dev, opts["c"])
        if opts["f"] && f != "-", do: follow(ctx, Ctx.path(ctx, f))
      end)
    else
      tail_lines(ctx, files, spec, opts)
    end
  end

  # -c N: the last N bytes; -c +N: from the Nth byte on.
  defp tail_bytes(ctx, dev, "+" <> n) do
    skip(dev, String.to_integer(n) - 1)
    copy_dev(ctx, dev)
  end

  defp tail_bytes(ctx, dev, n) do
    n = String.to_integer(n)
    IO.write(ctx, last_bytes(dev, n, ""))
  end

  defp last_bytes(dev, n, kept) do
    case IO.read_chars(dev, 65_536) do
      :eof -> kept
      data ->
        all = kept <> data
        last_bytes(dev, n, binary_part(all, max(byte_size(all) - n, 0), min(byte_size(all), n)))
    end
  end

  defp skip(_dev, n) when n <= 0, do: :ok

  defp skip(dev, n) do
    case IO.read_chars(dev, min(n, 65_536)) do
      :eof -> :ok
      data -> skip(dev, n - byte_size(data))
    end
  end

  defp copy_dev(ctx, dev) do
    case IO.read_chars(dev, 65_536) do
      :eof -> :ok
      data -> IO.write(ctx, data); copy_dev(ctx, dev)
    end
  end

  defp tail_lines(ctx, files, spec, opts) do
    each_input(ctx, "tail", files, fn f, lines ->
      if String.starts_with?(spec, "+") do
        start = String.to_integer(String.trim_leading(spec, "+"))
        lines |> Stream.drop(start - 1) |> Enum.each(&IO.write(ctx, &1))
      else
        n = String.to_integer(spec)
        {q, _} = Enum.reduce(lines, {:queue.new(), 0}, fn l, {q, size} ->
          q = :queue.in(l, q)
          if size >= n, do: {elem(:queue.out(q), 1), size}, else: {q, size + 1}
        end)

        q |> :queue.to_list() |> Enum.each(&IO.write(ctx, &1))
      end

      if opts["f"] && f != "-", do: follow(ctx, Ctx.path(ctx, f))
    end)
  end

  defp follow(ctx, path) do
    size = case File.stat(path) do
      {:ok, s} -> s.size
      _ -> 0
    end

    follow(ctx, path, size)
  end

  defp follow(ctx, path, pos) do
    Process.sleep(500)

    case File.stat(path) do
      {:ok, %{size: size}} when size > pos ->
        {:ok, fd} = :file.open(path, [:read, :binary, :raw])
        {:ok, data} = :file.pread(fd, pos, size - pos)
        :file.close(fd)
        IO.write(ctx, data)
        follow(ctx, path, size)

      _ ->
        follow(ctx, path, pos)
    end
  end

  # -- wc / sort / uniq / cut / tr / rev / tac / nl -------------------------------------------

  # Blanks between words (as bytes: binary input splits too).
  @blanks [" ", "\t", "\n", "\r", "\v", "\f"]

  # wc -c FILE: its size, without reading it.
  defp wc_size(ctx, f, which) do
    with true <- f != "-" and Enum.filter(~w(l w c m), &which[&1]) == ["c"],
         {:ok, %{type: :regular, size: n}} when n > 0 <- File.stat(Ctx.path(ctx, f)),
         do: {:size, n},
         else: (_ -> nil)
  end

  defcmd "wc", "print newline, word, and byte counts", usage: "wc [-lwcm] [FILE...]" do
    {opts, files} = getopt(args, "lwcm")
    which = if Enum.any?(~w(l w c m), &opts[&1]), do: opts, else: %{"l" => true, "w" => true, "c" => true}

    totals =
      Enum.map(if(files == [], do: ["-"], else: files), fn f ->
        counts =
          case (wc_size(ctx, f, which) || Core.open_input(ctx, f)) do
            {:size, n} ->
              {0, 0, n, 0}

            {:ok, dev, close} ->
              c = Enum.reduce(IO.lines(dev), {0, 0, 0, 0}, fn line, {l, w, b, m} ->
                # (bytes, not text: a binary file counts too, its stray bytes as characters)
                {l + if(String.ends_with?(line, "\n"), do: 1, else: 0), w + length(:binary.split(line, @blanks, [:global, :trim_all])), b + byte_size(line), m + length(String.codepoints(line))}
              end)

              close.()
              c

            {:error, msg} ->
              IO.err(ctx, "wc: #{msg}")
              {0, 0, 0, 0}
          end

        print_wc(ctx, counts, which, if(f == "-", do: "", else: f))
        counts
      end)

    if length(totals) > 1 do
      sum = Enum.reduce(totals, {0, 0, 0, 0}, fn {a, b, c, d}, {w, x, y, z} -> {a + w, b + x, c + y, d + z} end)
      print_wc(ctx, sum, which, "total")
    end

    0
  end

  defp print_wc(ctx, {l, w, b, m}, which, name) do
    cols = for {k, v} <- [{"l", l}, {"w", w}, {"c", b}, {"m", m}], which[k], do: String.pad_leading(to_string(v), 7)
    IO.puts(ctx, String.trim_trailing(Enum.join(cols, " ") <> " " <> name))
  end

  defcmd "sort", "sort lines of text files", usage: "sort [-rnuf] [-k N] [-t SEP] [FILE...]" do
    {opts, files} = getopt(args, "rnufk:t:")
    {lines, status} = all_lines(ctx, "sort", files)
    lines = Enum.map(lines, &chomp/1)
    key = fn line -> sort_key(line, opts) end
    sorted = Enum.sort_by(lines, key)
    sorted = if opts["r"], do: Enum.reverse(sorted), else: sorted
    sorted = if opts["u"], do: Enum.uniq_by(sorted, key), else: sorted
    Enum.each(sorted, &IO.puts(ctx, &1))
    status
  end

  defp sort_key(line, opts) do
    field =
      case opts["k"] do
        nil -> line
        k ->
          n = k |> String.split(",") |> hd() |> String.to_integer()
          sep = opts["t"]
          parts = if sep, do: String.split(line, sep), else: String.split(line)
          Enum.at(parts, n - 1, "")
      end

    field = if opts["f"], do: String.downcase(field), else: field

    if opts["n"] do
      case Float.parse(String.trim(field)) do
        {f, _} -> {0, f}
        :error -> {-1, 0.0}
      end
    else
      field
    end
  end

  defcmd "uniq", "report or omit repeated lines", usage: "uniq [-cdu] [FILE]" do
    {opts, files} = getopt(args, "cdui")
    {lines, status} = all_lines(ctx, "uniq", files)
    norm = fn l -> if opts["i"], do: String.downcase(chomp(l)), else: chomp(l) end

    lines
    |> Enum.chunk_by(norm)
    |> Enum.each(fn group ->
      n = length(group)

      cond do
        opts["d"] && n < 2 -> :skip
        opts["u"] && n > 1 -> :skip
        opts["c"] -> IO.puts(ctx, String.pad_leading(to_string(n), 7) <> " " <> chomp(hd(group)))
        true -> IO.puts(ctx, chomp(hd(group)))
      end
    end)

    status
  end

  defcmd "cut", "remove sections from each line", usage: "cut -d DELIM -f FIELDS | -c CHARS [FILE...]" do
    {opts, files} = getopt(args, "d:f:c:s")
    delim = opts["d"] || "\t"

    each_input(ctx, "cut", files, fn _f, lines ->
      for line <- lines do
        text = chomp(line)

        cond do
          spec = opts["f"] ->
            if String.contains?(text, delim) || !opts["s"] do
              fields = String.split(text, delim)
              idx = ranges(spec, length(fields))
              IO.puts(ctx, idx |> Enum.map(&Enum.at(fields, &1 - 1)) |> Enum.reject(&is_nil/1) |> Enum.join(delim))
            end

          spec = opts["c"] ->
            g = String.graphemes(text)
            IO.puts(ctx, ranges(spec, length(g)) |> Enum.map_join(&Enum.at(g, &1 - 1, "")))

          true ->
            IO.puts(ctx, text)
        end
      end
    end)
  end

  defp ranges(spec, max) do
    spec
    |> String.split(",")
    |> Enum.flat_map(fn part ->
      case String.split(part, "-") do
        [n] -> [String.to_integer(n)]
        ["", b] -> Enum.to_list(1..String.to_integer(b))
        [a, ""] -> Enum.to_list(String.to_integer(a)..max(max, String.to_integer(a)))
        [a, b] -> Enum.to_list(String.to_integer(a)..String.to_integer(b))
      end
    end)
  end

  defcmd "tr", "translate or delete characters", usage: "tr [-d] SET1 [SET2]" do
    {opts, sets} = getopt(args, "ds")
    input = IO.read_all(ctx.stdin)

    out =
      case {opts["d"], sets} do
        {true, [set]} ->
          chars = expand_set(set)
          input |> String.graphemes() |> Enum.reject(&(&1 in chars)) |> Enum.join()

        {_, [a, b]} ->
          {from, to} = {expand_set(a), expand_set(b)}
          to = to ++ List.duplicate(List.last(to), max(length(from) - length(to), 0))
          map = Map.new(Enum.zip(from, to))
          translated = input |> String.graphemes() |> Enum.map_join(&Map.get(map, &1, &1))
          if opts["s"], do: Regex.replace(~r/(.)\1+/u, translated, "\\1"), else: translated

        _ ->
          input
      end

    IO.write(ctx, out)
    0
  end

  defp expand_set(set) do
    set = set |> String.replace("[:lower:]", "a-z") |> String.replace("[:upper:]", "A-Z") |> String.replace("[:digit:]", "0-9") |> String.replace("[:space:]", " \t\n")
    set = Core.unescape(set)

    Regex.scan(~r/(.)-(.)|(.)/us, set)
    |> Enum.flat_map(fn
      [_, a, b] ->
        [from] = String.to_charlist(a)
        [to] = String.to_charlist(b)
        for c <- from..to, do: <<c::utf8>>
      [_, "", "", c] -> [c]
    end)
  end

  defcmd "shuf", "write a random permutation of lines, of arguments (-e) or of numbers (-i LO-HI), as GNU shuf",
    usage: "shuf [-n COUNT] [-o FILE] [-r] [-z] [--random-source=FILE] [FILE] | shuf -e [OPTION]... [ARG...] | shuf -i LO-HI [OPTION]..." do
    Lepton.Shuf.cli(args, ctx)
  end

  defcmd "column", "lay text out in columns, or as a table (-t), as util-linux's column",
    usage: "column [-t [-s SEP] [-o STR] [-N NAMES] [-R COLS] [-H COLS] [-O COLS] [-J [-n NAME]] [-d] [-l N] [-L]] [-x] [-c WIDTH] [FILE...]" do
    Lepton.Column.cli(args, ctx)
  end

  # -- GNU coreutils' text tools (Lepton.Coreutils.Text) ---------------------------------------------

  defcmd "paste", "merge lines of files side by side, separated by tabs (-d LIST), or each file on one line (-s)",
    usage: "paste [-s] [-d LIST] [-z] [FILE...]" do
    Lepton.Coreutils.Text.paste(args, ctx)
  end

  defcmd "comm", "compare two sorted files line by line: lines only in the first, only in the second, in both",
    usage: "comm [-1] [-2] [-3] [--output-delimiter=STR] [--total] [--check-order | --nocheck-order] [-z] FILE1 FILE2" do
    Lepton.Coreutils.Text.comm(args, ctx)
  end

  defcmd "join", "join the lines of two sorted files that share a field (the first, or -1 N / -2 N)",
    usage: "join [-t CHAR] [-1 FIELD] [-2 FIELD] [-j FIELD] [-i] [-a 1|2] [-v 1|2] [-e EMPTY] [-o FORMAT|auto] [--header] [--check-order | --nocheck-order] [-z] FILE1 FILE2" do
    Lepton.Coreutils.Text.join(args, ctx)
  end

  defcmd "fold", "wrap each line at WIDTH columns (80), at a blank with -s",
    usage: "fold [-w WIDTH] [-s] [-b] [FILE...]" do
    Lepton.Coreutils.Text.fold(args, ctx)
  end

  defcmd "fmt", "fill and join lines into paragraphs of WIDTH columns (75)",
    usage: "fmt [-w WIDTH] [-s] [-u] [-c] [-t] [-p PREFIX] [FILE...]" do
    Lepton.Coreutils.Text.fmt(args, ctx)
  end

  defcmd "expand", "convert tabs to spaces (tab stops every 8 columns, or -t)",
    usage: "expand [-i] [-t N | -t LIST] [FILE...]" do
    Lepton.Coreutils.Text.expand(args, ctx)
  end

  defcmd "unexpand", "convert leading spaces to tabs (all of them with -a)",
    usage: "unexpand [-a] [--first-only] [-t N | -t LIST] [FILE...]" do
    Lepton.Coreutils.Text.unexpand(args, ctx)
  end

  defcmd "tsort", "sort pairs of words topologically: each before the words it is paired with",
    usage: "tsort [FILE]" do
    Lepton.Coreutils.Text.tsort(args, ctx)
  end

  defcmd "pr", "paginate files for printing: a header on each page, columns (-COLUMNS), line numbers (-n)",
    usage: "pr [-COLUMNS] [-a] [-m] [-d] [-t] [-n[SEP[DIGITS]]] [-h HEADER] [-l LINES] [-w WIDTH] [-o INDENT] [-s[SEP]] [-F] [FILE...]" do
    Lepton.Coreutils.Text.pr(args, ctx)
  end

  defcmd "ptx", "a permuted index: every word of the input in its context, in sorted order",
    usage: "ptx [-f] [-A] [-R] [-w WIDTH] [-g GAP] [-i IGNORE-FILE] [-o ONLY-FILE] [-W REGEXP] [FILE...]" do
    Lepton.Coreutils.Text.ptx(args, ctx)
  end

  defcmd "numfmt", "convert numbers to and from human-readable sizes (1.5K, 2.0Mi)",
    usage: "numfmt [--from=none|auto|si|iec|iec-i] [--to=none|si|iec|iec-i] [--format=FMT] [--padding=N] [--round=METHOD] [--suffix=SUF] [--field=FIELDS] [-d CHAR] [--header[=N]] [--invalid=MODE] [--from-unit=N] [--to-unit=N] [-z] [NUMBER...]" do
    Lepton.Coreutils.Text.numfmt(args, ctx)
  end

  defcmd "factor", "print the prime factors of each number",
    usage: "factor [-h] [NUMBER...]" do
    Lepton.Coreutils.Text.factor(args, ctx)
  end

  defcmd "split", "split a file into pieces: xaa, xab... of 1000 lines, or -l LINES, -b SIZE, -C SIZE, -n CHUNKS",
    usage: "split [-l LINES | -b SIZE | -C SIZE | -n CHUNKS] [-a LEN] [-d | -x] [--additional-suffix=SUF] [-e] [-t SEP] [--verbose] [FILE [PREFIX]]" do
    Lepton.Coreutils.Split.split(args, ctx)
  end

  defcmd "csplit", "split a file into pieces at the lines PATTERNs name: numbers, /REGEXP/, %REGEXP%, {N}",
    usage: "csplit [-f PREFIX] [-b FORMAT] [-n DIGITS] [-k] [-s] [-z] [--suppress-matched] FILE PATTERN..." do
    Lepton.Coreutils.Split.csplit(args, ctx)
  end

  defcmd "rev", "reverse lines characterwise", usage: "rev [FILE...]" do
    each_input(ctx, "rev", args, fn _f, lines -> Enum.each(lines, &IO.puts(ctx, &1 |> chomp() |> String.reverse())) end)
  end

  defcmd "tac", "concatenate and print files in reverse", usage: "tac [FILE...]" do
    {lines, status} = all_lines(ctx, "tac", args)
    lines |> Enum.reverse() |> Enum.each(&IO.puts(ctx, chomp(&1)))
    status
  end

  defcmd "nl", "number lines of files", usage: "nl [FILE...]" do
    each_input(ctx, "nl", args, fn _f, lines ->
      Enum.reduce(lines, 1, fn l, n ->
        if String.trim(l) == "" do
          IO.write(ctx, l)
          n
        else
          IO.write(ctx, String.pad_leading(to_string(n), 6) <> "\t" <> l)
          n + 1
        end
      end)
    end)
  end

  # -- sed (Lepton.Sed: s///, p, d, q; addresses and ranges) ------------------------------------

  defcmd "sed", "stream editor (s, y, d, p, a, i, c, q, n, N, =, r, {}; addresses and ranges)",
    usage: "sed [-n] [-i] [-E] [-e SCRIPT]... [-f FILE] [SCRIPT] [FILE...]" do
    with {:ok, opts, scripts, files} <- sed_options(args, %{}, [], ctx),
         {scripts, files} = if(scripts == [] and files != [], do: {[hd(files)], tl(files)}, else: {scripts, files}),
         :ok <- if(scripts == [], do: {:error, "usage: sed [-n] [-i] [-E] [-e SCRIPT]... [SCRIPT] [FILE...]"}, else: :ok),
         {:ok, cmds} <- Lepton.Sed.parse(Enum.join(scripts, "\n"), opts["E"] == true) do
      # (r FILE: from the working directory)
      cmds = Enum.map(cmds, fn {addr, {:r, f}} -> {addr, {:r, Ctx.path(ctx, f)}}; c -> c end)

      if opts["i"] do
        Enum.reduce(files, 0, fn f, status ->
          path = Ctx.path(ctx, f)

          case File.read(path) do
            {:ok, text} ->
              lines = String.split(text, "\n") |> then(&if(List.last(&1) == "", do: Enum.drop(&1, -1), else: &1))
              out = run_sed(lines, cmds, opts) |> Enum.map_join(&(&1 <> "\n"))
              File.write!(path, out)
              status

            {:error, r} ->
              IO.err(ctx, "sed: #{f}: #{:file.format_error(r)}")
              2
          end
        end)
      else
        each_input(ctx, "sed", files, fn _f, lines ->
          lines |> Enum.map(&chomp/1) |> run_sed(cmds, opts) |> Enum.each(&IO.puts(ctx, &1))
        end)
      end
    else
      {:error, "usage: " <> _ = msg} -> IO.err(ctx, msg); 1
      {:error, msg} -> IO.err(ctx, "sed: -e expression: #{msg}"); 1
    end
  end

  # -n -i -E/-r, -e SCRIPT (any number), -f FILE; bundled (-ne SCRIPT);
  # `{:ok, opts, scripts, operands}`.
  defp sed_options(["--" | rest], opts, scripts, _), do: {:ok, Map.delete(opts, :operands), scripts, Map.get(opts, :operands, []) ++ rest}
  defp sed_options(["-e", s | rest], opts, scripts, ctx), do: sed_options(rest, opts, scripts ++ [s], ctx)
  defp sed_options(["--expression=" <> s | rest], opts, scripts, ctx), do: sed_options(rest, opts, scripts ++ [s], ctx)

  defp sed_options(["-f", f | rest], opts, scripts, ctx) do
    case File.read(Ctx.path(ctx, f)) do
      {:ok, text} -> sed_options(rest, opts, scripts ++ [text], ctx)
      {:error, r} -> {:error, "usage: sed: couldn't read #{f}: #{:file.format_error(r)}"}
    end
  end

  defp sed_options([long | rest], opts, scripts, ctx) when long in ["--quiet", "--silent"], do: sed_options(rest, Map.put(opts, "n", true), scripts, ctx)
  defp sed_options(["--in-place" | rest], opts, scripts, ctx), do: sed_options(rest, Map.put(opts, "i", true), scripts, ctx)
  defp sed_options(["--regexp-extended" | rest], opts, scripts, ctx), do: sed_options(rest, Map.put(opts, "E", true), scripts, ctx)

  defp sed_options(["-" <> flags | rest], opts, scripts, ctx) when flags != "" do
    case flags do
      <<c, more::binary>> when c in [?n, ?i, ?E, ?r, ?s, ?u] ->
        key = %{?n => "n", ?i => "i", ?E => "E", ?r => "E", ?s => "s", ?u => "u"}[c]
        # (-i.bak: a backup suffix, not kept)
        next = if more == "" or c == ?i, do: rest, else: ["-" <> more | rest]
        sed_options(next, Map.put(opts, key, true), scripts, ctx)

      <<c, value::binary>> when c in [?e, ?f] and value != "" ->
        sed_options(["-" <> <<c>>, value | rest], opts, scripts, ctx)

      _ ->
        {:error, "usage: sed: invalid option -#{flags}"}
    end
  end

  # (options anywhere, as GNU sed takes them: sed s/a/b/ -i FILE)
  defp sed_options([], opts, scripts, _), do: {:ok, Map.delete(opts, :operands), scripts, Map.get(opts, :operands, [])}
  defp sed_options([arg | rest], opts, scripts, ctx), do: sed_options(rest, Map.update(opts, :operands, [arg], &(&1 ++ [arg])), scripts, ctx)

  defp run_sed(lines, cmds, opts) do
    total = length(lines)
    cmds = Enum.with_index(cmds)
    # (each range's state: nil, :active, or {:until, line}; 0,/RE/ starts active)
    ranges = for {{a, _}, i} <- cmds, match?({:range, {:line, 0}, {:re, _}}, unnot(a)), into: %{}, do: {i, :active}

    # (appends: a's text, printed after the line, even with -n)
    st = %{prog: List.to_tuple(cmds), rest: Enum.with_index(lines, 1), n: 0, total: total, ranges: ranges, out: [], appends: [], quiet: opts["n"] == true}
    sed_cycles(st) |> Enum.reverse()
  end

  # Each cycle: the next line through the script, then printed (unless
  # -n, d or c) with what `a` appended.
  defp sed_cycles(%{rest: []} = st), do: st.out

  defp sed_cycles(%{rest: [{line, n} | rest]} = st) do
    {action, line, st} = sed_exec(%{st | rest: rest, n: n}, 0, line)
    st = st |> sed_flush(if(action in [:print, :quit], do: line))
    if action == :quit, do: st.out, else: sed_cycles(st)
  end

  # The line (nil: none), unless -n, then the appended text.
  defp sed_flush(st, line) do
    out = if line != nil and not st.quiet, do: [line | st.out], else: st.out
    %{st | out: Enum.reduce(Enum.reverse(st.appends), out, &[&1 | &2]), appends: []}
  end

  # Command pc on the line: `{:print | :delete | :quit, line, st}` at the end.
  defp sed_exec(st, pc, line) when pc >= tuple_size(st.prog), do: {:print, line, st}

  defp sed_exec(st, pc, line) do
    {{addr, cmd}, i} = elem(st.prog, pc)
    {hit, state} = sed_match(addr, line, st.n, st.total, Map.get(st.ranges, i))
    st = %{st | ranges: Map.put(st.ranges, i, state)}
    next = pc + 1

    case {hit, cmd} do
      # (ADDR{ that doesn't select: on after its })
      {false, {:block, close}} ->
        sed_exec(st, close + 1, line)

      {false, _} ->
        sed_exec(st, next, line)

      {true, {:s, re, parts, which, p}} ->
        {new, replaced} = Lepton.Sed.substitute(line, re, parts, which)
        st = if p and replaced, do: %{st | out: [new | st.out]}, else: st
        sed_exec(st, next, new)

      {true, {:y, map}} ->
        sed_exec(st, next, Lepton.Sed.translate(line, map))

      {true, {:a, text}} ->
        sed_exec(%{st | appends: [text | st.appends]}, next, line)

      {true, {:r, path}} ->
        case File.read(path) do
          {:ok, ""} -> sed_exec(st, next, line)
          {:ok, text} -> sed_exec(%{st | appends: [String.replace_suffix(text, "\n", "") | st.appends]}, next, line)
          {:error, _} -> sed_exec(st, next, line)
        end

      {true, {:i, text}} ->
        sed_exec(%{st | out: [text | st.out]}, next, line)

      # (over a range, its text once, at the end; with !, for each line)
      {true, {:c, text}} ->
        last = not match?({:range, _, _}, addr) or state == nil
        {:delete, line, if(last, do: %{st | out: [text | st.out]}, else: st)}

      {true, :d} ->
        {:delete, line, st}

      {true, :p} ->
        sed_exec(%{st | out: [line | st.out]}, next, line)

      {true, :=} ->
        sed_exec(%{st | out: [Integer.to_string(st.n) | st.out]}, next, line)

      {true, :q} ->
        {:quit, line, st}

      # n: print the line (unless -n), the next one in its place; N: the
      # next one added to it after a newline. With no next line, as GNU
      # sed: printed, and the end.
      {true, :n} ->
        case st.rest do
          [] -> {:quit, line, st}
          [{l, n} | rest] -> sed_exec(%{sed_flush(st, line) | rest: rest, n: n}, next, l)
        end

      {true, :N} ->
        case st.rest do
          [] -> {:quit, line, st}
          [{l, n} | rest] -> sed_exec(%{st | rest: rest, n: n}, next, line <> "\n" <> l)
        end

      {true, _} ->
        sed_exec(st, next, line)
    end
  end

  defp unnot({:not, a}), do: a
  defp unnot(a), do: a

  # Does the address select line n? {hit?, the range's new state}.
  defp sed_match(nil, _, _, _, _), do: {true, nil}

  defp sed_match({:not, a}, line, n, total, state) do
    {hit, state} = sed_match(a, line, n, total, state)
    {not hit, state}
  end

  defp sed_match({:one, a}, line, n, total, _), do: {sed_at?(a, line, n, total), nil}

  # A range: from a line ADDR1 selects, to (and including) the next one
  # ADDR2 selects (a line number at or before the start: just that line).
  defp sed_match({:range, a, b}, line, n, total, nil) do
    if sed_at?(a, line, n, total) do
      case b do
        {:plus, 0} -> {true, nil}
        {:plus, m} -> {true, {:until, n + m}}
        {:line, e} when e <= n -> {true, nil}
        :last when n == total -> {true, nil}
        _ -> {true, :active}
      end
    else
      {false, nil}
    end
  end

  defp sed_match({:range, _, _}, _, n, _, {:until, e}), do: {true, if(n >= e, do: nil, else: {:until, e})}
  defp sed_match({:range, _, b}, line, n, total, :active), do: {true, if(sed_at?(b, line, n, total) or match?({:line, e} when e < n, b), do: nil, else: :active)}

  defp sed_at?(:last, _, n, total), do: n == total
  defp sed_at?({:line, l}, _, n, _), do: l == n
  defp sed_at?({:re, re}, line, _, _), do: Regex.match?(Lepton.Sed.for_line(re, line), line)

  # -- awk (Lepton.Awk) ---------------------------------------------------------------------------

  defcmd "awk", "pattern scanning and processing language",
    usage: "awk [-F SEP] [-v VAR=VALUE] 'PROGRAM' | -f FILE [FILE | VAR=VALUE ...]" do
    Lepton.Awk.main(args, ctx)
  end

  # -- diff ---------------------------------------------------------------------------------

  defcmd "diff", "compare files line by line (unified format)", usage: "diff [-u] FILE1 FILE2" do
    {_opts, files} = getopt(args, "uN")

    case files do
      [a, b] ->
        with {:ok, ta} <- File.read(Ctx.path(ctx, a)), {:ok, tb} <- File.read(Ctx.path(ctx, b)) do
          case Lepton.Diff.unified(ta, tb, a, b) do
            "" -> 0
            text ->
              IO.write(ctx, Lepton.Diff.colorize(text, Lepton.Style.color?(ctx) and Lepton.TTY.tty?(ctx.stdout)))
              1
          end
        else
          {:error, r} ->
            IO.err(ctx, "diff: #{:file.format_error(r)}")
            2
        end

      _ ->
        IO.err(ctx, "usage: diff FILE1 FILE2")
        2
    end
  end

  # -- xargs ---------------------------------------------------------------------------------

  defcmd "xargs", "build and execute command lines from standard input", usage: "xargs [-0] [-n N] [-I STR] [CMD [ARG...]]" do
    {opts, cmd} = getopt(args, "0n:I:")
    cmd = if cmd == [], do: ["echo"], else: cmd
    text = IO.read_all(ctx.stdin)

    # -0: items end in NULs (find -print0), names kept whole whatever is in
    # them; -I: one item a line; else, as GNU xargs, blanks between items
    # and quotes or a backslash to keep one together.
    items =
      cond do
        # (getopt reads -0 as a number, as for head -5)
        opts["0"] || opts["#"] == "0" -> String.split(text, <<0>>, trim: true)
        opts["I"] -> text |> String.split("\n", trim: true) |> Enum.map(&String.trim_leading/1) |> Enum.reject(&(&1 == ""))
        true -> xargs_words(text)
      end

    # (-I runs the command once an item, as GNU xargs does)
    n = if opts["I"], do: 1, else: Lepton.Args.int(opts, "n", 5000)

    items
    |> Enum.chunk_every(max(n, 1))
    |> Enum.reduce(0, fn chunk, status ->
      argv =
        case opts["I"] do
          nil -> cmd ++ chunk
          marker -> Enum.map(cmd, &String.replace(&1, marker, Enum.join(chunk, " ")))
        end

      [name | rest] = argv
      shell = %Lepton.Shell{ctx: ctx}
      max(status, Lepton.Shell.Exec.exec(name, rest, shell))
    end)
  end

  @doc false
  # xargs's items without -0: blanks and newlines between them; 'single' or
  # "double" quotes, or a backslash, put blanks (and the other quote) in one.
  def xargs_words(text), do: xargs_words(text, [], nil, false)

  defp xargs_words(<<>>, acc, cur, _q), do: Enum.reverse(if(cur, do: [cur | acc], else: acc))
  defp xargs_words(<<"\\", c::utf8, rest::binary>>, acc, cur, false), do: xargs_words(rest, acc, (cur || "") <> <<c::utf8>>, false)
  defp xargs_words(<<q, rest::binary>>, acc, cur, false) when q in [?', ?"], do: xargs_words(rest, acc, cur || "", q)
  defp xargs_words(<<q, rest::binary>>, acc, cur, q), do: xargs_words(rest, acc, cur, false)
  defp xargs_words(<<c::utf8, rest::binary>>, acc, cur, q) when q != false, do: xargs_words(rest, acc, cur <> <<c::utf8>>, q)
  defp xargs_words(<<c, rest::binary>>, acc, cur, false) when c in [?\s, ?\t, ?\n, ?\r], do: xargs_words(rest, if(cur, do: [cur | acc], else: acc), nil, false)
  defp xargs_words(<<c::utf8, rest::binary>>, acc, cur, false), do: xargs_words(rest, acc, (cur || "") <> <<c::utf8>>, false)

  # -- checksums / encodings ---------------------------------------------------------------------

  @sum_usage "[-b | -t] [--tag] [-z] [FILE...] | -c [--quiet] [--status] [--strict] [-w] [--ignore-missing] [FILE...]"

  defcmd "md5sum", "print or check (-c) MD5 checksums", usage: "md5sum " <> @sum_usage, do: Lepton.Coreutils.Sums.digest(args, ctx, "md5sum", :md5)
  defcmd "sha1sum", "print or check (-c) SHA-1 checksums", usage: "sha1sum " <> @sum_usage, do: Lepton.Coreutils.Sums.digest(args, ctx, "sha1sum", :sha)
  defcmd "sha224sum", "print or check (-c) SHA-224 checksums", usage: "sha224sum " <> @sum_usage, do: Lepton.Coreutils.Sums.digest(args, ctx, "sha224sum", :sha224)
  defcmd "sha256sum", "print or check (-c) SHA-256 checksums", usage: "sha256sum " <> @sum_usage, do: Lepton.Coreutils.Sums.digest(args, ctx, "sha256sum", :sha256)
  defcmd "sha384sum", "print or check (-c) SHA-384 checksums", usage: "sha384sum " <> @sum_usage, do: Lepton.Coreutils.Sums.digest(args, ctx, "sha384sum", :sha384)
  defcmd "sha512sum", "print or check (-c) SHA-512 checksums", usage: "sha512sum " <> @sum_usage, do: Lepton.Coreutils.Sums.digest(args, ctx, "sha512sum", :sha512)

  defcmd "b2sum", "print or check (-c) BLAKE2b checksums (512 bits, or -l BITS)",
    usage: "b2sum [-l BITS] " <> @sum_usage do
    Lepton.Coreutils.Sums.digest(args, ctx, "b2sum", :blake2b)
  end

  defcmd "cksum", "print CRC checksums and byte counts (POSIX), or any digest with -a",
    usage: "cksum [-a crc|crc32b|sysv|bsd|md5|sha1|sha224|sha256|sha384|sha512|blake2b] [-l BITS] [--untagged] [--base64] [--raw] [-c] [FILE...]" do
    Lepton.Coreutils.Sums.cksum(args, ctx)
  end

  defcmd "sum", "print a 16-bit checksum and block count of each file (BSD, or System V with -s)",
    usage: "sum [-r | -s] [FILE...]" do
    Lepton.Coreutils.Sums.sum(args, ctx)
  end

  # (a piece at a time: a file may be larger than memory)
  defp digest_of(ctx, "-", algo), do: {:ok, digest_loop(:crypto.hash_init(algo), fn -> IO.read_chars(ctx.stdin, 65_536) end)}

  defp digest_of(ctx, file, algo) do
    path = Ctx.path(ctx, file)

    with :ok <- if(File.dir?(path), do: {:error, :eisdir}, else: Lepton.Users.check_read(ctx, path)),
         {:ok, fd} <- :file.open(String.to_charlist(path), [:read, :raw, :binary]) do
      try do
        {:ok, digest_loop(:crypto.hash_init(algo), fn -> read_piece(fd) end)}
      catch
        {:error, _} = e -> e
      after
        :file.close(fd)
      end
    end
  end

  defp read_piece(fd) do
    case :file.read(fd, 1_048_576) do
      {:ok, data} -> data
      :eof -> :eof
      {:error, _} = e -> throw(e)
    end
  end

  defp digest_loop(hash, read) do
    case read.() do
      data when is_binary(data) -> digest_loop(:crypto.hash_update(hash, data), read)
      _ -> :crypto.hash_final(hash)
    end
  end

  defcmd "gpg", "OpenPGP encryption and signing, as GnuPG: keys (make, list, import, export), encrypt, decrypt, sign, verify",
    usage: "gpg [-e -r NAME | -c | -s | --clearsign | -b | -d | --verify | -k | -K | --import | --export | --quick-gen-key UID ...] [-a] [-o FILE] [FILE...]",
    aliases: ["gpg2"] do
    Lepton.PGP.CLI.run(args, ctx)
  end

  defcmd "cloc", "count lines of code: blank, comment and code lines by language, as cloc counts them",
    usage: "cloc [--by-file] [--json | --csv | --md] [--include-lang=L,...] [--exclude-dir=D,...] [--vcs=git] [-q] PATH..." do
    Lepton.Cloc.cli(args, ctx)
  end

  defcmd "tar", "create, list and extract tar archives, compressed too (.tar.gz, .tar.bz2, .tar.xz, .tar.zst), as GNU tar",
    usage: "tar -c|-x|-t [-v] [-z | -j | -J | --zstd] [-a] [-k] [-O] [-f ARCHIVE] [-C DIR] [--strip-components=N] [--exclude=PATTERN] [FILE...]" do
    Lepton.Archive.Tar.cli(args, ctx)
  end

  defcmd "unzip", "list, test and extract .zip archives, as Info-ZIP's unzip",
    usage: "unzip [-l | -v | -t | -p | -Z1] [-o | -n] [-q] [-j] [-d DIR] ZIPFILE [MEMBER...] [-x MEMBER...]" do
    Lepton.Archive.Zip.cli(args, ctx)
  end

  defcmd "fzf", "a fuzzy finder: choose lines (or files) by typing parts of them, as fzf",
    help: false, usage: "fzf [-m] [-q QUERY] [-e] [-i | +i] [--reverse] [--prompt STR] [--header STR] [--tac] [--no-sort] [-1] [-0] [--print-query] [-f QUERY]" do
    Lepton.Fzf.cli(args, ctx)
  end

  @shasum_algos %{"1" => :sha, "224" => :sha224, "256" => :sha256, "384" => :sha384, "512" => :sha512, "512224" => :sha512_224, "512256" => :sha512_256}

  defcmd "shasum", "print or check SHA checksums (SHA-1, -224, -256, -384, -512, -512/224, -512/256), as macOS's shasum",
    usage: "shasum [-a 1|224|256|384|512|512224|512256] [-b | -t] [--tag] [-c [-s] [-q] [-w]] [FILE...]" do
    case shasum_opts(args, %{algo: "1", mode: " ", tag: false, check: false, status: false, quiet: false, warn: false, files: []}) do
      {:error, msg} ->
        IO.err(ctx, "shasum: " <> msg)
        2

      %{check: true} = o ->
        shasum_check(ctx, o)

      o ->
        files = if o.files == [], do: ["-"], else: o.files
        algo = @shasum_algos[o.algo]

        Enum.reduce(files, 0, fn f, status ->
          case digest_of(ctx, f, algo) do
            {:ok, hash} ->
              hex = Base.encode16(hash, case: :lower)
              IO.puts(ctx, if(o.tag, do: "#{shasum_tag(o.algo)} (#{f}) = #{hex}", else: hex <> " " <> o.mode <> f))
              status

            {:error, r} ->
              IO.err(ctx, "shasum: #{f}: #{:file.format_error(r)}")
              1
          end
        end)
    end
  end

  defp shasum_opts([a, alg | rest], o) when a in ["-a", "--algorithm"] do
    if Map.has_key?(@shasum_algos, alg), do: shasum_opts(rest, %{o | algo: alg}), else: {:error, "unrecognized algorithm #{alg} (1, 224, 256, 384, 512, 512224 or 512256)"}
  end

  defp shasum_opts(["-a" <> alg | rest], o) when alg != "", do: shasum_opts(["-a", alg | rest], o)
  defp shasum_opts([b | rest], o) when b in ["-b", "--binary"], do: shasum_opts(rest, %{o | mode: "*"})
  defp shasum_opts([t | rest], o) when t in ["-t", "--text", "-U", "--UNIVERSAL"], do: shasum_opts(rest, %{o | mode: " "})
  defp shasum_opts(["--tag" | rest], o), do: shasum_opts(rest, %{o | tag: true})
  defp shasum_opts([c | rest], o) when c in ["-c", "--check"], do: shasum_opts(rest, %{o | check: true})
  defp shasum_opts([s | rest], o) when s in ["-s", "--status"], do: shasum_opts(rest, %{o | status: true})
  defp shasum_opts([q | rest], o) when q in ["-q", "--quiet"], do: shasum_opts(rest, %{o | quiet: true})
  defp shasum_opts([w | rest], o) when w in ["-w", "--warn"], do: shasum_opts(rest, %{o | warn: true})
  defp shasum_opts(["--" | rest], o), do: %{o | files: o.files ++ rest}
  defp shasum_opts(["-" | rest], o), do: shasum_opts(rest, %{o | files: o.files ++ ["-"]})
  defp shasum_opts(["-" <> _ = flag | _], _o), do: {:error, "unknown option #{flag}"}
  defp shasum_opts([f | rest], o), do: shasum_opts(rest, %{o | files: o.files ++ [f]})
  defp shasum_opts([], o), do: o

  defp shasum_read(ctx, "-"), do: {:ok, IO.read_all(ctx.stdin)}
  defp shasum_read(ctx, f), do: File.read(Ctx.path(ctx, f))

  defp shasum_tag("1"), do: "SHA1"
  defp shasum_tag("512224"), do: "SHA512/224"
  defp shasum_tag("512256"), do: "SHA512/256"
  defp shasum_tag(n), do: "SHA" <> n

  # -c: lines "HASH  FILE" (" *FILE": binary), or "SHA256 (FILE) = HASH";
  # the algorithm from the hash's length (or the tag), as shasum does.
  defp shasum_check(ctx, o) do
    lists = if o.files == [], do: ["-"], else: o.files

    results =
      for list <- lists, line <- shasum_lines(ctx, list) do
        case shasum_parse(line) do
          {:ok, algo, hex, file} ->
            ok =
              case digest_of(ctx, file, algo) do
                {:ok, hash} -> Base.encode16(hash, case: :lower) == String.downcase(hex)
                {:error, _} -> :missing
              end

            case ok do
              true -> if !o.status and !o.quiet, do: IO.puts(ctx, "#{file}: OK")
              false -> if !o.status, do: IO.puts(ctx, "#{file}: FAILED")
              :missing -> if !o.status, do: IO.puts(ctx, "#{file}: FAILED open or read")
            end

            ok

          :error ->
            if o.warn, do: IO.err(ctx, "shasum: #{list}: improperly formatted SHA checksum line")
            :bad
        end
      end

    failed = Enum.count(results, &(&1 in [false, :missing]))
    if failed > 0 and !o.status, do: IO.err(ctx, "shasum: WARNING: #{failed} computed checksum#{if failed == 1, do: "", else: "s"} did NOT match")
    cond do
      results == [] or Enum.all?(results, &(&1 == :bad)) -> IO.err(ctx, "shasum: no properly formatted SHA checksum lines found"); 1
      failed > 0 -> 1
      true -> 0
    end
  end

  defp shasum_lines(ctx, list) do
    case shasum_read(ctx, list) do
      {:ok, text} -> text |> String.split(~r/\r?\n/) |> Enum.reject(&(String.trim(&1) == "" or String.starts_with?(&1, "#")))
      {:error, r} -> IO.err(ctx, "shasum: #{list}: #{:file.format_error(r)}"); []
    end
  end

  @doc false
  def shasum_parse(line) do
    by_len = %{40 => :sha, 56 => :sha224, 64 => :sha256, 96 => :sha384, 128 => :sha512}

    cond do
      m = Regex.run(~r/^SHA(1|224|256|384|512|512\/224|512\/256) \((.+)\) = ([0-9a-fA-F]+)$/, line, capture: :all_but_first) ->
        [alg, file, hex] = m
        {:ok, @shasum_algos[String.replace(alg, "/", "")], hex, file}

      m = Regex.run(~r/^([0-9a-fA-F]+) [ *?^U]?(.+)$/, line, capture: :all_but_first) ->
        [hex, file] = m
        case by_len[byte_size(hex)] do
          nil -> :error
          algo -> {:ok, algo, hex, file}
        end

      true ->
        :error
    end
  end

  defcmd "base64", "encode or decode (-d) base64", usage: "base64 [-d] [-i] [-w COLS] [FILE]" do
    Lepton.Coreutils.Sums.encode(args, ctx, "base64", :base64)
  end

  defcmd "base32", "encode or decode (-d) base32", usage: "base32 [-d] [-i] [-w COLS] [FILE]" do
    Lepton.Coreutils.Sums.encode(args, ctx, "base32", :base32)
  end

  defcmd "basenc", "encode or decode (-d) data: base64, base64url, base32, base32hex, base16, base2, z85",
    usage: "basenc --base64|--base64url|--base32|--base32hex|--base16|--base2msbf|--base2lsbf|--z85 [-d] [-i] [-w COLS] [FILE]" do
    Lepton.Coreutils.Sums.encode(args, ctx, "basenc", nil)
  end

  defcmd "strings", "print printable character sequences in files", usage: "strings [FILE...]" do
    each_input(ctx, "strings", args, fn _f, lines ->
      data = Enum.join(lines)
      for [s] <- Regex.scan(~r/[\x20-\x7e]{4,}/, data), do: IO.puts(ctx, s)
    end)
  end

  # -- gzip, gunzip, zcat (Lepton.Archive.Gzip) ------------------------------------------------

  defcmd "gzip", "compress files (FILE becomes FILE.gz), or decompress them with -d, as GNU gzip",
    usage: "gzip [-cdfklnNqrtv1-9] [-S SUF] [FILE...]" do
    gzip_cmd(:compress, args, ctx, "gzip")
  end

  defcmd "gunzip", "decompress gzip files (FILE.gz becomes FILE), as GNU gunzip",
    usage: "gunzip [-cfklNqrtv] [-S SUF] [FILE...]" do
    gzip_cmd(:decompress, args, ctx, "gunzip")
  end

  defcmd "zcat", "decompress gzip files to standard output (gunzip -c)", usage: "zcat [-f] [FILE...]" do
    gzip_cmd(:cat, args, ctx, "zcat")
  end

  defp gzip_cmd(mode, args, ctx, me) do
    {o, files} = Lepton.Args.getopt(args, "cdfklnNqrtvS:123456789")
    o = Map.new(o, fn {k, v} -> {Map.get(%{"stdout" => "c", "to-stdout" => "c", "decompress" => "d", "uncompress" => "d", "force" => "f", "keep" => "k", "list" => "l", "quiet" => "q", "recursive" => "r", "test" => "t", "verbose" => "v", "best" => "9", "fast" => "1", "suffix" => "S", "no-name" => "n", "name" => "N"}, k, k), v} end)
    level = Enum.find_value(9..1//-1, fn n -> o[Integer.to_string(n)] && n end) || (o["#"] && String.to_integer(o["#"])) || 6
    mode = cond do
      mode == :compress and o["d"] -> :decompress
      true -> mode
    end
    mode = if mode == :decompress and o["c"], do: :cat, else: mode
    # (gzip -c FILE: compressed to standard output, FILE kept)
    mode = if mode == :compress and o["c"], do: :compress_out, else: mode
    suffix = o["S"] || ".gz"
    opts = %{level: min(max(level, 1), 9), force: o["f"] == true, keep: o["k"] == true, verbose: o["v"] == true, quiet: o["q"] == true,
             name: o["n"] != true, restore_name: o["N"] == true, suffix: suffix, me: me}

    cond do
      o["l"] -> gzip_list(files, ctx)
      o["t"] -> gzip_each(files, ctx, opts, &gzip_test/3)
      files in [[], ["-"]] -> gzip_stdio(mode, ctx, opts)
      true -> files |> gzip_expand(o["r"] == true, ctx, opts) |> then(&gzip_each(&1, ctx, opts, fn f, ctx, opts -> gzip_one(mode, f, ctx, opts) end))
    end
  end

  defp gzip_each(files, ctx, opts, fun) do
    files |> Enum.map(&fun.(&1, ctx, opts)) |> Enum.max(fn -> 0 end) |> then(&if(&1 == 2 and opts.quiet, do: 2, else: &1))
  end

  # -r: the files in the folders named, and below
  defp gzip_expand(files, recursive, ctx, opts) do
    Enum.flat_map(files, fn f ->
      path = Lepton.Ctx.path(ctx, f)

      cond do
        not File.dir?(path) -> [f]
        # (named as under the folder given)
        recursive -> Path.wildcard(Path.join(path, "**/*"), match_dot: true) |> Enum.reject(&File.dir?/1) |> Enum.map(&Path.join(f, Path.relative_to(&1, path)))
        true -> IO.err(ctx, "#{opts.me}: #{f} is a directory -- ignored") && []
      end
    end)
  end

  # standard input to standard output
  defp gzip_stdio(mode, ctx, opts) do
    read = fn -> Lepton.IO.read_chars(ctx.stdin, 256 * 1024) end
    write = fn d -> Lepton.IO.write(ctx.stdout, d) end

    case mode do
      :compress ->
        Lepton.Archive.Gzip.compress(read, write, level: opts.level)
        0

      _ ->
        gzip_result(Lepton.Archive.Gzip.decompress(read, write), "stdin", ctx, opts)
    end
  end

  defp gzip_one(mode, f, ctx, opts) do
    path = Lepton.Ctx.path(ctx, f)

    case File.stat(path) do
      {:error, why} ->
        IO.err(ctx, "#{opts.me}: #{f}: #{:file.format_error(why)}")
        1

      {:ok, stat} ->
        case mode do
          :compress -> gzip_compress(f, path, stat, ctx, opts)
          :decompress -> gzip_decompress(f, path, stat, ctx, opts)
          :cat -> gzip_cat(f, path, ctx, opts)
          :compress_out -> gzip_compress_out(path, stat, ctx, opts)
        end
    end
  end

  defp gzip_compress(f, path, stat, ctx, opts) do
    out = path <> opts.suffix

    cond do
      String.ends_with?(path, opts.suffix) and not opts.force ->
        unless opts.quiet, do: IO.err(ctx, "#{opts.me}: #{f} already has #{opts.suffix} suffix -- unchanged")
        2

      File.exists?(out) and not opts.force ->
        IO.err(ctx, "#{opts.me}: #{f <> opts.suffix} already exists; not overwritten (-f overwrites)")
        2

      true ->
        mtime = mtime_unix(stat)

        result =
          with_files(path, out, ctx, fn read, write ->
            Lepton.Archive.Gzip.compress(read, write, level: opts.level, name: if(opts.name, do: Path.basename(path)), mtime: if(opts.name, do: mtime, else: 0))
          end)

        case result do
          {:ok, {inb, outb}} ->
            finish_file(path, out, stat, opts)
            if opts.verbose, do: IO.err(ctx, "#{f}:\t#{ratio(inb, outb)} -- #{if opts.keep, do: "created", else: "replaced with"} #{f <> opts.suffix}")
            0

          {:error, msg} ->
            IO.err(ctx, "#{opts.me}: #{f}: #{msg}")
            1
        end
    end
  end

  defp gzip_decompress(f, path, stat, ctx, opts) do
    case gunzip_name(path, opts.suffix) do
      nil ->
        unless opts.quiet, do: IO.err(ctx, "#{opts.me}: #{f}: unknown suffix -- ignored")
        2

      plain ->
        plain = if opts.restore_name, do: header_name(path) || plain, else: plain

        if File.exists?(plain) and not opts.force do
          IO.err(ctx, "#{opts.me}: #{Path.relative_to(plain, ctx.cwd)} already exists; not overwritten (-f overwrites)")
          2
        else
          case with_files(path, plain, ctx, fn read, write -> Lepton.Archive.Gzip.decompress(read, write) end) do
            {:ok, {:ok, n}} ->
              finish_file(path, plain, stat, opts)
              if opts.verbose, do: IO.err(ctx, "#{f}:\t#{ratio(n, stat.size)} -- #{if opts.keep, do: "created", else: "replaced with"} #{Path.relative_to(plain, ctx.cwd)}")
              0

            {:ok, error} ->
              File.rm(plain)
              gzip_result(error, f, ctx, opts)

            {:error, msg} ->
              IO.err(ctx, "#{opts.me}: #{f}: #{msg}")
              1
          end
        end
    end
  end

  defp gzip_compress_out(path, stat, ctx, opts) do
    {:ok, dev} = File.open(path, [:read, :binary])

    try do
      Lepton.Archive.Gzip.compress(Lepton.Archive.Gzip.reader(dev), &Lepton.IO.write(ctx.stdout, &1),
        level: opts.level, name: if(opts.name, do: Path.basename(path)), mtime: if(opts.name, do: mtime_unix(stat), else: 0))

      0
    after
      File.close(dev)
    end
  end

  defp gzip_cat(f, path, ctx, opts) do
    {:ok, dev} = File.open(path, [:read, :binary])

    try do
      if opts.force do
        # (-f: a file that isn't gzip is copied as it is, as GNU zcat -f)
        try do
          Lepton.Archive.Gzip.reader(dev) |> Lepton.Archive.Gzip.chunks() |> Enum.each(&Lepton.IO.write(ctx.stdout, &1))
          0
        rescue
          e in ArgumentError -> IO.err(ctx, "#{opts.me}: #{f}: #{Exception.message(e)}") && 1
        end
      else
        gzip_result(Lepton.Archive.Gzip.decompress(Lepton.Archive.Gzip.reader(dev), &Lepton.IO.write(ctx.stdout, &1)), f, ctx, opts)
      end
    after
      File.close(dev)
    end
  end

  defp gzip_test(f, ctx, opts) do
    {:ok, dev} = File.open(Lepton.Ctx.path(ctx, f), [:read, :binary])

    try do
      case gzip_result(Lepton.Archive.Gzip.decompress(Lepton.Archive.Gzip.reader(dev), fn _ -> :ok end), f, ctx, opts) do
        0 -> if(opts.verbose, do: IO.err(ctx, "#{f}:\tOK")) && 0
        s -> s
      end
    after
      File.close(dev)
    end
  end

  defp gzip_result({:ok, _}, _f, _ctx, _opts), do: 0
  defp gzip_result({:error, :not_gzip}, f, ctx, opts), do: IO.err(ctx, "#{opts.me}: #{f}: not in gzip format") && 1
  defp gzip_result({:error, :truncated}, f, ctx, opts), do: IO.err(ctx, "#{opts.me}: #{f}: unexpected end of file") && 1
  defp gzip_result({:error, _}, f, ctx, opts), do: IO.err(ctx, "#{opts.me}: #{f}: invalid compressed data--format violated") && 1

  # Read `from`, write `to` (made as the user's; a partial one is removed on failure).
  defp with_files(from, to, ctx, fun) do
    with :ok <- Lepton.Users.check_write(ctx, to),
         {:ok, src} <- File.open(from, [:read, :binary]) do
      result =
        Lepton.Users.own_new(ctx, to, fn ->
          {:ok, dst} = File.open(to, [:write, :binary])

          try do
            fun.(Lepton.Archive.Gzip.reader(src), &Elixir.IO.binwrite(dst, &1))
          after
            File.close(dst)
          end
        end)

      File.close(src)
      {:ok, result}
    else
      {:error, why} when is_atom(why) -> {:error, :file.format_error(why) |> to_string()}
      {:error, why} -> {:error, to_string(why)}
    end
  end

  # The new file gets the old one's mode and time; the old one goes (-k keeps it).
  defp finish_file(from, to, stat, opts) do
    File.chmod(to, Bitwise.band(stat.mode, 0o7777))
    File.touch(to, stat.mtime)
    unless opts.keep, do: File.rm(from)
  end

  defp gunzip_name(path, suffix) do
    cond do
      String.ends_with?(path, suffix) and path != suffix -> String.replace_suffix(path, suffix, "")
      String.ends_with?(path, ".tgz") -> String.replace_suffix(path, ".tgz", ".tar")
      String.ends_with?(path, [".gz", "-gz", ".z", "-z", "_z"]) -> Regex.replace(~r/(\.gz|-gz|\.z|-z|_z)$/, path, "")
      true -> nil
    end
  end

  defp header_name(path) do
    case Lepton.Archive.Gzip.info(path) do
      {:ok, %{name: name}} when is_binary(name) and name != "" -> Path.join(Path.dirname(path), Path.basename(name))
      _ -> nil
    end
  end

  defp mtime_unix(stat) do
    case NaiveDateTime.from_erl(stat.mtime) do
      {:ok, ndt} -> ndt |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_unix()
      _ -> 0
    end
  end

  defp ratio(_big, 0), do: "0.0%"
  defp ratio(0, _small), do: "0.0%"
  defp ratio(big, small), do: :io_lib.format("~.1f%", [100 * (1 - small / big)]) |> to_string()

  # gzip -l
  defp gzip_list(files, ctx) do
    IO.puts(ctx, "  compressed  uncompressed  ratio uncompressed_name")

    rows =
      for f <- files do
        case Lepton.Archive.Gzip.info(Lepton.Ctx.path(ctx, f)) do
          {:ok, i} ->
            IO.puts(ctx, "#{String.pad_leading(Integer.to_string(i.compressed), 12)}  #{String.pad_leading(Integer.to_string(i.uncompressed), 12)} #{String.pad_leading(ratio(i.uncompressed, i.compressed), 6)} #{gunzip_name(f, ".gz") || f}")
            {i.compressed, i.uncompressed, 0}

          {:error, _} ->
            IO.err(ctx, "gzip: #{f}: not in gzip format")
            {0, 0, 1}
        end
      end

    if length(files) > 1 do
      {c, u} = Enum.reduce(rows, {0, 0}, fn {c, u, _}, {a, b} -> {a + c, b + u} end)
      IO.puts(ctx, "#{String.pad_leading(Integer.to_string(c), 12)}  #{String.pad_leading(Integer.to_string(u), 12)} #{String.pad_leading(ratio(u, c), 6)} (totals)")
    end

    rows |> Enum.map(&elem(&1, 2)) |> Enum.max(fn -> 0 end)
  end

  defcmd "hexdump", "display file contents in hexadecimal", usage: "hexdump [FILE]", aliases: ["xxd"] do
    data = case args do
      [f | _] -> File.read!(Ctx.path(ctx, f))
      [] -> IO.read_all(ctx.stdin)
    end

    for {chunk, i} <- data |> :binary.bin_to_list() |> Enum.chunk_every(16) |> Enum.with_index() do
      hex = chunk |> Enum.map(&(&1 |> Integer.to_string(16) |> String.pad_leading(2, "0") |> String.downcase())) |> Enum.chunk_every(2) |> Enum.map_join(" ", &Enum.join/1)
      ascii = chunk |> Enum.map(&if(&1 in 32..126, do: &1, else: ?.)) |> List.to_string()
      IO.puts(ctx, "#{(i * 16) |> Integer.to_string(16) |> String.pad_leading(8, "0") |> String.downcase()}: #{String.pad_trailing(hex, 40)}  #{ascii}")
    end

    0
  end

  # -- pager -----------------------------------------------------------------------------------

  defcmd "less", "view text one screen at a time (vi keys)", usage: "less [FILE]", aliases: ["more"] do
    text =
      case args do
        [f | _] ->
          case File.read(Ctx.path(ctx, f)) do
            {:ok, t} -> t
            {:error, r} -> IO.err(ctx, "less: #{f}: #{:file.format_error(r)}"); nil
          end

        [] ->
          IO.read_all(ctx.stdin)
      end

    cond do
      text == nil -> 1
      ctx.tty == nil or not Lepton.TTY.tty?(ctx.stdout) -> IO.write(ctx, text); 0
      true -> Lepton.Pager.run(ctx, text, List.first(args) || "stdin")
    end
  end
end
