defmodule Lepton.Photon.Scaler do
  @moduledoc """
  A display's part of the desktop at another size than the display's own:
  a display with a scale (`photon display scale`), or one that mirrors a
  display of another size.

  The desktop's pixels are kept in a copy (memory of this process's,
  `Lepton.FD.mmap/5`): rows go into it (`put/2`), and `pixels/2` gives any
  rectangle of the display, made from the copy. Each display pixel is the
  average of the desktop pixels it covers, each counted by how much of it
  is covered. So at 50% it is the average of four, at 200% every desktop
  pixel is exactly four display pixels (sharp), and in between only the
  pixels on an edge are blended.

  What each column and row of the display covers is worked out once
  (`axis/4`); `Lepton.FD.scale/1` does the sums.
  """

  alias Lepton.FD

  # w, h: the desktop's part; out_w, out_h: the display pixels it fills.
  # xs, ys: {taps, bytes per entry, entries}
  defstruct [:addr, :size, :w, :h, :out_w, :out_h, :xs, :ys]

  @rw 3
  # MAP_PRIVATE | MAP_ANONYMOUS
  @anon 0x22
  # display pixels one process makes
  @band 1_000_000

  @doc """
  A scaler for `w` x `h` desktop pixels shown as `out_w` x `out_h`
  display pixels, `num / den` display pixels each. nil where the helper
  library doesn't load (not aarch64 Linux).
  """
  def open(w, h, out_w, out_h, {num, den}) do
    size = w * h * 4

    case FD.mmap(size, @rw, @anon, -1, 0) do
      {:ok, addr} ->
        %__MODULE__{addr: addr, size: size, w: w, h: h, out_w: out_w, out_h: out_h, xs: table(axis(out_w, num, den, w), 4), ys: table(axis(out_h, num, den, h), w * 4)}

      {:error, _} ->
        nil
    end
  end

  def close(nil), do: :ok
  def close(%__MODULE__{addr: addr, size: size}), do: FD.munmap(addr, size)

  @doc "Take rows `[{x, y, pixels}]` (within the copy) in."
  def put(%__MODULE__{} = s, rows) do
    for {x, y, px} <- rows, x >= 0 and y >= 0 and y < s.h and x + div(byte_size(px), 4) <= s.w, do: :ok = FD.poke(s.addr + (y * s.w + x) * 4, px)
    :ok
  end

  @doc "A rectangle of the desktop's part, at its own size: `w * h` pixels (it must be within it)."
  def read(%__MODULE__{w: w} = s, 0, y, w, h) when y >= 0 and h >= 0 and y + h <= s.h, do: FD.peek(s.addr + y * w * 4, w * h * 4)

  def read(%__MODULE__{} = s, x, y, w, h) when x >= 0 and y >= 0 and w >= 0 and h >= 0 and x + w <= s.w and y + h <= s.h,
    do: for(r <- y..(y + h - 1)//1, into: <<>>, do: FD.peek(s.addr + (r * s.w + x) * 4, w * 4))

  @doc "The display pixels `{x, y, w, h}` that show any of the desktop rectangle `rect`."
  def covering(%__MODULE__{} = s, {x, y, w, h}, {num, den}) do
    x0 = div(x * num, den)
    y0 = div(y * num, den)
    x1 = min(cdiv((x + w) * num, den), s.out_w)
    y1 = min(cdiv((y + h) * num, den), s.out_h)
    {x0, y0, max(x1 - x0, 0), max(y1 - y0, 0)}
  end

  @doc "The display rectangle `{x, y, w, h}`: its rows, `[{x, y, pixels}]`."
  def pixels(_s, {_, _, w, h}) when w <= 0 or h <= 0, do: []

  # (a big area in bands, each on a core of its own)
  def pixels(%__MODULE__{} = s, {x, y, w, h}) when w * h > @band do
    n = min(div(w * h, @band) + 1, min(4, h))

    for i <- 0..(n - 1) do
      a = div(h * i, n)
      rect = {x, y + a, w, div(h * (i + 1), n) - a}
      spawn_monitor(fn -> exit({:rows, rows(s, rect)}) end)
    end
    |> Enum.flat_map(fn {pid, ref} ->
      receive do
        {:DOWN, ^ref, :process, ^pid, {:rows, rows}} -> rows
        {:DOWN, ^ref, :process, ^pid, reason} -> exit(reason)
      end
    end)
  end

  def pixels(%__MODULE__{} = s, rect), do: rows(s, rect)

  defp rows(s, {x, y, w, h}) when x >= 0 and y >= 0 and x + w <= s.out_w and y + h <= s.out_h do
    {tx, xsize, xs} = s.xs
    {ty, ysize, ys} = s.ys
    xpart = binary_part(xs, x * xsize, w * xsize)
    ypart = binary_part(ys, y * ysize, h * ysize)
    head = 64

    job =
      <<s.addr::little-64, s.w * 4::little-64, w::little-64, h::little-64, tx::little-64, ty::little-64, head + byte_size(xpart)::little-64, 0::64,
        xpart::binary, ypart::binary>>

    out = FD.scale(job)
    for r <- 0..(h - 1), do: {x, y + r, binary_part(out, r * w * 4, w * 4)}
  end

  @doc """
  What each of `n` display pixels along one axis covers of `size` desktop
  pixels, at `num / den` display pixels a desktop pixel: `{taps,
  [{first, weights}]}`, `taps` weights each (in 256ths, 256 in all).
  """
  def axis(n, num, den, size) do
    g = Integer.gcd(num, den)
    {num, den} = {div(num, g), div(den, g)}
    # (the most desktop pixels one display pixel touches)
    taps = min(cdiv(den + num - 1, num), size)
    {taps, for(i <- 0..(n - 1)//1, do: weights(i, num, den, size, taps))}
  end

  # In units of 1/num desktop pixels: the display pixel covers i*den to
  # (i+1)*den, desktop pixel c covers c*num to (c+1)*num.
  defp weights(i, num, den, size, taps) do
    a = i * den
    b = a + den
    first = min(div(a, num), size - taps)
    last = first + taps - 1

    parts =
      for c <- first..last do
        # (past the desktop's edge, its last pixel goes on)
        to = if c == size - 1, do: b, else: min((c + 1) * num, b)
        div(max(to - max(c * num, a), 0) * 256, den)
      end

    # (what rounding down left goes to the biggest)
    top = Enum.max(parts)
    at = Enum.find_index(parts, &(&1 == top))
    {first, List.update_at(parts, at, &(&1 + 256 - Enum.sum(parts)))}
  end

  # As FD.scale/1 reads it: each entry the first pixel's byte offset and its weights.
  defp table({taps, entries}, step), do: {taps, 4 + taps * 4, for({first, ws} <- entries, into: <<>>, do: <<first * step::little-32, for(w <- ws, into: <<>>, do: <<w::little-32>>)::binary>>)}

  defp cdiv(a, b), do: div(a + b - 1, b)
end
