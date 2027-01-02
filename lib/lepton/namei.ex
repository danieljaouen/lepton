defmodule Lepton.Namei do
  @moduledoc """
  `namei`: follow a path name, one component at a time, through every
  symbolic link on the way, as util-linux's namei shows it.

      f: /usr/bin/vi
       d /
       d usr
       d bin
       l vi -> vim
         - vim

  Each line is a component: its type (`d` folder, `l` link, `-` file,
  `c`/`b` devices, `p` a FIFO, `s` a socket, `D` a mount point with
  `-x`), or its mode with `-m`, its owner and group with `-o`. A link's
  target is followed (unless `-n`), indented under it. A component that
  isn't there ends the path: `NAME - No such file or directory`, and
  exit status 1.
  """

  alias Lepton.{Ctx, IO}

  @usage "namei [-l] [-m] [-o] [-n] [-v] [-x] PATH..."
  @max_links 40

  def usage, do: @usage

  def cli(args, ctx) do
    case parse(args, %{modes: false, owners: false, nofollow: false, vertical: false, mounts: false}, []) do
      {:error, msg} ->
        IO.err(ctx, "namei: " <> msg <> "\nusage: " <> @usage)
        1

      {_opts, []} ->
        IO.err(ctx, "namei: pathname argument is missing\nusage: " <> @usage)
        1

      {opts, paths} ->
        mounts = if opts.mounts, do: MapSet.new(Lepton.Sys.mounts(), & &1.dir), else: MapSet.new()
        users = if opts.owners, do: Lepton.Users.names_by_id(), else: %{users: %{}, groups: %{}}

        Enum.reduce(paths, 0, fn path, status ->
          IO.puts(ctx, "f: " <> path)
          {entries, ok, _} = walk(ctx, path, 0, @max_links, opts.nofollow)
          print(ctx, entries, opts, mounts, users)
          if ok, do: status, else: 1
        end)
    end
  end

  defp parse([], opts, paths), do: {opts, Enum.reverse(paths)}
  defp parse(["--" | rest], opts, paths), do: {opts, Enum.reverse(paths) ++ rest}
  defp parse(["--long" | rest], opts, paths), do: parse(rest, %{opts | modes: true, owners: true, vertical: true}, paths)
  defp parse(["--modes" | rest], opts, paths), do: parse(rest, %{opts | modes: true}, paths)
  defp parse(["--owners" | rest], opts, paths), do: parse(rest, %{opts | owners: true}, paths)
  defp parse(["--nosymlinks" | rest], opts, paths), do: parse(rest, %{opts | nofollow: true}, paths)
  defp parse(["--vertical" | rest], opts, paths), do: parse(rest, %{opts | vertical: true}, paths)
  defp parse(["--mountpoints" | rest], opts, paths), do: parse(rest, %{opts | mounts: true}, paths)

  defp parse(["-" <> flags = arg | rest], opts, paths) when flags != "" do
    Enum.reduce_while(String.graphemes(flags), opts, fn
      "l", o -> {:cont, %{o | modes: true, owners: true, vertical: true}}
      "m", o -> {:cont, %{o | modes: true}}
      "o", o -> {:cont, %{o | owners: true}}
      "n", o -> {:cont, %{o | nofollow: true}}
      "v", o -> {:cont, %{o | vertical: true}}
      "x", o -> {:cont, %{o | mounts: true}}
      # (SELinux contexts: none here)
      "Z", o -> {:cont, o}
      _, _ -> {:halt, {:error, "invalid option: #{arg}"}}
    end)
    |> case do
      {:error, _} = e -> e
      opts -> parse(rest, opts, paths)
    end
  end

  defp parse([p | rest], opts, paths), do: parse(rest, opts, [p | paths])

  # The components of `path`, followed: `{entries, ok?, final}`, each entry
  # `%{level, name, stat, target}` (or `%{level, name, error}`), `final`
  # the path it comes to, links resolved.
  @doc false
  def walk(ctx, path, level, links, nofollow \\ false) do
    {start, parts} =
      if String.starts_with?(path, "/"),
        do: {"/", Path.split(path) |> tl()},
        else: {ctx.cwd, Path.split(path)}

    first = if String.starts_with?(path, "/"), do: [entry("/", "/", level)], else: []
    do_walk(start, parts, level, links, nofollow, Enum.reverse(first))
  end

  defp do_walk(dir, [], _level, _links, _nofollow, acc), do: {Enum.reverse(acc), true, dir}

  defp do_walk(dir, [part | rest], level, links, nofollow, acc) do
    full = Path.join(dir, part)
    e = entry(full, part, level)

    cond do
      e[:error] ->
        {Enum.reverse([e | acc]), false, full}

      # (-n: the link itself, when it is the last; one on the way is followed, not shown)
      e.stat.type == :symlink and nofollow and rest == [] ->
        {Enum.reverse([e | acc]), true, full}

      e.stat.type == :symlink and links <= 0 ->
        {Enum.reverse([%{e | target: nil} |> Map.put(:error, "Too many levels of symbolic links") | acc]), false, full}

      e.stat.type == :symlink ->
        # (the target, from the link's folder, or from / for an absolute one)
        {sub, ok, final} = walk(%Ctx{cwd: dir, env: %{}}, e.target, level + 1, links - 1, nofollow)
        acc = if nofollow and ok, do: [e | acc], else: Enum.reverse(sub, [e | acc])

        if ok and rest != [],
          do: do_walk(final, rest, level, links - 1, nofollow, acc),
          else: {Enum.reverse(acc), ok, final}

      rest != [] and e.stat.type != :directory ->
        {Enum.reverse([%{level: level, name: hd(rest), error: "Not a directory"}, e | acc]), false, full}

      true ->
        do_walk(full, rest, level, links, nofollow, [e | acc])
    end
  end

  defp entry(full, name, level) do
    case File.lstat(full) do
      {:ok, st} ->
        target = if st.type == :symlink, do: elem(File.read_link(full), 1)
        %{level: level, name: name, full: full, stat: st, target: target}

      {:error, reason} ->
        %{level: level, name: name, error: reason |> :file.format_error() |> to_string() |> error_text()}
    end
  end

  defp error_text("no such file or directory"), do: "No such file or directory"
  defp error_text("permission denied"), do: "Permission denied"
  defp error_text("not a directory"), do: "Not a directory"
  defp error_text(other), do: other

  defp print(ctx, entries, opts, mounts, users) do
    uw = entries |> Enum.map(&owner(&1, :uid, users)) |> Enum.map(&String.length/1) |> Enum.max(fn -> 0 end)
    gw = entries |> Enum.map(&owner(&1, :gid, users)) |> Enum.map(&String.length/1) |> Enum.max(fn -> 0 end)

    for e <- entries do
      indent = String.duplicate("  ", e.level)

      line =
        case e do
          %{error: err} ->
            # (where the type would be: blank)
            pad = if opts.modes, do: String.duplicate(" ", 10), else: " "
            owners = if opts.owners, do: " " <> String.duplicate(" ", uw) <> " " <> String.duplicate(" ", gw), else: ""
            lead(indent, pad <> owners, opts) <> " #{e.name} - #{err}"

          _ ->
            mode = if opts.modes, do: mode_string(e, mounts), else: type_char(e, mounts)

            owners =
              if opts.owners,
                do: " " <> String.pad_trailing(owner(e, :uid, users), uw) <> " " <> String.pad_trailing(owner(e, :gid, users), gw),
                else: ""

            name = if e.target, do: "#{e.name} -> #{e.target}", else: e.name
            lead(indent, mode <> owners, opts) <> " " <> name
        end

      IO.puts(ctx, String.trim_trailing(line))
    end
  end

  # -v: the modes in one column, the names indented after them.
  defp lead(indent, fields, %{vertical: true}), do: fields <> indent
  defp lead(indent, fields, _), do: indent <> " " <> fields

  defp owner(%{stat: st}, :uid, users), do: Map.get(users.users, st.uid, to_string(st.uid))
  defp owner(%{stat: st}, :gid, users), do: Map.get(users.groups, st.gid, to_string(st.gid))
  defp owner(_, _, _), do: ""

  defp type_char(%{stat: %{type: :directory}, full: full}, mounts), do: if(MapSet.member?(mounts, full), do: "D", else: "d")
  defp type_char(%{stat: %{type: :symlink}}, _), do: "l"
  defp type_char(%{stat: %{type: :regular}}, _), do: "-"
  defp type_char(%{stat: %{type: :device, mode: mode}}, _), do: if(Bitwise.band(mode, 0o170000) == 0o060000, do: "b", else: "c")
  defp type_char(%{stat: %{mode: mode}}, _) do
    case Bitwise.band(mode, 0o170000) do
      0o010000 -> "p"
      0o140000 -> "s"
      0o060000 -> "b"
      0o020000 -> "c"
      _ -> "?"
    end
  end

  defp mode_string(%{stat: st} = e, mounts) do
    import Bitwise
    m = st.mode

    bits =
      for {r, w, x, s, sc} <- [{0o400, 0o200, 0o100, 0o4000, "s"}, {0o040, 0o020, 0o010, 0o2000, "s"}, {0o004, 0o002, 0o001, 0o1000, "t"}], into: "" do
        exec =
          case {band(m, x) != 0, band(m, s) != 0} do
            {true, true} -> sc
            {false, true} -> String.upcase(sc)
            {true, false} -> "x"
            _ -> "-"
          end

        if(band(m, r) != 0, do: "r", else: "-") <> if(band(m, w) != 0, do: "w", else: "-") <> exec
      end

    type_char(e, mounts) <> bits
  end
end
