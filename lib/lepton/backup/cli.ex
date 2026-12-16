defmodule Lepton.Backup.CLI do
  @moduledoc "`backup`: back up and roll back the data and OS partitions (`Lepton.Backup`)."

  alias Lepton.{Backup, Installer}
  alias Lepton.Backup.Rollback
  alias Lepton.Install.Disk
  alias Lepton.IO, as: LIO

  @usage "backup [now] [-q] | init [DIR] | on [DIR] | off | status | list | restore DATE|RELEASE|SNAPSHOT [-y] | restore SNAPSHOT PATH... [-t DIR] | os [RELEASE] [-y] | undo | cancel | prune   (all: [-r DIR] [--password-stdin])"

  def usage, do: @usage

  def run(args, ctx) do
    case parse(args, %{scheduled: false}, []) do
      {:error, why} ->
        LIO.err(ctx, "backup: #{why}\nusage: #{@usage}")
        2

      {opts, rest} ->
        case rest do
          [] when opts.scheduled == true -> scheduled(ctx)
          r when r in [[], ["now"]] -> now(ctx, opts)
          ["on" | dir] when length(dir) <= 1 -> turn_on(ctx, opts, List.first(dir))
          ["off"] -> turn_off(ctx)
          ["status"] -> status(ctx)
          ["init" | dir] when length(dir) <= 1 -> init(ctx, opts, List.first(dir))
          ["list"] -> list(ctx, opts)
          ["restore", what] -> rollback(ctx, opts, what)
          ["restore", what | paths] -> extract(ctx, opts, what, paths)
          ["os"] -> os_list(ctx, opts)
          ["os", what] -> os_restore(ctx, opts, what)
          ["undo"] -> undo(ctx)
          ["cancel"] -> cancel(ctx)
          ["prune"] -> prune(ctx, opts)
          _ -> (LIO.err(ctx, "usage: #{@usage}"); 2)
        end
    end
  end

  defp parse([], opts, rest), do: {opts, Enum.reverse(rest)}
  defp parse([f, v | t], opts, rest) when f in ["-r", "--repo"], do: parse(t, Map.put(opts, :repo, v), rest)
  defp parse([f, v | t], opts, rest) when f in ["-t", "--to"], do: parse(t, Map.put(opts, :to, v), rest)
  defp parse(["--repo=" <> v | t], opts, rest), do: parse(t, Map.put(opts, :repo, v), rest)
  defp parse(["--to=" <> v | t], opts, rest), do: parse(t, Map.put(opts, :to, v), rest)
  defp parse(["--scheduled" | t], opts, rest), do: parse(t, Map.put(opts, :scheduled, true), rest)
  defp parse(["-q" | t], opts, rest), do: parse(t, Map.put(opts, :quiet, true), rest)
  defp parse(["-y" | t], opts, rest), do: parse(t, Map.put(opts, :yes, true), rest)
  defp parse(["--password-stdin" | t], opts, rest), do: parse(t, Map.put(opts, :stdin, true), rest)
  defp parse([f], _opts, _rest) when f in ["-r", "--repo", "-t", "--to"], do: {:error, "#{f} needs a folder"}
  defp parse(["-" <> _ = f | _], _opts, _rest) when f != "-", do: {:error, "unknown option #{f}"}
  defp parse([a | t], opts, rest), do: parse(t, opts, [a | rest])

  # -- the repository -------------------------------------------------------------------------

  # The repository to use: -r DIR, else the backup drive plugged in.
  defp repo(ctx, opts) do
    path =
      case opts[:repo] do
        nil -> Backup.configured() || List.first(Backup.on_drives())
        dir -> Path.expand(dir, ctx.cwd)
      end

    case path && Backup.open(path) do
      nil -> {:error, "no backup drive is plugged in: plug in the one `backup init` made (or name its folder: -r DIR)"}
      {:ok, repo} -> {:ok, repo}
      {:locked, p} -> with {:ok, secret} <- secret(ctx, opts, "Password for the backups in #{p} (or their recovery key): "), do: Backup.unlock(p, secret)
      {:error, _} = e -> e
    end
  end

  defp secret(ctx, opts, prompt) do
    cond do
      opts[:stdin] ->
        case LIO.read_line(ctx) do
          line when is_binary(line) and line != "\n" -> {:ok, String.trim_trailing(line, "\n")}
          _ -> {:error, "no password on standard input"}
        end

      ctx.tty ->
        case Lepton.Setup.read_secret(ctx, prompt) do
          s when is_binary(s) and s != "" -> {:ok, s}
          _ -> {:error, "cancelled"}
        end

      true ->
        {:error, "a password is needed: run it in a terminal, or give it with --password-stdin"}
    end
  end

  defp confirm(_ctx, %{yes: true}, _question), do: :ok

  defp confirm(ctx, _opts, question) do
    if ctx.tty do
      LIO.write(ctx, question <> " Type 'yes' to go on: ")

      case LIO.read_line(ctx) do
        line when is_binary(line) -> if String.trim(line) == "yes", do: :ok, else: {:error, "nothing was changed"}
        _ -> {:error, "nothing was changed"}
      end
    else
      {:error, "not in a terminal: add -y to go on without asking"}
    end
  end

  defp fail(ctx, why) do
    LIO.err(ctx, "backup: #{why}")
    1
  end

  # -- backup init ----------------------------------------------------------------------------

  defp init(ctx, opts, dir) do
    dir =
      case dir do
        nil ->
          case Lepton.Media.mounted() do
            [%{dir: d}] -> {:ok, d}
            [] -> {:error, "no drive is plugged in: plug one in (it's mounted on /media), or name a folder: backup init DIR"}
            many -> {:error, "more than one drive is plugged in: name one: backup init #{Enum.map_join(many, " | ", & &1.dir)}"}
          end

        d ->
          {:ok, Path.expand(d, ctx.cwd)}
      end

    with {:ok, dir} <- dir,
         true <- File.dir?(dir) || {:error, "#{dir} isn't a folder"},
         {:ok, password} <- new_password(ctx, opts),
         {:ok, repo, recovery} <- Backup.init(dir, password) do
      LIO.puts(ctx, """
      Backups go to #{repo.path} from now on: `backup` makes one.

      They are encrypted. Their password opens them on any machine; so does
      this recovery key, if the password is forgotten. Write it down and keep
      it apart from the drive:

          \e[1m#{recovery}\e[0m

      On this machine `backup` doesn't ask for the password: the key is kept
      on the data partition. Backups are made when you run `backup`; to have
      one made every day on its own (while this drive is plugged in), and the
      release kept before each upgrade: backup on
      """)

      0
    else
      {:error, why} -> fail(ctx, why)
    end
  end

  defp new_password(ctx, opts) do
    if opts[:stdin] do
      secret(ctx, opts, "")
    else
      with {:ok, one} <- secret(ctx, opts, "A password for the backups: "),
           {:ok, two} <- secret(ctx, opts, "The password again: ") do
        if one == two, do: {:ok, one}, else: {:error, "the two passwords differ"}
      end
    end
  end

  # -- backup (now) ---------------------------------------------------------------------------

  defp now(ctx, opts) do
    say = fn text -> unless opts[:quiet], do: LIO.puts(ctx, text) end

    with {:ok, repo} <- repo(ctx, opts) do
      result =
        Backup.locked(repo, fn ->
          say.("Backing up the data partition to #{repo.path}...")

          with {:ok, s} <- Backup.snapshot_data(repo) do
            Backup.set_last(s.time)
            say.("Backed up #{s.files} files and folders (#{Disk.human(s.bytes)}, #{Disk.human(s.stored)} of it new): #{Backup.when_text(s.time)}.")
            for name <- s.left_out, do: LIO.err(ctx, "backup: #{name}'s home is encrypted and locked: left out (it's backed up while #{name} is logged in, or after `home unlock #{name}`)")
            os(ctx, repo, say)
            {:ok, n, freed} = Backup.prune(repo)
            if n > 0, do: say.("Forgot #{n} older snapshot#{if n > 1, do: "s"} (#{Disk.human(freed)} freed).")
            :ok
          end
        end)

      case result do
        :ok -> 0
        {:error, why} -> fail(ctx, why)
      end
    else
      {:error, why} -> fail(ctx, why)
    end
  end

  # The OS partition's release, once per build.
  defp os(ctx, repo, say) do
    case Installer.installed() do
      nil ->
        :ok

      {disk, existing} ->
        case keep(repo, disk, existing) do
          {:ok, s} -> say.("Kept Lepton #{s.release} (build #{s.build}), the release installed: `backup os #{s.release}` goes back to it.")
          {:ok, :kept_already, _} -> :ok
          {:error, why} -> LIO.err(ctx, "backup: the OS partition wasn't backed up: #{why}")
        end
    end
  end

  defp keep(repo, disk, existing) do
    with {:ok, files} <- Installer.read_os(disk, existing), do: Backup.snapshot_os(repo, files)
  end

  @doc """
  Before an upgrade (`lepton-install`), when backups are on (or `force`:
  before `backup os` puts another release back): keep the release being
  replaced, in the backup drive's repository if one is plugged in (and
  opens without a password), else in the local one on the data partition
  (its last three releases). Never stops the upgrade.
  """
  def keep_release(ctx, disk, existing, force \\ false) do
    if force or Backup.on?(), do: keep_release!(ctx, disk, existing), else: :ok
  end

  defp keep_release!(ctx, disk, existing) do
    repo =
      Enum.find_value(Enum.uniq(Enum.reject([Backup.configured() | Backup.on_drives()], &is_nil/1)), fn p -> case Backup.open(p) do {:ok, r} -> r; _ -> nil end end) ||
        case Backup.local() do {:ok, r} -> r; _ -> nil end

    result =
      if repo do
        Backup.locked(repo, fn ->
          r = keep(repo, disk, existing)
          if repo.local, do: Backup.prune(repo, releases: 3)
          r
        end)
      else
        {:error, "no place to keep it"}
      end

    case result do
      {:ok, s} -> LIO.puts(ctx, "\e[1;36m==>\e[0m Kept Lepton #{s.release} (build #{s.build}) in #{repo.path}: `backup os #{s.release}` goes back to it")
      {:ok, :kept_already, s} -> LIO.puts(ctx, "\e[1;36m==>\e[0m Lepton #{s.release} is kept already in #{repo.path}: `backup os #{s.release}` goes back to it")
      {:error, why} -> LIO.err(ctx, "lepton-install: the release installed now wasn't kept (#{why}); upgrading all the same")
    end

    :ok
  rescue
    e -> LIO.err(ctx, "lepton-install: the release installed now wasn't kept (#{Exception.message(e)}); upgrading all the same"); :ok
  end

  # -- on, off, status ------------------------------------------------------------------------

  defp turn_on(ctx, opts, dir) do
    opts = if dir, do: Map.put(opts, :repo, dir), else: opts

    with {:ok, repo} <- repo(ctx, opts),
         :ok <- Backup.turn_on(repo) do
      LIO.puts(ctx, """
      Backups are on, to #{repo.path}: one is made every day while its drive is
      plugged in (cron checks every hour), and the release installed is kept
      before each upgrade. `backup off` turns them off.\
      """)

      unless Lepton.Services.enabled?("cron"), do: LIO.err(ctx, "backup: the cron service is off, so nothing runs on its own: sudo svc enable --now cron")
      0
    else
      {:error, why} -> fail(ctx, why)
    end
  end

  defp turn_off(ctx) do
    Backup.turn_off()
    LIO.puts(ctx, "Backups are off: none is made on its own (`backup` still makes one). The backups made are kept.")
    0
  end

  defp status(ctx) do
    if Backup.on?() do
      s = Backup.settings()
      where = Backup.configured()
      LIO.puts(ctx, "Backups are on, to #{s["path"]}" <> if(where, do: "", else: " (its drive isn't plugged in now)") <> ".")
    else
      LIO.puts(ctx, "Backups are off (`backup on` turns them on).")
    end

    case Backup.last() do
      nil -> LIO.puts(ctx, "No backup was made here yet.")
      t -> LIO.puts(ctx, "The last backup: #{Backup.when_text(t)}.")
    end

    with {name, at} <- Rollback.pending(), do: LIO.puts(ctx, "At the next start the data partition is rolled back to #{at} (#{name}); `backup cancel` stops it.")
    0
  end

  # cron, every hour (/etc/crontab): a backup when they're on, a day has
  # passed since the last, and the drive is plugged in; else nothing, quietly.
  defp scheduled(ctx) do
    due? = case Backup.last() do nil -> true; t -> System.os_time(:second) - t >= 23 * 3600 end

    with true <- Backup.on?() and due?,
         path when is_binary(path) <- Backup.configured() do
      now(ctx, %{quiet: true, repo: path})
    else
      _ -> 0
    end
  end

  # -- backup list ----------------------------------------------------------------------------

  defp list(ctx, opts) do
    with {:ok, repo} <- repo(ctx, opts) do
      snapshots = Backup.list(repo)
      LIO.puts(ctx, "Backups in #{repo.path}:")
      if snapshots == [], do: LIO.puts(ctx, "  none yet: `backup` makes one")

      for {s, i} <- Enum.with_index(snapshots, 1) do
        what =
          case s.kind do
            :data -> "data  #{s.files} files and folders, #{Disk.human(s.bytes)} (#{Disk.human(s.stored)} new)" <> if(s.left_out != [], do: "; locked homes left out: #{Enum.join(s.left_out, ", ")}", else: "")
            :os -> "OS    Lepton #{s.release} (build #{s.build})" <> if(s.release == Lepton.Init.version(), do: ", running now", else: "")
          end

        LIO.puts(ctx, String.pad_leading(to_string(i), 4) <> "  #{Backup.when_text(s.time)}  #{what}")
      end

      with {name, at} <- Rollback.pending(), do: LIO.puts(ctx, "\nAt the next start the data partition is rolled back to #{at} (#{name}); `backup cancel` stops it.")
      0
    else
      {:error, why} -> fail(ctx, why)
    end
  end

  # -- backup restore -------------------------------------------------------------------------

  # A release (1.133.1): Lepton put back on the OS partition (`backup os`).
  defp rollback(ctx, opts, what) do
    if Regex.match?(~r/^\d+\.\d+\.\d+$/, what) do
      os_restore(ctx, opts, what)
    else
      with {:ok, repo} <- repo(ctx, opts),
           {:ok, s} <- Backup.find(Backup.list(repo), what) do
        if s.kind == :os, do: os_restore(ctx, opts, s.build), else: rollback_data(ctx, opts, repo, s)
      else
        {:error, why} -> fail(ctx, why)
      end
    end
  end

  defp rollback_data(ctx, opts, repo, s) do
    with :ok <- confirm(ctx, opts, "Roll the data partition back to the backup of #{Backup.when_text(s.time)}? It happens at the next start; what changed since is put aside (`backup undo` brings it back)."),
         _ <- LIO.puts(ctx, "Restoring #{s.files} files and folders..."),
         {:ok, r} <- Rollback.stage(repo, s) do
      for name <- r.locked, do: LIO.err(ctx, "backup: #{name}'s home is encrypted and locked: it stays as it is (unlock it, `home unlock #{name}`, then run this again to roll it back too)")

      LIO.puts(ctx, """
      Ready: the data partition goes back to #{Backup.when_text(s.time)} at the next start.
      Restart now (sudo reboot); `backup cancel` stops it.\
      """)

      0
    else
      {:error, why} -> fail(ctx, why)
    end
  end

  # Some files, out of a snapshot, into a folder.
  defp extract(ctx, opts, what, paths) do
    dest = Path.expand(opts[:to] || "restored", ctx.cwd)

    with {:ok, repo} <- repo(ctx, opts),
         {:ok, s} <- Backup.find(Backup.list(repo), what),
         :ok <- if(s.kind == :data, do: :ok, else: {:error, "#{what} is a release of Lepton, not files"}),
         {:ok, %{entries: entries}} <- Backup.load(repo, s) do
      wanted = Enum.map(paths, &in_snapshot(&1, ctx.cwd, entries))

      picked =
        Enum.filter(entries, fn e ->
          rel = elem(e, 0)
          Enum.any?(wanted, &(&1 == "" or rel == &1 or String.starts_with?(rel, &1 <> "/")))
        end)

      if picked == [] do
        fail(ctx, "nothing in that snapshot is called #{Enum.join(paths, " or ")}")
      else
        case Backup.write_entries(repo, picked, &Path.join(dest, &1)) do
          {:ok, n} -> (LIO.puts(ctx, "Restored #{n} files and folders to #{dest}"); 0)
          {:error, why} -> fail(ctx, why)
        end
      end
    else
      {:error, why} -> fail(ctx, why)
    end
  end

  # A path as the snapshot names it: where it is now (/home/alice/notes ->
  # home/alice/notes), or as the snapshot has it.
  @places [{"/persist", ""}, {"/var/lib/lepton", "lepton"}, {"/var/www", "www"}, {"/root", "root"}, {"/home", "home"}, {"/srv", "srv"}, {"/etc", "etc"}]

  @doc false
  def in_snapshot(path, cwd, entries) do
    trimmed = String.trim_trailing(path, "/")

    if not String.starts_with?(path, "/") and Enum.any?(entries, &(elem(&1, 0) == trimmed)) do
      trimmed
    else
      full = Path.expand(path, cwd)

      Enum.find_value(@places, full, fn {place, rel} ->
        cond do
          full == place -> rel
          String.starts_with?(full, place <> "/") -> Path.join(rel, String.replace_prefix(full, place <> "/", "")) |> String.trim_leading("/")
          true -> nil
        end
      end)
    end
  end

  # -- backup os ------------------------------------------------------------------------------

  # The releases kept: the backup drive's, then the local ones.
  defp releases(ctx, opts) do
    drive = case repo(ctx, opts) do {:ok, r} -> [r]; _ -> [] end
    local = if opts[:repo], do: [], else: (case Backup.local() do {:ok, r} -> [r]; _ -> [] end)

    for repo <- drive ++ local, s <- Backup.list(repo), s.kind == :os do
      {repo, s}
    end
    |> Enum.uniq_by(fn {_, s} -> s.build end)
    |> Enum.sort_by(fn {_, s} -> s.time end)
  end

  defp os_list(ctx, opts) do
    case releases(ctx, opts) do
      [] ->
        LIO.puts(ctx, "No release of Lepton is kept yet: `backup` keeps the one installed, and an upgrade (lepton-install) the one it replaces.")

      list ->
        LIO.puts(ctx, "Releases of Lepton kept (`backup os RELEASE` goes back to one):")

        for {{repo, s}, i} <- Enum.with_index(list, 1) do
          here = if s.release == Lepton.Init.version(), do: "  (running now)", else: ""
          LIO.puts(ctx, String.pad_leading(to_string(i), 4) <> "  #{s.release}  build #{s.build}  kept #{Backup.when_text(s.time)} in #{repo.path}#{here}")
        end
    end

    0
  end

  defp os_restore(ctx, opts, what) do
    list = releases(ctx, opts)

    found =
      Enum.find(list, fn {_, s} -> s.release == what end) ||
        case Enum.filter(list, fn {_, s} -> s.build && String.starts_with?(s.build, what) or String.starts_with?(s.name, what) end) do
          [one] -> one
          _ -> if Regex.match?(~r/^\d+$/, what), do: Enum.at(list, String.to_integer(what) - 1)
        end

    with {:found, {repo, s}} <- if(found, do: {:found, found}, else: {:error, "no release #{what} is kept (backup os lists them)"}),
         {:found, {disk, existing}} <- (case Installer.installed() do nil -> {:error, "Lepton isn't installed here (it's running live)"}; i -> {:found, i} end),
         :ok <- confirm(ctx, opts, "Put Lepton #{s.release} (build #{s.build}) back on #{disk.path}'s OS partition? Your files aren't touched."),
         _ <- keep_release(ctx, disk, existing, true),
         {:ok, files} <- Backup.os_files(repo, s),
         {:ok, _build} <- Installer.write_os_files(ctx, disk, existing, files) do
      LIO.puts(ctx, "Lepton #{s.release} is on the OS partition: it starts at the next start (sudo reboot).")
      0
    else
      {:error, why} -> fail(ctx, why)
    end
  end

  # -- undo, cancel, prune --------------------------------------------------------------------

  defp undo(ctx) do
    case Rollback.undo() do
      {:ok, _stamp} ->
        LIO.puts(ctx, "At the next start the data partition goes back to how it was before the rollback (sudo reboot); `backup cancel` stops it.")
        0

      {:error, why} ->
        fail(ctx, why)
    end
  end

  defp cancel(ctx) do
    case Rollback.cancel() do
      :ok -> (LIO.puts(ctx, "The rollback was cancelled: nothing changes at the next start."); 0)
      {:error, why} -> fail(ctx, why)
    end
  end

  defp prune(ctx, opts) do
    with {:ok, repo} <- repo(ctx, opts),
         {:ok, n, freed} <- Backup.locked(repo, fn -> Backup.prune(repo) end) do
      LIO.puts(ctx, "Forgot #{n} snapshot#{if n != 1, do: "s"} (#{Disk.human(freed)} freed).")
      0
    else
      {:error, why} -> fail(ctx, why)
    end
  end
end
