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
end
