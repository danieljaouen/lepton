defmodule Lepton.TestQR do
  @moduledoc """
  QR codes made for the tests of `Lepton.QR` (which reads them): `code/2`
  lays a text out as modules, the way the standard says to write one, and
  `picture/3` draws it as pixels, straight, turned or seen from the side.
  """

  import Bitwise

  @alnum ~c"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:"
  @level_bits %{l: 1, m: 0, q: 3, h: 2}

  @doc """
  `text` as rows of modules (1 dark, 0 light). Options: `:level` (`:l`,
  `:m`, `:q`, `:h`), `:version` (1 to 40; the smallest that holds it),
  `:mask` (0 to 7), `:mode` (`:bytes`, `:numbers`, `:letters`).
  """
  def code(text, opts \\ []) do
    level = opts[:level] || :m
    mode = opts[:mode] || :bytes
    version = opts[:version] || Enum.find(1..40, &(bit_size(segment(text, mode, &1)) <= 8 * room(&1, level)))
    mask = opts[:mask] || 2
    d = 4 * version + 17
    fixed = fixed(version, d, @level_bits[level] <<< 3 ||| mask)
    bits = for <<b::1 <- written(segment(text, mode, version), version, level)>>, do: b

    # From the bottom right, up and down, two modules wide.
    {cells, _} =
      Enum.reduce(Enum.with_index([d - 1 | Enum.to_list((d - 3)..8//-2)] ++ [5, 3, 1]), {fixed, bits}, fn {right, turn}, acc ->
        ys = if rem(turn, 2) == 0, do: (d - 1)..0//-1, else: 0..(d - 1)

        for(y <- ys, x <- [right, right - 1], do: {x, y})
        |> Enum.reduce(acc, fn at, {cells, bits} ->
          if Map.has_key?(cells, at) do
            {cells, bits}
          else
            {b, rest} = if bits == [], do: {0, []}, else: {hd(bits), tl(bits)}
            {Map.put(cells, at, bxor(b, flip(mask, at))), rest}
          end
        end)
      end)

    for y <- 0..(d - 1), do: for(x <- 0..(d - 1), do: cells[{x, y}])
  end

  # How many bytes of data a version holds at a level.
  def room(version, level), do: (blocks = Lepton.QR.blocks(version, level); Enum.sum(Enum.map(blocks, &elem(&1, 0))))

  defp segment(text, :bytes, v), do: <<4::4, byte_size(text)::size(if(v < 10, do: 8, else: 16)), text::binary>>

  defp segment(text, :numbers, v) do
    digits = for chunk <- text |> String.graphemes() |> Enum.chunk_every(3), into: <<>>, do: <<String.to_integer(Enum.join(chunk))::size(1 + 3 * length(chunk))>>
    <<1::4, byte_size(text)::size(width(v, 10)), digits::bits>>
  end

  defp segment(text, :letters, v) do
    value = fn c -> Enum.find_index(@alnum, &(&1 == c)) end
    pairs = for chunk <- text |> String.to_charlist() |> Enum.chunk_every(2), into: <<>>, do: (case chunk do
      [a, b] -> <<value.(a) * 45 + value.(b)::11>>
      [a] -> <<value.(a)::6>>
    end)
    <<2::4, byte_size(text)::size(width(v, 9)), pairs::bits>>
  end

  defp width(v, n), do: n + if(v < 10, do: 0, else: if(v < 27, do: 2, else: 4))

  # The data filled up, in blocks, each with its check bytes, dealt out in turn.
  defp written(segment, version, level) do
    room = 8 * room(version, level)
    ended = <<segment::bits, 0::size(min(4, room - bit_size(segment)))>>
    ended = <<ended::bits, 0::size(Integer.mod(-bit_size(ended), 8))>>
    data = Stream.concat(:binary.bin_to_list(ended), Stream.cycle([0xEC, 0x11])) |> Enum.take(div(room, 8))

    {blocks, []} = Enum.map_reduce(Lepton.QR.blocks(version, level), data, fn {n, ecc}, data -> {block, rest} = Enum.split(data, n); {{block, check(block, ecc)}, rest} end)
    deal = fn lists -> longest = lists |> Enum.map(&length/1) |> Enum.max(); for(i <- 0..(longest - 1), l <- lists, i < length(l), do: Enum.at(l, i)) end
    :binary.list_to_bin(deal.(Enum.map(blocks, &elem(&1, 0))) ++ deal.(Enum.map(blocks, &elem(&1, 1))))
  end

  @doc "The Reed-Solomon check bytes of `data`: the remainder of a long division."
  def check(data, ecc) do
    generator = Enum.reduce(0..(ecc - 1), [1], fn i, g -> Enum.zip_with(g ++ [0], [0 | Enum.map(g, &times(&1, power(i)))], &bxor/2) end)

    Enum.reduce(data, List.duplicate(0, ecc), fn b, rem ->
      f = bxor(b, hd(rem))
      Enum.zip_with(tl(rem) ++ [0], tl(generator), fn r, g -> bxor(r, times(g, f)) end)
    end)
  end

  defp power(0), do: 1
  defp power(n), do: times(power(n - 1), 2)

  # (multiplied bit by bit: not with the tables of the code under test)
  defp times(_, 0), do: 0
  defp times(a, b), do: bxor(if((b &&& 1) == 1, do: a, else: 0), times(if(a >= 128, do: bxor(a * 2, 0x11D), else: a * 2), b >>> 1))

  defp flip(mask, {x, y}) do
    zero =
      case mask do
        0 -> rem(x + y, 2)
        1 -> rem(y, 2)
        2 -> rem(x, 3)
        3 -> rem(x + y, 3)
        4 -> rem(div(y, 2) + div(x, 3), 2)
        5 -> rem(x * y, 2) + rem(x * y, 3)
        6 -> rem(rem(x * y, 2) + rem(x * y, 3), 2)
        7 -> rem(rem(x + y, 2) + rem(x * y, 3), 2)
      end

    if zero == 0, do: 1, else: 0
  end

  # What every code of a version has, and its format: `%{{x, y} => 0 | 1}`.
  defp fixed(version, d, format) do
    dots = for i <- 0..(d - 1), p <- [{{i, 6}, 1 - rem(i, 2)}, {{6, i}, 1 - rem(i, 2)}], into: %{}, do: p

    small =
      for cx <- Lepton.QR.small_places(version), cy <- Lepton.QR.small_places(version), {cx, cy} not in [{6, 6}, {6, d - 7}, {d - 7, 6}], dx <- -2..2, dy <- -2..2, into: dots do
        {{cx + dx, cy + dy}, if(max(abs(dx), abs(dy)) == 1, do: 0, else: 1)}
      end

    corners =
      for {cx, cy} <- [{3, 3}, {d - 4, 3}, {3, d - 4}], dx <- -4..4, dy <- -4..4, cx + dx in 0..(d - 1), cy + dy in 0..(d - 1), into: small do
        {{cx + dx, cy + dy}, if(max(abs(dx), abs(dy)) in [2, 4], do: 0, else: 1)}
      end

    f = bxor(format <<< 10 ||| remainder(format <<< 10, 0x537, 10), 0x5412)
    bit = fn v, i -> v >>> i &&& 1 end
    one = Enum.zip([{8, 0}, {8, 1}, {8, 2}, {8, 3}, {8, 4}, {8, 5}, {8, 7}, {8, 8}, {7, 8}, {5, 8}, {4, 8}, {3, 8}, {2, 8}, {1, 8}, {0, 8}], 0..14)
    two = Enum.zip(for(i <- 1..8, do: {d - i, 8}) ++ for(i <- 7..1//-1, do: {8, d - i}), 0..14)
    cells = for {at, i} <- one ++ two, into: corners, do: {at, bit.(f, i)}
    cells = Map.put(cells, {8, d - 8}, 1)

    if version >= 7 do
      v = version <<< 12 ||| remainder(version <<< 12, 0x1F25, 12)
      for i <- 0..17, at <- [{d - 11 + rem(i, 3), div(i, 3)}, {div(i, 3), d - 11 + rem(i, 3)}], into: cells, do: {at, bit.(v, i)}
    else
      cells
    end
  end

  defp remainder(v, poly, bits) do
    case Enum.find(24..bits//-1, &((v >>> &1 &&& 1) == 1)) do
      nil -> v
      top -> remainder(bxor(v, poly <<< (top - bits)), poly, bits)
    end
  end

  # (the corner squares stay whole when the others are dots)
  defp dark?({u, v}, cells, d, dots) do
    u >= 0 and v >= 0 and u < d and v < d and elem(elem(cells, floor(v)), floor(u)) == 1 and
      (!dots or (u < 7 and v < 7) or (u >= d - 7 and v < 7) or (u < 7 and v >= d - 7) or
         (u - floor(u) - 0.5) ** 2 + (v - floor(v) - 0.5) ** 2 < 0.2)
  end

  @doc """
  A `w` x `h` picture (BGRA) with the code `rows` in it: its corners, top
  left, top right, bottom right and bottom left, at `corners`. Options:
  `:dark` and `:light` (`{b, g, r}`), `:noise` (how much, each way),
  `:around` (what's outside the code; light), `:dots` (round modules, true),
  `:shade` (a shadow: its left side that much darker, 0 to 1), `:blur`
  (the points averaged, each way).
  """
  def picture(rows, {w, h}, corners, opts \\ []) do
    d = length(rows)
    cells = rows |> Enum.map(&List.to_tuple/1) |> List.to_tuple()
    back = Lepton.QR.mapping(corners, [{0, 0}, {d, 0}, {d, d}, {0, d}])
    dark = opts[:dark] || {30, 30, 30}
    light = opts[:light] || {235, 235, 235}
    around = opts[:around] || light
    noise = opts[:noise] || 0
    n = opts[:blur] || 1

    0..(h - 1)
    |> Task.async_stream(
      fn y ->
        :rand.seed(:exsss, {y, 7, 11})

        for x <- 0..(w - 1), into: <<>> do
          at = for i <- 0..(n - 1), j <- 0..(n - 1), do: Lepton.QR.place(back, x + i + 0.5, y + j + 0.5)
          share = Enum.count(at, &dark?(&1, cells, d, opts[:dots])) / (n * n)
          {u, v} = hd(at)
          light = if u >= 0 and v >= 0 and u < d and v < d, do: light, else: around

          shade = 1 - (opts[:shade] || 0) * (1 - x / w)
          off = if noise > 0, do: :rand.uniform(2 * noise + 1) - noise - 1, else: 0
          mix = fn a, b -> round((a * share + b * (1 - share)) * shade + off) |> max(0) |> min(255) end
          {{b1, g1, r1}, {b2, g2, r2}} = {dark, light}
          <<mix.(b1, b2), mix.(g1, g2), mix.(r1, r2), 255>>
        end
      end,
      timeout: :infinity
    )
    |> Enum.map(fn {:ok, row} -> row end)
    |> IO.iodata_to_binary()
  end
end
