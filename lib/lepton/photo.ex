defmodule Lepton.Photo do
  @moduledoc """
  Photo: pictures in a window on the desktop (`Lepton.Photo.Window`,
  showing `Lepton.Photo.UI`), and what the QR codes in them say, with
  links to click.

  ImageMagick (the `imagemagick` app) decodes: PNG, JPEG, GIF (moving
  ones too), WebP, HEIC and AVIF, TIFF, BMP, ICO, SVG, JPEG XL, JPEG 2000
  and others. It runs as the user, with limits on its memory and time,
  reads the file on its standard input, and is told the format
  (`kind/2`, from the file's contents), so that a file can't have it
  guess another, or name one of its own. What comes back is pixels, BGRA,
  as Photon draws them. `view/5` scales the part shown; `Lepton.QR`
  reads the codes, and `describe/1` says what one is for.
  """

  alias Lepton.{Ctx, ImageMagick, Users}

  @exts ~w(.png .apng .jpg .jpeg .jpe .jfif .gif .webp .heic .heif .avif .tif .tiff .bmp .ico .cur .svg .jxl .jp2 .j2k .qoi .ppm .pgm .pbm .pnm)

  # The most pixels kept of a picture (24 million: 96 MB; a bigger one is
  # made smaller), of all a moving one's frames, and frames.
  @most 24_000_000
  @most_moving 40_000_000
  @frames 400

  @limits ~w(-limit memory 1GiB -limit map 1GiB -limit disk 1GiB -limit width 60KP -limit height 60KP -limit time 60)

  def installed?, do: ImageMagick.installed?()

  # -- which files -----------------------------------------------------------------------------------

  @doc "Is `path` named as a picture?"
  def named?(path), do: String.downcase(Path.extname(path)) in @exts

  @doc "Is this a picture, by its first bytes (`head`)? (An SVG is text, and a PPM nearly: by the name too.)"
  def picture?(path, head), do: kind(path, head) != nil

  @doc "ImageMagick's name for the format of a file, from its first bytes; nil for one that isn't a picture Photo knows."
  def kind(path, head)
  def kind(_, <<0x89, "PNG\r\n", 0x1A, "\n", _::binary>>), do: "png"
  def kind(_, <<0xFF, 0xD8, 0xFF, _::binary>>), do: "jpeg"
  def kind(_, <<"GIF8", v, "a", _::binary>>) when v in [?7, ?9], do: "gif"
  def kind(_, <<"RIFF", _::binary-size(4), "WEBP", _::binary>>), do: "webp"
  def kind(_, <<"BM", _::32, 0::32, _::binary>>), do: "bmp"
  def kind(_, <<0, 0, 1, 0, n, _::binary>>) when n > 0, do: "ico"
  def kind(_, <<0, 0, 2, 0, n, _::binary>>) when n > 0, do: "cur"
  def kind(_, <<"II", 42, 0, _::binary>>), do: "tiff"
  def kind(_, <<"MM", 0, 42, _::binary>>), do: "tiff"
  def kind(_, <<_::32, "ftyp", brand::binary-size(4), _::binary>>) when brand in ~w(avif avis), do: "avif"
  def kind(_, <<_::32, "ftyp", brand::binary-size(4), _::binary>>) when brand in ~w(heic heix heim heis hevc hevx mif1 msf1), do: "heic"
  def kind(_, <<0xFF, 0x0A, _::binary>>), do: "jxl"
  def kind(_, <<12::32, "JXL ", _::binary>>), do: "jxl"
  def kind(_, <<12::32, "jP  ", _::binary>>), do: "jp2"
  def kind(_, <<0xFF, 0x4F, 0xFF, 0x51, _::binary>>), do: "j2k"
  def kind(_, <<"qoif", _::binary>>), do: "qoi"

  def kind(path, head) do
    ext = String.downcase(Path.extname(path))

    cond do
      ext == ".svg" and head =~ ~r/<svg[\s>]/ -> "svg"
      ext in ~w(.ppm .pgm .pbm .pnm) and head =~ ~r/\AP[1-6]\s/ -> "pnm"
      true -> nil
    end
  end

  @doc """
  What `user` finds in `dir`: `{:ok, folders, pictures}` (paths, by name,
  numbers in them by their value: `IMG_9` before `IMG_10`), without the
  hidden ones, or `{:error, why}`.
  """
  def list(dir, user) do
    with :ok <- readable(dir, user), {:ok, names} <- File.ls(dir) do
      paths = names |> Enum.reject(&(String.starts_with?(&1, ".") or not String.valid?(&1))) |> Enum.sort_by(&order/1) |> Enum.map(&Path.join(dir, &1))
      {folders, files} = Enum.split_with(paths, &File.dir?/1)
      {:ok, folders, Enum.filter(files, &(named?(&1) and File.regular?(&1)))}
    else
      {:error, :enoent} -> {:error, "there's no such folder"}
      _ -> {:error, "you can't look into it"}
    end
  end

  defp order(name) do
    parts = Regex.scan(~r/\d+|\D+/u, String.downcase(name)) |> Enum.map(fn [p] -> case Integer.parse(p) do
      {n, ""} -> {0, n, p}
      _ -> {1, p, p}
    end end)
    {parts, name}
  end

  defp readable(path, user), do: if(Users.check_read(%Ctx{user: user}, path) == :ok, do: :ok, else: {:error, :eacces})

  # -- decoding ---------------------------------------------------------------------------------------

  @doc """
  Decode `path` as `opts[:user]`, turned `opts[:turn]` quarters to the
  right: `{:ok, image}` or `{:error, why}`. An image: `:path`, `:kind`,
  its own size (`:ow`, `:oh`), the size it's kept at (`:w`, `:h`), its
  `:frames` (BGRA each, one unless it moves) and their `:delays` (ms).
  A thumbnail: `thumb: {w, h}`, the first frame, at most that big.
  """
  def load(path, opts \\ []) do
    with {:ok, kind} <- sniff(path, opts[:user]),
         {:ok, frames} <- frames(path, kind, opts),
         {:ok, out} <- magick(path, args(kind, frames, opts), opts),
         [first, pixels] <- :binary.split(out, "\n"),
         [ow, oh, w, h | _] <- first |> String.split() |> Enum.map(&String.to_integer/1),
         size = w * h * 4,
         n when n > 0 <- div(byte_size(pixels), max(size, 1)) do
      {ow, oh} = if kind == "svg", do: {w, h}, else: {ow, oh}
      delays = if n > 1, do: frames |> Enum.take(n) |> Enum.map(&delay(kind, elem(&1, 2))), else: [0]
      {:ok, %{path: path, kind: kind, ow: ow, oh: oh, w: w, h: h, frames: for(i <- 0..(n - 1), do: binary_part(pixels, i * size, size)) |> List.to_tuple(), delays: List.to_tuple(delays)}}
    else
      {:error, why} -> {:error, why}
      _ -> {:error, "it's damaged, or of a kind ImageMagick can't read"}
    end
  rescue
    ArgumentError -> {:error, "it's damaged, or of a kind ImageMagick can't read"}
  end

  defp sniff(path, user) do
    with :ok <- readable(path, user),
         {:ok, {:ok, head}} <- File.open(path, [:read, :binary], &:file.read(&1, 8192)) do
      case kind(path, head) do
        nil -> {:error, "it isn't a picture Photo can show"}
        kind -> {:ok, kind}
      end
    else
      {:error, :eacces} -> {:error, "you can't read it"}
      {:error, :enoent} -> {:error, "it's no longer there"}
      _ -> {:error, "it's empty"}
    end
  end

  # The pictures in the file: `[{w, h, delay}]` (a GIF's frames, an icon's sizes).
  defp frames(path, kind, opts) do
    with {:ok, out} <- magick(path, ["identify" | @limits] ++ ["-ping", "-format", "%w %h %T\\n", "#{kind}:-"], opts) do
      case for(line <- String.split(out, "\n", trim: true), [w, h, t | _] <- [String.split(line)], do: {String.to_integer(w), String.to_integer(h), String.to_integer(t)}) do
        [] -> {:error, "it's damaged, or of a kind ImageMagick can't read"}
        frames -> {:ok, frames}
      end
    end
  end

  # (a GIF's delays are in hundredths of a second; one of 0 or 1, as a
  # browser has it, is a tenth)
  defp delay("gif", t), do: if(t < 2, do: 100, else: t * 10)
  defp delay(_, t), do: if(t < 11, do: 100, else: t)

  @doc false
  def args(kind, frames, opts) do
    {w, h, _} = hd(frames)
    n = min(length(frames), @frames)
    moving = kind in ~w(gif webp) and n > 1 and opts[:thumb] == nil
    # (an icon holds the same picture in several sizes: the biggest)
    biggest = if kind in ~w(ico cur), do: frames |> Enum.with_index() |> Enum.max_by(fn {{w, h, _}, _} -> w * h end) |> elem(1), else: 0
    {tw, th} = opts[:thumb] || {1600, 1200}

    read =
      cond do
        # (a drawing, at a size that fills the window; magick's own is 96 dots an inch)
        kind == "svg" -> ["-background", "white", "-density", "#{max(min(round(96 * min(tw / max(w, 1), th / max(h, 1))), 9600), 8)}", "svg:-"]
        kind == "jpeg" and opts[:thumb] != nil -> ["-define", "jpeg:size=#{2 * tw}x#{2 * th}", "jpeg:-"]
        moving -> ["#{kind}:-[0-#{n - 1}]", "-coalesce"]
        true -> ["#{kind}:-[#{biggest}]"]
      end

    turn = case Integer.mod(opts[:turn] || 0, 4) do
      0 -> []
      t -> ["-rotate", "#{t * 90}"]
    end

    size = if opts[:thumb], do: "#{tw}x#{th}>", else: "#{if(moving, do: min(div(@most_moving, n), @most), else: @most)}@>"

    @limits ++ read ++ ["-auto-orient"] ++ turn ++ ["-print", "%w %h ", "-resize", size] ++
      ["-background", "white", "-alpha", "remove", "-colorspace", "sRGB", "-depth", "8", "-print", "%w %h\\n", "BGRA:-"]
  end

  # ImageMagick as the user, `path` its standard input: what it wrote. (Any
  # trouble: what it did write decides.)
  defp magick(path, args, opts) do
    user = Users.get(opts[:user] || "root") || Users.get("root")
    home = (user && user.home) || "/"
    env = ImageMagick.env(%Ctx{user: opts[:user], env: %{"HOME" => home, "PATH" => "/bin"}, cwd: "/"}) |> Map.put("LEPTON_PHOTO", path)
    sh = if File.exists?("/bin/sh"), do: "/bin/sh", else: System.find_executable("sh")
    {exe, argv} = Lepton.RunAs.command(user, sh, ["-c", ~S'exec "$0" "$@" <"$LEPTON_PHOTO" 2>/dev/null', ImageMagick.program() | args])
    port = Port.open({:spawn_executable, exe}, [:binary, :exit_status, :use_stdio, args: argv, cd: "/", env: for({k, v} <- env, is_binary(v), do: {String.to_charlist(k), String.to_charlist(v)})])
    # (stopped with this process: the next picture was asked for)
    Lepton.Sys.guard(port)
    collect(port, [])
  end

  defp collect(port, acc) do
    receive do
      {^port, {:data, data}} -> collect(port, [acc | data])
      {^port, {:exit_status, _}} -> {:ok, IO.iodata_to_binary(acc)}
      # (the window wants another picture: its program ends with this process)
      :stop -> exit(:killed)
    after
      70_000 -> {:error, "it took too long to read"}
    end
  end

  # -- the part shown ------------------------------------------------------------------------------------

  @doc """
  The part of a picture a window shows: `pixels` (`w` x `h`, BGRA) drawn at
  `scale`, the `vw` x `vh` pixels of that from `{x, y}`: its rows, a tuple.
  Made smaller, each pixel is the mean of those it stands for; made
  bigger, they are squares.
  """
  def view(pixels, {w, h}, scale, {x, y}, {vw, vh}) when vw > 0 and vh > 0 do
    f = 1 / scale
    n = if scale >= 1, do: 1, else: min(ceil(f - 0.001), 4)
    # The places looked at, across and down, for the pixel `i` of the view.
    at = fn i, max -> for(k <- 0..(n - 1), do: ((i + (k + 0.5) / n) * f) |> trunc() |> min(max - 1)) end
    across = if scale == 1, do: :same, else: for(i <- x..(x + vw - 1), do: Enum.map(at.(i, w), &(&1 * 4)))
    step = max(div(vh, 2 * System.schedulers_online()), 8)

    y..(y + vh - 1)//step
    |> Task.async_stream(
      fn from ->
        {rows, _} =
          Enum.map_reduce(from..min(from + step - 1, y + vh - 1), nil, fn i, last ->
            case at.(i, h) do
              # (made bigger: the same row again)
              ^last -> {:again, last}
              ys -> {view_row(for(j <- ys, do: binary_part(pixels, j * w * 4, w * 4)), across, x, vw, n), ys}
            end
          end)

        {rows, _} = Enum.map_reduce(rows, nil, fn :again, row -> {row, row}; row, _ -> {row, row} end)
        rows
      end,
      timeout: :infinity
    )
    |> Enum.flat_map(fn {:ok, rows} -> rows end)
    |> List.to_tuple()
  end

  defp view_row([row], :same, x, vw, _), do: binary_part(row, x * 4, vw * 4)
  defp view_row([row], across, _, _, 1), do: for([o] <- across, into: <<>>, do: (<<_::binary-size(^o), p::32, _::binary>> = row; <<p::32>>))

  defp view_row(rows, across, _, _, n) do
    for os <- across, into: <<>> do
      {b, g, r} = Enum.reduce(rows, {0, 0, 0}, &add(&1, os, &2))
      <<div(b, n * n), div(g, n * n), div(r, n * n), 255>>
    end
  end

  defp add(_, [], sum), do: sum

  defp add(row, [o | os], {b, g, r}) do
    <<_::binary-size(^o), b1, g1, r1, _::binary>> = row
    add(row, os, {b + b1, g + g1, r + r1})
  end

  # -- QR codes ------------------------------------------------------------------------------------------------

  @doc "The QR codes in an image (`load/2`): each with what it's for (`describe/1`) and its `:corners`."
  def codes(%{frames: frames, w: w, h: h}) do
    for c <- Lepton.QR.find(elem(frames, 0), w, h), do: c.text |> describe() |> Map.put(:corners, c.corners)
  end

  @doc """
  What a code's text is for: `%{kind, text, copy}`, `kind` `:link` (with the
  `:url` to open, and the `:host` it goes to), `:wifi` (with `:network`
  and `:password`) or `:text`. `copy` is what Copy gives. Only web
  addresses (http, https) are links.
  """
  def describe(text) do
    trimmed = String.trim(text)

    cond do
      link = link(trimmed) -> Map.merge(%{kind: :link, text: trimmed, copy: link.url}, link)
      wifi = wifi(trimmed) -> Map.merge(%{kind: :wifi, text: trimmed, copy: wifi.password || wifi.network}, wifi)
      true -> %{kind: :text, text: text, copy: text}
    end
  end

  defp link(text) do
    url =
      cond do
        text =~ ~r/^https?:\/\//i -> text
        # (bookmarks, as older phones wrote them)
        m = Regex.run(~r/^URLTO:[^:]*:(https?:\/\/.+)$/is, text) -> Enum.at(m, 1)
        m = Regex.run(~r/^MEBKM:.*?URL:(https?\\?:(?:\\.|[^;\\])+);/is, text) -> m |> Enum.at(1) |> unescape()
        text =~ ~r/^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}(:\d+)?([\/?#]\S*)?$/i -> "https://" <> text
        true -> nil
      end

    # (nothing hidden in it: no spaces, control characters or marks that turn text around)
    with true <- url != nil and not (url =~ ~r/[\p{C}\s]/u),
         {:ok, %URI{host: host}} when is_binary(host) and host != "" <- url |> URI.encode(&(&1 < 128 and &1 not in ~c"<>\"{}|\\^`")) |> URI.new() do
      %{url: url, host: URI.decode(host) |> String.downcase()}
    else
      _ -> nil
    end
  end

  # WIFI:T:WPA;S:the network;P:its password;;
  defp wifi("WIFI:" <> rest) do
    fields = for [_, k, v] <- Regex.scan(~r/([A-Z]):((?:\\.|[^;\\])*);/s, rest), into: %{}, do: {k, unescape(v)}
    if fields["S"] not in [nil, ""], do: %{network: fields["S"], password: if(fields["P"] != "", do: fields["P"])}
  end

  defp wifi(_), do: nil

  defp unescape(v), do: String.replace(v, ~r/\\(.)/s, "\\1")

  @doc "`text` for showing: what can't be seen (control characters, marks that turn text around) as `·`."
  def visible(text), do: text |> String.replace(~r/\r\n|[\r\n\t]/, " ") |> String.replace(~r/\p{C}/u, "·")
end
