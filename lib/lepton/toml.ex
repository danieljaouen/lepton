defmodule Lepton.TOML do
  @moduledoc """
  A small TOML reader covering what configuration files use in practice:
  tables, dotted table names, strings (basic, literal, multi-line), integers
  (with `_` between digits, and in hex, octal and binary), floats, booleans
  and flat arrays.
  """

  def parse(text) do
    {table, _current, _pending} =
      text
      |> String.replace("\r\n", "\n")
      |> join_multiline()
      |> String.split("\n")
      |> Enum.reduce({%{}, [], nil}, &line/2)

    table
  end

  def read(path) do
    case File.read(path) do
      {:ok, text} -> parse(text)
      _ -> %{}
    end
  end

  # Fold """...""" values onto one line, keeping embedded newlines escaped.
  defp join_multiline(text) do
    Regex.replace(~r/"""\n?(.*?)"""/s, text, fn _, body ->
      "\"" <> (body |> String.replace("\\", "\\\\") |> String.replace("\"", "\\\"") |> String.replace("\n", "\\n")) <> "\""
    end)
  end

  defp line(raw, {table, current, nil}) do
    line = String.trim(raw)

    cond do
      line == "" or String.starts_with?(line, "#") ->
        {table, current, nil}

      m = Regex.run(~r/^\[([^\]]+)\]\s*(#.*)?$/, line) ->
        path = m |> Enum.at(1) |> String.split(".") |> Enum.map(&(&1 |> String.trim() |> String.trim("\"")))
        {table, path, nil}

      m = Regex.run(~r/^([A-Za-z0-9_\-"\.]+)\s*=\s*(.+)$/, line) ->
        [_, key, value] = m
        key = String.trim(key, "\"")
        {put(table, current ++ [key], value(String.trim(value))), current, nil}

      true ->
        {table, current, nil}
    end
  end

  defp put(table, [k], v), do: Map.put(table, k, v)
  defp put(table, [k | rest], v), do: Map.put(table, k, put(Map.get(table, k, %{}), rest, v))

  def value("\"" <> _ = s), do: basic_string(s)
  def value("'" <> rest), do: rest |> String.split("'", parts: 2) |> hd()
  def value("true" <> _), do: true
  def value("false" <> _), do: false

  def value("[" <> _ = s) do
    inner = s |> String.trim() |> String.trim_leading("[") |> String.replace(~r/\]\s*(#.*)?$/, "")

    Regex.scan(~r/"(?:[^"\\]|\\.)*"|'[^']*'|[^,\s]+/, inner)
    |> Enum.map(fn [item] -> value(item) end)
  end

  def value(s) do
    s = s |> String.split("#") |> hd() |> String.trim()

    number(s) || s
  end

  # TOML's numbers: decimal integers with `_` between digits (`1_000_000`)
  # and a sign; `0x`, `0o`, `0b` integers; floats with a fraction and/or
  # an exponent (`6.626e-34`, `1e6`). nil if `s` isn't one: a date stays
  # a string, as do `inf` and `nan` (the BEAM has no such floats).
  @dec ~S"(?:0|[1-9](?:_?\d)*)"
  @digits ~S"\d(?:_?\d)*"
  @int Regex.compile!("^[+-]?" <> @dec <> "$")
  @float Regex.compile!("^[+-]?" <> @dec <> "(?:\\." <> @digits <> ")?(?:[eE][+-]?" <> @digits <> ")?$")
  @prefixed ~r/^0(?:x[0-9A-Fa-f](?:_?[0-9A-Fa-f])*|o[0-7](?:_?[0-7])*|b[01](?:_?[01])*)$/

  @doc false
  def number(s) do
    plain = String.replace(s, "_", "")

    cond do
      Regex.match?(@int, s) ->
        String.to_integer(plain)

      Regex.match?(@prefixed, s) ->
        <<"0", base, digits::binary>> = plain
        String.to_integer(digits, %{?x => 16, ?o => 8, ?b => 2}[base])

      Regex.match?(@float, s) ->
        # (Elixir's floats need a fraction: 1e6 is 1.0e6)
        plain = String.trim_leading(plain, "+")
        plain = if String.contains?(plain, "."), do: plain, else: Regex.replace(~r/^(-?\d+)/, plain, "\\1.0")
        String.to_float(plain)

      true ->
        nil
    end
  end

  defp basic_string("\"" <> rest) do
    {chars, _} = take_string(rest, [])
    chars
  end

  defp take_string("\"" <> rest, acc), do: {acc |> Enum.reverse() |> IO.iodata_to_binary(), rest}
  defp take_string("\\n" <> rest, acc), do: take_string(rest, ["\n" | acc])
  defp take_string("\\t" <> rest, acc), do: take_string(rest, ["\t" | acc])
  defp take_string("\\\"" <> rest, acc), do: take_string(rest, ["\"" | acc])
  defp take_string("\\\\" <> rest, acc), do: take_string(rest, ["\\" | acc])

  defp take_string("\\u" <> <<hex::binary-size(4), rest::binary>>, acc),
    do: take_string(rest, [<<String.to_integer(hex, 16)::utf8>> | acc])

  defp take_string(<<c::utf8, rest::binary>>, acc), do: take_string(rest, [<<c::utf8>> | acc])
  defp take_string("", acc), do: {acc |> Enum.reverse() |> IO.iodata_to_binary(), ""}
end
