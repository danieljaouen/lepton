defmodule Lepton.Coreutils.Blake2b do
  @moduledoc """
  BLAKE2b (RFC 7693) with any digest length from 1 to 64 bytes, for
  `b2sum -l`: OTP's :crypto has only the 64-byte one, and a shorter
  BLAKE2b is a hash of its own, not a truncated one.
  """

  import Bitwise

  @mask 0xFFFFFFFFFFFFFFFF
  @iv {0x6A09E667F3BCC908, 0xBB67AE8584CAA73B, 0x3C6EF372FE94F82B, 0xA54FF53A5F1D36F1,
       0x510E527FADE682D1, 0x9B05688C2B3E6C1F, 0x1F83D9ABFB41BD6B, 0x5BE0CD19137E2179}
  @sigma {
    {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15},
    {14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3},
    {11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4},
    {7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8},
    {9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13},
    {2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9},
    {12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11},
    {13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10},
    {6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5},
    {10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0}
  }

  @doc "The BLAKE2b digest of `data`, `outlen` bytes long (no key)."
  def hash(data, outlen \\ 64) when outlen in 1..64 do
    h = @iv |> Tuple.to_list() |> List.to_tuple()
    h = put_elem(h, 0, bxor(elem(h, 0), bxor(0x01010000, outlen)))
    h = blocks(data, h, 0)
    h |> Tuple.to_list() |> Enum.map_join(&<<&1::little-64>>) |> binary_part(0, outlen)
  end

  # (the last block, full or not, is the final one; empty data: one zero block)
  defp blocks(data, h, t) when byte_size(data) <= 128 do
    block = data <> :binary.copy(<<0>>, 128 - byte_size(data))
    compress(h, block, t + byte_size(data), true)
  end

  defp blocks(<<block::binary-128, rest::binary>>, h, t), do: blocks(rest, compress(h, block, t + 128, false), t + 128)

  defp compress(h, block, t, last) do
    m = for(<<w::little-64 <- block>>, do: w) |> List.to_tuple()
    v = Tuple.to_list(h) ++ Tuple.to_list(@iv)
    v = List.to_tuple(v)
    v = put_elem(v, 12, bxor(elem(v, 12), t &&& @mask))
    v = put_elem(v, 13, bxor(elem(v, 13), t >>> 64))
    v = if last, do: put_elem(v, 14, bxor(elem(v, 14), @mask)), else: v

    v =
      Enum.reduce(0..11, v, fn r, v ->
        s = elem(@sigma, rem(r, 10))
        v
        |> g(0, 4, 8, 12, elem(m, elem(s, 0)), elem(m, elem(s, 1)))
        |> g(1, 5, 9, 13, elem(m, elem(s, 2)), elem(m, elem(s, 3)))
        |> g(2, 6, 10, 14, elem(m, elem(s, 4)), elem(m, elem(s, 5)))
        |> g(3, 7, 11, 15, elem(m, elem(s, 6)), elem(m, elem(s, 7)))
        |> g(0, 5, 10, 15, elem(m, elem(s, 8)), elem(m, elem(s, 9)))
        |> g(1, 6, 11, 12, elem(m, elem(s, 10)), elem(m, elem(s, 11)))
        |> g(2, 7, 8, 13, elem(m, elem(s, 12)), elem(m, elem(s, 13)))
        |> g(3, 4, 9, 14, elem(m, elem(s, 14)), elem(m, elem(s, 15)))
      end)

    for(i <- 0..7, do: bxor(elem(h, i), bxor(elem(v, i), elem(v, i + 8)))) |> List.to_tuple()
  end

  defp g(v, a, b, c, d, x, y) do
    va = elem(v, a) + elem(v, b) + x &&& @mask
    vd = rotr(bxor(elem(v, d), va), 32)
    vc = elem(v, c) + vd &&& @mask
    vb = rotr(bxor(elem(v, b), vc), 24)
    va = va + vb + y &&& @mask
    vd = rotr(bxor(vd, va), 16)
    vc = vc + vd &&& @mask
    vb = rotr(bxor(vb, vc), 63)
    v |> put_elem(a, va) |> put_elem(b, vb) |> put_elem(c, vc) |> put_elem(d, vd)
  end

  defp rotr(x, n), do: (x >>> n ||| x <<< (64 - n)) &&& @mask
end
