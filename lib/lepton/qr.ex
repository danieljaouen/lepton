defmodule Lepton.QR do
  @moduledoc """
  QR codes, read from pictures (`Lepton.Photo` shows what they say):
  `find/3` takes a picture's pixels and gives the text of each code in it,
  and where it is. `read/1` reads a code already laid out as rows of
  modules (dark or light).

  How a code is found:

    * the picture is made grey and smaller (a photo's 12 million pixels
      tell no more than 1 million do), and each pixel dark or light, by
      its surroundings (a shadow across a code doesn't hide it);
    * the three squares in a code's corners are looked for, by the widths
      of their dark and light bands along any line through the middle:
      1, 1, 3, 1, 1; then, where that finds no code, by the three in the
      middle only (a code with no light margin, on a dark page: its outer
      bands run into what's around it);
    * three that could be a code's give its size (how many modules) and
      its shape in the picture, turned, tilted or seen from the side; the
      small square near the fourth corner sharpens that;
    * each module is read where it should be, and the bits' own
      correction (Reed-Solomon) repairs what was dirty or blurred, or
      says that this wasn't a code.

  Smaller codes are looked for in more detail, then light codes on dark.
  Mirrored codes read too. Numbers, letters, bytes (UTF-8 or Latin-1) are
  read; Japanese packed as kanji (mode 8) is shown as `〓`, a character each.
  """

  import Bitwise

  # -- the tables (ISO 18004) ---------------------------------------------------------------------

  # Error correction bytes per block, and blocks, for versions 1 to 40.
  @ecc %{
    l: {7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28, 28, 28, 30, 30, 26, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30},
    m: {10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28},
    q: {13, 22, 18, 26, 18, 24, 18, 22, 20, 24, 28, 26, 24, 20, 30, 24, 28, 28, 26, 30, 28, 30, 30, 30, 30, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30},
    h: {17, 28, 22, 16, 22, 28, 26, 26, 24, 28, 24, 28, 22, 24, 24, 30, 28, 28, 26, 28, 30, 24, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30}
  }
  @blocks %{
    l: {1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8, 8, 9, 9, 10, 12, 12, 12, 13, 14, 15, 16, 17, 18, 19, 19, 20, 21, 22, 24, 25},
    m: {1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49},
    q: {1, 1, 2, 2, 4, 4, 6, 6, 8, 8, 8, 10, 12, 16, 12, 17, 16, 18, 21, 20, 23, 23, 25, 27, 29, 34, 34, 35, 38, 40, 43, 45, 48, 51, 53, 56, 59, 62, 65, 68},
    h: {1, 1, 2, 4, 4, 4, 5, 6, 8, 8, 11, 11, 16, 16, 18, 16, 19, 21, 25, 25, 25, 34, 30, 32, 35, 37, 40, 42, 45, 48, 51, 54, 57, 60, 63, 66, 70, 74, 77, 81}
  }
  @levels {:m, :l, :h, :q}
  @alnum "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:"

  # How long a picture is looked at, in milliseconds (only one full of
  # noise, or of squares, takes that long).
  @budget 5000

  # GF(256), x^8 + x^4 + x^3 + x^2 + 1.
  {exp, _} = Enum.map_reduce(0..254, 1, fn _, x -> {x, if(x >= 128, do: bxor(x * 2, 0x11D), else: x * 2)} end)
  @exp List.to_tuple(exp ++ exp ++ [1, 2])
  @log exp |> Enum.with_index() |> Enum.sort() |> Enum.map(&elem(&1, 1)) |> then(&List.to_tuple([0 | &1]))

  bch = fn data, bits, poly, size ->
    rem = Enum.reduce((size - 1)..0//-1, data <<< bits, fn i, r -> if((r >>> (i + bits) &&& 1) == 1, do: bxor(r, poly <<< i), else: r) end)
    data <<< bits ||| rem
  end

  # Each format (level and mask), with its check bits.
  @formats for data <- 0..31, do: {bxor(bch.(data, 10, 0x537, 5), 0x5412), data}

  # -- codes in a picture --------------------------------------------------------------------------

  @doc """
  The QR codes in a picture (`pixels`: BGRA, a byte each, `w` x `h`), from
  the top, those side by side from the left: `[%{text: text, corners: [{x, y}, ...]}]`, the corners its
  top left, top right, bottom right and bottom left as the code is read.
  """
  def find(pixels, w, h) when w > 0 and h > 0 and byte_size(pixels) >= w * h * 4 do
    most = max(w, h)
    until = System.monotonic_time(:millisecond) + @budget
    # (a tiny picture, perhaps a pixel a module, is made bigger first)
    sizes = if most < 400, do: [-min(div(400, most) + 1, 8)], else: Enum.uniq(for side <- [1000, 2000, 500, 4200], do: max(ceil(most / side), 1))

    sizes
    |> Enum.with_index()
    |> Enum.reduce_while([], fn {k, i}, found ->
      # The second look, closer, adds to the first (a small code beside a
      # big one); the others are for a picture where none was found.
      if (i >= 2 and found != []) or (i >= 1 and late?(until)) do
        {:halt, found}
      else
        {grey, gw, gh} = grey(pixels, w, h, k)
        scale = if k < 0, do: 1 / -k, else: k
        bits = local_bits(grey, gw, gh)
        # As codes should be; without a margin; light on dark, the same two ways.
        ways = [fn -> {bits, :whole} end] ++ if(found == [], do: [fn -> {bits, :open} end, fn -> {invert(bits), :whole} end, fn -> {invert(bits), :open} end], else: [])
        ways = ways ++ if(found == [] and i == 0, do: [fn -> {global_bits(grey), :whole} end, fn -> {global_bits(grey), :open} end], else: [])
        more = Enum.find_value(ways, [], fn way -> {bits, edges} = way.(); case(locate({bits, gw, gh, edges}, until), do: ([] -> nil; l -> l)) end)
        more = for c <- more, do: %{c | corners: for({x, y} <- c.corners, do: {x * scale, y * scale})}
        {:cont, found ++ Enum.reject(more, fn m -> Enum.any?(found, &same_place?(&1, m)) end)}
      end
    end)
    |> Enum.sort(fn a, b ->
      {ax, ay} = middle(a.corners)
      {bx, by} = middle(b.corners)
      if abs(ay - by) < dist(hd(a.corners), Enum.at(a.corners, 2)) / 3, do: ax <= bx, else: ay <= by
    end)
  end

  def find(_, _, _), do: []

  defp late?(until), do: System.monotonic_time(:millisecond) > until

  defp same_place?(a, b) do
    {ax, ay} = middle(a.corners)
    {bx, by} = middle(b.corners)
    a.text == b.text and abs(ax - bx) + abs(ay - by) < dist(hd(a.corners), Enum.at(a.corners, 2)) / 2
  end

  defp middle(ps), do: {Enum.sum(Enum.map(ps, &elem(&1, 0))) / length(ps), Enum.sum(Enum.map(ps, &elem(&1, 1))) / length(ps)}

  # -- grey, then dark and light ---------------------------------------------------------------------

  # Grey, each pixel the mean of `k` x `k` (or, `k` negative, each pixel
  # repeated): `{binary, w, h}`. Several rows at a time, on all the cores.
  defp grey(pixels, w, h, k) when k < 0 do
    k = -k

    rows =
      for y <- 0..(h - 1) do
        row = for <<b, g, r, _ <- binary_part(pixels, y * w * 4, w * 4)>>, into: <<>>, do: :binary.copy(<<(b + 2 * g + r) >>> 2>>, k)
        :binary.copy(row, k)
      end

    {IO.iodata_to_binary(rows), w * k, h * k}
  end

  defp grey(pixels, w, h, k) do
    gw = div(w, k)
    gh = div(h, k)

    rows =
      strips(gh, fn ys ->
        for y <- ys, into: <<>> do
          case for(j <- 0..(k - 1), do: binary_part(pixels, (y * k + j) * w * 4, gw * k * 4)) do
            [row] -> for <<b, g, r, _ <- row>>, into: <<>>, do: <<(b + 2 * g + r) >>> 2>>
            rows -> rows |> Enum.map(&sums(&1, k, k, 0, [])) |> Enum.zip_with(&Enum.sum/1) |> means(4 * k * k, <<>>)
          end
        end
      end)

    {IO.iodata_to_binary(rows), gw, gh}
  end

  defp sums(<<b, g, r, _, rest::binary>>, k, left, sum, acc) do
    sum = sum + b + 2 * g + r
    if left == 1, do: sums(rest, k, k, 0, [sum | acc]), else: sums(rest, k, left - 1, sum, acc)
  end

  defp sums(_, _, _, _, acc), do: acc

  # (the sums come last first: the row is put together from its end)
  defp means(sums, n, _), do: sums |> Enum.reduce([], fn s, acc -> [div(s, n) | acc] end) |> :erlang.list_to_binary()

  defp strips(h, fun) do
    n = System.schedulers_online()

    0..(h - 1)//max(div(h, n * 2), 16)
    |> Task.async_stream(fn y -> fun.(y..min(y + max(div(h, n * 2), 16) - 1, h - 1)) end, timeout: :infinity, max_concurrency: n)
    |> Enum.map(fn {:ok, r} -> r end)
  end

  # Dark (1) and light (0): each pixel against the mean around it, in
  # blocks of 8 x 8, 5 of them each way. A block all of one colour says
  # nothing itself: it's light, unless those beside it say otherwise.
  @doc false
  def local_bits(grey, w, h) do
    bw = div(w + 7, 8)
    bh = div(h + 7, 8)
    pad = fn y -> row = binary_part(grey, min(y, h - 1) * w, w); row <> :binary.copy(<<:binary.last(row)>>, bw * 8 - w) end

    stats =
      for(by <- 0..(bh - 1), do: by)
      |> Task.async_stream(fn by -> for(y <- 0..7, do: block_row(pad.(by * 8 + y), [])) |> Enum.zip_with(&block/1) |> Enum.reverse() end, timeout: :infinity)
      |> Enum.map(fn {:ok, r} -> r end)

    {points, _} =
      Enum.map_reduce(stats, nil, fn row, above ->
        {line, _} =
          Enum.map_reduce(Enum.with_index(row), nil, fn {{sum, lo, hi}, x}, left ->
            p =
              cond do
                hi - lo > 24 -> sum >>> 6
                above == nil or x == 0 -> lo >>> 1
                true ->
                  near = (elem(above, x) + 2 * left + elem(above, x - 1)) >>> 2
                  if lo < near, do: near, else: lo >>> 1
              end

            {p, p}
          end)

        line = List.to_tuple(line)
        {line, line}
      end)

    points = List.to_tuple(points)
    around = fn c, n -> max(min(c, n - 3), 2) end

    # (the sum of five across, for each row of blocks; then five rows of those)
    across =
      for by <- 0..(bh - 1) do
        row = elem(points, by)
        for(bx <- 0..(bw - 1), do: (c = around.(bx, bw); Enum.reduce((c - 2)..(c + 2), 0, fn i, s -> s + elem(row, max(min(i, bw - 1), 0)) end))) |> List.to_tuple()
      end
      |> List.to_tuple()

    strips(bh, fn bys ->
      for by <- bys do
        c = around.(by, bh)
        rows = for i <- (c - 2)..(c + 2), do: elem(across, max(min(i, bh - 1), 0))
        ts = for bx <- 0..(bw - 1), do: div(Enum.reduce(rows, 0, fn r, s -> s + elem(r, bx) end), 25)
        for y <- (by * 8)..min(by * 8 + 7, h - 1)//1, do: binary_part(against(pad.(y), ts, <<>>), 0, w)
      end
    end)
    |> IO.iodata_to_binary()
  end

  defp block_row(<<a, b, c, d, e, f, g, h, rest::binary>>, acc) do
    lo = min(min(min(a, b), min(c, d)), min(min(e, f), min(g, h)))
    hi = max(max(max(a, b), max(c, d)), max(max(e, f), max(g, h)))
    block_row(rest, [{a + b + c + d + e + f + g + h, lo, hi} | acc])
  end

  defp block_row(_, acc), do: acc

  defp block(rows), do: Enum.reduce(rows, {0, 255, 0}, fn {s, l, h}, {sum, lo, hi} -> {sum + s, min(lo, l), max(hi, h)} end)

  defp against(<<a, b, c, d, e, f, g, h, rest::binary>>, [t | ts], acc),
    do: against(rest, ts, <<acc::binary, dark(a, t), dark(b, t), dark(c, t), dark(d, t), dark(e, t), dark(f, t), dark(g, t), dark(h, t)>>)

  defp against(_, _, acc), do: acc

  defp dark(v, t) when v <= t, do: 1
  defp dark(_, _), do: 0

  # The same, against one level for the whole picture: the one that best
  # parts its pixels in two (Otsu's).
  defp global_bits(grey) do
    hist = for(<<v <- grey>>, reduce: :array.new(256, default: 0), do: (a -> :array.set(v, :array.get(v, a) + 1, a))) |> :array.to_list()
    n = byte_size(grey)
    all = hist |> Enum.with_index() |> Enum.reduce(0, fn {c, v}, s -> s + c * v end)

    {_, t, _, _} =
      hist
      |> Enum.with_index()
      |> Enum.reduce({-1, 127, 0, 0}, fn {c, v}, {best, t, below, sum} ->
        below = below + c
        sum = sum + c * v

        if below == 0 or below == n do
          {best, t, below, sum}
        else
          d = sum / below - (all - sum) / (n - below)
          between = below * (n - below) * d * d
          if between > best, do: {between, v, below, sum}, else: {best, t, below, sum}
        end
      end)

    for <<v <- grey>>, into: <<>>, do: <<dark(v, t)>>
  end

  defp invert(bits), do: :crypto.exor(bits, :binary.copy(<<1>>, byte_size(bits)))

  # (outside the picture is light: a code may reach its edge)
  defp at({bits, w, h, _}, x, y) do
    x = floor(x)
    y = floor(y)
    if x >= 0 and y >= 0 and x < w and y < h, do: :binary.at(bits, y * w + x), else: 0
  end

  # -- the corner squares ------------------------------------------------------------------------------

  defp locate({bits, w, h, _} = im, until) do
    corners =
      strips(h, fn ys ->
        # (those a row has passed are put aside: only the ones near it are looked through)
        {near, past} =
          Enum.reduce(ys, {[], []}, fn y, {near, past} ->
            {near, done} = Enum.split_with(near, fn c -> c.y + 3 * c.m + 1 > y end)
            {bits |> binary_part(y * w, w) |> runs() |> squares(im, y, near), done ++ past}
          end)

        (near ++ past) |> Enum.sort_by(&(-&1.n)) |> Enum.take(120)
      end)
      |> Enum.reduce([], fn part, all -> Enum.reduce(part, all, &merge/2) end)
      |> Enum.filter(fn c -> c.n >= max(c.m * 0.8, 2) end)
      |> Enum.sort_by(&(-&1.n))
      |> Enum.take(45)

    triples(corners) |> Enum.take(400) |> codes(im, until, MapSet.new(), [])
  end

  # A row's runs of one colour: `[{colour, start, length}]`.
  defp runs(<<c, rest::binary>>), do: runs(rest, c, 0, 1, [])
  defp runs(_), do: []
  defp runs(<<c, rest::binary>>, c, start, at, acc), do: runs(rest, c, start, at + 1, acc)
  defp runs(<<d, rest::binary>>, c, start, at, acc), do: runs(rest, d, at, at + 1, [{c, start, at - start} | acc])
  defp runs(<<>>, c, start, at, acc), do: Enum.reverse([{c, start, at - start} | acc])

  defp squares([{1, _, a}, {_, _, b}, {_, s, c}, {_, _, d}, {_, _, e} | _] = runs, im, y, seen) do
    seen = if bands?(im, a, b, c, d, e), do: square(im, s + c / 2, y + 0.5, across_bands(im, a, b, c, d, e) / 7, seen), else: seen
    squares(tl(runs), im, y, seen)
  end

  defp squares([{0, _, _} | rest], im, y, seen), do: squares(rest, im, y, seen)
  defp squares(_, _, _, seen), do: seen

  # How wide the five bands are together (without a margin, the outer two
  # don't end where the square does: from the others).
  defp across_bands({_, _, _, :whole}, a, b, c, d, e), do: a + b + c + d + e
  defp across_bands(_, _, b, c, d, _), do: (b + c + d) * 7 / 5

  defp bands?({_, _, _, :open}, a, b, c, d, e) do
    m = (b + c + d) / 5
    v = m * 0.5
    m >= 1.2 and a > v and e > v and abs(b - m) < v and abs(d - m) < v and abs(c - 3 * m) < 2 * v
  end

  defp bands?(_, a, b, c, d, e) do
    m = (a + b + c + d + e) / 7
    v = m * 0.62
    m >= 1 and abs(a - m) < v and abs(b - m) < v and abs(d - m) < v and abs(e - m) < v and abs(c - 3 * m) < 1.6 * m
  end

  # A row crosses what may be a corner square at `x`: so does the column
  # there, and the row through its middle. (One seen in the rows above is
  # only counted.)
  defp square(im, x, y, m, seen) do
    case Enum.split_while(seen, fn c -> abs(c.x - x) > c.m or abs(c.y - y) > 2 * c.m or m > 1.6 * c.m or c.m > 1.6 * m end) do
      {before, [c | rest]} ->
        before ++ [%{c | n: c.n + 1} | rest]

      _ ->
        with {tall, dy} <- across(im, x, y, 0.0, 1.0, 4 * m + 2),
             true <- tall < 14 * m and tall > 3.5 * m,
             {wide, dx} <- across(im, x, y + dy, 1.0, 0.0, 4 * m + 2) do
          merge(%{x: x + dx, y: y + dy, m: (tall + wide) / 14, n: 1}, seen)
        else
          _ -> seen
        end
    end
  end

  defp merge(new, all) do
    case Enum.split_while(all, fn c -> abs(c.x - new.x) > c.m or abs(c.y - new.y) > c.m or new.m > 1.6 * c.m or c.m > 1.6 * new.m end) do
      {before, [c | rest]} ->
        n = c.n + new.n
        mean = fn a, b -> (a * c.n + b * new.n) / n end
        before ++ [%{x: mean.(c.x, new.x), y: mean.(c.y, new.y), m: mean.(c.m, new.m), n: n} | rest]

      _ ->
        [new | all]
    end
  end

  # The bands along a line through `x`, `y` (a corner square's middle):
  # `{their width in all, how far its middle is from here}`, or nil.
  defp across(im, x, y, dx, dy, most) do
    with 1 <- at(im, x, y),
         {a1, a2, a3} <- arm(im, x, y, dx, dy, most),
         {b1, b2, b3} <- arm(im, x, y, -dx, -dy, most),
         c = a1 + b1 - 1,
         true <- bands?(im, b3, b2, c, a2, a3) do
      {across_bands(im, b3, b2, c, a2, a3), (a1 - b1) / 2}
    else
      _ -> nil
    end
  end

  defp arm(im, x, y, dx, dy, most) do
    with n1 when n1 != nil <- run(im, x, y, dx, dy, 1, 0, most),
         n2 when n2 != nil <- run(im, x + n1 * dx, y + n1 * dy, dx, dy, 0, 0, most),
         n3 when n3 != nil <- outer(im, x + (n1 + n2) * dx, y + (n1 + n2) * dy, dx, dy, n2, most),
         do: {n1, n2, n3}
  end

  # (without a margin, looked at no further than a band's width)
  defp outer({_, _, _, :open} = im, x, y, dx, dy, n2, _), do: run(im, x, y, dx, dy, 1, 0, n2) || n2
  defp outer(im, x, y, dx, dy, _, most), do: run(im, x, y, dx, dy, 1, 0, most)

  defp run(_, _, _, _, _, _, n, most) when n > most, do: nil
  defp run(im, x, y, dx, dy, colour, n, most), do: if(at(im, x + n * dx, y + n * dy) == colour, do: run(im, x, y, dx, dy, colour, n + 1, most), else: n)

  # -- three corner squares ---------------------------------------------------------------------------

  # Threes that could be one code's, the likeliest first: `{top left, top
  # right, bottom left}` (or mirrored: reading tells).
  defp triples(corners) do
    cs = corners |> Enum.with_index() |> Enum.map(fn {c, i} -> Map.put(c, :i, i) end)

    for(a <- cs, b <- cs, b.i > a.i, like?(a, b), c <- cs, c.i > b.i, like?(a, c), like?(b, c), {o, p, q} <- [{a, b, c}, {b, c, a}, {c, a, b}], t = corner(o, p, q), do: t)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {_, tl, tr, bl} -> {tl, tr, bl} end)
  end

  defp like?(a, b) do
    d = dist(a, b)
    a.m < 2.4 * b.m and b.m < 2.4 * a.m and d > 9 * min(a.m, b.m) and d < 260 * max(a.m, b.m)
  end

  # Could `o` be the top left (at what was a right angle, between sides
  # that were as long), and how well; the others in order clockwise.
  defp corner(o, p, q) do
    {op, oq} = {dist(o, p), dist(o, q)}
    cos = ((p.x - o.x) * (q.x - o.x) + (p.y - o.y) * (q.y - o.y)) / (op * oq)
    skew = abs(:math.log(op / oq))

    if abs(cos) < 0.6 and skew < 0.8 do
      turn = (p.x - o.x) * (q.y - o.y) - (p.y - o.y) * (q.x - o.x)
      {p, q} = if turn > 0, do: {p, q}, else: {q, p}
      sizes = [o.m, p.m, q.m]
      {abs(cos) + skew + :math.log(Enum.max(sizes) / Enum.min(sizes)) - min(o.n + p.n + q.n, 60) / 100, o, p, q}
    end
  end

  defp codes([], _, _, _, found), do: Enum.reverse(found)

  defp codes([{a, b, c} = t | rest], im, until, used, found) do
    cond do
      late?(until) -> Enum.reverse(found)
      Enum.any?([a, b, c], &MapSet.member?(used, &1.i)) -> codes(rest, im, until, used, found)
      got = code(im, t) -> codes(rest, im, until, Enum.reduce([a, b, c], used, &MapSet.put(&2, &1.i)), [got | found])
      true -> codes(rest, im, until, used, found)
    end
  end

  # The code those three corner squares are of, read, or nil.
  defp code(im, {tl, tr, bl}) do
    {ux, uy} = unit(tl, tr)
    {vx, vy} = unit(tl, bl)

    with {w1, _} <- across(im, tl.x, tl.y, ux, uy, 12 * tl.m),
         {w2, _} <- across(im, tr.x, tr.y, ux, uy, 12 * tr.m),
         {h1, _} <- across(im, tl.x, tl.y, vx, vy, 12 * tl.m),
         {h2, _} <- across(im, bl.x, bl.y, vx, vy, 12 * bl.m) do
      # How many modules across: the middles' distance, in modules of the
      # size they have on the way (seen from the side, they shrink: the
      # geometric mean of the two ends is exact), and the two halves.
      across = dist(tl, tr) / (:math.sqrt(w1 * w2) / 7) + 7
      down = dist(tl, bl) / (:math.sqrt(h1 * h2) / 7) + 7
      n = (across + down) / 2

      far = far_corner(im, {tl, tr, bl}, {ux, uy}, {vx, vy})

      # Which of the sizes near that: the one whose dotted lines, between
      # the corner squares, are there.
      if(across / down < 1.5 and down / across < 1.5, do: 1..40, else: [])
      |> Enum.map(&(17 + 4 * &1))
      |> Enum.filter(&(abs(&1 - n) <= 4 + n * 0.15))
      |> Enum.map(fn d -> {guesses({tl, tr, bl}, far, d) |> Enum.map(fn {_, m} -> score(im, m, dots(d)) end) |> Enum.max(), d} end)
      |> Enum.filter(fn {s, _} -> s > 0.7 end)
      |> Enum.sort(:desc)
      |> Enum.take(3)
      |> Enum.find_value(fn {_, d} -> fit(im, {tl, tr, bl}, far, d) end)
    else
      _ -> nil
    end
  end

  # Where the fourth corner is: where the right side of the top right
  # square and the bottom side of the bottom left one, carried on, meet.
  # (Seen from the side, a code isn't a parallelogram.)
  defp far_corner(im, {_, tr, bl}, u, v) do
    with {a, b} <- side(im, tr, u, v), {c, d} <- side(im, bl, v, u), do: meet(a, b, c, d), else: (_ -> nil)
  end

  # Two points on the side of corner square `c` that faces `out`; the side
  # runs about along `{ax, ay}`. First from two lines through the square's
  # dark middle, which tell its true direction (seen from the side, it
  # isn't the opposite side's); then from as far apart as the square is.
  defp side(im, c, {ox, oy} = out, {ax, ay}) do
    with {wide, _} <- across(im, c.x, c.y, ox, oy, 12 * c.m),
         {tall, _} <- across(im, c.x, c.y, ax, ay, 12 * c.m),
         near = tall / 7,
         {_, _} = p <- leaves(im, {c.x - near * ax, c.y - near * ay}, out, wide),
         {_, _} = q <- leaves(im, {c.x + near * ax, c.y + near * ay}, out, wide),
         true <- dist(p, q) > 0.5 do
      {px, py} = p
      {qx, qy} = q
      l = dist(p, q)
      {dx, dy} = {(qx - px) / l * 2.9 * near, (qy - py) / l * 2.9 * near}
      # (without a margin: along the light band, whose outer side shows)
      reach = if elem(im, 3) == :open, do: 0.66, else: 1
      far = fn k -> edge(im, {c.x + k * reach * dx, c.y + k * reach * dy}, out, wide) end

      case {far.(-1), far.(1)} do
        {{_, _} = p, {_, _} = q} -> {p, q}
        _ -> {p, q}
      end
    else
      _ -> nil
    end
  end

  # From inside the dark middle, out past the light band and the dark one.
  defp leaves(im, {x, y}, {ox, oy}, wide) do
    with 1 <- at(im, x, y), {a, b, c} <- arm(im, x, y, ox, oy, wide) do
      n = a + b - 0.5 + if(elem(im, 3) == :open, do: wide / 7, else: c)
      {x + n * ox, y + n * oy}
    else
      _ -> nil
    end
  end

  # From inside the dark band, out of it. (Or the light one, and as much
  # again as the dark one is wide.)
  defp edge({_, _, _, :open} = im, {x, y}, {ox, oy}, wide) do
    n = Enum.find(0..ceil(2 * wide), fn i -> at(im, x + i * ox / 2, y + i * oy / 2) == 1 end)
    if n && n / 2 > 0.2 * wide && n / 2 < 0.6 * wide, do: {x + ((n - 0.5) / 2 + wide / 7) * ox, y + ((n - 0.5) / 2 + wide / 7) * oy}
  end

  defp edge(im, {x, y}, {ox, oy}, wide) do
    n = Enum.find(0..ceil(2 * wide), fn i -> at(im, x + i * ox / 2, y + i * oy / 2) == 0 end)
    if n && n / 2 > 0.3 * wide && n / 2 < 0.8 * wide, do: {x + (n - 0.5) * ox / 2, y + (n - 0.5) * oy / 2}
  end

  defp meet({x1, y1}, {x2, y2}, {x3, y3}, {x4, y4}) do
    d = (x1 - x2) * (y3 - y4) - (y1 - y2) * (x3 - x4)

    if abs(d) > 1.0e-6 do
      a = x1 * y2 - y1 * x2
      b = x3 * y4 - y3 * x4
      {(a * (x3 - x4) - (x1 - x2) * b) / d, (a * (y3 - y4) - (y1 - y2) * b) / d}
    end
  end

  # The shapes the three corner squares and a fourth point give: `{{that
  # point in modules, in the picture}, mapping}`. The fourth: where the
  # sides meet, and where it would be in a code seen straight on.
  defp guesses({tl, tr, bl} = three, far, d) do
    flat = {{d - 3.5, d - 3.5}, {tr.x + bl.x - tl.x, tr.y + bl.y - tl.y}}
    for g <- if(far, do: [{{d * 1.0, d * 1.0}, far}, flat], else: [flat]), m = with_fourth(three, d, g), do: {g, m}
  end

  defp with_fourth({tl, tr, bl}, d, {m, p}) do
    mapping([{3.5, 3.5}, {d - 3.5, 3.5}, {3.5, d - 3.5}, m], [{tl.x, tl.y}, {tr.x, tr.y}, {bl.x, bl.y}, p])
  end

  # The code as `d` x `d` modules: the ways its shape could lie in the
  # picture, the one its fixed patterns fit best first.
  defp fit(im, three, far, d) do
    guesses = guesses(three, far, d)
    map = &with_fourth(three, d, &1)

    # (the small square near the fourth corner: there from version 2)
    sharp = if d >= 25, do: for({_, m} <- guesses, p = small_square(im, m, d), g = {{d - 6.5, d - 6.5}, p}, m = map.(g), do: {g, m}), else: []
    fixed = fixed(d)

    tried =
      Enum.uniq(sharp ++ guesses)
      |> Enum.map(fn {g, m} -> {score(im, m, fixed), g, m} end)
      |> Enum.sort_by(&elem(&1, 0), :desc)

    case tried do
      [{best, g, m} | _] when best > 0.7 ->
        Enum.find_value(tried, fn {s, _, m} -> s > 0.7 && sampled(im, m, d) end) || nudged(im, map, g, {best, m}, fixed, d)

      _ ->
        nil
    end
  end

  # Not read: the fourth corner moved a little, whichever way the fixed
  # patterns fit better, and read again.
  defp nudged(im, map, {m, {x, y}}, {best, now}, fixed, d) do
    {x0, y0} = place(now, d / 2, d / 2)
    {x1, y1} = place(now, d / 2 + 1, d / 2)
    step = max(dist({x0, y0}, {x1, y1}), 1.0)

    for(dx <- -3..3, dy <- -3..3, {dx, dy} != {0, 0}, new = map.({m, {x + dx * step * 0.5, y + dy * step * 0.5}}), do: {score(im, new, fixed), new})
    |> Enum.filter(fn {s, _} -> s >= best - 0.03 end)
    |> Enum.sort_by(&elem(&1, 0), :desc)
    |> Enum.take(8)
    |> Enum.find_value(fn {_, new} -> sampled(im, new, d) end)
  end

  # A 5 x 5 square, dark, light inside and dark in the middle, near where
  # `map` has it: its middle, or nil.
  defp small_square(im, map, d) do
    {cx, cy} = place(map, d - 6.5, d - 6.5)
    {ax, ay} = place(map, d - 5.5, d - 6.5)
    {bx, by} = place(map, d - 6.5, d - 5.5)
    {ux, uy, vx, vy} = {ax - cx, ay - cy, bx - cx, by - cy}
    m = max(dist({0, 0}, {ux, uy}), dist({0, 0}, {vx, vy}))
    reach = m * (2.5 + d * 0.05)
    step = max(m / 4, 0.5)
    n = ceil(reach / step)
    spots = for j <- -2..2, i <- -2..2, do: {i * ux + j * vx, i * uy + j * vy, if(max(abs(i), abs(j)) == 1, do: 0, else: 1)}

    if m > 0.8 and n < 80 do
      {best, where} =
        for(i <- -n..n, j <- -n..n, do: {cx + i * step, cy + j * step})
        |> Enum.reduce({20, []}, fn {x, y}, {best, where} ->
          # (its middle first: most places fail there)
          s = if at(im, x, y) == 1, do: Enum.count(spots, fn {dx, dy, c} -> at(im, x + dx, y + dy) == c end), else: 0

          cond do
            s > best -> {s, [{x, y}]}
            s == best and where != [] -> {best, [{x, y} | where]}
            true -> {best, where}
          end
        end)

      if best > 20 and where != [] do
        near = Enum.min_by(where, &dist(&1, {cx, cy}))
        middle(Enum.filter(where, &(dist(&1, near) < 1.5 * m)))
      end
    end
  end

  # The modules that are the same in every code of this size: the corner
  # squares, the dotted lines between them, the small squares.
  defp fixed(d) do
    square = fn cx, cy -> for(j <- -3..3, i <- -3..3, do: {cx + i, cy + j, if(max(abs(i), abs(j)) == 2, do: 0, else: 1)}) end
    small = for {x, y} <- small_squares(div(d - 17, 4)), j <- -2..2, i <- -2..2, do: {x + i, y + j, if(max(abs(i), abs(j)) == 1, do: 0, else: 1)}
    square.(3, 3) ++ square.(d - 4, 3) ++ square.(3, d - 4) ++ dots(d) ++ small
  end

  defp dots(d), do: for(i <- 8..(d - 9), p <- [{i, 6, 1 - rem(i, 2)}, {6, i, 1 - rem(i, 2)}], do: p)

  defp score(im, map, fixed) do
    Enum.count(fixed, fn {x, y, c} -> {px, py} = place(map, x + 0.5, y + 0.5); at(im, px, py) == c end) / length(fixed)
  end

  defp sampled(im, map, d) do
    {x0, y0} = place(map, d / 2, d / 2)
    {x1, y1} = place(map, d / 2 + 1, d / 2)
    # (a module more than a few pixels wide: five of them, and the most have it)
    around = if dist({x0, y0}, {x1, y1}) >= 3.5, do: [{0.5, 0.5}, {0.3, 0.3}, {0.7, 0.3}, {0.3, 0.7}, {0.7, 0.7}], else: [{0.5, 0.5}]
    most = div(length(around), 2)

    modules =
      for y <- 0..(d - 1), x <- 0..(d - 1), into: <<>> do
        n = Enum.reduce(around, 0, fn {i, j}, n -> {px, py} = place(map, x + i, y + j); n + at(im, px, py) end)
        if n > most, do: <<1>>, else: <<0>>
      end

    case read(modules, d) do
      {:ok, text} -> %{text: text, corners: for({x, y} <- [{0, 0}, {d, 0}, {d, d}, {0, d}], do: place(map, x, y))}
      :error -> nil
    end
  end

  defp unit(a, b), do: (d = dist(a, b); {(b.x - a.x) / d, (b.y - a.y) / d})
  defp dist(%{x: ax, y: ay}, %{x: bx, y: by}), do: dist({ax, ay}, {bx, by})
  defp dist({ax, ay}, {bx, by}), do: :math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by))

  # -- perspective ----------------------------------------------------------------------------------------

  @doc false
  # The mapping (a homography) taking four points to four others, or nil.
  def mapping(from, to) do
    rows =
      Enum.zip(from, to)
      |> Enum.flat_map(fn {{x, y}, {u, v}} -> [[x, y, 1, 0, 0, 0, -u * x, -u * y, u], [0, 0, 0, x, y, 1, -v * x, -v * y, v]] end)

    case solve(rows, 0, 8) do
      nil -> nil
      list -> List.to_tuple(list)
    end
  end

  # Gauss and Jordan: `rows` each end with their right-hand side.
  defp solve(rows, n, n), do: Enum.map(rows, &List.last/1)

  defp solve(rows, i, n) do
    {done, left} = Enum.split(rows, i)
    pivot = Enum.max_by(left, &abs(Enum.at(&1, i)))
    p = Enum.at(pivot, i)

    if abs(p) < 1.0e-9 do
      nil
    else
      pivot_row = Enum.map(pivot, &(&1 / p))
      clear = fn row -> f = Enum.at(row, i); Enum.zip_with(row, pivot_row, fn a, b -> a - f * b end) end
      solve(Enum.map(done, clear) ++ [pivot_row | left |> List.delete(pivot) |> Enum.map(clear)], i + 1, n)
    end
  end

  @doc false
  def place({a, b, c, d, e, f, g, h}, x, y) do
    w = g * x + h * y + 1
    w = if abs(w) < 1.0e-9, do: 1.0e-9, else: w
    {(a * x + b * y + c) / w, (d * x + e * y + f) / w}
  end

  # -- reading the modules ----------------------------------------------------------------------------------

  @doc """
  The text of a code given as rows of modules (true, or 1, dark):
  `{:ok, text}` or `:error`.
  """
  def read(rows) when is_list(rows) do
    d = length(rows)
    modules = for row <- rows, m <- row, into: <<>>, do: if(m in [true, 1], do: <<1>>, else: <<0>>)
    if d in 21..177 and rem(d, 4) == 1 and byte_size(modules) == d * d, do: read(modules, d), else: :error
  end

  defp read(modules, d) do
    mirrored = fn -> for x <- 0..(d - 1), y <- 0..(d - 1), into: <<>>, do: <<:binary.at(modules, y * d + x)>> end
    with :error <- read_as(modules, d), do: read_as(mirrored.(), d)
  end

  defp read_as(modules, d) do
    version = div(d - 17, 4)

    with {_, format} <- format(modules, d),
         level = elem(@levels, format >>> 3),
         {:ok, data} <- modules |> codewords(d, version, format &&& 7) |> corrected(version, level),
         do: text(data, version),
         else: (_ -> :error)
  end

  # The level and mask, written twice: the copy nearest one of the 32 there are.
  defp format(modules, d) do
    get = fn x, y -> :binary.at(modules, y * d + x) end
    one = for(i <- 0..5, do: {8, i}) ++ [{8, 7}, {8, 8}, {7, 8}] ++ for(i <- 9..14, do: {14 - i, 8})
    two = for(i <- 0..7, do: {d - 1 - i, 8}) ++ for(i <- 8..14, do: {8, d - 15 + i})
    bits = fn places -> places |> Enum.with_index() |> Enum.reduce(0, fn {{x, y}, i}, b -> b ||| get.(x, y) <<< i end) end
    [nearest(@formats, bits.(one), 3), nearest(@formats, bits.(two), 3)] |> Enum.reject(&is_nil/1) |> Enum.min(fn -> nil end)
  end

  # `{bits different, value}` of the nearest code word, at most `most` bits away.
  defp nearest(table, bits, most) do
    {off, v} = table |> Enum.map(fn {code, v} -> {ones(bxor(code, bits)), v} end) |> Enum.min()
    if off <= most, do: {off, v}
  end

  defp ones(0), do: 0
  defp ones(n), do: (n &&& 1) + ones(n >>> 1)

  @doc false
  # The middles of the small squares, along one side (and so the other).
  def small_places(1), do: []

  def small_places(v) do
    n = div(v, 7) + 2
    step = if v == 32, do: 26, else: ceil((4 * v + 4) / (2 * n - 2)) * 2
    [6 | for(i <- (n - 2)..0//-1, do: 4 * v + 10 - i * step)]
  end

  defp small_squares(v) do
    places = small_places(v)
    last = List.last(places)
    for y <- places, x <- places, {x, y} not in [{6, 6}, {last, 6}, {6, last}], do: {x, y}
  end

  # The bytes, in the order they are written: up and down, two modules wide,
  # from the right, past what is the same in every code, the mask taken off.
  defp codewords(modules, d, version, mask) do
    squares = small_squares(version) |> Enum.flat_map(fn {x, y} -> for(j <- -2..2, i <- -2..2, do: {x + i, y + j}) end) |> MapSet.new()

    bits =
      for right <- Enum.map((d - 1)..1//-2, &if(&1 <= 6, do: &1 - 1, else: &1)), right > 0, i <- 0..(d - 1), j <- 0..1, into: <<>> do
        x = right - j
        y = if (right + 1 &&& 2) == 0, do: d - 1 - i, else: i

        if taken?(x, y, d, version) or MapSet.member?(squares, {x, y}) do
          <<>>
        else
          m = :binary.at(modules, y * d + x)
          if masked?(mask, x, y), do: <<(1 - m)::1>>, else: <<m::1>>
        end
      end

    whole = div(bit_size(bits), 8)
    <<bytes::binary-size(^whole), _::bits>> = bits
    bytes
  end

  defp taken?(x, y, d, version) do
    (x < 9 and y < 9) or (x >= d - 8 and y < 9) or (x < 9 and y >= d - 8) or x == 6 or y == 6 or
      (version >= 7 and ((x >= d - 11 and y < 6) or (y >= d - 11 and x < 6)))
  end

  defp masked?(0, x, y), do: rem(x + y, 2) == 0
  defp masked?(1, _, y), do: rem(y, 2) == 0
  defp masked?(2, x, _), do: rem(x, 3) == 0
  defp masked?(3, x, y), do: rem(x + y, 3) == 0
  defp masked?(4, x, y), do: rem(div(x, 3) + div(y, 2), 2) == 0
  defp masked?(5, x, y), do: rem(x * y, 2) + rem(x * y, 3) == 0
  defp masked?(6, x, y), do: rem(rem(x * y, 2) + rem(x * y, 3), 2) == 0
  defp masked?(7, x, y), do: rem(rem(x + y, 2) + rem(x * y, 3), 2) == 0

  @doc false
  # The blocks of a version and level: `[{bytes of data, bytes of correction}]`
  # (the longer ones last).
  def blocks(version, level) do
    ecc = elem(@ecc[level], version - 1)
    n = elem(@blocks[level], version - 1)
    d = 4 * version + 17
    places = length(small_places(version))
    # (the modules left for bytes: all but the corners, the dotted lines,
    # the small squares, the format and the version)
    small = if places == 0, do: 0, else: 25 * (places * places - 3) - 10 * (places - 2)
    total = div(d * d - 3 * 64 - 2 * (d - 16) - 31 - small - if(version >= 7, do: 36, else: 0), 8)
    short = n - rem(total, n)
    for i <- 0..(n - 1), do: {div(total, n) - ecc + if(i < short, do: 0, else: 1), ecc}
  end

  # The blocks the bytes are dealt out to in turn, each corrected: the data.
  defp corrected(bytes, version, level) do
    sizes = blocks(version, level) |> Enum.with_index()
    {{longest, ecc}, last} = List.last(sizes)
    order = for(i <- 1..longest, {{size, _}, b} <- sizes, i <= size, do: b) ++ for(_ <- 1..ecc, b <- 0..last, do: b)
    blocks = Enum.zip(order, :binary.bin_to_list(bytes)) |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    Enum.reduce_while(0..last, {:ok, []}, fn b, {:ok, acc} ->
      case correct(blocks[b], ecc) do
        {:ok, block} -> {:cont, {:ok, [acc | Enum.drop(block, -ecc)]}}
        :error -> {:halt, :error}
      end
    end)
    |> case do
      {:ok, data} -> {:ok, IO.iodata_to_binary(data)}
      :error -> :error
    end
  end

  # -- Reed-Solomon --------------------------------------------------------------------------------------------

  defp mul(0, _), do: 0
  defp mul(_, 0), do: 0
  defp mul(a, b), do: elem(@exp, elem(@log, a) + elem(@log, b))
  defp inv(a), do: elem(@exp, 255 - elem(@log, a))
  defp power(n), do: elem(@exp, Integer.mod(n, 255))

  # (a polynomial's value at `x`, its coefficients from the highest)
  defp value(poly, x), do: Enum.reduce(poly, 0, fn c, acc -> bxor(mul(acc, x), c) end)

  defp syndromes(block, ecc), do: for(i <- 0..(ecc - 1), do: value(block, power(i)))

  # A block with at most `ecc / 2` bytes wrong, put right.
  defp correct(block, ecc) do
    case syndromes(block, ecc) do
      s when s != [] ->
        if Enum.all?(s, &(&1 == 0)), do: {:ok, block}, else: repair(block, ecc, s)
    end
  end

  defp repair(block, ecc, s) do
    {locator, errors} = locator(s)
    n = length(block)
    # (where the locator is zero, from the last byte, is a byte wrong)
    wrong = for p <- 0..(n - 1), value(Enum.reverse(locator), power(-p)) == 0, do: p

    if errors * 2 > ecc or length(wrong) != errors do
      :error
    else
      omega = times(s, locator) |> Enum.take(ecc) |> Enum.reverse()
      slope = locator |> Enum.drop(1) |> Enum.with_index() |> Enum.map(fn {c, i} -> if(rem(i, 2) == 0, do: c, else: 0) end) |> Enum.reverse()

      fixes =
        for p <- wrong, into: %{} do
          x = power(-p)
          {n - 1 - p, mul(power(p), mul(value(omega, x), inv(max(value(slope, x), 1))))}
        end

      block = block |> Enum.with_index() |> Enum.map(fn {b, i} -> bxor(b, Map.get(fixes, i, 0)) end)
      if Enum.all?(syndromes(block, ecc), &(&1 == 0)), do: {:ok, block}, else: :error
    end
  end

  # Berlekamp and Massey: the error locator (from the lowest), and how many errors.
  defp locator(s) do
    sv = List.to_tuple(s)

    {c, _, l, _, _} =
      Enum.reduce(0..(tuple_size(sv) - 1), {[1], [1], 0, 1, 1}, fn i, {c, b, l, m, last} ->
        d = c |> Enum.take(l + 1) |> Enum.with_index() |> Enum.reduce(0, fn {cj, j}, acc -> if(i >= j, do: bxor(acc, mul(cj, elem(sv, i - j))), else: acc) end)

        if d == 0 do
          {c, b, l, m + 1, last}
        else
          f = mul(d, inv(last))
          next = add(c, List.duplicate(0, m) ++ Enum.map(b, &mul(&1, f)))
          if 2 * l <= i, do: {next, c, i + 1 - l, 1, d}, else: {next, b, l, m + 1, last}
        end
      end)

    {Enum.take(c, l + 1), l}
  end

  defp add([a | as], [b | bs]), do: [bxor(a, b) | add(as, bs)]
  defp add(as, []), do: as
  defp add([], bs), do: bs

  defp times(a, b), do: a |> Enum.with_index() |> Enum.reduce([], fn {x, i}, acc -> add(acc, List.duplicate(0, i) ++ Enum.map(b, &mul(&1, x))) end)

  # -- the text --------------------------------------------------------------------------------------------------

  defp text(data, version) do
    size = if version < 10, do: 0, else: if(version < 27, do: 1, else: 2)

    with {:ok, parts} <- segments(data, size, []) do
      whole = parts |> Enum.map(&elem(&1, 1)) |> IO.iodata_to_binary()
      # (bytes are UTF-8, as everyone writes them, or else Latin-1, as the standard has it)
      if String.valid?(whole), do: {:ok, whole}, else: {:ok, Enum.map_join(parts, fn {:bytes, b} -> if(String.valid?(b), do: b, else: :unicode.characters_to_binary(b, :latin1)); {_, t} -> t end)}
    end
  end

  defp segments(<<1::4, rest::bits>>, s, acc), do: numbers(rest, elem({10, 12, 14}, s), s, acc)
  defp segments(<<2::4, rest::bits>>, s, acc), do: letters(rest, elem({9, 11, 13}, s), s, acc)

  defp segments(<<4::4, rest::bits>>, s, acc) do
    c = elem({8, 16, 16}, s)

    case rest do
      <<n::size(^c), b::binary-size(n), rest::bits>> -> segments(rest, s, [{:bytes, b} | acc])
      _ -> :error
    end
  end

  defp segments(<<8::4, rest::bits>>, s, acc) do
    c = elem({8, 10, 12}, s)

    case rest do
      <<n::size(^c), _::size(n)-unit(13), rest::bits>> -> segments(rest, s, [{:text, String.duplicate("〓", n)} | acc])
      _ -> :error
    end
  end

  # (which character set: what the bytes look like says it better)
  defp segments(<<7::4, 0::1, _::7, rest::bits>>, s, acc), do: segments(rest, s, acc)
  defp segments(<<7::4, 2::2, _::14, rest::bits>>, s, acc), do: segments(rest, s, acc)
  defp segments(<<7::4, 6::3, _::21, rest::bits>>, s, acc), do: segments(rest, s, acc)
  # (one of several codes that make up a text; the marks of product codes)
  defp segments(<<3::4, _::16, rest::bits>>, s, acc), do: segments(rest, s, acc)
  defp segments(<<5::4, rest::bits>>, s, acc), do: segments(rest, s, acc)
  defp segments(<<9::4, _::8, rest::bits>>, s, acc), do: segments(rest, s, acc)
  defp segments(<<0::4, _::bits>>, _, acc), do: {:ok, Enum.reverse(acc)}
  defp segments(rest, _, acc) when bit_size(rest) < 4, do: {:ok, Enum.reverse(acc)}
  defp segments(_, _, _), do: :error

  defp numbers(rest, c, s, acc) do
    case rest do
      <<n::size(^c), rest::bits>> -> digits(rest, n, s, acc, [])
      _ -> :error
    end
  end

  defp digits(<<v::10, rest::bits>>, n, s, acc, ds) when n >= 3 and v < 1000, do: digits(rest, n - 3, s, acc, [ds | String.pad_leading("#{v}", 3, "0")])
  defp digits(<<v::7, rest::bits>>, 2, s, acc, ds) when v < 100, do: digits(rest, 0, s, acc, [ds | String.pad_leading("#{v}", 2, "0")])
  defp digits(<<v::4, rest::bits>>, 1, s, acc, ds) when v < 10, do: digits(rest, 0, s, acc, [ds | "#{v}"])
  defp digits(rest, 0, s, acc, ds), do: segments(rest, s, [{:text, IO.iodata_to_binary(ds)} | acc])
  defp digits(_, _, _, _, _), do: :error

  defp letters(rest, c, s, acc) do
    case rest do
      <<n::size(^c), rest::bits>> -> pairs(rest, n, s, acc, [])
      _ -> :error
    end
  end

  defp pairs(<<v::11, rest::bits>>, n, s, acc, ls) when n >= 2 and v < 2025, do: pairs(rest, n - 2, s, acc, [ls, :binary.at(@alnum, div(v, 45)), :binary.at(@alnum, rem(v, 45))])
  defp pairs(<<v::6, rest::bits>>, 1, s, acc, ls) when v < 45, do: pairs(rest, 0, s, acc, [ls, :binary.at(@alnum, v)])
  defp pairs(rest, 0, s, acc, ls), do: segments(rest, s, [{:text, IO.iodata_to_binary(ls)} | acc])
  defp pairs(_, _, _, _, _), do: :error
end
