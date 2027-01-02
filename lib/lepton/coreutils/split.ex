defmodule Lepton.Coreutils.Split do
  @moduledoc """
  GNU coreutils' `split` (a file into pieces by lines, bytes or a number
  of chunks) and `csplit` (at line numbers and lines that match).
  """

  alias Lepton.{Coreutils, IO}

  # -- split -----------------------------------------------------------------------------

  @split %{"-l" => {:lines, :value}, "--lines" => {:lines, :value}, "-b" => {:bytes, :value}, "--bytes" => {:bytes, :value},
           "-C" => {:line_bytes, :value}, "--line-bytes" => {:line_bytes, :value}, "-n" => {:number, :value}, "--number" => {:number, :value},
           "-a" => {:suffix_len, :value}, "--suffix-length" => {:suffix_len, :value}, "-d" => {:numeric, "0"}, "--numeric-suffixes" => {:numeric, :optional, "0"},
           "-x" => {:hex, "0"}, "--hex-suffixes" => {:hex, :optional, "0"}, "--additional-suffix" => {:extra, :value},
           "-e" => {:elide, true}, "--elide-empty-files" => {:elide, true}, "--verbose" => {:verbose, true}, "-t" => {:sep, :value}, "--separator" => {:sep, :value},
           "-#" => {:lines, :value}}

  def split(args, ctx) do
    defaults = %{lines: nil, bytes: nil, line_bytes: nil, number: nil, suffix_len: nil, numeric: nil, hex: nil, extra: "", elide: false, verbose: false, sep: "\n"}

    with {:ok, o, ops} <- Coreutils.parse(args, @split, defaults),
         {:ok, file, prefix} <- split_operands(ops),
         {:ok, mode} <- split_mode(o),
         {:ok, len} <- if(o.suffix_len, do: Coreutils.int(o.suffix_len, "suffix length", 1), else: {:ok, nil}),
         {:ok, sep} <- separator(o.sep),
         {:ok, data} <- Coreutils.read(ctx, file) do
      pieces = pieces(data, mode, sep)

      case pieces do
        {:stdout, chunk} ->
          IO.write(ctx, chunk)
          0

        list ->
          list = if o.elide, do: Enum.reject(list, &(&1 == "")), else: list
          suffixes = suffixes(o, len || 2)

          if length(list) > length(suffixes) do
            Coreutils.fail(ctx, "split", "output file suffixes exhausted")
          else
            Enum.zip(list, suffixes)
            |> Enum.reduce_while(0, fn {chunk, suf}, 0 ->
              name = prefix <> suf <> o.extra
              path = Lepton.Ctx.path(ctx, name)
              if o.verbose, do: IO.puts(ctx, "creating file '#{name}'")

              case with(:ok <- Lepton.Users.check_write(ctx, path), do: Lepton.Users.own_new(ctx, path, fn -> File.write(path, chunk) end)) do
                :ok -> {:cont, 0}
                {:error, r} -> {:halt, Coreutils.fail(ctx, "split", "#{name}: #{Coreutils.message(r)}")}
              end
            end)
          end
      end
    else
      {:error, msg} -> Coreutils.fail(ctx, "split", msg)
    end
  end

  defp split_operands([]), do: {:ok, "-", "x"}
  defp split_operands([f]), do: {:ok, f, "x"}
  defp split_operands([f, p]), do: {:ok, f, p}
  defp split_operands([_, _, extra | _]), do: {:error, "extra operand '#{extra}'"}

  defp separator("\\0"), do: {:ok, <<0>>}
  defp separator("\\n"), do: {:ok, "\n"}
  defp separator(s) when byte_size(s) == 1, do: {:ok, s}
  defp separator(s) when is_binary(s), do: if(String.length(s) == 1, do: {:ok, s}, else: {:error, "multi-character separator '#{s}'"})

  defp split_mode(o) do
    given = Enum.count([o.lines, o.bytes, o.line_bytes, o.number], & &1)

    cond do
      given > 1 -> {:error, "cannot split in more than one way"}
      o.bytes -> with({:ok, n} <- Coreutils.size(o.bytes, "number of bytes"), true <- n > 0 || {:error, "invalid number of bytes: '#{o.bytes}'"}, do: {:ok, {:bytes, n}})
      o.line_bytes -> with({:ok, n} <- Coreutils.size(o.line_bytes, "number of bytes"), true <- n > 0 || {:error, "invalid number of bytes: '#{o.line_bytes}'"}, do: {:ok, {:line_bytes, n}})
      o.number -> chunks(o.number)
      true -> with({:ok, n} <- Coreutils.int(o.lines || "1000", "number of lines", 1), do: {:ok, {:lines, n}})
    end
  end

  # -n N, K/N, l/N, l/K/N, r/N, r/K/N
  defp chunks(spec) do
    parts = String.split(spec, "/")

    {kind, nums} =
      case parts do
        [k | rest] when k in ["l", "r"] -> {String.to_atom(k), rest}
        rest -> {:b, rest}
      end

    ints = Enum.map(nums, &Integer.parse/1)

    case ints do
      [{n, ""}] when n > 0 -> {:ok, {:chunks, kind, nil, n}}
      [{k, ""}, {n, ""}] when n > 0 and k >= 1 and k <= n -> {:ok, {:chunks, kind, k, n}}
      _ -> {:error, "invalid number of chunks: '#{spec}'"}
    end
  end

  defp pieces(data, {:lines, n}, sep), do: data |> lines_with_ends(sep) |> Enum.chunk_every(n) |> Enum.map(&Enum.join/1)
  defp pieces(data, {:bytes, n}, _sep), do: byte_chunks(data, n)

  # -C: as many whole lines as fit in N bytes (a longer line is split at N)
  defp pieces(data, {:line_bytes, n}, sep) do
    data
    |> lines_with_ends(sep)
    |> Enum.flat_map(&byte_chunks(&1, n))
    |> Enum.chunk_while("", fn l, acc -> if byte_size(acc) + byte_size(l) <= n, do: {:cont, acc <> l}, else: {:cont, acc, l} end, fn acc -> {:cont, acc, ""} end)
    |> Enum.reject(&(&1 == ""))
  end

  defp pieces(data, {:chunks, :b, k, n}, _sep) do
    size = byte_size(data)
    list = for i <- 0..(n - 1), do: binary_part(data, div(i * size, n), div((i + 1) * size, n) - div(i * size, n))
    if k, do: {:stdout, Enum.at(list, k - 1)}, else: list
  end

  # l/N: N pieces of about equal bytes, lines kept whole
  defp pieces(data, {:chunks, :l, k, n}, sep) do
    size = byte_size(data)
    lines = lines_with_ends(data, sep)

    {groups, _} =
      Enum.reduce(lines, {List.duplicate([], n), 0}, fn line, {groups, pos} ->
        # (a line goes to the piece its first byte falls in, as GNU's)
        i = if size == 0, do: 0, else: min(div(pos * n, size), n - 1)
        {List.update_at(groups, i, &[line | &1]), pos + byte_size(line)}
      end)

    list = Enum.map(groups, &(&1 |> Enum.reverse() |> Enum.join()))
    if k, do: {:stdout, Enum.at(list, k - 1)}, else: list
  end

  defp pieces(data, {:chunks, :r, k, n}, sep) do
    lines = lines_with_ends(data, sep)
    list = for i <- 0..(n - 1), do: lines |> Enum.drop(i) |> Enum.take_every(n) |> Enum.join()
    if k, do: {:stdout, Enum.at(list, k - 1)}, else: list
  end

  defp byte_chunks("", _n), do: []
  defp byte_chunks(data, n) when byte_size(data) <= n, do: [data]
  defp byte_chunks(data, n), do: [binary_part(data, 0, n) | byte_chunks(binary_part(data, n, byte_size(data) - n), n)]

  defp lines_with_ends(data, sep) do
    parts = :binary.split(data, sep, [:global])
    {init, [last]} = Enum.split(parts, -1)
    Enum.map(init, &(&1 <> sep)) ++ if(last == "", do: [], else: [last])
  end

  # aa, ab, ...; -d: 00, 01, ... (from FROM); -x: hexadecimal
  defp suffixes(o, len) do
    cond do
      o.numeric -> numbered(o.numeric, len, 10)
      o.hex -> numbered(o.hex, len, 16)
      true -> alpha(len)
    end
  end

  defp numbered(from, len, base) do
    start = case Integer.parse(from, base) do
      {n, ""} -> n
      _ -> 0
    end

    top = Integer.pow(base, len) - 1
    if start > top, do: [], else: for(i <- start..top, do: i |> Integer.to_string(base) |> String.downcase() |> String.pad_leading(len, "0"))
  end

  defp alpha(len) do
    # (lazily long enough: a suffix list of 26^len names)
    Stream.iterate(List.duplicate(0, len), &incr/1)
    |> Stream.take(Integer.pow(26, len))
    |> Enum.map(fn digits -> for d <- digits, into: "", do: <<?a + d>> end)
  end

  defp incr(digits) do
    {out, _} = List.foldr(digits, {[], 1}, fn d, {acc, carry} -> if d + carry == 26, do: {[0 | acc], 1}, else: {[d + carry | acc], 0} end)
    out
  end

  # -- csplit ----------------------------------------------------------------------------

  @csplit %{"-f" => {:prefix, :value}, "--prefix" => {:prefix, :value}, "-b" => {:format, :value}, "--suffix-format" => {:format, :value},
            "-n" => {:digits, :value}, "--digits" => {:digits, :value}, "-k" => {:keep, true}, "--keep-files" => {:keep, true},
            "-s" => {:quiet, true}, "-q" => {:quiet, true}, "--quiet" => {:quiet, true}, "--silent" => {:quiet, true},
            "-z" => {:elide, true}, "--elide-empty-files" => {:elide, true}, "--suppress-matched" => {:suppress, true}}

  def csplit(args, ctx) do
    defaults = %{prefix: "xx", format: nil, digits: "2", keep: false, quiet: false, elide: false, suppress: false}

    with {:ok, o, [file | patterns]} <- Coreutils.parse(args, @csplit, defaults, stop_at_operand: false),
         true <- patterns != [] || {:error, "missing operand after '#{file}'"},
         {:ok, digits} <- Coreutils.int(o.digits, "number", 1),
         {:ok, ops} <- parse_patterns(patterns),
         {:ok, data} <- Coreutils.read(ctx, file) do
      lines = lines_with_ends(data, "\n") |> List.to_tuple()
      fmt = o.format || "%0#{digits}d"

      case run_patterns(ops, lines, 0, -1, [], o.suppress) do
        {:ok, chunks} ->
          write_chunks(ctx, chunks, o, fmt)

        {:error, msg, chunks} ->
          # (as GNU: the pieces made so far are counted, then removed unless -k)
          if o.keep, do: write_chunks(ctx, chunks, o, fmt), else: unless(o.quiet, do: for(c <- chunks, !(o.elide and c == ""), do: IO.puts(ctx, Integer.to_string(byte_size(c)))))
          Coreutils.fail(ctx, "csplit", msg)
      end
    else
      {:ok, _, []} -> Coreutils.fail(ctx, "csplit", "missing operand")
      {:error, msg} -> Coreutils.fail(ctx, "csplit", msg)
    end
  end

  defp write_chunks(ctx, chunks, o, fmt) do
    chunks = if o.elide, do: Enum.reject(chunks, &(&1 == "")), else: chunks

    chunks
    |> Enum.with_index()
    |> Enum.reduce_while(0, fn {chunk, i}, 0 ->
      name = o.prefix <> suffix_format(fmt, i)
      path = Lepton.Ctx.path(ctx, name)

      case with(:ok <- Lepton.Users.check_write(ctx, path), do: Lepton.Users.own_new(ctx, path, fn -> File.write(path, chunk) end)) do
        :ok ->
          unless o.quiet, do: IO.puts(ctx, Integer.to_string(byte_size(chunk)))
          {:cont, 0}

        {:error, r} ->
          {:halt, Coreutils.fail(ctx, "csplit", "#{name}: #{Coreutils.message(r)}")}
      end
    end)
  end

  # (%d, %02d, %x ... as printf, with text around)
  defp suffix_format(fmt, i) do
    Regex.replace(~r/%(0?)(\d*)([dxXo])/, fmt, fn _, zero, w, conv ->
      s = case conv do
        "d" -> Integer.to_string(i)
        "x" -> i |> Integer.to_string(16) |> String.downcase()
        "X" -> Integer.to_string(i, 16)
        "o" -> Integer.to_string(i, 8)
      end

      if w == "", do: s, else: String.pad_leading(s, String.to_integer(w), if(zero == "0", do: "0", else: " "))
    end, global: false)
  end

  # Patterns: N, /RE/[OFFSET], %RE%[OFFSET], each maybe followed by {N} or {*}
  defp parse_patterns(patterns) do
    patterns
    |> Enum.reduce_while({:ok, []}, fn p, {:ok, acc} ->
      cond do
        m = Regex.run(~r/^\{(\d+|\*)\}$/, p) ->
          case acc do
            [] -> {:halt, {:error, "'#{p}': no pattern to repeat"}}
            [{op, _} | rest] -> {:cont, {:ok, [{op, if(Enum.at(m, 1) == "*", do: :all, else: String.to_integer(Enum.at(m, 1)))} | rest]}}
          end

        m = Regex.run(~r/^([\/%])(.*)\1([+-]?\d+)?$/s, p) ->
          [_, kind, re | off] = m

          case Regex.compile(re) do
            {:ok, r} -> {:cont, {:ok, [{{if(kind == "/", do: :split, else: :skip), r, p, String.to_integer(List.first(off) || "0")}, 0} | acc]}}
            _ -> {:halt, {:error, "'#{p}': invalid regular expression"}}
          end

        match?({n, ""} when n > 0, Integer.parse(p)) ->
          {:cont, {:ok, [{{:line, String.to_integer(p), String.to_integer(p), p}, 0} | acc]}}

        true ->
          {:halt, {:error, "'#{p}': invalid pattern"}}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      e -> e
    end
  end

  # Returns {:ok, chunks} or {:error, msg, chunks so far}. `cur`: the first
  # line of the chunk being made; `last`: the line the last pattern matched
  # (a regexp looks after it, so a repeat finds the next match).
  defp run_patterns([], lines, cur, _last, acc, _suppress) do
    {:ok, Enum.reverse([slice(lines, cur, tuple_size(lines)) | acc])}
  end

  defp run_patterns([{op, repeat} | more], lines, cur, last, acc, suppress) do
    case apply_op(op, lines, cur, last, suppress) do
      {:ok, chunk, cur2, last2} ->
        acc = if chunk == :skip, do: acc, else: [chunk | acc]

        case repeat do
          :all -> run_patterns([{next_op(op), :all} | more], lines, cur2, last2, acc, suppress)
          n when n > 0 -> run_patterns([{next_op(op), n - 1} | more], lines, cur2, last2, acc, suppress)
          0 -> run_patterns(more, lines, cur2, last2, acc, suppress)
        end

      # ({*}: the matches running out ends the repeat, not the command)
      {:error, _} when repeat == :all ->
        run_patterns(more, lines, cur, last, acc, suppress)

      {:error, msg} ->
        {:error, msg, Enum.reverse(acc)}
    end
  end

  # (a line number repeated: as many lines on again, 10 {2} splits at 10, 20 and 30)
  defp next_op({:line, n, step, p}), do: {:line, n + step, step, p}
  defp next_op(op), do: op

  defp apply_op({:line, n, _step, p}, lines, cur, last, suppress) do
    target = n - 1

    if target < cur or target >= tuple_size(lines) do
      {:error, "'#{p}': line number out of range"}
    else
      {:ok, slice(lines, cur, target), if(suppress, do: target + 1, else: target), max(last, target)}
    end
  end

  defp apply_op({kind, re, p, off}, lines, cur, last, suppress) do
    from = max(cur, last + 1)

    case Enum.find(from..(tuple_size(lines) - 1)//1, &Regex.match?(re, String.trim_trailing(elem(lines, &1), "\n"))) do
      nil ->
        {:error, "'#{p}': match not found"}

      m ->
        target = m + off

        cond do
          target < cur or target > tuple_size(lines) -> {:error, "'#{p}': line number out of range"}
          kind == :skip -> {:ok, :skip, target, m}
          suppress -> {:ok, slice(lines, cur, target), min(target + 1, tuple_size(lines)), m}
          true -> {:ok, slice(lines, cur, target), target, m}
        end
    end
  end

  defp slice(lines, from, to), do: for(i <- from..(to - 1)//1, into: "", do: elem(lines, i))
end
