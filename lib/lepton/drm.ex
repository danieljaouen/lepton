defmodule Lepton.DRM do
  @moduledoc """
  A display through DRM/KMS (`/dev/dri/cardN`), for Photon: one dumb
  buffer (memory the kernel shows), mapped into the VM, shown on the
  display's CRTC in the mode it has (the one the framebuffer console
  set, so nothing flickers), and told exactly which rectangles changed
  (`DRM_IOCTL_MODE_DIRTYFB`).

  Compared with writing to the framebuffer device (`/dev/fbN`, the
  kernel's emulation on top of the same driver), the display gets every
  changed rectangle of a frame at once, in one call that returns when
  the driver has sent them on (a virtual machine's virtio-gpu: to the
  host), rather than a bounding box of rows flushed by a kernel worker
  while they are still being written. A frame is never shown half
  written, and Photon can't queue frames faster than the display takes
  them.

  The structures are the kernel's (`include/uapi/drm/drm_mode.h`), built
  in a page of memory mapped for the purpose (some point at arrays), and
  the calls go through `Lepton.FD` (`ioctl_at/3`, `mmap/5`, `poke/2`,
  `peek/2`). Every access to the mapped buffer is checked against its
  size here: `Lepton.FD` checks nothing.

  The descriptor belongs to the process that opens it (Photon's); when
  it ends the kernel takes the display back and shows the console.
  """

  import Bitwise

  alias Lepton.FD

  defstruct [:file, :fd, :card, :connector, :crtc, :mode, :fb, :handle, :map, :size, :pitch, :scratch, :width, :height, :saved_crtc]

  @scratch 65536
  # mmap: PROT_READ | PROT_WRITE; MAP_SHARED, MAP_PRIVATE | MAP_ANONYMOUS
  @rw 3
  @shared 1
  @anon 0x22

  iowr = fn nr, size -> 3 <<< 30 ||| size <<< 16 ||| 0x64 <<< 8 ||| nr end

  @getresources iowr.(0xA0, 64)
  @getcrtc iowr.(0xA1, 104)
  @setcrtc iowr.(0xA2, 104)
  @getencoder iowr.(0xA6, 20)
  @getconnector iowr.(0xA7, 80)
  @addfb iowr.(0xAE, 28)
  @rmfb iowr.(0xAF, 4)
  @dirtyfb iowr.(0xB1, 24)
  @create_dumb iowr.(0xB2, 32)
  @map_dumb iowr.(0xB3, 16)
  @destroy_dumb iowr.(0xB4, 4)

  # the kernel takes at most this many rectangles in one DIRTYFB
  @max_clips 256

  @doc """
  The DRM card behind framebuffer `fb` (`/dev/fb0`): the one whose
  device is the same, if any.
  """
  def card_for(fb, sys \\ "/sys/class")

  def card_for("/dev/fb" <> _ = fb, sys) do
    with {:ok, dev} <- real(Path.join([sys, "graphics", Path.basename(fb), "device"])) do
      Path.wildcard(Path.join([sys, "drm", "card*"]))
      |> Enum.filter(&Regex.match?(~r/card\d+$/, &1))
      |> Enum.sort()
      |> Enum.find_value(fn card ->
        if real(Path.join(card, "device")) == {:ok, dev}, do: "/dev/dri/" <> Path.basename(card)
      end)
    else
      _ -> nil
    end
  end

  def card_for(_other, _sys), do: nil

  defp real(path) do
    case File.read_link(path) do
      {:ok, target} -> {:ok, Path.expand(target, Path.dirname(path))}
      error -> error
    end
  end

  @doc """
  Take over the display of `card`: its first connected connector, on
  the CRTC it uses, in its current mode (else the preferred one).
  Returns `{:ok, drm}` (with `width`, `height` and `pitch`) or
  `{:error, reason}`; on an error nothing is left open.
  """
  def open(card) do
    with true <- FD.supported?() || {:error, :unsupported},
         {:ok, file} <- :file.open(String.to_charlist(card), [:raw, :read, :write, :binary]) do
      fd = fd_number(file)

      case FD.mmap(@scratch, @rw, @anon, -1, 0) do
        {:ok, scratch} ->
          drm = %__MODULE__{file: file, fd: fd, card: card, scratch: scratch}

          case setup(drm) do
            {:ok, drm} ->
              {:ok, drm}

            {:error, _} = error ->
              cleanup(drm)
              error
          end

        error ->
          :file.close(file)
          error
      end
    end
  end

  defp fd_number(file) do
    <<fd::native-32>> = :prim_file.get_handle(file)
    fd
  end

  defp setup(drm) do
    with {:ok, conn, encoder_id, modes} <- connector(drm),
         {:ok, crtc} <- crtc(drm, encoder_id),
         {:ok, saved} <- get_crtc(drm, crtc),
         {:ok, mode} <- pick_mode(saved, modes),
         <<_::32, hd::little-16, _::64, vd::little-16, _::binary>> = mode,
         {:ok, drm} <- dumb(%{drm | connector: conn, crtc: crtc, mode: mode, width: hd, height: vd, saved_crtc: saved}),
         :ok <- clear(drm),
         {:ok, _, _} <- set_crtc(drm, drm.fb, mode) do
      {:ok, drm}
    end
  end

  # One call: `struct` at the start of the scratch page, `extra` after it
  # (the arrays it points at, which `addr` places). Returns the struct as
  # the kernel left it, and the scratch page's bytes after it.
  defp call(drm, request, struct, extra_len \\ 0) do
    :ok = FD.poke(drm.scratch, struct)

    case FD.ioctl_at(drm.fd, request, drm.scratch) do
      {:ok, _} ->
        out = FD.peek(drm.scratch, byte_size(struct) + extra_len)
        {:ok, binary_part(out, 0, byte_size(struct)), binary_part(out, byte_size(struct), extra_len)}

      error ->
        error
    end
  end

  # (arrays go at 1 KB into the scratch page, which leaves room for any structure)
  @arrays 1024

  defp connector(drm) do
    with {:ok, res, _} <- call(drm, @getresources, <<0::size(64 * 8)>>),
         <<_::binary-size(32), _fbs::little-32, ncrtc::little-32, nconn::little-32, nenc::little-32, _::binary>> = res,
         # (the arrays, in order: connectors, CRTCs, encoders; fbs: none asked for)
         a = drm.scratch + @arrays,
         req =
           <<0::64, a + nconn * 4::little-64, a::little-64, a + (nconn + ncrtc) * 4::little-64, 0::32, ncrtc::little-32, nconn::little-32, nenc::little-32,
             0::size(16 * 8)>>,
         {:ok, _, _} <- call(drm, @getresources, req) do
      ids = FD.peek(a, nconn * 4)
      conns = for <<id::little-32 <- ids>>, do: id

      Enum.find_value(conns, {:error, "no display connected"}, fn id ->
        case connector_info(drm, id) do
          {:ok, :connected, enc, modes} when modes != [] -> {:ok, id, enc, modes}
          _ -> nil
        end
      end)
    end
  end

  defp connector_info(drm, id) do
    # The first call probes the display (its modes); the second fetches them.
    probe = <<0::size(32 * 8), 0::32, 0::32, 0::32, 0::32, id::little-32, 0::size(28 * 8)>>

    with {:ok, got, _} <- call(drm, @getconnector, probe),
         <<_::binary-size(32), nmodes::little-32, _::binary>> = got,
         nmodes = min(nmodes, div(@scratch - @arrays, 68)),
         modes_at = drm.scratch + @arrays,
         req = <<0::64, modes_at::little-64, 0::64, 0::64, nmodes::little-32, 0::32, 0::32, 0::32, id::little-32, 0::size(28 * 8)>>,
         {:ok, got, _} <- call(drm, @getconnector, req) do
      <<_::binary-size(32), n::little-32, _::32, _::32, enc::little-32, _::little-32, _::little-32, _::little-32, connection::little-32, _::binary>> = got
      modes = if n <= nmodes, do: for(<<m::binary-size(68) <- FD.peek(modes_at, n * 68)>>, do: m), else: []
      {:ok, if(connection == 1, do: :connected, else: :disconnected), enc, modes}
    end
  end

  defp crtc(drm, encoder_id) do
    with {:ok, enc, _} <- call(drm, @getencoder, <<encoder_id::little-32, 0::size(16 * 8)>>),
         <<_::32, _::32, crtc::little-32, _possible::little-32, _::32>> = enc do
      if crtc != 0, do: {:ok, crtc}, else: first_crtc(drm)
    else
      _ -> first_crtc(drm)
    end
  end

  # (no encoder attached yet: the card's first CRTC)
  defp first_crtc(drm) do
    with {:ok, res, _} <- call(drm, @getresources, <<0::size(64 * 8)>>),
         <<_::binary-size(32), _::32, ncrtc::little-32, _::binary>> = res,
         true <- ncrtc > 0 || {:error, "no CRTC"},
         a = drm.scratch + @arrays,
         {:ok, _, _} <- call(drm, @getresources, <<0::64, a::little-64, 0::64, 0::64, 0::32, ncrtc::little-32, 0::32, 0::32, 0::size(16 * 8)>>) do
      <<id::little-32, _::binary>> = FD.peek(a, 4)
      {:ok, id}
    end
  end

  defp get_crtc(drm, crtc) do
    with {:ok, got, _} <- call(drm, @getcrtc, <<0::64, 0::32, crtc::little-32, 0::size(88 * 8)>>), do: {:ok, got}
  end

  # The mode the display has (the console's), else the preferred one, else the first.
  defp pick_mode(<<_::binary-size(32), 1::little-32, mode::binary-size(68)>>, _modes), do: {:ok, mode}

  defp pick_mode(_crtc, modes) do
    preferred = Enum.find(modes, fn <<_::binary-size(32), type::little-32, _::binary>> -> (type &&& 8) != 0 end)
    {:ok, preferred || hd(modes)}
  end

  # The buffer's rows are a multiple of this many pixels (64 bytes): a
  # MacBook Pro's Touch Bar (adpdrm, 60 pixels wide) shows a buffer of
  # 240-byte rows sheared, thin lines smeared into dots, and one of
  # 256-byte rows right (Asahi's tiny-dfr makes its buffer 64 wide too).
  # The display shows the mode's width of each row.
  @row_align 16

  defp dumb(drm) do
    bw = div(drm.width + @row_align - 1, @row_align) * @row_align

    with {:ok, got, _} <- call(drm, @create_dumb, <<drm.height::little-32, bw::little-32, 32::little-32, 0::32, 0::32, 0::32, 0::64>>),
         <<_::binary-size(16), handle::little-32, pitch::little-32, size::little-64>> = got,
         drm = %{drm | handle: handle, pitch: pitch, size: size},
         {:ok, got, _} <- call(drm, @addfb, <<0::32, bw::little-32, drm.height::little-32, pitch::little-32, 32::little-32, 24::little-32, handle::little-32>>),
         <<fb::little-32, _::binary>> = got,
         drm = %{drm | fb: fb},
         {:ok, got, _} <- call(drm, @map_dumb, <<handle::little-32, 0::32, 0::64>>),
         <<_::64, offset::little-64>> = got,
         {:ok, map} <- FD.mmap(size, @rw, @shared, drm.fd, offset) do
      {:ok, %{drm | map: map}}
    else
      {:error, _} = error -> error
    end
  end

  defp set_crtc(drm, fb, mode) do
    conn = drm.scratch + @arrays
    :ok = FD.poke(conn, <<drm.connector::little-32>>)
    call(drm, @setcrtc, <<conn::little-64, 1::little-32, drm.crtc::little-32, fb::little-32, 0::32, 0::32, 0::32, 1::little-32, mode::binary>>)
  end

  @doc """
  Write rows `[{x, y, pixels}]` (XRGB8888) and show them: the changed
  rectangles go to the display in one call. Rows (or parts of rows)
  outside the display are left out.
  """
  def write(%__MODULE__{} = drm, rows) do
    placed =
      for {x, y, px} <- rows, y >= 0 and y < drm.height and x < drm.width do
        {x, px} = if x < 0, do: {0, binary_part(px, -x * 4, max(byte_size(px) + x * 4, 0))}, else: {x, px}
        n = min(div(byte_size(px), 4), drm.width - x)
        px = binary_part(px, 0, n * 4)
        :ok = FD.poke(drm.map + y * drm.pitch + x * 4, px)
        {x, y, n}
      end

    dirty(drm, rects(placed))
  end

  @doc "Rows `[{x, y, n}]` as rectangles `{x, y, w, h}`: runs of rows with the same span."
  def rects(rows) do
    rows
    |> Enum.filter(fn {_, _, n} -> n > 0 end)
    |> Enum.sort_by(fn {x, y, n} -> {x, n, y} end)
    |> Enum.reduce([], fn
      {x, y, n}, [{x, y0, n, h} | rest] when y0 + h == y -> [{x, y0, n, h + 1} | rest]
      {x, y, n}, [{x, y0, n, h} | rest] when y >= y0 and y < y0 + h -> [{x, y0, n, h} | rest]
      {x, y, n}, acc -> [{x, y, n, 1} | acc]
    end)
    |> Enum.reverse()
  end

  defp dirty(_drm, []), do: :ok

  defp dirty(drm, rects) do
    rects = if length(rects) > @max_clips, do: [bounds(rects)], else: rects
    clips = for {x, y, w, h} <- rects, into: <<>>, do: <<x::little-16, y::little-16, x + w::little-16, y + h::little-16>>
    at = drm.scratch + @arrays
    :ok = FD.poke(at, clips)

    case call(drm, @dirtyfb, <<drm.fb::little-32, 0::32, 0::32, length(rects)::little-32, at::little-64>>) do
      {:ok, _, _} -> :ok
      # (a display that shows the memory itself needs no telling)
      {:error, e} when e in [:enosys, :eopnotsupp] -> :ok
      error -> error
    end
  end

  defp bounds(rects) do
    {xs, ys, x1s, y1s} =
      Enum.reduce(rects, {[], [], [], []}, fn {x, y, w, h}, {a, b, c, d} -> {[x | a], [y | b], [x + w | c], [y + h | d]} end)

    {x, y} = {Enum.min(xs), Enum.min(ys)}
    {x, y, Enum.max(x1s) - x, Enum.max(y1s) - y}
  end

  @doc "A rectangle read back: `w * h` pixels (what's outside the display is black)."
  # (whole rows, packed with no gap between them: one copy, not one a row;
  # sharing the screen reads it ten times a second)
  def read(%__MODULE__{width: w, pitch: pitch, height: dh} = drm, 0, y, w, h) when pitch == w * 4 and y >= 0 and h > 0 and y + h <= dh,
    do: FD.peek(drm.map + y * pitch, h * pitch)

  def read(%__MODULE__{} = drm, x, y, w, h) do
    black = <<0, 0, 0, 255>>

    for r <- y..(y + h - 1)//1, into: <<>> do
      if r < 0 or r >= drm.height do
        :binary.copy(black, w)
      else
        a = max(x, 0)
        b = min(x + w, drm.width)
        mid = if b > a, do: FD.peek(drm.map + r * drm.pitch + a * 4, (b - a) * 4), else: <<>>
        :binary.copy(black, max(min(a, x + w) - x, 0)) <> mid <> :binary.copy(black, max(x + w - max(b, a), 0))
      end
    end
  end

  defp clear(drm) do
    row = :binary.copy(<<0, 0, 0, 255>>, drm.width)
    for y <- 0..(drm.height - 1)//1, do: :ok = FD.poke(drm.map + y * drm.pitch, row)
    :ok
  end

  @doc """
  Give the display back: the CRTC shows what it showed before (the
  console's framebuffer), and the buffer is freed.
  """
  def close(%__MODULE__{} = drm) do
    case drm.saved_crtc do
      <<_::binary-size(16), fb::little-32, _::binary-size(12), 1::little-32, mode::binary-size(68)>> when fb != 0 -> set_crtc(drm, fb, mode)
      _ -> :ok
    end

    cleanup(drm)
  end

  defp cleanup(drm) do
    if drm.map, do: FD.munmap(drm.map, drm.size)
    if drm.fb, do: call(drm, @rmfb, <<drm.fb::little-32>>)
    if drm.handle, do: call(drm, @destroy_dumb, <<drm.handle::little-32>>)
    FD.munmap(drm.scratch, @scratch)
    :file.close(drm.file)
    :ok
  end
end
