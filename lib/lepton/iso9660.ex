defmodule Lepton.ISO9660 do
  @moduledoc """
  Reading files from an ISO 9660 image without the kernel's driver.

  The Asahi kernel (Macs with Apple silicon) has no ISO 9660 support, so
  there `lepton-install` can't mount the USB drive Lepton started from.
  This reads the drive (or an image file) itself: the primary volume
  descriptor, then directories down to a file, with the Rock Ridge names
  (`NM`) Lepton's ISOs carry (`LeptonBuild.ISO9660`), and ISO names
  (`VMLINUZ.;1`) when there are none.

  Every function takes `read`, a function `read.(offset, length)`
  returning the image's bytes there (`reader/1` makes one from a file or
  a device).
  """

  import Bitwise

  @sector 2048

  @doc "A `read` function over `path` (a device or an image file), and how to close it."
  def reader(path) do
    case :file.open(path, [:read, :raw, :binary]) do
      {:ok, fd} ->
        read = fn offset, len ->
          case :file.pread(fd, offset, len) do
            {:ok, data} -> data
            _ -> ""
          end
        end

        {:ok, read, fn -> :file.close(fd) end}

      error ->
        error
    end
  end

  @doc "Whether the image has an ISO 9660 volume (its primary volume descriptor)."
  def iso?(read), do: match?(<<1, "CD001", _::binary>>, read.(16 * @sector, 6))

  @doc "Where file `path` is: `{:ok, offset, size}`, or `:error`."
  def locate(read, path) do
    with <<1, "CD001", _::binary-150, root::binary-34, _::binary>> <- read.(16 * @sector, @sector),
         {:ok, entry} <- record(root) do
      path |> String.split("/", trim: true) |> walk(read, entry)
    else
      _ -> :error
    end
  end

  defp walk([], _read, %{dir?: false} = e), do: {:ok, e.lba * @sector, e.size}
  defp walk([], _read, _dir), do: :error

  defp walk([name | rest], read, %{dir?: true} = dir) do
    entries = entries(read, dir)
    found = Enum.find(entries, &(&1.name == name)) || Enum.find(entries, &(String.downcase(&1.name) == String.downcase(name)))
    if found, do: walk(rest, read, found), else: :error
  end

  defp walk(_, _, _), do: :error

  @doc "A directory's entries (`.` and `..` left out): `%{name, lba, size, dir?}`."
  def entries(read, %{lba: lba, size: size}) do
    data = read.(lba * @sector, size)
    for sector <- chunks(data), e <- records(sector), e.name not in [<<0>>, <<1>>], do: e
  end

  defp chunks(<<s::binary-size(@sector), rest::binary>>), do: [s | chunks(rest)]
  defp chunks(<<>>), do: []
  defp chunks(last), do: [last]

  # Records never cross a sector; a zero length ends the sector's.
  defp records(<<len, _::binary>> = data) when len >= 34 and byte_size(data) >= len do
    <<rec::binary-size(^len), rest::binary>> = data

    case record(rec) do
      {:ok, e} -> [e | records(rest)]
      :error -> []
    end
  end

  defp records(_), do: []

  defp record(<<len, _ext, lba::little-32, _::32, size::little-32, _::32, _date::binary-7, flags, _unit, _gap, _seq::32, nlen, rest::binary>>)
       when len >= 34 do
    case rest do
      <<id::binary-size(^nlen), _::binary>> ->
        pad = if rem(nlen, 2) == 0, do: 1, else: 0
        su_start = nlen + pad
        su = if byte_size(rest) > su_start, do: binary_part(rest, su_start, byte_size(rest) - su_start), else: ""
        {:ok, %{name: rock_ridge_name(su) || iso_name(id), lba: lba, size: size, dir?: (flags &&& 2) != 0}}

      _ ->
        :error
    end
  end

  defp record(_), do: :error

  # The ISO name: "VMLINUZ.;1" -> "vmlinuz" (Rock Ridge's NM is preferred).
  defp iso_name(id) when id in [<<0>>, <<1>>], do: id
  defp iso_name(id), do: id |> String.replace(~r/;\d+$/, "") |> String.trim_trailing(".") |> String.downcase()

  # SUSP entries: two letters, a length, a version, then data. NM's data is
  # its flags byte and the name (CONTINUE, 1, joins the next NM).
  defp rock_ridge_name(su), do: nm(su, nil)

  defp nm(<<"NM", len, _v, flags, rest::binary>>, acc) when len >= 5 and byte_size(rest) >= len - 5 do
    <<part::binary-size(^len - 5), more::binary>> = rest
    acc = (acc || "") <> part
    if (flags &&& 1) != 0, do: nm(more, acc), else: acc
  end

  defp nm(<<_::binary-2, len, _::binary>> = su, acc) when len >= 4 and byte_size(su) >= len do
    nm(binary_part(su, len, byte_size(su) - len), acc)
  end

  defp nm(_, acc), do: acc

  @doc "Copy file `path` from the image to `dest`, a megabyte at a time. `:ok` or `{:error, reason}`."
  def extract(read, path, dest) do
    case locate(read, path) do
      {:ok, offset, size} ->
        File.mkdir_p!(Path.dirname(dest))

        File.open(dest, [:write, :raw, :binary], fn out ->
          copy(read, out, offset, size)
        end)
        |> case do
          {:ok, :ok} -> :ok
          {:ok, error} -> error
          error -> error
        end

      :error ->
        {:error, "#{path}: not on the image"}
    end
  end

  defp copy(_read, _out, _offset, 0), do: :ok

  defp copy(read, out, offset, left) do
    chunk = read.(offset, min(left, 1_048_576))

    with false <- chunk == "",
         :ok <- :file.write(out, chunk) do
      copy(read, out, offset + byte_size(chunk), left - byte_size(chunk))
    else
      true -> {:error, :eof}
      error -> error
    end
  end
end
