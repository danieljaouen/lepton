defmodule Lepton.Shuf do
  @moduledoc """
  `shuf`: write a random permutation of its input lines, of its
  arguments (`-e`) or of a range of numbers (`-i LO-HI`), as GNU
  coreutils' shuf.

  `-n COUNT` writes at most COUNT of them (chosen without building the
  whole permutation: `shuf -i 1-1000000000 -n 3` is quick); `-r` picks
  with replacement, COUNT times, or without end when there is no `-n`.
  `--random-source=FILE` seeds the choice from FILE's first bytes, so the
  same file gives the same order.
  """

  alias Lepton.IO

  @usage "shuf [-n COUNT] [-o FILE] [-r] [-z] [--random-source=FILE] [FILE] | shuf -e [OPTION]... [ARG...] | shuf -i LO-HI [OPTION]..."

  def usage, do: @usage

  def cli(args, ctx) do
    with {:ok, o} <- parse(args, %{echo: false, range: nil, count: nil, output: nil, repeat: false, zero: false, source: nil, operands: []}),
         {:ok, items} <- items(ctx, o),
         {:ok, seed} <- seed(ctx, o.source) do
      :rand.seed(:exsss, seed)
      sep = if o.zero, do: <<0>>, else: "\n"
      picks = choose(items, o)

      case o.output do
        nil ->
          Enum.each(Stream.chunk_every(picks, 256), &IO.write(ctx, Enum.map(&1, fn l -> [l, sep] end)))
          0

        file ->
          # (after the input is read: -o may name the input file)
          path = Lepton.Ctx.path(ctx, file)
          data = Enum.map(Enum.to_list(picks), &[&1, sep])

          case with(:ok <- Lepton.Users.check_write(ctx, path), do: Lepton.Users.own_new(ctx, path, fn -> File.write(path, data) end)) do
            :ok -> 0
            {:error, r} -> fail(ctx, "#{file}: #{:file.format_error(r)}", 1)
          end
      end
    else
      {:error, msg} -> fail(ctx, msg, 1)
    end
  end

  defp fail(ctx, msg, status) do
    IO.err(ctx, "shuf: " <> msg)
    status
  end

  defp parse([], o), do: {:ok, %{o | operands: Enum.reverse(o.operands)}}
  defp parse(["--" | rest], o), do: {:ok, %{o | operands: Enum.reverse(o.operands) ++ rest}}
  defp parse([f | rest], o) when f in ["-e", "--echo"], do: parse(rest, %{o | echo: true})
  defp parse([f | rest], o) when f in ["-r", "--repeat"], do: parse(rest, %{o | repeat: true})
  defp parse([f | rest], o) when f in ["-z", "--zero-terminated"], do: parse(rest, %{o | zero: true})
  defp parse([f, v | rest], o) when f in ["-n", "--head-count"], do: with({:ok, n} <- count(v), do: parse(rest, %{o | count: min(n, o.count || n)}))
  defp parse(["--head-count=" <> v | rest], o), do: with({:ok, n} <- count(v), do: parse(rest, %{o | count: min(n, o.count || n)}))
  defp parse(["-n" <> v | rest], o) when v != "", do: with({:ok, n} <- count(v), do: parse(rest, %{o | count: min(n, o.count || n)}))
  defp parse([f, v | rest], o) when f in ["-o", "--output"], do: parse(rest, %{o | output: v})
  defp parse(["--output=" <> v | rest], o), do: parse(rest, %{o | output: v})
  defp parse(["-o" <> v | rest], o) when v != "", do: parse(rest, %{o | output: v})
  defp parse(["--random-source=" <> v | rest], o), do: parse(rest, %{o | source: v})
  defp parse(["--random-source", v | rest], o), do: parse(rest, %{o | source: v})
  defp parse([f, v | rest], o) when f in ["-i", "--input-range"], do: with({:ok, r} <- range(v), do: parse(rest, put_range(o, r)))
  defp parse(["--input-range=" <> v | rest], o), do: with({:ok, r} <- range(v), do: parse(rest, put_range(o, r)))
  defp parse(["-i" <> v | rest], o) when v != "", do: with({:ok, r} <- range(v), do: parse(rest, put_range(o, r)))
  defp parse([f], _o) when f in ["-n", "-o", "-i", "--head-count", "--output", "--input-range", "--random-source"], do: {:error, "option requires an argument -- '#{String.trim_leading(f, "-")}'"}

  # (clustered flags: -rn 3, -ze)
  defp parse(["-" <> flags = arg | rest], o) when byte_size(flags) > 1 and binary_part(flags, 0, 1) != "-" do
    case String.graphemes(flags) do
      [f | more] when f in ~w(e r z) ->
        parse(["-" <> f, "-" <> Enum.join(more) | rest], o)

      _ ->
        {:error, "invalid option -- '#{arg}'\nusage: " <> @usage}
    end
  end

  defp parse(["-" <> f = arg | _], _o) when f != "", do: {:error, "invalid option -- '#{arg}'\nusage: " <> @usage}
  defp parse([a | rest], o), do: parse(rest, %{o | operands: [a | o.operands]})

  defp put_range(%{range: nil} = o, r), do: %{o | range: r}
  defp put_range(o, _r), do: %{o | range: {:error, "multiple -i options specified"}}

  defp count(v) do
    case Integer.parse(v) do
      {n, ""} when n >= 0 -> {:ok, n}
      _ -> {:error, "invalid line count: '#{v}'"}
    end
  end

  defp range(v) do
    with [lo, hi] <- String.split(v, "-", parts: 2),
         {lo, ""} when lo >= 0 <- Integer.parse(lo),
         {hi, ""} when hi >= lo - 1 <- Integer.parse(hi) do
      {:ok, lo..hi//1}
    else
      _ -> {:error, "invalid input range: '#{v}'"}
    end
  end

  # What to choose from, as a tuple or a range (both indexable without a list).
  defp items(_ctx, %{range: {:error, _} = e}), do: e
  defp items(_ctx, %{echo: true, range: %Range{}}), do: {:error, "cannot combine -e and -i options"}
  defp items(_ctx, %{echo: true} = o), do: {:ok, List.to_tuple(o.operands)}
  defp items(_ctx, %{range: %Range{}, operands: [a | _]}), do: {:error, "extra operand '#{a}'"}
  defp items(_ctx, %{range: %Range{} = r}), do: {:ok, r}
  defp items(_ctx, %{operands: [_, b | _]}), do: {:error, "extra operand '#{b}'"}

  defp items(ctx, o) do
    file = List.first(o.operands, "-")

    case Lepton.Commands.Core.open_input(ctx, file) do
      {:ok, dev, close} ->
        data = read_all(dev, [])
        close.()
        sep = if o.zero, do: <<0>>, else: "\n"
        lines = :binary.split(data, sep, [:global])
        lines = if List.last(lines) == "", do: Enum.drop(lines, -1), else: lines
        {:ok, List.to_tuple(lines)}

      {:error, msg} ->
        {:error, msg}
    end
  end

  defp read_all(nil, _acc), do: ""

  defp read_all(dev, acc) do
    case IO.read_chars(dev, 65_536) do
      data when is_binary(data) -> read_all(dev, [acc | data])
      _ -> :erlang.iolist_to_binary(acc)
    end
  end

  defp seed(_ctx, nil), do: {:ok, :crypto.strong_rand_bytes(24) |> seed_of()}

  defp seed(ctx, file) do
    case File.open(Lepton.Ctx.path(ctx, file), [:read, :binary]) do
      {:ok, f} ->
        data = case :file.read(f, 4096) do
          {:ok, d} -> d
          _ -> ""
        end

        File.close(f)
        {:ok, seed_of(:crypto.hash(:sha256, data))}

      {:error, r} ->
        {:error, "#{file}: #{:file.format_error(r)}"}
    end
  end

  defp seed_of(bytes) do
    <<a::48, b::48, c::48, _::binary>> = :crypto.hash(:sha256, bytes)
    {a, b, c}
  end

  defp size(t) when is_tuple(t), do: tuple_size(t)
  defp size(%Range{} = r), do: Range.size(r)
  defp at(t, i) when is_tuple(t), do: elem(t, i)
  defp at(%Range{first: first}, i), do: Integer.to_string(first + i)

  # The picks, lazily: -r without -n never ends (`shuf -r -e a b | head`).
  defp choose(items, %{repeat: true} = o) do
    n = size(items)

    cond do
      n == 0 -> []
      o.count -> Stream.repeatedly(fn -> at(items, :rand.uniform(n) - 1) end) |> Stream.take(o.count)
      true -> Stream.repeatedly(fn -> at(items, :rand.uniform(n) - 1) end)
    end
  end

  # A Fisher-Yates shuffle, as far as COUNT, its swaps in a map.
  defp choose(items, o) do
    n = size(items)
    k = min(o.count || n, n)

    Stream.unfold({0, %{}}, fn
      {i, _} when i >= k ->
        nil

      {i, swaps} ->
        j = i + :rand.uniform(n - i) - 1
        picked = Map.get(swaps, j, j)
        swaps = Map.put(swaps, j, Map.get(swaps, i, i))
        {at(items, picked), {i + 1, swaps}}
    end)
  end
end
