defmodule Lepton.GPU do
  @moduledoc """
  The GPU, for programs that draw with it.

  On a Mac with Apple silicon the Asahi kernel's GPU driver (`asahi`, a
  module loaded by hardware ID like any other) gives a *render node*,
  `/dev/dri/renderD128`: what Mesa (the `mesa` app: OpenGL, OpenGL ES and
  Vulkan, with Asahi's driver) opens to draw. Lepton opens render nodes
  to everyone at boot (`open_render_nodes/1`): a render node only draws
  into a program's own buffers, it can't show anything or read another's.

  A program that draws with the GPU (Firefox, with the `mesa` app) hands
  its frames to Photon as dma-buf descriptors (Wayland's linux-dmabuf).
  Photon composites with the CPU: it maps each frame (`read/6`) and
  copies the rows it needs. So Photon offers linux-dmabuf only with a GPU
  (`render_node/1`), and only *linear* buffers (`formats/0`): laid out
  row by row as a CPU reads them, not the GPU's own tiled layouts.
  """

  import Bitwise

  # The GPU drivers whose render nodes Photon offers to programs.
  @drivers ~w(asahi)

  # DRM fourcc: XR24 and AR24 (wl_shm's XRGB8888 and ARGB8888); the linear modifier.
  @xrgb8888 0x34325258
  @argb8888 0x34325241
  @linear 0

  # struct dma_buf_sync { __u64 flags; }: _IOW('b', 0, ...); READ, START and END.
  @dma_buf_sync 0x40086200
  @sync_read 1
  @sync_end 4

  # mmap: PROT_READ; MAP_SHARED. lseek: SEEK_END.
  @prot_read 1
  @map_shared 1
  @seek_end 2

  @doc """
  The GPU's render node: `%{path, dev, driver}` (`dev` the device number,
  as linux-dmabuf passes it), or nil without a GPU Photon offers.
  """
  def render_node(sys \\ "/sys/class/drm") do
    case File.ls(sys) do
      {:ok, names} ->
        names
        |> Enum.filter(&String.starts_with?(&1, "renderD"))
        |> Enum.sort()
        |> Enum.find_value(fn name ->
          driver = case File.read_link(Path.join([sys, name, "device/driver"])) do
            {:ok, link} -> Path.basename(link)
            _ -> nil
          end

          with true <- driver in @drivers,
               {:ok, text} <- File.read(Path.join([sys, name, "dev"])),
               [maj, min] <- text |> String.trim() |> String.split(":") do
            %{path: "/dev/dri/" <> name, dev: makedev(String.to_integer(maj), String.to_integer(min)), driver: driver}
          else
            _ -> nil
          end
        end)

      _ ->
        nil
    end
  end

  @doc "A device number from its major and minor numbers (glibc's makedev)."
  def makedev(major, minor) do
    (minor &&& 0xFF) ||| ((major &&& 0xFFF) <<< 8) ||| ((minor &&& bnot(0xFF)) <<< 12) ||| ((major &&& bnot(0xFFF)) <<< 32)
  end

  @doc "Let every user draw with the GPU: `/dev/dri/renderD*` readable and writable by all."
  def open_render_nodes(dir \\ "/dev/dri") do
    for node <- Path.wildcard(Path.join(dir, "renderD*")), do: File.chmod(node, 0o666)
    :ok
  end

  @doc "The (format, modifier) pairs Photon takes: AR24 and XR24, linear."
  def formats, do: [{@argb8888, @linear}, {@xrgb8888, @linear}]

  @doc "linux-dmabuf's format table: 16 bytes a pair (format, padding, modifier)."
  def format_table, do: for({f, m} <- formats(), into: <<>>, do: <<f::little-32, 0::32, m::little-64>>)

  @doc "A device number as linux-dmabuf's arrays carry it (a dev_t: 64 bits)."
  def dev_array(dev), do: <<dev::native-64>>

  @doc """
  Whether a one-plane buffer can be taken: `:ok`, or `{error_code, why}`
  with linux-dmabuf's error codes (invalid_format 4, invalid_dimensions 5,
  out_of_bounds 6). `size` is the dma-buf's size (`size/1`).
  """
  def check(format, modifier, w, h, offset, stride, size) do
    cond do
      {format, modifier} not in formats() -> {4, "format #{format_name(format)} with modifier #{modifier} isn't taken (AR24 and XR24, linear)"}
      w <= 0 or h <= 0 -> {5, "invalid size #{w}x#{h}"}
      stride < w * 4 -> {6, "stride #{stride} is less than a row of #{w} pixels"}
      not is_integer(size) or offset + stride * h > size -> {6, "#{w}x#{h} at offset #{offset} with stride #{stride} doesn't fit in the #{inspect(size)}-byte buffer"}
      true -> :ok
    end
  end

  defp format_name(f), do: <<f::little-32>> |> String.replace(~r/[^ -~]/, "?")

  @doc "A dma-buf's size, from its descriptor (`lseek` to the end), or nil."
  def size(fd) do
    case Lepton.FD.syscall(62, [fd, 0, @seek_end]) do
      {:ok, n} when n > 0 -> n
      _ -> nil
    end
  end

  @doc """
  Rows `y0` to `y1` of a dma-buf's frame (one plane at `offset`, rows of
  `stride` bytes, `h` rows), as a binary: mapped for reading, between the
  begin and end of a CPU read (`DMA_BUF_IOCTL_SYNC`), then unmapped.
  `{:ok, bytes}` or `{:error, reason}`. Sizes were checked when the
  buffer was made (`check/7`).
  """
  def read(fd, offset, stride, h, y0, y1) when y1 > y0 do
    len = offset + stride * h

    case Lepton.FD.mmap(len, @prot_read, @map_shared, fd, 0) do
      {:ok, addr} ->
        try do
          Lepton.FD.ioctl(fd, @dma_buf_sync, <<@sync_read::native-64>>)
          bytes = Lepton.FD.peek(addr + offset + y0 * stride, (y1 - y0) * stride)
          Lepton.FD.ioctl(fd, @dma_buf_sync, <<@sync_read ||| @sync_end::native-64>>)
          if is_binary(bytes), do: {:ok, bytes}, else: {:error, bytes}
        after
          Lepton.FD.munmap(addr, len)
        end

      error ->
        error
    end
  end

  def read(_fd, _offset, _stride, _h, _y0, _y1), do: {:ok, ""}
end
