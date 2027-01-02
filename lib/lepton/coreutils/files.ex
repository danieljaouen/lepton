defmodule Lepton.Coreutils.Files do
  @moduledoc """
  GNU coreutils' file tools: `chmod`, `chgrp`, `install`, `link`,
  `unlink`, `mkfifo`, `mknod`, `truncate`, `shred`, `pathchk` and
  `dircolors`.
  """

  import Bitwise
  alias Lepton.{Coreutils, Ctx, IO, Users}

  # -- chmod -----------------------------------------------------------------------------

  @chmod %{"-R" => {:recursive, true}, "--recursive" => {:recursive, true}, "-v" => {:verbose, true}, "--verbose" => {:verbose, true},
           "-c" => {:changes, true}, "--changes" => {:changes, true}, "-f" => {:quiet, true}, "--silent" => {:quiet, true}, "--quiet" => {:quiet, true},
           "--reference" => {:reference, :value}}

  def chmod(args, ctx) do
    # (a MODE such as -w or -x is a mode, not an option)
    {modes, args} = Enum.split_with(args, &Regex.match?(~r/^-[rwxXst]/, &1))

    with {:ok, o, ops} <- Coreutils.parse(args, @chmod, %{recursive: false, verbose: false, changes: false, quiet: false, reference: nil}),
         {:ok, spec, files} <- chmod_operands(ctx, o, modes, ops) do
      Enum.reduce(files, 0, fn f, status ->
        path = Ctx.path(ctx, f)
        paths = if o.recursive, do: tree(path), else: [path]

        Enum.reduce(paths, status, fn p, status ->
          shown = if p == path, do: f, else: Path.join(f, Path.relative_to(p, path))

          with {:ok, st} <- File.stat(p),
               :ok <- Users.check_write(ctx, p),
               old = st.mode &&& 0o7777,
               {:ok, new} <- (case spec do
                 {:mode, m} -> {:ok, m}
                 {:spec, s} -> Coreutils.mode(s, old, st.type == :directory)
               end) |> then(&if(&1 == :error, do: {:error, :mode}, else: &1)),
               :ok <- set_mode(p, new) do
            cond do
              o.verbose or (o.changes and old != new) ->
                if old == new,
                  do: IO.puts(ctx, "mode of '#{shown}' retained as #{octal(new)} (#{mode_string(new)})"),
                  else: IO.puts(ctx, "mode of '#{shown}' changed from #{octal(old)} (#{mode_string(old)}) to #{octal(new)} (#{mode_string(new)})")

              true ->
                :ok
            end

            status
          else
            {:error, :mode} ->
              IO.err(ctx, "chmod: invalid mode: '#{elem(spec, 1)}'")
              throw({:chmod_done, 1})

            {:error, r} ->
              unless o.quiet, do: IO.err(ctx, "chmod: cannot change '#{shown}': #{Coreutils.message(r)}")
              1
          end
        end)
      end)
    else
      {:error, msg} -> Coreutils.fail(ctx, "chmod", msg)
    end
  catch
    {:chmod_done, status} -> status
  end

  defp chmod_operands(ctx, %{reference: ref}, _modes, files) when is_binary(ref) do
    case File.stat(Ctx.path(ctx, ref)) do
      {:ok, st} when files != [] -> {:ok, {:mode, st.mode &&& 0o7777}, files}
      {:ok, _} -> {:error, "missing operand"}
      {:error, r} -> {:error, "failed to get attributes of '#{ref}': #{Coreutils.message(r)}"}
    end
  end

  defp chmod_operands(_ctx, _o, modes, ops) do
    case {modes, ops} do
      {[], [m | files]} when files != [] -> {:ok, {:spec, m}, files}
      {[m], files} when files != [] -> {:ok, {:spec, String.trim_leading(m, "-") |> then(&("-" <> &1))}, files}
      {[m | _], []} -> {:error, "missing operand after '#{m}'"}
      {[], [m]} -> {:error, "missing operand after '#{m}'"}
      _ -> {:error, "missing operand"}
    end
  end

  @doc """
  chmod(2): File.chmod, but for the sticky bit (+t), which Erlang's file
  server drops: the system's chmod sets that one.
  """
  def set_mode(path, mode) do
    with :ok <- File.chmod(path, mode) do
      if (mode &&& 0o1000) != 0 and match?({:ok, %{mode: m}} when (m &&& 0o1000) == 0, File.stat(path)) do
        args = [Integer.to_string(mode, 8), path]

        {_, status} =
          cond do
            File.exists?("/bin/busybox") -> Lepton.Sys.shim("chmod", args)
            exe = System.find_executable("chmod") -> System.cmd(exe, args, stderr_to_stdout: true)
            true -> {"", 1}
          end

        if status == 0, do: :ok, else: {:error, :eperm}
      else
        :ok
      end
    end
  end

  defp octal(m), do: m |> Integer.to_string(8) |> String.pad_leading(4, "0")

  @doc "rwx letters for the permission bits (`rwxr-xr-x`), with s/t."
  def mode_string(m) do
    for {shift, special, letter} <- [{6, 0o4000, "s"}, {3, 0o2000, "s"}, {0, 0o1000, "t"}], into: "" do
      bits = m >>> shift &&& 7
      x = (bits &&& 1) != 0
      s = (m &&& special) != 0
      xch = cond do
        s and x -> letter
        s -> String.upcase(letter)
        x -> "x"
        true -> "-"
      end

      if((bits &&& 4) != 0, do: "r", else: "-") <> if((bits &&& 2) != 0, do: "w", else: "-") <> xch
    end
  end

  # `path` and everything under it, not following symbolic links.
  defp tree(path) do
    case File.lstat(path) do
      {:ok, %{type: :directory}} ->
        children =
          case File.ls(path) do
            {:ok, names} -> Enum.flat_map(Enum.sort(names), &tree(Path.join(path, &1)))
            _ -> []
          end

        [path | children]

      _ ->
        [path]
    end
  end

  # -- chgrp -----------------------------------------------------------------------------

  @chgrp %{"-R" => {:recursive, true}, "--recursive" => {:recursive, true}, "-v" => {:verbose, true}, "--verbose" => {:verbose, true},
           "-c" => {:changes, true}, "--changes" => {:changes, true}, "-f" => {:quiet, true}, "--silent" => {:quiet, true}, "--quiet" => {:quiet, true},
           "-h" => {:nodereference, true}, "--no-dereference" => {:nodereference, true}, "--dereference" => {:nodereference, false},
           "--reference" => {:reference, :value}}

  def chgrp(args, ctx) do
    with {:ok, o, ops} <- Coreutils.parse(args, @chgrp, %{recursive: false, verbose: false, changes: false, quiet: false, nodereference: false, reference: nil}),
         {:ok, gid, group, files} <- chgrp_operands(ctx, o, ops) do
      me = Users.lookup(ctx.user)
      root? = ctx.user == "root"
      member? = root? or (me && (me.gid == gid or Enum.any?(Users.groups_of(me.name), &(elem(&1, 1) == gid))))

      Enum.reduce(files, 0, fn f, status ->
        path = Ctx.path(ctx, f)
        paths = if o.recursive, do: tree(path), else: [path]

        Enum.reduce(paths, status, fn p, status ->
          shown = if p == path, do: f, else: Path.join(f, Path.relative_to(p, path))
          # (-R, -h: the links themselves; otherwise what a link names)
          st = if o.recursive or o.nodereference, do: File.lstat(p), else: File.stat(p)

          case st do
            {:ok, st} ->
              owns? = root? or (me && st.uid == me.uid)

              cond do
                not owns? or not member? ->
                  unless o.quiet, do: IO.err(ctx, "chgrp: changing group of '#{shown}': Operation not permitted")
                  1

                change_group(p, st, gid, o) ->
                  if o.verbose or (o.changes and st.gid != gid), do: IO.puts(ctx, verb(st.gid, gid, shown, group))
                  status

                true ->
                  unless o.quiet, do: IO.err(ctx, "chgrp: changing group of '#{shown}': Operation not permitted")
                  1
              end

            {:error, r} ->
              unless o.quiet, do: IO.err(ctx, "chgrp: cannot access '#{shown}': #{Coreutils.message(r)}")
              1
          end
        end)
      end)
    else
      {:error, msg} -> Coreutils.fail(ctx, "chgrp", msg)
    end
  end

  defp change_group(p, st, gid, o) do
    if st.type == :symlink and (o.recursive or o.nodereference),
      do: Users.lchown(p, st.uid, gid),
      else: File.chgrp(p, gid) == :ok
  end

  defp verb(old, new, shown, group) do
    names = Users.names_by_id().groups
    if old == new, do: "group of '#{shown}' retained as #{group}", else: "changed group of '#{shown}' from #{Map.get(names, old, old)} to #{group}"
  end

  defp chgrp_operands(ctx, %{reference: ref}, files) when is_binary(ref) do
    case File.stat(Ctx.path(ctx, ref)) do
      {:ok, st} when files != [] -> {:ok, st.gid, Map.get(Users.names_by_id().groups, st.gid, to_string(st.gid)), files}
      {:ok, _} -> {:error, "missing operand"}
      {:error, r} -> {:error, "failed to get attributes of '#{ref}': #{Coreutils.message(r)}"}
    end
  end

  defp chgrp_operands(_ctx, _o, [group | files]) when files != [] do
    gid =
      case Integer.parse(group) do
        {n, ""} -> n
        _ -> Users.group_id(group)
      end

    if gid, do: {:ok, gid, group, files}, else: {:error, "invalid group: '#{group}'"}
  end

  defp chgrp_operands(_ctx, _o, [g]), do: {:error, "missing operand after '#{g}'"}
  defp chgrp_operands(_ctx, _o, _), do: {:error, "missing operand"}

  # -- install ---------------------------------------------------------------------------

  @install %{"-d" => {:dirs, true}, "--directory" => {:dirs, true}, "-D" => {:leading, true}, "-m" => {:mode, :value}, "--mode" => {:mode, :value},
             "-o" => {:owner, :value}, "--owner" => {:owner, :value}, "-g" => {:group, :value}, "--group" => {:group, :value},
             "-t" => {:target, :value}, "--target-directory" => {:target, :value}, "-T" => {:no_target, true}, "--no-target-directory" => {:no_target, true},
             "-p" => {:preserve, true}, "--preserve-timestamps" => {:preserve, true}, "-v" => {:verbose, true}, "--verbose" => {:verbose, true},
             "-C" => {:compare, true}, "--compare" => {:compare, true}, "-c" => {:ignored, true}, "-s" => {:strip, true}, "--strip" => {:strip, true}}

  def install(args, ctx) do
    defaults = %{dirs: false, leading: false, mode: nil, owner: nil, group: nil, target: nil, no_target: false, preserve: false, verbose: false, compare: false, ignored: false, strip: false}

    with {:ok, o, ops} <- Coreutils.parse(args, @install, defaults),
         {:ok, mode} <- install_mode(o.mode),
         {:ok, owner} <- install_owner(ctx, o) do
      cond do
        o.dirs ->
          if ops == [], do: Coreutils.fail(ctx, "install", "missing file operand"), else: Enum.reduce(ops, 0, &(install_dir(ctx, &1, mode, owner, o) |> max(&2)))

        o.target ->
          dir = Ctx.path(ctx, o.target)
          if o.leading, do: make_parents(ctx, dir, o)

          cond do
            ops == [] -> Coreutils.fail(ctx, "install", "missing file operand")
            not File.dir?(dir) -> Coreutils.fail(ctx, "install", "target '#{o.target}' is not a directory")
            true -> Enum.reduce(ops, 0, fn src, st -> max(st, install_file(ctx, src, Path.join(dir, Path.basename(src)), mode, owner, o)) end)
          end

        length(ops) < 2 ->
          Coreutils.fail(ctx, "install", if(ops == [], do: "missing file operand", else: "missing destination file operand after '#{hd(ops)}'"))

        true ->
          {sources, [dest]} = Enum.split(ops, -1)
          dest_path = Ctx.path(ctx, dest)

          cond do
            length(sources) == 1 and (o.no_target or not File.dir?(dest_path)) ->
              if o.leading, do: make_parents(ctx, Path.dirname(dest_path), o)
              install_file(ctx, hd(sources), dest_path, mode, owner, o)

            File.dir?(dest_path) and not o.no_target ->
              Enum.reduce(sources, 0, fn src, st -> max(st, install_file(ctx, src, Path.join(dest_path, Path.basename(src)), mode, owner, o)) end)

            true ->
              Coreutils.fail(ctx, "install", "target '#{dest}' is not a directory")
          end
      end
    else
      {:error, msg} -> Coreutils.fail(ctx, "install", msg)
    end
  end

  defp install_mode(nil), do: {:ok, 0o755}

  defp install_mode(spec) do
    case Coreutils.mode(spec, 0o755, true) do
      {:ok, m} -> {:ok, m}
      :error -> {:error, "invalid mode '#{spec}'"}
    end
  end

  # -o and -g: root's (chown's rule)
  defp install_owner(_ctx, %{owner: nil, group: nil}), do: {:ok, nil}
  defp install_owner(%{user: u}, _o) when u != "root", do: {:error, "-o and -g need root (sudo install ...)"}

  defp install_owner(_ctx, o) do
    user = o.owner && Users.lookup(o.owner)
    gid = o.group && Users.group_id(o.group)

    cond do
      o.owner && !user -> {:error, "invalid user '#{o.owner}'"}
      o.group && !gid -> {:error, "invalid group '#{o.group}'"}
      true -> {:ok, {user && user.uid, gid || (user && user.gid)}}
    end
  end

  defp make_parents(ctx, dir, o) do
    missing = dir |> Path.split() |> Enum.scan(&Path.join(&2, &1)) |> Enum.reject(&File.dir?/1)

    for d <- missing, Users.check_write(ctx, d) == :ok do
      Users.own_new(ctx, d, fn -> File.mkdir(d) end)
      if o.verbose, do: IO.puts(ctx, "install: creating directory '#{Ctx.tildify(ctx, d)}'")
    end
  end

  defp install_dir(ctx, d, mode, owner, o) do
    path = Ctx.path(ctx, d)

    with :ok <- Users.check_write(ctx, path) do
      make_parents(ctx, path, o)

      if File.dir?(path) do
        File.chmod(path, mode)
        set_owner(path, owner)
        0
      else
        Coreutils.fail(ctx, "install", "cannot create directory '#{d}'")
      end
    else
      {:error, r} -> Coreutils.fail(ctx, "install", "cannot create directory '#{d}': #{Coreutils.message(r)}")
    end
  end

  defp install_file(ctx, src, dest, mode, owner, o) do
    src_path = Ctx.path(ctx, src)

    cond do
      File.dir?(src_path) ->
        Coreutils.fail(ctx, "install", "omitting directory '#{src}'")

      o.compare and same_file?(src_path, dest, mode) ->
        0

      true ->
        with :ok <- Users.check_read(ctx, src_path),
             :ok <- Users.check_write(ctx, dest),
             # (a new file: an old one there is replaced, not written through, as GNU's)
             _ <- File.rm(dest),
             :ok <- Users.own_new(ctx, dest, fn -> Lepton.Copy.copy(src_path, dest) end),
             :ok <- set_mode(dest, mode) do
          set_owner(dest, owner)

          if o.preserve do
            with {:ok, st} <- File.stat(src_path, time: :posix), do: File.touch(dest, st.mtime)
          end

          if o.verbose, do: IO.puts(ctx, "'#{src}' -> '#{shown(ctx, dest)}'")
          0
        else
          {:error, r} -> Coreutils.fail(ctx, "install", "cannot install '#{src}': #{Coreutils.message(r)}")
        end
    end
  end

  # (a path as the command line gave it: relative to the current folder)
  defp shown(ctx, path), do: if(String.starts_with?(path, ctx.cwd <> "/"), do: Path.relative_to(path, ctx.cwd), else: path)

  defp same_file?(a, b, mode) do
    with {:ok, sb} <- File.stat(b),
         true <- (sb.mode &&& 0o7777) == mode,
         {:ok, da} <- File.read(a),
         {:ok, db} <- File.read(b) do
      da == db
    else
      _ -> false
    end
  end

  defp set_owner(_path, nil), do: :ok
  defp set_owner(path, {uid, gid}), do: with({:ok, st} <- File.stat(path), do: Users.lchown(path, uid || st.uid, gid || st.gid))

  # -- link / unlink ---------------------------------------------------------------------

  def link([f1, f2], ctx) do
    target = Ctx.path(ctx, f1)
    link = Ctx.path(ctx, f2)

    with :ok <- Users.check_read(ctx, target),
         :ok <- Users.check_write(ctx, link, link: true),
         :ok <- File.ln(target, link) do
      0
    else
      {:error, r} -> Coreutils.fail(ctx, "link", "cannot create link '#{f2}' to '#{f1}': #{Coreutils.message(r)}")
    end
  end

  def link(args, ctx), do: operand_error(ctx, "link", args, 2)

  def unlink([f], ctx) do
    path = Ctx.path(ctx, f)

    with :ok <- Users.check_write(ctx, path, link: true),
         {:ok, st} <- File.lstat(path),
         true <- st.type != :directory || {:error, :eisdir},
         :ok <- File.rm(path) do
      0
    else
      {:error, r} -> Coreutils.fail(ctx, "unlink", "cannot unlink '#{f}': #{Coreutils.message(r)}")
    end
  end

  def unlink(args, ctx), do: operand_error(ctx, "unlink", args, 1)

  defp operand_error(ctx, name, args, n) do
    cond do
      args == [] -> Coreutils.fail(ctx, name, "missing operand")
      length(args) < n -> Coreutils.fail(ctx, name, "missing operand after '#{List.last(args)}'")
      true -> Coreutils.fail(ctx, name, "extra operand '#{Enum.at(args, n)}'")
    end
  end

  # -- mkfifo / mknod --------------------------------------------------------------------

  def mkfifo(args, ctx) do
    with {:ok, o, names} <- Coreutils.parse(args, %{"-m" => {:mode, :value}, "--mode" => {:mode, :value}}, %{mode: nil}),
         true <- names != [] || {:error, "missing operand"},
         {:ok, mode} <- node_mode(o.mode) do
      Enum.reduce(names, 0, fn n, status ->
        path = Ctx.path(ctx, n)

        with :ok <- Users.check_write(ctx, path),
             true <- !File.exists?(path) || {:error, :eexist},
             :ok <- Users.own_new(ctx, path, fn -> Lepton.Sys.mkfifo(path) end) do
          File.chmod(path, mode)
          status
        else
          {:error, r} -> Coreutils.fail(ctx, "mkfifo", "cannot create fifo '#{n}': #{Coreutils.message(r)}")
        end
      end)
    else
      {:error, msg} -> Coreutils.fail(ctx, "mkfifo", msg)
    end
  end

  defp node_mode(nil), do: {:ok, 0o644}

  defp node_mode(spec) do
    case Coreutils.mode(spec, 0o666) do
      {:ok, m} -> {:ok, m}
      :error -> {:error, "invalid mode"}
    end
  end

  def mknod(args, ctx) do
    with {:ok, o, ops} <- Coreutils.parse(args, %{"-m" => {:mode, :value}, "--mode" => {:mode, :value}}, %{mode: nil}),
         {:ok, mode} <- node_mode(o.mode) do
      case ops do
        [name, "p"] ->
          mkfifo(if(o.mode, do: ["-m", o.mode, name], else: [name]), ctx)

        [_, "p" | _] ->
          Coreutils.fail(ctx, "mknod", "fifos do not have major and minor device numbers")

        [name, type, major, minor] when type in ["b", "c", "u"] ->
          with {:ok, _} <- Coreutils.int(major, "major device number"),
               {:ok, _} <- Coreutils.int(minor, "minor device number") do
            path = Ctx.path(ctx, name)

            case Lepton.Sys.shim("mknod", ["-m", Integer.to_string(mode, 8), path, if(type == "u", do: "c", else: type), major, minor]) do
              {_, 0} -> 0
              {out, _} -> Coreutils.fail(ctx, "mknod", String.trim(out))
            end
          else
            {:error, msg} -> Coreutils.fail(ctx, "mknod", msg)
          end

        [_, type] when type in ["b", "c", "u"] ->
          Coreutils.fail(ctx, "mknod", "special files require major and minor device numbers")

        [_, type | _] when type not in ["b", "c", "u", "p"] ->
          Coreutils.fail(ctx, "mknod", "invalid device type '#{type}'")

        _ ->
          Coreutils.fail(ctx, "mknod", "missing operand")
      end
    else
      {:error, msg} -> Coreutils.fail(ctx, "mknod", msg)
    end
  end

  # -- truncate --------------------------------------------------------------------------

  @truncate %{"-s" => {:size, :value}, "--size" => {:size, :value}, "-r" => {:reference, :value}, "--reference" => {:reference, :value},
              "-c" => {:no_create, true}, "--no-create" => {:no_create, true}, "-o" => {:blocks, true}, "--io-blocks" => {:blocks, true}}

  def truncate(args, ctx) do
    with {:ok, o, files} <- Coreutils.parse(args, @truncate, %{size: nil, reference: nil, no_create: false, blocks: false}),
         true <- (o.size || o.reference) != nil || {:error, "you must specify either '--size' or '--reference'"},
         true <- files != [] || {:error, "missing file operand"},
         {:ok, op} <- size_op(o.size),
         {:ok, ref} <- ref_size(ctx, o.reference) do
      Enum.reduce(files, 0, fn f, status ->
        path = Ctx.path(ctx, f)

        cond do
          File.dir?(path) ->
            Coreutils.fail(ctx, "truncate", "cannot open '#{f}' for writing: Is a directory")

          o.no_create and not File.exists?(path) ->
            status

          true ->
            current = case File.stat(path) do
              {:ok, st} -> st.size
              _ -> 0
            end

            base = ref || current
            new = apply_size(op, base, current, ref)

            with :ok <- Users.check_write(ctx, path),
                 :ok <- Users.own_new(ctx, path, fn -> set_size(path, new) end) do
              status
            else
              {:error, r} -> Coreutils.fail(ctx, "truncate", "cannot open '#{f}' for writing: #{Coreutils.message(r)}")
            end
        end
      end)
    else
      {:error, msg} -> Coreutils.fail(ctx, "truncate", msg)
    end
  end

  defp size_op(nil), do: {:ok, nil}

  defp size_op(spec) do
    {kind, rest} =
      case spec do
        "+" <> r -> {:add, r}
        "-" <> r -> {:sub, r}
        "<" <> r -> {:at_most, r}
        ">" <> r -> {:at_least, r}
        "/" <> r -> {:round_down, r}
        "%" <> r -> {:round_up, r}
        r -> {:set, r}
      end

    case Coreutils.size(rest) do
      {:ok, n} when kind in [:round_down, :round_up] and n == 0 -> {:error, "division by zero"}
      {:ok, n} -> {:ok, {kind, n}}
      {:error, _} -> {:error, "invalid number: '#{spec}'"}
    end
  end

  defp ref_size(_ctx, nil), do: {:ok, nil}

  defp ref_size(ctx, f) do
    case File.stat(Ctx.path(ctx, f)) do
      {:ok, st} -> {:ok, st.size}
      {:error, r} -> {:error, "cannot stat '#{f}': #{Coreutils.message(r)}"}
    end
  end

  # (-r with a relative -s: relative to the reference's size)
  defp apply_size(nil, _base, _cur, ref), do: ref
  defp apply_size({:set, n}, _base, _cur, _ref), do: n
  defp apply_size({:add, n}, base, _cur, _ref), do: base + n
  defp apply_size({:sub, n}, base, _cur, _ref), do: max(base - n, 0)
  defp apply_size({:at_most, n}, base, _cur, _ref), do: min(base, n)
  defp apply_size({:at_least, n}, base, _cur, _ref), do: max(base, n)
  defp apply_size({:round_down, n}, base, _cur, _ref), do: div(base, n) * n
  defp apply_size({:round_up, n}, base, _cur, _ref), do: div(base + n - 1, n) * n

  defp set_size(path, size) do
    with {:ok, fd} <- :file.open(String.to_charlist(path), [:read, :write, :raw, :binary]) do
      try do
        with {:ok, _} <- :file.position(fd, size), do: :file.truncate(fd)
      after
        :file.close(fd)
      end
    end
  end

  # -- shred -----------------------------------------------------------------------------

  @shred %{"-n" => {:passes, :value}, "--iterations" => {:passes, :value}, "-z" => {:zero, true}, "--zero" => {:zero, true},
           "-u" => {:remove, true}, "--remove" => {:remove, :optional, "wipesync"}, "-v" => {:verbose, true}, "--verbose" => {:verbose, true},
           "-s" => {:size, :value}, "--size" => {:size, :value}, "-x" => {:exact, true}, "--exact" => {:exact, true}, "-f" => {:force, true}, "--force" => {:force, true}}

  def shred(args, ctx) do
    defaults = %{passes: "3", zero: false, remove: false, verbose: false, size: nil, exact: false, force: false}

    with {:ok, o, files} <- Coreutils.parse(args, @shred, defaults),
         true <- files != [] || {:error, "missing file operand"},
         {:ok, passes} <- Coreutils.int(o.passes, "number of passes"),
         {:ok, size} <- if(o.size, do: Coreutils.size(o.size, "file size"), else: {:ok, nil}) do
      Enum.reduce(files, 0, fn f, status ->
        path = Ctx.path(ctx, f)

        with :ok <- Users.check_write(ctx, path),
             {:ok, st} <- File.stat(path),
             true <- st.type == :regular || {:error, :einval},
             :ok <- if(o.force, do: File.chmod(path, (st.mode &&& 0o7777) ||| 0o200), else: :ok) do
          len = size || if(o.exact, do: st.size, else: div(st.size + 4095, 4096) * 4096)
          total = passes + if(o.zero, do: 1, else: 0)

          result =
            Enum.reduce_while(1..total//1, :ok, fn i, :ok ->
              zero = o.zero and i == total
              if o.verbose, do: IO.err(ctx, "shred: #{f}: pass #{i}/#{total} (#{if zero, do: "000000", else: "random"})...")

              case overwrite(path, len, zero) do
                :ok -> {:cont, :ok}
                e -> {:halt, e}
              end
            end)

          with :ok <- result do
            if o.remove, do: remove(ctx, f, path, o.verbose)
            status
          else
            {:error, r} -> Coreutils.fail(ctx, "shred", "#{f}: #{Coreutils.message(r)}")
          end
        else
          {:error, :einval} -> Coreutils.fail(ctx, "shred", "#{f}: invalid file type")
          {:error, r} -> Coreutils.fail(ctx, "shred", "#{f}: failed to open for writing: #{Coreutils.message(r)}")
        end
      end)
    else
      {:error, msg} -> Coreutils.fail(ctx, "shred", msg)
    end
  end

  defp overwrite(path, len, zero) do
    with {:ok, fd} <- :file.open(String.to_charlist(path), [:read, :write, :raw, :binary]) do
      try do
        Stream.unfold(len, fn
          0 -> nil
          left -> {min(left, 65_536), left - min(left, 65_536)}
        end)
        |> Enum.reduce_while(:ok, fn n, :ok ->
          data = if zero, do: :binary.copy(<<0>>, n), else: :crypto.strong_rand_bytes(n)
          case :file.write(fd, data) do
            :ok -> {:cont, :ok}
            e -> {:halt, e}
          end
        end)
        |> then(fn r -> with(:ok <- r, do: :file.sync(fd)) end)
      after
        :file.close(fd)
      end
    end
  end

  # (as GNU: renamed to shorter and shorter names of zeros before it goes)
  defp remove(ctx, f, path, verbose) do
    if verbose, do: IO.err(ctx, "shred: #{f}: removing")
    dir = Path.dirname(path)

    final =
      Enum.reduce(String.length(Path.basename(path))..1//-1, path, fn n, cur ->
        next = Path.join(dir, String.duplicate("0", n))

        if not File.exists?(next) and File.rename(cur, next) == :ok do
          if verbose, do: IO.err(ctx, "shred: #{f}: renamed to #{Path.relative_to(next, Path.dirname(Ctx.path(ctx, f))) |> then(&Path.join(Path.dirname(f), &1))}")
          next
        else
          cur
        end
      end)

    File.rm(final)
    if verbose, do: IO.err(ctx, "shred: #{f}: removed")
  end

  # -- pathchk ---------------------------------------------------------------------------

  def pathchk(args, ctx) do
    with {:ok, o, names} <- Coreutils.parse(args, %{"-p" => {:posix, true}, "-P" => {:extra, true}, "--portability" => {:both, true}}, %{posix: false, extra: false, both: false}),
         true <- names != [] || {:error, "missing operand"} do
      posix = o.posix or o.both
      extra = o.extra or o.both
      {name_max, path_max} = if posix, do: {14, 256}, else: {255, 4096}

      Enum.reduce(names, 0, fn name, status ->
        parts = String.split(name, "/", trim: true)

        bad = if posix, do: Enum.find(String.graphemes(name), &(not Regex.match?(~r/^[A-Za-z0-9._\/-]$/, &1)))
        long = Enum.find(parts, &(byte_size(&1) > name_max))

        problem =
          cond do
            extra and name == "" -> "empty file name"
            extra and Enum.any?(parts, &String.starts_with?(&1, "-")) -> "leading '-' in a component of file name '#{name}'"
            bad -> "nonportable character '#{bad}' in file name '#{name}'"
            byte_size(name) >= path_max -> "limit #{path_max - 1} exceeded by length #{byte_size(name)} of file name '#{name}'"
            long -> "limit #{name_max} exceeded by length #{byte_size(long)} of file name component '#{long}'"
            not posix and name != "" -> unsearchable(ctx, name)
            true -> nil
          end

        if problem, do: Coreutils.fail(ctx, "pathchk", problem), else: status
      end)
    else
      {:error, msg} -> Coreutils.fail(ctx, "pathchk", msg)
    end
  end

  # (an existing folder on the way that can't be searched)
  defp unsearchable(ctx, name) do
    path = Ctx.path(ctx, name)
    dirs = path |> Path.dirname() |> Path.split() |> Enum.scan(&Path.join(&2, &1))

    Enum.find_value(dirs, fn d ->
      case File.stat(d) do
        {:ok, %{type: :directory}} -> if Users.check_read(ctx, d) == :ok, do: nil, else: "#{d}: Permission denied"
        {:ok, _} -> "'#{name}': Not a directory"
        _ -> nil
      end
    end)
  end

  # -- dircolors -------------------------------------------------------------------------

  @database """
  # Configuration for dircolors: what ls shows in colour (LS_COLORS).
  # Write your own: dircolors -p > ~/.dircolors, edit it, then in your
  # shell's start-up: eval "$(dircolors ~/.dircolors)"
  TERM *
  # rs: reset, di: directory, ln: symbolic link, or: a link to nothing,
  # pi: named pipe, so: socket, bd/cd: block/character device, ex: executable
  RESET 0
  DIR 01;34
  LINK 01;36
  ORPHAN 40;31;01
  FIFO 40;33
  SOCK 01;35
  BLK 40;33;01
  CHR 40;33;01
  SETUID 37;41
  SETGID 30;43
  STICKY_OTHER_WRITABLE 30;42
  OTHER_WRITABLE 34;42
  STICKY 37;44
  EXEC 01;32
  # archives
  .tar 01;31
  .tgz 01;31
  .gz 01;31
  .xz 01;31
  .zst 01;31
  .bz2 01;31
  .zip 01;31
  .7z 01;31
  .deb 01;31
  .rpm 01;31
  .apk 01;31
  .iso 01;31
  # images
  .jpg 01;35
  .jpeg 01;35
  .png 01;35
  .gif 01;35
  .webp 01;35
  .svg 01;35
  .tif 01;35
  .tiff 01;35
  .heic 01;35
  # audio and video
  .mp3 00;36
  .flac 00;36
  .ogg 00;36
  .opus 00;36
  .wav 00;36
  .m4a 00;36
  .mp4 01;35
  .mkv 01;35
  .webm 01;35
  .mov 01;35
  """

  @keys %{"RESET" => "rs", "NORMAL" => "no", "NORM" => "no", "FILE" => "fi", "DIR" => "di", "LINK" => "ln", "SYMLINK" => "ln", "ORPHAN" => "or",
          "MISSING" => "mi", "FIFO" => "pi", "PIPE" => "pi", "SOCK" => "so", "DOOR" => "do", "BLK" => "bd", "BLOCK" => "bd", "CHR" => "cd", "CHAR" => "cd",
          "EXEC" => "ex", "SETUID" => "su", "SETGID" => "sg", "STICKY" => "st", "OTHER_WRITABLE" => "ow", "OWR" => "ow",
          "STICKY_OTHER_WRITABLE" => "tw", "OWT" => "tw", "CAPABILITY" => "ca", "MULTIHARDLINK" => "mh", "LEFTCODE" => "lc", "LEFT" => "lc",
          "RIGHTCODE" => "rc", "RIGHT" => "rc", "ENDCODE" => "ec", "END" => "ec"}

  def dircolors(args, ctx) do
    spec = %{"-b" => {:shell, :sh}, "--sh" => {:shell, :sh}, "--bourne-shell" => {:shell, :sh}, "-c" => {:shell, :csh}, "--csh" => {:shell, :csh},
             "--c-shell" => {:shell, :csh}, "-p" => {:print, true}, "--print-database" => {:print, true}, "--print-ls-colors" => {:print_ls, true}}

    with {:ok, o, files} <- Coreutils.parse(args, spec, %{shell: nil, print: false, print_ls: false}) do
      cond do
        o.print and files != [] ->
          Coreutils.fail(ctx, "dircolors", "extra operand '#{hd(files)}'\nfile operands cannot be combined with --print-database (-p)")

        o.print ->
          IO.write(ctx, @database)
          0

        length(files) > 1 ->
          Coreutils.fail(ctx, "dircolors", "extra operand '#{Enum.at(files, 1)}'")

        true ->
          source = if files == [], do: {:ok, @database}, else: Coreutils.read(ctx, hd(files))

          with {:ok, text} <- source do
            term = Lepton.Ctx.get_env(ctx, "TERM", "xterm-256color")
            value = ls_colors(text, term)

            cond do
              o.print_ls ->
                for entry <- String.split(value, ":", trim: true) do
                  [k, v] = String.split(entry, "=", parts: 2)
                  IO.puts(ctx, "\e[#{v}m#{k}\e[0m")
                end

              (o.shell || guess_shell(ctx)) == :csh ->
                IO.puts(ctx, "setenv LS_COLORS '#{value}'")

              true ->
                IO.puts(ctx, "LS_COLORS='#{value}';\nexport LS_COLORS")
            end

            0
          else
            {:error, msg} -> Coreutils.fail(ctx, "dircolors", msg)
          end
      end
    else
      {:error, msg} -> Coreutils.fail(ctx, "dircolors", msg)
    end
  end

  defp guess_shell(ctx) do
    if Lepton.Ctx.get_env(ctx, "SHELL", "") |> Path.basename() |> String.ends_with?("csh"), do: :csh, else: :sh
  end

  @doc "The LS_COLORS value a dircolors database gives for terminal `term`."
  def ls_colors(text, term) do
    {entries, _} =
      text
      |> String.split("\n")
      |> Enum.map(&(&1 |> String.replace(~r/(^|\s)#.*$/, "") |> String.trim()))
      |> Enum.reject(&(&1 == ""))
      # (`applies`: whether the last run of TERM lines matched, true before any;
      # consecutive TERM lines: any of them)
      |> Enum.reduce({[], {true, false}}, fn line, {acc, {applies, after_term}} ->
        case String.split(line, ~r/\s+/, parts: 2) do
          [t, pattern] when t in ["TERM", "COLORTERM"] ->
            subject = if t == "TERM", do: term, else: "truecolor"
            m = Regex.match?(Lepton.Commands.Core.glob_regex(pattern), subject)
            {acc, {(after_term and applies) or m, true}}

          [key, value] ->
            cond do
              not applies -> {acc, {false, false}}
              String.starts_with?(key, ".") -> {[{"*" <> key, value} | acc], {true, false}}
              String.starts_with?(key, "*") -> {[{key, value} | acc], {true, false}}
              k = @keys[String.upcase(key)] -> {[{k, value} | acc], {true, false}}
              true -> {acc, {true, false}}
            end

          _ ->
            {acc, {applies, after_term}}
        end
      end)

    entries |> Enum.reverse() |> Enum.map_join("", fn {k, v} -> "#{k}=#{v}:" end)
  end
end
