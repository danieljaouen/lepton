defmodule Lepton.IRC.Input do
  @moduledoc """
  `irc`'s input line, with the shell's (zsh's emacs) keys: C-a/C-e,
  C-b/C-f, M-b/M-f, C-d, DEL, C-k, C-u, C-w, M-d, C-y, C-t and M-t,
  C-p/C-n through what you typed before. Tab completes nicks (with `: `
  at the start of the line), commands and channels.
  """

  defstruct buf: "", pos: 0, kill: "", hist: [], hist_idx: -1, saved: "", tab: nil

  @doc "What a key does: `{:edit, input}`, or `:unbound` for keys it doesn't take."
  def key(s, key, words \\ fn -> [] end) do
    s = if key == "TAB", do: s, else: %{s | tab: nil}

    case key do
      k when k in ["C-a", "<home>"] -> {:edit, %{s | pos: 0}}
      k when k in ["C-e", "<end>"] -> {:edit, %{s | pos: len(s)}}
      k when k in ["C-b", "<left>"] -> {:edit, %{s | pos: max(s.pos - 1, 0)}}
      k when k in ["C-f", "<right>"] -> {:edit, %{s | pos: min(s.pos + 1, len(s))}}
      k when k in ["M-b", "C-<left>"] -> {:edit, %{s | pos: word_start(s.buf, s.pos)}}
      k when k in ["M-f", "C-<right>"] -> {:edit, %{s | pos: word_end(s.buf, s.pos)}}
      k when k in ["DEL", "C-h"] -> {:edit, if(s.pos == 0, do: s, else: %{s | buf: delete(s.buf, s.pos - 1, s.pos), pos: s.pos - 1})}
      k when k in ["C-d", "<deletechar>"] -> {:edit, %{s | buf: delete(s.buf, s.pos, s.pos + 1)}}
      "C-k" -> {:edit, %{s | kill: String.slice(s.buf, s.pos..-1//1), buf: String.slice(s.buf, 0, s.pos)}}
      "C-u" -> {:edit, %{s | kill: s.buf, buf: "", pos: 0}}
      k when k in ["C-w", "M-DEL"] ->
        start = word_start(s.buf, s.pos)
        {:edit, %{s | kill: String.slice(s.buf, start, s.pos - start), buf: delete(s.buf, start, s.pos), pos: start}}

      "M-d" ->
        stop = word_end(s.buf, s.pos)
        {:edit, %{s | kill: String.slice(s.buf, s.pos, stop - s.pos), buf: delete(s.buf, s.pos, stop)}}

      "C-y" -> {:edit, insert(s, s.kill)}
      "C-t" -> {:edit, transpose_chars(s)}
      "M-t" ->
        case Lepton.Transpose.words(s.buf, s.pos) do
          {buf, pos} -> {:edit, %{s | buf: buf, pos: pos}}
          :none -> {:edit, s}
        end

      k when k in ["C-p", "<up>"] -> {:edit, up(s)}
      k when k in ["C-n", "<down>"] -> {:edit, down(s)}
      "TAB" -> {:edit, complete(s, words.())}
      "SPC" -> {:edit, insert(s, " ")}
      {:paste, text} -> {:edit, insert(s, text)}
      k when is_binary(k) ->
        case Lepton.Keys.text(k) do
          nil -> :unbound
          t -> {:edit, insert(s, t)}
        end

      _ -> :unbound
    end
  end

  @doc "The line typed (Enter): it goes into the history, the input empties."
  def take(s) do
    hist = if s.buf == "" or List.first(s.hist) == s.buf, do: s.hist, else: Enum.take([s.buf | s.hist], 500)
    {s.buf, %{s | buf: "", pos: 0, hist: hist, hist_idx: -1, saved: "", tab: nil}}
  end

  def set(s, text), do: %{s | buf: text, pos: String.length(text), hist_idx: -1, tab: nil}

  def insert(s, text) do
    text = String.replace(text, ~r/[\r\n]+/, " ")
    {a, b} = String.split_at(s.buf, s.pos)
    %{s | buf: a <> text <> b, pos: s.pos + String.length(text)}
  end

  defp len(s), do: String.length(s.buf)

  defp delete(buf, from, to) when from >= to, do: buf
  defp delete(buf, from, to), do: String.slice(buf, 0, from) <> String.slice(buf, to..-1//1)

  defp transpose_chars(s) do
    n = len(s)

    if n < 2 or s.pos == 0 do
      s
    else
      p = if s.pos == n, do: n - 1, else: s.pos
      g = String.graphemes(s.buf)
      g = g |> List.replace_at(p - 1, Enum.at(g, p)) |> List.replace_at(p, Enum.at(g, p - 1))
      %{s | buf: Enum.join(g), pos: min(p + 1, n)}
    end
  end

  defp up(s) do
    case Enum.at(s.hist, s.hist_idx + 1) do
      nil -> s
      line ->
        saved = if s.hist_idx == -1, do: s.buf, else: s.saved
        %{s | buf: line, pos: String.length(line), hist_idx: s.hist_idx + 1, saved: saved}
    end
  end

  defp down(s) do
    cond do
      s.hist_idx < 0 -> s
      s.hist_idx == 0 -> %{s | buf: s.saved, pos: String.length(s.saved), hist_idx: -1}
      true ->
        line = Enum.at(s.hist, s.hist_idx - 1)
        %{s | buf: line, pos: String.length(line), hist_idx: s.hist_idx - 1}
    end
  end

  @doc "The start of the word before `pos` (words: letters, digits, and nick characters)."
  def word_start(buf, pos) do
    g = buf |> String.graphemes() |> Enum.take(pos) |> Enum.reverse()
    skip = Enum.take_while(g, &(not word_char?(&1))) |> length()
    word = g |> Enum.drop(skip) |> Enum.take_while(&word_char?/1) |> length()
    pos - skip - word
  end

  def word_end(buf, pos) do
    g = buf |> String.graphemes() |> Enum.drop(pos)
    skip = Enum.take_while(g, &(not word_char?(&1))) |> length()
    word = g |> Enum.drop(skip) |> Enum.take_while(&word_char?/1) |> length()
    pos + skip + word
  end

  defp word_char?(c), do: c =~ ~r/^[\p{L}\p{N}_]$/u

  # Tab: the word before the cursor completed from `words`; Tab again, the next match.
  defp complete(s, words) do
    {prefix_start, cands, cycle} =
      case s.tab do
        {start, cands, i} -> {start, cands, i + 1}
        nil ->
          {a, _} = String.split_at(s.buf, s.pos)
          word = a |> String.split(" ") |> List.last()
          start = s.pos - String.length(word)
          low = String.downcase(word)
          cands = words |> Enum.filter(&String.starts_with?(String.downcase(&1), low)) |> Enum.uniq()
          {start, if(word == "" and start == 0, do: [], else: cands), 0}
      end

    case cands do
      [] -> s
      _ ->
        pick = Enum.at(cands, rem(cycle, length(cands)))
        # (a nick at the line's start: "nick: ")
        pick = if prefix_start == 0 and not String.starts_with?(pick, ["/", "#", "&"]), do: pick <> ": ", else: pick <> " "
        {_, after_} = String.split_at(s.buf, s.pos)
        before = String.slice(s.buf, 0, prefix_start)
        %{s | buf: before <> pick <> after_, pos: prefix_start + String.length(pick), tab: {prefix_start, cands, cycle}}
    end
  end
end
