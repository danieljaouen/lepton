defmodule Lepton.Sed do
  @moduledoc """
  `sed` scripts: parsing them as GNU sed does, and its substitutions.

  A script is commands separated by `;` or newlines (a `;` inside an
  `s` command or a regex is part of it), each with an optional address
  or range and `!`. Regexes are POSIX basic (BRE), as GNU sed's are by
  default (`\\(`, `\\{`, `\\|`, `\\+`, `\\?` are the operators; `(`, `{`,
  `|`, `+`, `?` are themselves), or extended with `-E`/`-r`; they're
  translated to PCRE for `Regex`.

  Commands: `{addr, cmd}` with addr nil, `{:one, a}`, `{:range, a, b}`
  or `{:not, addr}`, a being `{:line, n}`, `:last`, `{:re, regex}` or
  (a range's end) `{:plus, n}`; cmd `:d`, `:p`, `:q`, `:n`, `:N`, `:=`,
  `{:block, i}` (ADDR{: on to command i, its `:close`, when ADDR doesn't
  select), `{:y, map}`, `{:a | :i | :c, text}` or `{:s, regex,
  replacement, which, print?}` (which: `:all` or the Nth match).
  """

  @doc "Parse SCRIPT: `{:ok, commands}` or `{:error, message}`."
  def parse(script, ere \\ false) do
    {:ok, script |> commands(ere, []) |> blocks()}
  catch
    {:sed_error, msg} -> {:error, msg}
  end

  defp fail(msg), do: throw({:sed_error, msg})

  defp commands(s, ere, acc) do
    case skip(s) do
      "" -> Enum.reverse(acc)
      "}" <> rest -> commands(rest, ere, [{nil, :close} | acc])
      s -> {cmd, rest} = command(s, ere); commands(rest, ere, [cmd | acc])
    end
  end

  # ADDR{ ... }: the `{` becomes `{:block, i}`, i being the index of its
  # `}` (`:close`), where the commands go on when ADDR doesn't select.
  defp blocks(cmds) do
    {closes, open} =
      cmds
      |> Enum.with_index()
      |> Enum.reduce({%{}, []}, fn
        {{_, :open}, i}, {closes, open} -> {closes, [i | open]}
        {{_, :close}, _}, {_, []} -> fail("unexpected `}'")
        {{_, :close}, i}, {closes, [o | open]} -> {Map.put(closes, o, i), open}
        _, acc -> acc
      end)

    if open != [], do: fail("unmatched `{'")

    cmds
    |> Enum.with_index()
    |> Enum.map(fn
      {{addr, :open}, i} -> {addr, {:block, closes[i]}}
      {cmd, _} -> cmd
    end)
  end

  defp skip(<<c, r::binary>>) when c in [?\s, ?\t, ?\n, ?;], do: skip(r)
  defp skip(s), do: s

  defp blanks(<<c, r::binary>>) when c in [?\s, ?\t], do: blanks(r)
  defp blanks(s), do: s

  defp command(s, ere) do
    {a1, s} = address(s, ere)

    {addr, s} =
      case {a1, blanks(s)} do
        {nil, s} ->
          {nil, s}

        {a1, "," <> s} ->
          {a2, s} =
            case blanks(s) do
              "+" <> r -> {n, r} = number(r); {{:plus, n}, r}
              r -> address(r, ere)
            end

          if a2 == nil, do: fail("unexpected `,'")
          {{:range, a1, a2}, s}

        {a1, s} ->
          {{:one, a1}, s}
      end

    {addr, s} =
      case blanks(s) do
        "!" <> r -> {{:not, addr}, r}
        r -> {addr, r}
      end

    {cmd, s} = verb(blanks(s), ere)
    {{addr, cmd}, s}
  end

  defp address(<<c, _::binary>> = s, _) when c in ?0..?9 do
    {n, r} = number(s)
    {{:line, n}, r}
  end

  defp address("$" <> r, _), do: {:last, r}

  defp address("/" <> r, ere) do
    {re, r} = delimited(r, ?/, :re)
    {{:re, compile(re, ere, "")}, r}
  end

  # \cREGEXc: any delimiter
  defp address(<<"\\", d::utf8, r::binary>>, ere) do
    {re, r} = delimited(r, d, :re)
    {{:re, compile(re, ere, "")}, r}
  end

  defp address(s, _), do: {nil, s}

  defp number(s) do
    case Integer.parse(s) do
      {n, r} -> {n, r}
      :error -> fail("expected a number")
    end
  end

  defp verb("d" <> r, _), do: {:d, finish(r)}
  defp verb("p" <> r, _), do: {:p, finish(r)}
  defp verb("q" <> r, _), do: {:q, finish(r)}
  defp verb("n" <> r, _), do: {:n, finish(r)}
  defp verb("N" <> r, _), do: {:N, finish(r)}
  defp verb("=" <> r, _), do: {:=, finish(r)}
  defp verb("{" <> r, _), do: {:open, r}

  # r FILE: the file's contents after the line (as `a` text; none if it
  # can't be read). FILE runs to the end of the line.
  defp verb("r" <> r, _) do
    case String.split(blanks(r), "\n", parts: 2) do
      [""] -> fail("missing filename in r/R/w/W commands")
      ["" | _] -> fail("missing filename in r/R/w/W commands")
      [file] -> {{:r, file}, ""}
      [file, rest] -> {{:r, file}, rest}
    end
  end

  defp verb(<<"s", d::utf8, r::binary>>, ere) when d not in [?\n, ?\\] do
    {pat, r} = delimited(r, d, :re)
    {rep, r} = delimited(r, d, :rep)
    {flags, r} = flags(r, [])
    re = compile(pat, ere, if(Enum.any?(flags, &(&1 in [?I, ?i])), do: "i", else: ""))
    which = if ?g in flags, do: :all, else: Enum.find_value(flags, 1, fn {:nth, n} -> n; _ -> nil end)
    {{:s, re, replacement(rep), which, ?p in flags}, finish(r)}
  end

  # y/abc/xyz/: each character of the first set becomes the one at its
  # place in the second.
  defp verb(<<"y", d::utf8, r::binary>>, _) when d not in [?\n, ?\\] do
    {from, r} = delimited(r, d, :rep)
    {to, r} = delimited(r, d, :rep)
    {from, to} = {y_chars(from), y_chars(to)}
    if length(from) != length(to), do: fail("strings for `y' command are different lengths")
    {{:y, Map.new(Enum.zip(from, to))}, finish(r)}
  end

  # a, i, c TEXT: append after the line, insert before it, change it.
  # TEXT runs to the end of the line (a ; is part of it); a \ at a line's
  # end continues it on the next. `a\` + newline + TEXT, or GNU's
  # one-liners `a TEXT` and `a\TEXT`.
  defp verb(<<c, r::binary>>, _) when c in [?a, ?i, ?c] do
    text =
      case blanks(r) do
        "\\\n" <> t -> t
        "\\" <> t -> t
        "" -> fail("expected \\ after `a', `c' or `i'")
        "\n" <> _ -> fail("expected \\ after `a', `c' or `i'")
        t -> t
      end

    {text, rest} = text_line(text, [])
    {{List.to_atom([c]), text}, rest}
  end

  defp verb("", _), do: fail("missing command")
  defp verb(<<c::utf8, _::binary>>, _), do: fail("unknown command: `#{<<c::utf8>>}'")

  # (\n a newline, \t a tab, \\ a backslash, \d the delimiter)
  defp y_chars(<<>>), do: []
  defp y_chars(<<"\\n", r::binary>>), do: ["\n" | y_chars(r)]
  defp y_chars(<<"\\t", r::binary>>), do: ["\t" | y_chars(r)]
  defp y_chars(<<"\\", c::utf8, r::binary>>), do: [<<c::utf8>> | y_chars(r)]
  defp y_chars(<<c::utf8, r::binary>>), do: [<<c::utf8>> | y_chars(r)]

  @doc "Transliterate `line` by `map` (a y command)."
  def translate(line, map), do: line |> String.codepoints() |> Enum.map_join(&Map.get(map, &1, &1))

  # The text of a, i or c: to an unescaped newline (\ newline: a newline
  # in the text; \c: c), `{text, rest}`.
  defp text_line(<<>>, acc), do: {IO.iodata_to_binary(Enum.reverse(acc)), ""}
  defp text_line(<<"\n", r::binary>>, acc), do: {IO.iodata_to_binary(Enum.reverse(acc)), r}
  defp text_line(<<"\\\n", r::binary>>, acc), do: text_line(r, ["\n" | acc])
  defp text_line(<<"\\", c::utf8, r::binary>>, acc), do: text_line(r, [<<c::utf8>> | acc])
  defp text_line(<<c::utf8, r::binary>>, acc), do: text_line(r, [<<c::utf8>> | acc])

  # s's flags: g, p, I/i, a number (the Nth match).
  defp flags(<<c, r::binary>>, acc) when c in [?g, ?p, ?I, ?i], do: flags(r, [c | acc])

  defp flags(<<c, _::binary>> = s, acc) when c in ?1..?9 do
    {n, r} = Integer.parse(s)
    flags(r, [{:nth, n} | acc])
  end

  defp flags(s, acc), do: {Enum.reverse(acc), s}

  # After a command: its end (; newline }) or the script's.
  defp finish(s) do
    case blanks(s) do
      "" -> ""
      <<c, _::binary>> = r when c in [?;, ?\n, ?}] -> r
      <<c::utf8, _::binary>> -> fail("extra characters after command (`#{<<c::utf8>>}')")
    end
  end

  # Text up to an unescaped delimiter d; `{text, rest}`. A \d is d itself:
  # in a regex, written so it's literal there; a [...] can hold d.
  defp delimited(s, d, kind), do: delimited(s, d, kind, [])

  defp delimited(<<>>, _, _, _), do: fail("unterminated `s' command or address regex")
  defp delimited(<<"\\", c::utf8, r::binary>>, d, kind, acc) when c == d, do: delimited(r, d, kind, [literal(c, kind) | acc])
  defp delimited(<<"\\", c::utf8, r::binary>>, d, kind, acc), do: delimited(r, d, kind, [<<?\\, c::utf8>> | acc])
  defp delimited(<<"[", r::binary>>, d, :re, acc), do: bracket(r, d, ["[" | acc])
  defp delimited(<<c::utf8, r::binary>>, d, _, acc) when c == d, do: {IO.iodata_to_binary(Enum.reverse(acc)), r}
  defp delimited(<<c::utf8, r::binary>>, d, kind, acc), do: delimited(r, d, kind, [<<c::utf8>> | acc])

  defp literal(c, :rep), do: <<?\\, c::utf8>>
  defp literal(?^, :re), do: "\\^"
  defp literal(?[, :re), do: "\\["
  defp literal(c, :re) when c in ~c".*$+?(){}|", do: "[" <> <<c>> <> "]"
  defp literal(c, :re), do: <<c::utf8>>

  # A bracket expression, copied whole: []...] and [^]...] start with a ].
  defp bracket(s, d, acc) do
    {lead, s} =
      case s do
        "^]" <> r -> {"^]", r}
        "]" <> r -> {"]", r}
        "^" <> r -> {"^", r}
        r -> {"", r}
      end

    bracket_body(s, d, [lead | acc])
  end

  defp bracket_body(<<>>, _, _), do: fail("unterminated address regex")
  defp bracket_body(<<"[:", r::binary>>, d, acc), do: class(r, d, ["[:" | acc])
  defp bracket_body(<<"]", r::binary>>, d, acc), do: delimited(r, d, :re, ["]" | acc])
  defp bracket_body(<<c::utf8, r::binary>>, d, acc), do: bracket_body(r, d, [<<c::utf8>> | acc])

  defp class(s, d, acc) do
    case :binary.split(s, ":]") do
      [name, r] -> bracket_body(r, d, [":]", name | acc])
      _ -> bracket_body(s, d, acc)
    end
  end

  # -- regexes --------------------------------------------------------------------------------

  @doc "A sed regex (BRE, or ERE when `ere`) as a compiled `Regex`."
  def compile(src, ere, opts \\ "") do
    pcre = if ere, do: from_ere(src), else: from_bre(src)

    case Regex.compile(pcre, opts <> "u") do
      {:ok, re} -> re
      {:error, {why, _}} -> fail("invalid regex `#{src}': #{why}")
    end
  end

  @doc "POSIX basic regex to PCRE."
  def from_bre(src), do: bre(src, [], true)

  defp bre(<<>>, acc, _), do: IO.iodata_to_binary(Enum.reverse(acc))
  defp bre(<<"\\", c, r::binary>>, acc, _) when c in ~c"(){}|+?", do: bre(r, [<<c>> | acc], c == ?( or c == ?|)
  defp bre(<<"\\<", r::binary>>, acc, _), do: bre(r, ["\\b" | acc], false)
  defp bre(<<"\\>", r::binary>>, acc, _), do: bre(r, ["\\b" | acc], false)
  defp bre(<<"\\", c::utf8, r::binary>>, acc, _), do: bre(r, [<<?\\, c::utf8>> | acc], false)
  defp bre(<<c, r::binary>>, acc, _) when c in ~c"(){}|+?", do: bre(r, [<<?\\, c>> | acc], false)
  # (a * at the start, or after \( or ^, is itself)
  defp bre(<<"*", r::binary>>, acc, true), do: bre(r, ["\\*" | acc], false)
  # (^ anchors only at the start, or after \( or \|; $ only at the end, or
  # before \) or \|: elsewhere, in a basic regex, they're themselves)
  defp bre(<<"^", r::binary>>, acc, true), do: bre(r, ["^" | acc], true)
  defp bre(<<"^", r::binary>>, acc, false), do: bre(r, ["\\^" | acc], false)

  defp bre(<<"$", r::binary>>, acc, _) do
    anchor = r == "" or String.starts_with?(r, ["\\)", "\\|"])
    bre(r, [if(anchor, do: "$", else: "\\$") | acc], false)
  end
  defp bre(<<"[", r::binary>>, acc, _), do: brackets(r, acc, &bre(&1, &2, false))
  defp bre(<<c::utf8, r::binary>>, acc, _), do: bre(r, [<<c::utf8>> | acc], false)

  @doc "POSIX extended regex to PCRE (word boundaries; the rest is PCRE's own)."
  def from_ere(src), do: ere(src, [])

  defp ere(<<>>, acc), do: IO.iodata_to_binary(Enum.reverse(acc))
  defp ere(<<"\\<", r::binary>>, acc), do: ere(r, ["\\b" | acc])
  defp ere(<<"\\>", r::binary>>, acc), do: ere(r, ["\\b" | acc])
  defp ere(<<"\\", c::utf8, r::binary>>, acc), do: ere(r, [<<?\\, c::utf8>> | acc])
  defp ere(<<"[", r::binary>>, acc), do: brackets(r, acc, &ere/2)
  defp ere(<<c::utf8, r::binary>>, acc), do: ere(r, [<<c::utf8>> | acc])

  # [...] as it is (a backslash in one is itself in POSIX: escaped for PCRE).
  defp brackets(s, acc, cont) do
    {lead, s} =
      case s do
        "^]" <> r -> {"^\\]", r}
        "]" <> r -> {"\\]", r}
        "^" <> r -> {"^", r}
        r -> {"", r}
      end

    in_brackets(s, ["[" <> lead | acc], cont)
  end

  defp in_brackets(<<>>, acc, cont), do: cont.(<<>>, acc)
  defp in_brackets(<<"]", r::binary>>, acc, cont), do: cont.(r, ["]" | acc])

  defp in_brackets(<<"[:", r::binary>> = s, acc, cont) do
    case :binary.split(r, ":]") do
      [name, rest] -> in_brackets(rest, ["[:" <> name <> ":]" | acc], cont)
      _ -> in_brackets(binary_part(s, 1, byte_size(s) - 1), ["\\[" | acc], cont)
    end
  end

  # (\n and \t are a newline and a tab, as GNU sed has them; any other \ is itself)
  defp in_brackets(<<"\\n", r::binary>>, acc, cont), do: in_brackets(r, ["\\n" | acc], cont)
  defp in_brackets(<<"\\t", r::binary>>, acc, cont), do: in_brackets(r, ["\\t" | acc], cont)
  defp in_brackets(<<"\\", r::binary>>, acc, cont), do: in_brackets(r, ["\\\\" | acc], cont)
  defp in_brackets(<<"[", r::binary>>, acc, cont), do: in_brackets(r, ["\\[" | acc], cont)
  defp in_brackets(<<c::utf8, r::binary>>, acc, cont), do: in_brackets(r, [<<c::utf8>> | acc], cont)

  # -- substitution ----------------------------------------------------------------------------

  @doc """
  A replacement as parts: text, `{:group, n}` (`&` is 0, `\\1`...`\\9`);
  `\\n` and `\\t` are a newline and a tab, `\\&` a `&`, `\\\\` a backslash.
  """
  def replacement(s), do: rep(s, [])

  defp rep(<<>>, acc), do: Enum.reverse(acc)
  defp rep(<<"\\n", r::binary>>, acc), do: rep(r, ["\n" | acc])
  defp rep(<<"\\t", r::binary>>, acc), do: rep(r, ["\t" | acc])
  defp rep(<<"\\", c, r::binary>>, acc) when c in ?0..?9, do: rep(r, [{:group, c - ?0} | acc])
  defp rep(<<"\\", c::utf8, r::binary>>, acc), do: rep(r, [<<c::utf8>> | acc])
  defp rep(<<"&", r::binary>>, acc), do: rep(r, [{:group, 0} | acc])
  defp rep(<<c::utf8, r::binary>>, acc), do: rep(r, [<<c::utf8>> | acc])

  @doc """
  The regex to use on `line`: `re` itself, or for a line that isn't
  valid UTF-8 (from a binary file), the same regex matching bytes (a
  Unicode one raises on such a line).
  """
  def for_line(re, line) do
    if String.valid?(line) do
      re
    else
      key = {__MODULE__, :bytes, re.source, re.opts}

      case Process.get(key) do
        nil ->
          bytes = Regex.compile!(re.source, List.delete(re.opts, :unicode) |> List.delete(:ucp))
          Process.put(key, bytes)
          bytes

        bytes ->
          bytes
      end
    end
  end

  @doc "Substitute in `line`: every match (`:all`) or the Nth. `{new_line, replaced?}`."
  def substitute(line, re, parts, which) do
    re = for_line(re, line)
    matches = Regex.scan(re, line, return: :index)

    chosen =
      case which do
        :all -> matches
        n -> matches |> Enum.drop(n - 1) |> Enum.take(1)
      end

    if chosen == [] do
      {line, false}
    else
      {out, pos} =
        Enum.reduce(chosen, {[], 0}, fn [{ms, ml} | _] = groups, {out, pos} ->
          text =
            Enum.map(parts, fn
              {:group, g} ->
                case Enum.at(groups, g) do
                  {s, l} when s >= 0 -> binary_part(line, s, l)
                  _ -> ""
                end

              t ->
                t
            end)

          {[text, binary_part(line, pos, ms - pos) | out], ms + ml}
        end)

      {IO.iodata_to_binary(Enum.reverse([binary_part(line, pos, byte_size(line) - pos) | out])), true}
    end
  end
end
