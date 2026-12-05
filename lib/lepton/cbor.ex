defmodule Lepton.CBOR do
  @moduledoc """
  CBOR (RFC 8949), as FIDO2's CTAP2 uses it (`Lepton.Passkeys`).

  Values: integers, `{:bytes, binary}` for byte strings (Elixir strings
  are text strings), lists, maps, `true`, `false` and `nil`. Encoding is
  CTAP2's canonical form: the shortest lengths, and a map's keys sorted
  by their encoding (shorter first, then byte by byte), so integer keys
  come out 1, 2, 3 ... Decoding also reads floats and skips tags.
  """

  import Bitwise

  # -- encoding ------------------------------------------------------------------------------

  @doc "The CBOR of `value`."
  def encode(value), do: IO.iodata_to_binary(enc(value))

  defp enc(n) when is_integer(n) and n >= 0, do: head(0, n)
  defp enc(n) when is_integer(n), do: head(1, -1 - n)
  defp enc({:bytes, b}) when is_binary(b), do: [head(2, byte_size(b)), b]
  defp enc(s) when is_binary(s), do: [head(3, byte_size(s)), s]
  defp enc(l) when is_list(l), do: [head(4, length(l)) | Enum.map(l, &enc/1)]

  defp enc(m) when is_map(m) do
    pairs = m |> Enum.map(fn {k, v} -> {encode(k), enc(v)} end) |> Enum.sort_by(fn {k, _} -> {byte_size(k), k} end)
    [head(5, map_size(m)) | Enum.map(pairs, fn {k, v} -> [k, v] end)]
  end

  defp enc(false), do: <<0xF4>>
  defp enc(true), do: <<0xF5>>
  defp enc(nil), do: <<0xF6>>
  defp enc(a) when is_atom(a), do: enc(Atom.to_string(a))

  defp head(major, n) when n < 24, do: <<major <<< 5 ||| n>>
  defp head(major, n) when n < 0x100, do: <<major <<< 5 ||| 24, n>>
  defp head(major, n) when n < 0x10000, do: <<major <<< 5 ||| 25, n::16>>
  defp head(major, n) when n < 0x100000000, do: <<major <<< 5 ||| 26, n::32>>
  defp head(major, n), do: <<major <<< 5 ||| 27, n::64>>

  # -- decoding ------------------------------------------------------------------------------

  @doc "Decode one value: `{:ok, value, rest}` or `{:error, :invalid}`."
  def decode(bin) when is_binary(bin) do
    {value, rest} = dec(bin, 0)
    {:ok, value, rest}
  catch
    :invalid -> {:error, :invalid}
  end

  # (nested past this, it's an attack, not a request)
  @max_depth 16

  defp dec(_, depth) when depth > @max_depth, do: throw(:invalid)

  defp dec(<<major::3, info::5, rest::binary>>, depth) do
    case {major, arg(info, rest)} do
      {0, {n, rest}} -> {n, rest}
      {1, {n, rest}} -> {-1 - n, rest}
      {2, {n, rest}} -> take(rest, n, &{:bytes, &1})
      {3, {n, rest}} -> take(rest, n, & &1)
      {4, {n, rest}} -> items(rest, n, depth, [])
      {5, {n, rest}} -> pairs(rest, n, depth, %{})
      {6, {_tag, rest}} -> dec(rest, depth + 1)
      {7, _} -> simple(info, rest)
    end
  end

  defp dec(_, _), do: throw(:invalid)

  defp arg(info, rest) when info < 24, do: {info, rest}
  defp arg(24, <<n, rest::binary>>), do: {n, rest}
  defp arg(25, <<n::16, rest::binary>>), do: {n, rest}
  defp arg(26, <<n::32, rest::binary>>), do: {n, rest}
  defp arg(27, <<n::64, rest::binary>>), do: {n, rest}
  # (indefinite lengths: not in CTAP2's canonical CBOR)
  defp arg(_, _), do: throw(:invalid)

  defp take(rest, n, f) when byte_size(rest) >= n, do: {f.(binary_part(rest, 0, n)), binary_part(rest, n, byte_size(rest) - n)}
  defp take(_, _, _), do: throw(:invalid)

  defp items(rest, 0, _depth, acc), do: {Enum.reverse(acc), rest}

  defp items(rest, n, depth, acc) do
    {v, rest} = dec(rest, depth + 1)
    items(rest, n - 1, depth, [v | acc])
  end

  defp pairs(rest, 0, _depth, acc), do: {acc, rest}

  defp pairs(rest, n, depth, acc) do
    {k, rest} = dec(rest, depth + 1)
    {v, rest} = dec(rest, depth + 1)
    pairs(rest, n - 1, depth, Map.put(acc, k, v))
  end

  defp simple(20, rest), do: {false, rest}
  defp simple(21, rest), do: {true, rest}
  defp simple(22, rest), do: {nil, rest}
  defp simple(23, rest), do: {nil, rest}
  defp simple(25, <<h::16, rest::binary>>), do: {half(h), rest}
  defp simple(26, <<f::float-32, rest::binary>>), do: {f, rest}
  defp simple(27, <<f::float-64, rest::binary>>), do: {f, rest}
  defp simple(_, _), do: throw(:invalid)

  defp half(h) do
    exp = h >>> 10 &&& 0x1F
    mant = h &&& 0x3FF
    sign = if (h &&& 0x8000) != 0, do: -1, else: 1

    cond do
      exp == 0 -> sign * mant * :math.pow(2, -24)
      exp == 31 -> nil
      true -> sign * (1024 + mant) * :math.pow(2, exp - 25)
    end
  end
end
