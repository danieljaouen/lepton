defmodule Lepton.Persist.Convert do
  @moduledoc """
  Encrypting an installed Lepton's data partition where it is
  (`data encrypt`), keeping everything on it.

  `data encrypt` only schedules it: it makes the disk's key, wraps it
  with the account's password and a recovery key (`Lepton.Persist.Crypt`),
  and leaves that header in `/var/lib/lepton/encrypt-pending`. At the
  next start, before anything uses the partition (`Lepton.Persist.mount/0`),
  every console asks for the disk password; then:

  1. **Room for the header.** `e2fsck -f`, then `resize2fs` shrinks the
     file system so that 16 MiB are free at the end of the partition
     (the data moves 16 MiB along: the header goes before it).
  2. **The data, encrypted.** The partition is read in 16 MiB chunks,
     from the last to the first, and each chunk written through the
     final dm-crypt mapping, which puts its ciphertext 16 MiB further
     along: where the chunk after it was, already done. So a chunk's own
     data is never overwritten while it is written, and a power cut
     means writing that chunk again. After each chunk, a progress record
     in the partition's first sector (the file system's boot block, which
     ext2 leaves unused) says how far it got; the header waits beside it
     (bytes 2048 to 4095, unused too).
  3. **What is left of the old data.** The rest of the partition after
     the file system is overwritten through the mapping, the first 16 MiB
     with zeros, and the header written there last: from then on the
     partition opens as one that was encrypted at install.

  A start that finds the progress record (Lepton stopped half-way)
  asks for the password and carries on from there.
  """

  import Bitwise
  require Logger
  alias Lepton.Persist.Crypt

  @chunk 16 <<< 20
  @offset div(@chunk, 512)
  @progress "LEPTON-CONVERT 1\n"
  @info "LEPTON-CONVERT-INFO 1\n"
  @info_at 2048
  @info_bytes 2048
  @mapper "lepton-convert"
  @e2fsck "/usr/libexec/lepton/e2fsck"
  @resize2fs "/usr/libexec/lepton/resize2fs"
  # free room the file system needs for it (the 16 MiB, and some slack for resize2fs)
  @min_free 64 <<< 20

  def chunk, do: @chunk

  @doc "Where the scheduled conversion's header waits (on the data partition, until the next start)."
  def pending_path(state \\ Lepton.Persist.state_dir()), do: Path.join(state, "encrypt-pending")

  @doc "Is a conversion scheduled for the next start?"
  def scheduled?, do: File.exists?(pending_path())

  @doc "Can this Lepton encrypt its data partition where it is? `:ok` or `{:error, why}`."
  def check(free \\ nil) do
    free = free || free_bytes(Lepton.Persist.state_dir())

    cond do
      not Lepton.Persist.installed?() -> {:error, "Lepton isn't running from an installed disk"}
      Crypt.active?() -> {:error, "the data partition is encrypted already"}
      not (File.exists?(e2fsck()) and File.exists?(resize2fs())) -> {:error, "e2fsck and resize2fs aren't in this image"}
      is_integer(free) and free < @min_free -> {:error, "the data partition needs #{div(@min_free, 1 <<< 20)} MiB free for it: free some room first"}
      true -> :ok
    end
  end

  @doc """
  Schedule it: the header for `name` (opened with `password`, and with
  `recovery`), waiting for the next start. `:ok` or `{:error, why}`.
  """
  def schedule(name, password, recovery, opts \\ []) do
    with :ok <- if(opts[:force], do: :ok, else: check()) do
      master = Crypt.new_master()
      text = Crypt.header(master, [{name, password}], recovery, opts[:iterations] || 300_000, @offset)

      with :ok <- write_pending(pending_path(opts[:state] || Lepton.Persist.state_dir()), text) do
        # (in memory only, never on the disk as it is: to wrap it again
        # if the password changes before the restart, `rewrap/3`)
        :persistent_term.put({__MODULE__, :master}, master)
        :ok
      end
    end
  end

  @doc """
  `name`'s password changed before the start that encrypts: the waiting
  header takes the new one. `:ok`, `:none` (nothing is scheduled, or not
  with `name`'s password) or `{:error, why}`.
  """
  def rewrap(name, password, opts \\ []) do
    path = pending_path(opts[:state] || Lepton.Persist.state_dir())

    case File.read(path) do
      {:ok, text} ->
        with {:ok, h} <- Crypt.parse(text),
             master when is_binary(master) <- :persistent_term.get({__MODULE__, :master}, nil) do
          case Crypt.rewrapped(h, master, name, password) do
            nil -> :none
            new -> write_pending(path, Crypt.render(new))
          end
        else
          _ -> {:error, "the scheduled encryption's key isn't at hand"}
        end

      {:error, :enoent} ->
        :none

      {:error, why} ->
        {:error, "can't read the scheduled header: #{inspect(why)}"}
    end
  end

  # Whole or not at all, and never readable by others.
  defp write_pending(path, text) do
    tmp = path <> ".new"

    with :ok <- File.write(tmp, "", [:sync]),
         :ok <- File.chmod(tmp, 0o600),
         :ok <- File.write(tmp, text, [:sync]),
         :ok <- File.rename(tmp, path) do
      :ok
    else
      {:error, why} ->
        File.rm(tmp)
        {:error, "can't write the scheduled header: #{inspect(why)}"}
    end
  end

  @doc "Don't, after all (before the start that would). `:ok` or `{:error, why}`."
  def cancel do
    case File.rm(pending_path()) do
      :ok -> :persistent_term.erase({__MODULE__, :master}) && :ok
      {:error, :enoent} -> {:error, "no encryption is scheduled"}
      {:error, why} -> {:error, inspect(why)}
    end
  end

  defp free_bytes(path) do
    case Lepton.Sys.statfs(path) do
      {:ok, %{avail: a}} -> a
      _ -> nil
    end
  rescue
    _ -> nil
  end

  # -- on the partition -------------------------------------------------------------------------------

  @doc "Was a conversion of `dev` stopped half-way? `{:ok, %{next, chunks, header}}` (the header's text), or `:none`."
  def in_progress(dev) do
    with {:ok, f} <- :file.open(String.to_charlist(dev), [:read, :raw, :binary]) do
      try do
        with {:ok, @progress <> rest} <- :file.pread(f, 0, 512),
             [_, next] <- Regex.run(~r/\Anext (\d+)\n/, rest),
             {:ok, @info <> info} <- :file.pread(f, @info_at, @info_bytes),
             [_, chunks, header] <- Regex.run(~r/\Achunks (\d+)\n(.*)\z/s, info |> String.split(<<0>>, parts: 2) |> hd()) do
          {:ok, %{next: String.to_integer(next), chunks: String.to_integer(chunks), header: header}}
        else
          _ -> :none
        end
      after
        :file.close(f)
      end
    else
      _ -> :none
    end
  end

  @doc """
  Convert `dev` (not mounted) with `master`, the key `header` (text)
  wraps. `opts`: `:progress` (a function given the fraction done),
  `:stop_after` (chunks: for tests, as if the power went). `:ok` or
  `{:error, why}` (nothing changed but, possibly, the file system's size).
  """
  def run(dev, header, master, opts \\ []) do
    with :ok <- fsck(dev),
         {:ok, chunks} <- make_room(dev) do
      info = @info <> "chunks #{chunks}\n" <> header

      if byte_size(info) > @info_bytes do
        {:error, "the header is too big to wait on the partition"}
      else
        with_raw(dev, fn raw ->
          :ok = :file.pwrite(raw, @info_at, pad(info, @info_bytes))
          write_progress(raw, chunks)
        end)

        resume(dev, master, %{next: chunks, chunks: chunks, header: header}, opts)
      end
    end
  end

  @doc "Carry on with a conversion `in_progress/1` found. `:ok` or `{:error, why}`."
  def resume(dev, master, %{next: next, chunks: chunks, header: header}, opts \\ []) do
    sectors = Crypt.sectors(dev)

    with {:ok, mapped} <- Crypt.open(dev, master, 0, sectors, @mapper, @offset) do
      try do
        with_raw(dev, fn raw ->
          {:ok, out} = Lepton.Install.Disk.open(mapped)

          try do
            done = encrypt_chunks(raw, out, next - 1, chunks, opts)

            if done == :stopped do
              {:error, "stopped"}
            else
              # The partition after the file system: what was there, overwritten.
              zero_from(out, chunks * @chunk, sectors * 512 - @chunk)
              :ok = :file.sync(out)
              # Its first 16 MiB: zeros, then the header, last.
              zero_from(raw, 16_384, @chunk)
              Crypt.write_header(raw, 0, header)
              :ok = :file.sync(raw)
              :ok
            end
          after
            :file.close(out)
          end
        end)
      after
        Crypt.close(@mapper)
        # (the partition's own cache holds what it read: gone, so the header is read from the disk)
        Lepton.Sys.shim("blockdev", ["--flushbufs", dev])
      end
    end
  end

  defp encrypt_chunks(_raw, _out, k, _chunks, _opts) when k < 0, do: :ok

  defp encrypt_chunks(raw, out, k, chunks, opts) do
    if opts[:stop_after] && chunks - 1 - k >= opts[:stop_after] do
      :stopped
    else
      {:ok, data} = :file.pread(raw, k * @chunk, @chunk)
      # (the first chunk: the progress record and the waiting header are no part of the file system)
      data = if k == 0, do: <<0::size(1024 * 8)>> <> binary_part(data, 1024, 1024) <> <<0::size(2048 * 8)>> <> binary_part(data, 4096, @chunk - 4096), else: data
      :ok = :file.pwrite(out, k * @chunk, data)
      :ok = :file.sync(out)
      write_progress(raw, k)
      if p = opts[:progress], do: p.((chunks - k) / chunks)
      encrypt_chunks(raw, out, k - 1, chunks, opts)
    end
  end

  defp write_progress(raw, next) do
    :ok = :file.pwrite(raw, 0, pad(@progress <> "next #{next}\n", 512))
    :ok = :file.sync(raw)
  end

  defp zero_from(fd, from, to) when from < to do
    n = min(@chunk, to - from)
    :ok = :file.pwrite(fd, from, <<0::size(n * 8)>>)
    zero_from(fd, from + n, to)
  end

  defp zero_from(_fd, _from, _to), do: :ok

  defp with_raw(dev, fun) do
    {:ok, raw} = :file.open(String.to_charlist(dev), [:read, :write, :raw, :binary])

    try do
      fun.(raw)
    after
      :file.close(raw)
    end
  end

  defp pad(bin, n), do: bin <> :binary.copy(<<0>>, n - byte_size(bin))

  # e2fsck -f: resize2fs wants a file system checked since it was last mounted.
  defp fsck(dev) do
    {out, status} = System.cmd(e2fsck(), ["-f", "-p", dev], stderr_to_stdout: true, env: [{"E2FSCK_CONFIG", "/dev/null"}])
    for line <- String.split(out, "\n", trim: true), do: Logger.info("e2fsck: " <> line)
    if band(status, 4 + 8 + 16 + 32 + 128) == 0, do: :ok, else: {:error, "e2fsck found errors it couldn't repair (status #{status})"}
  end

  # The file system shrunk, if it must, to leave a chunk free at the
  # partition's end: `{:ok, chunks}`, the chunks it takes.
  defp make_room(dev) do
    bytes = Crypt.sectors(dev) * 512
    room = div(bytes - @chunk, @chunk) * @chunk

    with {:ok, %{blocks: blocks, block_size: bs}} <- Lepton.Persist.Grow.superblock(dev),
         :ok <- if(blocks * bs > room, do: resize(dev, room), else: :ok),
         {:ok, %{blocks: blocks, block_size: bs}} <- Lepton.Persist.Grow.superblock(dev) do
      if blocks * bs <= room, do: {:ok, div(blocks * bs + @chunk - 1, @chunk)}, else: {:error, "the file system is still too big"}
    end
  end

  defp resize(dev, bytes) do
    Logger.info("convert: shrinking #{dev}'s file system to #{div(bytes, 1 <<< 20)} MiB")
    {out, status} = System.cmd(resize2fs(), [dev, "#{div(bytes, 1024)}K"], stderr_to_stdout: true)
    for line <- String.split(out, "\n", trim: true), do: Logger.info("resize2fs: " <> line)
    if status == 0, do: :ok, else: {:error, "resize2fs couldn't make room (#{String.trim(out) |> String.split("\n") |> List.last()})"}
  end

  defp e2fsck, do: Application.get_env(:lepton, :e2fsck, @e2fsck)
  defp resize2fs, do: Application.get_env(:lepton, :resize2fs, @resize2fs)
end
