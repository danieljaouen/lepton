defmodule Lepton.Shell.History do
  @moduledoc """
  History expansion in `lsh`, as in bash and zsh: `!` picks an earlier
  command (an *event*), `:` then picks words from it and changes them.

  **Events**: `!!` the last command; `!N` command N (as `history`
  numbers them); `!-N` the Nth before this one; `!STR` the last one
  starting with STR; `!?STR?` the last one containing STR; `!#` this
  line so far.

  **Words** (after `:`; the `:` may go before `^ $ * %`): `0` the
  command, `N` the Nth argument, `^` the first, `$` the last, `%` the
  word `!?STR?` matched, `X-Y` a range, `-Y` from 0, `X*` from X to the
  end, `*` all the arguments, `X-` from X to the last but one.

  **Modifiers** (each after `:`): `h` the folder part (`/a/b.txt` ->
  `/a`), `t` the name (`b.txt`), `r` without the extension (`/a/b`), `e`
  just the extension (`txt`), `s/OLD/NEW/` replace the first OLD (any
  character for `/`; `&` in NEW is OLD; OLD empty: the last one used),
  `gs/OLD/NEW/` (or `as`) replace them all, `&` (`g&`) the last
  replacement again, `u` / `l` upper / lower case, `q` quote it, `x`
  quote each word, `p` print the command rather than run it.

  `^OLD^NEW^` at the start of a line is `!!:s^OLD^NEW^`.

  Nothing is expanded inside single quotes, after a backslash, or where
  `!` is followed by a space, `=`, `(` or the end of the line.
  """

  @doc """
  Expand `line` against `history` (newest first). `last` is the last
  replacement (`{old, new}` or nil), kept between lines.

  `{:ok, line, %{changed: bool, print: bool, last: last}}` or
  `{:error, message}`.
  """
  def expand(line, history, last \\ nil) do
    line = quick(line)

    if String.contains?(line, "!") do
      scan(String.graphemes(line), history, %{out: "", changed: false, print: false, last: last, search: nil, line: line, quote: nil})
    else
      {:ok, line, %{changed: false, print: false, last: last}}
    end
  catch
    {:hist_error, msg} -> {:error, msg}
  end

  # ^old^new^rest -> !!:s^old^new^rest
  defp quick("^" <> rest = line) do
    if String.contains?(rest, "^"), do: "!!:s^" <> rest, else: line
  end

  defp quick(line), do: line

  # -- scanning the line ------------------------------------------------------------------------------

  defp scan([], _history, st), do: {:ok, st.out, Map.take(st, [:changed, :print, :last])}

  # (single quotes: as they are)
  defp scan(["'" | rest], history, %{quote: nil} = st) do
    {inside, rest} = Enum.split_while(rest, &(&1 != "'"))
    {close, rest} = Enum.split(rest, 1)
    scan(rest, history, %{st | out: st.out <> "'" <> Enum.join(inside) <> Enum.join(close)})
  end

  defp scan(["\"" | rest], history, st), do: scan(rest, history, %{st | out: st.out <> "\"", quote: if(st.quote, do: nil, else: "\"")})
  defp scan(["\\", c | rest], history, st), do: scan(rest, history, %{st | out: st.out <> "\\" <> c})

  defp scan(["!" | rest], history, st) do
    case rest do
      [c | _] when c in [" ", "\t", "\n", "=", "(", "\""] -> scan(rest, history, %{st | out: st.out <> "!"})
      [] -> scan(rest, history, %{st | out: st.out <> "!"})
      _ -> bang(rest, history, st)
    end
  end

  defp scan([c | rest], history, st), do: scan(rest, history, %{st | out: st.out <> c})

  # After a `!`: the event, its words, its modifiers.
  defp bang(chars, history, st) do
    {event, search, rest} = event(chars, history, st)
    st = if search, do: %{st | search: search}, else: st
    words = words(event)
    {selected, rest} = designator(rest, words, st, event)
    {text, rest, st} = modifiers(rest, selected, st)
    scan(rest, history, %{st | out: st.out <> text, changed: true})
  end

  # -- events ---------------------------------------------------------------------------------------

  defp event(["!" | rest], history, _st), do: {nth(history, 1, "!!"), nil, rest}
  defp event(["#" | rest], _history, st), do: {st.out, nil, rest}

  defp event(["?" | rest], history, _st) do
    {str, rest} = Enum.split_while(rest, &(&1 not in ["?", "\n"]))
    rest = with ["?" | r] <- rest, do: r
    str = Enum.join(str)
    found = Enum.find(history, &String.contains?(&1, str)) || throw({:hist_error, "!?#{str}: event not found"})
    {found, str, rest}
  end

  defp event(["-" | rest] = all, history, _st) do
    case digits(rest) do
      {"", _} -> throw({:hist_error, "!#{Enum.join(all)}: event not found"})
      {n, rest} -> {nth(history, String.to_integer(n), "!-#{n}"), nil, rest}
    end
  end

  defp event([c | _] = chars, history, _st) when c in ~w(0 1 2 3 4 5 6 7 8 9) do
    {n, rest} = digits(chars)
    oldest_first = Enum.reverse(history)
    {Enum.at(oldest_first, String.to_integer(n) - 1) || throw({:hist_error, "!#{n}: event not found"}), nil, rest}
  end

  # `!$`, `!^`, `!*`, `!:...`: words of the last command
  defp event([c | _] = chars, history, _st) when c in ["$", "^", "*", "%", ":"], do: {nth(history, 1, "!" <> c), nil, chars}

  defp event(chars, history, _st) do
    {str, rest} = Enum.split_while(chars, &(&1 not in [" ", "\t", "\n", ":", "^", "$", "*", "%", ";", "|", "&", "(", ")", "<", ">", "\"", "'"]))
    str = Enum.join(str)
    found = Enum.find(history, &String.starts_with?(&1, str)) || throw({:hist_error, "!#{str}: event not found"})
    {found, nil, rest}
  end

  defp nth(history, n, what), do: Enum.at(history, n - 1) || throw({:hist_error, "#{what}: event not found"})

  defp digits(chars) do
    {d, rest} = Enum.split_while(chars, &(&1 in ~w(0 1 2 3 4 5 6 7 8 9)))
    {Enum.join(d), rest}
  end

  # -- words ----------------------------------------------------------------------------------------

  @doc """
  A command line's words, as history expansion counts them: quoted
  strings stay whole (quotes and all), and `|`, `&&`, `;`, `>` and the
  like are words of their own.
  """
  def words(line), do: words(String.graphemes(line), "", [])

  defp words([], cur, acc), do: Enum.reverse(push(cur, acc))
  defp words([c | rest], cur, acc) when c in [" ", "\t", "\n"], do: words(rest, "", push(cur, acc))

  defp words([q | rest], cur, acc) when q in ["'", "\""] do
    {inside, rest} = Enum.split_while(rest, &(&1 != q))
    {close, rest} = Enum.split(rest, 1)
    words(rest, cur <> q <> Enum.join(inside) <> Enum.join(close), acc)
  end

  defp words(["\\", c | rest], cur, acc), do: words(rest, cur <> "\\" <> c, acc)

  defp words([a, b | rest], cur, acc) when (a <> b) in ["&&", "||", ">>", "<<", ">&", "&>", "2>"] and (a <> b != "2>" or cur == ""),
    do: words(rest, "", [a <> b | push(cur, acc)])

  defp words([c | rest], cur, acc) when c in ["|", "&", ";", "<", ">", "(", ")"], do: words(rest, "", [c | push(cur, acc)])
  defp words([c | rest], cur, acc), do: words(rest, cur <> c, acc)

  defp push("", acc), do: acc
  defp push(w, acc), do: [w | acc]

  # Which words: `:N`, `:X-Y`, `^ $ * %` (the colon optional for those).
  # (no words picked: the command as it was typed)
  defp designator([":", c | rest], words, st, _event) when c in ~w(0 1 2 3 4 5 6 7 8 9 - ^ $ * %), do: word_range([c | rest], words, st)
  defp designator([c | rest], words, st, _event) when c in ["^", "$", "*", "%"], do: word_range([c | rest], words, st)
  defp designator(rest, _words, _st, event), do: {event, rest}

  defp word_range(chars, words, st) do
    last = length(words) - 1
    {from, rest} = word_index(chars, words, st, last)

    case {from, rest} do
      {:all, rest} ->
        {pick(words, 1, last), rest}

      {x, ["*" | rest]} ->
        {pick(words, x, last), rest}

      {x, ["-" | rest]} ->
        case word_index(rest, words, st, last) do
          {:none, rest} -> {pick(words, x, last - 1), rest}
          {y, rest} when is_integer(y) -> {pick(words, x, y), rest}
        end

      {x, rest} when is_integer(x) ->
        {pick(words, x, x), rest}
    end
  end

  defp word_index(["^" | rest], _words, _st, _last), do: {1, rest}
  defp word_index(["$" | rest], _words, _st, last), do: {last, rest}
  defp word_index(["*" | rest], _words, _st, _last), do: {:all, rest}

  defp word_index(["%" | rest], words, st, _last) do
    i = st.search && Enum.find_index(words, &String.contains?(&1, st.search))
    {i || throw({:hist_error, ":%: no word matched by !?string?"}), rest}
  end

  # (`-Y`: from 0)
  defp word_index(["-" | _] = chars, _words, _st, _last), do: {0, chars}

  defp word_index(chars, _words, _st, _last) do
    case digits(chars) do
      {"", rest} -> {:none, rest}
      {n, rest} -> {String.to_integer(n), rest}
    end
  end

  defp pick(words, from, to) do
    last = length(words) - 1

    cond do
      # (`!*` of a command without arguments: nothing)
      from > to and from == last + 1 -> ""
      from > last or to > last or from > to -> throw({:hist_error, ":#{from}-#{to}: bad word specifier"})
      true -> words |> Enum.slice(from..to) |> Enum.join(" ")
    end
  end

  # -- modifiers ------------------------------------------------------------------------------------

  defp modifiers([":" | rest] = all, text, st) do
    case modifier(rest, text, st) do
      {:ok, text, rest, st} -> modifiers(rest, text, st)
      :none -> {text, all, st}
    end
  end

  defp modifiers(rest, text, st), do: {text, rest, st}

  defp modifier(["h" | rest], text, st), do: {:ok, head(text), rest, st}
  defp modifier(["t" | rest], text, st), do: {:ok, Path.basename(text), rest, st}
  defp modifier(["r" | rest], text, st), do: {:ok, root(text), rest, st}
  defp modifier(["e" | rest], text, st), do: {:ok, ext(text), rest, st}
  defp modifier(["u" | rest], text, st), do: {:ok, String.upcase(text), rest, st}
  defp modifier(["l" | rest], text, st), do: {:ok, String.downcase(text), rest, st}
  defp modifier(["p" | rest], text, st), do: {:ok, text, rest, %{st | print: true}}
  defp modifier(["q" | rest], text, st), do: {:ok, quote_word(text), rest, st}
  defp modifier(["x" | rest], text, st), do: {:ok, text |> String.split() |> Enum.map_join(" ", &quote_word/1), rest, st}
  defp modifier([g, "s" | rest], text, st) when g in ["g", "a"], do: substitute(rest, text, st, true)
  defp modifier(["s" | rest], text, st), do: substitute(rest, text, st, false)
  defp modifier([g, "&" | rest], text, st) when g in ["g", "a"], do: again(rest, text, st, true)
  defp modifier(["&" | rest], text, st), do: again(rest, text, st, false)
  defp modifier(_, _text, _st), do: :none

  defp head(text) do
    case String.split(text, "/") do
      [_one] -> text
      parts -> parts |> Enum.drop(-1) |> Enum.join("/") |> then(&if(&1 == "", do: "/", else: &1))
    end
  end

  defp root(text) do
    base = Path.basename(text)

    case Regex.run(~r/^(.+)\.[^.\/]*$/, base) do
      [_, stem] -> String.slice(text, 0, String.length(text) - String.length(base)) <> stem
      _ -> text
    end
  end

  defp ext(text) do
    case Regex.run(~r/\.([^.\/]*)$/, Path.basename(text)) do
      [_, e] -> e
      _ -> ""
    end
  end

  defp quote_word(text), do: "'" <> String.replace(text, "'", "'\\''") <> "'"

  # s/old/new/ (any delimiter; the last one optional at the end)
  defp substitute([], _text, _st, _g), do: throw({:hist_error, ":s: no delimiter"})

  defp substitute([d | rest], text, st, global) do
    {old, rest} = part(rest, d, "")
    {new, rest} = part(rest, d, "")
    old = if old == "", do: (st.last && elem(st.last, 0)) || st.search || throw({:hist_error, ":s: no previous substitution"}), else: old
    replace(text, old, new, rest, st, global)
  end

  defp again(rest, text, st, global) do
    case st.last do
      {old, new} -> replace(text, old, new, rest, st, global)
      nil -> throw({:hist_error, ":&: no previous substitution"})
    end
  end

  defp replace(text, old, new_raw, rest, st, global) do
    # (& in the new text is the old one; \& a plain &)
    new = new_raw |> String.split("\\&") |> Enum.map_join("&", &String.replace(&1, "&", old))

    if String.contains?(text, old) do
      {:ok, String.replace(text, old, new, global: global), rest, %{st | last: {old, new_raw}}}
    else
      throw({:hist_error, ":s#{old}#{new_raw}: substitution failed"})
    end
  end

  # Up to the delimiter `d` (`\d` is a d); the end of the line ends it too.
  defp part([], _d, acc), do: {acc, []}
  defp part(["\\", d | rest], d, acc), do: part(rest, d, acc <> d)
  defp part([d | rest], d, acc), do: {acc, rest}
  defp part([c | rest], d, acc), do: part(rest, d, acc <> c)
end
