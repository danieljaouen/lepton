defmodule Lepton.Photo.UI do
  @moduledoc """
  What Photo's window shows, and what keys, clicks and drags do to it,
  without the window (`Lepton.Photo.Window`) or ImageMagick
  (`Lepton.Photo`): `handle/2` takes an event and gives the new state and
  what the window should do (`{:load, path, turn}`, `{:list, dir}`,
  `{:url, url}`, `{:copy, text}`, `:close`); `frame/2` draws it.

  Two screens: a folder (its folders and pictures, small) and a picture,
  as big as fits or zoomed, with the QR codes found in it: a frame around
  each, and under the picture what each says, a link to click if it's a
  web address. The window is asked for the part of the picture
  `wanted/1` names whenever it isn't the one shown.
  """

  alias Lepton.{Photo, Reader}
  alias Lepton.Photon.{Canvas, Render}

  @bar 36
  @cell_w 168
  @cell_h 160
  @thumb_w 148
  @thumb_h 112
  @line 18
  # The most codes told under a picture at once, and lines of each.
  @told 3
  @lines 4

  @face "#c0c0c0"
  @white "#ffffff"
  @shadow "#808080"
  @dark "#000000"
  @navy "#000080"
  @grey "#5a5a5a"
  @shelf "#ececec"
  @back "#2b2b2b"
  @link "#0000c8"
  @mark "#00c040"

  defstruct w: 800, h: 600, home: "/", screen: :folder,
            dir: nil, folders: [], pictures: [], listed: false, sel: 0, top: 0, left: nil,
            list: [], index: 0, given: false,
            image: nil, loading: nil, turn: 0, error: nil,
            zoom: :fit, at: {0.0, 0.0}, frame: 0, view: nil,
            codes: nil, code: 0, drag: nil, message: nil, regions: []

  @doc "A thumbnail's size, at most."
  def thumb, do: {@thumb_w, @thumb_h}

  @doc """
  A new window's state, and what to do first. Options: `:w`, `:h`,
  `:home`, `:open` (the files to show: one, with the others of its folder
  before and after it; several, those; or a folder).
  """
  def new(opts) do
    st = %__MODULE__{w: opts[:w] || 800, h: opts[:h] || 600, home: opts[:home] || "/"}

    case List.wrap(opts[:open]) do
      [] ->
        pictures = Path.join(st.home, "Pictures")
        folder(st, if(File.dir?(pictures), do: pictures, else: st.home))

      [one] ->
        if File.dir?(one) do
          folder(st, one)
        else
          {st, fx} = show(%{st | dir: Path.dirname(one), list: [one]}, 0)
          {st, [{:list, st.dir} | fx]}
        end

      several ->
        show(%{st | dir: Path.dirname(hd(several)), list: several, given: true}, 0)
    end
  end

  # -- geometry ----------------------------------------------------------------------------------

  @doc "Where the picture goes: `{x, y, w, h}`, above what its codes say."
  def area(st), do: {0, @bar, st.w, max(st.h - @bar - panel_h(st), 40)}

  defp fit(%{image: %{w: w, h: h}} = st) do
    {_, _, aw, ah} = area(st)
    min(min(aw / w, ah / h), 1.0)
  end

  @doc "How big the picture is drawn: 1 is a pixel for a pixel."
  def scale(%{zoom: :fit} = st), do: fit(st)
  def scale(st), do: st.zoom

  # The picture drawn: its size, the part of it in the window (from `ox`,
  # `oy`), and where in the window that goes.
  defp placed(%{image: %{w: w, h: h}} = st) do
    {ax, ay, aw, ah} = area(st)
    s = scale(st)
    {cx, cy} = st.at
    {x, ox, vw} = along(max(round(w * s), 1), aw, cx * s)
    {y, oy, vh} = along(max(round(h * s), 1), ah, cy * s)
    %{s: s, x: ax + x, y: ay + y, ox: ox, oy: oy, vw: vw, vh: vh}
  end

  defp along(size, room, _) when size <= room, do: {div(room - size, 2), 0, size}
  defp along(size, room, middle), do: {0, round(middle - room / 2) |> max(0) |> min(size - room), room}

  @doc """
  The part of the picture to draw: `%{key, frame, scale, from, size}`
  (`Lepton.Photo.view/5`), or nil. `key` tells one drawing from another.
  """
  def wanted(%{screen: :picture, image: %{} = img} = st) do
    p = placed(st)
    %{key: {img.id, st.frame, p.s, p.ox, p.oy, p.vw, p.vh}, frame: st.frame, scale: p.s, from: {p.ox, p.oy}, size: {p.vw, p.vh}}
  end

  def wanted(_), do: nil

  @doc "Where in the window the part `wanted/1` names goes: `{x, y}`."
  def drawn_at(st), do: (p = placed(st); {p.x, p.y})

  defp cols(st), do: max(div(st.w - 16, @cell_w), 1)
  defp rows_shown(st), do: max(div(st.h - @bar - 8, @cell_h), 1)

  @doc "The pictures whose thumbnails are in sight (and the next row's), in order."
  def in_sight(%{screen: :folder} = st) do
    n = cols(st)
    for {:picture, path} <- st |> cells() |> Enum.drop(st.top * n) |> Enum.take(n * (rows_shown(st) + 2)), do: path
  end

  def in_sight(_), do: []

  defp cells(st), do: Enum.map(st.folders, &{:folder, &1}) ++ Enum.map(st.pictures, &{:picture, &1})

  # -- events --------------------------------------------------------------------------------------

  @doc "An event: `{state, effects}`."
  def handle(st, event) do
    {st, fx} = event(st, event)
    {st, List.wrap(fx)}
  end

  defp event(st, {:resize, w, h}), do: {show_sel(%{st | w: w, h: h, drag: nil}), []}

  # A folder's pictures: for the folder's screen, and for going to the next
  # one from a picture opened by itself.
  defp event(st, {:listed, dir, {:ok, folders, pictures}}) when dir == st.dir do
    st = %{st | folders: folders, pictures: pictures, listed: true}
    now = Enum.at(st.list, st.index)

    if st.screen == :picture do
      if st.given or Path.dirname(now) != dir, do: {st, []}, else: {among(st, now, pictures), []}
    else
      # (come up from a folder: that one)
      at = Enum.find_index(folders, &(&1 == st.left)) || st.sel
      {show_sel(%{st | sel: at |> min(length(folders) + length(pictures) - 1) |> max(0), left: nil}), []}
    end
  end

  defp event(st, {:listed, dir, {:error, why}}) when dir == st.dir, do: {%{st | listed: true, folders: [], pictures: [], message: "#{Path.basename(dir)}: #{why}"}, []}

  defp event(st, {:loaded, path, {:ok, img}}) when path == st.loading do
    {%{st | image: Map.put(img, :id, make_ref()), loading: nil, error: nil, frame: 0, at: {img.w / 2, img.h / 2}, codes: nil, code: 0}, []}
  end

  defp event(st, {:loaded, path, {:error, why}}) when path == st.loading, do: {%{st | image: nil, view: nil, loading: nil, error: why, codes: nil}, []}
  defp event(%{image: %{path: path}} = st, {:codes, path, turn, codes}) when turn == st.turn, do: {%{st | codes: codes, code: 0}, []}
  defp event(st, {:view, view}), do: {%{st | view: view}, []}
  defp event(%{image: %{frames: frames}} = st, :next_frame), do: {%{st | frame: rem(st.frame + 1, tuple_size(frames))}, []}
  defp event(st, {:message, text}), do: {%{st | message: text}, []}

  defp event(st, {:key, key, _mods}), do: key(st, key)

  defp event(st, {:press, x, y}) do
    case Enum.find(st.regions, fn {rx, ry, rw, rh, _} -> x >= rx and x < rx + rw and y >= ry and y < ry + rh end) do
      {_, _, _, _, :picture} -> {%{st | drag: {x, y, st.image && placed_middle(st), false}}, []}
      {_, _, _, _, action} -> action(st, action)
      nil -> {st, []}
    end
  end

  # A drag moves a picture bigger than the window.
  defp event(%{drag: {x0, y0, {cx, cy} = at, moved}, image: %{}} = st, {:motion, x, y}) do
    if moved or abs(x - x0) + abs(y - y0) > 4 do
      s = scale(st)
      {%{st | at: {cx - (x - x0) / s, cy - (y - y0) / s}, drag: {x0, y0, at, true}}, []}
    else
      {st, []}
    end
  end

  # A click (not a drag) on a code: what it's for.
  defp event(%{drag: {x, y, _, false}} = st, {:release, _, _}) do
    st = %{st | drag: nil}

    case Enum.find_index(boxes(st), fn {bx, by, bw, bh} -> x >= bx and x < bx + bw and y >= by and y < by + bh end) do
      nil -> {st, []}
      i -> use_code(%{st | code: i}, i)
    end
  end

  defp event(%{drag: {_, _, _, true}, image: %{}} = st, {:release, _, _}), do: {%{st | drag: nil, at: placed_middle(st)}, []}
  defp event(st, {:release, _, _}), do: {%{st | drag: nil}, []}

  defp event(%{screen: :folder} = st, {:wheel, dir, _, _}) do
    most = max(div(length(cells(st)) - 1, cols(st)) - rows_shown(st) + 1, 0)
    {%{st | top: (st.top + dir) |> min(most) |> max(0)}, []}
  end

  defp event(%{image: %{}} = st, {:wheel, dir, x, y}), do: {zoom_at(st, if(dir < 0, do: 1.15, else: 1 / 1.15), x, y), []}
  defp event(st, _), do: {st, []}

  # The picture shown, among the others of its folder (one not named as a
  # picture: before them).
  defp among(st, now, pictures) do
    list = if now in pictures, do: pictures, else: [now | pictures]
    %{st | list: list, index: Enum.find_index(list, &(&1 == now))}
  end

  # The point of the picture in the middle of the window, as it's drawn now
  # (a drag past the edge doesn't count).
  defp placed_middle(st) do
    p = placed(st)
    {(p.ox + p.vw / 2) / p.s, (p.oy + p.vh / 2) / p.s}
  end

  # Zoomed by `by`, what's at `x`, `y` in the window staying there.
  defp zoom_at(st, by, x, y) do
    p = placed(st)
    {ax, ay, aw, ah} = area(st)
    px = ((p.ox + x - p.x) / p.s) |> max(0.0) |> min(st.image.w / 1)
    py = ((p.oy + y - p.y) / p.s) |> max(0.0) |> min(st.image.h / 1)
    s = min(p.s * by, max(16.0, p.s))

    if s <= fit(st) * 1.001 do
      %{st | zoom: :fit}
    else
      st = %{st | zoom: s, at: {px + (ax + aw / 2 - x) / s, py + (ay + ah / 2 - y) / s}}
      %{st | at: placed_middle(st)}
    end
  end

  defp zoom_in_middle(st, by) do
    {ax, ay, aw, ah} = area(st)
    zoom_at(st, by, ax + aw / 2, ay + ah / 2)
  end

  # -- the folder ----------------------------------------------------------------------------------

  defp folder(st, dir), do: {%{st | screen: :folder, dir: dir, folders: [], pictures: [], listed: false, sel: 0, top: 0, message: nil, loading: nil, drag: nil}, [{:list, dir}]}

  defp show_sel(%{screen: :folder} = st) do
    row = div(st.sel, cols(st))

    top =
      cond do
        row < st.top -> row
        row >= st.top + rows_shown(st) -> row - rows_shown(st) + 1
        true -> st.top
      end

    %{st | top: max(top, 0)}
  end

  defp show_sel(st), do: st

  defp move(st, d), do: {show_sel(%{st | sel: (st.sel + d) |> min(length(cells(st)) - 1) |> max(0)}), []}

  defp open(st, i) do
    case Enum.at(cells(st), i) do
      nil -> {st, []}
      {:folder, dir} -> folder(st, dir)
      {:picture, _} -> show(%{st | sel: i, list: st.pictures, given: false}, i - length(st.folders))
    end
  end

  # The folder above; the one left is chosen there.
  defp up(st) do
    case Path.dirname(st.dir) do
      dir when dir == st.dir -> {st, []}
      dir -> folder(%{st | left: st.dir}, dir)
    end
  end

  # -- a picture ------------------------------------------------------------------------------------

  # (what was shown stays until the new one is there)
  defp show(st, i) do
    path = Enum.at(st.list, i)
    {%{st | screen: :picture, index: i, loading: path, turn: 0, zoom: :fit, error: nil, codes: nil, code: 0, message: nil, drag: nil}, [{:load, path, 0}]}
  end

  defp go(st, d) do
    i = (st.index + d) |> min(length(st.list) - 1) |> max(0)
    if i == st.index, do: {st, []}, else: show(st, i)
  end

  defp turn(%{image: %{path: path}, loading: nil} = st, by) do
    turn = Integer.mod(st.turn + by, 4)
    {%{st | turn: turn, loading: path, zoom: :fit, codes: nil, code: 0}, [{:load, path, turn}]}
  end

  defp turn(st, _), do: {st, []}

  defp use_code(st, i) do
    case Enum.at(st.codes || [], i) do
      %{kind: :link, url: url, host: host} -> {%{st | message: "Opening #{Photo.visible(host)} in Firefox..."}, {:url, url}}
      %{} -> copy_code(st, i)
      nil -> {st, []}
    end
  end

  defp copy_code(st, i) do
    case Enum.at(st.codes || [], i) do
      %{copy: text} = c ->
        what = case c do
          %{kind: :link} -> "The address is copied."
          %{kind: :wifi, password: p} when p != nil -> "The password is copied."
          _ -> "Copied."
        end

        {%{st | message: what}, {:copy, text}}

      nil ->
        {st, []}
    end
  end

  # -- keys -------------------------------------------------------------------------------------------

  defp key(st, k) when k in ["C-w", "C-q"], do: {st, :close}

  defp key(%{screen: :folder} = st, key) do
    n = cols(st)

    case key do
      "<left>" -> move(st, -1)
      "<right>" -> move(st, 1)
      "<up>" -> move(st, -n)
      "<down>" -> move(st, n)
      "<prior>" -> move(st, -n * rows_shown(st))
      "<next>" -> move(st, n * rows_shown(st))
      "<home>" -> move(st, -st.sel)
      "<end>" -> move(st, length(cells(st)))
      k when k in ["RET", "SPC"] -> open(st, st.sel)
      "DEL" -> up(st)
      k when k in ["TAB", "ESC"] -> action(st, :back)
      _ -> {st, []}
    end
  end

  defp key(st, key) do
    zoomed? = st.image != nil and st.zoom != :fit

    case key do
      "<left>" when zoomed? -> {pan(st, -1, 0), []}
      "<right>" when zoomed? -> {pan(st, 1, 0), []}
      "<up>" when zoomed? -> {pan(st, 0, -1), []}
      "<down>" when zoomed? -> {pan(st, 0, 1), []}
      k when k in ["<right>", "<next>", "SPC", "n"] -> go(st, 1)
      k when k in ["<left>", "<prior>", "DEL", "p"] -> go(st, -1)
      "<home>" -> go(st, -st.index)
      "<end>" -> go(st, length(st.list))
      k when k in ["+", "="] -> action(st, :bigger)
      "-" -> action(st, :smaller)
      "0" -> action(st, :fit)
      "1" -> action(st, :actual)
      "r" -> action(st, :turn)
      "R" -> turn(st, -1)
      k when k in ["RET", "o"] -> use_code(st, st.code)
      "c" -> copy_code(st, st.code)
      "TAB" -> {%{st | code: if(st.codes in [nil, []], do: 0, else: rem(st.code + 1, length(st.codes)))}, []}
      k when k in ["ESC", "q"] -> action(st, :folder)
      _ -> {st, []}
    end
  end

  defp pan(st, dx, dy) do
    {cx, cy} = st.at
    s = scale(st)
    st = %{st | at: {cx + dx * 80 / s, cy + dy * 80 / s}}
    %{st | at: placed_middle(st)}
  end

  # -- buttons ---------------------------------------------------------------------------------------

  defp action(st, {:open, i}), do: open(st, i)
  defp action(st, :up), do: up(st)
  defp action(st, {:folder, dir}), do: folder(st, dir)
  # (back to the picture that was open)
  defp action(%{list: []} = st, :back), do: {st, []}
  defp action(%{image: %{path: path}} = st, :back), do: if(path == Enum.at(st.list, st.index), do: {%{st | screen: :picture}, []}, else: show(st, st.index))
  defp action(st, :back), do: show(st, st.index)

  defp action(st, :folder) do
    path = Enum.at(st.list, st.index)
    dir = Path.dirname(path)

    if st.listed and dir == st.dir do
      at = Enum.find_index(cells(st), &(&1 == {:picture, path})) || st.sel
      {show_sel(%{st | screen: :folder, sel: at, drag: nil, message: nil, loading: nil}), [{:list, dir}]}
    else
      folder(st, dir)
    end
  end

  defp action(st, :next), do: go(st, 1)
  defp action(st, :previous), do: go(st, -1)
  defp action(st, :turn), do: turn(st, 1)
  defp action(st, {:code, i}), do: use_code(%{st | code: i}, i)
  defp action(st, {:copy, i}), do: copy_code(%{st | code: i}, i)
  defp action(%{image: %{}} = st, :bigger), do: {zoom_in_middle(st, 1.25), []}
  defp action(%{image: %{}} = st, :smaller), do: {zoom_in_middle(st, 0.8), []}
  defp action(%{image: %{}} = st, :fit), do: {%{st | zoom: :fit}, []}
  defp action(%{image: %{}} = st, :actual), do: {zoom_in_middle(st, 1 / scale(st)), []}
  defp action(st, _), do: {st, []}

  # -- drawing ----------------------------------------------------------------------------------------

  defp px(hex), do: Render.rgb(hex)
  defp sprite(x, y, %Canvas{} = c), do: {x, y, c.w, c.h, {:rows, c.rows}}
  defp label(c, x, y, text, fg, bg, opts \\ []), do: Canvas.text(c, x, y, text, px(fg), px(bg), opts)

  # A row of buttons from `x`: the canvas, where they end, and where each can be clicked.
  defp buttons(c, x, y, list) do
    Enum.reduce(list, {c, x, []}, fn {text, action}, {c, x, regions} ->
      w = Canvas.text_width(text) + 16
      c = c |> Canvas.bevel(x, y, w, 26, :raised) |> label(x + 8, y + 5, text, @dark, @face)
      {c, x + w + 4, [{x, y, w, 26, action} | regions]}
    end)
  end

  defp bar(st), do: Canvas.new(st.w, @bar, px(@face)) |> Canvas.fill(0, @bar - 1, st.w, 1, px(@shadow))
  # (a line at the bottom: over a picture, above what its codes say)
  defp note(_, nil), do: []
  defp note(st, text), do: [sprite(0, st.h - panel_h(st) - 28, Canvas.new(st.w, 28, px(@face)) |> label(12, 6, text, @dark, @face, max_w: st.w - 24))]

  @doc """
  The window's pixels: rows (iodata) of XRGB, and the state with where
  things can be clicked. `thumbs`: `%{path => {w, h, rows} | :none}`.
  """
  def frame(st, thumbs \\ %{}) do
    {bg, sprites, regions} = if st.screen == :folder, do: folder_frame(st, thumbs), else: picture_frame(st)
    {Reader.UI.compose(st.w, st.h, px(bg), sprites), %{st | regions: regions}}
  end

  defp folder_frame(st, thumbs) do
    places = for name <- ~w(Pictures Downloads), dir = Path.join(st.home, name), dir != st.dir, File.dir?(dir), do: {name, {:folder, dir}}
    back = if st.list != [], do: [{"Back to the picture", :back}], else: []
    {bar, x, top} = st |> bar() |> buttons(6, 5, [{"Up", :up}] ++ places ++ back)
    count = if st.listed, do: "#{length(st.pictures)} #{if length(st.pictures) == 1, do: "picture", else: "pictures"}", else: "Looking..."
    cw = Canvas.text_width(count)
    bar = label(bar, st.w - cw - 12, 10, count, @dark, @face)
    bar = label(bar, x + 8, 10, Photo.visible(home_path(st.dir, st.home)), @dark, @face, bold: true, max_w: max(st.w - cw - x - 32, 0))

    n = cols(st)
    x0 = div(st.w - n * @cell_w, 2)
    first = st.top * n

    {sprites, regions} =
      st
      |> cells()
      |> Enum.with_index()
      |> Enum.drop(first)
      |> Enum.take(n * (rows_shown(st) + 1))
      |> Enum.reduce({[], []}, fn {cell, i}, {sprites, regions} ->
        x = x0 + rem(i - first, n) * @cell_w
        y = @bar + 8 + div(i - first, n) * @cell_h
        {sprites ++ cell(cell, i == st.sel, x, y, thumbs), [{x, y, @cell_w, @cell_h, {:open, i}} | regions]}
      end)

    empty = if st.listed and cells(st) == [], do: "No pictures here: PNG, JPEG, GIF, WebP, HEIC, AVIF, TIFF, BMP, SVG and others show."
    {@shelf, sprites ++ [sprite(0, 0, bar)] ++ note(st, st.message || empty), top ++ regions}
  end

  defp home_path(dir, home), do: if(dir == home or String.starts_with?(dir, home <> "/"), do: "~" <> String.replace_prefix(dir, home, ""), else: dir)

  defp cell({kind, path}, sel?, x, y, thumbs) do
    bg = if sel?, do: @navy, else: @shelf
    fg = if sel?, do: @white, else: @dark
    name = Photo.visible(Path.basename(path))
    c = Canvas.new(@cell_w, @cell_h, px(bg))
    name = shorten(name, @cell_w - 12)
    c = label(c, div(@cell_w - Canvas.text_width(name), 2), 12 + @thumb_h + 10, name, fg, bg)

    art =
      case {kind, thumbs[path]} do
        {:folder, _} -> folder_art(x + div(@cell_w - 72, 2), y + 40)
        {_, {w, h, rows}} -> [{x + div(@cell_w - w, 2), y + 12 + div(@thumb_h - h, 2), w, h, {:rows, rows}}]
        {_, :none} -> [sprite(x + 10, y + 12, Canvas.new(@thumb_w, @thumb_h, px("#d8d8d8")) |> label(30, 48, "Can't show", @grey, "#d8d8d8"))]
        {_, nil} -> [{x + 10, y + 12, @thumb_w, @thumb_h, {:fill, px("#d8d8d8")}}]
      end

    [sprite(x, y, c) | art]
  end

  defp folder_art(x, y), do: [{x, y, 30, 10, {:fill, px("#c89a20")}}, {x, y + 6, 72, 48, {:fill, px("#c89a20")}}, {x + 2, y + 12, 68, 40, {:fill, px("#f0cc58")}}]

  defp shorten(text, w) do
    if Canvas.text_width(text) <= w, do: text, else: Enum.find_value((String.length(text) - 1)..0//-1, "", fn n -> s = String.slice(text, 0, n) <> "..."; Canvas.text_width(s) <= w && s end)
  end

  defp picture_frame(st) do
    path = Enum.at(st.list, st.index)

    {bar, x, regions} =
      st |> bar() |> buttons(6, 5, [{"Folder", :folder}, {"<", :previous}, {">", :next}, {"-", :smaller}, {"+", :bigger}, {"Fit", :fit}, {"100%", :actual}, {"Turn", :turn}])

    of = if length(st.list) > 1, do: "#{st.index + 1} / #{length(st.list)}  ", else: ""
    what = if st.image && st.loading == nil, do: "#{st.image.ow} x #{st.image.oh}  #{round(scale(st) * 100)}%", else: ""
    ww = Canvas.text_width(of <> what)
    bar = label(bar, st.w - ww - 12, 10, of <> what, @dark, @face)
    bar = label(bar, x + 8, 10, Photo.visible(Path.basename(path)), @dark, @face, bold: true, max_w: max(st.w - ww - x - 32, 0))
    {ax, ay, aw, ah} = area(st)

    picture =
      case st do
        # (drawn for another part or size: shown where it was until the new one comes)
        %{image: %{}, view: %{} = v} ->
          {x, y} = if wanted(st).key == v.key, do: drawn_at(st), else: {v.x, v.y}
          [{x, y, v.w, v.h, {:rows, v.rows}}]
        _ -> []
      end

    marks = if st.image && st.loading == nil, do: st |> boxes() |> Enum.with_index() |> Enum.flat_map(fn {box, i} -> mark(box, i == st.code) end), else: []
    said = if st.error, do: ["Can't show #{Photo.visible(Path.basename(path))}: #{st.error}."], else: if(st.loading && st.image == nil, do: ["Opening..."], else: [])
    words = for t <- said, w = min(Canvas.text_width(t) + 32, aw), do: sprite(ax + div(aw - w, 2), ay + div(ah, 2) - 20, Canvas.new(w, 40, px(@face)) |> label(16, 12, t, @dark, @face))
    {panel, links} = panel(st)
    {@back, picture ++ marks ++ [sprite(0, 0, bar)] ++ words ++ panel ++ note(st, st.message), links ++ regions ++ [{ax, ay, aw, ah, :picture}]}
  end

  # The codes in the window: a box around each, a little outside it.
  defp boxes(%{image: %{}, codes: [_ | _] = codes} = st) do
    p = placed(st)

    for c <- codes do
      xs = Enum.map(c.corners, &(elem(&1, 0) * p.s - p.ox + p.x))
      ys = Enum.map(c.corners, &(elem(&1, 1) * p.s - p.oy + p.y))
      {x0, x1} = Enum.min_max(xs)
      {y0, y1} = Enum.min_max(ys)
      {round(x0) - 6, round(y0) - 6, round(x1 - x0) + 12, round(y1 - y0) + 12}
    end
  end

  defp boxes(_), do: []

  defp mark({x, y, w, h}, now?) do
    t = if now?, do: 4, else: 2
    fill = {:fill, px(@mark)}
    [{x, y, w, t, fill}, {x, y + h - t, w, t, fill}, {x, y, t, h, fill}, {x + w - t, y, t, h, fill}]
  end

  # -- what the codes say --------------------------------------------------------------------------------

  # The codes told: three, around the chosen one.
  defp told(%{screen: :picture, loading: nil, codes: [_ | _] = codes} = st) do
    from = (st.code - @told + 1) |> max(0)
    codes |> Enum.with_index() |> Enum.drop(from) |> Enum.take(@told)
  end

  defp told(_), do: []

  defp panel_h(st) do
    case told(st) do
      [] -> 0
      told -> Enum.sum(Enum.map(told, fn {c, _} -> block_h(st, c) end)) + if(length(st.codes) > @told, do: 24, else: 4)
    end
  end

  defp block_h(st, c), do: 16 + @line * (length(text_lines(st, c)) + 1)

  defp button_names(%{kind: :link}), do: [{"Open in Firefox", :code}, {"Copy", :copy}]
  defp button_names(%{kind: :wifi, password: p}) when p != nil, do: [{"Copy the password", :copy}]
  defp button_names(_), do: [{"Copy", :copy}]

  defp buttons_w(c), do: c |> button_names() |> Enum.map(fn {t, _} -> Canvas.text_width(t) + 20 end) |> Enum.sum()

  defp text_lines(st, c), do: c |> said() |> lines(max(st.w - buttons_w(c) - 40, 80))

  defp said(%{kind: :wifi, network: n, password: p}), do: Photo.visible(if(p, do: "#{n}, password: #{p}", else: "#{n}, no password"))
  defp said(c), do: Photo.visible(c.text)

  defp title(%{kind: :link, host: host}) do
    odd = if host =~ ~r/[^\x00-\x7F]|xn--/, do: " (look closely: its name isn't in plain letters)", else: ""
    "QR code: a link to #{Photo.visible(host)}#{odd}"
  end

  defp title(%{kind: :wifi}), do: "QR code: a Wi-Fi network"
  defp title(_), do: "QR code: text"

  @doc false
  # `text` in lines at most `w` pixels wide, cut wherever they're full (an
  # address has no spaces); past the last, how much more there is.
  def lines(text, w) do
    {lines, last, _} =
      text
      |> String.slice(0, 2000)
      |> String.graphemes()
      |> Enum.reduce({[], "", 0}, fn g, {lines, line, used} ->
        gw = Canvas.text_width(g)
        if used + gw > w and line != "", do: {[line | lines], g, gw}, else: {lines, line <> g, used + gw}
      end)

    all = Enum.reverse([last | lines])

    if length(all) <= @lines do
      all
    else
      told = Enum.take(all, @lines - 1)
      told ++ ["... (#{String.length(text) - Enum.sum(Enum.map(told, &String.length/1))} more characters)"]
    end
  end

  defp panel(st) do
    case told(st) do
      [] ->
        {[], []}

      told ->
        h = panel_h(st)
        top = st.h - h
        c = Canvas.new(st.w, h, px(@face)) |> Canvas.fill(0, 0, st.w, 1, px(@white))

        {c, regions, y} =
          Enum.reduce(told, {c, [], 4}, fn {code, i}, {c, regions, y} ->
            bh = block_h(st, code)
            now? = length(st.codes) > 1 and i == st.code
            c = if now?, do: Canvas.fill(c, 0, y, 5, bh - 4, px(@mark)), else: c
            c = label(c, 12, y + 4, title(code), @dark, @face, bold: true, max_w: st.w - 24 - buttons_w(code))
            link? = code.kind == :link
            lines = text_lines(st, code)

            {c, areas} =
              lines
              |> Enum.with_index(1)
              |> Enum.reduce({c, []}, fn {line, j}, {c, areas} ->
                ly = y + 4 + j * @line
                lw = Canvas.text_width(line)
                c = label(c, 12, ly, line, if(link?, do: @link, else: @dark), @face)
                if link?, do: {Canvas.fill(c, 12, ly + 15, lw, 1, px(@link)), [{12, top + ly, lw, @line, {:code, i}} | areas]}, else: {c, areas}
              end)

            {c, _, bs} = buttons(c, st.w - buttons_w(code) - 8, y + 4, for({t, a} <- button_names(code), do: {t, {a, i}}))
            {c, for({x, by, w, bh, a} <- bs, do: {x, top + by, w, bh, a}) ++ areas ++ regions, y + bh}
          end)

        more = length(st.codes) - length(told)
        c = if more > 0, do: label(c, 12, y, "#{more} more: Tab goes to the next", @grey, @face), else: c
        {[sprite(0, top, c)], regions ++ [{0, top, st.w, h, :none}]}
    end
  end
end
