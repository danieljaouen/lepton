defmodule Lepton.Backup.Rollback do
  @moduledoc """
  Rolling the data partition back to a snapshot (`backup restore`).

  The snapshot's files are written first, while Lepton runs, into
  `.lepton-restore/` at the partition's top (and, for an unlocked
  encrypted home, at its top: its files stay inside its image), with a
  `.ready` file once they are whole. Nothing in use changes then.

  At the next start, after the partition is mounted and before anything
  uses it (`Lepton.Persist`), `swap/2` swaps them in: everything at the
  top moves into `.lepton-rollback/STAMP/`, and what was restored moves
  into its place; renames within one file system, so it takes no time
  and can't stop half-way through a file. An encrypted home is swapped
  the same way when it is next unlocked (`Lepton.Home`).

  What isn't rolled back: encrypted homes' images and keys
  (`lepton/homes`, whose files are what is restored) and the backups'
  own state (`lepton/backup`), both kept as they are now.

  The state from before stays in `.lepton-rollback/`, so that `undo/0`
  can swap it back the same way; the one before that is deleted.
  """

  require Logger
  alias Lepton.{Backup, Home, Users}

  @staging ".lepton-restore"
  @stash ".lepton-rollback"
  @keep ["lepton/homes", "lepton/backup"]

  @doc "The folders a rollback's swap leaves where they are (top-level names)."
  def ignored, do: [@staging, @stash, "lost+found"]

  # -- staging --------------------------------------------------------------------------------

  @doc """
  Write data snapshot `summary`'s files, to be swapped in at the next
  start. `{:ok, %{files, homes, locked}}` (`locked`: encrypted homes
  that are locked now, left as they are) or `{:error, why}`.
  """
  def stage(repo, summary) do
    root = Backup.persist_root()

    with {:ok, %{entries: entries}} <- Backup.load(repo, summary) do
      homes = encrypted_homes(root)
      targets = fn rel -> target(root, homes, rel) end

      locked = for {name, :locked} <- homes, Enum.any?(entries, &(home_name(elem(&1, 0)) == name)), do: name
      open = for {name, %Users{}} <- homes, Enum.any?(entries, &(home_name(elem(&1, 0)) == name)), do: name

      staging_roots = [Path.join(root, @staging) | for(name <- open, do: Path.join(Home.home_of(Users.get(name)), @staging))]

      with :ok <- room(entries, targets, root),
           _ <- Enum.each(staging_roots, &File.rm_rf/1),
           {:ok, count} <- Backup.write_entries(repo, entries, targets) do
        # (an encrypted home's mount point, empty, where its image is mounted)
        for {name, _} <- homes, do: File.mkdir_p(Path.join([root, @staging, "home", name]))
        mount_points(root, homes)
        ready = "#{summary.name}\n#{Backup.when_text(summary.time)}\n"
        for dir <- staging_roots, do: (File.mkdir_p!(dir); File.write!(Path.join(dir, ".ready"), ready))
        {:ok, %{files: count, homes: open, locked: locked}}
      end
    end
  end

  # (the mount points as they are now: owner and mode)
  defp mount_points(root, homes) do
    for {name, _} <- homes, {:ok, st} <- [File.stat(Path.join([root, "home", name]))] do
      dest = Path.join([root, @staging, "home", name])
      File.chown(dest, st.uid)
      File.chgrp(dest, st.gid)
      File.chmod(dest, Bitwise.band(st.mode, 0o7777))
    end
  end

  # Encrypted homes now: name => the user (unlocked) or :locked.
  defp encrypted_homes(root) do
    for name <- ls(Path.join(root, "home")), Home.encrypted?(name), into: %{} do
      {name, if(Home.unlocked?(name), do: Users.get(name) || :locked, else: :locked)}
    end
  end

  defp home_name("home/" <> rest), do: rest |> String.split("/") |> hd()
  defp home_name(_), do: nil

  # Where a snapshot path goes: an encrypted home's files into the home
  # (unlocked: its own staging; locked: nowhere), the rest into the partition's.
  defp target(root, homes, rel) do
    case String.split(rel, "/", parts: 3) do
      ["home", name | sub] when is_map_key(homes, name) ->
        case homes[name] do
          %Users{} = user when sub != [] -> Path.join([Home.home_of(user), @staging | sub])
          _ -> nil
        end

      _ ->
        Path.join([root, @staging, rel])
    end
  end

  # Is there room for it, where it goes?
  defp room(entries, targets, root) do
    need =
      entries
      |> Enum.filter(&(elem(&1, 1) == :file))
      |> Enum.group_by(fn e -> fs_of(targets.(elem(e, 0)), root) end, &elem(&1, 6))
      |> Map.delete(nil)

    Enum.reduce_while(need, :ok, fn {dir, sizes}, :ok ->
      bytes = Enum.sum(sizes)

      case Lepton.Sys.statfs(dir) do
        {:ok, %{avail: avail}} when avail < bytes + div(bytes, 20) ->
          {:halt, {:error, "not enough room on #{dir} to restore it: #{Lepton.Install.Disk.human(bytes)} needed, #{Lepton.Install.Disk.human(avail)} free"}}

        _ ->
          {:cont, :ok}
      end
    end)
  end

  defp fs_of(nil, _root), do: nil

  defp fs_of(path, root) do
    case String.split(path, "/" <> @staging, parts: 2) do
      [top, _] -> if top == "", do: root, else: top
      _ -> root
    end
  end

  @doc "Is a rollback waiting for the next start? Its snapshot's `{name, when}`, or nil."
  def pending(root \\ Backup.persist_root()) do
    case File.read(Path.join([root, @staging, ".ready"])) do
      {:ok, text} -> List.to_tuple(Enum.take(String.split(text, "\n") ++ ["", ""], 2))
      _ -> nil
    end
  end

  @doc "Forget a rollback waiting for the next start (its files deleted)."
  def cancel do
    root = Backup.persist_root()
    dirs = [Path.join(root, @staging) | for(name <- ls(Path.join(root, "home")), Home.unlocked?(name), user = Users.get(name), user != nil, do: Path.join(Home.home_of(user), @staging))]
    found = Enum.filter(dirs, &File.exists?/1)
    Enum.each(found, &File.rm_rf/1)
    if found == [], do: {:error, "no rollback is waiting"}, else: :ok
  end

  # -- swapping -------------------------------------------------------------------------------

  @doc """
  At `root` (the data partition, or an encrypted home), swap in a staged
  rollback, if one is whole: `{:ok, what, old}` (`what`: the snapshot's
  `{name, when}`; `old`: earlier rollbacks' folders, to delete), or
  `:none`. `keep`: paths kept as they are now.
  """
  def swap(root, keep \\ []) do
    staging = Path.join(root, @staging)

    case File.read(Path.join(staging, ".ready")) do
      {:ok, text} ->
        stash_root = Path.join(root, @stash)
        old = for name <- ls(stash_root), do: Path.join(stash_root, name)
        stamp = DateTime.utc_now() |> Calendar.strftime("%Y%m%dT%H%M%SZ")
        stash = Path.join(stash_root, stamp)
        File.mkdir_p!(stash)

        for name <- ls(root), name not in ignored(), do: :ok = File.rename(Path.join(root, name), Path.join(stash, name))
        for name <- ls(staging), name != ".ready", do: :ok = File.rename(Path.join(staging, name), Path.join(root, name))

        for k <- keep, File.exists?(Path.join(stash, k)) do
          File.rm_rf!(Path.join(root, k))
          File.mkdir_p!(Path.dirname(Path.join(root, k)))
          :ok = File.rename(Path.join(stash, k), Path.join(root, k))
        end

        File.rename(Path.join(staging, ".ready"), Path.join(stash, ".ready"))
        File.rm_rf(staging)
        {:ok, List.to_tuple(Enum.take(String.split(text, "\n") ++ ["", ""], 2)), old}

      _ ->
        # (an unfinished one: never swapped in)
        File.rm_rf(staging)
        :none
    end
  end

  @doc """
  At boot, the data partition just mounted (`Lepton.Persist`): a staged
  rollback swapped in, and said so on the consoles.
  """
  def at_boot(root \\ Backup.persist_root()) do
    if File.exists?(Path.join(root, @staging)) do
      case swap(root, @keep) do
        {:ok, {name, at}, old} ->
          Logger.info("backup: the data partition is rolled back to #{name}")
          Lepton.Init.say("The data partition is rolled back to the backup of #{at} (#{name}). `backup undo` goes back.")
          spawn(fn -> Enum.each(old, &File.rm_rf/1) end)

        :none ->
          :ok
      end
    end
  rescue
    e -> Logger.error("backup: the rollback couldn't be swapped in: #{Exception.message(e)}")
  end

  @doc "An encrypted home just mounted at `dir` (`Lepton.Home`): its staged rollback swapped in."
  def at_unlock(dir) do
    if File.exists?(Path.join(dir, @staging)) do
      case swap(dir) do
        {:ok, {name, _}, old} ->
          Logger.info("backup: #{dir} is rolled back to #{name}")
          spawn(fn -> Enum.each(old, &File.rm_rf/1) end)

        :none ->
          :ok
      end
    end
  rescue
    e -> Logger.error("backup: #{dir}'s rollback couldn't be swapped in: #{Exception.message(e)}")
  end

  # -- undo -----------------------------------------------------------------------------------

  @doc """
  Undo the last rollback, at the next start: what it replaced is staged
  to be swapped back. `{:ok, when}` (when it was rolled back) or
  `{:error, why}`.
  """
  def undo do
    root = Backup.persist_root()

    case ls(Path.join(root, @stash)) |> List.last() do
      nil ->
        {:error, "there is no rollback to undo"}

      stamp ->
        if File.exists?(Path.join(root, @staging)), do: File.rm_rf!(Path.join(root, @staging))
        undo_at(root, stamp)

        for name <- ls(Path.join(root, "home")), Home.unlocked?(name), user = Users.get(name), user != nil,
            home = Home.home_of(user), last = List.last(ls(Path.join(home, @stash))),
            do: (File.rm_rf(Path.join(home, @staging)); undo_at(home, last))

        {:ok, stamp}
    end
  end

  defp undo_at(root, stamp) do
    staging = Path.join(root, @staging)
    :ok = File.rename(Path.join([root, @stash, stamp]), staging)
    File.write!(Path.join(staging, ".ready"), "the state before the rollback of #{stamp}\n#{stamp}\n")
  end

  defp ls(dir) do
    case File.ls(dir) do
      {:ok, names} -> Enum.sort(names)
      _ -> []
    end
  end
end
