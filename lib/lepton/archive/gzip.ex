defmodule Lepton.Archive.Gzip do
  @moduledoc """
  gzip files (RFC 1952), for `gzip`, `gunzip` and `zcat`: streamed in
  chunks through Erlang's zlib, so a file of any size takes little
  memory.

  Compressing writes gzip's header itself (the file's name and time, as
  GNU gzip does), raw deflate, then the CRC-32 and size. Decompressing
  takes several members one after another (`cat a.gz b.gz > c.gz`), as
  gunzip does.
  """

  @chunk 256 * 1024

  @doc """
  Compress what `read` gives (a function returning a binary or `:eof`)
  to `write` (a function of iodata). `opts`: `:level` (1-9, 6),
  `:name` and `:mtime` (unix seconds) for the header. Returns `{in_bytes,
  out_bytes}`.
  """
  def compress(read, write, opts \\ []) do
    level = opts[:level] || 6
    name = opts[:name]
    mtime = opts[:mtime] || 0
    flags = if name, do: 0x08, else: 0
    xfl = cond do
      level >= 9 -> 2
      level <= 1 -> 4
      true -> 0
    end

    header = <<0x1F, 0x8B, 8, flags, mtime::little-32, xfl, 3>> <> if(name, do: latin1(name) <> <<0>>, else: "")
    write.(header)

    z = :zlib.open()
    :ok = :zlib.deflateInit(z, level, :deflated, -15, 8, :default)

    {crc, size, out} =
      Stream.repeatedly(read)
      |> Enum.reduce_while({:erlang.crc32(<<>>), 0, byte_size(header)}, fn
        :eof, acc ->
          {:halt, acc}

        data, {crc, size, out} ->
          packed = :zlib.deflate(z, data)
          write.(packed)
          {:cont, {:erlang.crc32(crc, data), size + byte_size(data), out + IO.iodata_length(packed)}}
      end)

    last = :zlib.deflate(z, <<>>, :finish)
    :zlib.deflateEnd(z)
    :zlib.close(z)
    trailer = <<crc::little-32, rem(size, 0x1_0000_0000)::little-32>>
    write.([last, trailer])
    {size, out + IO.iodata_length(last) + 8}
  end

  # (the header's name is ISO 8859-1; other characters as ?)
  defp latin1(name), do: for(<<c::utf8 <- Path.basename(name)>>, into: "", do: if(c < 256, do: <<c>>, else: "?"))

  @doc """
  Decompress what `read` gives to `write`. `{:ok, out_bytes}`, or
  `{:error, reason}` (`:not_gzip`, `:corrupt`, `:truncated`).
  """
  def decompress(read, write) do
    first = read.()

    cond do
      first == :eof -> {:error, :not_gzip}
      not match?(<<0x1F, 0x8B, _::binary>>, first) -> {:error, :not_gzip}
      true -> inflate(first, read, write)
    end
  end

  defp inflate(first, read, write) do
    z = :zlib.open()
    # (31: gzip; :reset: the next member after each one ends)
    :ok = :zlib.inflateInit(z, 31, :reset)

    try do
      out =
        Stream.concat([first], Stream.repeatedly(read))
        |> Stream.take_while(&(&1 != :eof))
        |> Enum.reduce(0, fn data, n -> n + pump(z, data, write) end)

      # (a member cut short: zlib's inflateEnd says the stream didn't end)
      try do
        :zlib.inflateEnd(z)
        {:ok, out}
      rescue
        ErlangError -> {:error, :truncated}
      end
    rescue
      ErlangError -> {:error, :corrupt}
    after
      :zlib.close(z)
    end
  end

  defp pump(z, data, write) do
    case :zlib.safeInflate(z, data) do
      {:continue, out} -> write.(out) && IO.iodata_length(out) + pump(z, <<>>, write)
      {:finished, out} -> write.(out) && IO.iodata_length(out)
      {:need_dictionary, _, _} -> raise ErlangError, original: :data_error
    end
  end

  @doc """
  What `read` gives, decompressed when it's gzip (several members too)
  and as it is when it isn't, as a lazy stream of chunks (zgrep, zless).
  A gzip stream that's corrupt or cut short raises `ArgumentError`.
  """
  def chunks(read) do
    Stream.resource(
      fn ->
        case read.() do
          :eof -> :done
          <<0x1F, 0x8B, _::binary>> = first ->
            z = :zlib.open()
            :ok = :zlib.inflateInit(z, 31, :reset)
            {:gz, z, first}

          first ->
            {:plain, first}
        end
      end,
      fn
        :done -> {:halt, :done}
        {:plain, nil} -> {:halt, :done}
        {:plain, data} -> {[data], {:plain, (case read.() do :eof -> nil; d -> d end)}}
        {:gz, z, nil} ->
          try do
            :zlib.inflateEnd(z)
          rescue
            ErlangError -> raise ArgumentError, "unexpected end of file"
          end

          {:halt, {:closed, z}}

        {:gz, z, data} ->
          out =
            try do
              inflate_all(z, data, [])
            rescue
              ErlangError -> raise ArgumentError, "invalid compressed data--format violated"
            end

          {[IO.iodata_to_binary(out)], {:gz, z, (case read.() do :eof -> nil; d -> d end)}}
      end,
      fn
        {:gz, z, _} -> :zlib.close(z)
        {:closed, z} -> :zlib.close(z)
        _ -> :ok
      end
    )
  end

  defp inflate_all(z, data, acc) do
    case :zlib.safeInflate(z, data) do
      {:continue, out} -> inflate_all(z, <<>>, [acc, out])
      {:finished, out} -> [acc, out]
      {:need_dictionary, _, _} -> raise ErlangError, original: :data_error
    end
  end

  @doc "`chunks/1` as lines (each with its newline, the last maybe without)."
  def lines(read) do
    read
    |> chunks()
    |> Stream.transform(
      fn -> "" end,
      fn chunk, rest ->
        parts = String.split(rest <> chunk, "\n")
        {complete, [tail]} = Enum.split(parts, -1)
        {Enum.map(complete, &(&1 <> "\n")), tail}
      end,
      fn
        "" -> {[], ""}
        tail -> {[tail], ""}
      end,
      fn _ -> :ok end
    )
  end

  @doc "A function reading `file` (an opened device) in chunks, for `compress/3` and `decompress/2`."
  def reader(dev) do
    fn ->
      case IO.binread(dev, @chunk) do
        data when is_binary(data) -> data
        _ -> :eof
      end
    end
  end

  @doc """
  `gzip -l`: what a gzip file's header and trailer say:
  `{:ok, %{compressed, uncompressed, name, mtime}}` (uncompressed modulo 4 GiB,
  as gzip's trailer keeps it), or `{:error, :not_gzip}`.
  """
  def info(path) do
    with {:ok, %{size: size}} when size >= 18 <- File.stat(path),
         {:ok, f} <- :file.open(String.to_charlist(path), [:read, :raw, :binary]),
         {:ok, <<0x1F, 0x8B, 8, flags, mtime::little-32, _xfl, _os, rest::binary>>} <- :file.pread(f, 0, 4096),
         {:ok, <<_crc::little-32, isize::little-32>>} <- :file.pread(f, size - 8, 8) do
      :file.close(f)
      name = if Bitwise.band(flags, 0x08) != 0, do: rest |> skip_extra(flags) |> :binary.split(<<0>>) |> hd()
      {:ok, %{compressed: size, uncompressed: isize, name: name, mtime: mtime}}
    else
      _ -> {:error, :not_gzip}
    end
  end

  defp skip_extra(<<len::little-16, rest::binary>>, flags) when Bitwise.band(flags, 0x04) != 0, do: binary_part(rest, min(len, byte_size(rest)), byte_size(rest) - min(len, byte_size(rest)))
  defp skip_extra(rest, _flags), do: rest
end
