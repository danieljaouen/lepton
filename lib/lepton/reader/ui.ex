defmodule Lepton.Reader.UI do
  @moduledoc """
  What the Reader's window shows, and what keys and clicks do to it,
  without the window (`Lepton.Reader.Window`) or MuPDF
  (`Lepton.Reader.Engine`): `handle/2` takes an event and gives the new
  state and what the window should do (`{:open, path}`, `{:find, text,
  from, dir}`, `{:url, url}`, `:close`); `frame/2` draws it.

  Two screens: the library (the books' covers, most recently read first;
  typing narrows it) and a book, a page at a time, with its contents,
  search, go to page, text size (EPUB) or zoom (PDF) and dark pages.

  A book's pages are MuPDF's: an EPUB is laid out for the window
  (`layout/1`, in points: the page drawn 2 pixels a point, the text
  `size` pixels high, the lines at most 34 of its em long); a PDF's
  pages are drawn as big as fit (times `zoom`), and scroll when bigger.
  The window asks MuPDF for the page `wanted/1` names whenever it isn't
  the one shown.
  """

  alias Lepton.Photon.{Canvas, Render}

  @bar 36
  @cell_w 152
  @cell_h 244
  @cover_w 120
  @cover_h 170
  @scale 2
  @min_size 12
  @max_size 64

  @face "#c0c0c0"
  @white "#ffffff"
  @shadow "#808080"
  @dark "#000000"
  @navy "#000080"
  @grey "#5a5a5a"
  @shelf "#ececec"

  defstruct w: 800, h: 600, user: nil, home: "/", screen: :library,
            books: [], shown: [], filter: "", sel: 0, top: 0, loaded: false,
            reading: %{}, size: 20, dark: false, unsaved: false,
            book: nil, page: 0, laid_out: nil, image: nil, scroll: {0, 0}, zoom: 1.0,
            overlay: nil, input: "", query: nil, hits: nil, toc_sel: 0, toc_top: 0,
            message: nil, busy: nil, regions: []

  @doc """
  A new window's state. Options: `:w`, `:h`, `:user`, `:home`,
  `:settings` (`Lepton.Reader.load_settings/1`), `:open` (a book to open
  first).
  """
  def new(opts) do
    h = opts[:h] || 600
    settings = opts[:settings] || %{}
    size = settings["size"]

    %__MODULE__{
      w: opts[:w] || 800,
      h: h,
      user: opts[:user],
      home: opts[:home] || "/",
      reading: settings["books"] || %{},
      size: if(is_integer(size) and size in @min_size..@max_size, do: size, else: (h |> div(45) |> max(16) |> min(36))),
      dark: settings["dark"] == true
    }
  end

  @doc "The settings to keep (`Lepton.Reader.save_settings/3`)."
  def settings(st), do: %{"size" => st.size, "dark" => st.dark, "books" => st.reading}

  # -- geometry --------------------------------------------------------------------------------

  @doc "The page area: `{x, y, w, h}`."
  def area(st), do: {0, @bar, st.w, max(st.h - @bar, 1)}

  @doc "How an EPUB is laid out for this window: `%{w, h, em}` (points)."
  def layout(st) do
    {_, _, aw, ah} = area(st)
    col = min(aw - 48, st.size * 34) |> max(120)
    %{w: div(col, @scale), h: div(max(ah - 24, 120), @scale), em: st.size / @scale}
  end

  @doc """
  The page to draw, and how: `%{page, scale, dark, key}`, or nil (no book,
  or the layout not yet the window's). `key` tells one drawing from another.
  """
  def wanted(%{screen: :book, book: %{reflow: true}} = st) do
    l = layout(st)
    if st.laid_out == l, do: %{page: st.page, scale: @scale, dark: st.dark, key: {st.page, l, st.dark}}
  end

  def wanted(%{screen: :book, book: %{size: {pw, ph}}} = st) do
    {_, _, aw, ah} = area(st)
    fit = min((aw - 16) / pw, (ah - 16) / ph) |> max(0.05)
    # (a page at most about 40 million pixels: zoom stops there)
    scale = Float.round(min(fit * st.zoom, :math.sqrt(40_000_000 / max(pw * ph, 1))), 4)
    %{page: st.page, scale: scale, dark: st.dark, key: {st.page, scale, st.dark}}
  end

  def wanted(_), do: nil

  defp cols(st), do: max(div(st.w - 16, @cell_w), 1)
  defp rows_shown(st), do: max(div(st.h - @bar - 8, @cell_h), 1)

  # -- events ----------------------------------------------------------------------------------

  @doc "An event: `{state, effects}`."
  def handle(st, event) do
    {st, fx} = event(st, event)
    {st, List.wrap(fx)}
  end

  defp event(st, {:resize, w, h}), do: {clamp_scroll(%{st | w: w, h: h}) |> show_sel(), []}

  defp event(st, {:books, books}) do
    {%{st | books: books, loaded: true} |> refilter(), []}
  end

  # Titles and authors MuPDF read: the library's order may change (the
  # selection and the view stay where they are).
  defp event(st, {:meta, path, title, author}) do
    books = Enum.map(st.books, fn b -> if b.path == path, do: %{b | title: blank(title, b.title), author: blank(author, b.author)}, else: b end)
    {%{refilter(%{st | books: books}) | top: st.top}, []}
  end

  defp event(st, {:opened, path, info}) do
    pages = info["pages"] || 0
    seen = st.reading[path] || %{}
    reflow = info["reflow"] == true

    page =
      cond do
        pages == 0 -> 0
        reflow and is_integer(seen["page"]) and is_integer(seen["pages"]) and seen["pages"] > 0 -> round(seen["page"] / seen["pages"] * pages)
        is_integer(seen["page"]) -> seen["page"]
        true -> 0
      end

    [pw, ph] = with([a, b] when is_number(a) and is_number(b) and a > 0 and b > 0 <- info["size"], do: [a, b], else: (_ -> [612, 792]))

    book = %{
      path: path,
      title: blank(info["title"], Lepton.Reader.title_from_name(path)),
      pages: pages,
      reflow: reflow,
      outline: for([d, t, p] <- info["outline"] || [], is_integer(p), do: {d, t, p}),
      size: {pw, ph}
    }

    zoom = if(is_number(seen["zoom"]) and not reflow, do: seen["zoom"] / 1, else: 1.0)
    st = %{st | screen: :book, book: book, page: page |> min(pages - 1) |> max(0), laid_out: info["layout"], image: nil, scroll: {0, 0}, zoom: zoom, overlay: nil, hits: nil, query: nil, busy: nil, message: nil}
    {mark_read(st), []}
  end

  defp event(st, {:open_failed, path, why}) do
    {%{st | screen: :library, book: nil, busy: nil, message: "Can't open #{Path.basename(path)}: #{why}"}, []}
  end

  # Laid out again (another size of window or text): the same place in the book.
  defp event(%{book: %{} = b} = st, {:laid_out, pages, layout}) do
    page = if b.pages > 0, do: round(st.page / b.pages * pages), else: 0
    {%{st | book: %{b | pages: pages}, page: page |> min(pages - 1) |> max(0), laid_out: layout, hits: nil}, []}
  end

  defp event(st, {:rendered, image}), do: {clamp_scroll(%{st | image: image}), []}

  defp event(%{book: %{}} = st, {:found, page, rects}) do
    st = %{st | busy: nil, hits: {page, rects}, message: "Found on page #{page + 1}."}
    {go(st, page, :top) |> scroll_to_hit(), []}
  end

  defp event(st, :not_found), do: {%{st | busy: nil, message: "\"#{st.query}\": no more found."}, []}
  defp event(st, {:error, why}), do: {%{st | busy: nil, message: why}, []}

  defp event(st, {:key, key, _mods}), do: key(st, key)

  defp event(st, {:click, x, y}) do
    case Enum.find(st.regions, fn {rx, ry, rw, rh, _} -> x >= rx and x < rx + rw and y >= ry and y < ry + rh end) do
      {rx, ry, _, _, {:page_click}} -> page_click(st, x - rx, y - ry)
      {_, _, _, _, action} -> action(st, action)
      nil -> {st, []}
    end
  end

  defp event(st, {:wheel, dir}), do: wheel(st, dir)
  defp event(st, _), do: {st, []}

  defp blank(v, default), do: if(is_binary(v) and String.trim(v) != "", do: String.trim(v), else: default)

  # -- the library ------------------------------------------------------------------------------

  defp refilter(st) do
    words = st.filter |> String.downcase() |> String.split()

    shown =
      st.books
      |> Enum.filter(fn b -> Enum.all?(words, &String.contains?(String.downcase(b.title <> " " <> b.author <> " " <> Path.basename(b.path)), &1)) end)
      |> Enum.sort_by(fn b -> {-(get_in(st.reading, [b.path, "read"]) || 0), String.downcase(b.title)} end)

    %{st | shown: shown, sel: st.sel |> min(length(shown) - 1) |> max(0)} |> show_sel()
  end

  defp show_sel(%{screen: :library} = st) do
    row = div(st.sel, cols(st))
    top = cond do
      row < st.top -> row
      row >= st.top + rows_shown(st) -> row - rows_shown(st) + 1
      true -> st.top
    end

    %{st | top: max(top, 0)}
  end

  defp show_sel(st), do: st

  defp move(st, d), do: show_sel(%{st | sel: (st.sel + d) |> min(length(st.shown) - 1) |> max(0)})

  defp open(st, %{path: path}) do
    {%{st | busy: "Opening #{Path.basename(path)}...", message: nil}, {:open, path}}
  end

  defp library_key(st, key) do
    n = cols(st)

    case key do
      "<left>" -> {move(st, -1), []}
      "<right>" -> {move(st, 1), []}
      "<up>" -> {move(st, -n), []}
      "<down>" -> {move(st, n), []}
      "<prior>" -> {move(st, -n * rows_shown(st)), []}
      "<next>" -> {move(st, n * rows_shown(st)), []}
      "<home>" -> {move(st, -st.sel), []}
      "<end>" -> {move(st, length(st.shown)), []}
      "RET" -> if(b = Enum.at(st.shown, st.sel), do: open(st, b), else: {st, []})
      "DEL" -> {refilter(%{st | filter: String.slice(st.filter, 0..-2//1), sel: 0}), []}
      "ESC" -> {refilter(%{st | filter: "", sel: 0, message: nil}), []}
      k when k in ["C-w", "C-q"] -> {st, :close}
      # (back to the book open, if one is)
      "TAB" -> if(st.book, do: {%{st | screen: :book}, []}, else: {st, []})
      "SPC" -> {refilter(%{st | filter: st.filter <> " ", sel: 0}), []}
      k -> if(typed?(k), do: {refilter(%{st | filter: st.filter <> k, sel: 0}), []}, else: {st, []})
    end
  end

  defp typed?(k), do: String.length(k) == 1 and k != " "

  # -- a book ----------------------------------------------------------------------------------

  defp last(st), do: max(st.book.pages - 1, 0)

  # To page `n`: at its top, or its bottom (coming back from the next one).
  defp go(st, n, at \\ :top) do
    n = n |> min(last(st)) |> max(0)
    scroll = if at == :bottom, do: {elem(st.scroll, 0), 1_000_000_000}, else: {elem(st.scroll, 0), 0}
    if n == st.page, do: clamp_scroll(%{st | scroll: if(at == :keep, do: st.scroll, else: scroll)}), else: mark_read(%{st | page: n, scroll: scroll})
  end

  defp mark_read(%{book: %{path: path, pages: pages}} = st) do
    entry = %{"page" => st.page, "pages" => pages, "read" => System.os_time(:second)}
    entry = if st.book.reflow, do: entry, else: Map.put(entry, "zoom", st.zoom)
    %{st | reading: Map.put(st.reading, path, entry), unsaved: true}
  end

  # How far a page can scroll: the drawn page's size less the area's.
  defp room(%{image: %{w: w, h: h, page: p}} = st) when p == st.page do
    {_, _, aw, ah} = area(st)
    {max(w - (aw - 16), 0), max(h - (ah - 16), 0)}
  end

  defp room(_), do: {0, 0}

  defp clamp_scroll(st) do
    {mx, my} = room(st)
    {sx, sy} = st.scroll
    %{st | scroll: {sx |> min(mx) |> max(0), sy |> min(my) |> max(0)}}
  end

  # A screen on: down the page while there's more of it, else the next page.
  defp forward(st, step) do
    {_, my} = room(st)
    {sx, sy} = st.scroll
    if my > 0 and sy < my, do: %{st | scroll: {sx, min(sy + step, my)}}, else: go(st, st.page + 1, :top)
  end

  defp back(st, step) do
    {_, my} = room(st)
    {sx, sy} = st.scroll
    if my > 0 and sy > 0, do: %{st | scroll: {sx, max(sy - step, 0)}}, else: (if st.page > 0, do: go(st, st.page - 1, :bottom), else: st)
  end

  defp screenful(st), do: max(elem(area(st), 3) - 64, 32)

  defp book_key(%{overlay: :contents} = st, key) do
    n = length(st.book.outline)
    page_rows = max(div(st.h - @bar - 40, 20), 1)

    sel =
      case key do
        "<up>" -> st.toc_sel - 1
        "<down>" -> st.toc_sel + 1
        "<prior>" -> st.toc_sel - page_rows
        "<next>" -> st.toc_sel + page_rows
        "<home>" -> 0
        "<end>" -> n - 1
        _ -> nil
      end

    cond do
      sel -> {toc_show(%{st | toc_sel: sel |> min(n - 1) |> max(0)}), []}
      key == "RET" and n > 0 -> {%{go(st, elem(Enum.at(st.book.outline, st.toc_sel), 2)) | overlay: nil}, []}
      key in ["ESC", "TAB", "t", "q"] -> {%{st | overlay: nil}, []}
      key in ["C-w", "C-q"] -> {st, :close}
      true -> {st, []}
    end
  end

  defp book_key(%{overlay: overlay} = st, key) when overlay in [:find, :goto] do
    case key do
      "ESC" -> {%{st | overlay: nil, hits: if(overlay == :find, do: nil, else: st.hits), message: nil}, []}
      "DEL" -> {%{st | input: String.slice(st.input, 0..-2//1)}, []}
      "RET" when overlay == :goto -> goto(st)
      k when k in ["RET", "<down>"] and overlay == :find -> find(%{st | query: String.trim(st.input)}, 1)
      "<up>" when overlay == :find -> find(%{st | query: String.trim(st.input)}, -1)
      "SPC" when overlay == :find -> {%{st | input: st.input <> " "}, []}
      k when k in ["C-w", "C-q"] -> {st, :close}
      k -> if(typed?(k) and (overlay == :find or k =~ ~r/^\d$/), do: {%{st | input: st.input <> k}, []}, else: {st, []})
    end
  end

  defp book_key(st, key) do
    case key do
      k when k in ["<right>"] -> {go(st, st.page + 1), []}
      k when k in ["<left>"] -> {if(st.page > 0, do: go(st, st.page - 1), else: st), []}
      k when k in ["SPC", "<next>", "j"] -> {forward(st, screenful(st)), []}
      k when k in ["DEL", "<prior>", "k"] -> {back(st, screenful(st)), []}
      "<down>" -> {forward(st, 64), []}
      "<up>" -> {back(st, 64), []}
      "<home>" -> {go(st, 0), []}
      "<end>" -> {go(st, last(st)), []}
      k when k in ["t", "TAB"] -> action(st, :contents)
      k when k in ["/", "f", "C-f"] -> action(st, :find)
      "g" -> {%{st | overlay: :goto, input: "", message: nil}, []}
      "n" -> find(st, 1)
      "N" -> find(st, -1)
      "d" -> action(st, :dark)
      k when k in ["+", "="] -> action(st, :bigger)
      "-" -> action(st, :smaller)
      "0" -> action(st, :reset)
      "w" -> action(st, :fit_width)
      k when k in ["ESC", "q"] -> action(st, :library)
      k when k in ["C-w", "C-q"] -> {st, :close}
      _ -> {st, []}
    end
  end

  defp key(%{screen: :library} = st, key), do: library_key(st, key)
  defp key(%{screen: :book, busy: nil} = st, key), do: book_key(st, key)
  defp key(st, key) when key in ["C-w", "C-q"], do: {st, :close}
  defp key(st, _key), do: {st, []}

  defp goto(st) do
    case Integer.parse(st.input) do
      {n, ""} when n >= 1 -> {%{go(st, n - 1) | overlay: nil}, []}
      _ -> {%{st | message: "A page from 1 to #{st.book.pages}."}, []}
    end
  end

  # The next (or previous) page with the words, from the one shown (its
  # matches shown already: from the one after).
  defp find(%{query: q} = st, _dir) when q in [nil, ""], do: {%{st | overlay: :find, input: st.input}, []}

  defp find(st, dir) do
    from = if match?({p, _} when p == st.page, st.hits), do: st.page + dir, else: st.page

    if from < 0 or from > last(st) do
      {%{st | message: "\"#{st.query}\": no more found."}, []}
    else
      {%{st | busy: "Searching for \"#{st.query}\"...", message: nil}, {:find, st.query, from, dir}}
    end
  end

  # (not limited to the page's size yet: the page drawn, it will be)
  defp scroll_to_hit(%{hits: {_, [[_, y0, _, _] | _]}} = st) do
    s = (wanted(st) || %{scale: @scale}).scale
    {sx, _} = st.scroll
    %{st | scroll: {sx, max(round(y0 * s) - 96, 0)}}
  end

  defp scroll_to_hit(st), do: st

  defp toc_show(st) do
    rows = max(div(st.h - @bar - 40, 20), 1)
    top = cond do
      st.toc_sel < st.toc_top -> st.toc_sel
      st.toc_sel >= st.toc_top + rows -> st.toc_sel - rows + 1
      true -> st.toc_top
    end

    %{st | toc_top: max(top, 0)}
  end

  # The contents entry of the page shown: the last that starts at or before it.
  defp current_entry(st) do
    st.book.outline |> Enum.with_index() |> Enum.filter(fn {{_, _, p}, _} -> p <= st.page end) |> List.last() |> then(&(&1 && elem(&1, 1))) || 0
  end

  defp action(st, :library), do: {%{st | screen: :library, overlay: nil} |> show_sel(), []}
  defp action(st, :back), do: {%{st | screen: :book}, []}
  defp action(st, {:open, i}) do
    case Enum.at(st.shown, i) do
      nil -> {st, []}
      b -> open(%{st | sel: i}, b)
    end
  end

  defp action(st, :contents) do
    if st.overlay == :contents do
      {%{st | overlay: nil}, []}
    else
      i = current_entry(st)
      {toc_show(%{st | overlay: :contents, toc_sel: i, toc_top: max(i - 3, 0)}), []}
    end
  end

  defp action(st, {:toc, i}), do: {%{go(st, elem(Enum.at(st.book.outline, i), 2)) | overlay: nil}, []}
  defp action(st, :find), do: {%{st | overlay: :find, input: st.query || "", message: nil}, []}
  defp action(st, :goto), do: {%{st | overlay: :goto, input: "", message: nil}, []}
  defp action(st, :dark), do: {%{st | dark: !st.dark, unsaved: true}, []}
  defp action(%{book: %{reflow: true}} = st, :bigger), do: {%{st | size: min(st.size + 2, @max_size), unsaved: true}, []}
  defp action(%{book: %{reflow: true}} = st, :smaller), do: {%{st | size: max(st.size - 2, @min_size), unsaved: true}, []}
  defp action(%{book: %{reflow: true}} = st, :reset), do: {%{st | size: max(div(st.h, 45), 16) |> min(36), unsaved: true}, []}
  defp action(%{book: %{}} = st, :bigger), do: {zoom(st, min(st.zoom * 1.25, 8.0)), []}
  defp action(%{book: %{}} = st, :smaller), do: {zoom(st, max(st.zoom / 1.25, 0.25)), []}
  defp action(%{book: %{}} = st, :reset), do: {zoom(st, 1.0), []}

  # (PDF) As wide as the window: zoom from fitting the whole page.
  defp action(%{book: %{reflow: false, size: {pw, ph}}} = st, :fit_width) do
    {_, _, aw, ah} = area(st)
    fit = min((aw - 16) / pw, (ah - 16) / ph)
    {zoom(st, (aw - 16) / pw / fit), []}
  end

  defp action(st, :close), do: {st, :close}
  defp action(st, _), do: {st, []}

  defp zoom(st, z), do: mark_read(%{st | zoom: Float.round(z / 1, 4), scroll: {0, 0}})

  defp page_click(%{image: %{} = img} = st, x, y) do
    {ix, iy} = image_at(st, img)
    px = x - ix
    py = y + @bar - iy

    case Enum.find(img.links, fn [x0, y0, x1, y1, _] -> px >= x0 and px <= x1 and py >= y0 and py <= y1 end) do
      [_, _, _, _, page] when is_integer(page) -> {go(st, page), []}
      [_, _, _, _, url] when is_binary(url) -> {%{st | message: "Opening #{url}"}, {:url, url}}
      nil -> if(x < div(st.w, 3), do: {back(st, screenful(st)), []}, else: {forward(st, screenful(st)), []})
    end
  end

  defp page_click(st, _, _), do: {st, []}

  defp wheel(%{screen: :library} = st, dir) do
    max_top = max(div(length(st.shown) - 1, cols(st)) - rows_shown(st) + 1, 0)
    {%{st | top: (st.top + dir) |> min(max_top) |> max(0)}, []}
  end

  defp wheel(%{overlay: :contents} = st, dir) do
    {%{st | toc_top: (st.toc_top + 3 * dir) |> min(max(length(st.book.outline) - 3, 0)) |> max(0)}, []}
  end

  defp wheel(%{book: %{}} = st, dir) do
    {_, my} = room(st)
    cond do
      my > 0 and dir > 0 -> {forward(st, 96), []}
      my > 0 -> {back(st, 96), []}
      dir > 0 -> {go(st, st.page + 1), []}
      true -> {if(st.page > 0, do: go(st, st.page - 1), else: st), []}
    end
  end

  defp wheel(st, _), do: {st, []}

  # -- drawing ---------------------------------------------------------------------------------

  defp px(hex), do: Render.rgb(hex)

  @doc """
  The window's pixels: rows (iodata) of XRGB, and the state with where
  things can be clicked. `covers`: `%{path => {w, h, rows}}`.
  """
  def frame(st, covers \\ %{}) do
    {bg, sprites, regions} =
      case st.screen do
        :library -> library_frame(st, covers)
        :book -> book_frame(st)
      end

    {compose(st.w, st.h, bg, sprites), %{st | regions: regions}}
  end

  # A canvas as a sprite: `{x, y, w, h, {:rows, tuple}}`.
  defp sprite(x, y, %Canvas{} = c), do: {x, y, c.w, c.h, {:rows, c.rows}}

  defp label(c, x, y, text, fg, bg, opts \\ []), do: Canvas.text(c, x, y, text, px(fg), px(bg), opts)

  defp button(c, x, y, text, opts \\ []) do
    w = Canvas.text_width(text) + 20
    c = Canvas.bevel(c, x, y, w, 26, if(opts[:down], do: :sunken, else: :raised))
    {label(c, x + 10, y + 5, text, @dark, @face), w}
  end

  # A row of buttons from `x`: the canvas, and where each can be clicked.
  defp buttons(c, x, y, list) do
    Enum.reduce(list, {c, x, []}, fn {text, action, opts}, {c, x, regions} ->
      {c, w} = button(c, x, y, text, opts)
      {c, x + w + 4, [{x, y, w, 26, action} | regions]}
    end)
  end

  defp library_frame(st, covers) do
    bar = Canvas.new(st.w, @bar, px(@face)) |> Canvas.fill(0, @bar - 1, st.w, 1, px(@shadow))
    bar = label(bar, 12, 10, "Library", @dark, @face, bold: true)
    field_w = min(320, max(st.w - 340, 120))
    bar = Canvas.bevel(bar, 90, 5, field_w, 26, :sunken, @white)
    prompt = if st.filter == "", do: "Type to search", else: st.filter <> "_"
    bar = label(bar, 98, 10, prompt, if(st.filter == "", do: @shadow, else: @dark), @white, max_w: field_w - 16)
    count = if st.loaded, do: "#{length(st.shown)} of #{length(st.books)}", else: "Looking for books..."
    count = if length(st.shown) == length(st.books) and st.loaded, do: "#{length(st.books)} books", else: count
    {bar, back} = if st.book, do: button(bar, st.w - 12 - (Canvas.text_width("Back to the book") + 20), 5, "Back to the book"), else: {bar, 0}
    back_region = if st.book, do: [{st.w - 12 - back, 5, back, 26, :back}], else: []
    bar = label(bar, 90 + field_w + 16, 10, count, @dark, @face, max_w: max(st.w - field_w - 140 - back, 0))

    n = cols(st)
    x0 = div(st.w - n * @cell_w, 2)
    first = st.top * n
    shown = st.shown |> Enum.drop(first) |> Enum.take(n * (rows_shown(st) + 1))

    {sprites, regions} =
      shown
      |> Enum.with_index(first)
      |> Enum.reduce({[], []}, fn {b, i}, {sprites, regions} ->
        x = x0 + rem(i - first, n) * @cell_w
        y = @bar + 8 + div(i - first, n) * @cell_h
        {cell_sprites(st, b, i, x, y, covers) ++ sprites, [{x, y, @cell_w, @cell_h, {:open, i}} | regions]}
      end)

    note =
      cond do
        st.busy -> st.busy
        st.message -> st.message
        st.loaded and st.books == [] -> "No books yet: put EPUB and PDF files in ~/books (or Documents, Downloads or Desktop)."
        st.loaded and st.shown == [] -> "No book matches \"#{st.filter}\"."
        true -> nil
      end

    note_sprites = if note, do: [sprite(0, st.h - 28, Canvas.new(st.w, 28, px(@face)) |> label(12, 6, note, @dark, @face, max_w: st.w - 24))], else: []
    {px(@shelf), [sprite(0, 0, bar) | sprites] ++ note_sprites, back_region ++ regions}
  end

  defp cell_sprites(st, b, i, x, y, covers) do
    sel? = i == st.sel
    bg = if sel?, do: @navy, else: @shelf
    fg = if sel?, do: @white, else: @dark
    cx = x + div(@cell_w - @cover_w, 2)

    cover =
      case covers[b.path] do
        {w, h, rows} ->
          w = min(w, @cover_w)
          h = min(h, @cover_h)
          rows = if tuple_size(rows) > h, do: rows |> Tuple.to_list() |> Enum.take(h) |> List.to_tuple(), else: rows
          [{cx + div(@cover_w - w, 2), y + 6 + @cover_h - h, w, h, {:rows, Tuple.to_list(rows) |> Enum.map(&binary_part(&1, 0, w * 4)) |> List.to_tuple()}}]

        nil ->
          c = Canvas.new(@cover_w, @cover_h, px("#8a6d4b")) |> Canvas.bevel(0, 0, @cover_w, @cover_h, :raised, "#8a6d4b")
          c = wrap(b.title, @cover_w - 16, 6) |> Enum.with_index() |> Enum.reduce(c, fn {line, j}, c -> label(c, 8, 12 + j * 18, line, @white, "#8a6d4b") end)
          [sprite(cx, y + 6, c)]
      end

    caption = Canvas.new(@cell_w, @cell_h - @cover_h - 8, px(bg))
    progress = progress(st, b.path)
    caption = if progress, do: caption |> Canvas.fill(div(@cell_w - @cover_w, 2), 2, @cover_w, 4, px(@shadow)) |> Canvas.fill(div(@cell_w - @cover_w, 2), 2, max(round(@cover_w * progress), 1), 4, px("#d08020")), else: caption
    lines = wrap(b.title, @cell_w - 12, 2)
    caption = lines |> Enum.with_index() |> Enum.reduce(caption, fn {line, j}, c -> label(c, 6, 10 + j * 16, line, fg, bg, bold: true) end)
    caption = label(caption, 6, 10 + length(lines) * 16, b.author, if(sel?, do: @white, else: @grey), bg, max_w: @cell_w - 12)
    frame_bg = Canvas.new(@cell_w, @cover_h + 8, px(bg))
    [sprite(x, y + @cover_h + 8, caption) | cover] ++ [sprite(x, y, frame_bg)]
    |> Enum.reverse()
  end

  defp progress(st, path) do
    case st.reading[path] do
      %{"page" => p, "pages" => n} when is_integer(p) and is_integer(n) and n > 1 -> p / (n - 1)
      _ -> nil
    end
  end

  @doc false
  # `text` in lines at most `w` pixels wide, at most `max` of them (the last cut short with "...").
  def wrap(text, w, max) do
    words = String.split(text)

    {lines, cur} =
      Enum.reduce(words, {[], ""}, fn word, {lines, cur} ->
        try = if cur == "", do: word, else: cur <> " " <> word
        if Canvas.text_width(try) <= w or cur == "", do: {lines, try}, else: {lines ++ [cur], word}
      end)

    lines = if cur == "", do: lines, else: lines ++ [cur]
    {keep, rest} = Enum.split(lines, max)

    case {keep, rest} do
      {[], _} -> []
      {keep, []} -> Enum.map(keep, &ellipsis(&1, w, false))
      {keep, _} -> List.update_at(keep, -1, &ellipsis(&1, w, true))
    end
  end

  defp ellipsis(line, w, more?) do
    if Canvas.text_width(line) <= w and not more? do
      line
    else
      cut = Enum.reduce_while(String.length(line)..0//-1, line, fn n, _ ->
        s = String.slice(line, 0, n) <> "..."
        if Canvas.text_width(s) <= w, do: {:halt, s}, else: {:cont, s}
      end)
      cut
    end
  end

  defp page_bg(%{book: %{reflow: true}, dark: true}), do: "#1c1c1c"
  defp page_bg(%{book: %{reflow: true}}), do: "#ffffff"
  defp page_bg(%{dark: true}), do: "#2b2b2b"
  defp page_bg(_), do: "#6e6e6e"

  # Where the page is drawn: `{x, y}`.
  defp image_at(st, img) do
    {_, ay, aw, ah} = area(st)
    {sx, sy} = st.scroll
    x = if img.w <= aw - 16, do: div(aw - img.w, 2), else: 8 - sx
    y = cond do
      img.h > ah - 16 -> ay + 8 - sy
      st.book.reflow -> ay + 12
      true -> ay + div(ah - img.h, 2)
    end

    {x, y}
  end

  defp book_frame(st) do
    b = st.book
    bar = Canvas.new(st.w, @bar, px(@face)) |> Canvas.fill(0, @bar - 1, st.w, 1, px(@shadow))
    size_buttons = if b.reflow, do: [{"A-", :smaller, []}, {"A+", :bigger, []}], else: [{"-", :smaller, []}, {"+", :bigger, []}, {"Fit width", :fit_width, []}]

    {bar, x, regions} =
      buttons(bar, 6, 5, [{"Library", :library, []}, {"Contents", :contents, [down: st.overlay == :contents]}, {"Find", :find, [down: st.overlay == :find]}, {"Go to", :goto, [down: st.overlay == :goto]}] ++ size_buttons ++ [{if(st.dark, do: "Light", else: "Dark"), :dark, []}])

    where = if b.pages > 0, do: "#{st.page + 1} / #{b.pages}  #{round(st.page * 100 / max(b.pages - 1, 1))}%", else: ""
    ww = Canvas.text_width(where)
    bar = label(bar, st.w - ww - 12, 10, where, @dark, @face)
    bar = label(bar, x + 12, 10, b.title, @dark, @face, bold: true, max_w: max(st.w - ww - x - 36, 0))

    page_sprites =
      case st.image do
        %{page: p} = img when p == st.page ->
          {ix, iy} = image_at(st, img)
          [{ix, iy, img.w, img.h, {:rows, highlighted(st, img)}}]

        _ ->
          []
      end

    {over, over_regions} = overlay(st)
    note = st.busy || st.message
    note_sprites = if note && st.overlay not in [:find, :goto], do: [sprite(0, st.h - 28, Canvas.new(st.w, 28, px(@face)) |> label(12, 6, note, @dark, @face, max_w: st.w - 24))], else: []
    {_, ay, aw, ah} = area(st)
    {px(page_bg(st)), page_sprites ++ [sprite(0, 0, bar)] ++ over ++ note_sprites, over_regions ++ regions ++ [{0, ay, aw, ah, {:page_click}}]}
  end

  defp overlay(%{overlay: :contents} = st) do
    w = min(480, st.w - 40)
    h = st.h - @bar
    c = Canvas.new(w, h, px(@white)) |> Canvas.fill(w - 1, 0, 1, h, px(@shadow))
    c = label(c, 12, 8, "Contents", @dark, @white, bold: true)
    rows = max(div(h - 40, 20), 1)
    current = current_entry(st)

    {c, regions} =
      if st.book.outline == [] do
        {label(c, 12, 36, "This book has no contents to show.", @grey, @white), []}
      else
        st.book.outline
        |> Enum.with_index()
        |> Enum.drop(st.toc_top)
        |> Enum.take(rows)
        |> Enum.reduce({c, []}, fn {{depth, title, page}, i}, {c, regions} ->
          y = 34 + (i - st.toc_top) * 20
          sel? = i == st.toc_sel
          bg = if sel?, do: @navy, else: @white
          fg = if sel?, do: @white, else: @dark
          c = if sel?, do: Canvas.fill(c, 0, y, w - 1, 20, px(@navy)), else: c
          num = "#{page + 1}"
          c = label(c, w - 12 - Canvas.text_width(num), y + 2, num, if(sel?, do: @white, else: @grey), bg)
          c = label(c, 12 + min(depth, 6) * 16, y + 2, title, fg, bg, bold: i == current, max_w: w - 60 - min(depth, 6) * 16)
          {c, [{0, @bar + y, w, 20, {:toc, i}} | regions]}
        end)
      end

    {[sprite(0, @bar, c)], regions ++ [{0, @bar, w, h, :none}]}
  end

  defp overlay(%{overlay: kind} = st) when kind in [:find, :goto] do
    c = Canvas.new(st.w, 36, px(@face)) |> Canvas.fill(0, 35, st.w, 1, px(@shadow))
    prompt = if kind == :find, do: "Find:", else: "Go to page:"
    pw = Canvas.text_width(prompt)
    c = label(c, 12, 10, prompt, @dark, @face)
    fw = if kind == :find, do: 260, else: 80
    c = Canvas.bevel(c, 20 + pw, 5, fw, 26, :sunken, @white)
    c = label(c, 28 + pw, 10, st.input <> "_", @dark, @white, max_w: fw - 16)

    note =
      st.busy || st.message ||
        if(kind == :find, do: "Return: next, Up: previous, Esc: close", else: "of #{st.book.pages}; Return to go, Esc: close")

    c = label(c, 36 + pw + fw, 10, note, @dark, @face, max_w: max(st.w - pw - fw - 48, 0))
    {[sprite(0, @bar, c)], [{0, @bar, st.w, 36, :none}]}
  end

  defp overlay(_), do: {[], []}

  # The page's matches, marked in yellow.
  defp highlighted(%{hits: {page, rects}}, %{page: page, rows: rows, scale: s} = img) when rects != [] do
    Enum.reduce(rects, rows, fn [x0, y0, x1, y1], rows ->
      xa = round(x0 * s) |> max(0) |> min(img.w)
      xb = round(x1 * s) |> max(xa) |> min(img.w)
      ya = round(y0 * s) |> max(0) |> min(img.h - 1)
      yb = round(y1 * s) |> max(ya) |> min(img.h - 1)

      Enum.reduce(ya..yb//1, rows, fn y, rows ->
        row = elem(rows, y)
        mid = for <<b, g, r, x <- binary_part(row, xa * 4, (xb - xa) * 4)>>, into: <<>>, do: <<div(b * 3 + 40 * 2, 5), div(g * 3 + 220 * 2, 5), div(r * 3 + 255 * 2, 5), x>>
        put_elem(rows, y, binary_part(row, 0, xa * 4) <> mid <> binary_part(row, xb * 4, byte_size(row) - xb * 4))
      end)
    end)
  end

  defp highlighted(_st, img), do: img.rows

  @doc """
  The rows of a `w` x `h` picture: `bg` where nothing is, and sprites
  (`{x, y, w, h, {:rows, tuple} | {:fill, pixel}}`) on it, later ones on
  top. Each row is iodata.
  """
  def compose(w, h, bg, sprites) do
    bgrow = :binary.copy(bg, w)
    sprites = Enum.filter(sprites, fn {x, y, sw, sh, _} -> sw > 0 and sh > 0 and x < w and x + sw > 0 and y < h and y + sh > 0 end)

    for y <- 0..(h - 1)//1 do
      case for({_, sy, _, sh, _} = s <- sprites, y >= sy and y < sy + sh, do: s) do
        [] -> bgrow
        on -> row(on, y, w, bgrow)
      end
    end
  end

  defp row(sprites, y, w, bgrow) do
    sprites
    |> Enum.reduce([{0, w, nil}], fn {x, _, sw, _, _} = s, segs ->
      a = max(x, 0)
      b = min(x + sw, w)
      left = for {sa, sb, src} <- segs, sa < a, do: {sa, min(sb, a), src}
      right = for {sa, sb, src} <- segs, sb > b, do: {max(sa, b), sb, src}
      left ++ [{a, b, s}] ++ right
    end)
    |> Enum.map(fn
      {a, b, _} when b <= a -> []
      {a, b, nil} -> binary_part(bgrow, a * 4, (b - a) * 4)
      {a, b, {x, sy, _, _, {:rows, rows}}} -> binary_part(elem(rows, y - sy), (a - x) * 4, (b - a) * 4)
      {a, b, {_, _, _, _, {:fill, pixel}}} -> :binary.copy(pixel, b - a)
    end)
  end
end
