defmodule Lepton.Photon.Candidates do
  @moduledoc """
  The Japanese candidates list (`Lepton.Japanese.candidates/1`): a box
  under the text cursor with up to nine words, numbered (1 to 9 picks
  one), the selected one highlighted, and where it is among them
  (`3/12`). Kept on the screen: above the cursor when there is no room
  below it.
  """

  alias Lepton.Photon.{Canvas, Render, Theme}

  @row 20
  @pad 4
  @num_w 20

  @doc "The list as a layer at `{x, y}` (its top-left, moved to fit on the display `{x, y, w, h}`)."
  def layer({words, sel, label}, {x, y}, {dx, dy, dw, dh}) do
    face = Render.rgb(Theme.color(:field))
    dark = Render.rgb(Theme.color(:text))
    dim = Render.rgb(Theme.color(:dim))
    navy = Render.rgb(Theme.color(:navy))
    white = Render.rgb("#ffffff")

    words_w = words |> Enum.map(&Canvas.text_width/1) |> Enum.max(fn -> 0 end)
    w = max(@pad * 2 + @num_w + words_w + 8, Canvas.text_width(label) + 2 * @pad + 8)
    h = @pad * 2 + @row * length(words) + @row

    c =
      Canvas.new(w, h, face)
      |> Canvas.fill(0, 0, w, 1, dim)
      |> Canvas.fill(0, h - 1, w, 1, dim)
      |> Canvas.fill(0, 0, 1, h, dim)
      |> Canvas.fill(w - 1, 0, 1, h, dim)

    c =
      words
      |> Enum.with_index()
      |> Enum.reduce(c, fn {word, i}, c ->
        ry = @pad + i * @row
        {fg, bg} = if i == sel, do: {white, navy}, else: {dark, face}

        c
        |> Canvas.fill(2, ry, w - 4, @row, bg)
        |> Canvas.text(@pad + 2, ry + 2, "#{i + 1}", if(i == sel, do: white, else: dim), bg)
        |> Canvas.text(@pad + @num_w, ry + 2, word, fg, bg, max_w: words_w)
      end)

    c = Canvas.text(c, w - @pad - Canvas.text_width(label) - 2, @pad + @row * length(words) + 2, label, dim, face)

    # On the screen: above the cursor line when it would go off the bottom.
    x = x |> min(dx + dw - w) |> max(dx)
    y = if y + h > dy + dh, do: max(y - h - 24, dy), else: y
    rows = Canvas.rows(c) |> List.to_tuple()
    %{x: x, y: y, w: w, h: h, row: &elem(rows, &1)}
  end
end
