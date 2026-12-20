defmodule Lepton.Photon.Screen do
  @moduledoc """
  Photon's screen: one desktop shown on one or more displays (each a
  `Lepton.Photon.Output`, a framebuffer). The first display is the
  primary one: `/dev/fb0`, where the console was.

    * `:extend` - the displays side by side, left to right in the order
      given, tops aligned. The desktop is as wide as all of them together
      and as tall as the tallest; below a shorter one is a part no
      display shows, where the pointer can't go (`clamp/2`).
    * `:mirror` - every display shows the primary's picture, scaled to fit
      and centred (black bars fill the rest).

  Each display can have a scale of its own (`Output`'s `scale`, in
  percent): at 50% it shows twice as much of the desktop each way, half
  the size; at 200% half as much, twice the size. (Mirrored, only the
  primary's counts.)

  Photon composes in desktop coordinates; `write/2` hands each display its
  part of the rows, scaled where the display's size isn't the desktop's
  (`Lepton.Photon.Scaler`, once `open/1` has made one for it).

  A display is `%{out, rect: {x, y, w, h}, origin: {ox, oy}, scale: {num, den}, scaler}`:
  the part of the desktop it shows, where that lands on the display, and
  the scale (display pixels per desktop pixel, `num / den`).
  """

  alias Lepton.DRM
  alias Lepton.Photon.{Output, Scaler}

  defstruct [:width, :height, mode: :extend, displays: []]

  @doc "A screen over `outputs` (opened `Output`s, the primary first)."
  def new([primary | _] = outputs, mode \\ :extend) when mode in [:extend, :mirror] do
    {w, h} = desktop_size(primary)

    displays =
      case mode do
        :extend ->
          {ds, _} =
            Enum.map_reduce(outputs, 0, fn o, x ->
              {ow, oh} = desktop_size(o)
              {%{out: o, rect: {x, 0, ow, oh}, origin: {0, 0}, scale: reduce(o.scale, 100), scaler: nil}, x + ow}
            end)

          ds

        :mirror ->
          for {o, i} <- Enum.with_index(outputs) do
            # Scale to the tighter of the two fits; integer arithmetic throughout.
            {num, den} = scale = cond do
              i == 0 -> reduce(o.scale, 100)
              o.width * h <= o.height * w -> reduce(o.width, w)
              true -> reduce(o.height, h)
            end

            origin = {max(div(o.width - div(w * num, den), 2), 0), max(div(o.height - div(h * num, den), 2), 0)}
            %{out: o, rect: {0, 0, w, h}, origin: origin, scale: scale, scaler: nil}
          end
      end

    {width, height} =
      if mode == :extend,
        do: {displays |> Enum.map(&elem(&1.rect, 2)) |> Enum.sum(), displays |> Enum.map(&elem(&1.rect, 3)) |> Enum.max()},
        else: {w, h}

    %__MODULE__{width: width, height: height, mode: mode, displays: displays}
  end

  # The desktop pixels a display shows at its scale (the last ones maybe in part).
  defp desktop_size(%Output{width: w, height: h, scale: pct}), do: {cdiv(w * 100, pct), cdiv(h * 100, pct)}

  defp reduce(a, b) do
    g = Integer.gcd(a, b)
    {div(a, g), div(b, g)}
  end

  @doc "The screen ready for `write/2`: memory for the displays that are scaled (the calling process's; `close/1` frees it)."
  def open(%__MODULE__{displays: ds} = screen) do
    ds =
      for %{out: o, rect: {_, _, w, h}, origin: {ox, oy}, scale: {num, den} = scale} = d <- ds do
        if scale == {1, 1},
          do: d,
          else: %{d | scaler: Scaler.open(w, h, min(cdiv(w * num, den), o.width - ox), min(cdiv(h * num, den), o.height - oy), scale)}
      end

    %{screen | displays: ds}
  end

  @doc "Free what `open/1` took (the displays stay open)."
  def close(%__MODULE__{displays: ds}), do: Enum.each(ds, &Scaler.close(&1.scaler))

  @doc "The outputs, primary first."
  def outputs(%__MODULE__{displays: ds}), do: Enum.map(ds, & &1.out)

  @doc "The same outputs in another mode."
  def relayout(screen, mode), do: new(outputs(screen), mode)

  @doc "The same screen with display `n` (0 the primary) at `pct` percent."
  def rescale(screen, n, pct), do: screen |> outputs() |> List.update_at(n, &%{&1 | scale: pct}) |> new(screen.mode)

  @doc "The part of the desktop each display shows: `[{x, y, w, h}]` (one rectangle when mirrored)."
  def rects(%__MODULE__{mode: :mirror, width: w, height: h}), do: [{0, 0, w, h}]
  def rects(%__MODULE__{displays: ds}), do: Enum.map(ds, & &1.rect)

  @doc "The display rectangle containing `{x, y}` (else the one nearest to it)."
  def rect_at(screen, point), do: screen |> rects() |> Enum.min_by(&distance(&1, point))

  @doc "`{x, y}`, or the nearest point some display shows."
  def clamp(screen, point) do
    rect = rect_at(screen, point)
    # (a point on it is left as it is: between its last pixel and the next display's first, too)
    if distance(rect, point) == 0, do: point, else: within(rect, point)
  end

  defp within({rx, ry, rw, rh}, {x, y}), do: {x |> max(rx) |> min(rx + rw - 1), y |> max(ry) |> min(ry + rh - 1)}

  # (squared)
  defp distance({rx, ry, rw, rh} = rect, {x, y} = point) do
    if x >= rx and x < rx + rw and y >= ry and y < ry + rh do
      0
    else
      {cx, cy} = within(rect, point)
      (x - cx) * (x - cx) + (y - cy) * (y - cy)
    end
  end

  @doc "Pixel `{px, py}` of display `n` (else the primary) as a point of the desktop."
  def from_display(%__MODULE__{displays: ds}, n, {px, py}) do
    %{rect: {x, y, w, h}, origin: {ox, oy}, scale: {num, den}} = Enum.at(ds, n) || hd(ds)
    within({x, y, w, h}, {x + (px - ox) * den / num, y + (py - oy) * den / num})
  end

  @doc "Write desktop rows `[{x, y, pixels}]` to every display that shows them."
  def write(%__MODULE__{displays: ds}, rows) do
    for d <- ds do
      case display_rows(d, rows) do
        [] -> :ok
        placed -> Output.write(d.out, placed)
      end
    end

    :ok
  end

  # (scaled: into the scaler's copy, then the display pixels they touch)
  defp display_rows(%{scaler: %Scaler{} = s, origin: {ox, oy}, scale: scale} = d, rows) do
    mine = Enum.flat_map(rows, &cut(d, &1))
    Scaler.put(s, mine)

    mine
    |> Enum.map(fn {x, y, px} -> {x, y, div(byte_size(px), 4)} end)
    |> DRM.rects()
    |> Enum.flat_map(&Scaler.pixels(s, Scaler.covering(s, &1, scale)))
    |> Enum.map(fn {x, y, px} -> {x + ox, y + oy, px} end)
  end

  defp display_rows(d, rows), do: Enum.flat_map(rows, &place(d, &1))

  # A desktop row's part on a display, from the display's corner, in desktop pixels.
  defp cut(%{rect: {lx, ly, lw, lh}}, {x, y, px}) do
    a = max(x, lx)
    b = min(x + div(byte_size(px), 4), lx + lw)
    if y < ly or y >= ly + lh or a >= b, do: [], else: [{a - lx, y - ly, binary_part(px, (a - x) * 4, (b - a) * 4)}]
  end

  @doc """
  A desktop row as the display's rows: `[{x, y, pixels}]` in display
  coordinates. Scaled, each display pixel is the nearest desktop pixel
  (how a display without a scaler is drawn: off aarch64 Linux).
  """
  def place(%{origin: {ox, oy}, scale: {num, den}} = d, row) do
    case cut(d, row) do
      [] ->
        []

      [{x, y, px}] when num == den ->
        [{x + ox, y + oy, px}]

      [{x, y, px}] ->
        # Display pixel i shows desktop pixel floor(i * den / num).
        x0 = cdiv(x * num, den)
        x1 = min(cdiv((x + div(byte_size(px), 4)) * num, den), d.out.width - ox)
        y0 = cdiv(y * num, den)
        y1 = min(cdiv((y + 1) * num, den), d.out.height - oy)

        if x1 > x0 and y1 > y0 do
          row = for i <- x0..(x1 - 1), into: <<>>, do: binary_part(px, (div(i * den, num) - x) * 4, 4)
          for r <- y0..(y1 - 1), do: {x0 + ox, r + oy, row}
        else
          []
        end
    end
  end

  defp cdiv(a, b), do: div(a + b - 1, b)

  @doc """
  Read a rectangle of the desktop back (for screenshots), at the desktop's
  own size; what no display shows is black.
  """
  # (one display showing the whole desktop, as usual: its pixels as they
  # are, in one piece; sharing the screen reads it ten times a second, and
  # a row at a time would make tens of megabytes of garbage in the compositor)
  def read(%__MODULE__{width: w, height: h, displays: [%{rect: {0, 0, w, h}} = d]}, 0, 0, w, h) when d.scale == {1, 1} or d.scaler != nil,
    do: shown(d, 0, 0, w, h)

  def read(%__MODULE__{displays: ds}, x, y, w, h) do
    black = :binary.copy(<<0, 0, 0, 255>>, w)
    rows = List.duplicate(black, h)

    ds
    |> Enum.filter(&(&1.scale == {1, 1} or &1.scaler != nil))
    |> Enum.reverse()
    |> Enum.reduce(rows, fn %{rect: {lx, ly, lw, lh}} = d, rows ->
      a = max(x, lx)
      b = min(x + w, lx + lw)
      c = max(y, ly)
      e = min(y + h, ly + lh)

      if a < b and c < e do
        got = shown(d, a - lx, c - ly, b - a, e - c)
        len = (b - a) * 4
        off = (a - x) * 4

        Enum.with_index(rows, fn row, i ->
          r = y + i

          if r >= c and r < e do
            <<pre::binary-size(^off), _::binary-size(^len), post::binary>> = row
            <<pre::binary, binary_part(got, (r - c) * len, len)::binary, post::binary>>
          else
            row
          end
        end)
      else
        rows
      end
    end)
    |> IO.iodata_to_binary()
  end

  # A rectangle of what a display shows, in desktop pixels from its corner.
  defp shown(%{scaler: %Scaler{} = s}, x, y, w, h), do: Scaler.read(s, x, y, w, h)
  defp shown(%{out: out, origin: {ox, oy}}, x, y, w, h), do: Output.read(out, x + ox, y + oy, w, h)

  @doc "Fill every display with black (before showing the desktop on it)."
  def clear(%__MODULE__{} = screen), do: Enum.each(outputs(screen), &Output.clear/1)
end
