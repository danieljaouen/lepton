defmodule Lepton.Photon.Output do
  @moduledoc """
  Where Photon's pixels go: a display, or a plain file of the same layout
  (tests, and running on a development machine).

  A display is named by its framebuffer device (`/dev/fb0`, which
  virtio-gpu and the other DRM drivers provide). When it has a DRM card
  behind it, `open/2` drives that instead (`Lepton.DRM`: KMS, a dumb
  buffer, and the changed rectangles sent at once); otherwise (a plain
  framebuffer such as efifb, or KMS refused) rows go to the framebuffer
  device.

  Pixels are XRGB8888, little-endian (bytes B, G, R, X), which is both the
  framebuffer's usual format and `wl_shm`'s. A 16-bit framebuffer (RGB565:
  USB display adapters, whose drivers pick 16 bits to save bandwidth)
  gets its rows converted as they are written. Rows are written with
  `pwrite`, so no `mmap` is needed.
  """

  import Bitwise

  alias Lepton.DRM

  # scale: display pixels per desktop pixel, in percent (`photon display scale`)
  defstruct [:file, :path, :width, :height, :stride, :drm, bpp: 32, scale: 100]

  @doc """
  Describe the framebuffer device. Like `file/3`, this only checks it can
  be opened: raw files belong to the process that opens them, so Photon
  calls `open/1` itself.
  """
  def framebuffer(dev \\ "/dev/fb0") do
    sys = Path.join("/sys/class/graphics", Path.basename(dev))

    with {:ok, size} <- File.read(Path.join(sys, "virtual_size")),
         {:ok, bpp} <- File.read(Path.join(sys, "bits_per_pixel")),
         {:ok, stride} <- File.read(Path.join(sys, "stride")),
         [w, h] <- size |> String.trim() |> String.split(",") |> Enum.map(&String.to_integer/1),
         {bpp, _} when bpp in [16, 32] <- {String.to_integer(String.trim(bpp)), bpp},
         {:ok, file} <- :file.open(String.to_charlist(dev), [:raw, :binary, :read, :write]) do
      :file.close(file)
      {:ok, %__MODULE__{path: dev, width: w, height: h, stride: String.to_integer(String.trim(stride)), bpp: bpp}}
    else
      {bpp, _} when is_integer(bpp) -> {:error, "#{dev} is #{bpp} bits per pixel; Photon needs 32 or 16"}
      {:error, :enoent} -> {:error, "no framebuffer (#{dev}): the VM needs a display (virtio-gpu or ramfb)"}
      {:error, reason} -> {:error, "#{dev}: #{inspect(reason)}"}
      _ -> {:error, "#{dev}: unexpected framebuffer description in #{sys}"}
    end
  end

  @doc """
  The framebuffer devices for the desktop, `/dev/fb0` first: the VM's
  display, a second virtual display, or a USB display adapter (`udl`,
  `gud`). Not a MacBook Pro's Touch Bar, which the Asahi kernel makes a
  display too (`adpdrm`): a strip of keys, not a place for windows (left
  out by its driver, and anything under 120 pixels across or high).
  """
  def framebuffers(sys \\ "/sys/class/graphics") do
    Path.wildcard(Path.join(sys, "fb*"))
    |> Enum.map(&Path.basename/1)
    |> Enum.flat_map(fn "fb" <> n -> case Integer.parse(n) do
        {i, ""} -> [{i, "/dev/fb#{i}"}]
        _ -> []
      end end)
    |> Enum.sort()
    |> Enum.map(&elem(&1, 1))
    |> Enum.reject(&touch_bar?(&1, sys))
  end

  @doc "The display the desktop starts on: the first of `framebuffers/1` (else `/dev/fb0`)."
  def primary(sys \\ "/sys/class/graphics"), do: List.first(framebuffers(sys)) || "/dev/fb0"

  @strip 120

  defp touch_bar?(dev, sys) do
    size =
      case File.read(Path.join([sys, Path.basename(dev), "virtual_size"])) do
        {:ok, text} -> text |> String.trim() |> String.split(",") |> Enum.map(&Integer.parse/1)
        _ -> nil
      end

    driver(dev, sys) in ["adp", "adpdrm"] or match?([{w, _}, {h, _}] when w < @strip or h < @strip, size)
  end

  @doc """
  Switch a framebuffer's display on. The kernel sets a DRM device's mode
  for its framebuffer when the framebuffer's settings are applied, which
  the text console does for `/dev/fb0` only. Writing the current depth
  back through sysfs applies them for another display.
  """
  def activate(%__MODULE__{path: "/dev/fb" <> _ = dev, bpp: bpp}) do
    File.write(Path.join(["/sys/class/graphics", Path.basename(dev), "bits_per_pixel"]), to_string(bpp))
    :ok
  end

  def activate(_out), do: :ok

  @doc "Which driver a framebuffer belongs to (`virtio_gpu`, `udl`, `gud`, ...), if the kernel says."
  def driver(dev, graphics \\ "/sys/class/graphics") do
    sys = Path.join(graphics, Path.basename(dev))

    case File.read(Path.join(sys, "name")) do
      {:ok, name} -> name |> String.trim() |> String.replace_suffix("drmfb", "") |> String.replace_suffix("fb", "")
      _ -> nil
    end
  end

  @doc """
  Which display this is, for remembering its scale (`Lepton.Photon.Scales`):
  the device, and the monitor's own identity (its EDID's maker, model and
  serial number) when it gives one, as `fb1-1234abcd00000000`.
  """
  def id(%__MODULE__{path: path}, sys \\ "/sys/class") do
    with <<_::binary-8, maker_model_serial::binary-8, _::binary>> <- Enum.find_value(connectors(path, sys), &edid/1) do
      Path.basename(path) <> "-" <> Base.encode16(maker_model_serial, case: :lower)
    else
      _ -> Path.basename(path)
    end
  end

  # The display's connectors (`/sys/class/drm/card1-HDMI-A-1`), when it has a DRM card.
  defp connectors(path, sys) do
    case DRM.card_for(path, sys) do
      "/dev/dri/" <> card -> Enum.sort(Path.wildcard(Path.join([sys, "drm", card <> "-*"])))
      nil -> []
    end
  end

  @doc """
  Is a monitor plugged into the display `path` (`/dev/fb1`)? An adapter
  keeps its framebuffer when its monitor is unplugged; the kernel says so
  on its connector. A display that can't tell counts as plugged in.
  """
  def connected?(path, sys \\ "/sys/class") do
    case connectors(path, sys) do
      [] -> true
      dirs -> Enum.any?(dirs, &(read_line(Path.join(&1, "status")) != "disconnected"))
    end
  end

  @doc "What to call the monitor on display `path`: `Built-in`, the name it gives itself (`DELL U2720Q`), or nil."
  def monitor_name(path, sys \\ "/sys/class") do
    dirs = connectors(path, sys) |> Enum.reject(&(read_line(Path.join(&1, "status")) == "disconnected"))

    if Enum.any?(dirs, &(Path.basename(&1) =~ ~r/^card\d+-(eDP|LVDS|DSI)-/)),
      do: "Built-in",
      else: Enum.find_value(dirs, &edid_name(edid(&1)))
  end

  # (the EDID's four descriptors, 18 bytes each; type 0xFC is the name, ended by a newline)
  defp edid_name(<<_::binary-54, descriptors::binary-72, _::binary>>) do
    names = for <<d::binary-18 <- descriptors>>, <<0, 0, 0, 0xFC, 0, text::binary-13>> <- [d], do: text

    with [text | _] <- names,
         # (a monitor says what it likes: only plain characters go to a terminal)
         name when name != "" <- for(<<c <- hd(String.split(text, "\n"))>>, c in 0x20..0x7E, into: "", do: <<c>>) |> String.trim() do
      name
    else
      _ -> nil
    end
  end

  defp edid_name(_), do: nil

  defp read_line(file) do
    case File.read(file) do
      {:ok, text} -> String.trim(text)
      _ -> nil
    end
  end

  defp edid(connector) do
    case File.read(Path.join(connector, "edid")) do
      {:ok, <<_::binary-16, _::binary>> = edid} -> edid
      _ -> nil
    end
  end

  @doc "A file-backed output of `width` x `height` pixels (`bpp`: 32 or 16)."
  def file(path, width, height, bpp \\ 32) do
    File.write!(path, :binary.copy(<<0>>, width * height * div(bpp, 8)))
    %__MODULE__{path: path, width: width, height: height, stride: width * div(bpp, 8), bpp: bpp}
  end

  @doc """
  Open the output for writing, in the calling process: through DRM when
  the display has a card (`kms: false` keeps to the framebuffer device).
  The size is the display mode's, which may differ from the framebuffer's.
  """
  def open(%__MODULE__{path: path} = out, opts \\ []) do
    with true <- Keyword.get(opts, :kms, true),
         card when is_binary(card) <- DRM.card_for(path),
         {:ok, drm} <- DRM.open(card) do
      %{out | drm: drm, file: nil, width: drm.width, height: drm.height, stride: drm.pitch, bpp: 32}
    else
      _ ->
        {:ok, file} = :file.open(String.to_charlist(path), [:raw, :binary, :read, :write])
        %{out | file: file}
    end
  end

  @doc "How rows reach the output: `:kms`, `:fbdev` (a framebuffer device) or `:file`."
  def via(%__MODULE__{drm: %DRM{}}), do: :kms
  def via(%__MODULE__{path: "/dev/fb" <> _}), do: :fbdev
  def via(_out), do: :file

  @doc "Write rows: `[{x, y, pixels}]`."
  def write(%__MODULE__{drm: %DRM{} = drm}, rows), do: DRM.write(drm, rows)

  def write(%__MODULE__{file: f, stride: stride, bpp: 16}, rows) do
    :file.pwrite(f, for({x, y, px} <- rows, do: {y * stride + x * 2, to_rgb565(px)}))
  end

  def write(%__MODULE__{file: f, stride: stride}, rows) do
    :file.pwrite(f, for({x, y, px} <- rows, do: {y * stride + x * 4, px}))
  end

  @doc "XRGB8888 pixels as RGB565."
  def to_rgb565(px), do: for(<<b, g, r, _ <- px>>, into: <<>>, do: <<(r >>> 3 <<< 11 ||| g >>> 2 <<< 5 ||| b >>> 3)::little-16>>)

  @doc "RGB565 pixels as XRGB8888 (each channel's top bits repeated into the bottom)."
  def from_rgb565(px) do
    for <<v::little-16 <- px>>, into: <<>> do
      {r, g, b} = {v >>> 11, v >>> 5 &&& 0x3F, v &&& 0x1F}
      <<b <<< 3 ||| b >>> 2, g <<< 2 ||| g >>> 4, r <<< 3 ||| r >>> 2, 255>>
    end
  end

  @doc "Read a rectangle back as one binary of `w * h` pixels (opening the output if this process hasn't)."
  def read(%__MODULE__{drm: %DRM{} = drm}, x, y, w, h), do: DRM.read(drm, x, y, w, h)

  def read(%__MODULE__{file: nil} = out, x, y, w, h) do
    out = open(out, kms: false)

    try do
      read(out, x, y, w, h)
    after
      close(out)
    end
  end

  def read(%__MODULE__{file: f, stride: stride, bpp: bpp}, x, y, w, h) do
    size = div(bpp, 8)
    {:ok, rows} = :file.pread(f, for(r <- y..(y + h - 1)//1, do: {r * stride + x * size, w * size}))
    data = IO.iodata_to_binary(rows)
    if bpp == 16, do: from_rgb565(data), else: data
  end

  def close(%__MODULE__{drm: %DRM{} = drm}), do: DRM.close(drm)
  def close(%__MODULE__{file: f}), do: :file.close(f)

  @doc "Fill the output with black."
  def clear(%__MODULE__{width: w, height: h} = out) do
    row = :binary.copy(<<0, 0, 0, 255>>, w)
    write(out, for(y <- 0..(h - 1)//1, do: {0, y, row}))
  end

  @doc """
  Turn the kernel's text console on the framebuffer off (`false`) or back
  on (`true`): unbinding fbcon stops it drawing over Photon; binding it
  again redraws the console as it was.
  """
  def text_console(on?) do
    for dir <- Path.wildcard("/sys/class/vtconsole/vtcon*"),
        String.contains?(File.read!(Path.join(dir, "name")), "frame buffer") do
      File.write(Path.join(dir, "bind"), if(on?, do: "1", else: "0"))
    end

    :ok
  end

  @doc "Encode `w` x `h` XRGB pixels as a PNG."
  def png(pixels, w, h) do
    rows = for <<row::binary-size(^w * 4) <- pixels>>, do: [0 | for(<<b, g, r, _ <- row>>, do: <<r, g, b>>)]
    z = :zlib.compress(IO.iodata_to_binary(rows))
    IO.iodata_to_binary([<<0x89, "PNG\r\n", 0x1A, "\n">>, chunk("IHDR", <<w::32, h::32, 8, 2, 0, 0, 0>>), chunk("IDAT", z), chunk("IEND", "")])
  end

  defp chunk(type, data), do: [<<byte_size(data)::32>>, type, data, <<:erlang.crc32([type, data])::32>>]
end
