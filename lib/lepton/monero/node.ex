defmodule Lepton.Monero.Node do
  @moduledoc """
  A Monero node of one's own (`monerod`), keeping a copy of the blocks in
  a folder: on an external drive, say. It runs as the user, for as long
  as the window does, answers on 127.0.0.1 only (and only what a public
  node would answer), and takes no connections from outside.

  A folder must be there already: one under `/media` only counts while
  its drive is mounted, or the blocks would fill the computer's own disk.
  """

  alias Lepton.Monero

  # What's free should hold the blocks, pruned (a wallet needs no more) or whole.
  @pruned 110_000_000_000
  @whole 300_000_000_000

  @doc "The folder the blocks go in: `folder` if it's a node's already, else `monero` in it."
  def data_dir(folder), do: if(File.dir?(Path.join(folder, "lmdb")), do: folder, else: Path.join(folder, "monero"))

  @doc "The drives plugged in: `[%{dir, free, type}]`."
  def drives(mounts \\ Lepton.Sys.mounts()) do
    for %{dir: "/media/" <> _} = m <- mounts, not read_only?(m), do: %{dir: unescape(m.dir), type: m.type, free: free(unescape(m.dir))}
  end

  @doc "Can the blocks be kept in `folder`? `:ok` or `{:error, why}`."
  def check(folder, pruned, mounts \\ Lepton.Sys.mounts(), free \\ &free/1) do
    mount = mount(folder, mounts)
    need = if pruned, do: @pruned, else: @whole

    cond do
      Path.type(folder) != :absolute or folder =~ ~r/[\x00-\x1f]/ -> {:error, "Type the whole path of a folder, such as /media/Backup."}
      folder =~ ~r{^/media(/|$)} and not match?("/media/" <> _, mount && unescape(mount.dir)) -> {:error, "The drive isn't plugged in: #{folder}"}
      not File.dir?(folder) -> {:error, "There is no folder #{folder}."}
      mount && read_only?(mount) -> {:error, "That drive can only be read."}
      mount && mount.type in ["vfat", "msdos"] -> {:error, "That drive is FAT32, whose files end at 4 GB; the blocks need exFAT or ext4."}
      File.dir?(Path.join(data_dir(folder), "lmdb")) -> :ok
      is_integer(n = free.(folder)) and n < need -> {:error, "The blocks need about #{div(need, 1_000_000_000)} GB; #{div(n, 1_000_000_000)} GB are free there."}
      true -> :ok
    end
  end

  # (the one mounted deepest)
  defp mount(folder, mounts) do
    mounts
    |> Enum.filter(fn m -> d = unescape(m.dir); d == "/" or folder == d or String.starts_with?(folder, d <> "/") end)
    |> Enum.max_by(&String.length(&1.dir), fn -> nil end)
  end

  defp read_only?(m), do: "ro" in String.split(m.options, ",")

  # (/proc/mounts writes a space as \040)
  defp unescape(dir), do: Regex.replace(~r/\\([0-7]{3})/, dir, fn _, o -> <<String.to_integer(o, 8)>> end)

  defp free(dir) do
    case Lepton.DiskFree.rows(Lepton.Sys.mounts(), [dir], &Lepton.Sys.statfs/1, Lepton.Sys.meminfo()) do
      [%{avail: n} | _] -> n
      _ -> nil
    end
  end

  @doc "Start it: `{:ok, node}`, or `{:error, why}` (`:busy`: another is at work there). Options: `:folder`, `:pruned`, `:user`, `:home`, `:extra` (more arguments, for tests)."
  def start(opts) do
    with :ok <- check(opts[:folder], opts[:pruned]),
         dir = data_dir(opts[:folder]),
         :ok <- if(running?(dir), do: {:error, :busy}, else: :ok) do
      port = Monero.free_port()

      args =
        ["--data-dir", dir, "--non-interactive", "--restricted-rpc", "--rpc-bind-ip", "127.0.0.1", "--rpc-bind-port", to_string(port), "--p2p-bind-ip", "127.0.0.1"] ++
          ["--in-peers", "0", "--hide-my-port", "--no-igd", "--no-zmq", "--check-updates", "disabled", "--log-file", "/dev/null", "--max-log-file-size", "0"] ++
          ["--max-concurrency", to_string(Monero.default_threads())] ++
          if(opts[:pruned], do: ["--prune-blockchain"], else: []) ++ (opts[:extra] || [])

      # (it may have much to write to a slow drive before it ends)
      with {:ok, program, os_pid} <- Monero.spawn_program("monerod", args, opts[:user], home: opts[:home], mkdir: dir, grace: 120_000),
           do: {:ok, %{program: program, os_pid: os_pid, url: "http://127.0.0.1:#{port}", dir: dir}}
    end
  end

  # A node at work in `dir` already (one that is stopping, mostly).
  defp running?(dir) do
    Enum.any?(Path.wildcard("/proc/[0-9]*/cmdline"), fn f ->
      with {:ok, text} <- File.read(f), [exe | args] <- String.split(text, <<0>>), do: Path.basename(exe) == "monerod" and dir in args, else: (_ -> false)
    end)
  end

  @doc "Have it write what it has, and end (it takes some seconds)."
  def stop(nil), do: :ok

  def stop(n) do
    Lepton.Sys.shim("kill", ["-TERM", to_string(n.os_pid)])
    :ok
  end
end
