defmodule Lepton.Commands.Core do
  @moduledoc "File and directory utilities."

  use Lepton.Command
  import Bitwise

  # -- echo / printf / true / false ------------------------------------------------

  defcmd "echo", "display a line of text", help: false, usage: "echo [-n] [-e] [STRING...]" do
    {flags, words} = Enum.split_while(args, &(&1 in ["-n", "-e", "-ne", "-en", "-E"]))
    text = Enum.join(words, " ")
    text = if Enum.any?(flags, &String.contains?(&1, "e")), do: unescape(text, :echo), else: text
    newline = if Enum.any?(flags, &String.contains?(&1, "n")), do: "", else: "\n"
    IO.write(ctx, text <> newline)
    0
  end

  defcmd "printf", "format and print data", help: false, usage: "printf FORMAT [ARG...]" do
    case args do
      [] ->
        IO.err(ctx, "printf: usage: printf FORMAT [ARG...]")
        1

      [fmt | rest] ->
        IO.write(ctx, printf(unescape(fmt), rest))
        0
    end
  end

  defcmd "true", "do nothing, successfully", help: false, usage: "true", do: 0
  defcmd "false", "do nothing, unsuccessfully", help: false, usage: "false", do: 1

  defcmd "yes", "output a string repeatedly until killed", help: false, usage: "yes [STRING...]" do
    line = if args == [], do: "y\n", else: Enum.join(args, " ") <> "\n"
    chunk = String.duplicate(line, 256)
    Stream.repeatedly(fn -> IO.write(ctx, chunk) end) |> Stream.run()
    0
  end

  # -- ls ------------------------------------------------------------------------------

  defcmd "ls", "list directory contents", usage: "ls [-1aAlhRrtSdFC] [-w COLS] [FILE...]" do
    {opts, paths} = getopt(args, "1aAlhRrtSdFGCw:")
    paths = if paths == [], do: ["."], else: paths
    color? = (Lepton.Style.color?(ctx) && Lepton.TTY.tty?(ctx.stdout)) || opts["G"] == true
    colors = lscolors(ctx)

    {files, dirs} =
      Enum.reduce(paths, {[], []}, fn p, {files, dirs} ->
        full = Ctx.path(ctx, p)

        case File.lstat(full) do
          {:ok, %{type: :directory}} -> if opts["d"], do: {files ++ [{p, full}], dirs}, else: {files, dirs ++ [{p, full}]}
          {:ok, _} -> {files ++ [{p, full}], dirs}
          {:error, _} ->
            IO.err(ctx, "ls: cannot access '#{p}': No such file or directory")
            {files, dirs}
        end
      end)

    if files != [], do: print_entries(ctx, files, Map.put(opts, :no_total, true), colors, color?)
    multiple = length(dirs) + length(files) > 1 || opts["R"]

    dirs
    |> Enum.with_index()
    |> Enum.each(fn {{p, full}, i} -> list_dir(ctx, p, full, opts, colors, color?, multiple, i > 0 or files != []) end)

    if length(files) + length(dirs) < length(paths), do: 2, else: 0
  end

  defcmd "dir", "list directory contents in columns (ls -C)", usage: "dir [-1aAlhRrtSdF] [-w COLS] [FILE...]" do
    cmd_ls(["-C" | args], ctx)
  end

  defcmd "vdir", "list directory contents in long format (ls -l)", usage: "vdir [-aAhRrtSdF] [FILE...]" do
    cmd_ls(["-l" | args], ctx)
  end

  defp list_dir(ctx, label, full, opts, colors, color?, header?, gap?) do
    if gap?, do: IO.write(ctx, "\n")
    if header?, do: IO.puts(ctx, "#{label}:")

    case File.ls(full) do
      {:ok, names} ->
        names =
          cond do
            opts["a"] -> [".", ".." | names]
            opts["A"] -> names
            true -> Enum.reject(names, &String.starts_with?(&1, "."))
          end

        entries = Enum.map(names, &{&1, Path.join(full, &1)})
        print_entries(ctx, entries, opts, colors, color?)

        if opts["R"] do
          for {name, path} <- entries, name not in [".", ".."], File.dir?(path) and not symlink?(path) do
            list_dir(ctx, Path.join(label, name), path, opts, colors, color?, true, true)
          end
        end

      {:error, reason} ->
        IO.err(ctx, "ls: cannot open directory '#{label}': #{:file.format_error(reason)}")
    end
  end

  defp symlink?(path), do: match?({:ok, %{type: :symlink}}, File.lstat(path))

  defp print_entries(ctx, entries, opts, colors, color?) do
    stats = Enum.map(entries, fn {name, path} -> {name, path, stat(path)} end)

    sorted =
      cond do
        opts["t"] -> Enum.sort_by(stats, fn {_, _, s} -> s && s.mtime end, :desc)
        opts["S"] -> Enum.sort_by(stats, fn {_, _, s} -> s && s.size end, :desc)
        true -> Enum.sort_by(stats, fn {n, _, _} -> String.downcase(n) end)
      end

    sorted = if opts["r"], do: Enum.reverse(sorted), else: sorted

    if opts["l"] do
      # "total" belongs to directory listings, not to files named on the command line.
      unless opts[:no_total] do
        total = stats |> Enum.map(fn {_, _, s} -> if s, do: div(s.size + 1023, 1024), else: 0 end) |> Enum.sum()
        IO.puts(ctx, "total #{total}")
      end

      size_w = sorted |> Enum.map(fn {_, _, s} -> String.length(fmt_size(s, opts)) end) |> Enum.max(fn -> 1 end)
      users = Lepton.Users.names_by_id()
      owner = fn s -> {Map.get(users.users, s.uid, to_string(s.uid)), Map.get(users.groups, s.gid, to_string(s.gid))} end
      owner_w = sorted |> Enum.map(fn {_, _, s} -> if s, do: String.length(elem(owner.(s), 0)), else: 0 end) |> Enum.max(fn -> 4 end)
      group_w = sorted |> Enum.map(fn {_, _, s} -> if s, do: String.length(elem(owner.(s), 1)), else: 0 end) |> Enum.max(fn -> 4 end)

      for {name, path, s} <- sorted, s do
        link = if s.type == :symlink, do: " -> " <> (case File.read_link(path) do
          {:ok, t} -> t
          _ -> "?"
        end), else: ""

        IO.puts(ctx, [
          mode_string(s), " ", String.pad_leading(to_string(s.links), 2), " ",
          String.pad_trailing(elem(owner.(s), 0), owner_w), " ", String.pad_trailing(elem(owner.(s), 1), group_w), " ",
          String.pad_leading(fmt_size(s, opts), size_w), " ", fmt_time(s.mtime), " ",
          colorize(name, s, colors, color?), classify(s, opts), link
        ])
      end
    else
      names = Enum.map(sorted, fn {name, _path, s} -> {name, s} end)
      tty? = Lepton.TTY.tty?(ctx.stdout)

      # (-C: columns even into a pipe or a file)
      if opts["1"] || !(tty? || opts["C"]) do
        for {name, s} <- names, do: IO.puts(ctx, [colorize(name, s, colors, color?), classify(s, opts)])
      else
        columns(ctx, names, opts, colors, color?)
      end
    end
  end

  defp columns(_ctx, [], _opts, _colors, _c), do: :ok

  defp columns(ctx, names, opts, colors, color?) do
    width =
      cond do
        opts["w"] -> Lepton.Args.int(opts, "w", 80)
        Lepton.TTY.tty?(ctx.stdout) -> elem(Lepton.TTY.size(ctx.stdout), 1)
        true -> with({n, ""} <- Integer.parse(Ctx.get_env(ctx, "COLUMNS", "80")), do: n, else: (_ -> 80))
      end

    # (-w 0: no limit, one line)
    width = if width <= 0, do: 1_000_000, else: width
    w = (names |> Enum.map(fn {n, _} -> Lepton.Width.string(n) end) |> Enum.max()) + 3
    per_row = max(div(width, w), 1)
    rows = div(length(names) + per_row - 1, per_row)
    grid = Enum.chunk_every(names, rows)

    for r <- 0..(rows - 1) do
      line =
        for col <- grid, entry = Enum.at(col, r), entry != nil do
          {n, s} = entry
          [colorize(n, s, colors, color?), classify(s, opts), String.duplicate(" ", max(w - Lepton.Width.string(n) - String.length(classify(s, opts)), 1))]
        end

      IO.puts(ctx, String.trim_trailing(Elixir.IO.iodata_to_binary(line)))
    end
  end

  defp stat(path) do
    case File.lstat(path, time: :posix) do
      {:ok, s} -> s
      _ -> nil
    end
  end

  defp fmt_size(nil, _), do: "?"
  defp fmt_size(s, %{"h" => true}), do: human(s.size)
  defp fmt_size(s, _), do: to_string(s.size)

  def human(n) when n < 1024, do: to_string(n)
  def human(n) when n < 1024 * 1024, do: :io_lib.format("~.1fK", [n / 1024]) |> to_string()
  def human(n) when n < 1024 * 1024 * 1024, do: :io_lib.format("~.1fM", [n / 1024 / 1024]) |> to_string()
  def human(n), do: :io_lib.format("~.1fG", [n / 1024 / 1024 / 1024]) |> to_string()

  @months ~w(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)
  defp fmt_time(posix) when is_integer(posix), do: fmt_time(Lepton.Time.erl(posix))

  defp fmt_time({{_y, m, d}, {hh, mm, _}}) do
    "#{Enum.at(@months, m - 1)} #{String.pad_leading(to_string(d), 2)} #{pad2(hh)}:#{pad2(mm)}"
  end

  defp pad2(n), do: String.pad_leading(to_string(n), 2, "0")

  defp mode_string(s) do
    type = case s.type do
      :directory -> "d"
      :symlink -> "l"
      :device -> if (s.mode &&& 0o170000) == 0o060000, do: "b", else: "c"
      # (named pipes and sockets, by their mode's type bits)
      :other -> %{0o010000 => "p", 0o140000 => "s"}[s.mode &&& 0o170000] || "-"
      _ -> "-"
    end

    type <> Lepton.Coreutils.Files.mode_string(s.mode)
  end

  defp classify(nil, _), do: ""
  defp classify(s, %{"F" => true}) do
    cond do
      s.type == :directory -> "/"
      s.type == :symlink -> "@"
      (s.mode &&& 0o111) != 0 -> "*"
      true -> ""
    end
  end

  defp classify(_, _), do: ""

  # GNU LS_COLORS when set (dircolors writes it: di=01;34:ln=01;36:*.tar=01;31:...),
  # else BSD LSCOLORS (the user's zshrc exports one): 11 fg/bg pairs for
  # dir, symlink, socket, pipe, exec, block, char, setuid, setgid, sticky+ow, ow.
  defp lscolors(ctx) do
    case Ctx.get_env(ctx, "LS_COLORS", "") do
      "" -> bsd_lscolors(ctx)
      gnu -> gnu_lscolors(gnu)
    end
  end

  defp gnu_lscolors(spec) do
    pairs = for entry <- String.split(spec, ":", trim: true), [k, v] <- [String.split(entry, "=", parts: 2)], do: {k, v}
    get = fn k -> case List.keyfind(pairs, k, 0) do
      {_, v} -> [v]
      nil -> nil
    end end

    ext = for {"*" <> suffix, v} <- pairs, into: %{}, do: {String.downcase(suffix), [v]}
    %{dir: get.("di") || ["01", "34"], link: get.("ln") || ["01", "36"], exec: get.("ex") || ["01", "32"], char: get.("cd") || ["40", "33", "01"], fifo: get.("pi"), ext: ext}
  end

  defp bsd_lscolors(ctx) do
    spec = Ctx.get_env(ctx, "LSCOLORS", "exfxcxdxbxegedabagacad")

    spec
    |> String.graphemes()
    |> Enum.chunk_every(2)
    |> Enum.map(fn [f, b] -> bsd_color(f, 30) ++ bsd_color(b, 40) end)
    |> then(fn pairs -> %{dir: Enum.at(pairs, 0), link: Enum.at(pairs, 1), exec: Enum.at(pairs, 4), char: Enum.at(pairs, 6)} end)
  end

  defp bsd_color("x", _), do: []

  defp bsd_color(<<c>>, base) when c in ?a..?h, do: [to_string(base + c - ?a)]
  defp bsd_color(<<c>>, base) when c in ?A..?H, do: ["1", to_string(base + c - ?A)]
  defp bsd_color(_, _), do: []

  defp colorize(name, _s, _colors, false), do: name
  defp colorize(name, nil, _colors, _), do: name

  defp colorize(name, s, colors, true) do
    codes =
      cond do
        s.type == :directory -> colors.dir
        s.type == :symlink -> colors.link
        s.type == :device -> colors.char
        s.type == :other and colors[:fifo] != nil -> colors.fifo
        (s.mode &&& 0o111) != 0 -> colors.exec
        (e = colors[:ext]) != nil -> Enum.find_value(e, [], fn {suffix, c} -> String.ends_with?(String.downcase(name), suffix) && c end)
        true -> []
      end

    if codes in [nil, []], do: name, else: "\e[#{Enum.join(codes, ";")}m#{name}\e[0m"
  end

  # -- cat / tac / rev / tee -----------------------------------------------------------------

  defcmd "cat", "concatenate files and print on the standard output", usage: "cat [-n] [FILE...]" do
    {opts, files} = getopt(args, "nA")
    files = if files == [], do: ["-"], else: files

    Enum.reduce(files, {0, 1}, fn f, {status, n} ->
      case open_input(ctx, f) do
        {:ok, dev, close} ->
          n =
            if opts["n"] do
              Enum.reduce(IO.lines(dev), n, fn line, n ->
                IO.write(ctx, String.pad_leading(to_string(n), 6) <> "\t" <> line)
                n + 1
              end)
            else
              copy(dev, ctx.stdout)
              n
            end

          close.()
          {status, n}

        {:error, msg} ->
          IO.err(ctx, "cat: #{msg}")
          {1, n}
      end
    end)
    |> elem(0)
  end

  defcmd "tee", "read from standard input and write to standard output and files", usage: "tee [-a] [FILE...]" do
    {opts, files} = getopt(args, "a")
    mode = if opts["a"], do: :append, else: :write
    devs =
      for f <- files, path = Ctx.path(ctx, f), {:ok, d} <- [with(:ok <- Lepton.Users.check_write(ctx, path), do: Lepton.Users.own_new(ctx, path, fn -> File.open(path, [mode, :binary]) end))], do: d

    for line <- IO.lines(ctx) do
      IO.write(ctx, line)
      Enum.each(devs, &IO.write(&1, line))
    end

    Enum.each(devs, &File.close/1)
    0
  end

  @doc "Open a file operand ('-' is stdin). Returns {:ok, dev, close_fun}."
  def open_input(ctx, "-"), do: {:ok, ctx.stdin, fn -> :ok end}

  def open_input(ctx, path) do
    full = Ctx.path(ctx, path)

    cond do
      File.dir?(full) -> {:error, "#{path}: Is a directory"}
      true ->
        # (byte for byte: File.open's lines turn "\r\n" into "\n")
        case with(:ok <- Lepton.Users.check_read(ctx, full), do: Lepton.FileReader.open(full)) do
          {:ok, dev} -> {:ok, dev, fn -> File.close(dev) end}
          {:error, reason} -> {:error, "#{path}: #{:file.format_error(reason)}"}
        end
    end
  end

  defp copy(from, to) do
    case IO.read_chars(from, 65_536) do
      :eof -> :ok
      data ->
        IO.write(to, data)
        copy(from, to)
    end
  end

  # -- file manipulation -----------------------------------------------------------------

  defcmd "touch", "change file timestamps (creating files)", usage: "touch FILE..." do
    Enum.reduce(args, 0, fn f, status ->
      path = Ctx.path(ctx, f)

      case with(:ok <- Lepton.Users.check_write(ctx, path), do: Lepton.Users.own_new(ctx, path, fn -> File.touch(path) end)) do
        :ok -> status
        {:error, r} ->
          IO.err(ctx, "touch: cannot touch '#{f}': #{:file.format_error(r)}")
          1
      end
    end)
  end

  defcmd "mkdir", "make directories", usage: "mkdir [-p] DIR..." do
    {opts, dirs} = getopt(args, "pv")

    Enum.reduce(dirs, 0, fn d, status ->
      path = Ctx.path(ctx, d)
      result = with :ok <- Lepton.Users.check_write(ctx, path), do: Lepton.Users.own_new(ctx, path, fn -> if(opts["p"], do: File.mkdir_p(path), else: File.mkdir(path)) end)

      case result do
        :ok ->
          if opts["v"], do: IO.puts(ctx, "mkdir: created directory '#{d}'")
          status

        {:error, r} ->
          IO.err(ctx, "mkdir: cannot create directory '#{d}': #{:file.format_error(r)}")
          1
      end
    end)
  end

  defcmd "rmdir", "remove empty directories", usage: "rmdir DIR..." do
    Enum.reduce(args, 0, fn d, status ->
      path = Ctx.path(ctx, d)

      case with(:ok <- Lepton.Users.check_write(ctx, path, link: true), do: File.rmdir(path)) do
        :ok -> status
        {:error, r} ->
          IO.err(ctx, "rmdir: failed to remove '#{d}': #{:file.format_error(r)}")
          1
      end
    end)
  end

  defcmd "rm", "remove files or directories", usage: "rm [-rfv] FILE..." do
    {opts, files} = getopt(args, "rRfvd")

    Enum.reduce(files, 0, fn f, status ->
      path = Ctx.path(ctx, f)

      cond do
        path == "/" ->
          IO.err(ctx, "rm: it is dangerous to operate recursively on '/'")
          1

        not File.exists?(path) and not symlink?(path) ->
          if opts["f"], do: status, else: (IO.err(ctx, "rm: cannot remove '#{f}': No such file or directory"); 1)

        File.dir?(path) && not symlink?(path) && !(opts["r"] || opts["R"]) ->
          IO.err(ctx, "rm: cannot remove '#{f}': Is a directory")
          1

        # (a link is removed, not what it leads to)
        Lepton.Users.check_write(ctx, path, link: true) != :ok ->
          IO.err(ctx, "rm: cannot remove '#{f}': permission denied")
          1

        true ->
          case File.rm_rf(path) do
            {:ok, _} ->
              if opts["v"], do: IO.puts(ctx, "removed '#{f}'")
              status

            {:error, r, _} ->
              IO.err(ctx, "rm: cannot remove '#{f}': #{:file.format_error(r)}")
              1
          end
      end
    end)
  end

  defcmd "cp", "copy files and directories", usage: "cp [-rv] SOURCE... DEST" do
    {opts, operands} = getopt(args, "rRvapf")
    # Lepton.Copy: in chunks, synced as it goes, checked for space (big
    # files no longer fill memory or stall the machine).
    transfer(ctx, "cp", operands, opts, fn src, dst ->
      Lepton.Copy.copy(if(File.dir?(src), do: src, else: Path.expand(src) |> follow()), dst, !!(opts["r"] || opts["R"] || opts["a"]))
    end)
  end

  defcmd "mv", "move (rename) files", usage: "mv [-v] SOURCE... DEST" do
    {opts, operands} = getopt(args, "vf")

    transfer(ctx, "mv", operands, opts, fn src, dst ->
      case File.rename(src, dst) do
        # Another file system: copied (Lepton.Copy), then removed.
        {:error, :exdev} -> with :ok <- Lepton.Copy.copy(src, dst, true), {:ok, _} <- File.rm_rf(src), do: :ok
        other -> other
      end
    end)
  end

  # cp copies what a link to a file points to (as cp without -P).
  defp follow(path, hops \\ 40) do
    case File.lstat(path) do
      {:ok, %{type: :symlink}} when hops > 0 -> path |> File.read_link!() |> Path.expand(Path.dirname(path)) |> follow(hops - 1)
      _ -> path
    end
  end


  defp transfer(ctx, name, operands, opts, fun) when length(operands) >= 2 do
    {sources, [dest]} = Enum.split(operands, -1)
    dest_path = Ctx.path(ctx, dest)
    into_dir? = File.dir?(dest_path)

    if length(sources) > 1 and not into_dir? do
      IO.err(ctx, "#{name}: target '#{dest}' is not a directory")
      1
    else
      Enum.reduce(sources, 0, fn src, status ->
        src_path = Ctx.path(ctx, src)
        target = if into_dir?, do: Path.join(dest_path, Path.basename(src_path)), else: dest_path

        # mv changes the source's directory too; cp only the target.
        checks = if name == "mv", do: [src_path, target], else: [target]

        result =
          if Enum.all?(checks, &(Lepton.Users.check_write(ctx, &1, link: name == "mv") == :ok)), do: Lepton.Users.own_new(ctx, target, fn -> fun.(src_path, target) end), else: {:error, :eacces}

        case result do
          :ok ->
            if opts["v"], do: IO.puts(ctx, "'#{src}' -> '#{Ctx.tildify(ctx, target)}'")
            status

          {:error, r} ->
            IO.err(ctx, "#{name}: cannot #{name} '#{src}': #{:file.format_error(r)}")
            1
        end
      end)
    end
  end

  defp transfer(ctx, name, _operands, _opts, _fun) do
    IO.err(ctx, "#{name}: missing destination file operand")
    1
  end

  defcmd "ln", "make links between files", usage: "ln [-s] TARGET LINK" do
    {opts, operands} = getopt(args, "sf")

    case operands do
      [target, link] ->
        link_path = Ctx.path(ctx, link)

        result =
          with :ok <- Lepton.Users.check_write(ctx, link_path, link: true) do
            if opts["f"], do: File.rm(link_path)
            # A symbolic link is the user's; a hard link is the file it links (whose owner stays).
            if opts["s"], do: Lepton.Users.own_new(ctx, link_path, fn -> File.ln_s(target, link_path) end), else: File.ln(Ctx.path(ctx, target), link_path)
          end

        case result do
          :ok -> 0
          {:error, r} ->
            IO.err(ctx, "ln: #{:file.format_error(r)}")
            1
        end

      _ ->
        IO.err(ctx, "usage: ln [-s] TARGET LINK")
        1
    end
  end

  defcmd "readlink", "print resolved symbolic links", usage: "readlink [-f] FILE" do
    {opts, files} = getopt(args, "f")

    Enum.reduce(files, 0, fn f, status ->
      path = Ctx.path(ctx, f)

      if opts["f"] do
        IO.puts(ctx, resolve(path))
        status
      else
        case File.read_link(path) do
          {:ok, t} -> IO.puts(ctx, t); status
          _ -> 1
        end
      end
    end)
  end

  defp resolve(path, depth \\ 0) do
    case File.read_link(path) do
      {:ok, t} when depth < 40 -> resolve(Path.expand(t, Path.dirname(path)), depth + 1)
      _ -> path
    end
  end

  defcmd "namei", "follow a path name through every folder and symbolic link on the way, one line each, as util-linux's namei",
    usage: "namei [-l] [-m] [-o] [-n] [-v] [-x] PATH..." do
    Lepton.Namei.cli(args, ctx)
  end

  defcmd "chmod", "change file mode bits: octal (755) or symbolic (u+x,go-w), -R through folders",
    usage: "chmod [-R] [-v] [-c] [-f] MODE[,MODE]... FILE... | chmod [-R] --reference=RFILE FILE..." do
    Lepton.Coreutils.Files.chmod(args, ctx)
  end

  defcmd "chgrp", "change the group of files (root, or the owner to a group of theirs)",
    usage: "chgrp [-R] [-h] [-v] [-c] [-f] GROUP FILE... | chgrp [-R] --reference=RFILE FILE..." do
    Lepton.Coreutils.Files.chgrp(args, ctx)
  end

  defcmd "install", "copy files and set their mode (755, or -m), as a Makefile's install does; -d makes folders",
    usage: "install [-D] [-C] [-p] [-v] [-m MODE] [-o OWNER] [-g GROUP] SOURCE DEST | ... SOURCE... DIR | -t DIR SOURCE... | -d DIR..." do
    Lepton.Coreutils.Files.install(args, ctx)
  end

  defcmd "link", "make a hard link FILE2 to FILE1 (ln without options)", usage: "link FILE1 FILE2" do
    Lepton.Coreutils.Files.link(args, ctx)
  end

  defcmd "unlink", "remove one file (not a folder), with no options", usage: "unlink FILE" do
    Lepton.Coreutils.Files.unlink(args, ctx)
  end

  defcmd "mkfifo", "make named pipes (FIFOs)", usage: "mkfifo [-m MODE] NAME..." do
    Lepton.Coreutils.Files.mkfifo(args, ctx)
  end

  defcmd "mknod", "make a block or character device file (or a named pipe: p)",
    usage: "mknod [-m MODE] NAME b|c|u MAJOR MINOR | mknod [-m MODE] NAME p", root: true do
    Lepton.Coreutils.Files.mknod(args, ctx)
  end

  defcmd "truncate", "shrink or extend files to a size (-s SIZE, +SIZE, -SIZE...), or to another file's (-r)",
    usage: "truncate [-c] -s [+|-|<|>|/|%]SIZE FILE... | truncate [-c] -r RFILE FILE..." do
    Lepton.Coreutils.Files.truncate(args, ctx)
  end

  defcmd "shred", "overwrite files with random data (3 passes), then zeros (-z), then remove them (-u)",
    usage: "shred [-n PASSES] [-z] [-u] [-v] [-f] [-s SIZE] [-x] FILE..." do
    Lepton.Coreutils.Files.shred(args, ctx)
  end

  defcmd "pathchk", "check that file names are valid and portable (-p: POSIX, -P: no leading -)",
    usage: "pathchk [-p] [-P] [--portability] NAME..." do
    Lepton.Coreutils.Files.pathchk(args, ctx)
  end

  defcmd "dircolors", "print the commands that set LS_COLORS, ls's colours, from a database (-p prints the default)",
    usage: "dircolors [-b | -c] [FILE] | dircolors -p | dircolors --print-ls-colors [FILE]" do
    Lepton.Coreutils.Files.dircolors(args, ctx)
  end

  defcmd "chown", "change file owner", usage: "chown [-R] USER[:GROUP] FILE...", root: true do
    {opts, operands} = getopt(args, "R")

    with [spec | files] when files != [] <- operands,
         [name | group] = String.split(spec, ":", parts: 2),
         # (system accounts too: chown -R www-data /srv/myapp, for a service's User=)
         %Lepton.Users{} = u <- Lepton.Users.lookup(name) do
      gid = case group do
        [g] when g != "" -> Lepton.Users.group_id(g) || u.gid
        _ -> u.gid
      end

      # As GNU chown: -R doesn't follow symbolic links (it changes the links
      # themselves, even ones pointing nowhere), and goes on past what it
      # can't change, saying which.
      Enum.reduce(files, 0, fn f, status ->
        path = Ctx.path(ctx, f)
        paths = if opts["R"], do: tree(path), else: [path]

        Enum.reduce(paths, status, fn p, status ->
          if Lepton.Users.lchown(p, u.uid, gid) do
            status
          else
            shown = if p == path, do: f, else: Path.join(f, Path.relative_to(p, path))
            IO.err(ctx, "chown: cannot change owner of '#{shown}'")
            1
          end
        end)
      end)
    else
      nil -> IO.err(ctx, "chown: invalid user"); 1
      _ -> IO.err(ctx, "usage: chown [-R] USER[:GROUP] FILE..."); 2
    end
  end

  # `path` and everything under it, not following symbolic links.
  defp tree(path) do
    case File.lstat(path) do
      {:ok, %{type: :directory}} ->
        children = case File.ls(path) do
          {:ok, names} -> Enum.flat_map(Enum.sort(names), &tree(Path.join(path, &1)))
          _ -> []
        end

        [path | children]

      _ ->
        [path]
    end
  end

  defcmd "stat", "display file status", usage: "stat [-L] [-c FORMAT] FILE..." do
    {opts, files} = getopt(args, "Lc:")
    format = opts["c"] || opts["format"]
    stat = if opts["L"] || opts["dereference"], do: &File.stat/2, else: &File.lstat/2

    Enum.reduce(files, 0, fn f, status ->
      case stat.(Ctx.path(ctx, f), time: :posix) do
        {:ok, s} when is_binary(format) ->
          IO.puts(ctx, stat_format(format, f, s))
          status

        {:ok, s} ->
          IO.puts(ctx, "  File: #{f}")
          IO.puts(ctx, "  Size: #{s.size}\tType: #{s.type}\tLinks: #{s.links}")
          IO.puts(ctx, "Access: (#{Integer.to_string(s.mode &&& 0o7777, 8) |> String.pad_leading(4, "0")}/#{mode_string(s)})  Inode: #{s.inode}")
          IO.puts(ctx, "Modify: #{inspect_time(Lepton.Time.erl(s.mtime))} #{Lepton.Time.offset(Lepton.Time.local(s.mtime))}")
          status

        {:error, r} ->
          IO.err(ctx, "stat: cannot stat '#{f}': #{:file.format_error(r)}")
          1
      end
    end)
  end

  # stat -c: GNU's letters.
  defp stat_format(format, f, s) do
    Regex.replace(~r/%(.)/su, format, fn all, c ->
      case c do
        "n" -> f
        "s" -> to_string(s.size)
        "a" -> Integer.to_string(s.mode &&& 0o7777, 8)
        "A" -> mode_string(s)
        "f" -> s.mode |> Integer.to_string(16) |> String.downcase()
        "u" -> to_string(s.uid)
        "g" -> to_string(s.gid)
        "U" -> Map.get(Lepton.Users.names_by_id().users, s.uid, to_string(s.uid))
        "G" -> Map.get(Lepton.Users.names_by_id().groups, s.gid, to_string(s.gid))
        "h" -> to_string(s.links)
        "i" -> to_string(s.inode)
        "F" -> file_type(s)
        "X" -> to_string(s.atime)
        "Y" -> to_string(s.mtime)
        "y" -> "#{inspect_time(Lepton.Time.erl(s.mtime))} #{Lepton.Time.offset(Lepton.Time.local(s.mtime))}"
        "%" -> "%"
        _ -> all
      end
    end)
  end

  # (as GNU's stat names them; an empty regular file too)
  defp file_type(s) do
    case {s.type, s.mode &&& 0o170000} do
      {:regular, _} -> if s.size == 0, do: "regular empty file", else: "regular file"
      {:directory, _} -> "directory"
      {:symlink, _} -> "symbolic link"
      {_, 0o010000} -> "fifo"
      {_, 0o140000} -> "socket"
      {_, 0o060000} -> "block special file"
      {_, 0o020000} -> "character special file"
      {t, _} -> to_string(t)
    end
  end

  defp inspect_time({{y, mo, d}, {h, mi, s}}), do: "#{y}-#{pad2(mo)}-#{pad2(d)} #{pad2(h)}:#{pad2(mi)}:#{pad2(s)}"

  defcmd "basename", "strip directory and suffix from filenames", usage: "basename NAME [SUFFIX]" do
    case args do
      [name] -> IO.puts(ctx, Path.basename(name)); 0
      [name, suffix] -> IO.puts(ctx, Path.basename(name, suffix)); 0
      _ -> 1
    end
  end

  defcmd "mktemp", "make a temporary file (or folder, -d) with a name of its own, and print its path",
    usage: "mktemp [-d] [-p DIR] [TEMPLATE]" do
    {opts, rest, bad} = OptionParser.parse(args, strict: [directory: :boolean, tmpdir: :string], aliases: [d: :directory, p: :tmpdir])

    case {bad, rest} do
      {[], [_, _ | _]} ->
        IO.err(ctx, "usage: mktemp [-d] [-p DIR] [TEMPLATE]")
        1

      {[], rest} ->
        template = List.first(rest) || "tmp.XXXXXXXXXX"
        # (TEMPLATE's trailing Xs are replaced; a bare name goes in $TMPDIR, else /tmp)
        dir = opts[:tmpdir] || if(String.contains?(template, "/"), do: nil, else: ctx.env["TMPDIR"] || "/tmp")
        base = if dir, do: Path.join(dir, template), else: template
        mktemp(ctx, base, opts[:directory] == true, 100)

      _ ->
        IO.err(ctx, "usage: mktemp [-d] [-p DIR] [TEMPLATE]")
        1
    end
  end

  defp mktemp(ctx, _base, _dir?, 0) do
    IO.err(ctx, "mktemp: couldn't make a file with a name of its own")
    1
  end

  defp mktemp(ctx, base, dir?, tries) do
    {xs, stem} = base |> String.reverse() |> then(&{String.length(&1) - String.length(String.trim_leading(&1, "X")), &1})
    xs = max(xs, 3)
    chars = ~c"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
    random = for _ <- 1..xs, into: "", do: <<Enum.random(chars)>>
    # (printed as given: a relative template, a relative path)
    shown = String.reverse(stem) |> String.trim_trailing("X") |> Kernel.<>(random)
    path = Lepton.Ctx.path(ctx, shown)

    # (made only if it isn't there: :exclusive; the user's, and only theirs)
    made =
      Lepton.Users.own_new(ctx, path, fn ->
        result =
          if dir? do
            File.mkdir(path)
          else
            case File.open(path, [:write, :exclusive]) do
              {:ok, f} -> File.close(f)
              e -> e
            end
          end

        if result == :ok, do: File.chmod(path, if(dir?, do: 0o700, else: 0o600))
        result
      end)

    case made do
      :ok ->
        IO.puts(ctx, shown)
        0

      {:error, :eexist} ->
        mktemp(ctx, base, dir?, tries - 1)

      {:error, why} ->
        IO.err(ctx, "mktemp: #{Path.dirname(path)}: #{:file.format_error(why)}")
        1
    end
  end

  defcmd "dirname", "strip last component from file name", usage: "dirname NAME" do
    for a <- args, do: IO.puts(ctx, Path.dirname(a))
    0
  end

  defcmd "realpath", "print the resolved absolute file name", usage: "realpath PATH..." do
    for a <- args, do: IO.puts(ctx, resolve(Ctx.path(ctx, a)))
    0
  end

  # -- find / tree / du / df ------------------------------------------------------------------

  defcmd "find", "search for files in a directory hierarchy", usage: "find [PATH...] [-name GLOB] [-iname GLOB] [-type f|d|l] [-user NAME] [-group NAME] [-maxdepth N] [-mindepth N] [-xdev] [-print0]" do
    {paths, exprs} = Enum.split_while(args, &(not String.starts_with?(&1, "-")))
    paths = if paths == [], do: ["."], else: paths

    case parse_find(exprs, %{}) do
      {:error, msg} ->
        IO.err(ctx, "find: " <> msg)
        1

      filters ->
        for p <- paths do
          root = Ctx.path(ctx, p)
          # -xdev: not into other file systems (the device of the starting point)
          filters = if filters[:xdev], do: Map.put(filters, :dev, device(root)), else: filters

          # (-print0: each path ends in a NUL, for xargs -0: any name, spaces and all)
          walk(root, p, 0, fn path, shown, depth ->
            if find_match?(path, shown, depth, filters), do: if(filters[:print0], do: IO.write(ctx, shown <> <<0>>), else: IO.puts(ctx, shown))
          end, filters)
        end

        0
    end
  end

  defp device(path) do
    case File.lstat(path) do
      {:ok, %{major_device: d}} -> d
      _ -> nil
    end
  end

  defp parse_find(["-name", g | rest], acc), do: parse_find(rest, Map.put(acc, :name, glob_regex(g)))
  defp parse_find(["-iname", g | rest], acc), do: parse_find(rest, Map.put(acc, :name, glob_regex(g, "i")))
  defp parse_find(["-type", t | rest], acc), do: parse_find(rest, Map.put(acc, :type, t))
  defp parse_find(["-maxdepth", n | rest], acc), do: parse_find(rest, Map.put(acc, :maxdepth, String.to_integer(n)))
  defp parse_find(["-mindepth", n | rest], acc), do: parse_find(rest, Map.put(acc, :mindepth, String.to_integer(n)))

  defp parse_find(["-user", u | rest], acc) do
    case if(u =~ ~r/^\d+$/, do: String.to_integer(u), else: (Lepton.Users.get(u) || %{uid: nil}).uid) do
      nil -> {:error, "'#{u}' is not the name of a known user"}
      uid -> parse_find(rest, Map.put(acc, :uid, uid))
    end
  end

  defp parse_find(["-group", g | rest], acc) do
    case if(g =~ ~r/^\d+$/, do: String.to_integer(g), else: elem(Lepton.Users.groups()[g] || {nil, []}, 0)) do
      nil -> {:error, "'#{g}' is not the name of an existing group"}
      gid -> parse_find(rest, Map.put(acc, :gid, gid))
    end
  end

  defp parse_find([x | rest], acc) when x in ["-xdev", "-mount"], do: parse_find(rest, Map.put(acc, :xdev, true))
  defp parse_find(["-print" | rest], acc), do: parse_find(rest, acc)
  defp parse_find(["-print0" | rest], acc), do: parse_find(rest, Map.put(acc, :print0, true))
  # (unknown: an error, as GNU find says, rather than finding everything)
  defp parse_find([x | _], _acc), do: {:error, "unknown predicate '#{x}' (this find knows -name -iname -type -user -group -maxdepth -mindepth -xdev -print -print0)"}
  defp parse_find([], acc), do: acc

  def glob_regex(glob, flags \\ "") do
    re =
      glob
      |> Regex.escape()
      |> String.replace("\\*", ".*")
      |> String.replace("\\?", ".")
      |> String.replace("\\[", "[")
      |> String.replace("\\]", "]")

    Regex.compile!("^" <> re <> "$", flags)
  end

  defp find_match?(path, _shown, depth, f) do
    owner_ok =
      if f[:uid] || f[:gid] do
        case File.lstat(path) do
          {:ok, st} -> (f[:uid] == nil or st.uid == f[:uid]) and (f[:gid] == nil or st.gid == f[:gid])
          _ -> false
        end
      else
        true
      end

    owner_ok and
    (f[:name] == nil or Regex.match?(f[:name], Path.basename(path))) and
      (f[:type] == nil or (f[:type] == "d" and File.dir?(path)) or (f[:type] == "f" and File.regular?(path)) or
         (f[:type] == "l" and symlink?(path))) and
      depth >= (f[:mindepth] || 0)
  end

  defp walk(path, shown, depth, fun, filters) do
    fun.(path, shown, depth)
    maxdepth = filters[:maxdepth]
    other_fs = filters[:xdev] && depth > 0 && device(path) != filters[:dev]

    if File.dir?(path) and not symlink?(path) and (maxdepth == nil or depth < maxdepth) and !other_fs do
      case File.ls(path) do
        {:ok, names} ->
          for n <- Enum.sort(names), do: walk(Path.join(path, n), Path.join(shown, n), depth + 1, fun, filters)

        _ ->
          :ok
      end
    end
  end

  defcmd "tree", "list contents of directories in a tree-like format", usage: "tree [-a] [-L N] [DIR]" do
    {opts, paths} = getopt(args, "aL:d")
    root = List.first(paths) || "."
    IO.puts(ctx, root)
    {d, f} = tree(ctx, Ctx.path(ctx, root), "", opts, 1)
    IO.puts(ctx, "\n#{d} directories" <> if(opts["d"], do: "", else: ", #{f} files"))
    0
  end

  defp tree(ctx, dir, prefix, opts, level) do
    max = Lepton.Args.int(opts, "L", 1000)

    case File.ls(dir) do
      {:ok, names} when level <= max ->
        names = names |> Enum.reject(&(String.starts_with?(&1, ".") && !opts["a"])) |> Enum.sort()
        names = if opts["d"], do: Enum.filter(names, &File.dir?(Path.join(dir, &1))), else: names
        count = length(names)

        names
        |> Enum.with_index(1)
        |> Enum.reduce({0, 0}, fn {name, i}, {d, f} ->
          last = i == count
          path = Path.join(dir, name)
          dir? = File.dir?(path) and not symlink?(path)
          shown = if dir? and Lepton.Style.color?(ctx), do: "\e[1;34m#{name}\e[0m", else: name
          IO.puts(ctx, prefix <> if(last, do: "└── ", else: "├── ") <> shown)

          if dir? do
            {sd, sf} = tree(ctx, path, prefix <> if(last, do: "    ", else: "│   "), opts, level + 1)
            {d + 1 + sd, f + sf}
          else
            {d, f + 1}
          end
        end)

      _ ->
        {0, 0}
    end
  end

  defcmd "ncdu", "browse disk usage: what takes the space, largest first (q to quit)", usage: "ncdu [-x] [DIR]" do
    {opts, rest} = getopt(args, "x")
    dir = Ctx.path(ctx, List.first(rest) || ".")

    if File.dir?(dir) do
      Lepton.Ncdu.run(ctx, dir, one_fs: opts["x"] == true)
    else
      IO.err(ctx, "ncdu: #{List.first(rest)}: not a directory")
      1
    end
  end

  defcmd "du", "estimate file space usage", usage: "du [-sh] [FILE...]" do
    {opts, paths} = getopt(args, "shac")
    paths = if paths == [], do: ["."], else: paths

    for p <- paths do
      total = disk_usage(Ctx.path(ctx, p), p, opts, ctx, 0)
      if opts["s"], do: IO.puts(ctx, "#{fmt_du(total, opts)}\t#{p}")
    end

    0
  end

  defp disk_usage(path, shown, opts, ctx, depth) do
    case File.lstat(path) do
      {:ok, %{type: :directory}} ->
        sub =
          case File.ls(path) do
            {:ok, names} -> Enum.map(names, &disk_usage(Path.join(path, &1), Path.join(shown, &1), opts, ctx, depth + 1)) |> Enum.sum()
            _ -> 0
          end

        total = sub + 4096
        unless opts["s"], do: IO.puts(ctx, "#{fmt_du(total, opts)}\t#{shown}")
        total

      {:ok, s} ->
        if opts["a"] && !opts["s"], do: IO.puts(ctx, "#{fmt_du(s.size, opts)}\t#{shown}")
        s.size

      _ ->
        0
    end
  end

  defp fmt_du(bytes, %{"h" => true}), do: human(bytes)
  defp fmt_du(bytes, _), do: to_string(div(bytes + 1023, 1024))

  defcmd "df", "report file system space usage", usage: "df [-h] [FILE...]" do
    {opts, files} = getopt(args, "h")
    files = Enum.map(files, &Lepton.Ctx.path(ctx, &1))
    rows = Lepton.DiskFree.rows(Lepton.Sys.mounts(), files, &Lepton.Sys.statfs/1, Lepton.Sys.meminfo())
    fmt = fn n -> if opts["h"], do: human(n), else: to_string(div(n, 1024)) end
    head = ["Filesystem", if(opts["h"], do: "Size", else: "1K-blocks"), "Used", if(opts["h"], do: "Avail", else: "Available"), "Use%", "Mounted on"]
    body = for row <- rows, do: [row.device, fmt.(row.size), fmt.(row.used), fmt.(row.avail), Lepton.DiskFree.percent(row), row.dir]
    # Each column as wide as its widest entry: the device left-aligned, numbers right.
    widths = for i <- 0..4, do: Enum.max(for(line <- [head | body], do: String.length(Enum.at(line, i))))

    for line <- [head | body] do
      cells = for {{cell, w}, i} <- Enum.with_index(Enum.zip(line, widths)), do: if(i == 0, do: String.pad_trailing(cell, w), else: String.pad_leading(cell, w))
      IO.puts(ctx, Enum.join(cells ++ [List.last(line)], " "))
    end

    0
  end

  # -- misc ---------------------------------------------------------------------------------

  defcmd "seq", "print a sequence of numbers", usage: "seq [FIRST [INCR]] LAST" do
    nums = Enum.map(args, &String.to_integer/1)

    {first, step, last} =
      case nums do
        [l] -> {1, 1, l}
        [f, l] -> {f, 1, l}
        [f, s, l] -> {f, s, l}
        _ -> {1, 1, 0}
      end

    if step != 0 and ((step > 0 and first <= last) or (step < 0 and first >= last)) do
      first |> Stream.iterate(&(&1 + step)) |> Stream.take_while(&(if step > 0, do: &1 <= last, else: &1 >= last)) |> Enum.each(&IO.puts(ctx, to_string(&1)))
    end

    0
  end

  defcmd "test", "check file types and compare values", help: false, usage: "test EXPRESSION   (also [ EXPRESSION ]: -e -f -d -L -s -x -z -n, = != -eq -ne -lt -le -gt -ge, !, -a)", aliases: ["["] do
    args = if List.last(args) == "]", do: Enum.drop(args, -1), else: args
    if test(args, ctx), do: 0, else: 1
  end

  defp test([], _), do: false
  defp test(["!" | rest], ctx), do: not test(rest, ctx)
  defp test([a, "-a", b | _] = _all, ctx), do: test([a], ctx) and test([b], ctx)
  defp test(["-e", f], ctx), do: File.exists?(Ctx.path(ctx, f))
  defp test(["-f", f], ctx), do: File.regular?(Ctx.path(ctx, f))
  defp test(["-d", f], ctx), do: File.dir?(Ctx.path(ctx, f))
  defp test(["-L", f], ctx), do: symlink?(Ctx.path(ctx, f))
  defp test(["-h", f], ctx), do: symlink?(Ctx.path(ctx, f))
  defp test(["-s", f], ctx), do: match?({:ok, %{size: s}} when s > 0, File.stat(Ctx.path(ctx, f)))
  defp test(["-x", f], ctx), do: match?({:ok, %{mode: m}} when (m &&& 0o111) != 0, File.stat(Ctx.path(ctx, f)))
  defp test(["-r", f], ctx), do: File.exists?(Ctx.path(ctx, f))
  defp test(["-w", f], ctx), do: File.exists?(Ctx.path(ctx, f))
  defp test(["-z", s], _), do: s == ""
  defp test(["-n", s], _), do: s != ""
  defp test([a, "=", b], _), do: a == b
  defp test([a, "==", b], _), do: a == b
  defp test([a, "!=", b], _), do: a != b
  defp test([a, op, b], _) when op in ~w(-eq -ne -lt -le -gt -ge) do
    {x, y} = {String.to_integer(a), String.to_integer(b)}

    case op do
      "-eq" -> x == y
      "-ne" -> x != y
      "-lt" -> x < y
      "-le" -> x <= y
      "-gt" -> x > y
      "-ge" -> x >= y
    end
  end

  defp test([s], _), do: s != ""
  defp test(_, _), do: false

  defcmd "expr", "evaluate expressions", help: false, usage: "expr INT +|-|*|/|% INT" do
    case args do
      [a, op, b] when op in ~w(+ - * / %) ->
        {x, y} = {String.to_integer(a), String.to_integer(b)}
        r = case op do
          "+" -> x + y
          "-" -> x - y
          "*" -> x * y
          "/" -> div(x, y)
          "%" -> rem(x, y)
        end

        IO.puts(ctx, to_string(r))
        if r == 0, do: 1, else: 0

      _ ->
        IO.err(ctx, "expr: syntax error")
        2
    end
  end

  # -- helpers ------------------------------------------------------------------------------

  @doc """
  Backslash escapes, in one pass (`\\\\n` stays a backslash and an n):
  `\\n \\t \\r \\a \\b \\e \\f \\v \\\\`, `\\xHH`, and octal bytes: `\\NNN`
  (1 to 3 digits) as printf and tr read them, or `\\0NNN` as `echo -e`
  does (`:echo`). `\\0` is a NUL.
  """
  def unescape(s, style \\ :printf) do
    re = if style == :echo, do: ~r/\\(0[0-7]{0,3}|x[0-9a-fA-F]{1,2}|[\\abeEfnrtv])/, else: ~r/\\([0-7]{1,3}|x[0-9a-fA-F]{1,2}|[\\abeEfnrtv])/
    Regex.replace(re, s, fn _, code -> escape_char(code, style) end)
  end

  @escapes %{"\\" => "\\", "a" => "\a", "b" => "\b", "e" => "\e", "E" => "\e", "f" => "\f", "n" => "\n", "r" => "\r", "t" => "\t", "v" => "\v"}

  defp escape_char("x" <> hex, _), do: <<String.to_integer(hex, 16)>>
  defp escape_char("0" <> oct, :echo), do: <<Bitwise.band(String.to_integer("0" <> oct, 8), 255)>>
  defp escape_char(<<d, _::binary>> = oct, _) when d in ?0..?7, do: <<Bitwise.band(String.to_integer(oct, 8), 255)>>
  defp escape_char(c, _), do: @escapes[c]

  defp printf(fmt, args) do
    {out, rest} =
      Regex.split(~r/%[-0-9.]*[sdixfc%]/, fmt, include_captures: true)
      |> Enum.reduce({"", args}, fn piece, {acc, args} ->
        case Regex.run(~r/^%([-0-9.]*)([sdixfc%])$/, piece) do
          [_, _, "%"] -> {acc <> "%", args}
          [_, width, conv] ->
            {arg, rest} = case args do
              [a | r] -> {a, r}
              [] -> {"", []}
            end

            {acc <> pad_printf(convert(conv, arg), width), rest}

          nil -> {acc <> piece, args}
        end
      end)

    if rest != [] and rest != args and String.contains?(fmt, "%"), do: out <> printf(fmt, rest), else: out
  end

  defp convert("s", a), do: a
  defp convert("c", a), do: String.first(a) || ""
  defp convert(c, a) when c in ["d", "i"], do: a |> Integer.parse() |> then(fn {i, _} -> to_string(i); :error -> "0" end)
  defp convert("x", a), do: a |> String.to_integer() |> Integer.to_string(16) |> String.downcase()
  defp convert("f", a), do: a |> Float.parse() |> then(fn {f, _} -> :erlang.float_to_binary(f, decimals: 6); :error -> "0.000000" end)

  defp pad_printf(s, ""), do: s

  defp pad_printf(s, width) do
    case Integer.parse(String.split(width, ".") |> hd()) do
      {w, _} when w < 0 -> String.pad_trailing(s, -w)
      {w, _} -> String.pad_leading(s, w)
      :error -> s
    end
  end
end
