defmodule Lepton.Shell.Glob do
  @moduledoc """
  Pathname expansion (globbing) and brace expansion for `lsh`.

  **Patterns** (`expand/2`): `*` (any characters), `?` (one), `[abc]`,
  `[a-z]`, `[!a]` or `[^a]` (not these), `[[:alpha:]]` and the other
  POSIX classes, and zsh's `**/` (any folders below, none to many). A
  backslash makes the next character literal: the shell writes quoted
  characters that way (`"*"`, `'?'`, `\\[`), so only unquoted ones match.
  A name starting with a dot is matched only by a pattern that starts
  with one (`.*`, never `*`); `.` and `..` are never matched. The paths
  keep the way the pattern was written (`./*.txt` gives `./a.txt`,
  `../x/*` gives `../x/...`), sorted. A pattern matching nothing gives
  `[]` (the shell then keeps the word as it was).

  **Braces** (`braces/1`), before everything else: `{a,b,c}` gives one
  word for each, `{1..5}`, `{05..10}`, `{a..e}` and `{10..1..2}` a
  sequence; they nest (`{a,b{1,2}}`) and multiply (`{a,b}{1,2}`).
  """

  # -- globbing -------------------------------------------------------------------------------------

  @doc "Whether `pattern` (quoted characters backslashed) has an unquoted glob character."
  def pattern?(pattern), do: meta?(String.graphemes(pattern))

  defp meta?([]), do: false
  defp meta?(["\\", _ | rest]), do: meta?(rest)
  defp meta?([c | _]) when c in ["*", "?", "["], do: true
  defp meta?([_ | rest]), do: meta?(rest)

  @doc "Escape `text` so that it matches only itself."
  def escape(text), do: String.replace(text, ~r/([*?\[\]\\])/, "\\\\\\1")

  @doc "Take a pattern's backslashes out: the text it stands for."
  def unescape(text), do: String.replace(text, ~r/\\(.)/su, "\\1")

  @doc "The paths `pattern` matches, from `cwd` when it's relative."
  def expand(pattern, cwd) do
    {root, shown, rest} =
      if String.starts_with?(pattern, "/"), do: {"/", "/", String.trim_leading(pattern, "/")}, else: {cwd, "", pattern}

    parts = String.split(rest, "/")
    # (a trailing slash: folders only, shown with it)
    {parts, dirs_only} = if List.last(parts) == "" and length(parts) > 1, do: {Enum.drop(parts, -1), true}, else: {parts, false}
    parts = Enum.reject(parts, &(&1 == ""))

    if parts == [] do
      []
    else
      parts
      |> Enum.with_index()
      |> Enum.reduce([{root, shown}], fn {part, i}, found -> step(found, part, i == length(parts) - 1) end)
      |> Enum.filter(fn {fs, _} -> !dirs_only or File.dir?(fs) end)
      |> Enum.map(fn {_, shown} -> if dirs_only, do: shown <> "/", else: shown end)
      |> Enum.sort()
    end
  end

  # One part of the path: a name (it must be there), or a pattern matched
  # against a folder's names. `**` (not last): this folder and every one below.
  defp step(found, "**", false) do
    Enum.flat_map(found, fn {fs, shown} -> [{fs, shown} | below(fs, shown)] end)
  end

  defp step(found, part, last) do
    if pattern?(part) do
      regex = regex(part)
      dot_ok = String.starts_with?(part, ".") or String.starts_with?(part, "\\.")

      Enum.flat_map(found, fn {fs, shown} ->
        case File.ls(fs) do
          {:ok, names} ->
            for name <- names,
                dot_ok or not String.starts_with?(name, "."),
                Regex.match?(regex, name),
                path = Path.join(fs, name),
                last or File.dir?(path),
                do: {path, join(shown, name)}

          _ ->
            []
        end
      end)
    else
      name = unescape(part)

      for {fs, shown} <- found,
          path = Path.join(fs, name),
          if(last, do: exists?(path), else: File.dir?(path)),
          do: {path, join(shown, name)}
    end
  end

  defp join("", name), do: name
  defp join(shown, name), do: if(String.ends_with?(shown, "/"), do: shown <> name, else: shown <> "/" <> name)

  # (a dangling symbolic link is there too)
  defp exists?(path), do: match?({:ok, _}, File.lstat(path))

  # The folders below `fs` (not hidden ones, not through links).
  defp below(fs, shown) do
    case File.ls(fs) do
      {:ok, names} ->
        names
        |> Enum.reject(&String.starts_with?(&1, "."))
        |> Enum.sort()
        |> Enum.flat_map(fn name ->
          path = Path.join(fs, name)

          case File.lstat(path) do
            {:ok, %{type: :directory}} -> [{path, join(shown, name)} | below(path, join(shown, name))]
            _ -> []
          end
        end)

      _ ->
        []
    end
  end

  @doc "A regular expression matching the names one path part's pattern matches."
  def regex(part) do
    Regex.compile!("\\A" <> translate(String.graphemes(part), "") <> "\\z", "su")
  end

  defp translate([], acc), do: acc
  defp translate(["\\", c | rest], acc), do: translate(rest, acc <> Regex.escape(c))
  defp translate(["*" | rest], acc), do: translate(rest, acc <> ".*")
  defp translate(["?" | rest], acc), do: translate(rest, acc <> ".")

  defp translate(["[" | rest] = all, acc) do
    case bracket(rest) do
      {:ok, class, rest} -> translate(rest, acc <> class)
      # (no closing ]: a literal [)
      :error -> translate(tl(all), acc <> "\\[")
    end
  end

  defp translate([c | rest], acc), do: translate(rest, acc <> Regex.escape(c))

  # A bracket expression after its `[`: `{:ok, regex class, rest}`.
  defp bracket(chars) do
    {negate, chars} =
      case chars do
        [n | rest] when n in ["!", "^"] -> {true, rest}
        _ -> {false, chars}
      end

    # (a ] first is one of the characters)
    {first, chars} =
      case chars do
        ["]" | rest] -> {"\\]", rest}
        _ -> {"", chars}
      end

    case bracket_body(chars, first) do
      {:ok, body, rest} -> {:ok, "[" <> if(negate, do: "^", else: "") <> body <> "]", rest}
      :error -> :error
    end
  end

  defp bracket_body([], _acc), do: :error
  defp bracket_body(["]" | rest], acc), do: {:ok, acc, rest}

  defp bracket_body(["[", ":" | rest], acc) do
    {name, after_name} = Enum.split_while(rest, &(&1 != ":"))

    case after_name do
      [":", "]" | rest2] when name != [] -> bracket_body(rest2, acc <> "[:" <> Enum.join(name) <> ":]")
      _ -> bracket_body([":" | rest], acc <> "\\[")
    end
  end

  defp bracket_body(["\\", c | rest], acc), do: bracket_body(rest, acc <> Regex.escape(c))
  defp bracket_body(["-" | rest], acc) when acc != "" and hd(rest) != "]", do: bracket_body(rest, acc <> "-")
  defp bracket_body([c | rest], acc), do: bracket_body(rest, acc <> class_char(c))

  defp class_char(c) when c in ["\\", "]", "[", "^", "-"], do: "\\" <> c
  defp class_char(c), do: c

  # -- braces ---------------------------------------------------------------------------------------

  @doc """
  Brace expansion of a word given as items: `{:ch, c}` for an unquoted
  character, anything else (a quoted piece, a variable) kept as it is.
  A list of words, each a list of items.
  """
  def braces(items) do
    case find_brace(items, 0, []) do
      nil ->
        [items]

      {before, alternatives, rest} ->
        for alt <- alternatives, word <- braces(before ++ alt ++ rest), do: word
    end
  end

  # The first `{...}` with a comma or a `..` sequence in it, at depth 0:
  # `{before, [alternative items], after}`.
  defp find_brace([], _i, _before), do: nil

  defp find_brace([{:ch, "{"} | rest] = all, i, before) do
    case close(rest, 0, [], []) do
      {:ok, alts, after_close} when length(alts) > 1 ->
        {Enum.reverse(before), alts, after_close}

      {:ok, [one], after_close} ->
        case sequence(one) do
          nil -> find_brace(tl(all), i + 1, [hd(all) | before])
          words -> {Enum.reverse(before), Enum.map(words, fn w -> for c <- String.graphemes(w), do: {:ch, c} end), after_close}
        end

      :error ->
        find_brace(tl(all), i + 1, [hd(all) | before])
    end
  end

  defp find_brace([item | rest], i, before), do: find_brace(rest, i + 1, [item | before])

  # Up to the matching `}`: the alternatives (split at commas at this depth).
  # (`cur`: this alternative so far, reversed; `alts`: those before it, reversed)
  defp close([], _depth, _cur, _alts), do: :error
  defp close([{:ch, "}"} | rest], 0, cur, alts), do: {:ok, Enum.reverse([Enum.reverse(cur) | alts]), rest}
  defp close([{:ch, ","} | rest], 0, cur, alts), do: close(rest, 0, [], [Enum.reverse(cur) | alts])
  defp close([{:ch, "{"} = c | rest], d, cur, alts), do: close(rest, d + 1, [c | cur], alts)
  defp close([{:ch, "}"} = c | rest], d, cur, alts), do: close(rest, d - 1, [c | cur], alts)
  defp close([c | rest], d, cur, alts), do: close(rest, d, [c | cur], alts)

  # `{1..5}`, `{a..e}`, `{1..10..3}`: the words, or nil.
  defp sequence(items) do
    if Enum.all?(items, &match?({:ch, _}, &1)) do
      text = Enum.map_join(items, fn {:ch, c} -> c end)

      case String.split(text, "..") do
        [a, b] -> seq(a, b, "1")
        [a, b, step] -> seq(a, b, step)
        _ -> nil
      end
    end
  end

  defp seq(a, b, step) do
    with {x, ""} <- Integer.parse(a), {y, ""} <- Integer.parse(b), {s, ""} <- Integer.parse(step), true <- s != 0 do
      # (zero-padded when either end is: {01..10})
      width = if String.match?(a, ~r/^-?0\d/) or String.match?(b, ~r/^-?0\d/), do: max(String.length(a), String.length(b)), else: 0
      s = abs(s)
      range = if x <= y, do: x..y//s, else: x..y//-s
      Enum.map(range, fn n -> if width > 0, do: pad(n, width), else: Integer.to_string(n) end)
    else
      _ ->
        with [ca] <- String.to_charlist(a), [cb] <- String.to_charlist(b), {s, ""} <- Integer.parse(step), true <- s != 0,
             true <- ascii_letter?(ca) and ascii_letter?(cb) do
          s = abs(s)
          range = if ca <= cb, do: ca..cb//s, else: ca..cb//-s
          Enum.map(range, &<<&1::utf8>>)
        else
          _ -> nil
        end
    end
  end

  defp ascii_letter?(c), do: c in ?a..?z or c in ?A..?Z

  defp pad(n, width) when n < 0, do: "-" <> String.pad_leading(Integer.to_string(-n), width - 1, "0")
  defp pad(n, width), do: String.pad_leading(Integer.to_string(n), width, "0")
end
