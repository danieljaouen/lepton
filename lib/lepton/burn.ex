defmodule Lepton.Burn do
  @moduledoc """
  Writing a disk image (an ISO, or an `.img`) to a USB drive or SD card,
  as `burn` (the Desktop's Burn ISO) does it: the drive's filesystems
  unmounted and kept from being mounted again meanwhile
  (`Lepton.Media.hold/1`), the image written 4 MiB at a time, flushed,
  then read back and compared, so a drive that doesn't keep what it's
  given says so.

  Only USB drives and SD cards can be chosen, never the disk Lepton runs
  from, nor one with a filesystem the system has mounted outside
  `/media`. A regular user may write one: like `eject`, removable media
  are theirs (`dd` to `/dev/...` needs root).
  """

  alias Lepton.{Ctx, Media, Sys}

  @chunk 4 * 1024 * 1024
  @exts [".iso", ".img"]

  @doc "Is `name` a disk image `burn` offers (`.iso`, `.img`)?"
  def image?(name), do: String.downcase(Path.extname(name)) in @exts

  @doc """
  The images to offer: `.iso` and `.img` files in the home folder (and
  Downloads, Desktop, Documents, a level or two down) and on USB drives
  (`/media`), newest first: `[%{path, size, mtime}]`.
  """
  def images(ctx, roots \\ nil) do
    home = Ctx.home(ctx)
    roots = roots || [{home, 1}, {Path.join(home, "Downloads"), 2}, {Path.join(home, "Desktop"), 2}, {Path.join(home, "Documents"), 2}, {"/media", 3}]

    roots
    |> Enum.flat_map(fn {dir, depth} -> find(dir, depth) end)
    |> Enum.uniq()
    |> Enum.flat_map(fn path ->
      case File.stat(path, time: :posix) do
        {:ok, %{type: :regular, size: size, mtime: mtime}} when size > 0 -> [%{path: path, size: size, mtime: mtime}]
        _ -> []
      end
    end)
    |> Enum.sort_by(&{-&1.mtime, &1.path})
    |> Enum.take(500)
  end

  defp find(_dir, depth) when depth < 0, do: []

  defp find(dir, depth) do
    case File.ls(dir) do
      {:ok, names} ->
        Enum.flat_map(names, fn name ->
          path = Path.join(dir, name)

          cond do
            String.starts_with?(name, ".") -> []
            image?(name) -> [path]
            depth > 0 and File.dir?(path) and not symlink?(path) -> find(path, depth - 1)
            true -> []
          end
        end)

      _ ->
        []
    end
  end

  defp symlink?(path), do: match?({:ok, %{type: :symlink}}, File.lstat(path))

  @doc """
  What an image is, from its first sectors: `:hybrid` (an ISO that
  boots from a USB drive too: it has a partition table), `:cd_only` (an
  ISO without one: made for CDs, it may not boot from a USB drive),
  `:disk_image` (a whole disk's image, MBR or GPT) or `:unknown`.
  """
  def kind(path) do
    head =
      case File.open(path, [:read, :binary, :raw]) do
        {:ok, fd} ->
          data = case :file.read(fd, 36_864) do
            {:ok, d} -> d
            _ -> <<>>
          end

          File.close(fd)
          data

        _ ->
          <<>>
      end

    table = at(head, 510, 2) == <<0x55, 0xAA>> or at(head, 512, 8) == "EFI PART"
    iso = at(head, 32_769, 5) == "CD001"

    cond do
      iso and table -> :hybrid
      iso -> :cd_only
      table -> :disk_image
      true -> :unknown
    end
  end

  defp at(bin, off, len) when byte_size(bin) >= off + len, do: binary_part(bin, off, len)
  defp at(_, _, _), do: nil

  @doc """
  The USB drives and SD cards: `[%{name, path, size, model, bus, mounts,
  blocked}]`; `blocked` is why one can't be written (nil if it can).
  """
  def drives do
    devices = Media.block_devices()
    own = Media.own_disk(devices)
    mounts = Sys.mounts()

    for d <- devices, not d.partition?, d.bus in [:usb, :mmc], d.size > 0 do
      parts = for p <- devices, p.disk == d.name, do: "/dev/" <> p.name
      dirs = for m <- mounts, m.device in parts, do: m.dir
      system = Enum.find(dirs, &(not String.starts_with?(&1, "/media/")))

      blocked =
        cond do
          d.name == own -> "Lepton's own disk"
          system -> "in use by the system (#{system})"
          true -> nil
        end

      %{name: d.name, path: "/dev/" <> d.name, size: d.size, model: model(d.name, d.bus), bus: d.bus, mounts: dirs, blocked: blocked}
    end
  end

  defp model(name, bus) do
    text = fn f ->
      case File.read("/sys/block/#{name}/device/#{f}") do
        {:ok, t} -> String.trim(t)
        _ -> ""
      end
    end

    case [text.("vendor"), text.("model"), text.("name")] |> Enum.reject(&(&1 == "")) |> Enum.uniq() do
      [] -> if bus == :mmc, do: "SD card", else: "USB drive"
      parts -> Enum.join(parts, " ")
    end
  end

  @doc """
  Write image `path` to drive `drive` (from `drives/0`), then check it.
  `report` gets `{:writing | :checking, bytes_done, bytes_total}` as it
  goes. `:ok` or `{:error, message}`. The drive is held (not mounted
  again) until `release/1`.
  """
  def burn(path, drive, report \\ fn _ -> :ok end) do
    size = File.stat!(path).size

    cond do
      drive.blocked -> {:error, "#{drive.name} can't be written: #{drive.blocked}"}
      drive.size < size -> {:error, "the image (#{human(size)}) is bigger than the drive (#{human(drive.size)})"}
      true ->
        with :ok <- Media.hold(drive.name),
             :ok <- write_and_check(path, drive.path, report) do
          # (the kernel reads the new partition table: the drive shows what's on it)
          Sys.shim("blockdev", ["--rereadpt", drive.path])
          :ok
        end
    end
  end

  @doc "Let the media manager mount a drive's filesystems again."
  def release(drive), do: Media.release(drive.name)

  @doc false
  # The copy and the check, on any two paths (a drive, or files in tests).
  def write_and_check(src, dst, report) do
    total = File.stat!(src).size

    with {:ok, input} <- open(src, [:read]),
         # (read and write: a device isn't truncated, and neither is a file)
         {:ok, output} <- open(dst, [:read, :write]) do
      try do
        with :ok <- copy(input, output, 0, total, report),
             :ok <- flush(output) do
          forget_cache()
          {:ok, _} = :file.position(input, 0)
          {:ok, _} = :file.position(output, 0)
          check(input, output, 0, total, report)
        end
      after
        File.close(input)
        File.close(output)
      end
    end
  end

  defp open(path, modes) do
    case File.open(path, [:binary, :raw | modes]) do
      {:ok, fd} -> {:ok, fd}
      {:error, r} -> {:error, "can't open #{path}: #{:file.format_error(r)}"}
    end
  end

  defp copy(_input, _output, done, total, report) when done >= total do
    report.({:writing, total, total})
    :ok
  end

  defp copy(input, output, done, total, report) do
    report.({:writing, done, total})

    case :file.read(input, @chunk) do
      {:ok, data} ->
        case :file.write(output, data) do
          :ok -> copy(input, output, done + byte_size(data), total, report)
          {:error, r} -> {:error, "writing failed after #{human(done)}: #{:file.format_error(r)} (is the drive still plugged in?)"}
        end

      :eof ->
        {:error, "the image ended early (it changed while being written?)"}

      {:error, r} ->
        {:error, "reading the image failed: #{:file.format_error(r)}"}
    end
  end

  defp flush(output) do
    case :file.sync(output) do
      :ok -> :ok
      {:error, r} -> {:error, "finishing the write failed: #{:file.format_error(r)}"}
    end
  end

  # (so the check reads the drive, not what's still in memory)
  defp forget_cache do
    if Sys.native?(), do: File.write("/proc/sys/vm/drop_caches", "1")
  end

  defp check(_input, _output, done, total, report) when done >= total do
    report.({:checking, total, total})
    :ok
  end

  defp check(input, output, done, total, report) do
    report.({:checking, done, total})

    with {:ok, a} <- :file.read(input, @chunk),
         {:ok, b} <- :file.read(output, byte_size(a)) do
      if a == b do
        check(input, output, done + byte_size(a), total, report)
      else
        {:error, "the drive doesn't read back what was written (near #{human(done)}): it may be faulty"}
      end
    else
      _ -> {:error, "reading the drive back failed near #{human(done)}"}
    end
  end

  @doc "A size as people say it: `14.9 GB`, `512 MB`."
  def human(n) when n >= 1_000_000_000, do: "#{Float.round(n / 1_000_000_000, 1)} GB"
  def human(n) when n >= 1_000_000, do: "#{round(n / 1_000_000)} MB"
  def human(n) when n >= 1000, do: "#{round(n / 1000)} kB"
  def human(n), do: "#{n} bytes"
end
