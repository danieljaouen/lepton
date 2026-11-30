defmodule Lepton.OD do
  @moduledoc """
  `od`: dump bytes as numbers or characters, as GNU od does. Each line
  starts with the offset (`-A o`, the default, octal; `d`, `x`, or `n`
  for none), then the line's bytes in each type asked for (`-t`, one line
  each): `a` (named characters), `c` (characters, with C's escapes), and
  `o`, `x`, `u`, `d` (octal, hex, unsigned, signed) of 1, 2, 4 or 8 bytes
  (`x2`, `d4`; C, S, I, L for 1, 2, 4, 8), little-endian. The default is
  `-t o2`. Columns line up across types; a line the same as the one
  before is shown as `*` (`-v` shows them all).
  """

  alias Lepton.{Ctx, IO}

  @names ~w(nul soh stx etx eot enq ack bel bs ht nl vt ff cr so si dle dc1 dc2 dc3 dc4 nak syn etb can em sub esc fs gs rs us sp)

  def main(args, ctx) do
    case options(args, %{radix: "o", types: [], skip: 0, count: nil, width: 16, all: false, files: []}) do
      {:ok, o} ->
        types = if o.types == [], do: [{:o, 2}], else: o.types

        case read_all(o.files, ctx) do
          {:ok, data, status} ->
            data = binary_part(data, min(o.skip, byte_size(data)), max(byte_size(data) - o.skip, 0))
            data = if o.count, do: binary_part(data, 0, min(o.count, byte_size(data))), else: data
            IO.write(ctx, dump(data, types, o.radix, o.width, o.all, o.skip))
            status

          {:error, msg} ->
            IO.err(ctx, "od: " <> msg)
            1
        end

      {:error, msg} ->
        IO.err(ctx, "od: " <> msg)
        IO.err(ctx, "usage: od [-A o|d|x|n] [-t TYPE]... [-bcdosx] [-j SKIP] [-N COUNT] [-w WIDTH] [-v] [FILE...]")
        1
    end
  end

  defp options([], o), do: {:ok, %{o | files: Enum.reverse(o.files), types: Enum.reverse(o.types)}}
  defp options(["--" | rest], o), do: {:ok, %{o | files: Enum.reverse(o.files) ++ rest, types: Enum.reverse(o.types)}}
  defp options(["-A", r | rest], o) when r in ["o", "d", "x", "n"], do: options(rest, %{o | radix: r})
  defp options(["-A" <> r | rest], o) when r in ["o", "d", "x", "n"], do: options(rest, %{o | radix: r})
  defp options(["-t", t | rest], o), do: with({:ok, ts} <- types(t), do: options(rest, %{o | types: Enum.reverse(ts) ++ o.types}))
  defp options(["-t" <> t | rest], o) when t != "", do: options(["-t", t | rest], o)
  defp options(["-j", n | rest], o), do: with({:ok, n} <- number(n), do: options(rest, %{o | skip: n}))
  defp options(["-N", n | rest], o), do: with({:ok, n} <- number(n), do: options(rest, %{o | count: n}))
  defp options(["-w", n | rest], o), do: with({:ok, n} when n > 0 <- number(n), do: options(rest, %{o | width: n}), else: (_ -> {:error, "invalid width: #{n}"}))
  defp options(["-w" <> n | rest], o) when n != "", do: options(["-w", n | rest], o)
  defp options(["-v" | rest], o), do: options(rest, %{o | all: true})

  # the shortcuts: -b o1, -c c, -d u2, -o o2, -s d2, -x x2 (bundled: -bc)
  defp options(["-" <> flags | rest] = all, o) when flags != "" do
    short = %{?b => {:o, 1}, ?c => {:c, 1}, ?d => {:u, 2}, ?o => {:o, 2}, ?s => {:d, 2}, ?x => {:x, 2}}

    if flags |> String.to_charlist() |> Enum.all?(&Map.has_key?(short, &1)) do
      options(rest, %{o | types: Enum.reverse(Enum.map(String.to_charlist(flags), &short[&1])) ++ o.types})
    else
      if flags =~ ~r/^[A-Za-z]/, do: {:error, "invalid option #{hd(all)}"}, else: options(rest, %{o | files: [hd(all) | o.files]})
    end
  end

  defp options([file | rest], o), do: options(rest, %{o | files: [file | o.files]})

  defp number(s) do
    case Lepton.DD.size(s) || hex(s) do
      nil -> {:error, "invalid number: #{s}"}
      n -> {:ok, n}
    end
  end

  defp hex("0x" <> h), do: (case Integer.parse(h, 16) do {n, ""} -> n; _ -> nil end)
  defp hex(_), do: nil

  # -t's list: a, c, o2, x4, dC ... several at once (x1z is not supported).
  defp types(t), do: types(t, [])
  defp types("", acc), do: {:ok, Enum.reverse(acc)}
  defp types("a" <> r, acc), do: types(r, [{:a, 1} | acc])
  defp types("c" <> r, acc), do: types(r, [{:c, 1} | acc])

  defp types(<<k, r::binary>>, acc) when k in [?o, ?x, ?u, ?d] do
    {size, r} =
      case r do
        <<c, r::binary>> when c in [?C] -> {1, r}
        <<c, r::binary>> when c in [?S] -> {2, r}
        <<c, r::binary>> when c in [?I] -> {4, r}
        <<c, r::binary>> when c in [?L] -> {8, r}
        _ ->
          case Integer.parse(r) do
            {n, r} -> {n, r}
            :error -> {if(k in [?u, ?d], do: 4, else: 4), r}
          end
      end

    # (z: the line's printable characters after it, >like this<)
    {z, r} = if String.starts_with?(r, "z"), do: {true, String.slice(r, 1..-1//1)}, else: {false, r}
    type = if z, do: {List.to_atom([k]), size, :z}, else: {List.to_atom([k]), size}
    if size in [1, 2, 4, 8], do: types(r, [type | acc]), else: {:error, "invalid type size: #{size}"}
  end

  defp types(t, _), do: {:error, "invalid type string '#{t}'"}

  defp read_all([], ctx), do: {:ok, IO.read_all(ctx.stdin), 0}

  defp read_all(files, ctx) do
    Enum.reduce_while(files, {:ok, "", 0}, fn f, {:ok, acc, st} ->
      cond do
        f == "-" -> {:cont, {:ok, acc <> IO.read_all(ctx.stdin), st}}
        true ->
          path = Ctx.path(ctx, f)

          case with(:ok <- Lepton.Users.check_read(ctx, path), do: File.read(path)) do
            {:ok, data} -> {:cont, {:ok, acc <> data, st}}
            {:error, r} ->
              IO.err(ctx, "od: #{f}: #{:file.format_error(r)}")
              {:cont, {:ok, acc, 1}}
          end
      end
    end)
  end

  # -- the dump ---------------------------------------------------------------------------------

  @doc "The dump of `data` (as od writes it), its first byte at offset `start`."
  def dump(data, types, radix, width, all, start \\ 0) do
    # (each type's fields padded so a byte takes the same room in every
    # line, as GNU od lines them up)
    types = Enum.map(types, fn {k, size} -> {k, size, false}; {k, size, :z} -> {k, size, true} end)
    per_byte = types |> Enum.map(fn {k, size, _} -> (field_width(k, size) + 1) / size end) |> Enum.max()

    {lines, _} =
      data
      |> chunks(width)
      |> Enum.with_index()
      |> Enum.flat_map_reduce(nil, fn {chunk, i}, prev ->
        cond do
          not all and chunk == prev and byte_size(chunk) == width -> {[:same], prev}
          true -> {[{start + i * width, chunk}], chunk}
        end
      end)

    lines = Enum.dedup_by(Enum.with_index(lines), fn {l, _} -> l end) |> Enum.map(&elem(&1, 0))

    body =
      Enum.map(lines, fn
        :same -> "*\n"
        {at, chunk} ->
          types
          |> Enum.with_index()
          |> Enum.map(fn {{k, size, z}, j} ->
            lead = if j == 0, do: address(at, radix), else: String.duplicate(" ", address_width(radix))
            room = round(per_byte * size)
            text = Enum.map_join(fields(chunk, k, size), &String.pad_leading(&1, room))
            # (z: the printable characters, a short line padded so they line up)
            text = if z, do: String.pad_trailing(text, div(width + size - 1, size) * room) <> "  >" <> printable(chunk) <> "<", else: text
            lead <> text <> "\n"
          end)
      end)

    tail = if radix == "n", do: "", else: address(start + byte_size(data), radix) <> "\n"
    :erlang.iolist_to_binary([body, tail])
  end

  defp chunks(<<>>, _), do: []
  defp chunks(data, w) when byte_size(data) <= w, do: [data]
  defp chunks(data, w), do: [binary_part(data, 0, w) | chunks(binary_part(data, w, byte_size(data) - w), w)]

  defp address(_n, "n"), do: ""
  defp address(n, "o"), do: n |> Integer.to_string(8) |> String.pad_leading(7, "0")
  defp address(n, "d"), do: n |> Integer.to_string() |> String.pad_leading(7, "0")
  defp address(n, "x"), do: n |> Integer.to_string(16) |> String.downcase() |> String.pad_leading(6, "0")

  defp address_width("n"), do: 0
  defp address_width("x"), do: 6
  defp address_width(_), do: 7

  defp field_width(k, _) when k in [:a, :c], do: 3
  defp field_width(:o, size), do: %{1 => 3, 2 => 6, 4 => 11, 8 => 22}[size]
  defp field_width(:x, size), do: size * 2
  defp field_width(:u, size), do: %{1 => 3, 2 => 5, 4 => 10, 8 => 20}[size]
  defp field_width(:d, size), do: %{1 => 4, 2 => 6, 4 => 11, 8 => 20}[size]

  # A line's fields of one type (a short last one padded with zeros).
  defp fields(chunk, :c, _), do: for(<<b <- chunk>>, do: char(b))
  defp fields(chunk, :a, _), do: for(<<b <- chunk>>, do: named(b))

  defp fields(chunk, k, size) do
    pad = rem(size - rem(byte_size(chunk), size), size)
    bytes = chunk <> :binary.copy(<<0>>, pad)
    bits = size * 8

    for <<v::little-unsigned-size(^bits) <- bytes>> do
      case k do
        :o -> v |> Integer.to_string(8) |> String.pad_leading(field_width(:o, size), "0")
        :x -> v |> Integer.to_string(16) |> String.downcase() |> String.pad_leading(field_width(:x, size), "0")
        :u -> Integer.to_string(v)
        :d -> <<s::little-signed-size(^bits)>> = <<v::little-unsigned-size(bits)>>; Integer.to_string(s)
      end
    end
  end

  defp printable(chunk), do: for(<<b <- chunk>>, into: "", do: if(b in 32..126, do: <<b>>, else: "."))

  defp char(0), do: "\\0"
  defp char(7), do: "\\a"
  defp char(8), do: "\\b"
  defp char(9), do: "\\t"
  defp char(10), do: "\\n"
  defp char(11), do: "\\v"
  defp char(12), do: "\\f"
  defp char(13), do: "\\r"
  defp char(b) when b in 32..126, do: <<b>>
  defp char(b), do: b |> Integer.to_string(8) |> String.pad_leading(3, "0")

  defp named(127), do: "del"
  defp named(b) when b <= 32, do: Enum.at(@names, b)
  defp named(b) when b < 127, do: <<b>>
  # (the top bit cleared, as POSIX od -t a has it)
  defp named(b), do: named(b - 128)
end
