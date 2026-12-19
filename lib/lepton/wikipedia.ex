defmodule Lepton.Wikipedia do
  @moduledoc """
  Wikipedia without the internet: `wikipedia`, and the Start menu's
  Wikipedia. It finds the ZIM files (Kiwix's: a whole site in one
  compressed file) on the drives plugged in and in the user's home, has
  `kiwix-serve` (the kiwix-tools app) serve them, as the user, on
  127.0.0.1 only, and opens them in Firefox.

  One server a user (`Lepton.Wikipedia.Server`), which runs until
  `wikipedia stop`, until a drive it reads is ejected (`release/1`, which
  `Lepton.Media` calls) or pulled out, or until Lepton goes down.
  """

  alias Lepton.Wikipedia.Server

  @app "kiwix-tools"
  @list "https://download.kiwix.org/zim/wikipedia/"
  # Enough for the whole of it, with its pictures.
  @roomy 130_000_000_000

  @doc "Is kiwix-serve there to run?"
  def installed?, do: program() != nil

  @doc "Where kiwix-serve is, or nil."
  def program, do: Lepton.Apps.Packages.program(@app, "kiwix-serve")

  # -- finding the files ------------------------------------------------------------------------------

  @doc """
  The ZIM files in `home` (it, `~/Downloads`, `~/Documents`, `~/Wikipedia`,
  `~/zim`) and on the drives (and in their folders, one deep):
  `%{ready: [%{path, size}], partial: [...]}` (partial: not all there yet).
  """
  def books(home, drives \\ drives()) do
    dirs = [home | Enum.map(~w(Downloads Documents Wikipedia zim), &Path.join(home, &1))] ++ Enum.flat_map(drives, &[&1 | folders(&1)])

    {ready, partial} =
      for(dir <- dirs, name <- ls(dir), String.downcase(Path.extname(name)) == ".zim", path = Path.join(dir, name), b = look(path), do: b)
      |> Enum.sort_by(&Path.basename(&1.path))
      |> Enum.split_with(& &1.whole)

    %{ready: ready, partial: partial}
  end

  # The drives plugged in (none of an empty folder left in /media).
  defp drives, do: for(%{dir: "/media/" <> _ = dir} <- Lepton.Sys.mounts(), uniq: true, do: unescape(dir))

  # (/proc/mounts writes a space as \040)
  defp unescape(dir), do: Regex.replace(~r/\\([0-7]{3})/, dir, fn _, o -> <<String.to_integer(o, 8)>> end)

  defp folders(drive), do: for(n <- ls(drive), not String.starts_with?(n, "."), d = Path.join(drive, n), File.dir?(d), do: d)

  # (not macOS's "._" files)
  defp ls(dir) do
    case File.ls(dir) do
      {:ok, names} -> Enum.reject(names, &String.starts_with?(&1, "."))
      _ -> []
    end
  end

  # A ZIM's header says where its checksum is: its last 16 bytes. A file
  # that ends elsewhere isn't all there. (aria2 keeps NAME.aria2 beside a
  # download until it's done, and may make the file its whole size first.)
  defp look(path) do
    with {:ok, %{type: :regular, size: size}} <- File.stat(path),
         {:ok, <<"ZIM", 4, _::binary-size(68), sum::little-64>>} <- File.open(path, [:read, :binary, :raw], &read(&1, 80)) do
      %{path: path, size: size, whole: size == sum + 16 and not File.exists?(path <> ".aria2")}
    else
      _ -> nil
    end
  end

  defp read(f, n) do
    case :file.read(f, n) do
      {:ok, data} -> data
      _ -> ""
    end
  end

  # -- serving them -----------------------------------------------------------------------------------

  @doc """
  Have `paths` served for `user` (by the server they have, if it serves
  just these): `{:ok, url, page}`, the address to open (the one
  Wikipedia, or the list of them) and one for a text browser, or
  `{:error, why}`.
  """
  def serve(paths, user, opts \\ []) do
    paths = Enum.sort(paths)

    case Server.books(user) do
      {:ok, ^paths, port} ->
        {:ok, url(port, Server.names(user)), page(port, Server.names(user))}

      other ->
        if other != :not_running, do: stop(user)

        case DynamicSupervisor.start_child(Lepton.SessionSupervisor, {Server, [paths: paths, user: user] ++ opts}) do
          {:ok, _} -> serve_started(user)
          # (two clicks: the other one started it)
          {:error, {:already_started, _}} -> serve_started(user)
          {:error, why} when is_binary(why) -> {:error, why}
          {:error, why} -> {:error, "Kiwix didn't start: #{inspect(why)}"}
        end
    end
  end

  defp serve_started(user) do
    case Server.books(user) do
      {:ok, _, port} -> {:ok, url(port, Server.names(user)), page(port, Server.names(user))}
      :not_running -> {:error, "Kiwix stopped as soon as it started"}
    end
  end

  @doc false
  def url(port, [name]), do: "http://127.0.0.1:#{port}/viewer##{name}"
  def url(port, _), do: "http://127.0.0.1:#{port}/"

  defp page(port, [name]), do: "http://127.0.0.1:#{port}/content/#{name}/"
  defp page(port, _), do: "http://127.0.0.1:#{port}/nojs"

  @doc "Stop `user`'s server: `:ok` or `:not_running`."
  def stop(user), do: Server.stop(user)

  @doc "Stop the servers that read from `dir` (a drive about to be unmounted)."
  def release(dir), do: Server.release(dir)

  # -- getting one ------------------------------------------------------------------------------------

  @doc "The folder to download into: the drive with the most room for it, else `home`'s Downloads."
  def suggested_dir(home) do
    roomy =
      for m <- Lepton.Sys.mounts(), String.starts_with?(m.dir, "/media/"), m.type not in ["vfat", "msdos"], "ro" not in String.split(m.options, ","),
          dir = unescape(m.dir), [%{avail: n} | _] <- [Lepton.DiskFree.rows(Lepton.Sys.mounts(), [dir], &Lepton.Sys.statfs/1, Lepton.Sys.meminfo())], is_integer(n), n > @roomy,
          do: {n, dir}

    case Enum.max(roomy, fn -> nil end) do
      {_, dir} -> dir
      nil -> Path.join(home, "Downloads")
    end
  end

  @doc false
  def how_to_get(dir) do
    quoted = if dir =~ ~r{^[A-Za-z0-9_./-]+$}, do: dir, else: "'" <> String.replace(dir, "'", "'\\''") <> "'"

    """

    Wikipedia comes as one file, a ZIM. Choose one at
      #{@list}
    (wikipedia_en_all_maxi: all of it in English, with pictures, about 120 GB;
    wikipedia_en_all_nopic: without them, about 50 GB; wikipedia_en_top_maxi:
    the most read articles, about 7 GB), and download it:
      cd #{quoted}
      wget -c #{@list}NAME.zim
    (Stopped or cut off, the same line goes on where it was.) Then: wikipedia\
    """
  end

  @doc false
  def size(n) when n >= 1.0e9, do: "#{:erlang.float_to_binary(n / 1.0e9, decimals: 1)} GB"
  def size(n), do: "#{:erlang.float_to_binary(n / 1.0e6, decimals: 1)} MB"
end
