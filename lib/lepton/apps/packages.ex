defmodule Lepton.Apps.Packages do
  @moduledoc """
  Any Alpine package as an app: `app search`, `app info`, `app install
  PACKAGE` for the ~28,000 packages of Alpine's `main` and `community`,
  beside the apps Lepton defines itself (Firefox, PostgreSQL, ...).

  A package installed this way is an app like the others
  (`Lepton.Apps`): it and what it depends on, unpacked in
  `/var/lib/lepton/apps/NAME`, updated with `app update`, removed with
  `app remove`. Its definition is made from the package index and kept
  in `/var/lib/lepton/apps/.packages/NAME` (outside the app's folder,
  which an update replaces): the package, and the commands it provides
  (the index's `cmd:` entries). A terminal comes from the image's
  util-linux `script`.

  **Its commands** are Lepton commands from then on: typed at the
  prompt, they run the program (`Lepton.Apps.Terminal`: under `script`
  on a terminal, a plain process in a pipe), as the user, with the app's
  libraries. One with the name of a Lepton command doesn't replace it
  (`app run PACKAGE COMMAND` runs it anyway).

  What doesn't come along: what the package's install scripts would do
  (users and groups it makes, files it writes in `/etc`), and services
  (OpenRC): a daemon has to be started by hand. Lepton's own apps
  (Firefox, PostgreSQL) have definitions that do those things.
  """

  alias Lepton.{Alpine, Apps}

  # Not into: busybox (Lepton has its own), the base layout and apk, OpenRC.
  @exclude ~r/^(busybox.*|alpine-baselayout.*|alpine-keys|alpine-release|apk-tools.*|openrc.*|.*-openrc|ifupdown-ng.*|mdev-conf)$/

  defp defs_dir, do: Path.join(Apps.root(), ".packages")
  defp def_file(name), do: Path.join(defs_dir(), name)

  @doc "The package index, cached for a day in the apps' folder."
  def index, do: Alpine.index(Alpine.branch(), cache: Path.join(Apps.root(), ".index"))

  @doc "Is `name` a package installed as an app (not one of Lepton's own apps)?"
  def generic?(name), do: Apps.get_builtin(name) == nil and File.exists?(def_file(name))

  # A graphical program: one that uses Qt or GTK (its packages, or, for
  # one installed before this was looked at, the libraries in its folder).
  @gui_toolkits ~w(qt6-qtbase qt5-qtbase gtk+3.0 gtk4.0 gtk+2.0)
  @gui_fonts ~w(font-dejavu)

  # Packages that come with one installed as an app, beside what it
  # depends on: Alpine splits off parts that the program is incomplete
  # without. nmap: its scripting engine (-sV, -sC, -A stop at once
  # without nse_main.lua and the libraries); Wireshark: tshark, its
  # command-line capture (an app of its own would be a second copy of
  # Wireshark's 600 MB of libraries).
  @companions %{"nmap" => ~w(nmap-nselibs nmap-scripts), "wireshark" => ~w(tshark)}

  @doc "The packages that come with package `name` installed as an app (nmap's scripts, Wireshark's tshark)."
  def companions(name), do: Map.get(@companions, name, [])

  @doc """
  The app definition of an installed package, or nil. (Installed before
  its commands were looked for in the packages built with it, as
  yt-dlp's are: the program named after it, if it has one.)
  """
  def definition(name) do
    with {:ok, bin} <- File.read(def_file(name)),
         %{} = d <- safe_term(bin) do
      gui = Map.get_lazy(d, :gui, fn -> gui_files?(Apps.dir(name)) end)
      gtk = Map.get_lazy(d, :gtk, fn -> gtk_files?(Apps.dir(name)) end)

      %{
        title: name,
        summary: d.description || name,
        # (and its manual pages, with mandoc to show them: man CMD; and
        # for a graphical one, fonts: Alpine's GUI programs bring none)
        packages: [name | companions(name)] ++ with_docs(Map.get(d, :docs, [])) ++ if(gui, do: @gui_fonts, else: []),
        exclude: @exclude,
        # (GTK's images: gdk-pixbuf's and librsvg's as Firefox has them, Apps.gtk_pins/0)
        pins: if(gtk, do: Apps.gtk_pins(), else: %{}),
        main: name,
        # (a graphical one's program of its name, which the desktop opens: GIMP's gimp)
        exe: if(gui, do: window_program(name)),
        # (GTK's setup, as for Firefox: its settings' schemas, image loaders, input methods)
        gtk: gtk,
        gui: gui,
        generic: true,
        commands: if(d.commands == [] and program(name, name) != nil, do: [name], else: d.commands)
      }
    else
      _ -> nil
    end
  end

  defp gui?(index, pkg) do
    case Alpine.resolve(index, [pkg.name | companions(pkg.name)], @exclude) do
      {:ok, pkgs} -> Enum.any?(pkgs, &(&1.name in @gui_toolkits))
      _ -> false
    end
  end

  # Its program named after it, relative to its folder (Apps.launch/3), or nil.
  defp window_program(name) do
    case program(name, name) do
      nil -> nil
      path -> Path.relative_to(path, Apps.dir(name))
    end
  end

  # A GTK program: one that uses GTK (the packages it brings).
  @gtk_toolkits ~w(gtk+3.0 gtk4.0 gtk+2.0)
  defp gtk?(index, pkg) do
    case Alpine.resolve(index, [pkg.name | companions(pkg.name)], @exclude) do
      {:ok, pkgs} -> Enum.any?(pkgs, &(&1.name in @gtk_toolkits))
      _ -> false
    end
  end

  defp gtk_files?(prefix) do
    Enum.any?(~w(libgtk-3.so.0 libgtk-4.so.1 libgtk-x11-2.0.so.0), &File.exists?(Path.join([prefix, "usr/lib", &1])))
  end

  defp gui_files?(prefix) do
    Enum.any?(~w(libQt6Gui.so.6 libQt5Gui.so.5 libgtk-3.so.0 libgtk-4.so.1 libgtk-x11-2.0.so.0), &File.exists?(Path.join([prefix, "usr/lib", &1])))
  end

  defp with_docs([]), do: []
  defp with_docs(docs), do: docs ++ ["mandoc"]

  # The definition, made from the index: the package's description and
  # commands, and its manual pages' packages (`yt-dlp-doc`: the -doc of
  # it and of the source it's built from, those the index has).
  defp write_def(name, index, pkg) do
    docs = Enum.uniq(for(base <- [name, pkg.origin], is_binary(base), doc = base <> "-doc", Map.has_key?(index.packages, doc), do: doc))
    File.mkdir_p!(defs_dir())
    File.write!(def_file(name), :erlang.term_to_binary(%{description: pkg.description, commands: commands_of(index, pkg), url: pkg.url, docs: docs, gui: gui?(index, pkg), gtk: gtk?(index, pkg)}))
  end

  @doc """
  A package installed before its manual pages came along (its definition
  has no `docs`): its definition made again from `index`, so `app update`
  brings them. `true` if it was.
  """
  def add_docs(name, index) do
    with {:ok, bin} <- File.read(def_file(name)),
         %{} = d <- safe_term(bin),
         false <- Map.has_key?(d, :docs),
         %Alpine.Pkg{} = pkg <- index.packages[name] do
      write_def(name, index, pkg)
      true
    else
      _ -> false
    end
  end

  # -- manual pages ------------------------------------------------------------------------------

  @doc """
  Package `pkg`'s own manual page for `cmd` (its -doc package's, in
  `usr/share/man`), section 1 first, then 8, 6, any other: a path, or nil.
  """
  def man_page(pkg, cmd) do
    dir = Path.join(Apps.dir(pkg), "usr/share/man")

    Enum.find_value(["1", "8", "6", "*"], fn s ->
      Path.wildcard(Path.join(dir, "man#{s}/#{cmd}.[0-9]*")) |> Enum.sort() |> List.first()
    end)
  end

  @doc """
  The package's manual page for `cmd`, formatted by its mandoc for
  `width` columns: `{:ok, text}` (bold and underlined as ANSI when
  `color?`), or `:error` (no page, or no mandoc).
  """
  def man_text(pkg, cmd, width, color?) do
    prefix = Apps.dir(pkg)
    mandoc = Path.join(prefix, "usr/bin/mandoc")

    with page when page != nil <- man_page(pkg, cmd),
         true <- File.exists?(mandoc),
         {out, 0} <- run_mandoc(prefix, mandoc, page, width) do
      {:ok, overstrike(out, color?)}
    else
      _ -> :error
    end
  end

  defp run_mandoc(prefix, mandoc, page, width) do
    if Lepton.Sys.native?(), do: Apps.musl_path(prefix)
    env = [{~c"LD_LIBRARY_PATH", String.to_charlist(Enum.map_join(["usr/lib", "lib"], ":", &Path.join(prefix, &1)))}]
    port = Port.open({:spawn_executable, mandoc}, [:binary, :exit_status, args: ["-T", "utf8", "-O", "width=#{width}", page], env: env])
    collect(port, [])
  rescue
    _ -> :error
  end

  defp collect(port, acc) do
    receive do
      {^port, {:data, d}} -> collect(port, [acc, d])
      {^port, {:exit_status, s}} -> {IO.iodata_to_binary(acc), s}
    after
      10_000 -> :error
    end
  end

  @doc """
  A terminal formatter's overstrikes (`X BS X` bold, `_ BS X` underlined,
  as nroff and mandoc write them) as ANSI bold and underline, or plain.
  """
  def overstrike(text, color?) do
    text
    |> String.split("\n")
    |> Enum.map_join("\n", fn line ->
      runs = Regex.scan(~r/_\x08(.)|(.)\x08\2|(.)/us, line) |> Enum.map(&style/1)
      if color?, do: ansi(runs), else: Enum.map_join(runs, fn {_, c} -> c end)
    end)
  end

  defp style([_, u]), do: {:u, u}
  defp style([_, "", b]), do: {:b, b}
  defp style([_, "", "", c]), do: {nil, c}

  defp ansi(runs) do
    runs
    |> Enum.chunk_by(&elem(&1, 0))
    |> Enum.map_join(fn [{s, _} | _] = chunk ->
      text = Enum.map_join(chunk, &elem(&1, 1))

      case s do
        :b -> "\e[1m" <> text <> "\e[22m"
        :u -> "\e[4m" <> text <> "\e[24m"
        nil -> text
      end
    end)
  end

  defp safe_term(bin) do
    :erlang.binary_to_term(bin, [:safe])
  rescue
    _ -> nil
  end

  @doc "The packages installed this way."
  def names do
    case File.ls(defs_dir()) do
      {:ok, names} -> names |> Enum.filter(&Apps.installed?/1) |> Enum.sort()
      _ -> []
    end
  end

  @doc """
  Install package `name` (and what it needs) as an app. `say` reports
  progress. `:ok` or `{:error, message}`; `index:` supplies the index
  (tests).
  """
  def install(name, say \\ fn _ -> :ok end, opts \\ []) do
    # (Apps.install says it reads the index; this one comes from the cache)
    with {:ok, index} <- if(opts[:index], do: {:ok, opts[:index]}, else: index()),
         %Alpine.Pkg{} = pkg <- index.packages[name] || {:error, not_found(index, name)} do
      File.mkdir_p!(defs_dir())
      write_def(name, index, pkg)
      forget_commands()
      say.(caution())

      case Apps.install(name, say) do
        :ok ->
          forget_commands()
          install_etc(name)
          link_share(name)
          :ok

        error ->
          File.rm(def_file(name))
          forget_commands()
          error
      end
    end
  end

  @caution "Note: Alpine's programs run on Lepton as they are; not all of them work, graphical (GUI) apps especially."

  @doc "What `app install` says before installing a package: not everything works."
  def caution, do: @caution

  @doc """
  The commands package `pkg` brings: its own `cmd:` entries, and those of
  the packages it installs that are built from the same source (Alpine's
  origin): `yt-dlp` is a package with no files of its own, its program
  being in `yt-dlp-core`.
  """
  def commands_of(index, %Alpine.Pkg{} = pkg) do
    same =
      case Alpine.resolve(index, [pkg.name | companions(pkg.name)], @exclude) do
        {:ok, pkgs} -> Enum.filter(pkgs, &(&1.name == pkg.name or (pkg.origin != nil and &1.origin == pkg.origin)))
        _ -> [pkg]
      end

    same |> Enum.flat_map(&Alpine.commands/1) |> Enum.uniq() |> Enum.sort()
  end

  defp not_found(index, name) do
    case Alpine.search(index, [name]) |> Enum.take(5) do
      [] -> "no package called #{name} (app search WORDS looks for one)"
      close -> "no package called #{name}; did you mean: #{Enum.map_join(close, ", ", & &1.name)}? (app search #{name})"
    end
  end

  @doc """
  The package's own settings files (its `etc/`) put in `/etc`, where its
  programs look for them, each only if `/etc` has no such file: yours,
  and Lepton's, are left alone. On an installed system `/etc` keeps them
  (`Lepton.Persist.Etc`), and your edits to them. Returns the files
  copied.
  """
  def install_etc(name, target \\ "/etc") do
    src = Path.join(Apps.dir(name), "etc")

    for file <- Path.wildcard(Path.join(src, "**/*"), match_dot: true),
        {:ok, %{type: type}} = File.lstat(file),
        type != :directory,
        rel = Path.relative_to(file, src),
        dest = Path.join(target, rel),
        not match?({:ok, _}, File.lstat(dest)) do
      File.mkdir_p(Path.dirname(dest))

      case type do
        :symlink -> File.ln_s(elem(File.read_link(file), 1), dest)
        _ -> File.cp(file, dest)
      end

      rel
    end
  end

  @doc """
  The data package `name` keeps in `usr/share` (`fortune`'s cookies,
  dictionaries, a game's levels), where its programs look for it: they
  were built to read `/usr/share/...`, and it is in the app's folder.
  Each folder or file `/usr/share` lacks becomes a link into the app's
  (a folder it has, `man`, is looked into in turn); Lepton's own, and
  another app's, are left alone. Lepton's `/usr` is made at every start:
  `restore_etc/0` links them again. Returns the paths linked.
  """
  def link_share(name, target \\ "/usr/share") do
    link_into(Path.join(Apps.dir(name), "usr/share"), target)
  end

  defp link_into(src, dest) do
    case File.ls(src) do
      {:ok, names} ->
        Enum.flat_map(Enum.sort(names), fn n ->
          from = Path.join(src, n)
          to = Path.join(dest, n)

          case File.lstat(to) do
            {:error, :enoent} ->
              File.mkdir_p(dest)
              if File.ln_s(from, to) == :ok, do: [to], else: []

            {:ok, %{type: :directory}} ->
              if File.dir?(from) and not symlink?(from), do: link_into(from, to), else: []

            _ ->
              []
          end
        end)

      _ ->
        []
    end
  end

  defp symlink?(path), do: match?({:ok, %{type: :symlink}}, File.lstat(path))

  @doc "The links `link_share/2` made into package `name`'s folder, removed (after `app remove`)."
  def unlink_share(name, target \\ "/usr/share") do
    prefix = Path.join(Apps.dir(name), "usr/share") <> "/"
    unlink_into(target, prefix)
  end

  defp unlink_into(dir, prefix) do
    case File.ls(dir) do
      {:ok, names} ->
        for n <- names, path = Path.join(dir, n) do
          case File.read_link(path) do
            {:ok, to} -> if String.starts_with?(to, prefix), do: File.rm(path)
            _ -> if File.dir?(path) and not symlink?(path), do: unlink_into(path, prefix)
          end
        end

        :ok

      _ ->
        :ok
    end
  end

  @doc "At boot: every installed package's settings files that /etc lacks (on the live ISO, or with /etc not layered), and its data in /usr/share."
  def restore_etc do
    for name <- names() do
      install_etc(name)
      link_share(name)
    end

    :ok
  rescue
    _ -> :ok
  end

  @doc "Forget package `name`'s definition (after `app remove`)."
  def forget(name) do
    File.rm(def_file(name))
    forget_commands()
  end

  # -- commands ----------------------------------------------------------------------------------------

  @doc """
  The Lepton command `cmd` would be, if an installed package provides it
  and no Lepton command has its name: `{:ok, command}` or `:error`.
  """
  def command(cmd) do
    case Map.get(commands(), cmd) do
      nil ->
        :error

      pkg ->
        {:ok, %{name: cmd, summary: "#{cmd}, from the #{pkg} package (app info #{pkg})", usage: nil, aliases: [], package: pkg,
                fun: fn args, ctx -> run(pkg, cmd, args, ctx) end}}
    end
  end

  @doc "`%{command => package}` for the installed packages (read once, until one is installed or removed)."
  def commands do
    case :persistent_term.get({__MODULE__, :commands}, nil) do
      nil ->
        # (and the commands Lepton's own apps name, once installed: mesa's eglinfo)
        own = for {name, d} <- Apps.builtin(), cmd <- Map.get(d, :commands, []), Apps.installed?(name), into: %{}, do: {cmd, name}
        map = for name <- names(), d = definition(name), cmd <- d.commands, into: own, do: {cmd, name}
        :persistent_term.put({__MODULE__, :commands}, map)
        map

      map ->
        map
    end
  end

  @doc "Read the installed apps' commands again (an app was installed)."
  def refresh, do: forget_commands()

  defp forget_commands do
    :persistent_term.erase({__MODULE__, :commands})
    :persistent_term.erase({Lepton.Commands, :cache})
  end

  @bin_dirs ~w(usr/bin bin usr/sbin sbin usr/local/bin usr/libexec)

  @doc "Where package `pkg`'s command `cmd` is in its folder, or nil."
  def program(pkg, cmd) do
    prefix = Apps.dir(pkg)
    Enum.find_value(@bin_dirs, fn d -> (p = Path.join([prefix, d, cmd])) && File.exists?(p) && p end)
  end

  @doc "Run package `pkg`'s command `cmd` with `args` for `ctx`; the exit status."
  def run(pkg, cmd, args, ctx) do
    prefix = Apps.dir(pkg)

    case program(pkg, cmd) do
      nil ->
        Lepton.IO.err(ctx, "#{cmd}: not found in the #{pkg} app (app reinstall #{pkg})")
        127

      exe ->
        if Lepton.Sys.native?(), do: Apps.musl_path(prefix)
        user = Lepton.Users.lookup(ctx.user) || Lepton.Users.get("root")
        bins = Enum.map_join(@bin_dirs, ":", &Path.join(prefix, &1))
        env = ctx.env |> Map.put("HOME", ctx.env["HOME"] || user.home) |> then(&Apps.env(prefix, &1)) |> Map.update("PATH", bins, &(bins <> ":" <> &1))
        Lepton.Apps.Terminal.run(Lepton.Chroot.script() || Path.join(prefix, "usr/bin/script"), interpreted(prefix, exe) ++ args, ctx, user, env)
    end
  end

  @doc """
  How to run `exe` from the app in `prefix`: `[exe]`, or for a script
  whose interpreter is in the app (`#!/usr/bin/python3`, as yt-dlp's;
  `#!/usr/bin/env perl`), that interpreter, in the app's folder, with
  the script: the system has no `/usr/bin/python3` of its own, so the
  kernel couldn't start it (status 126).
  """
  def interpreted(prefix, exe) do
    with {:ok, "#!" <> head} <- File.open(exe, [:read, :binary], &IO.binread(&1, 256)),
         [interp | arg] <- head |> String.split("\n", parts: 2) |> hd() |> String.trim() |> String.split(~r/\s+/, parts: 2),
         {path, arg} when path != nil <- interpreter(prefix, interp, arg) do
      [path | arg] ++ [exe]
    else
      _ -> [exe]
    end
  end

  # `env NAME`: NAME in the app, else as the system finds it.
  defp interpreter(prefix, interp, arg) do
    if Path.basename(interp) == "env" do
      case arg |> Enum.flat_map(&String.split/1) |> Enum.reject(&String.starts_with?(&1, "-")) do
        [name | rest] -> {in_app(prefix, name) || System.find_executable(name), rest}
        [] -> {nil, arg}
      end
    else
      # (one the system has, /bin/sh, is the kernel's to find)
      {if(File.exists?(interp), do: nil, else: in_app(prefix, Path.basename(interp), interp)), arg}
    end
  end

  defp in_app(prefix, name, path \\ nil) do
    candidates = if(path, do: [Path.join(prefix, path)], else: []) ++ Enum.map(@bin_dirs, &Path.join([prefix, &1, name]))
    Enum.find(candidates, &File.exists?/1)
  end
end
