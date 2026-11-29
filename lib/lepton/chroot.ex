defmodule Lepton.Chroot do
  @moduledoc """
  `chroot`: run a program with another folder as its `/`.

  Inside the new root there's no Lepton (Lepton is the BEAM, outside),
  so what runs there are the root's own native programs: by default its
  `/bin/sh`. busybox's `chroot` (in the image) makes the change, as root;
  on a terminal the program gets one of its own, through util-linux's
  `script` (`Lepton.Apps.Terminal`), so an interactive shell works.

    * `-m` (`--mount`): `/proc`, `/sys` and `/dev` (with `/dev/pts`) bound
      into the root, and `/etc/resolv.conf` (names resolve), taken out
      again when the command ends. Most programs want them.
    * `--alpine`: make NEWROOT first, from Alpine Linux's minimal root
      file system (a few MB: busybox, apk and musl), checked against its
      published SHA-256; `apk add` inside installs the rest.
  """

  require Logger
  alias Lepton.{Alpine, Sys}

  @mirror "https://dl-cdn.alpinelinux.org/alpine"

  # -- making a root -------------------------------------------------------------------------------------

  @doc """
  Make `dir` from Alpine's minimal root file system (`branch`, Lepton's
  by default). `say` reports progress. `:ok` or `{:error, message}`.
  """
  def make_alpine(dir, say \\ fn _ -> :ok end, branch \\ Alpine.branch()) do
    base = "#{@mirror}/#{branch}/releases/aarch64"

    with :ok <- empty?(dir),
         _ = say.("Finding Alpine #{branch}'s minimal root file system..."),
         {:ok, yaml} <- Alpine.get("#{base}/latest-releases.yaml"),
         {:ok, file, sha} <- minirootfs(yaml),
         _ = say.("Downloading #{file}..."),
         {:ok, tgz} <- Alpine.get("#{base}/#{file}"),
         :ok <- check(tgz, sha),
         _ = say.("Unpacking it into #{dir}..."),
         :ok <- unpack(tgz, dir) do
      # (names resolve inside: the machine's servers)
      File.cp("/etc/resolv.conf", Path.join(dir, "etc/resolv.conf"))
      :ok
    else
      {:error, {:http, code, url}} -> {:error, "#{url}: HTTP #{code}"}
      {:error, reason} when is_binary(reason) -> {:error, reason}
      {:error, reason} -> {:error, inspect(reason)}
    end
  end

  defp empty?(dir) do
    case File.ls(dir) do
      {:ok, []} -> :ok
      {:ok, _} -> {:error, "#{dir} isn't empty (--alpine makes a new root in an empty or new folder)"}
      {:error, :enoent} -> File.mkdir_p(dir)
      {:error, why} -> {:error, "#{dir}: #{:file.format_error(why)}"}
    end
  end

  @doc false
  # latest-releases.yaml: the minirootfs entry's file name and SHA-256
  def minirootfs(yaml) do
    yaml
    |> String.split(~r/^-\s+/m, trim: true)
    |> Enum.find_value({:error, "no minimal root file system in Alpine's list of releases"}, fn block ->
      if block =~ ~r/^\s*flavor:\s*alpine-minirootfs\s*$/m do
        file = Regex.run(~r/^\s*file:\s*(\S+)\s*$/m, block)
        sha = Regex.run(~r/^\s*sha256:\s*([0-9a-f]{64})\s*$/m, block)
        if file && sha, do: {:ok, List.last(file), List.last(sha)}
      end
    end)
  end

  defp check(data, sha) do
    if Base.encode16(:crypto.hash(:sha256, data), case: :lower) == sha,
      do: :ok,
      else: {:error, "the download doesn't match Alpine's SHA-256 (try again)"}
  end

  @doc false
  def unpack(tgz, dir) do
    with {:ok, entries} <- tgz |> :zlib.gunzip() |> Lepton.Archive.Tar.entries() do
      extract_all(entries, dir)
    end
  end

  defp extract_all(entries, dir) do
    Enum.reduce_while(entries, :ok, fn e, :ok ->
      case Lepton.Archive.Tar.target(e.name, dir) do
        nil ->
          {:cont, :ok}

        path ->
          case Lepton.Archive.Tar.extract(e, path, link_target: &Path.join(dir, &1)) do
            {:ok, _} -> {:cont, :ok}
            {:error, why} -> {:halt, {:error, "#{e.name}: #{inspect(why)}"}}
          end
      end
    end)
  end

  # -- running in it -------------------------------------------------------------------------------------

  @doc """
  Run `argv` (`[]`: the root's shell) in `root` for `ctx`, with the
  system's folders bound in when `mount` is set. The exit status.
  """
  def run(root, argv, ctx, mount \\ false) do
    argv = if argv == [], do: ["/bin/sh"], else: argv
    program = hd(argv)

    cond do
      not File.dir?(root) ->
        Lepton.IO.err(ctx, "chroot: #{root}: no such folder")
        125

      String.starts_with?(program, "/") and not exists_in?(root, program) ->
        Lepton.IO.err(ctx, "chroot: #{program} isn't in #{root}#{if argv == ["/bin/sh"], do: " (give a command, or make a root with --alpine)", else: ""}")
        127

      true ->
        mounted = if mount, do: mount_system(root), else: []

        try do
          env = %{
            "PATH" => "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
            "HOME" => "/root",
            "SHELL" => "/bin/sh",
            "TERM" => ctx.env["TERM"] || "xterm-256color",
            "LANG" => ctx.env["LANG"] || "C.UTF-8",
            "USER" => "root",
            "LOGNAME" => "root"
          }

          root_user = Lepton.Users.get("root")
          Lepton.Apps.Terminal.run(script(), ["/bin/busybox", "chroot", root | argv], %{ctx | cwd: "/"}, root_user, env)
        after
          unmount(mounted)
        end
    end
  end

  # (an absolute link inside the root points into the root)
  defp exists_in?(root, path), do: resolve(root, path, 0) != nil

  defp resolve(_root, _path, 10), do: nil

  defp resolve(root, path, depth) do
    full = Path.join(root, path)

    case File.lstat(full) do
      {:ok, %{type: :symlink}} ->
        {:ok, target} = File.read_link(full)
        target = if String.starts_with?(target, "/"), do: target, else: Path.join(Path.dirname(path), target)
        resolve(root, target, depth + 1)

      {:ok, _} ->
        full

      _ ->
        nil
    end
  end

  @doc "util-linux's `script`, for a terminal: the image's, else an app's."
  def script do
    Enum.find(["/usr/libexec/lepton/script", Path.join(Lepton.Apps.dir("claude-code"), "usr/bin/script")], &File.exists?/1)
  end

  # /proc, /sys, /dev (and /dev/pts), resolv.conf: what's mounted, last first
  defp mount_system(root) do
    binds = [
      {"proc", "proc", "proc", nil},
      {"sysfs", "sys", "sysfs", nil},
      {"/dev", "dev", nil, "rbind"},
      {"/etc/resolv.conf", "etc/resolv.conf", nil, "bind"}
    ]

    Enum.reduce(binds, [], fn {src, rel, type, how}, done ->
      target = Path.join(root, rel)

      if src == "/etc/resolv.conf" do
        File.mkdir_p(Path.dirname(target))
        unless File.exists?(target), do: File.write(target, "")
      else
        File.mkdir_p(target)
      end

      result =
        if type,
          do: Sys.mount(type, src, target),
          else: (case Sys.shim("mount", ["-o", how, src, target]) do
                   {_, 0} -> :ok
                   {out, _} -> {:error, String.trim(out)}
                 end)

      case result do
        :ok -> [target | done]
        {:error, why} -> Logger.warning("chroot: #{target} not mounted: #{why}") && done
      end
    end)
  end

  defp unmount(targets) do
    for t <- targets do
      with {:error, _} <- Sys.umount(t), do: Sys.umount(t, lazy: true)
    end
  end
end
