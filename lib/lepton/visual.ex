defmodule Lepton.Visual do
  @moduledoc """
  Text in the order it is drawn, for the desktop's own text (the taskbar,
  its menus; `Lepton.Photon.Canvas`), which draws Unifont glyphs side by
  side: `units/1` splits text into what is drawn in one place, a
  character and the marks that go on it (`ā`, Thai `กั`, Hindi `हं`), in
  drawing order.

  - Marks over or under a letter (Unicode's nonspacing marks) are drawn
    on it; vowel signs that take their own space are drawn after it,
    and those written before their consonant (Hindi ि, Bengali ে, Tamil ெ,
    Burmese ေ, Khmer េ) before it.
  - Arabic letters take their joined forms (initial, medial, final),
    Persian's, Urdu's and Pashto's too, and lam alef its ligature. A
    zero-width non-joiner (می‌خواهم) keeps two letters apart.
  - Hebrew and Arabic run right to left.

  It is no full shaper: conjuncts show their virama (न्द), but each word is
  readable.
  """

  alias Lepton.Wayland.Font.Joined

  @first_joined Joined.first()
  @last_joined Joined.last()

  @doc "Is `cp` one of the joined forms drawn for Pashto's letters (`Lepton.Wayland.Font.Joined`)?"
  defguard joined_form?(cp) when cp in @first_joined..@last_joined

  @doc "The text as drawing units: a list of strings, each one character and its marks."
  def units(text) do
    if ascii?(text) do
      String.graphemes(text)
    else
      text
      |> arabic()
      # (joiners have had their say: they aren't drawn)
      |> String.replace(["\u200C", "\u200D"], "")
      |> String.graphemes()
      |> Enum.flat_map(&split/1)
      |> rtl()
    end
  end

  defp ascii?(text), do: for(<<c <- text>>, reduce: true, do: (acc -> acc and c < 128))

  # -- marks ---------------------------------------------------------------------------------------

  # A grapheme as units: a base and its nonspacing marks; spacing vowel
  # signs after it (or, written first, before it).
  defp split(g) do
    case String.to_charlist(g) do
      [_] -> [g]
      cps ->
        {pre, units} =
          Enum.reduce(cps, {[], []}, fn cp, {pre, units} ->
            cond do
              pre_base?(cp) -> {pre ++ [[cp]], units}
              cp in [0x09CB, 0x09CC] -> {pre ++ [[0x09C7]], units ++ [[if(cp == 0x09CB, do: 0x09BE, else: 0x09D7)]]}
              cp in [0x0BCA, 0x0BCC] -> {pre ++ [[0x0BC6]], units ++ [[if(cp == 0x0BCA, do: 0x0BBE, else: 0x0BD7)]]}
              cp == 0x0BCB -> {pre ++ [[0x0BC7]], units ++ [[0x0BBE]]}
              spacing?(cp) -> {pre, units ++ [[cp]]}
              mark?(cp) and units != [] -> {pre, List.update_at(units, -1, &(&1 ++ [cp]))}
              true -> {pre, units ++ [[cp]]}
            end
          end)

        Enum.map(pre ++ units, &List.to_string/1)
    end
  end

  # Vowel signs written before the consonant they follow.
  defp pre_base?(cp), do: cp in [0x093F, 0x09BF, 0x09C7, 0x09C8, 0x0BC6, 0x0BC7, 0x0BC8, 0x1031, 0x103C, 0x17C1, 0x17C2, 0x17C3]

  # Vowel signs (and the like) that take their own space (Unicode's Mc).
  @spacing [0x0903..0x0903, 0x093B..0x093B, 0x093E..0x0940, 0x0949..0x094C, 0x094E..0x094F, 0x0982..0x0983, 0x09BE..0x09C0, 0x09D7..0x09D7,
            0x0BBE..0x0BBF, 0x0BC1..0x0BC2, 0x0BD7..0x0BD7, 0x102B..0x102C, 0x1038..0x1038, 0x103B..0x103B, 0x1056..0x1057,
            0x17B6..0x17B6, 0x17BE..0x17C0, 0x17C4..0x17C5, 0x17C7..0x17C8]

  defp spacing?(cp), do: Enum.any?(@spacing, &(cp in &1))

  # Combining marks: drawn over or under the character before.
  @marks [0x0300..0x036F, 0x0483..0x0489, 0x0591..0x05BD, 0x05BF..0x05BF, 0x05C1..0x05C2, 0x05C4..0x05C5, 0x05C7..0x05C7,
          0x0610..0x061A, 0x064B..0x065F, 0x0670..0x0670, 0x06D6..0x06DC, 0x06DF..0x06E4, 0x06E7..0x06E8, 0x06EA..0x06ED,
          0x0900..0x0903, 0x093A..0x094F, 0x0951..0x0957, 0x0962..0x0963, 0x0981..0x0983, 0x09BC..0x09BC, 0x09BE..0x09C4,
          0x09C7..0x09C8, 0x09CB..0x09CD, 0x09D7..0x09D7, 0x09E2..0x09E3, 0x0B82..0x0B82, 0x0BBE..0x0BC2, 0x0BC6..0x0BC8,
          0x0BCA..0x0BCD, 0x0BD7..0x0BD7, 0x0E31..0x0E31, 0x0E34..0x0E3A, 0x0E47..0x0E4E, 0x0EB1..0x0EB1, 0x0EB4..0x0EBC,
          0x0EC8..0x0ECE, 0x102B..0x103E, 0x1056..0x1059, 0x17B4..0x17D3, 0x17DD..0x17DD, 0x1AB0..0x1AFF, 0x1DC0..0x1DFF,
          0x200C..0x200D, 0x20D0..0x20FF, 0xFE00..0xFE0F, 0xFE20..0xFE2F]

  @doc "Is `cp` a combining mark?"
  def mark?(cp), do: Enum.any?(@marks, &(cp in &1))

  # -- right to left -------------------------------------------------------------------------------

  # Runs of Hebrew and Arabic (and the spaces between their words) reversed.
  defp rtl(units) do
    dirs = Enum.map(units, &direction/1)

    if :rtl not in dirs do
      units
    else
      resolved = resolve(dirs)

      units
      |> Enum.zip(resolved)
      |> Enum.chunk_by(&elem(&1, 1))
      |> Enum.flat_map(fn [{_, dir} | _] = run -> if dir == :rtl, do: run |> Enum.map(&elem(&1, 0)) |> Enum.reverse(), else: Enum.map(run, &elem(&1, 0)) end)
    end
  end

  # Neutral characters between two right-to-left ones are right to left too.
  defp resolve(dirs) do
    t = List.to_tuple(dirs)
    n = tuple_size(t)
    strong = fn range -> Enum.find_value(range, fn j -> if elem(t, j) != :neutral, do: elem(t, j) end) end

    for i <- 0..(n - 1) do
      case elem(t, i) do
        :neutral -> if strong.((i - 1)..0//-1) == :rtl and strong.((i + 1)..(n - 1)//1) == :rtl, do: :rtl, else: :ltr
        d -> d
      end
    end
  end

  defp direction(<<cp::utf8, _::binary>>) do
    cond do
      cp in 0x0590..0x08FF or cp in 0xFB1D..0xFDFF or cp in 0xFE70..0xFEFF or joined_form?(cp) -> :rtl
      cp in [?\s, ?-, ?., ?,, ?(, ?)] -> :neutral
      true -> :ltr
    end
  end

  # -- Arabic joining ---------------------------------------------------------------------------------

  # letter => {isolated, joins both sides?}: its forms follow (isolated,
  # final, then initial and medial for a letter joining both sides) in
  # Arabic Presentation Forms-B.
  @arabic Map.merge(Joined.letters(), %{
    0x0621 => {0xFE80, :none}, 0x0622 => {0xFE81, :right}, 0x0623 => {0xFE83, :right}, 0x0624 => {0xFE85, :right},
    0x0625 => {0xFE87, :right}, 0x0626 => {0xFE89, :dual}, 0x0627 => {0xFE8D, :right}, 0x0628 => {0xFE8F, :dual},
    0x0629 => {0xFE93, :right}, 0x062A => {0xFE95, :dual}, 0x062B => {0xFE99, :dual}, 0x062C => {0xFE9D, :dual},
    0x062D => {0xFEA1, :dual}, 0x062E => {0xFEA5, :dual}, 0x062F => {0xFEA9, :right}, 0x0630 => {0xFEAB, :right},
    0x0631 => {0xFEAD, :right}, 0x0632 => {0xFEAF, :right}, 0x0633 => {0xFEB1, :dual}, 0x0634 => {0xFEB5, :dual},
    0x0635 => {0xFEB9, :dual}, 0x0636 => {0xFEBD, :dual}, 0x0637 => {0xFEC1, :dual}, 0x0638 => {0xFEC5, :dual},
    0x0639 => {0xFEC9, :dual}, 0x063A => {0xFECD, :dual}, 0x0641 => {0xFED1, :dual}, 0x0642 => {0xFED5, :dual},
    0x0643 => {0xFED9, :dual}, 0x0644 => {0xFEDD, :dual}, 0x0645 => {0xFEE1, :dual}, 0x0646 => {0xFEE5, :dual},
    0x0647 => {0xFEE9, :dual}, 0x0648 => {0xFEED, :right}, 0x0649 => {0xFEEF, :right}, 0x064A => {0xFEF1, :dual},
    # Persian's and Urdu's (Presentation Forms-A)
    0x0671 => {0xFB50, :right}, 0x067E => {0xFB56, :dual}, 0x0679 => {0xFB66, :dual}, 0x0686 => {0xFB7A, :dual},
    0x0688 => {0xFB88, :right}, 0x0698 => {0xFB8A, :right}, 0x0691 => {0xFB8C, :right}, 0x06A9 => {0xFB8E, :dual},
    0x06AF => {0xFB92, :dual}, 0x06BA => {0xFB9E, :right}, 0x06C1 => {0xFBA6, :dual}, 0x06BE => {0xFBAA, :dual},
    0x06D2 => {0xFBAE, :right}, 0x06CC => {0xFBFC, :dual},
    # Pashto's that are there (`Lepton.Wayland.Font.Joined` has the others)
    0x06C0 => {0xFBA4, :right}, 0x06D0 => {0xFBE4, :dual},
    # the tatweel, a line between joined letters, has one form
    0x0640 => {0x0640, :line}
  })

  # The zero-width non-joiner and joiner: characters that aren't drawn, and
  # say whether the letter beside them joins.
  @joiner 0x200D
  defguardp joiner?(cp) when cp in 0x200C..@joiner

  # The initial and medial forms: those that join to the next letter.
  @joins_next Map.new([{0x0640, true}, {@joiner, true} | for({_, {iso, :dual}} <- @arabic, form <- [iso + 2, iso + 3], do: {form, true})])

  # lam + alef (آ أ إ ا) => the ligature's isolated form (its final form is next)
  @lam_alef %{0x0622 => 0xFEF5, 0x0623 => 0xFEF7, 0x0625 => 0xFEF9, 0x0627 => 0xFEFB}

  @doc "Arabic letters in their joined forms (text without Arabic is as it was)."
  def arabic(text) do
    cps = String.to_charlist(text)
    if Enum.any?(cps, &Map.has_key?(@arabic, &1)), do: cps |> join([], true) |> List.to_string(), else: text
  end

  @doc """
  `arabic/1` for a list of graphemes in a terminal's cells, each staying in
  its own: lam alef keeps its two letters, joined.
  """
  def joined(graphemes) do
    if Enum.any?(graphemes, &match?(<<cp::utf8, _::binary>> when is_map_key(@arabic, cp), &1)) do
      cps = graphemes |> Enum.map(&String.to_charlist/1)
      forms = cps |> Enum.concat() |> join([], false)

      {out, []} =
        Enum.map_reduce(cps, forms, fn g, forms ->
          {g, forms} = Enum.split(forms, length(g))
          {List.to_string(g), forms}
        end)

      out
    else
      graphemes
    end
  end

  defp join([], acc, _ligatures?), do: Enum.reverse(acc)

  defp join([cp | rest], acc, ligatures?) do
    case @arabic[cp] do
      nil ->
        join(rest, [cp | acc], ligatures?)

      {iso, kind} ->
        before = joins_next?(acc)
        {next, after_marks} = next_letter(rest)

        cond do
          # lam alef: one glyph
          ligatures? and cp == 0x0644 and Map.has_key?(@lam_alef, next) ->
            {marks, [_alef | rest2]} = Enum.split_while(rest, &mark?/1)
            lig = @lam_alef[next] + if(before, do: 1, else: 0)
            join(rest2, Enum.reverse(marks) ++ [lig | acc], ligatures?)

          true ->
            after? = kind == :dual and after_marks != nil and joining?(next)

            form =
              case {kind, before, after?} do
                {k, _, _} when k in [:none, :line] -> iso
                {:right, true, _} -> iso + 1
                {:right, false, _} -> iso
                {:dual, true, true} -> iso + 3
                {:dual, true, false} -> iso + 1
                {:dual, false, true} -> iso + 2
                {:dual, false, false} -> iso
              end

            join(rest, [form | acc], ligatures?)
        end
    end
  end

  # (marks go on a letter without parting it from the next; a joiner is no mark here)
  defp skip_marks(cps), do: Enum.drop_while(cps, &(mark?(&1) and not joiner?(&1)))

  # The next letter after any marks: {cp, rest} or {nil, nil}.
  defp next_letter(rest) do
    case skip_marks(rest) do
      [cp | more] -> {cp, more}
      [] -> {nil, nil}
    end
  end

  defp joining?(@joiner), do: true
  defp joining?(cp), do: match?({_, k} when k in [:dual, :right, :line], @arabic[cp])

  # Does the letter before (already in its form, marks skipped) join to the next one?
  defp joins_next?(acc) do
    case skip_marks(acc) do
      [prev | _] -> is_map_key(@joins_next, prev)
      [] -> false
    end
  end
end
