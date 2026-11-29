defmodule Lepton.IRC.Message do
  @moduledoc """
  IRC messages (RFC 1459/2812, with IRCv3 message tags): parsing a line,
  making one, and the text inside them (CTCP ACTION, mIRC's formatting
  codes).

  A message is `%{tags, prefix, nick, command, params}`: `prefix` the
  whole source (`nick!user@host`, or a server's name), `nick` its nick
  part, `command` upper-cased (`"PRIVMSG"`, `"001"`), `params` the
  parameters with the trailing one last.
  """

  defstruct tags: %{}, prefix: nil, nick: nil, command: nil, params: []

  @doc "Parse one line (without its CRLF)."
  def parse(line) do
    line = String.trim_trailing(line, "\r\n") |> String.trim_trailing("\n") |> String.trim_trailing("\r")
    {tags, line} = take_tags(line)
    {prefix, line} = take_prefix(line)
    {command, params} = take_params(line)
    nick = prefix && prefix |> String.split("!", parts: 2) |> hd()
    %__MODULE__{tags: tags, prefix: prefix, nick: nick, command: String.upcase(command || ""), params: params}
  end

  defp take_tags("@" <> rest) do
    [tags, rest] = split_space(rest)

    map =
      for t <- String.split(tags, ";", trim: true), into: %{} do
        case String.split(t, "=", parts: 2) do
          [k, v] -> {k, unescape_tag(v)}
          [k] -> {k, true}
        end
      end

    {map, rest}
  end

  defp take_tags(line), do: {%{}, line}

  defp unescape_tag(v) do
    Regex.replace(~r/\\(.)/, v, fn _, c ->
      case c do
        ":" -> ";"
        "s" -> " "
        "r" -> "\r"
        "n" -> "\n"
        "\\" -> "\\"
        other -> other
      end
    end)
  end

  defp take_prefix(":" <> rest) do
    [prefix, rest] = split_space(rest)
    {prefix, rest}
  end

  defp take_prefix(line), do: {nil, line}

  defp take_params(line) do
    case split_space(line) do
      [command, ""] -> {command, []}
      [command, rest] -> {command, params(rest, [])}
    end
  end

  defp params(":" <> trailing, acc), do: Enum.reverse([trailing | acc])
  defp params("", acc), do: Enum.reverse(acc)

  defp params(rest, acc) do
    [p, rest] = split_space(rest)
    params(rest, [p | acc])
  end

  defp split_space(s) do
    case String.split(String.trim_leading(s, " "), " ", parts: 2) do
      [a, b] -> [a, String.trim_leading(b, " ")]
      [a] -> [a, ""]
    end
  end

  @doc """
  A line to send: `command` and `params`, the last one as the trailing
  parameter when it needs to be (spaces, a leading `:`, or empty).
  CR, LF and NUL are taken out (they'd end the line, or more).
  """
  def build(command, params \\ []) do
    params = Enum.map(params, &String.replace(to_string(&1), ~r/[\r\n\0]/, " "))

    case Enum.split(params, -1) do
      {[], []} ->
        command

      {middle, [last]} ->
        last = if last == "" or String.contains?(last, " ") or String.starts_with?(last, ":"), do: ":" <> last, else: last
        Enum.join([command | middle] ++ [last], " ")
    end
  end

  @doc "When it was sent: the `server-time` tag, else now (UTC)."
  def time(%__MODULE__{tags: %{"time" => t}}) do
    case DateTime.from_iso8601(t) do
      {:ok, dt, _} -> dt
      _ -> DateTime.utc_now()
    end
  end

  def time(_), do: DateTime.utc_now()

  @doc "A CTCP message in `text` (`\\x01ACTION waves\\x01`): `{command, args}`, or nil."
  def ctcp(<<1, rest::binary>>) do
    body = String.trim_trailing(rest, <<1>>)

    case String.split(body, " ", parts: 2) do
      [cmd, args] -> {String.upcase(cmd), args}
      [cmd] -> {String.upcase(cmd), ""}
    end
  end

  def ctcp(_), do: nil

  @doc "An ACTION (`/me`) as text to send."
  def action(text), do: <<1>> <> "ACTION " <> text <> <<1>>

  @doc """
  mIRC's formatting codes (bold `^B`, colour `^C`fg,bg, italics `^]`,
  underline `^_`, reverse `^V`, reset `^O`) as ANSI escapes; `color:
  false` takes them out.
  """
  def format(text, color \\ true) do
    if color, do: to_ansi(text), else: strip(text)
  end

  @doc "The text without formatting codes."
  def strip(text), do: Regex.replace(~r/\x03(\d{1,2}(,\d{1,2})?)?|[\x02\x0f\x16\x1d\x1f\x11\x1e]/, text, "")

  # mIRC's 16 colours -> ANSI (0 white ... 15 light grey)
  @colors %{0 => 97, 1 => 30, 2 => 34, 3 => 32, 4 => 91, 5 => 31, 6 => 35, 7 => 33, 8 => 93, 9 => 92, 10 => 36, 11 => 96, 12 => 94, 13 => 95, 14 => 90, 15 => 37}

  defp to_ansi(text) do
    out =
      Regex.replace(~r/\x03(\d{1,2})?(?:,(\d{1,2}))?|[\x02\x0f\x16\x1d\x1f]/, text, fn
        "\x02", _, _ -> "\e[1m"
        "\x0f", _, _ -> "\e[0m"
        "\x16", _, _ -> "\e[7m"
        "\x1d", _, _ -> "\e[3m"
        "\x1f", _, _ -> "\e[4m"
        _, "", _ -> "\e[39;49m"
        _, fg, bg ->
          f = @colors[rem(String.to_integer(fg), 16)]
          b = if bg not in [nil, ""], do: ";" <> Integer.to_string(@colors[rem(String.to_integer(bg), 16)] + 10), else: ""
          "\e[#{f}#{b}m"
      end)

    if out != text, do: out <> "\e[0m", else: out
  end
end
