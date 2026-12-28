defmodule Lepton.ReaderTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Reader
  alias Lepton.Reader.UI

  @epub_head <<"PK", 3, 4, 0::size(26)-unit(8), "mimetypeapplication/epub+zip">>

  defp keys(st, list), do: Enum.reduce(list, {st, []}, fn k, {st, fx} -> {st, more} = UI.handle(st, {:key, k, 0}); {st, fx ++ more} end)
  defp key(st, k), do: keys(st, [k]) |> elem(0)

  # A small EPUB: two chapters (the first some pages long), a table of
  # contents, a title and an author.
  defp epub(path) do
    para = String.duplicate("<p>All work and no play makes a dull reader, page after page after page.</p>\n", 60)

    files = [
      {~c"mimetype", "application/epub+zip"},
      {~c"META-INF/container.xml", ~s(<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>)},
      {~c"content.opf",
       ~s(<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Test Book</dc:title><dc:creator>A. Writer</dc:creator><dc:identifier id="id">t1</dc:identifier></metadata><manifest><item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/><item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/><item id="c2" href="c2.xhtml" media-type="application/xhtml+xml"/></manifest><spine toc="ncx"><itemref idref="c1"/><itemref idref="c2"/></spine></package>)},
      {~c"toc.ncx",
       ~s(<?xml version="1.0"?><ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><navMap><navPoint id="n1"><navLabel><text>Chapter One</text></navLabel><content src="c1.xhtml"/></navPoint><navPoint id="n2"><navLabel><text>Chapter Two</text></navLabel><content src="c2.xhtml"/></navPoint></navMap></ncx>)},
      {~c"c1.xhtml", ~s(<html xmlns="http://www.w3.org/1999/xhtml"><body><h1>Chapter One</h1>#{para}</body></html>)},
      {~c"c2.xhtml", ~s(<html xmlns="http://www.w3.org/1999/xhtml"><body><h1>Chapter Two</h1><p>The needle is here.</p></body></html>)}
    ]

    {:ok, _} = :zip.create(String.to_charlist(path), files)
    path
  end

  test "books: PDFs and EPUBs by their contents, the others by name; the library, under the home's folders" do
    home = tmp_dir("readerlib")
    w = fn rel, data -> p = Path.join(home, rel); File.mkdir_p!(Path.dirname(p)); File.write!(p, data); p end
    a = w.("books/Rust_Programming_2e.epub", @epub_head)
    b = w.("books/old/c/paper.pdf", "%PDF-1.7\n")
    c = w.("Documents/comic.cbz", "PK")
    d = w.("manual.pdf", "%PDF-1.4\n")
    w.("books/.hidden/secret.epub", @epub_head)
    w.("books/notes.txt", "hello")
    w.("Music/song.pdf", "%PDF")
    # (a link to a folder isn't followed)
    File.ln_s!(Path.join(home, "Music"), Path.join(home, "books/music"))

    assert Reader.book?(a) and Reader.book?(b) and Reader.book?(c)
    assert Reader.book?(w.("plain", "%PDF-1.5")) and Reader.book?(w.("novel", @epub_head))
    refute Reader.book?(Path.join(home, "books/notes.txt"))

    books = Reader.library(home)
    assert Enum.map(books, & &1.path) |> Enum.sort() == Enum.sort([a, b, c, d])
    assert Enum.find(books, &(&1.path == a)).title == "Rust Programming 2e"

    # Titles MuPDF read are kept while the file is the same.
    cache = %{a => %{"key" => Reader.file_key(a), "title" => "The Rust Book", "author" => "S. K."}, b => %{"key" => "old", "title" => "Stale"}}
    books = Reader.library(home, cache)
    assert %{title: "The Rust Book", author: "S. K."} = Enum.find(books, &(&1.path == a))
    assert Enum.find(books, &(&1.path == b)).title == "paper"

    # Settings and the cache are written whole, and read back.
    :ok = Reader.save_settings(home, %{"size" => 22, "books" => %{a => %{"page" => 3}}}, nil)
    assert %{"size" => 22, "books" => %{^a => %{"page" => 3}}} = Reader.load_settings(home)
    :ok = Reader.save_cache(home, cache, nil)
    assert Reader.load_cache(home) == cache
  end

  test "a cover: a page's white margins trimmed, made small enough for the library" do
    dir = tmp_dir("readercover")
    # 200 x 300, white, with a 100 x 150 red picture in the middle
    pixels = for y <- 0..299, x <- 0..199, into: <<>>, do: if(x in 50..149 and y in 75..224, do: <<200, 0, 0>>, else: <<255, 255, 255>>)
    file = Path.join(dir, "c.ppm")
    File.write!(file, ["P6\n200 300\n255\n", pixels])
    assert {200, 300, rows} = Reader.read_ppm(file)
    # (XRGB as the screen takes it: blue, green, red, nothing)
    assert binary_part(elem(rows, 150), 100 * 4, 4) == <<0, 0, 200, 0>>
    assert {w, h, small} = Reader.cover(file, 60, 60)
    assert {w, h} == {40, 60}
    assert elem(small, 30) |> binary_part(20 * 4, 4) == <<0, 0, 200, 0>>
    assert Reader.cover(Path.join(dir, "nope.ppm")) == nil
  end

  test "the library: most recently read first, typing narrows it, arrows and Return open a book" do
    books = [%{path: "/h/b.epub", title: "Beta", author: "Bo"}, %{path: "/h/a.pdf", title: "Alpha", author: "Al"}, %{path: "/h/c.epub", title: "Gamma", author: "Cy"}]
    st = UI.new(w: 800, h: 600, home: "/h", settings: %{"books" => %{"/h/c.epub" => %{"page" => 5, "pages" => 10, "read" => 100}}})
    {st, []} = UI.handle(st, {:books, books})
    assert Enum.map(st.shown, & &1.title) == ["Gamma", "Alpha", "Beta"]
    {st, []} = UI.handle(st, {:meta, "/h/b.epub", "Aardvark", "Bo"})
    assert Enum.map(st.shown, & &1.title) == ["Gamma", "Aardvark", "Alpha"]

    {st, fx} = keys(st, ["<right>", "<right>", "RET"])
    assert fx == [{:open, "/h/a.pdf"}] and st.busy =~ "Opening a.pdf"

    st = %{st | busy: nil}
    {st, []} = keys(st, ["a", "l"])
    assert st.filter == "al" and Enum.map(st.shown, & &1.title) == ["Alpha"]
    st = key(st, "DEL")
    assert st.filter == "a" and length(st.shown) == 3
    st = key(st, "ESC")
    assert st.filter == "" and length(st.shown) == 3
    assert {_, [:close]} = UI.handle(st, {:key, "C-w", 0})

    # Drawn: a row of the window's pixels each; clicking a cover opens it.
    {rows, st} = UI.frame(st)
    assert length(rows) == 600 and Enum.all?(rows, &(IO.iodata_length(&1) == 800 * 4))
    {x, y, _, _, _} = Enum.find(st.regions, &match?({_, _, _, _, {:open, 2}}, &1))
    assert {_, [{:open, "/h/a.pdf"}]} = UI.handle(st, {:click, x + 10, y + 10})
  end

  defp open_epub(st, path, pages, opts) do
    {st, []} = UI.handle(st, {:opened, path, %{"pages" => pages, "reflow" => true, "title" => "Test Book", "outline" => opts[:outline] || [], "layout" => UI.layout(st)}})
    st
  end

  test "a book (EPUB): laid out for the window, a page at a time; where you are is kept" do
    st = UI.new(w: 1000, h: 700, home: "/h", settings: %{"size" => 20, "books" => %{"/h/b.epub" => %{"page" => 50, "pages" => 100}}})
    # Opened where it was left, though laid out to 200 pages now.
    st = open_epub(st, "/h/b.epub", 200, outline: [[0, "One", 0], [1, "Part", 40], [0, "Two", 120]])
    assert st.screen == :book and st.page == 100 and st.book.outline == [{0, "One", 0}, {1, "Part", 40}, {0, "Two", 120}]
    assert %{page: 100, scale: 2, key: key} = UI.wanted(st)
    # (20 pixels' text, lines at most 34 of it: 680 pixels, 340 points)
    assert UI.layout(st) == %{w: 340, h: div(700 - 36 - 24, 2), em: 10.0}

    st = key(st, "<right>")
    assert st.page == 101 and st.reading["/h/b.epub"]["page"] == 101 and st.unsaved
    st = st |> key("SPC") |> key("<left>") |> key("<left>")
    assert st.page == 100
    assert key(st, "<end>").page == 199 and key(st, "<home>").page == 0

    # Bigger text: laid out again before a page is drawn, then the same place.
    st = key(st, "+")
    assert st.size == 22 and UI.wanted(st) == nil
    {st, []} = UI.handle(st, {:laid_out, 240, UI.layout(st)})
    assert st.page == 120
    assert %{page: 120} = UI.wanted(st)
    refute UI.wanted(st).key == key

    # Contents: the entry of the page shown; Return goes to one.
    st = key(st, "t")
    assert st.overlay == :contents and st.toc_sel == 2
    st = st |> key("<up>") |> key("RET")
    assert st.overlay == nil and st.page == 40

    # Go to page 7; dark pages.
    st = Enum.reduce(["g", "7", "RET"], st, &key(&2, &1))
    assert st.page == 6
    st = key(st, "d")
    assert st.dark and UI.wanted(st).dark

    # Find: the next page with the words, from this one.
    {st, fx} = keys(st, ["/", "n", "e", "e", "d", "l", "e", "RET"])
    assert fx == [{:find, "needle", 6, 1}] and st.busy =~ "Searching"
    {st, []} = UI.handle(st, {:found, 150, [[10.0, 20.0, 60.0, 30.0]]})
    assert st.page == 150 and st.hits == {150, [[10.0, 20.0, 60.0, 30.0]]} and st.busy == nil
    # (shown on this page: n looks from the next)
    # (Esc: the bar and the marks gone; n looks again from the page shown)
    {st, fx} = keys(st, ["ESC", "n"])
    assert fx == [{:find, "needle", 150, 1}] and st.overlay == nil
    st = %{st | query: "needle", hits: {150, []}, busy: nil}
    {_st, fx} = keys(st, ["n"])
    assert fx == [{:find, "needle", 151, 1}]

    # The page drawn, and clicked: on a link, or the right of the page for the next.
    rows = List.duplicate(:binary.copy(<<255, 255, 255, 0>>, 600), 400) |> List.to_tuple()
    {st, []} = UI.handle(%{st | busy: nil, hits: nil}, {:rendered, %{page: 150, key: UI.wanted(st).key, w: 600, h: 400, rows: rows, links: [[0, 0, 100, 20, 3]], scale: 2}})
    {frame, st} = UI.frame(st)
    assert length(frame) == 700
    x0 = div(1000 - 600, 2)
    assert {%{page: 3}, []} = UI.handle(st, {:click, x0 + 50, 36 + 12 + 10})
    assert {%{page: 151}, []} = UI.handle(st, {:click, 900, 300})
    assert {%{page: 149}, []} = UI.handle(st, {:click, 100, 300})

    # Esc: the library, and Tab back to the book.
    st = key(st, "ESC")
    assert st.screen == :library
    assert key(st, "TAB").screen == :book
    assert UI.settings(st)["dark"] == true
  end

  test "a PDF: its pages as big as fit, bigger with +; a page taller than the window scrolls, then turns" do
    st = UI.new(w: 800, h: 600, home: "/h")
    {st, []} = UI.handle(st, {:opened, "/h/a.pdf", %{"pages" => 3, "reflow" => false, "size" => [600, 800]}})
    fit = min((800 - 16) / 600, (600 - 36 - 16) / 800)
    assert_in_delta UI.wanted(st).scale, fit, 0.001
    st = key(st, "+")
    assert_in_delta UI.wanted(st).scale, fit * 1.25, 0.001
    assert st.reading["/h/a.pdf"]["zoom"] == 1.25

    # Drawn 1000 pixels high, in a 564-pixel area: Space scrolls, then turns the page.
    rows = List.duplicate(:binary.copy(<<0, 0, 0, 0>>, 700), 1000) |> List.to_tuple()
    {st, []} = UI.handle(st, {:rendered, %{page: 0, key: UI.wanted(st).key, w: 700, h: 1000, rows: rows, links: [], scale: 1.0}})
    st = key(st, "SPC")
    assert st.page == 0 and elem(st.scroll, 1) == 1000 - (600 - 36 - 16)
    st = key(st, "<up>")
    assert elem(st.scroll, 1) == 1000 - (600 - 36 - 16) - 64
    st = st |> key("<down>") |> key("SPC")
    assert st.page == 1 and st.scroll == {0, 0}
    # Back up from page 1: page 0, at its bottom.
    st = key(st, "DEL")
    assert st.page == 0
    assert key(%{st | zoom: 1.0}, "w").zoom > 1.0
  end

  test "Readium LCP: books and licenses are recognised, and the Reader says why it can't open them" do
    dir = tmp_dir("lcp")
    lic = fn extra ->
      JSON.encode!(Map.merge(%{
        "id" => "6d0c6d58", "provider" => "https://www.example-library.org",
        "encryption" => %{"profile" => "http://readium.org/lcp/profile-1.0", "content_key" => %{}, "user_key" => %{"text_hint" => "your library card"}},
        "links" => [%{"rel" => "hint", "href" => "https://example-library.org/hint"}, %{"rel" => "publication", "href" => "https://example-library.org/books/42.epub", "type" => "application/epub+zip", "title" => "The Lent Book"}]
      }, extra))
    end

    # an EPUB with its license inside
    book = epub(Path.join(dir, "plain.epub"))
    {:ok, files} = :zip.extract(String.to_charlist(book), [:memory])
    lcp_book = Path.join(dir, "lent.epub")
    {:ok, _} = :zip.create(String.to_charlist(lcp_book), files ++ [{~c"META-INF/license.lcpl", lic.(%{})}])
    assert Reader.book?(lcp_book)
    assert Reader.lcp(lcp_book) == %{kind: :book, provider: "example-library.org", publication: "https://example-library.org/books/42.epub", title: "The Lent Book"}
    # an LCP PDF (.lcpdf): the license at the top
    lcpdf = Path.join(dir, "paper.lcpdf")
    {:ok, _} = :zip.create(String.to_charlist(lcpdf), [{~c"manifest.json", "{}"}, {~c"license.lcpl", lic.(%{"provider" => "https://shop.example.com/"})}, {~c"paper.pdf", "%PDF-1.7"}])
    assert Reader.book?(lcpdf)
    assert %{kind: :book, provider: "shop.example.com"} = Reader.lcp(lcpdf)
    # a license alone, as a library lends it (any name)
    lcpl = Path.join(dir, "loan.lcpl")
    File.write!(lcpl, lic.(%{}))
    File.write!(Path.join(dir, "loan.json"), "\n  " <> lic.(%{}))
    assert Reader.book?(lcpl)
    assert %{kind: :license, title: "The Lent Book"} = Reader.lcp(lcpl)
    assert %{kind: :license} = Reader.lcp(Path.join(dir, "loan.json"))

    # Not LCP: a plain EPUB, a PDF, other JSON, a zip, nothing much.
    File.write!(Path.join(dir, "a.pdf"), "%PDF-1.7\n" <> :crypto.strong_rand_bytes(300))
    File.write!(Path.join(dir, "other.json"), ~s({"links": [{"rel": "publication", "href": "x"}]}))
    File.write!(Path.join(dir, "bin"), <<0xFF, 0xFE, 0, 1, 2>> <> :crypto.strong_rand_bytes(200))
    File.write!(Path.join(dir, "empty.lcpl"), "")
    {:ok, _} = :zip.create(String.to_charlist(Path.join(dir, "z.zip")), [{~c"a.txt", "hi"}])
    for f <- ~w(plain.epub a.pdf other.json bin empty.lcpl z.zip missing.epub), do: assert(Reader.lcp(Path.join(dir, f)) == nil, f)

    assert Reader.lcp_reason(Reader.lcp(lcp_book)) ==
             "it's protected with Readium LCP from example-library.org, which Lepton can't open. Read it in Thorium Reader, or the app of the shop or library it came from."
    assert Reader.lcp_reason(Reader.lcp(lcpl), link: true) =~
             ~s{it's a Readium LCP license from example-library.org, not the book ("The Lent Book" downloads from https://example-library.org/books/42.epub): "The Lent Book" is protected with LCP}
    refute Reader.lcp_reason(Reader.lcp(lcpl)) =~ "downloads from"

    # The window: a note, not MuPDF's error.
    st = UI.handle(UI.new(w: 800, h: 600, home: "/h"), {:open_failed, lcp_book, Reader.lcp_reason(Reader.lcp(lcp_book))}) |> elem(0)
    assert st.message =~ "Can't open lent.epub: it's protected with Readium LCP"

    # `reader` and `open`: why, for each; the exit status says some didn't open.
    {:ok, err} = StringIO.open("")
    assert {"", 1} = sh("reader lent.epub loan.lcpl", cwd: dir, stderr: err)
    out = StringIO.flush(err)
    assert out =~ "reader: can't open lent.epub: it's protected with Readium LCP from example-library.org"
    assert out =~ "reader: can't open loan.lcpl: it's a Readium LCP license from example-library.org, not the book (\"The Lent Book\" downloads from https://example-library.org/books/42.epub)"
    assert {"", 1} = sh("open paper.lcpdf", cwd: dir, stderr: err)
    assert StringIO.flush(err) =~ ~r"reader: can't open \S*paper.lcpdf: it's protected with Readium LCP from shop.example.com"
  end

  test "compose: sprites on a background, later ones on top" do
    red = <<0, 0, 255, 0>>
    blue = <<255, 0, 0, 0>>
    rows = UI.compose(6, 3, <<0, 0, 0, 0>>, [{1, 0, 4, 2, {:fill, red}}, {3, 1, 5, 5, {:rows, List.to_tuple(List.duplicate(:binary.copy(blue, 5), 5))}}])
    assert Enum.map(rows, &IO.iodata_to_binary/1) == [
             <<0::32>> <> :binary.copy(red, 4) <> <<0::32>>,
             <<0::32>> <> :binary.copy(red, 2) <> :binary.copy(blue, 3),
             :binary.copy(<<0::32>>, 3) <> :binary.copy(blue, 3)
           ]
  end

  test "with MuPDF: a book opened, laid out, drawn, searched; its title, author and cover read" do
    if Reader.installed?() do
      dir = tmp_dir("readermu")
      book = epub(Path.join(dir, "test.epub"))
      {:ok, port} = Reader.Engine.start(nil, dir)
      ask = fn req ->
        Reader.Engine.ask(port, req)
        receive do
          {^port, {:data, {:eol, _}}} = msg -> {:answer, a} = Reader.Engine.message(msg, port); a
        after
          20_000 -> flunk("MuPDF didn't answer #{inspect(req)}")
        end
      end

      a = ask.(%{op: "open", path: book, w: 200, h: 300, em: 10})
      assert %{"reflow" => true, "pages" => pages, "title" => "Test Book", "author" => "A. Writer", "outline" => [[0, "Chapter One", 0], [0, "Chapter Two", two]]} = a
      assert pages > 3 and two > 0
      page = Path.join(dir, "p.ppm")
      assert %{"w" => 400, "h" => 600} = ask.(%{op: "render", page: 0, scale: 2, dark: false, out: page})
      assert {400, 600, _} = Reader.read_ppm(page)
      assert %{"page" => ^two, "hits" => [[_, _, _, _]]} = ask.(%{op: "find", text: "needle", from: 0, dir: 1})
      assert %{"page" => -1} = ask.(%{op: "find", text: "needle", from: two - 1, dir: -1})
      assert %{"pages" => more} = ask.(%{op: "layout", w: 150, h: 200, em: 10})
      assert more > pages
      assert %{"error" => _} = ask.(%{op: "render", page: 10_000, scale: 1, out: page})
      cover = Path.join(dir, "cover.ppm")
      assert %{"title" => "Test Book", "author" => "A. Writer", "path" => ^book} = ask.(%{op: "meta", path: book, cover: cover, w: 120})
      assert {_, _, _} = Reader.cover(cover)
      Reader.Engine.stop(port)
    end
  end

  test "the window: the library of the home's books; a book opened with Return (with MuPDF)" do
    alias Lepton.Photon
    dir = "/tmp/lpr-#{System.unique_integer([:positive])}"
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf(dir) end)
    out = Photon.Output.file(Path.join(dir, "fb"), 900, 700)
    {:ok, ph} = Photon.start(output: out, socket: Path.join(dir, "wayland-0"), wm: "classic")
    on_exit(fn -> if Process.alive?(ph), do: Photon.stop(ph) end)
    home = tmp_dir("readerwin")
    File.mkdir_p!(Path.join(home, "books"))
    epub(Path.join(home, "books/my_test_book.epub"))

    {:ok, win} = Reader.Window.start(env: %{"XDG_RUNTIME_DIR" => dir, "WAYLAND_DISPLAY" => "wayland-0", "HOME" => home}, size: {800, 600})
    assert eventually(fn -> match?([%{app_id: "lepton.reader", title: "Reader"}], Photon.info(ph).windows) end)
    assert eventually(fn -> Reader.Window.ui(win).loaded end)
    assert [%{path: path}] = Reader.Window.ui(win).books
    assert path == Path.join(home, "books/my_test_book.epub")

    Photon.input(ph, {:key, 28, true})
    Photon.input(ph, {:key, 28, false})

    if Reader.installed?() do
      # Its title read; opened, and its first page drawn.
      assert eventually(fn -> match?(%{screen: :book, image: %{page: 0}}, Reader.Window.ui(win)) end)
      assert Reader.Window.ui(win).book.title == "Test Book"
      assert eventually(fn -> match?([%{title: "Test Book - Reader"}], Photon.info(ph).windows) end)
      Photon.input(ph, {:key, 106, true})
      Photon.input(ph, {:key, 106, false})
      assert eventually(fn -> match?(%{page: 1, image: %{page: 1}}, Reader.Window.ui(win)) end)
      # Closed: where it was is kept.
      GenServer.stop(win)
      assert %{"books" => %{^path => %{"page" => 1}}} = Reader.load_settings(home)
    else
      assert eventually(fn -> (Reader.Window.ui(win).message || "") =~ "MuPDF isn't installed" end)
    end
  end

  defp eventually(fun, tries \\ 100) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(100); eventually(fun, tries - 1)
    end
  end
end
