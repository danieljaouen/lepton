defmodule Lepton.BidiTest do
  use ExUnit.Case, async: true

  alias Lepton.{Bidi, Screen}

  defp drawn(text, cols \\ 40), do: Screen.new(1, cols) |> Screen.feed(text) |> row()

  defp row(screen) do
    cells = for x <- 0..(screen.cols - 1), do: Screen.cell(screen, x, 0)
    cells = case Bidi.visual(cells) do {cells, _} -> cells; nil -> cells end
    Enum.map_join(cells, &elem(&1, 0))
  end

  # Cases of Unicode's BidiCharacterTest.txt: characters, paragraph direction, levels.
  test "levels: as Unicode's test file has them" do
    for {chars, dir, levels} <- [
          {"05D0 05D1 0028 05D2 05D3 005B 0026 0065 0066 005D 002E 0029 0067 0068", :ltr, "1 1 0 1 1 0 0 0 0 0 0 0 0 0"},
          {"05D0 0020 0028 05D1 0029 0020 0063", :ltr, "1 1 1 1 1 0 0"},
          {"0061 0028 05D1 0029 0063", :rtl, "2 1 1 1 2"}
        ] do
      cps = chars |> String.split() |> Enum.map(&String.to_integer(&1, 16))
      assert cps |> Bidi.levels(dir) |> Enum.join(" ") == levels, chars
    end
  end

  test "a row: Hebrew words are turned round in place, numbers and the rest stay" do
    assert drawn("❯ echo שלום עולם x") |> String.trim_trailing() == "❯ echo םלוע םולש x"
    assert drawn("א 123 ב") |> String.trim_trailing() == "ב 123 א"
    assert drawn("א (ב) ג") |> String.trim_trailing() == "ג (ב) א"
    assert drawn("א 3.14% ב") |> String.trim_trailing() == "ב 3.14% א"
    # Nothing to do: nil, and the cells as they are.
    assert Bidi.visual([{"a", ""}, {" ", ""}]) == nil
  end

  test "frames and columns of spaces part a row; wide characters keep their two cells" do
    assert drawn("│ אב │ גד │") |> String.trim_trailing() == "│ בא │ דג │"
    assert drawn("אב   גד") |> String.trim_trailing() == "בא   דג"
    {cells, columns} = Bidi.visual([{"א", ""}, {"漢", ""}, {"", ""}, {"ב", ""}, {"ג", ""}])
    assert {Enum.map(cells, &elem(&1, 0)), columns} == {["א", "漢", "", "ג", "ב"], [0, 1, 2, 4, 3]}
  end

  test "a tagged line runs from its right edge, its full stop at the left" do
    s = Screen.new(1, 14) |> Screen.feed("12 \e[#{Bidi.tag()}mאב (c)." <> String.duplicate(" ", 4) <> "\e[0m")
    assert row(s) == "12     .(c) בא"
    # An empty one too: its cursor (column 3) is drawn at the right.
    s = Screen.new(1, 14) |> Screen.feed("12 \e[#{Bidi.tag()}m" <> String.duplicate(" ", 11) <> "\e[0m")
    {_, columns} = Bidi.visual(for(x <- 0..13, do: Screen.cell(s, x, 0)))
    assert columns == [0, 1, 2 | Enum.to_list(13..3//-1)]
    assert Lepton.Photon.Term.drawn_column(s, 3, 0) == 13
  end

  test "Arabic letters join, one to a cell: lam alef too, Persian's, across a tatweel" do
    # (a presentation form is the letter with its form: isolated, final, initial, medial)
    assert Lepton.Visual.joined(["ب", "ب", "ب"]) == ["ﺑ", "ﺒ", "ﺐ"]
    assert Lepton.Visual.joined(["ل", "ا"]) == ["ﻟ", "ﺎ"]
    assert Lepton.Visual.joined(["بَ", "ا"]) == ["ﺑَ", "ﺎ"]
    assert Lepton.Visual.joined(["پ", "ی"]) == ["ﭘ", "ﯽ"]
    assert Lepton.Visual.joined(["ب", "ـ", "ب"]) == ["ﺑ", "ـ", "ﺐ"]
    # (the desktop's own text has the ligature)
    assert Lepton.Visual.arabic("لا") == "ﻻ"
    assert drawn("كتاب") |> String.trim_trailing() == "ﺏﺎﺘﻛ"
  end

  test "Pashto: every letter of its own joins its neighbours, drawn with its ring, dots or tail" do
    alias Lepton.Wayland.Font
    form = fn letter, n -> {iso, _} = Font.Joined.letters()[hd(String.to_charlist(letter))]; <<iso + n::utf8>> end
    bits = fn <<cp::utf8>> -> {8, rows} = Font.glyph(cp); :binary.bin_to_list(rows) end
    right? = fn g -> Enum.any?(bits.(g), &(rem(&1, 2) == 1)) end
    left? = fn g -> Enum.any?(bits.(g), &(&1 >= 128)) end

    for l <- ~w[ټ ځ څ ښ ګ ڼ] do
      assert Lepton.Visual.joined(["ب", l, l, "ب"]) == ["ﺑ", form.(l, 3), form.(l, 3), "ﺐ"], l
      assert Lepton.Visual.joined([l, l]) == [form.(l, 2), form.(l, 1)], l
      # the line reaches the cell's edge where a letter joins
      assert right?.(form.(l, 1)) and left?.(form.(l, 2)) and left?.(form.(l, 3)) and right?.(form.(l, 3)), l
    end

    # these join only to the letter before
    for l <- ~w[ډ ړ ږ ۍ] do
      assert Lepton.Visual.joined(["ب", l, "ب"]) == ["ﺑ", form.(l, 1), "ﺏ"], l
      assert right?.(form.(l, 1)), l
    end

    # alone, each is drawn as Unifont draws it; joined, not as the Arabic letter it is like
    for {cp, {iso, _}} <- Font.Joined.letters(), do: assert(Font.glyph(iso) == Font.glyph(cp))
    assert bits.(form.("ټ", 3)) != bits.("ﺘ") and bits.(form.("ښ", 2)) != bits.("ﺳ")

    # Unicode has forms for ې and ۀ
    assert Lepton.Visual.joined(["ب", "ې", "ب"]) == ["ﺑ", "ﯧ", "ﺐ"]
    assert Lepton.Visual.joined(["ب", "ۀ"]) == ["ﺑ", "ﮥ"]

    # the taskbar's text: all joined, so no gaps, right to left
    assert Lepton.Visual.units("پښتو") == ["ﻮ", "ﺘ", form.("ښ", 3), "ﭘ"]
    assert Lepton.Photon.Canvas.text_width("پښتو") > 16
  end

  test "a zero-width non-joiner keeps letters apart, a joiner joins" do
    assert Lepton.Visual.joined(["م", "ی\u200C", "خ"]) == ["ﻣ", "ﯽ\u200C", "ﺥ"]
    assert Lepton.Visual.joined(["ل\u200C", "ا"]) == ["ﻝ\u200C", "ﺍ"]
    assert Lepton.Visual.arabic("ل\u200Cا") == "ﻝ\u200Cﺍ"
    assert Lepton.Visual.joined(["ه\u200D"]) == ["ﻫ\u200D"]
    # (and neither is drawn)
    assert Lepton.Visual.units("ی\u200Cخ") == ["ﺥ", "ﯼ"]
  end

  test "the direction of a line: by its first letter" do
    assert Bidi.direction("# 1. שלום hello") == :rtl
    assert Bidi.direction("- hello שלום") == :ltr
    assert Bidi.direction("مرحبا") == :rtl
    assert Bidi.direction("123 ... ") == nil
  end

  test "the screen: programs that turn text round themselves (mode 8), and those whose keys are commands" do
    s = Screen.new(2, 10)
    assert {"\e[8;1$y", s} = s |> Screen.feed("\e[8$p") |> Screen.take_replies()
    s = Screen.feed(s, "\e[8l\e[?8501h")
    assert {"\e[8;2$y", s} = s |> Screen.feed("\e[8$p") |> Screen.take_replies()
    assert s.commands and not s.bidi
    assert Lepton.Photon.Term.drawn_column(Screen.feed(s, "אב"), 0, 0) == 0
    refute Screen.feed(s, "\e[?8501l").commands
  end

  # Unifont's Hindi letters are 16 pixels wide, the cell 8: they were drawn as "?".
  test "letters drawn wider than their one cell are made narrower" do
    alias Lepton.Wayland.Font
    white = <<255, 255, 255, 255>>
    black = <<0, 0, 0, 255>>
    rows = Font.sized_rows("न", white, black, false, 16, 1)
    assert length(rows) == 16 and Enum.all?(rows, &(byte_size(&1) == 8 * 4))
    refute rows == Font.sized_rows("?", white, black, false, 16, 1)
    assert Enum.count(rows, &(:binary.match(&1, white) != :nomatch)) > 8
  end

  # esbuild's "⚡" (two cells; the terminal draws "!" for it) was drawn one
  # cell wide at 16 pixels: the row came out short and the Terminal window
  # crashed (as when tmux brought back a pane that showed it).
  test "a character fills the cells it is given at every text size" do
    alias Lepton.Wayland.Font
    white = <<255, 255, 255, 255>>
    black = <<0, 0, 0, 255>>

    for size <- Font.sizes(), cells <- [1, 2], g <- ["!", "a", "中", ""] do
      {cw, ch} = Font.cell(size)
      rows = Font.sized_rows(g, white, black, false, size, cells)
      assert length(rows) == ch and Enum.all?(rows, &(byte_size(&1) == cells * cw * 4)), "#{inspect(g)} at #{size}, #{cells} cells"
    end

    # ("!" in two cells: in the middle)
    rows = Font.sized_rows("!", white, black, false, 16, 2)
    assert Enum.any?(rows, &(binary_part(&1, 0, 16) == :binary.copy(black, 4) and :binary.match(&1, white) != :nomatch))

    for size <- Font.sizes() do
      {cw, ch} = Font.cell(size)
      {px, _} = Lepton.Photon.Term.render_row([{"x", ""}, {"⚡", ""}, {"", ""}, {"y", "1"}], %{}, %{text_size: size, cw: cw, ch: ch})
      assert byte_size(px) == 4 * cw * ch * 4, "⚡ at #{size}"
    end
  end
end
