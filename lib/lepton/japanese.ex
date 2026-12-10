defmodule Lepton.Japanese do
  @moduledoc """
  Japanese typing: romaji to kana as you type (`Lepton.Kana`), then
  Space to convert to kanji, from SKK's dictionary (`Lepton.Japanese.Dict`).

  The reading is shown underlined while it's typed (`nihongo` にほんご).
  Space converts it, split into words (わたし|は|がくせい|です → 私は学生
  です), the first word highlighted: Space again (or Down) is its next
  candidate, and the list of them shows; Shift+Space (or Up) the one
  before; 1 to 9 picks one from the list; Left and Right move to another
  word; Shift+Left and Shift+Right make the word shorter or longer.
  Return enters the text; Backspace or Esc goes back to the reading. F7
  makes the reading (or the word) katakana, F6 hiragana. Return without
  converting enters the kana; Esc throws the reading away.

  `key/2` takes the state and a key and returns `{:ok, state, committed,
  preedit}` (the key was used: `preedit` is `{text, from, to}`, the
  bytes from..to highlighted, or `""`) or `{:pass, state, committed}`
  (the key goes on to the program, after the committed text).
  Keys: `{:text, "a"}` (a character typed, Shift applied), `:space`,
  `:shift_space`, `:enter`, `:backspace`, `:esc`, `:left`, `:right`,
  `:shift_left`, `:shift_right`, `:up`, `:down`, `{:f, n}` and `:other`.
  """

  alias Lepton.Japanese.Dict
  alias Lepton.Kana

  # Words that are better left in kana (particles, endings and the like):
  # conversion keeps them as they are, and they cost less as a split.
  @kana_words MapSet.new(~w(は が を に で と の も へ や か ね よ な だ た て ば し わ ぞ さ
    です ます でした ました ません ましょう ない たい いる いた いて ある あった あって する した して します しない
    こと もの とき ため から まで より けど けれど ので のに など ほど だけ しか この その あの どの これ それ あれ どれ
    ここ そこ どこ いい よい とても もう まだ ちょっと でも では には とは へは での からの という って だった でしょう ください))

  @page 9

  @particles MapSet.new(~w(は が を に で と の も へ や か ね よ))
  # (what follows a verb: 書きます, 書いた, 書かない ...)
  @endings ~w(ま た て な ば だ ず ぬ る れ)

  def new, do: %{kana: "", pending: "", conv: nil}

  def empty?(%{kana: "", pending: "", conv: nil}), do: true
  def empty?(_), do: false

  @doc "All of it as text, as it would be entered now."
  def text(%{conv: %{segs: segs}}), do: Enum.map_join(segs, &chosen/1)
  def text(st), do: Kana.flush({st.kana, st.pending})

  # -- typing the reading ------------------------------------------------------------------

  def key(%{conv: nil} = st, {:text, ch}) do
    {kana, pending} =
      cond do
        ch =~ ~r/^[a-z']$/ -> Kana.feed({st.kana, st.pending}, ch)
        p = Kana.punct(ch) -> {text(st) <> p, ""}
        true -> {text(st) <> ch, ""}
      end

    ok(%{st | kana: kana, pending: pending}, "")
  end

  def key(%{conv: nil} = st, key) do
    cond do
      empty?(st) -> {:pass, st, ""}
      key in [:space, :shift_space] -> convert(st)
      key == :enter -> {:ok, new(), text(st), ""}
      key == :esc -> {:ok, new(), "", ""}
      key == :backspace -> ok(backspace(st), "")
      key == {:f, 7} -> ok(%{st | kana: Kana.katakana(text(st)), pending: ""}, "")
      key == {:f, 6} -> ok(%{st | kana: Kana.hiragana(text(st)), pending: ""}, "")
      true -> {:pass, new(), text(st)}
    end
  end

  # -- converting ---------------------------------------------------------------------------

  def key(%{conv: c} = st, key) do
    seg = Enum.at(c.segs, c.focus)

    case key do
      k when k in [:space, :down] -> ok(set_word(st, rem(seg.i + 1, length(seg.words)), true), "")
      k when k in [:shift_space, :up] -> ok(set_word(st, rem(seg.i - 1 + length(seg.words), length(seg.words)), true), "")
      :left -> ok(%{st | conv: %{c | focus: max(c.focus - 1, 0), list: false}}, "")
      :right -> ok(%{st | conv: %{c | focus: min(c.focus + 1, length(c.segs) - 1), list: false}}, "")
      :shift_left -> ok(resize(st, -1), "")
      :shift_right -> ok(resize(st, 1), "")
      :enter -> {:ok, new(), commit(st), ""}
      k when k in [:backspace, :esc] -> ok(%{st | conv: nil}, "")
      {:f, 7} -> ok(pick_word(st, Kana.katakana(seg.reading)), "")
      {:f, 6} -> ok(pick_word(st, Kana.hiragana(seg.reading)), "")
      {:text, <<d>>} when c.list and d in ?1..?9 -> pick_listed(st, d - ?0)
      {:text, _} -> (done = commit(st); {:ok, st, more, preedit} = key(new(), key); {:ok, st, done <> more, preedit})
      _ -> {:pass, new(), commit(st)}
    end
  end

  # 1 to 9 in the list: that candidate.
  defp pick_listed(st, n) do
    seg = Enum.at(st.conv.segs, st.conv.focus)
    i = div(seg.i, @page) * @page + n - 1
    if i < length(seg.words), do: ok(set_word(st, i, false), ""), else: ok(st, "")
  end

  defp pick_word(st, word) do
    seg = Enum.at(st.conv.segs, st.conv.focus)

    case Enum.find_index(seg.words, &(&1 == word)) do
      nil -> st |> update_seg(%{seg | words: seg.words ++ [word], i: length(seg.words)})
      i -> set_word(st, i, false)
    end
  end

  defp set_word(st, i, list?) do
    seg = Enum.at(st.conv.segs, st.conv.focus)
    st = update_seg(st, %{seg | i: i})
    %{st | conv: %{st.conv | list: list? and length(seg.words) > 1}}
  end

  defp update_seg(st, seg), do: %{st | conv: %{st.conv | segs: List.replace_at(st.conv.segs, st.conv.focus, seg)}}

  defp convert(st) do
    reading = text(st)
    %{st | kana: reading, pending: "", conv: %{segs: segment(reading), focus: 0, list: false}} |> ok("")
  end

  # The words chosen are remembered (Dict.learn/2), and offered first next time.
  defp commit(%{conv: %{segs: segs}}) do
    for s <- segs, s.i != 0, do: Dict.learn(s.reading, chosen(s))
    Enum.map_join(segs, &chosen/1)
  end

  # Shift+Left / Shift+Right: the word one kana shorter or longer, the
  # rest split again.
  defp resize(%{conv: c} = st, by) do
    {before, [seg | after_]} = Enum.split(c.segs, c.focus)
    rest = String.graphemes(seg.reading <> Enum.map_join(after_, & &1.reading))
    len = String.length(seg.reading) + by

    if len < 1 or len > length(rest) do
      st
    else
      {piece, others} = Enum.split(rest, len)
      segs = before ++ [make_seg(Enum.join(piece))] ++ segment(Enum.join(others))
      %{st | conv: %{c | segs: segs, list: false}}
    end
  end

  defp backspace(%{pending: p} = st) when p != "", do: %{st | pending: String.slice(p, 0..-2//1)}
  defp backspace(st), do: %{st | kana: String.slice(st.kana, 0..-2//1)}

  defp chosen(seg), do: Enum.at(seg.words, seg.i)

  defp ok(st, done), do: {:ok, st, done, preedit(st)}

  @doc "What is shown while composing: `{text, from, to}` (bytes highlighted), or `\"\"`."
  def preedit(%{conv: %{segs: segs, focus: f}}) do
    words = Enum.map(segs, &chosen/1)
    from = words |> Enum.take(f) |> Enum.map(&byte_size/1) |> Enum.sum()
    {Enum.join(words), from, from + byte_size(Enum.at(words, f))}
  end

  def preedit(st) do
    shown = st.kana <> st.pending
    if shown == "", do: "", else: {shown, byte_size(shown), byte_size(shown)}
  end

  @doc """
  The candidates to show in a list, when it is open: `{words, selected,
  label}` (a page of up to 9, the selected one's index in it, and
  `"3/12"`), or nil.
  """
  def candidates(%{conv: %{list: true, segs: segs, focus: f}}) do
    seg = Enum.at(segs, f)
    page = div(seg.i, @page)
    {Enum.slice(seg.words, page * @page, @page), rem(seg.i, @page), "#{seg.i + 1}/#{length(seg.words)}"}
  end

  def candidates(_), do: nil

  # -- splitting a reading into words ---------------------------------------------------------

  @doc """
  Split a reading into words: the split costing least, where a word in
  the dictionary costs 1, a particle 0.3, another ending left in kana
  0.5, and a kana that is neither 1.5 (a one-kana word 1.6). A word
  doesn't take in a particle after it when it is a word without it
  (きょうは: 今日 は, not 教派). Kana left as they are, side by side, are
  one piece.
  """
  def segment(""), do: []

  def segment(reading) do
    chars = reading |> String.graphemes() |> List.to_tuple()
    n = tuple_size(chars)

    best =
      Enum.reduce((n - 1)..0//-1, %{n => {0.0, []}}, fn i, best ->
        choice =
          for len <- 1..min(16, n - i),
              piece <- [Enum.map_join(i..(i + len - 1), &elem(chars, &1))],
              cost <- [cost(piece, len)],
              cost != nil do
            {rest, segs} = best[i + len]
            {cost + rest, [{piece, kind(piece, len)} | segs]}
          end
          |> Enum.min_by(&elem(&1, 0))

        Map.put(best, i, choice)
      end)

    {_, pieces} = best[0]

    pieces =
      pieces
      |> Enum.chunk_while(nil, &join_kana/2, &if(&1, do: {:cont, &1, nil}, else: {:cont, nil}))
      |> Enum.map(fn {piece, kind} -> {piece, kind == :kana} end)

    # (a verb before an ending, or last: 書く before 核)
    pieces
    |> Enum.zip(tl(pieces) ++ [nil])
    |> Enum.map(fn {{piece, kana?}, next} -> make_seg(piece, verb?(piece, next), kana?) end)
  end

  # A verb: inflected (行き before ます, 書い before た) or as the dictionary
  # has it (書く), last.
  defp verb?(piece, nil), do: String.ends_with?(piece, ~w(う く す つ ぬ ふ む ゆ る ぐ ず ぶ ぷ))
  defp verb?(_piece, {next, _}), do: String.starts_with?(next, @endings)

  # Kana left as they are, side by side, become one piece.
  defp join_kana({p, :kana}, {q, :kana}), do: {:cont, {q <> p, :kana}}
  defp join_kana(x, nil), do: {:cont, x}
  defp join_kana(x, prev), do: {:cont, prev, x}

  defp cost(piece, len) do
    cond do
      MapSet.member?(@particles, piece) -> 0.3
      MapSet.member?(@kana_words, piece) -> 0.5
      takes_particle?(piece, len) -> nil
      Dict.words(piece) != [] -> if len == 1, do: 1.6, else: word_cost(piece, len)
      len > 1 and okuri_words(piece) != [] -> word_cost(piece, len)
      len == 1 -> 1.5
      true -> nil
    end
  end

  # (a word starting with a particle's kana costs a little more: ともだち と
  # えいが を, not ともだち とえい が を)
  defp word_cost(piece, len), do: 1.0 - 0.01 * len + if(MapSet.member?(@particles, String.first(piece)), do: 0.05, else: 0.0)

  # A word and the particle after it (きょう は), or one word? (は を へ:
  # few words end in them; many end in が, に, と: 映画, 日本に, 人)
  defp takes_particle?(piece, len) do
    {stem, last} = String.split_at(piece, -1)
    len > 1 and last in ~w(は を へ) and Dict.words(stem) != []
  end

  defp kind(piece, len) do
    cond do
      MapSet.member?(@kana_words, piece) -> :kana
      len == 1 and Dict.words(piece) == [] -> :kana
      true -> :word
    end
  end

  # 書く: the stem's words (かk: 書) with the kana ending (く).
  defp okuri_words(piece) do
    {stem, last} = String.split_at(piece, -1)

    case stem != "" && Kana.okuri(last) do
      c when is_binary(c) -> Enum.map(Dict.okuri(stem <> c), &(&1 <> last))
      _ -> []
    end
  end

  @doc false
  # A word's candidates: the one chosen before, then the dictionary's
  # (the inflected ones first for a verb), then the kana.
  def make_seg(reading, verb? \\ false, kana? \\ false) do
    kana? = kana? or MapSet.member?(@kana_words, reading)
    {nasi, ari} = {Dict.words(reading), okuri_words(reading)}
    found = if verb?, do: ari ++ nasi, else: nasi ++ ari
    plain = [reading, Kana.katakana(reading)]
    words = if kana? or found == [], do: plain ++ found, else: found ++ plain
    learned = Dict.learned(reading)
    words = Enum.uniq(if(learned, do: [learned | words], else: words))
    %{reading: reading, words: words, i: 0}
  end
end
