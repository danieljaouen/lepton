defmodule Lepton.Backup do
  @moduledoc """
  Backups of an installed Lepton (`backup`): snapshots of the data
  partition (`/persist`: homes, accounts, apps, settings) by date, and of
  the OS partition (the release installed), kept on an external drive, to
  roll either back to.

  A **repository** is a folder, `lepton-backups/`, on a drive of any file
  system (a USB drive's exFAT, say): Unix owners, modes and symbolic
  links are kept in the snapshots themselves, not in the drive's files.

      lepton-backups/config               what it is, and its key (wrapped)
      lepton-backups/data/ab/abcd...      the contents, in pieces (chunks)
      lepton-backups/snapshots/NAME       a snapshot: every file, and its chunks
      lepton-backups/snapshots/NAME.info  what `backup list` shows of it

  Everything in it is encrypted, with a random 512-bit key: AES-256-GCM,
  each chunk compressed first. A chunk's name is an HMAC-SHA256 of its
  contents with the key, so the names say nothing about them, and the
  same contents are kept once: a snapshot stores only what changed since
  the one before (files whose size, time and inode are unchanged aren't
  read again). The key is wrapped (`Lepton.Home.wrap/4`) with the
  backups' password and with a recovery key `backup init` shows, so a
  repository opens on another machine, or after the disk is lost; on this
  machine the key is also kept on the data partition (root's only;
  encrypted with it when the partition is), so that `backup` runs on its
  own (`cron`).

  **Data snapshots** take every file under `/persist`, but not the
  backups' own state and not encrypted homes' images: an encrypted home
  that is unlocked is taken as its files (from where it is mounted), so
  its snapshot is as encrypted as the repository; a locked one is left
  out, and said so. Files are read while the system runs, each as it is
  when it is read.

  **OS snapshots** keep the OS partition's files (GRUB, the kernels and
  their initramfs, `BOOT/INFO`), once per build.

  Rolling back is `Lepton.Backup.Rollback` (the data partition) and
  `restore_os/3` (the OS partition).
  """

  import Bitwise
  alias Lepton.{Home, Persist, Users}

  @magic "LEPTON-BACKUP 1"
  @folder "lepton-backups"
  @chunk 1 <<< 20
  @password_iterations 300_000
  @recovery_iterations 10_000
  @aad "lepton-backup-v1"
  @format 1

  defstruct [:path, :id, :key, local: false]

  # -- places ----------------------------------------------------------------------------------

  @doc "The data partition's root: `/persist` (`LEPTON_PERSIST_ROOT` for tests)."
  def persist_root, do: System.get_env("LEPTON_PERSIST_ROOT") || "/persist"

  @doc "The backups' own state: the repositories' keys, the local repository."
  def state_dir, do: Persist.state_path("backup")

  defp keys_dir, do: Path.join(state_dir(), "keys")

  @doc "The repository folder in `dir` (a drive's root, say)."
  def folder(dir), do: if(Path.basename(dir) == @folder, do: dir, else: Path.join(dir, @folder))

  @doc "Is there a repository in `dir`?"
  def repository?(dir), do: File.regular?(Path.join(folder(dir), "config"))

  @doc """
  The repositories on the drives mounted now (`Lepton.Media`): their
  folders, the ones this machine has the key of first.
  """
  def on_drives do
    for(%{dir: dir} <- Lepton.Media.mounted(), repository?(dir), do: folder(dir))
    |> Enum.sort_by(&(not known?(&1)))
  end

  # (its id has a key kept here)
  defp known?(path) do
    case read_config(path) do
      {:ok, cfg} -> File.exists?(Path.join(keys_dir(), cfg["id"]))
      _ -> false
    end
  end

  @doc """
  The local repository, on the data partition itself: where an upgrade
  keeps the release it replaces when no backup drive is plugged in. Made
  on first use; its key is kept only here.
  """
  def local do
    path = Path.join(state_dir(), @folder)

    if repository?(path) do
      with {:ok, repo} <- open(path), do: {:ok, %{repo | local: true}}
    else
      with {:ok, repo, _} <- init(state_dir(), nil) do
        {:ok, %{repo | local: true}}
      end
    end
  end

  # -- on and off -----------------------------------------------------------------------------

  # Off by default: nothing is backed up on its own until `backup on`.
  defp settings_path, do: Path.join(state_dir(), "on")
  defp last_path, do: Path.join(state_dir(), "last")

  @doc "Are backups on (`backup on`): made on their own, every day, and before an upgrade?"
  def on?, do: File.regular?(settings_path())

  @doc "The repository backups go to when on: `%{\"id\" => ..., \"path\" => ...}`, or nil."
  def settings do
    case File.read(settings_path()) do
      {:ok, text} -> for(line <- String.split(text, "\n", trim: true), [k, v] <- [String.split(line, " ", parts: 2)], into: %{}, do: {k, v})
      _ -> nil
    end
  end

  @doc "Turn backups on, to `repo`."
  def turn_on(%__MODULE__{} = repo) do
    File.mkdir_p!(state_dir())
    File.chmod(state_dir(), 0o700)
    write_atomic(settings_path(), "id #{repo.id}\npath #{repo.path}\n")
  end

  @doc "Turn backups off (the repository and its snapshots stay)."
  def turn_off, do: File.rm(settings_path())

  @doc "When the last backup was made here (Unix seconds), or nil."
  def last do
    with {:ok, text} <- File.read(last_path()), {t, _} <- Integer.parse(text), do: t, else: (_ -> nil)
  end

  @doc false
  def set_last(time), do: (File.mkdir_p(state_dir()); write_atomic(last_path(), "#{time}\n"))

  @doc "The id of the repository at `path`, or nil."
  def id_of(path) do
    case read_config(path) do
      {:ok, cfg} -> cfg["id"]
      _ -> nil
    end
  end

  @doc """
  Where the repository backups are on for is now: on a drive plugged in
  (found by its id, wherever it is mounted), or where it was turned on.
  """
  def configured do
    with %{"id" => id} = s <- settings() do
      Enum.find(on_drives(), &(id_of(&1) == id)) || if(id_of(s["path"] || "") == id, do: s["path"])
    end
  end

  # -- a repository ---------------------------------------------------------------------------

  @doc """
  Make a repository in `dir` (on a drive). `password` (nil: none; the
  key then stays on this machine only) wraps its key, and so does a
  recovery key: `{:ok, repo, recovery}` (nil without a password).
  """
  def init(dir, password) do
    path = folder(dir)

    cond do
      repository?(path) ->
        {:error, "#{path} is a backup repository already"}

      true ->
        key = :crypto.strong_rand_bytes(64)
        id = :crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower)
        recovery = if password, do: Home.new_recovery_key()

        lines =
          [@magic, "id " <> id] ++
            if(password, do: ["password " <> Home.wrap(key, password, @password_iterations, @aad), "recovery " <> Home.wrap(key, Home.normalize_recovery(recovery), @recovery_iterations, @aad)], else: [])

        with :ok <- File.mkdir_p(Path.join(path, "data")),
             :ok <- File.mkdir_p(Path.join(path, "snapshots")),
             :ok <- write_atomic(Path.join(path, "config"), Enum.join(lines, "\n") <> "\n"),
             :ok <- remember(id, key) do
          {:ok, %__MODULE__{path: path, id: id, key: key}, recovery}
        else
          {:error, why} -> {:error, "#{path}: #{explain(why)}"}
        end
    end
  end

  defp read_config(path) do
    with {:ok, text} <- File.read(Path.join(folder(path), "config")),
         [@magic | lines] <- String.split(text, "\n", trim: true) do
      {:ok, for(line <- lines, [k, v] <- [String.split(line, " ", parts: 2)], into: %{}, do: {k, v})}
    else
      {:error, why} -> {:error, "#{folder(path)}: #{explain(why)}"}
      _ -> {:error, "#{folder(path)} isn't a Lepton backup repository"}
    end
  end

  @doc """
  Open the repository at `path` with the key kept on this machine:
  `{:ok, repo}`, `{:locked, path}` (its password or recovery key opens
  it: `unlock/2`) or `{:error, why}`.
  """
  def open(path) do
    path = folder(path)

    with {:ok, cfg} <- read_config(path) do
      case File.read(Path.join(keys_dir(), cfg["id"])) do
        {:ok, <<key::binary-size(64)>>} -> {:ok, %__MODULE__{path: path, id: cfg["id"], key: key}}
        _ -> {:locked, path}
      end
    end
  end

  @doc """
  Open the repository at `path` with its password or its recovery key;
  the key is kept on this machine from then on. `{:ok, repo}` or
  `{:error, why}`.
  """
  def unlock(path, secret) do
    path = folder(path)

    with {:ok, cfg} <- read_config(path) do
      found =
        Enum.find_value([{"password", secret}, {"recovery", Home.normalize_recovery(secret)}], fn {k, s} ->
          with line when is_binary(line) <- cfg[k], {:ok, key} <- Home.unwrap(line, s, @aad), do: key, else: (_ -> nil)
        end)

      case found do
        <<key::binary-size(64)>> ->
          remember(cfg["id"], key)
          {:ok, %__MODULE__{path: path, id: cfg["id"], key: key}}

        _ ->
          {:error, if(cfg["password"], do: "wrong password (or recovery key)", else: "this repository's key is kept only on the machine that made it")}
      end
    end
  end

  # The key, on this machine: root's only.
  defp remember(id, key) do
    File.mkdir_p!(keys_dir())
    File.chmod(state_dir(), 0o700)
    File.chmod(keys_dir(), 0o700)
    file = Path.join(keys_dir(), id)

    with :ok <- File.write(file <> ".tmp", <<>>),
         :ok <- File.chmod(file <> ".tmp", 0o600),
         :ok <- File.write(file <> ".tmp", key),
         do: File.rename(file <> ".tmp", file)
  end

  # -- encryption and chunks ------------------------------------------------------------------

  defp enc_key(%{key: <<k::binary-size(32), _::binary>>}), do: k
  defp mac_key(%{key: <<_::binary-size(32), k::binary-size(32)>>}), do: k

  @doc false
  def seal(repo, plain, aad) do
    iv = :crypto.strong_rand_bytes(12)
    {ct, tag} = :crypto.crypto_one_time_aead(:aes_256_gcm, enc_key(repo), iv, plain, @aad <> aad, true)
    ["LB1", iv, tag, ct]
  end

  @doc false
  def unseal(repo, <<"LB1", iv::binary-size(12), tag::binary-size(16), ct::binary>>, aad) do
    case :crypto.crypto_one_time_aead(:aes_256_gcm, enc_key(repo), iv, ct, @aad <> aad, tag, false) do
      plain when is_binary(plain) -> {:ok, plain}
      _ -> :error
    end
  end

  def unseal(_repo, _bin, _aad), do: :error

  @doc "A chunk's name: HMAC-SHA256 of its contents with the repository's key."
  def chunk_id(repo, data), do: :crypto.mac(:hmac, :sha256, mac_key(repo), data) |> Base.encode16(case: :lower)

  defp chunk_path(repo, id), do: Path.join([repo.path, "data", binary_part(id, 0, 2), id])

  @doc "The chunks the repository holds (a set of names)."
  def chunks(repo) do
    for sub <- ls(Path.join(repo.path, "data")), name <- ls(Path.join([repo.path, "data", sub])), not String.contains?(name, "."), into: MapSet.new(), do: name
  end

  # Store `data` (a file's piece): its chunk's name, or {:zero, n} for zeros
  # (a sparse file's holes, an image's empty space: nothing stored).
  defp put_chunk(repo, data, known) do
    if zeros?(data) do
      {:zero, byte_size(data)}
    else
      id = chunk_id(repo, data)

      # (one writer per chunk: the first to claim it)
      if :ets.insert_new(known.seen, {id}) do
        path = chunk_path(repo, id)
        File.mkdir_p!(Path.dirname(path))
        :ok = write_atomic(path, seal(repo, :zlib.compress(data), id))
        :counters.add(known.stored, 1, byte_size(data))
      end

      id
    end
  end

  # The chunks stored already (and, as they are written, the new ones), and the bytes written.
  defp known(repo) do
    seen = :ets.new(:backup_seen, [:public, :set, read_concurrency: true, write_concurrency: true])
    :ets.insert(seen, for(id <- chunks(repo), do: {id}))
    %{seen: seen, stored: :counters.new(1, [])}
  end

  defp zeros?(data), do: data == :binary.copy(<<0>>, byte_size(data))

  @doc false
  def get_chunk(_repo, {:zero, n}), do: {:ok, :binary.copy(<<0>>, n)}

  def get_chunk(repo, id) do
    with {:ok, bin} <- File.read(chunk_path(repo, id)),
         {:ok, z} <- unseal(repo, bin, id),
         data = :zlib.uncompress(z),
         true <- chunk_id(repo, data) == id do
      {:ok, data}
    else
      _ -> {:error, "chunk #{binary_part(id, 0, 12)} is missing or damaged"}
    end
  end

  # -- snapshots ------------------------------------------------------------------------------

  @doc """
  The repository's snapshots, oldest first: `[%{name, kind, time, ...}]`
  (each one's summary).
  """
  def list(repo) do
    dir = Path.join(repo.path, "snapshots")

    ls(dir)
    |> Enum.filter(&String.ends_with?(&1, ".info"))
    |> Enum.flat_map(fn info ->
      name = String.trim_trailing(info, ".info")

      with true <- File.exists?(Path.join(dir, name)),
           {:ok, bin} <- File.read(Path.join(dir, info)),
           {:ok, plain} <- unseal(repo, bin, "info:" <> name),
           %{} = s <- safe_term(plain) do
        [Map.put(s, :name, name)]
      else
        _ -> []
      end
    end)
    |> Enum.sort_by(&{Map.get(&1, :ms, &1.time * 1000), &1.name})
  end

  @doc "A snapshot's contents: `{:ok, snapshot}` (its summary, with `:entries` or `:files`)."
  def load(repo, %{name: name} = summary) do
    with {:ok, bin} <- File.read(Path.join([repo.path, "snapshots", name])),
         {:ok, plain} <- unseal(repo, bin, "snapshot:" <> name),
         %{} = body <- safe_term(plain) do
      {:ok, Map.merge(summary, body)}
    else
      _ -> {:error, "snapshot #{name} can't be read"}
    end
  end

  defp safe_term(bin) do
    :erlang.binary_to_term(bin, [:safe])
  rescue
    _ -> nil
  end

  defp save_snapshot(repo, kind, summary, body) do
    ms = System.os_time(:millisecond)
    time = div(ms, 1000)
    # (to the millisecond: in order, even several in a second)
    stamp = DateTime.from_unix!(ms, :millisecond) |> Calendar.strftime("%Y%m%dT%H%M%S%fZ")
    name = "#{stamp}-#{kind}-#{:crypto.strong_rand_bytes(3) |> Base.encode16(case: :lower)}"
    summary = Map.merge(summary, %{kind: kind, time: time, ms: ms, host: Lepton.Sys.hostname(), format: @format})
    dir = Path.join(repo.path, "snapshots")
    File.mkdir_p!(dir)
    # (the contents first, the summary last: listed only when whole)
    :ok = write_atomic(Path.join(dir, name), seal(repo, :erlang.term_to_binary(body, [:compressed]), "snapshot:" <> name))
    :ok = write_atomic(Path.join(dir, name <> ".info"), seal(repo, :erlang.term_to_binary(summary), "info:" <> name))
    Map.put(summary, :name, name)
  end

  @doc """
  The snapshot `what` names among `snapshots`: its name (or the start of
  it), `latest`, a date (`2026-12-16`: that day's last) or a number from
  `backup list`. `{:ok, s}` or `{:error, why}`.
  """
  def find(snapshots, what) do
    numbered = Enum.with_index(snapshots, 1)

    found =
      cond do
        what in ["latest", "last"] -> List.last(snapshots)
        Regex.match?(~r/^\d{1,5}$/, what) -> Enum.find_value(numbered, fn {s, i} -> if to_string(i) == what, do: s end)
        Regex.match?(~r/^\d{4}-\d\d-\d\d$/, what) -> snapshots |> Enum.filter(&(day(&1.time) == what)) |> List.last()
        true -> case Enum.filter(snapshots, &String.starts_with?(&1.name, what)) do
                  [one] -> one
                  [_ | _] -> :many
                  [] -> nil
                end
      end

    case found do
      nil -> {:error, "no snapshot #{what} (backup list shows them)"}
      :many -> {:error, "#{what} names more than one snapshot: give more of its name"}
      s -> {:ok, s}
    end
  end

  @doc "A time as this machine's date, `2026-12-16`."
  def day(time), do: Lepton.Time.local(time) |> Calendar.strftime("%Y-%m-%d")

  @doc "A time as this machine's date and time, `2026-12-16 03:00`."
  def when_text(time), do: Lepton.Time.local(time) |> Calendar.strftime("%Y-%m-%d %H:%M")

  # -- data snapshots -------------------------------------------------------------------------

  # Never in a snapshot (paths in the data partition): the rollbacks'
  # folders, the backups' own state (keys, the local repository) and
  # encrypted homes' images (their files are taken instead).
  @skip_top ~w(.lepton-restore .lepton-rollback lost+found)

  defp skipped?(rel) do
    rel in @skip_top or rel == "lepton/backup" or
      (String.starts_with?(rel, "lepton/homes/") and String.ends_with?(rel, ".img"))
  end

  @doc """
  Take a snapshot of the data partition into `repo`. `progress` is told
  `{:files, n}` as they are counted. `{:ok, summary}`: with `:files`,
  `:bytes`, `:stored` (new bytes) and `:left_out` (locked homes).
  """
  def snapshot_data(repo, opts \\ []) do
    root = persist_root()

    if File.dir?(root) do
      previous = previous_files(repo)
      known = known(repo)
      {sources, left_out} = sources(root)

      try do
        entries =
          sources
          |> Enum.flat_map(fn {rel, abs, _} = source -> walk(abs, rel, skip_for(source, sources)) end)
          |> Task.async_stream(&entry(repo, &1, previous, known), max_concurrency: System.schedulers_online() * 2, timeout: :infinity, ordered: false)
          |> Enum.flat_map(fn {:ok, e} -> List.wrap(e) end)
          |> Enum.sort_by(&elem(&1, 0))

        files = Enum.filter(entries, &(elem(&1, 1) == :file))
        bytes = files |> Enum.map(&elem(&1, 6)) |> Enum.sum()
        stored = :counters.get(known.stored, 1)
        homes = for {rel, _, :home} <- sources, do: rel
        summary = %{files: length(entries), bytes: bytes, stored: stored, left_out: left_out, homes: homes, lepton: Lepton.Init.version()}
        if p = opts[:progress], do: p.({:files, length(entries)})
        {:ok, save_snapshot(repo, :data, summary, %{entries: entries})}
      after
        :ets.delete(known.seen)
        :ets.delete(previous)
      end
    else
      {:error, "there is no data partition (#{root}): Lepton is running live, not installed"}
    end
  end

  # Where the files come from: the partition, and each unlocked encrypted
  # home from where it is mounted. `{[{rel, abs, kind}], left_out}`.
  defp sources(root) do
    homes =
      for name <- ls(Path.join(root, "home")), Home.encrypted?(name), user = Users.get(name), user != nil, do: {name, user}

    {open, locked} = Enum.split_with(homes, fn {name, _} -> Home.unlocked?(name) end)
    sources = [{"", root, :persist}] ++ for({name, user} <- open, do: {"home/" <> name, Home.home_of(user), :home})
    {sources, for({name, _} <- locked, do: name)}
  end

  # Every path under `abs` (as `rel`), but those `skip` says: `{rel, abs, lstat}`.
  defp walk(abs, rel, skip) do
    case File.lstat(abs, time: :posix) do
      {:ok, st} ->
        here = if rel == "", do: [], else: [{rel, abs, st}]

        if st.type == :directory do
          here ++
            Enum.flat_map(ls(abs), fn name ->
              child = if rel == "", do: name, else: rel <> "/" <> name
              if skip.(child), do: [], else: walk(Path.join(abs, name), child, skip)
            end)
        else
          here
        end

      _ ->
        []
    end
  end

  # What a source's walk leaves out: on the partition, `skipped?/1` and the
  # unlocked encrypted homes' mount points (their files come from the
  # homes); in a home, its own rollback folders.
  defp skip_for({"", _, :persist}, sources) do
    homes = for {rel, _, :home} <- sources, into: MapSet.new(), do: rel
    fn child -> skipped?(child) or MapSet.member?(homes, child) end
  end

  defp skip_for({rel, _, :home}, _sources) do
    own = MapSet.new(@skip_top, &(rel <> "/" <> &1))
    fn child -> MapSet.member?(own, child) end
  end

  defp entry(repo, {rel, abs, st}, previous, known) do
    {mode, uid, gid} = {st.mode, st.uid, st.gid}

    case st.type do
      :directory ->
        {rel, :dir, mode, uid, gid, st.mtime}

      :symlink ->
        case :file.read_link_all(abs) do
          {:ok, target} -> {rel, :symlink, mode, uid, gid, st.mtime, IO.chardata_to_string(target)}
          _ -> nil
        end

      :regular ->
        case :ets.lookup(previous, rel) do
          [{^rel, {^rel, :file, _, _, _, mtime, size, inode, chunks}}] when mtime == st.mtime and size == st.size and inode == st.inode ->
            {rel, :file, mode, uid, gid, st.mtime, st.size, st.inode, chunks}

          _ ->
            case read_chunks(repo, abs, known) do
              {:ok, chunks, size} -> {rel, :file, mode, uid, gid, st.mtime, size, st.inode, chunks}
              # (gone, or unreadable: as `rsync`, left out)
              _ -> nil
            end
        end

      # (sockets, pipes, devices: made by the programs that use them)
      _ ->
        nil
    end
  end

  defp read_chunks(repo, path, known) do
    case :file.open(path, [:read, :raw, :binary]) do
      {:ok, fd} ->
        try do
          read_loop(repo, fd, known, [], 0)
        after
          :file.close(fd)
        end

      e ->
        e
    end
  end

  defp read_loop(repo, fd, known, acc, size) do
    case :file.read(fd, @chunk) do
      {:ok, data} -> read_loop(repo, fd, known, [put_chunk(repo, data, known) | acc], size + byte_size(data))
      :eof -> {:ok, acc |> Enum.reverse() |> merge_zeros(), size}
      e -> e
    end
  end

  # (a run of zero chunks as one: a big sparse image's empty space)
  defp merge_zeros([{:zero, a}, {:zero, b} | rest]), do: merge_zeros([{:zero, a + b} | rest])
  defp merge_zeros([c | rest]), do: [c | merge_zeros(rest)]
  defp merge_zeros([]), do: []

  # The files of this machine's last data snapshot, by path (unchanged ones
  # aren't read again): a table every reader looks in, not a copy for each.
  defp previous_files(repo) do
    host = Lepton.Sys.hostname()
    table = :ets.new(:backup_previous, [:public, :set, read_concurrency: true])

    with %{} = last <- repo |> list() |> Enum.filter(&(&1.kind == :data and &1.host == host)) |> List.last(),
         {:ok, %{entries: entries}} <- load(repo, last) do
      :ets.insert(table, for({rel, :file, _, _, _, _, _, _, _} = e <- entries, do: {rel, e}))
      table
    else
      _ -> table
    end
  end

  # -- restoring files ------------------------------------------------------------------------

  @doc """
  Write `entries` (a data snapshot's, or some of them) under `dest`, as
  they were: contents, modes, owners, times. `rel_fun` maps an entry's
  path to where it goes (nil: left out). `{:ok, count}` or `{:error, why}`.
  """
  def write_entries(repo, entries, rel_fun) do
    placed = for e <- entries, dest = rel_fun.(elem(e, 0)), dest != nil, do: {e, dest}

    results =
      placed
      |> Enum.reject(fn {e, _} -> elem(e, 1) == :dir end)
      |> Task.async_stream(fn {e, dest} -> write_entry(repo, e, dest) end, max_concurrency: System.schedulers_online() * 2, timeout: :infinity)
      |> Enum.flat_map(fn {:ok, r} -> List.wrap(r) end)

    case Enum.find(results, &match?({:error, _}, &1)) do
      nil ->
        # Folders last, deepest first: their times aren't changed by what is written into them.
        dirs = for {{_, :dir, _, _, _, _} = e, dest} <- placed, do: {e, dest}
        for {_, dest} <- dirs, do: File.mkdir_p(dest)
        for {{_, :dir, mode, uid, gid, mtime}, dest} <- Enum.sort_by(dirs, &(-String.length(elem(&1, 1)))), do: set_meta(dest, mode, uid, gid, mtime)
        {:ok, length(placed)}

      err ->
        err
    end
  end

  defp write_entry(repo, {_, :file, mode, uid, gid, mtime, size, _inode, chunks}, dest) do
    File.mkdir_p!(Path.dirname(dest))
    File.rm(dest)

    with {:ok, fd} <- :file.open(dest, [:write, :raw, :binary]) do
      result =
        try do
          Enum.reduce_while(chunks, :ok, fn
            {:zero, n}, :ok ->
              {:ok, _} = :file.position(fd, {:cur, n})
              {:cont, :ok}

            id, :ok ->
              case get_chunk(repo, id) do
                {:ok, data} -> {:cont, :file.write(fd, data)}
                err -> {:halt, err}
              end
          end)
          |> case do
            :ok ->
              # (zeros at the end: a hole up to the size, as the file was)
              {:ok, _} = :file.position(fd, size)
              :file.truncate(fd)

            err ->
              err
          end
        after
          :file.close(fd)
        end

      case result do
        :ok -> set_meta(dest, mode, uid, gid, mtime)
        {:error, why} -> {:error, "#{dest}: #{explain(why)}"}
      end
    else
      {:error, why} -> {:error, "#{dest}: #{explain(why)}"}
    end
  end

  defp write_entry(_repo, {_, :symlink, _mode, uid, gid, _mtime, target}, dest) do
    File.mkdir_p!(Path.dirname(dest))
    File.rm(dest)

    case File.ln_s(target, dest) do
      :ok ->
        # (a link's own owner: `chown -h`, which Erlang lacks)
        if uid != 0 or gid != 0, do: Lepton.Sys.shim("chown", ["-h", "#{uid}:#{gid}", dest])
        :ok

      {:error, why} ->
        {:error, "#{dest}: #{explain(why)}"}
    end
  end

  defp set_meta(path, mode, uid, gid, mtime) do
    # (owners first: changing them clears set-user-id bits)
    _ = File.chown(path, uid)
    _ = File.chgrp(path, gid)
    _ = File.chmod(path, mode &&& 0o7777)
    _ = File.touch(path, mtime)
    :ok
  end

  # -- OS snapshots ---------------------------------------------------------------------------

  @doc """
  Keep the OS partition's files (`[{name, data}]`, `BOOT/INFO` among
  them) in `repo`, unless a snapshot of the same build is there already.
  `{:ok, summary}` or `{:ok, :kept_already, summary}`.
  """
  def snapshot_os(repo, files) do
    info = files |> List.keyfind("BOOT/INFO", 0) |> then(fn {_, i} -> i; nil -> "" end)
    {release, build} = release_of(info)

    case Enum.find(list(repo), &(&1.kind == :os and &1.build == build and build != nil)) do
      nil ->
        known = known(repo)

        try do
          stored = for {name, data} <- files, do: {name, byte_size(data), split(data) |> Enum.map(&put_chunk(repo, &1, known))}
          summary = %{release: release, build: build, bytes: files |> Enum.map(&byte_size(elem(&1, 1))) |> Enum.sum(), stored: :counters.get(known.stored, 1)}
          {:ok, save_snapshot(repo, :os, summary, %{files: stored})}
        after
          :ets.delete(known.seen)
        end

      s ->
        {:ok, :kept_already, s}
    end
  end

  defp split(<<chunk::binary-size(@chunk), rest::binary>>) when rest != "", do: [chunk | split(rest)]
  defp split(data), do: [data]

  @doc "The release and build `BOOT/INFO` names: `{\"1.133.2\", \"0f9e8d7c6b5a\"}` (nil when it doesn't)."
  def release_of(info) do
    release = case Regex.run(~r/Lepton OS (\S+)/, info) do [_, r] -> r; _ -> nil end
    build = case Regex.run(~r/^build (\w+)$/m, info) do [_, b] -> b; _ -> nil end
    {release, build}
  end

  @doc "An OS snapshot's files: `{:ok, [{name, data}]}`."
  def os_files(repo, summary) do
    with {:ok, %{files: files}} <- load(repo, summary) do
      Enum.reduce_while(files, {:ok, []}, fn {name, _size, chunks}, {:ok, acc} ->
        case Enum.reduce_while(chunks, {:ok, []}, fn id, {:ok, parts} ->
               case get_chunk(repo, id) do
                 {:ok, d} -> {:cont, {:ok, [d | parts]}}
                 err -> {:halt, err}
               end
             end) do
          {:ok, parts} -> {:cont, {:ok, [{name, parts |> Enum.reverse() |> IO.iodata_to_binary()} | acc]}}
          err -> {:halt, err}
        end
      end)
      |> case do
        {:ok, list} -> {:ok, Enum.reverse(list)}
        err -> err
      end
    end
  end

  # -- forgetting -----------------------------------------------------------------------------

  @doc """
  Which snapshots a prune keeps (names): of each machine's data
  snapshots, all of the last 24 hours, and the last of each of the last
  `daily` days, `weekly` weeks and `monthly` months; the last `releases`
  OS snapshots.
  """
  def keep(snapshots, opts \\ []) do
    daily = opts[:daily] || 7
    weekly = opts[:weekly] || 5
    monthly = opts[:monthly] || 12
    releases = opts[:releases] || 10

    data =
      snapshots
      |> Enum.filter(&(&1.kind == :data))
      |> Enum.group_by(& &1.host)
      |> Enum.flat_map(fn {_host, list} ->
        by = fn fun, n -> list |> Enum.group_by(fun) |> Enum.map(fn {k, l} -> {k, List.last(Enum.sort_by(l, &Map.get(&1, :ms, &1.time * 1000)))} end) |> Enum.sort_by(&elem(&1, 0), :desc) |> Enum.take(n) |> Enum.map(&elem(&1, 1).name) end
        latest = list |> Enum.map(& &1.time) |> Enum.max()
        recent = for s <- list, s.time > latest - 86_400, do: s.name
        recent ++ by.(&day(&1.time), daily) ++ by.(&week(&1.time), weekly) ++ by.(&month(&1.time), monthly)
      end)

    os = snapshots |> Enum.filter(&(&1.kind == :os)) |> Enum.sort_by(& &1.time, :desc) |> Enum.take(releases) |> Enum.map(& &1.name)
    MapSet.new(data ++ os)
  end

  defp week(time) do
    d = Lepton.Time.local(time) |> DateTime.to_date()
    {y, w} = :calendar.iso_week_number(Date.to_erl(d))
    {y, w}
  end

  defp month(time), do: Lepton.Time.local(time) |> Calendar.strftime("%Y-%m")

  @doc """
  Forget the snapshots `keep/2` doesn't keep (or, with `only:`, just
  those names) and delete the chunks no snapshot left uses. `{:ok,
  forgotten, freed_bytes}`.
  """
  def prune(repo, opts \\ []) do
    snapshots = list(repo)
    gone = if only = opts[:only], do: Enum.filter(snapshots, &(&1.name in only)), else: (k = keep(snapshots, opts); Enum.reject(snapshots, &MapSet.member?(k, &1.name)))
    dir = Path.join(repo.path, "snapshots")
    for s <- gone, f <- [s.name <> ".info", s.name], do: File.rm(Path.join(dir, f))
    {:ok, length(gone), collect(repo)}
  end

  # Delete the chunks no snapshot uses (and half-written files); the bytes freed.
  defp collect(repo) do
    used =
      for s <- list(repo), {:ok, body} = load(repo, s), reduce: MapSet.new() do
        acc ->
          ids =
            case body do
              %{entries: es} -> for {_, :file, _, _, _, _, _, _, chunks} <- es, c <- chunks, is_binary(c), do: c
              %{files: fs} -> for {_, _, chunks} <- fs, c <- chunks, is_binary(c), do: c
            end

          Enum.reduce(ids, acc, &MapSet.put(&2, &1))
      end

    data = Path.join(repo.path, "data")

    for sub <- ls(data), name <- ls(Path.join(data, sub)), not MapSet.member?(used, name), reduce: 0 do
      freed ->
        path = Path.join([data, sub, name])
        size = case File.stat(path) do {:ok, %{size: s}} -> s; _ -> 0 end
        File.rm(path)
        freed + size
    end
  end

  # -- locking --------------------------------------------------------------------------------

  @doc """
  Run `fun` with the repository to itself (one `backup` at a time: a
  second waits for none, it says so). A lock older than a day is from a
  run that stopped: taken over.
  """
  def locked(repo, fun) do
    lock = Path.join(repo.path, "lock")
    stale? = match?({:ok, %{mtime: t}} when is_integer(t), File.stat(lock, time: :posix)) and elem(File.stat(lock, time: :posix), 1).mtime < System.os_time(:second) - 86_400
    if stale?, do: File.rm(lock)

    case File.open(lock, [:write, :exclusive]) do
      {:ok, f} ->
        IO.binwrite(f, "#{Lepton.Sys.hostname()} #{System.os_time(:second)}\n")
        File.close(f)

        try do
          fun.()
        after
          File.rm(lock)
        end

      {:error, :eexist} ->
        {:error, "another backup is using #{repo.path} (if none is, delete #{lock})"}

      {:error, why} ->
        {:error, "#{repo.path}: #{explain(why)}"}
    end
  end

  # -- helpers --------------------------------------------------------------------------------

  defp ls(dir) do
    case File.ls(dir) do
      {:ok, names} -> Enum.sort(names)
      _ -> []
    end
  end

  # Write a file whole or not at all (a drive pulled out half-way leaves a .tmp).
  defp write_atomic(path, data) do
    tmp = path <> ".#{System.unique_integer([:positive])}.tmp"

    with :ok <- File.write(tmp, data),
         :ok <- File.rename(tmp, path) do
      :ok
    else
      err -> File.rm(tmp); err
    end
  end

  @doc false
  def explain(why) when is_atom(why), do: :file.format_error(why) |> to_string()
  def explain(why) when is_binary(why), do: why
  def explain(why), do: inspect(why)
end
