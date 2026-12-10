defmodule Lepton.Kana do
  @moduledoc """
  Romaji to kana, as Japanese input methods type it (the wapuro
  romanization: `ka` か, `shi` or `si` し, `kya` きゃ, `kka` っか,
  `nn` or `n'` ん, `xa` or `la` ぁ, `-` ー).

  `feed/2` takes the kana so far and the romaji not yet a kana, adds a
  key and returns both again: `feed({"に", "h"}, "o")` is `{"にほ", ""}`.
  A letter that can't start a kana stays as it is.
  """

  @vowels ~w(a i u e o)

  @plain %{
    "a" => "あ", "i" => "い", "u" => "う", "e" => "え", "o" => "お",
    "ka" => "か", "ki" => "き", "ku" => "く", "ke" => "け", "ko" => "こ",
    "sa" => "さ", "si" => "し", "shi" => "し", "su" => "す", "se" => "せ", "so" => "そ",
    "ta" => "た", "ti" => "ち", "chi" => "ち", "tu" => "つ", "tsu" => "つ", "te" => "て", "to" => "と",
    "na" => "な", "ni" => "に", "nu" => "ぬ", "ne" => "ね", "no" => "の",
    "ha" => "は", "hi" => "ひ", "hu" => "ふ", "fu" => "ふ", "he" => "へ", "ho" => "ほ",
    "ma" => "ま", "mi" => "み", "mu" => "む", "me" => "め", "mo" => "も",
    "ya" => "や", "yi" => "い", "yu" => "ゆ", "ye" => "いぇ", "yo" => "よ",
    "ra" => "ら", "ri" => "り", "ru" => "る", "re" => "れ", "ro" => "ろ",
    "la" => "ぁ", "li" => "ぃ", "lu" => "ぅ", "le" => "ぇ", "lo" => "ぉ",
    "wa" => "わ", "wi" => "うぃ", "wu" => "う", "we" => "うぇ", "wo" => "を",
    "ga" => "が", "gi" => "ぎ", "gu" => "ぐ", "ge" => "げ", "go" => "ご",
    "za" => "ざ", "zi" => "じ", "ji" => "じ", "zu" => "ず", "ze" => "ぜ", "zo" => "ぞ",
    "da" => "だ", "di" => "ぢ", "du" => "づ", "de" => "で", "do" => "ど",
    "ba" => "ば", "bi" => "び", "bu" => "ぶ", "be" => "べ", "bo" => "ぼ",
    "pa" => "ぱ", "pi" => "ぴ", "pu" => "ぷ", "pe" => "ぺ", "po" => "ぽ",
    "fa" => "ふぁ", "fi" => "ふぃ", "fe" => "ふぇ", "fo" => "ふぉ", "fyu" => "ふゅ",
    "va" => "ゔぁ", "vi" => "ゔぃ", "vu" => "ゔ", "ve" => "ゔぇ", "vo" => "ゔぉ",
    "sha" => "しゃ", "shu" => "しゅ", "she" => "しぇ", "sho" => "しょ",
    "cha" => "ちゃ", "chu" => "ちゅ", "che" => "ちぇ", "cho" => "ちょ",
    "ja" => "じゃ", "ju" => "じゅ", "je" => "じぇ", "jo" => "じょ",
    "tsa" => "つぁ", "tsi" => "つぃ", "tse" => "つぇ", "tso" => "つぉ",
    "thi" => "てぃ", "thu" => "てゅ", "dhi" => "でぃ", "dhu" => "でゅ",
    "twu" => "とぅ", "dwu" => "どぅ",
    "wha" => "うぁ", "whi" => "うぃ", "whe" => "うぇ", "who" => "うぉ",
    "kwa" => "くぁ", "gwa" => "ぐぁ",
    "nn" => "ん", "n'" => "ん", "xn" => "ん",
    "xa" => "ぁ", "xi" => "ぃ", "xu" => "ぅ", "xe" => "ぇ", "xo" => "ぉ",
    "xya" => "ゃ", "xyu" => "ゅ", "xyo" => "ょ", "lya" => "ゃ", "lyu" => "ゅ", "lyo" => "ょ",
    "xtu" => "っ", "xtsu" => "っ", "ltu" => "っ", "ltsu" => "っ",
    "xwa" => "ゎ", "lwa" => "ゎ", "xka" => "ゕ", "xke" => "ゖ"
  }

  # ky- gy- ... : the i-row kana and a small ya, yu, yo (kya きゃ)
  @youon for {c, k} <- [{"k", "き"}, {"g", "ぎ"}, {"s", "し"}, {"z", "じ"}, {"j", "じ"}, {"t", "ち"}, {"c", "ち"}, {"d", "ぢ"}, {"n", "に"}, {"h", "ひ"},
                     {"b", "び"}, {"p", "ぴ"}, {"m", "み"}, {"r", "り"}],
                 {v, small} <- [{"a", "ゃ"}, {"i", "ぃ"}, {"u", "ゅ"}, {"e", "ぇ"}, {"o", "ょ"}],
                 into: %{},
                 do: {c <> "y" <> v, k <> small}

  @table Map.merge(@youon, @plain)
  @prefixes @table |> Map.keys() |> Enum.flat_map(fn k -> for n <- 1..(String.length(k) - 1)//1, do: String.slice(k, 0, n) end) |> MapSet.new()

  @punct %{"-" => "ー", "." => "。", "," => "、", "[" => "「", "]" => "」", "/" => "・", "~" => "〜", "?" => "？", "!" => "！"}

  @doc "The kana `romaji` types whole, or nil (`\"kya\"` → きゃ)."
  def kana(romaji), do: @table[romaji]

  @doc "Punctuation the Japanese keys type (`.` 。, `,` 、, `-` ー, `[` 「), or nil."
  def punct(key), do: @punct[key]

  @doc "Add a key (a lowercase letter, or `'`) to `{kana, pending}`."
  def feed({kana, pending}, key), do: settle(kana, pending <> key)

  @doc "Finish what is pending: a lone `n` is ん, other letters stay as they are."
  def flush({kana, "n"}), do: kana <> "ん"
  def flush({kana, pending}), do: kana <> pending

  @doc "Romaji to kana, from the start (for tests and conversions): the text."
  def from_romaji(romaji) do
    romaji
    |> String.graphemes()
    |> Enum.reduce({"", ""}, fn ch, {kana, pending} ->
      cond do
        p = punct(ch) -> {flush({kana, pending}) <> p, ""}
        ch =~ ~r/^[a-z']$/ -> feed({kana, pending}, ch)
        true -> {flush({kana, pending}) <> ch, ""}
      end
    end)
    |> flush()
  end

  defp settle(kana, ""), do: {kana, ""}

  defp settle(kana, pending) do
    cond do
      k = @table[pending] ->
        {kana <> k, ""}

      MapSet.member?(@prefixes, pending) ->
        {kana, pending}

      true ->
        <<a::utf8, rest::binary>> = pending
        first = <<a::utf8>>

        cond do
          # kka: っか (the same consonant twice, but not n)
          first not in ["n" | @vowels] and String.starts_with?(rest, first) -> settle(kana <> "っ", rest)
          # n before another consonant: ん (kanji かんじ)
          first == "n" -> settle(kana <> "ん", rest)
          true -> settle(kana <> first, rest)
        end
    end
  end

  @doc "Hiragana to katakana (other characters stay as they are)."
  def katakana(text), do: for(<<c::utf8 <- text>>, into: "", do: <<if(c in 0x3041..0x3096 or c in 0x309D..0x309E, do: c + 0x60, else: c)::utf8>>)

  @doc "Katakana to hiragana."
  def hiragana(text), do: for(<<c::utf8 <- text>>, into: "", do: <<if(c in 0x30A1..0x30F6 or c in 0x30FD..0x30FE, do: c - 0x60, else: c)::utf8>>)

  @okuri (for c <- ~w(k s t n h m y r w g z d b p), v <- @vowels, k <- [@plain[c <> v]], k != nil and String.length(k) == 1, into: %{}, do: {k, c})
         |> Map.merge(for(v <- @vowels, into: %{}, do: {@plain[v], v}))
         |> Map.merge(%{"っ" => "t", "ん" => "n"})

  @doc """
  The romaji consonant of a kana, as SKK's dictionaries write a word's
  inflected ending (書く: `かk`): `\"く\"` → `\"k\"`, `\"っ\"` → `\"t\"`,
  `\"ん\"` → `\"n\"`, a vowel → itself; nil for other characters.
  """
  def okuri(kana), do: @okuri[kana]
end
