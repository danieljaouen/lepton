defmodule Lepton.PhotonComposeTest do
  use ExUnit.Case, async: true

  alias Lepton.Photon.Render

  # Bottom up, every layer spliced into the row: what compose/4 did, and
  # what it must still give.
  defp painted({x0, y0, w, h}, background, layers) do
    for y <- y0..(y0 + h - 1)//1 do
      row =
        Enum.reduce(layers, binary_part(background.(y), x0 * 4, w * 4), fn l, row ->
          a = max(x0, l.x)
          b = min(x0 + w, l.x + l.w)

          if y >= l.y and y < l.y + l.h and a < b do
            seg = binary_part(l.row.(y - l.y), (a - l.x) * 4, (b - a) * 4)
            off = (a - x0) * 4
            len = byte_size(seg)
            <<pre::binary-size(^off), _::binary-size(^len), post::binary>> = row
            <<pre::binary, seg::binary, post::binary>>
          else
            row
          end
        end)

      {x0, y, row}
    end
  end

  # A layer whose every pixel says where it is: layer i, row, column.
  defp layer(i, x, y, w, h) do
    %{x: x, y: y, w: w, h: h, row: fn r -> IO.iodata_to_binary(for c <- 0..(w - 1), do: <<i, rem(r, 256), rem(c, 256), 255>>) end}
  end

  defp framed(i, x, y, cw, ch) do
    content = fn r -> IO.iodata_to_binary(for c <- 0..(cw - 1), do: <<i, rem(r, 256), rem(c, 256), 255>>) end
    {fw, _} = Render.frame_size(cw, ch)
    Render.frame_layer(x, y, cw, ch, Render.title_rows("t#{i}", fw, rem(i, 2) == 0), rem(i, 2) == 0, content)
  end

  test "top down, only what shows: the same pixels as painting every layer bottom up" do
    :rand.seed(:exsss, {1, 2, 3})
    background = fn y -> IO.iodata_to_binary(for c <- 0..199, do: <<250, rem(y, 256), rem(c, 256), 255>>) end

    for _ <- 1..60 do
      layers =
        for i <- 1..:rand.uniform(6) do
          {x, y} = {:rand.uniform(220) - 30, :rand.uniform(160) - 30}
          {w, h} = {:rand.uniform(120), :rand.uniform(90)}
          if rem(i, 2) == 0, do: framed(i, x, y, w, h), else: layer(i, x, y, w, h)
        end

      rect = {:rand.uniform(100) - 1, :rand.uniform(80) - 1, :rand.uniform(100), :rand.uniform(70)}
      assert Render.compose(rect, background, layers, nil) == painted(rect, background, layers)
    end
  end

  test "a row all from one layer (a full-screen video) is that layer's row itself, not a copy" do
    pixels = :binary.copy(<<1, 2, 3, 255>>, 64 * 8)
    video = %{x: 0, y: 0, w: 64, h: 8, row: fn r -> binary_part(pixels, r * 256, 256) end}
    [{0, 3, row} | _] = Render.compose({0, 3, 64, 2}, fn _ -> raise "the background isn't shown" end, [layer(9, 0, 0, 64, 8), video], nil)
    assert :binary.referenced_byte_size(row) == byte_size(pixels)
  end

  test "slice: a part of pieces laid end to end" do
    pieces = ["ab", "cdef", "g"]
    for off <- 0..7, len <- 0..(7 - off), do: assert(IO.iodata_to_binary(Render.slice(pieces, off, len)) == binary_part("abcdefg", off, len))
  end
end
