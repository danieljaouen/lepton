defmodule Lepton.Reader do
  @moduledoc """
  The Reader: books (EPUB) and PDFs in a window on the desktop
  (`Lepton.Reader.Window`, `Lepton.Reader.UI`). MuPDF lays them out and
  draws them (`Lepton.Reader.Engine`): the `mupdf` app, installed on
  demand.

  The library is the books under your home: in `~/books`, `~/Books`,
  `~/Documents`, `~/Downloads` and `~/Desktop` (and their folders), and
  in your home itself. Their titles, authors and covers are kept in
  `~/.cache/lepton/reader`; where you are in each book, the text size and
  dark pages in `~/.config/lepton/reader.json`.
  """

  alias Lepton.Apps

  @app "mupdf"
  # (.lcpdf and .lcpl: Readium LCP's PDFs and licenses, which only say why they can't be opened: `lcp/1`)
  @formats ~w(.epub .pdf .cbz .fb2 .xps .lcpdf .lcpl)
  @folders ~w(books Books Documents Downloads Desktop)

  def app, do: @app

  @doc "The kinds of files it opens (their extensions)."
  def formats, do: @formats

  # (`config :lepton, mupdf_prefix: DIR`: an unpacked copy elsewhere, for development)
  defp prefix, do: Application.get_env(:lepton, :mupdf_prefix) || Apps.dir(@app)

  def installed?, do: if(Application.get_env(:lepton, :mupdf_prefix), do: File.exists?(program()), else: Apps.installed?(@app))
  def program, do: Path.join(prefix(), "usr/bin/mutool")

  @doc "The environment MuPDF runs with: its libraries."
  def env(base) do
    p = prefix()
    Map.put(base, "LD_LIBRARY_PATH", Enum.map_join(["usr/lib", "lib"], ":", &Path.join(p, &1)))
  end

  @doc """
  Whether the Reader opens `path`: a PDF or an EPUB by its contents (an
  EPUB is a zip whose first member says so), the other kinds by their
  extension.
  """
  def book?(path, head \\ nil) do
    head = head || read_head(path)

    cond do
      match?("%PDF" <> _, head) -> true
      epub?(head) -> true
      true -> String.downcase(Path.extname(path)) in @formats
    end
  end

  defp read_head(path) do
    case File.open(path, [:read, :binary], &:file.read(&1, 128)) do
      {:ok, {:ok, data}} -> data
      _ -> ""
    end
  end

  defp epub?(<<"PK", 3, 4, _::binary-size(26), rest::binary>>), do: String.contains?(binary_part(rest, 0, min(byte_size(rest), 60)), "application/epub+zip")
  defp epub?(_), do: false

  # -- Readium LCP ------------------------------------------------------------------------------

  @doc """
  Whether `path` is protected with Readium LCP, the DRM of many shops and
  libraries, which Lepton can't open (only readers EDRLab certifies get
  its keys): `%{kind: :book | :license, provider: host, publication:
  url, title: title}` (each but `kind` may be nil), or nil.

  A book (an EPUB, or an LCP PDF, `.lcpdf`) carries its license inside,
  `META-INF/license.lcpl` (or `license.lcpl`); a license alone (`.lcpl`,
  what a library lends) is the JSON that says where the book downloads
  from.
  """
  def lcp(path) do
    case String.trim_leading(read_head(path), "\uFEFF") |> String.trim_leading() do
      "PK" <> _ -> with({:ok, json} <- zip_license(path), do: license(json, :book), else: (_ -> nil))
      # (a license is a few kilobytes)
      "{" <> _ -> with({:ok, %{size: size}} when size < 1_000_000 <- File.stat(path), {:ok, json} <- File.read(path), do: license(json, :license), else: (_ -> nil))
      _ -> nil
    end
  end

  defp zip_license(path) do
    case :zip.extract(String.to_charlist(path), [:memory, {:file_list, [~c"META-INF/license.lcpl", ~c"license.lcpl"]}]) do
      {:ok, [{_, json} | _]} -> {:ok, json}
      _ -> :none
    end
  end

  defp license(json, kind) do
    case JSON.decode(json) do
      {:ok, %{} = l} ->
        profile = get_in(l, ["encryption", "profile"])

        if kind == :book or (is_binary(profile) and profile =~ "readium.org/lcp") do
          links = if is_list(l["links"]), do: l["links"], else: []
          pub = Enum.find(links, &(is_map(&1) and (&1["rel"] == "publication" or (is_list(&1["rel"]) and "publication" in &1["rel"]))))
          %{kind: kind, provider: host(l["provider"]), publication: pub && string(pub["href"]), title: pub && string(pub["title"])}
        end

      # (a book's license that isn't JSON: still LCP)
      _ -> if kind == :book, do: %{kind: :book, provider: nil, publication: nil, title: nil}
    end
  end

  defp host(url) when is_binary(url), do: (URI.parse(url).host || url) |> String.replace_prefix("www.", "")
  defp host(_), do: nil

  defp string(s) when is_binary(s) and s != "", do: s
  defp string(_), do: nil

  @doc """
  Why the Reader can't open an LCP book or license (`lcp/1`): a sentence
  after "Can't open NAME: ". With `link: true`, a license's says where its
  book downloads from.
  """
  def lcp_reason(lcp, opts \\ [])

  def lcp_reason(%{kind: :book} = l, _opts),
    do: "it's protected with Readium LCP#{from(l)}, which Lepton can't open. Read it in Thorium Reader, or the app of the shop or library it came from."

  def lcp_reason(%{kind: :license} = l, opts) do
    book = if l.title, do: "\"#{l.title}\"", else: "the book"
    where = if opts[:link] && l.publication, do: " (#{book} downloads from #{l.publication})", else: ""

    "it's a Readium LCP license#{from(l)}, not the book#{where}: #{book} is protected with LCP, which Lepton can't open. " <>
      "Open the license in Thorium Reader, or the app of the shop or library it came from."
  end

  defp from(%{provider: nil}), do: ""
  defp from(%{provider: p}), do: " from #{p}"

  # -- the library ------------------------------------------------------------------------------

  @doc """
  The books under `home`: `[%{path, title, author}]`, by path. Titles and
  authors come from `cache` (`load_cache/1`) when the file hasn't
  changed since, else from the file's name until MuPDF has read it.
  Hidden folders and links to folders are left out.
  """
  def library(home, cache \\ %{}) do
    top = for name <- ls(home), file?(Path.join(home, name)), book_file?(name), do: Path.join(home, name)
    deep = for f <- @folders, dir = Path.join(home, f), dir?(dir), path <- walk(dir, 6), do: path

    (top ++ deep)
    |> Enum.uniq()
    |> Enum.take(5000)
    |> Enum.map(&entry(&1, cache))
  end

  defp entry(path, cache) do
    case cache[path] do
      %{"key" => key, "title" => t} = c when t != "" -> if(key == file_key(path), do: %{path: path, title: t, author: c["author"] || ""}, else: named(path))
      _ -> named(path)
    end
  end

  defp named(path), do: %{path: path, title: title_from_name(path), author: ""}

  @doc "A title from a file's name: `Rust_Programming_Language_2e.epub` is \"Rust Programming Language 2e\"."
  def title_from_name(path) do
    path |> Path.basename() |> Path.rootname() |> String.replace(~r/[_]+/, " ") |> String.replace(~r/\s+/, " ") |> String.trim()
  end

  @doc "What tells whether a file changed: its size and when it was written."
  def file_key(path) do
    case File.stat(path, time: :posix) do
      {:ok, %{size: size, mtime: mtime}} -> "#{size}-#{mtime}"
      _ -> nil
    end
  end

  defp walk(dir, 0), do: for(name <- ls(dir), book_file?(name), file?(Path.join(dir, name)), do: Path.join(dir, name))

  defp walk(dir, depth) do
    for name <- ls(dir), not String.starts_with?(name, "."), path = Path.join(dir, name), reduce: [] do
      acc ->
        cond do
          dir?(path) -> acc ++ walk(path, depth - 1)
          book_file?(name) and file?(path) -> acc ++ [path]
          true -> acc
        end
    end
  end

  defp ls(dir) do
    case File.ls(dir) do
      {:ok, names} -> Enum.sort(names)
      _ -> []
    end
  end

  defp book_file?(name), do: not String.starts_with?(name, ".") and String.downcase(Path.extname(name)) in @formats
  # (not through links to folders: they may go anywhere, or round in a circle)
  defp dir?(path), do: match?({:ok, %{type: :directory}}, File.lstat(path))
  defp file?(path), do: match?({:ok, %{type: :regular}}, File.stat(path))

  # -- what is kept ------------------------------------------------------------------------------

  def cache_dir(home), do: Path.join(home, ".cache/lepton/reader")
  def settings_file(home), do: Path.join(home, ".config/lepton/reader.json")

  @doc "Where a book's cover is kept (a PPM image MuPDF draws)."
  def cover_file(home, path), do: Path.join([cache_dir(home), "covers", Base.encode16(:crypto.hash(:sha256, path), case: :lower) |> binary_part(0, 24)]) <> ".ppm"

  @doc "The titles and authors read so far: `%{path => %{\"key\", \"title\", \"author\"}}`."
  def load_cache(home), do: read_json(Path.join(cache_dir(home), "books.json"))

  def save_cache(home, cache, user), do: write_json(Path.join(cache_dir(home), "books.json"), cache, user)

  @doc """
  The settings: `%{"size" => text size (pixels), "dark" => bool, "books"
  => %{path => %{"page", "pages", "read" (when, Unix time), "zoom"}}}`.
  """
  def load_settings(home), do: read_json(settings_file(home))

  def save_settings(home, settings, user), do: write_json(settings_file(home), settings, user)

  defp read_json(path) do
    with {:ok, text} <- File.read(path), {:ok, %{} = map} <- JSON.decode(text) do
      map
    else
      _ -> %{}
    end
  end

  # Written whole and renamed into place; the file, and the folders made
  # for it, are the user's.
  defp write_json(path, map, user) do
    Lepton.Users.own_new(%Lepton.Ctx{user: user}, Path.dirname(path), fn -> File.mkdir_p(Path.dirname(path)) end)
    tmp = path <> ".new"

    with :ok <- File.write(tmp, JSON.encode!(map)) do
      give(tmp, user)
      File.rename(tmp, path)
    end
  end

  @doc "Make `path` (a file Lepton wrote for `user`) theirs."
  def give(path, user) do
    case Lepton.Users.get(user || "root") do
      %Lepton.Users{uid: uid, gid: gid} when uid != 0 -> Lepton.Users.lchown(path, uid, gid)
      _ -> :ok
    end
  end

  @doc """
  A book's cover for the library, from the first page MuPDF drew: its
  white margins trimmed (a cover picture on a page of its own), made
  small enough for a `w` x `h` box. `{w, h, rows}`, or nil.
  """
  def cover(file, w \\ 120, h \\ 170) do
    with {iw, ih, rows} <- read_ppm(file) do
      {x0, y0, cw, ch} = trim(iw, ih, rows)
      f = min(min(w / cw, h / ch), 1.0)
      shrink(rows, x0, y0, cw, ch, max(round(cw * f), 1), max(round(ch * f), 1))
    end
  end

  # The part that isn't white margin: `{x, y, w, h}` (all of it, if what's
  # left is a sliver: a page of text, not a picture).
  defp trim(w, h, rows) do
    inked = fn row -> for(<<b, g, r, _ <- row>>, reduce: {nil, nil, 0}, do: ({a, z, i} -> if(b < 236 or g < 236 or r < 236, do: {a || i, i, i + 1}, else: {a, z, i + 1}))) end
    spans = rows |> Tuple.to_list() |> Enum.map(inked)
    ys = for {{a, _, _}, y} <- Enum.with_index(spans), a != nil, do: y

    case ys do
      [] ->
        {0, 0, w, h}

      _ ->
        x0 = spans |> Enum.map(&elem(&1, 0)) |> Enum.reject(&is_nil/1) |> Enum.min()
        x1 = spans |> Enum.map(&elem(&1, 1)) |> Enum.reject(&is_nil/1) |> Enum.max()
        {y0, y1} = {List.first(ys), List.last(ys)}
        if (x1 - x0 + 1) * (y1 - y0 + 1) < w * h / 20, do: {0, 0, w, h}, else: {x0, y0, x1 - x0 + 1, y1 - y0 + 1}
    end
  end

  # A part of an image made `nw` x `nh`: each pixel the average of those it covers.
  defp shrink(rows, x0, y0, cw, ch, nw, nh) do
    out =
      for j <- 0..(nh - 1) do
        ya = y0 + div(j * ch, nh)
        yb = max(y0 + div((j + 1) * ch, nh), ya + 1)
        src = for y <- ya..(yb - 1), do: elem(rows, y)

        for i <- 0..(nw - 1), into: <<>> do
          xa = x0 + div(i * cw, nw)
          xb = max(x0 + div((i + 1) * cw, nw), xa + 1)
          {b, g, r, n} =
            for row <- src, <<pb, pg, pr, _ <- binary_part(row, xa * 4, (xb - xa) * 4)>>, reduce: {0, 0, 0, 0} do
              {b, g, r, n} -> {b + pb, g + pg, r + pr, n + 1}
            end

          <<div(b, n), div(g, n), div(r, n), 0>>
        end
      end

    {nw, nh, List.to_tuple(out)}
  end

  @doc """
  An image MuPDF wrote (binary PPM, `P6`): `{w, h, rows}`, each row XRGB
  pixels as the screen takes them; nil if it isn't one.
  """
  def read_ppm(path) do
    with {:ok, data} <- File.read(path), {:ok, w, h, pixels} <- ppm(data) do
      stride = w * 3
      rows = for <<row::binary-size(^stride) <- pixels>>, do: for(<<r, g, b <- row>>, into: <<>>, do: <<b, g, r, 0>>)
      {w, h, List.to_tuple(rows)}
    else
      _ -> nil
    end
  end

  defp ppm(data) do
    case Regex.run(~r/\AP6\s+(\d+)\s+(\d+)\s+(\d+)\s/, data, return: :index) do
      [{0, len}, {a, al}, {b, bl}, _] ->
        w = String.to_integer(binary_part(data, a, al))
        h = String.to_integer(binary_part(data, b, bl))
        pixels = binary_part(data, len, byte_size(data) - len)
        if byte_size(pixels) >= w * h * 3, do: {:ok, w, h, binary_part(pixels, 0, w * h * 3)}, else: :error

      _ ->
        :error
    end
  end
end
