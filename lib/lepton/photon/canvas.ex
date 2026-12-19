defmodule Lepton.Photon.Canvas do
  @moduledoc """
  A small raster canvas for window-manager chrome (taskbars, menus,
  buttons): rows of XRGB pixels with fills, 3D bevels, text and pixel art.
  """

  import Lepton.Visual, only: [joined_form?: 1]

  alias Lepton.Photon.Render
  alias Lepton.Wayland.Font

  defstruct [:w, :h, :rows]

  def new(w, h, color), do: %__MODULE__{w: w, h: h, rows: List.to_tuple(List.duplicate(:binary.copy(color, w), h))}

  def rows(%__MODULE__{rows: rows}), do: Tuple.to_list(rows)

  @doc "Put `pixels` (a binary) into row `y` at column `x`, clipped."
  def put(%__MODULE__{w: w, h: h} = c, x, y, pixels) when y >= 0 and y < h do
    {pixels, x} = if x < 0, do: {binary_part(pixels, min(-x * 4, byte_size(pixels)), max(byte_size(pixels) + x * 4, 0)), 0}, else: {pixels, x}
    len = min(byte_size(pixels), max((w - x) * 4, 0))

    if len > 0 do
      row = elem(c.rows, y)
      off = x * 4
      <<pre::binary-size(^off), _::binary-size(^len), post::binary>> = row
      %{c | rows: put_elem(c.rows, y, <<pre::binary, binary_part(pixels, 0, len)::binary, post::binary>>)}
    else
      c
    end
  end

  def put(c, _x, _y, _pixels), do: c

  def fill(c, x, y, w, h, color) when w > 0 and h > 0 do
    line = :binary.copy(color, w)
    Enum.reduce(y..(y + h - 1), c, &put(&2, x, &1, line))
  end

  def fill(c, _x, _y, _w, _h, _color), do: c

  @doc "Draw rows of pixels with their top-left at `{x, y}`."
  def blit(c, x, y, rows), do: rows |> Enum.with_index() |> Enum.reduce(c, fn {row, i}, c -> put(c, x, y + i, row) end)

  # The bevels' colours: the theme of the process drawing (Lepton.Photon.Theme).
  defp t(role), do: Lepton.Photon.Theme.color(role)

  @doc """
  A 3D box: `:raised` (buttons, windows), `:sunken` (fields, pressed
  buttons) or `:pressed` (a pushed button: one dark line).
  """
  def bevel(c, x, y, w, h, style, face \\ nil) do
    {tl1, tl2, br2, br1} =
      case style do
        :raised -> {t(:hi), t(:light), t(:shadow), t(:dark)}
        :sunken -> {t(:shadow), t(:dark), t(:light), t(:hi)}
        :pressed -> {t(:dark), t(:shadow), t(:face), t(:hi)}
        :thin_sunken -> {t(:shadow), nil, nil, t(:hi)}
        :thin_raised -> {t(:hi), nil, nil, t(:shadow)}
      end

    c = fill(c, x, y, w, h, Render.rgb(face || t(:face)))
    c = line(c, x, y, w, h, tl1, br1, 0)
    if tl2, do: line(c, x, y, w, h, tl2, br2, 1), else: c
  end

  # One ring of a bevel, `i` pixels in: top and left in `tl`, bottom and right in `br`.
  defp line(c, x, y, w, h, tl, br, i) do
    tl = Render.rgb(tl)
    br = Render.rgb(br)

    c
    |> fill(x + i, y + i, w - 2 * i - 1, 1, tl)
    |> fill(x + i, y + i, 1, h - 2 * i - 1, tl)
    |> fill(x + i, y + h - 1 - i, w - 2 * i, 1, br)
    |> fill(x + w - 1 - i, y + i, 1, h - 2 * i, br)
  end

  @doc """
  Text in the 8x16 font on a known background colour; clipped to `max_w`
  pixels. Marks go on their letters, Arabic joins and Hebrew and Arabic
  run right to left (`Lepton.Visual`).
  """
  def text(c, x, y, text, fg, bg, opts \\ []) do
    max_w = opts[:max_w] || c.w - x
    bold? = opts[:bold] == true
    text
    |> fit(max(max_w, 0))
    |> Enum.reduce({c, x}, fn unit, {c, x} ->
      rows = Font.grapheme_rows(unit, fg, bg, bold?)

      rows =
        case ink(unit) do
          {from, w} -> Enum.map(rows, &binary_part(&1, from * 4, min(w, div(byte_size(&1), 4) - from) * 4))
          nil -> rows
        end

      {blit(c, x, y, rows), x + unit_width(unit)}
    end)
    |> elem(0)
  end

  # Indic, Burmese, Khmer, Hebrew and Arabic letters are drawn as wide as
  # their ink (and a pixel between them; none between joined Arabic
  # letters, or Hindi and Bengali ones, whose top line joins): Unifont gives
  # each a whole 16-pixel cell.
  # `{first column, width}`, or nil for the others.
  defp ink(<<cp::utf8, _::binary>> = unit) do
    if cp in 0x0590..0x0DFF or cp in 0x1000..0x109F or cp in 0x1780..0x17FF or cp in 0xFB1D..0xFEFC or joined_form?(cp) do
      mask = Font.grapheme_rows(unit, <<1>>, <<0>>)

      cols =
        for row <- mask, {1, i} <- Enum.with_index(:binary.bin_to_list(row)), reduce: nil do
          nil -> {i, i}
          {a, b} -> {min(a, i), max(b, i)}
        end

      case cols do
        nil -> nil
        {a, b} -> {a, b - a + 1 + if(cp in 0xFB50..0xFBFF or cp in 0xFE70..0xFEFC or joined_form?(cp) or cp in 0x0900..0x09FF, do: 0, else: 1)}
      end
    end
  end

  # The drawing units of `text` that fit in `width` pixels.
  defp fit(text, width) do
    text
    |> Lepton.Visual.units()
    |> Enum.reject(&(&1 in ["​", "‌", "‍", "‎", "‏"]))
    |> Enum.reduce_while({[], 0}, fn u, {acc, used} ->
      w = unit_width(u)
      if used + w > width, do: {:halt, {acc, used}}, else: {:cont, {[u | acc], used + w}}
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  defp unit_width(<<cp::utf8, _::binary>> = unit) do
    case ink(unit) do
      {_, w} -> w
      nil -> Font.char_width(cp)
    end
  end

  def text_width(text), do: text |> fit(1_000_000) |> Enum.map(&unit_width/1) |> Enum.sum()

  @doc """
  Pixel art: rows of characters, each looked up in `palette` (a colour
  hex string); characters not in the palette are left as they are.
  """
  def art(c, x, y, art, palette) do
    palette = Map.new(palette, fn {k, v} -> {k, Render.rgb(v)} end)

    art
    |> Enum.with_index()
    |> Enum.reduce(c, fn {line, dy}, c ->
      line
      |> String.graphemes()
      |> Enum.with_index()
      |> Enum.chunk_by(fn {ch, _} -> Map.has_key?(palette, ch) end)
      |> Enum.reduce(c, fn [{ch, _} | _] = run, c ->
        if Map.has_key?(palette, ch) do
          {_, dx} = hd(run)
          put(c, x + dx, y + dy, IO.iodata_to_binary(Enum.map(run, fn {ch, _} -> palette[ch] end)))
        else
          c
        end
      end)
    end)
  end

  @doc "Text turned a quarter turn anticlockwise (reads bottom to top), as rows."
  def vertical_text(text, fg, bg) do
    w = Font.text_width(text)
    rows = Font.text_rows(text, fg, bg, w) |> Enum.map(&for(<<p::binary-size(4) <- &1>>, do: p)) |> Enum.map(&List.to_tuple/1)
    h = length(rows)

    for x <- (w - 1)..0//-1 do
      IO.iodata_to_binary(for r <- 0..(h - 1), do: elem(Enum.at(rows, r), x))
    end
  end
end
