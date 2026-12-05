defmodule Lepton.Scp do
  @moduledoc """
  `scp`: copy files to and from another machine over SSH, as OpenSSH's
  scp does today, through SFTP (`:ssh_sftp`) on the connection `ssh`
  would make (keys, `~/.ssh/config`, known hosts, jump hosts, proxies).

  A remote operand is `[user@]host:path`; `path` is relative to the home
  there, and `~` / `~/path` mean the same (SFTP has no `~`). Wildcards in
  the last part of a remote source are matched on the other machine
  (`'host:~/Downloads/*.HEIC'`), as OpenSSH's scp does. Files are
  streamed, so a large one needn't fit in memory.
  """

  alias Lepton.{Ctx, IO, SSH, Users}
  alias Lepton.Shell.Glob

  @usage "scp [-rpq] [-P PORT] [-i KEY] [-J JUMP] [-o OPTION] SOURCE... TARGET"
  @chunk 65_536

  def usage, do: @usage

  @doc "Run `scp ARGS`: the exit status."
  def run(args, ctx) do
    case parse(args, %{recursive: false, preserve: false, quiet: false, port: nil, identity: [], jump: nil, options: %{}, files: []}) do
      {:error, msg} ->
        IO.err(ctx, "scp: #{msg}\nusage: #{@usage}")
        1

      {:ok, %{files: files}} when length(files) < 2 ->
        IO.err(ctx, "usage: #{@usage}")
        1

      {:ok, o} ->
        {sources, [target]} = Enum.split(o.files, -1)
        copy(Enum.map(sources, &Lepton.Rsync.locate/1), Lepton.Rsync.locate(target), o, ctx)
    end
  end

  # -- options ---------------------------------------------------------------------------------------

  @valued ~w(P i J o l F c S D)

  defp parse([], o), do: {:ok, %{o | files: Enum.reverse(o.files)}}
  defp parse(["--" | rest], o), do: {:ok, %{o | files: Enum.reverse(o.files) ++ rest}}

  defp parse(["-" <> flags = arg | rest], o) when flags != "" do
    case String.split_at(flags, 1) do
      {f, ""} when f in @valued ->
        case rest do
          [v | rest] -> with {:ok, o} <- valued(f, v, o), do: parse(rest, o)
          [] -> {:error, "option #{arg} needs a value"}
        end

      {f, v} when f in @valued ->
        with {:ok, o} <- valued(f, v, o), do: parse(rest, o)

      {f, more} ->
        with {:ok, o} <- flag(f, o), do: parse(if(more == "", do: rest, else: ["-" <> more | rest]), o)
    end
  end

  defp parse([file | rest], o), do: parse(rest, %{o | files: [file | o.files]})

  defp flag("r", o), do: {:ok, %{o | recursive: true}}
  defp flag("p", o), do: {:ok, %{o | preserve: true}}
  defp flag("q", o), do: {:ok, %{o | quiet: true}}
  # (compression, verbosity, -3, -4/-6, agent forwarding, the SFTP or SCP protocol: accepted)
  defp flag(f, o) when f in ~w(C v T 3 4 6 A O s B), do: {:ok, o}
  defp flag(f, _o), do: {:error, "unknown option -- #{f}"}

  defp valued("P", v, o) do
    case Integer.parse(v) do
      {port, ""} when port in 1..65_535 -> {:ok, %{o | port: port}}
      _ -> {:error, "bad port: #{v}"}
    end
  end

  defp valued("i", v, o), do: {:ok, %{o | identity: o.identity ++ [v]}}
  defp valued("J", v, o), do: {:ok, %{o | jump: v}}

  defp valued("o", v, o) do
    case String.split(v, ~r/[=\s]/, parts: 2) do
      [k, val] -> {:ok, %{o | options: Map.put(o.options, String.downcase(k), String.trim(val))}}
      _ -> {:error, "bad option: -o #{v}"}
    end
  end

  # (-l LIMIT, -F CONFIG, -c CIPHER, -S PROGRAM, -D PATH: accepted, not used)
  defp valued(_f, _v, o), do: {:ok, o}

  # -- copying ---------------------------------------------------------------------------------------

  defp copy(sources, target, o, ctx) do
    remote_hosts = for({:remote, h, _} <- [target | sources], uniq: true, do: h)

    cond do
      remote_hosts == [] ->
        IO.err(ctx, "scp: no remote host: to copy between local files, use cp")
        1

      match?({:remote, _, _}, target) and Enum.any?(sources, &match?({:remote, _, _}, &1)) ->
        IO.err(ctx, "scp: copying between two remote places is not supported: copy to here, then on")
        1

      length(remote_hosts) > 1 ->
        IO.err(ctx, "scp: all remote sources must be on the same host")
        1

      true ->
        [host] = remote_hosts

        with {:ok, conn} <- connect(host, o, ctx),
             {:ok, sftp} <- sftp(conn) do
          try do
            case target do
              {:remote, _, path} -> upload(sftp, for({:local, p} <- sources, do: p), remote_path(path), o, ctx)
              {:local, path} -> download(sftp, for({:remote, _, p} <- sources, do: remote_path(p)), path, o, ctx)
            end
          after
            SSH.close(conn)
          end
        else
          {:error, msg} ->
            IO.err(ctx, "scp: #{msg}")
            255
        end
    end
  end

  defp connect(host, o, ctx) do
    opts = o.options

    copts = [
      home: Ctx.home(ctx),
      port: o.port || (opts["port"] && String.to_integer(opts["port"])),
      user: opts["user"],
      local_user: ctx.user,
      identity: Enum.map(o.identity ++ List.wrap(opts["identityfile"]), &Ctx.path(ctx, &1)),
      strict: opts["stricthostkeychecking"] && String.downcase(opts["stricthostkeychecking"]),
      jump: o.jump || opts["proxyjump"],
      proxy_command: opts["proxycommand"],
      env: ctx.env,
      on_unknown: if(ctx.tty, do: &Lepton.SSH.CLI.confirm_host(ctx, &1, &2))
    ]

    case SSH.connect(host, Enum.reject(copts, fn {_, v} -> is_nil(v) end)) do
      {:ok, conn, _cfg} -> {:ok, conn}
      {:error, msg} -> {:error, msg}
    end
  end

  defp sftp(conn) do
    case :ssh_sftp.start_channel(conn, timeout: 20_000) do
      {:ok, ch} -> {:ok, ch}
      {:error, r} -> {:error, "the other machine has no SFTP (#{inspect(r)})"}
    end
  end

  @doc false
  # A remote path as SFTP takes it: relative to the home, ~ meaning it.
  def remote_path(p) when p in ["", "~", "~/"], do: "."
  def remote_path("~/" <> rest), do: rest
  def remote_path(p), do: p

  # -- local -> remote -------------------------------------------------------------------------------

  defp upload(sftp, sources, target, o, ctx) do
    into_dir? = remote_dir?(sftp, target)

    if length(sources) > 1 and not into_dir? do
      IO.err(ctx, "scp: #{target}: not a directory")
      1
    else
      Enum.reduce(sources, 0, fn src, status ->
        local = Ctx.path(ctx, src)
        dest = if into_dir?, do: rjoin(target, Path.basename(local)), else: target
        max(status, put(sftp, local, src, dest, o, ctx))
      end)
    end
  end

  defp put(sftp, local, shown, dest, o, ctx) do
    with :ok <- Users.check_read(ctx, local) |> errno(shown),
         {:ok, st} <- File.stat(local, time: :posix) |> errno(shown) do
      case st.type do
        :directory when o.recursive ->
          _ = :ssh_sftp.make_dir(sftp, ch(dest))

          status =
            local
            |> File.ls!()
            |> Enum.sort()
            |> Enum.reduce(0, fn name, status -> max(status, put(sftp, Path.join(local, name), Path.join(shown, name), rjoin(dest, name), o, ctx)) end)

          if o.preserve, do: set_remote(sftp, dest, st, true)
          status

        :directory ->
          IO.err(ctx, "scp: #{shown}: not a regular file")
          1

        _ ->
          case send_file(sftp, local, dest) do
            {:ok, bytes, ms} ->
              set_remote(sftp, dest, st, o.preserve)
              progress(ctx, o, Path.basename(local), bytes, ms)
              0

            {:error, e} ->
              IO.err(ctx, "scp: #{dest}: #{reason(e)}")
              1
          end
      end
    else
      {:error, msg} -> IO.err(ctx, "scp: #{msg}"); 1
    end
  end

  defp send_file(sftp, local, dest) do
    t0 = System.monotonic_time(:millisecond)

    with {:ok, f} <- File.open(local, [:read, :binary, :raw]),
         {:ok, h} <- :ssh_sftp.open(sftp, ch(dest), [:write, :creat, :trunc, :binary]) do
      result = pump(fn -> :file.read(f, @chunk) end, fn data -> :ssh_sftp.write(sftp, h, data) end, 0)
      File.close(f)
      :ssh_sftp.close(sftp, h)
      with {:ok, bytes} <- result, do: {:ok, bytes, System.monotonic_time(:millisecond) - t0}
    end
  end

  # The mode always (as scp: a new file gets its source's permissions);
  # with -p, the times too.
  defp set_remote(sftp, dest, st, times?) do
    with {:ok, fi} <- :ssh_sftp.read_file_info(sftp, ch(dest)) do
      import Bitwise
      fi = put_elem(fi, 7, (elem(fi, 7) &&& bnot(0o7777)) ||| (st.mode &&& 0o7777))
      fi = if times?, do: fi |> put_elem(5, local_time(st.mtime)) |> put_elem(4, local_time(st.atime)), else: fi
      :ssh_sftp.write_file_info(sftp, ch(dest), fi)
    end
  end

  defp remote_dir?(sftp, path) do
    match?({:ok, {:file_info, _, :directory, _, _, _, _, _, _, _, _, _, _, _}}, :ssh_sftp.read_file_info(sftp, ch(path)))
  end

  # -- remote -> local -------------------------------------------------------------------------------

  defp download(sftp, sources, target, o, ctx) do
    local_target = Ctx.path(ctx, target)
    {paths, status} = expand(sftp, sources, ctx)
    into_dir? = File.dir?(local_target)

    cond do
      paths == [] ->
        status

      length(paths) > 1 and not into_dir? ->
        IO.err(ctx, "scp: #{target}: not a directory")
        1

      true ->
        Enum.reduce(paths, status, fn remote, status ->
          dest = if into_dir?, do: Path.join(local_target, Path.basename(remote)), else: local_target
          max(status, get(sftp, remote, dest, o, ctx))
        end)
    end
  end

  # Wildcards in a source's last part, matched on the other machine.
  defp expand(sftp, sources, ctx) do
    Enum.reduce(sources, {[], 0}, fn src, {acc, status} ->
      name = Path.basename(src)

      if Glob.pattern?(name) do
        dir = Path.dirname(src)
        re = Glob.regex(name)

        matches =
          case :ssh_sftp.list_dir(sftp, ch(dir)) do
            {:ok, names} ->
              for n <- Enum.map(names, &List.to_string/1), n not in [".", ".."], String.starts_with?(name, ".") or not String.starts_with?(n, "."), Regex.match?(re, n), do: rjoin(dir, n)

            _ ->
              []
          end

        if matches == [] do
          IO.err(ctx, "scp: #{src}: No such file or directory")
          {acc, 1}
        else
          {acc ++ Enum.sort(matches), status}
        end
      else
        {acc ++ [src], status}
      end
    end)
  end

  defp get(sftp, remote, dest, o, ctx) do
    with :ok <- Users.check_write(ctx, dest) |> errno(dest) do
      case :ssh_sftp.read_file_info(sftp, ch(remote)) do
        {:ok, {:file_info, _size, :directory, _, atime, mtime, _, mode, _, _, _, _, _, _}} when o.recursive ->
          Users.own_new(ctx, dest, fn -> File.mkdir_p(dest) end)

          status =
            case :ssh_sftp.list_dir(sftp, ch(remote)) do
              {:ok, names} ->
                names
                |> Enum.map(&List.to_string/1)
                |> Enum.reject(&(&1 in [".", ".."]))
                |> Enum.sort()
                |> Enum.reduce(0, fn n, status -> max(status, get(sftp, rjoin(remote, n), Path.join(dest, n), o, ctx)) end)

              {:error, e} ->
                IO.err(ctx, "scp: #{remote}: #{reason(e)}")
                1
            end

          set_local(dest, mode, atime, mtime, o.preserve)
          status

        {:ok, {:file_info, _, :directory, _, _, _, _, _, _, _, _, _, _, _}} ->
          IO.err(ctx, "scp: #{remote}: not a regular file")
          1

        {:ok, {:file_info, _size, _type, _, atime, mtime, _, mode, _, _, _, _, _, _}} ->
          case Users.own_new(ctx, dest, fn -> receive_file(sftp, remote, dest) end) do
            {:ok, bytes, ms} ->
              set_local(dest, mode, atime, mtime, o.preserve)
              progress(ctx, o, Path.basename(remote), bytes, ms)
              0

            {:error, e} ->
              IO.err(ctx, "scp: #{remote}: #{reason(e)}")
              1
          end

        {:error, e} ->
          IO.err(ctx, "scp: #{remote}: #{reason(e)}")
          1
      end
    else
      {:error, msg} -> IO.err(ctx, "scp: #{msg}"); 1
    end
  end

  defp receive_file(sftp, remote, dest) do
    t0 = System.monotonic_time(:millisecond)

    with {:ok, h} <- :ssh_sftp.open(sftp, ch(remote), [:read, :binary]),
         {:ok, f} <- File.open(dest, [:write, :binary, :raw]) do
      result = pump(fn -> :ssh_sftp.read(sftp, h, @chunk) end, fn data -> :file.write(f, data) end, 0)
      File.close(f)
      :ssh_sftp.close(sftp, h)
      with {:ok, bytes} <- result, do: {:ok, bytes, System.monotonic_time(:millisecond) - t0}
    end
  end

  defp set_local(dest, mode, atime, mtime, times?) do
    import Bitwise
    File.chmod(dest, mode &&& 0o7777)

    if times? do
      # file_info: size, type, access, atime, mtime, then what isn't changed
      info = {:file_info, :undefined, :undefined, :undefined, posix(atime), posix(mtime), :undefined, :undefined, :undefined, :undefined, :undefined, :undefined, :undefined, :undefined}
      :file.write_file_info(String.to_charlist(dest), info, time: :posix)
    end
  end

  # -- helpers ---------------------------------------------------------------------------------------

  defp pump(read, write, n) do
    case read.() do
      {:ok, data} ->
        case write.(data) do
          :ok -> pump(read, write, n + byte_size(data))
          {:error, _} = e -> e
        end

      :eof ->
        {:ok, n}

      {:error, _} = e ->
        e
    end
  end

  # Like OpenSSH's meter, once a file is done (on a terminal, without -q).
  defp progress(ctx, o, name, bytes, ms) do
    if not o.quiet and Lepton.TTY.tty?(ctx.stdout) do
      rate = if ms > 0, do: bytes * 1000 / ms, else: bytes
      IO.puts(ctx, String.pad_trailing(name, 40) <> " 100% " <> String.pad_leading(human(bytes), 8) <> String.pad_leading(human(rate) <> "/s", 12))
    end
  end

  defp human(b) when b < 1024, do: "#{round(b)}B"
  defp human(b) when b < 1024 * 1024, do: "#{Float.round(b / 1024, 1)}KB"
  defp human(b) when b < 1024 * 1024 * 1024, do: "#{Float.round(b / 1024 / 1024, 1)}MB"
  defp human(b), do: "#{Float.round(b / 1024 / 1024 / 1024, 2)}GB"

  defp errno(:ok, _path), do: :ok
  defp errno({:ok, _} = ok, _path), do: ok
  defp errno({:error, e}, path), do: {:error, "#{path}: #{reason(e)}"}

  defp reason(:no_such_file), do: "No such file or directory"
  defp reason(:enoent), do: "No such file or directory"
  defp reason(:permission_denied), do: "Permission denied"
  defp reason(:eacces), do: "Permission denied"
  defp reason(e) when is_atom(e), do: e |> :file.format_error() |> to_string()
  defp reason(e), do: inspect(e)

  defp rjoin(".", name), do: name
  defp rjoin(dir, name), do: String.trim_trailing(dir, "/") <> "/" <> name

  defp ch(path), do: String.to_charlist(path)

  # ssh_sftp gives and takes times in the VM's local time.
  defp local_time(posix), do: posix |> :calendar.system_time_to_universal_time(:second) |> :calendar.universal_time_to_local_time()

  defp posix({{_, _, _}, {_, _, _}} = dt) do
    case :calendar.local_time_to_universal_time_dst(dt) do
      [utc | _] -> :calendar.datetime_to_gregorian_seconds(utc) - 62_167_219_200
      [] -> :calendar.datetime_to_gregorian_seconds(dt) - 62_167_219_200
    end
  end

  defp posix(n) when is_integer(n), do: n
end
