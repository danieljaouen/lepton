defmodule Lepton.Photon.Notices do
  @moduledoc """
  Desktop notifications: how they look, where they go and how long they
  stay. `Lepton.Photon` keeps the ones showing and the history; this
  module is the pure part.

  A notification is `%{id, app, summary, body, urgency, timeout, at}`:
  `urgency` `:low`, `:normal` or `:critical`; `timeout` in milliseconds as
  asked for (`-1`: the default, `0`: until clicked). They stack in the
  top-right corner, newest on top, each a box with its title in bold and
  its text wrapped onto up to three lines. A click dismisses one. A
  critical one stays until clicked, and has a red edge.
  """

  alias Lepton.Photon.{Canvas, Render}

  @width 380
  @pad 10
  @line 16
  @gap 8
  @margin 8
  @body_lines 3
  @max_showing 5
  @history 100

  @bg "#202830"
  @fg "#ffffff"
  @dim "#b8c4d0"
  @critical "#d03030"

  def max_showing, do: @max_showing
  def history_size, do: @history

  @doc "A notification from its parts (`opts`: `:app`, `:body`, `:urgency`, `:timeout`)."
  def new(id, summary, opts \\ []) do
    %{
      id: id,
      app: opts[:app] || "",
      summary: summary,
      body: opts[:body] || "",
      urgency: opts[:urgency] || :normal,
      timeout: opts[:timeout] || -1,
      at: opts[:at] || DateTime.utc_now()
    }
  end

  @doc """
  How long `n` stays up, in milliseconds (`:infinity`: until clicked):
  what it asked for, else 5 seconds and longer for more to read (up to
  12).
  """
  def duration(%{urgency: :critical, timeout: t}) when t <= 0, do: :infinity
  def duration(%{timeout: 0}), do: :infinity
  def duration(%{timeout: t}) when is_integer(t) and t > 0, do: t

  def duration(n) do
    chars = String.length(n.summary) + String.length(n.body)
    min(5000 + max(chars - 40, 0) * 60, 12_000)
  end

  @doc """
  The boxes for the notifications showing (newest first) on a screen
  `width` wide: `[{id, layer}]`, stacked from the top right. A layer is
  `%{x, y, w, h, row}` as the compositor draws overlays.
  """
  def layout(showing, width) do
    {layers, _} =
      Enum.map_reduce(showing, @margin, fn n, y ->
        layer = %{draw(n, width) | y: y}
        {{n.id, layer}, y + layer.h + @gap}
      end)

    layers
  end

  @doc "The box for one notification (at y 0)."
  def draw(n, width) do
    w = min(@width, width - 2 * @margin)
    text_w = w - 2 * @pad
    title = if n.summary == "" and n.body != "", do: n.body, else: n.summary
    body = if n.summary == "", do: "", else: n.body
    title_lines = wrap(title, text_w, 2)
    body_lines = if body == "", do: [], else: wrap(body, text_w, @body_lines)
    app = if n.app not in ["", nil], do: n.app, else: nil

    h = @pad * 2 + @line * (length(title_lines) + length(body_lines)) + if(app, do: @line, else: 0)
    bg = Render.rgb(@bg)
    c = Canvas.new(w, h, bg)
    c = if n.urgency == :critical, do: Canvas.fill(c, 0, 0, 3, h, Render.rgb(@critical)), else: c
    {c, y} = if app, do: {Canvas.text(c, @pad, @pad, app, Render.rgb(@dim), bg, max_w: text_w), @pad + @line}, else: {c, @pad}

    {c, y} =
      Enum.reduce(title_lines, {c, y}, fn line, {c, y} ->
        {Canvas.text(c, @pad, y, line, Render.rgb(@fg), bg, max_w: text_w, bold: true), y + @line}
      end)

    {c, _} =
      Enum.reduce(body_lines, {c, y}, fn line, {c, y} ->
        {Canvas.text(c, @pad, y, line, Render.rgb(@dim), bg, max_w: text_w), y + @line}
      end)

    rows = Canvas.rows(c) |> List.to_tuple()
    %{x: width - w - @margin, y: 0, w: w, h: h, row: &elem(rows, &1)}
  end

  @doc """
  `text` broken into lines at most `width` pixels wide, at spaces (a word
  too long for a line is cut), at most `max` lines: the last ends in "…"
  when there's more. Newlines in the text start new lines.
  """
  def wrap(text, width, max) do
    lines =
      text
      |> String.split("\n")
      |> Enum.flat_map(fn para -> para |> String.split(" ", trim: true) |> fill(width) end)

    if length(lines) > max do
      {keep, _} = Enum.split(lines, max)
      List.update_at(keep, -1, &ellipsis(&1, width))
    else
      lines
    end
  end

  defp fill([], _width), do: [""]

  defp fill(words, width) do
    {lines, cur} =
      Enum.reduce(words, {[], ""}, fn word, {lines, cur} ->
        word = cut(word, width)
        try = if cur == "", do: word, else: cur <> " " <> word

        if Canvas.text_width(try) <= width, do: {lines, try}, else: {[cur | lines], word}
      end)

    Enum.reverse([cur | lines])
  end

  defp cut(word, width) do
    if Canvas.text_width(word) <= width, do: word, else: cut(String.slice(word, 0..-2//1), width)
  end

  defp ellipsis(line, width) do
    if Canvas.text_width(line <> "…") <= width, do: line <> "…", else: ellipsis(String.slice(line, 0..-2//1), width)
  end

  @doc "The notification whose box holds the point `{x, y}` (nil: none)."
  def at_point(layers, {x, y}) do
    Enum.find_value(layers, fn {id, l} -> if x >= l.x and x < l.x + l.w and y >= l.y and y < l.y + l.h, do: id end)
  end

  @doc "A line for the history (`notifications`): `HH:MM  app  summary: body`, in local time."
  def history_line(n, local \\ &Lepton.Time.local(DateTime.to_unix(&1))) do
    t = local.(n.at)
    time = :io_lib.format("~2..0B:~2..0B", [t.hour, t.minute]) |> IO.iodata_to_binary()
    text = Enum.join(Enum.reject([n.summary, n.body], &(&1 in ["", nil])), ": ") |> String.replace("\n", " ")
    Enum.join(Enum.reject([time, n.app, text], &(&1 in ["", nil])), "  ")
  end
end
