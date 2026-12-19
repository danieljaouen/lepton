defmodule Lepton.QRTest do
  use ExUnit.Case, async: true

  alias Lepton.{QR, TestQR}

  @url "https://trylepton.app/docs/photo.html"

  # A square turned by `deg` around a point, `r` from it to its corners.
  defp turned({cx, cy}, r, deg), do: for(a <- [225, 315, 45, 135], t = (a + deg) * :math.pi() / 180, do: {cx + r * :math.cos(t), cy + r * :math.sin(t)})

  defp texts(code, {w, h}, corners, opts \\ []), do: code |> TestQR.picture({w, h}, corners, opts) |> QR.find(w, h) |> Enum.map(& &1.text)

  test "the standard's numbers: how much each size holds, its small squares, and its own example's check bytes" do
    room = fn v -> for l <- [:l, :m, :q, :h], do: TestQR.room(v, l) end
    assert room.(1) == [19, 16, 13, 9]
    assert room.(7) == [156, 124, 88, 66]
    assert room.(25) == [1276, 1000, 718, 538]
    assert room.(40) == [2956, 2334, 1666, 1276]
    assert QR.small_places(1) == []
    assert QR.small_places(32) == [6, 34, 60, 86, 112, 138]
    assert QR.small_places(36) == [6, 24, 50, 76, 102, 128, 154]
    # ("01234567", version 1, level M)
    data = [0x10, 0x20, 0x0C, 0x56, 0x61, 0x80] ++ (List.duplicate([0xEC, 0x11], 5) |> List.flatten())
    assert TestQR.check(data, 10) == [0xA5, 0x24, 0xD4, 0xC1, 0xED, 0x36, 0xC7, 0x87, 0x2C, 0x55]
  end

  test "codes of every size and level read: bytes, numbers and letters, with every mask" do
    for v <- [1, 2, 6, 7, 9, 10, 14, 21, 26, 27, 32, 36, 40], l <- [:l, :m, :q, :h] do
      room = TestQR.room(v, l) - 3
      text = String.duplicate("é/?x=1&", room) |> String.slice(0, div(room, 2))
      digits = String.duplicate("0123456789", room) |> String.slice(0, min(room * 2, 800))
      letters = String.duplicate("HTTPS://A.B/ $%", room) |> String.slice(0, room)

      for {t, mode} <- [{text, :bytes}, {digits, :numbers}, {letters, :letters}] do
        assert QR.read(TestQR.code(t, version: v, level: l, mode: mode, mask: rem(v, 8))) == {:ok, t}
      end
    end

    for mask <- 0..7, do: assert(QR.read(TestQR.code(@url, mask: mask)) == {:ok, @url})
    # (Latin-1, as the standard has it, when it isn't UTF-8)
    assert QR.read(TestQR.code(<<"caf", 0xE9>>)) == {:ok, "café"}
  end

  test "damage is repaired, up to what the level allows; more is no code at all, never wrong text" do
    code = TestQR.code(@url, level: :h)
    d = length(code)
    patch = fn n -> for {row, y} <- Enum.with_index(code), do: for({m, x} <- Enum.with_index(row), do: if(x in (d - 1 - n)..(d - 1) and y in (d - 1 - n)..(d - 1), do: 1, else: m)) end
    assert QR.read(patch.(9)) == {:ok, @url}
    assert QR.read(patch.(22)) == :error
    assert QR.read(for(_ <- 1..21, do: List.duplicate(0, 21))) == :error
    assert QR.read([[1]]) == :error
  end

  test "codes in pictures: turned, seen from the side, shaded, pale, coloured, light on dark, mirrored" do
    code = TestQR.code(@url)
    middle = {250, 250}
    for deg <- [0, 12, 45, 90, 133, 180, 251, 300], do: assert(texts(code, {500, 500}, turned(middle, 200, deg), noise: 10) == [@url], "turned #{deg}")
    assert texts(code, {700, 600}, [{100, 120}, {520, 200}, {540, 420}, {90, 500}], noise: 10) == [@url]
    assert texts(code, {700, 600}, [{220, 150}, {480, 150}, {600, 480}, {110, 470}], noise: 10) == [@url]
    assert texts(TestQR.code("HELLO"), {700, 600}, [{100, 120}, {520, 200}, {540, 420}, {90, 500}]) == ["HELLO"]
    assert texts(code, {500, 500}, turned(middle, 200, 10), shade: 0.75, noise: 6) == [@url]
    assert texts(code, {500, 500}, turned(middle, 200, 10), dark: {150, 150, 150}, light: {200, 200, 200}, noise: 8) == [@url]
    assert texts(code, {500, 500}, turned(middle, 200, 10), dark: {40, 40, 220}, light: {250, 250, 250}) == [@url]
    assert texts(code, {500, 500}, turned(middle, 200, 10), dark: {240, 240, 240}, light: {20, 20, 20}) == [@url]
    [a, b, c, d] = turned(middle, 200, 10)
    assert texts(code, {500, 500}, [b, a, d, c]) == [@url]
  end

  test "codes without a light margin, on a dark page (as a phone's dark mode shows them); dots for modules" do
    code = TestQR.code(@url)
    # (a small one, straight, on a dark panel of a big screenshot)
    d = 9 * length(code)
    assert texts(code, {1500, 1800}, [{600, 1100}, {600 + d, 1100}, {600 + d, 1100 + d}, {600, 1100 + d}], dark: {0, 0, 0}, light: {255, 255, 255}, around: {32, 30, 30}) == [@url]

    for around <- [{0, 0, 0}, {32, 30, 30}, {70, 60, 60}], deg <- [0, 20, 100] do
      assert texts(code, {500, 500}, turned({250, 250}, 200, deg), around: around, noise: 6) == [@url], "#{inspect(around)}, turned #{deg}"
    end

    assert texts(code, {700, 600}, [{150, 120}, {520, 180}, {540, 470}, {130, 500}], around: {20, 20, 20}) == [@url]
    # (light on dark, on a light page)
    assert texts(code, {500, 500}, turned({250, 250}, 200, 5), dark: {245, 245, 245}, light: {10, 10, 10}, around: {255, 255, 255}) == [@url]
    assert texts(code, {500, 500}, turned({250, 250}, 200, 5), dots: true) == [@url]
  end

  test "big and small: a pixel a module, edge to edge, a small one in a photo, many modules" do
    code = TestQR.code(@url)
    d = length(code)
    assert texts(code, {d + 8, d + 8}, [{4, 4}, {d + 4, 4}, {d + 4, d + 4}, {4, d + 4}]) == [@url]
    assert texts(code, {d * 10, d * 10}, [{0, 0}, {d * 10, 0}, {d * 10, d * 10}, {0, d * 10}]) == [@url]
    assert texts(code, {2400, 1600}, turned({1700, 900}, 70, 23), noise: 8) == [@url]
    assert texts(TestQR.code(@url, version: 25), {1000, 1000}, turned({500, 500}, 640, 3), noise: 4) == [@url]
  end

  test "several in one picture, where each is; none in a picture without one" do
    {w, h} = {400, 400}
    parts = for t <- ["one", "https://two.example"], do: TestQR.picture(TestQR.code(t), {w, h}, [{60, 60}, {330, 70}, {340, 340}, {50, 330}])
    both = for y <- 0..(h - 1), p <- parts, into: <<>>, do: binary_part(p, y * w * 4, w * 4)
    assert [%{text: "one", corners: [{x, y} | _]}, %{text: "https://two.example", corners: [{x2, _} | _]}] = QR.find(both, 2 * w, h)
    assert_in_delta x, 60, 3
    assert_in_delta y, 60, 3
    assert_in_delta x2, 460, 3

    :rand.seed(:exsss, {1, 2, 3})
    assert QR.find(:rand.bytes(300 * 200 * 4), 300, 200) == []
    assert QR.find(:binary.copy(<<255>>, 300 * 200 * 4), 300, 200) == []
    assert QR.find(<<0, 0, 0, 255>>, 1, 1) == []
    assert QR.find("", 0, 0) == []
  end
end
