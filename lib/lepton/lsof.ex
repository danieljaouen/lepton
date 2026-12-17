defmodule Lepton.Lsof do
  @moduledoc """
  Open files, as lsof(8) lists them: which process has what open.

  Lepton's programs are BEAM processes inside one Linux process (the
  VM), so a Linux lsof sees only `beam.smp` holding everything. Here each
  of the VM's file descriptors is traced to the BEAM process that holds
  it, and so to the Lepton process (`Lepton.Proc`) it belongs to:

  - a file opened raw is a `prim_file` NIF resource, which monitors the
    process that owns it: it shows in that process's `monitored_by`, and
    `:prim_file.get_handle/1` turns it into the descriptor's number;
  - a file opened through an io server (`File.open/2`) is owned by the
    server (`file_io_server`), which monitors the process that opened it;
  - an inet socket is a port (`:inet.getfd/1`, its connected process),
    a `:socket` one a NIF socket (its `{:otp, :fd}` and owner).

  A BEAM process outside the table (one of Lepton's own servers) counts
  as one of the Lepton process it was started by (`$ancestors`,
  `$callers`, its links), else as PID 1, `init`. The VM's descriptors no
  BEAM process holds (its own: pipes, epoll, the ports' pipes) are listed
  as the VM's, `beam.smp` with its Linux PID as `kPID`, as are the
  other Linux processes (Firefox, daemons) from `/proc`.

  Each entry: `%{command:, pid:` (an integer, or `"kN"` for a Linux
  process)`, user:, fd:` (`"12u"`, `"cwd"`, `"txt"`)`, type:, device:,
  size:, node:, name:, dev:, ino:, rdev:, net:` (a socket's `%{proto:,
  family:, local:, remote:, state:}`, else nil)`}`.
  """

  import Bitwise
  alias Lepton.{Proc, Sys}

  @doc "Every open file of every process (see the module doc), unfiltered."
  def entries(proc \\ "/proc") do
    me = String.to_integer(System.pid())
    names = Lepton.Users.names_by_id().users
    nets = :ets.new(:lsof_nets, [:set, :private])

    try do
      beam(proc, me, names, nets) ++ natives(proc, me, names, nets)
    after
      :ets.delete(nets)
    end
  end

  # -- the VM: its descriptors, each traced to its Lepton process ---------------------------------

  defp beam(proc, me, names, nets) do
    dir = Path.join(proc, to_string(me))
    owners = owners()
    table = Proc.list()
    by_beam = Map.new(table, &{&1.beam, &1})
    init = Enum.find(table, &(&1.pid == 1)) || %Proc{pid: 1, cmd: "init", user: "root"}
    vm = %{command: "beam.smp", pid: "k#{me}", user: names[os_uid(dir)] || "root"}
    resolve = memo(fn beam -> lepton_of(beam, by_beam) || init end)

    files =
      for {fd, entry} <- fds(dir, me, nets) do
        case Map.get(owners, fd) do
          nil -> Map.merge(entry, vm)
          beam -> Map.merge(entry, lepton_row(resolve.(beam)))
        end
      end

    special(dir, vm) ++ Enum.sort_by(files, &{sort_pid(&1.pid), fd_order(&1.fd)})
  end

  defp lepton_row(%Proc{} = p), do: %{command: command(p.cmd), pid: p.pid, user: Proc.user(p)}

  # The program's name, as lsof's COMMAND: a command line's first word
  # (a service's supervisor, `svc NAME`, as svc:NAME).
  @doc false
  def command("svc " <> name), do: "svc:" <> (name |> String.split() |> List.first() |> to_string())

  def command(cmd) do
    case String.split(cmd || "") do
      [first | _] -> Path.basename(first)
      [] -> "?"
    end
  end

  # %{fd number => the BEAM process holding it}.
  defp owners do
    files =
      for p <- Process.list(), {:monitored_by, by} <- [Process.info(p, :monitored_by)], r <- by, is_reference(r), fd = handle_fd(r), fd != nil do
        {fd, io_owner(p) || p}
      end

    ports =
      for port <- :erlang.ports(),
          {:name, name} <- [:erlang.port_info(port, :name)],
          name in [~c"tcp_inet", ~c"udp_inet", ~c"sctp_inet"],
          {:connected, owner} <- [:erlang.port_info(port, :connected)],
          {:ok, fd} <- [safe(fn -> :inet.getfd(port) end)] do
        {fd, owner}
      end

    sockets =
      for s <- safe(fn -> :socket.which_sockets() end, []),
          {:ok, fd} <- [safe(fn -> :socket.getopt(s, {:otp, :fd}) end)],
          %{owner: owner} <- [safe(fn -> :socket.info(s) end)] do
        {fd, owner}
      end

    Map.new(files ++ ports ++ sockets)
  end

  # A prim_file handle's descriptor. Its owner is whoever opened it: the
  # check is `self()` against the descriptor's `owner`, so one naming this
  # process reads it (any other resource: badarg, nil).
  defp handle_fd(ref) do
    case safe(fn -> :prim_file.get_handle({:file_descriptor, :prim_file, %{handle: ref, owner: self()}}) end) do
      <<fd::native-signed-32>> when fd >= 0 -> fd
      _ -> nil
    end
  end

  # An io server's owner: the process it monitors, which opened the file.
  defp io_owner(p) do
    with {:current_function, {:file_io_server, _, _}} <- Process.info(p, :current_function),
         {:monitors, [{:process, owner} | _]} when is_pid(owner) <- Process.info(p, :monitors) do
      owner
    else
      _ -> nil
    end
  end

  # The Lepton process a BEAM process belongs to: itself, or the one that
  # started it (a Task's callers, a supervised server's ancestors), or a
  # linked one.
  defp lepton_of(beam, by_beam, depth \\ 0)
  defp lepton_of(_beam, _by_beam, depth) when depth > 8, do: nil

  defp lepton_of(beam, by_beam, depth) do
    case Map.get(by_beam, beam) do
      %Proc{} = p ->
        p

      nil ->
        dict = with({:dictionary, d} <- Process.info(beam, :dictionary), do: d, else: (_ -> []))
        up = (List.wrap(dict[:"$callers"]) ++ List.wrap(dict[:"$ancestors"])) |> Enum.map(&as_pid/1) |> Enum.filter(&is_pid/1)
        links = with({:links, l} <- Process.info(beam, :links), do: Enum.filter(l, &is_pid/1), else: (_ -> []))

        Enum.find_value(links, &Map.get(by_beam, &1)) ||
          Enum.find_value(up, &lepton_of(&1, by_beam, depth + 1))
    end
  end

  defp as_pid(name) when is_atom(name), do: Process.whereis(name)
  defp as_pid(other), do: other

  defp memo(fun) do
    key = make_ref()

    fn arg ->
      cache = Process.get(key, %{})

      case Map.fetch(cache, arg) do
        {:ok, v} ->
          v

        :error ->
          v = fun.(arg)
          Process.put(key, Map.put(cache, arg, v))
          v
      end
    end
  end

  # -- Linux processes -----------------------------------------------------------------------------

  defp natives(proc, me, names, nets) do
    for p <- Sys.os_processes(proc), p.pid != me, not String.starts_with?(p.cmd, "["), p.state != "Z" do
      dir = Path.join(proc, to_string(p.pid))
      row = %{command: String.slice(p.comm, 0, 15), pid: "k#{p.pid}", user: names[p.uid] || to_string(p.uid || "?")}
      special(dir, row) ++ Enum.map(fds(dir, p.pid, nets), fn {_, e} -> Map.merge(e, row) end)
    end
    |> List.flatten()
  end

  # A process's working directory and program, as lsof's cwd and txt.
  defp special(dir, row) do
    for {fd, link} <- [{"cwd", "cwd"}, {"txt", "exe"}], path = Path.join(dir, link), {:ok, target} <- [File.read_link(path)] do
      Map.merge(file(path, target, fd, nil), row)
    end
  end

  # {fd number, entry} for each of a process's descriptors.
  defp fds(dir, pid, nets) do
    fd_dir = Path.join(dir, "fd")

    case File.ls(fd_dir) do
      {:ok, list} ->
        for n <- list, {fd, ""} <- [Integer.parse(n)], path = Path.join(fd_dir, n), {:ok, target} <- [File.read_link(path)] do
          info = fdinfo(Path.join([dir, "fdinfo", n]))
          {fd, file(path, target, "#{fd}#{mode(info)}", info, fn -> net(dir, pid, nets) end)}
        end
        |> Enum.sort()

      _ ->
        []
    end
  end

  defp fdinfo(path) do
    case File.read(path) do
      {:ok, text} ->
        for line <- String.split(text, "\n"), [k, v] <- [String.split(line, ":", parts: 2)], into: %{}, do: {k, String.trim(v)}

      _ ->
        %{}
    end
  end

  defp mode(%{"flags" => flags}) do
    case Integer.parse(flags, 8) do
      {f, _} -> Enum.at(["r", "w", "u", ""], f &&& 3)
      _ -> ""
    end
  end

  defp mode(_), do: ""

  defp file(path, target, fd, info, net \\ fn -> %{} end) do
    base = %{fd: fd, type: "unknown", device: "", size: "", node: "", name: target, dev: nil, ino: nil, rdev: nil, net: nil}

    cond do
      m = Regex.run(~r/^socket:\[(\d+)\]$/, target) ->
        socket(base, String.to_integer(Enum.at(m, 1)), net.())

      m = Regex.run(~r/^pipe:\[(\d+)\]$/, target) ->
        %{base | type: "FIFO", node: Enum.at(m, 1), name: "pipe", size: offset(info)}

      String.starts_with?(target, "anon_inode:") ->
        %{base | type: "a_inode", name: String.replace_prefix(target, "anon_inode:", "")}

      true ->
        case :file.read_file_info(String.to_charlist(path)) do
          {:ok, {:file_info, size, type, _, _, _, _, _, _, dev, rdev, ino, _, _}} ->
            {type, device, size} =
              case type do
                :regular -> {"REG", devname(dev), to_string(size)}
                :directory -> {"DIR", devname(dev), to_string(size)}
                :device -> {if(block?(rdev), do: "BLK", else: "CHR"), devname(rdev), offset(info)}
                :symlink -> {"LINK", devname(dev), to_string(size)}
                _ -> {"FIFO", devname(dev), offset(info)}
              end

            %{base | type: type, device: device, size: size, node: to_string(ino), dev: dev, ino: ino, rdev: if(type in ["CHR", "BLK"], do: rdev)}

          _ ->
            base
        end
    end
  end

  defp offset(%{"pos" => pos}), do: "0t" <> pos
  defp offset(_), do: ""

  # dev_t, as glibc packs it: major and minor.
  @doc false
  def dev_split(dev), do: {(dev >>> 8 &&& 0xFFF) ||| (dev >>> 32 &&& 0xFFFFF000), (dev &&& 0xFF) ||| (dev >>> 12 &&& 0xFFFFFF00)}

  defp devname(dev) when is_integer(dev) do
    {major, minor} = dev_split(dev)
    "#{major},#{minor}"
  end

  defp devname(_), do: ""

  defp block?(rdev) do
    {major, minor} = dev_split(rdev)
    File.exists?("/sys/dev/block/#{major}:#{minor}")
  end

  # -- sockets ------------------------------------------------------------------------------------

  defp socket(base, inode, table) do
    case Map.get(table, inode) do
      %{proto: proto, family: family} = net when proto in ["TCP", "UDP"] ->
        %{base | type: if(family == 6, do: "IPv6", else: "IPv4"), node: proto, name: describe(net), net: net}

      %{proto: "unix", path: path} = net ->
        %{base | type: "unix", node: to_string(inode), name: if(path == "", do: "socket", else: path), net: net}

      _ ->
        %{base | type: "sock", node: to_string(inode), name: "socket"}
    end
  end

  @doc false
  def describe(%{local: local, remote: remote, state: state}) do
    name = if remote, do: "#{local}->#{remote}", else: local
    if state, do: "#{name} (#{state})", else: name
  end

  # The sockets of a process's network namespace (by inode), read once per namespace.
  defp net(dir, _pid, nets) do
    ns = with({:ok, link} <- File.read_link(Path.join([dir, "ns", "net"])), do: link, else: (_ -> dir))

    case :ets.lookup(nets, ns) do
      [{_, table}] ->
        table

      [] ->
        table = sockets(Path.join(dir, "net"))
        :ets.insert(nets, {ns, table})
        table
    end
  end

  @doc false
  # %{inode => socket} from a /proc/PID/net directory.
  def sockets(net) do
    inet =
      for {file, proto, family} <- [{"tcp", "TCP", 4}, {"tcp6", "TCP", 6}, {"udp", "UDP", 4}, {"udp6", "UDP", 6}],
          {:ok, text} <- [File.read(Path.join(net, file))],
          line <- text |> String.split("\n", trim: true) |> Enum.drop(1),
          [_, local, remote, st, _, _, _, _, _, inode | _] <- [String.split(line)],
          into: %{} do
        state = if proto == "TCP", do: tcp_state(st), else: nil
        remote = if remote_unset?(remote) and (proto == "UDP" or state == "LISTEN"), do: nil, else: address(remote, family)
        {String.to_integer(inode), %{proto: proto, family: family, local: address(local, family), remote: remote, state: state}}
      end

    unix =
      case File.read(Path.join(net, "unix")) do
        {:ok, text} ->
          for line <- text |> String.split("\n", trim: true) |> Enum.drop(1), [_, _, _, _, _, _, inode | rest] <- [String.split(line)], into: %{} do
            {String.to_integer(inode), %{proto: "unix", path: Enum.join(rest, " ")}}
          end

        _ ->
          %{}
      end

    Map.merge(unix, inet)
  end

  defp remote_unset?(hex), do: hex |> String.split(":") |> List.first() |> String.trim_leading("0") == ""

  @tcp_states %{"01" => "ESTABLISHED", "02" => "SYN_SENT", "03" => "SYN_RECV", "04" => "FIN_WAIT1", "05" => "FIN_WAIT2", "06" => "TIME_WAIT",
                "07" => "CLOSE", "08" => "CLOSE_WAIT", "09" => "LAST_ACK", "0A" => "LISTEN", "0B" => "CLOSING"}
  defp tcp_state(st), do: Map.get(@tcp_states, String.upcase(st), st)

  @doc false
  # "0100007F:0016" (as /proc/net/tcp has it: the address in host order, little-endian here) -> "127.0.0.1:22".
  def address(hex, family) do
    [addr, port] = String.split(hex, ":")
    port = String.to_integer(port, 16)

    host =
      case family do
        4 ->
          <<a, b, c, d>> = <<String.to_integer(addr, 16)::little-32>>
          if {a, b, c, d} == {0, 0, 0, 0}, do: "*", else: "#{a}.#{b}.#{c}.#{d}"

        6 ->
          words = for <<w::binary-size(8) <- addr>>, do: <<String.to_integer(w, 16)::little-32>>
          ip = for <<x::16 <- IO.iodata_to_binary(words)>>, do: x
          ip = List.to_tuple(ip)

          case ip do
            {0, 0, 0, 0, 0, 0, 0, 0} -> "*"
            {0, 0, 0, 0, 0, 0xFFFF, hi, lo} -> "#{hi >>> 8}.#{hi &&& 255}.#{lo >>> 8}.#{lo &&& 255}"
            _ -> "[#{:inet.ntoa(ip)}]"
          end
      end

    "#{host}:#{port}"
  end

  # -- selecting -----------------------------------------------------------------------------------

  @doc """
  Whether an entry is open on the file `st` (a `:file.read_file_info`
  record) names: that file, or, for a mount point, anything on its file
  system.
  """
  def on_file?(%{ino: ino, dev: dev, rdev: rdev}, {:file, st, mount?}) do
    {:file_info, _, type, _, _, _, _, _, _, sdev, srdev, sino, _, _} = st

    cond do
      mount? -> dev == sdev
      type == :device -> rdev == srdev or (dev == sdev and ino == sino)
      true -> dev == sdev and ino == sino
    end
  end

  @doc "Whether a socket entry matches an `-i` spec (`%{family:, proto:, host:, port:}`, nil for any)."
  def on_net?(%{net: %{proto: proto} = net}, spec) when proto in ["TCP", "UDP"] do
    (spec.family == nil or spec.family == net.family) and (spec.proto == nil or spec.proto == proto) and
      (spec.port == nil or Enum.any?([net.local, net.remote], &(&1 && port(&1) == spec.port))) and
      (spec.host == nil or Enum.any?([net.local, net.remote], &(&1 && host(&1) == spec.host)))
  end

  def on_net?(_, _), do: false

  defp port(addr), do: addr |> String.split(":") |> List.last()
  defp host(addr), do: addr |> String.split(":") |> Enum.drop(-1) |> Enum.join(":") |> String.trim_leading("[") |> String.trim_trailing("]")

  @services %{"ssh" => "22", "http" => "80", "https" => "443", "smtp" => "25", "domain" => "53", "dns" => "53", "ntp" => "123", "imap" => "143",
              "imaps" => "993", "submission" => "587", "postgresql" => "5432", "mdns" => "5353", "ipp" => "631", "irc" => "6667", "ircs" => "6697"}

  @doc """
  An `-i` spec: `[46][PROTO][@HOST][:PORT]` (`-i`, `-i :22`, `-i tcp`,
  `-i 4tcp@127.0.0.1:8080`, `-i :ssh`); `{:ok, spec}` or `:error`.
  """
  def net_spec(nil), do: {:ok, %{family: nil, proto: nil, host: nil, port: nil}}

  def net_spec(s) do
    case Regex.run(~r/^([46])?(tcp|udp|TCP|UDP)?(?:@(\[[^\]]+\]|[^:]+))?(?::(\w+))?$/, s) do
      [_ | parts] ->
        [family, proto, host, port] = parts ++ List.duplicate("", 4 - length(parts))
        port = if port != "" and not Regex.match?(~r/^\d+$/, port), do: Map.get(@services, String.downcase(port), :unknown), else: port

        if port == :unknown,
          do: :error,
          else:
            {:ok,
             %{family: if(family != "", do: String.to_integer(family)), proto: if(proto != "", do: String.upcase(proto)),
               host: if(host != "", do: host |> String.trim_leading("[") |> String.trim_trailing("]")), port: if(port != "", do: port)}}

      nil ->
        :error
    end
  end

  # -- order and output ---------------------------------------------------------------------------

  defp sort_pid(pid) when is_integer(pid), do: {0, pid}
  defp sort_pid("k" <> n), do: {1, String.to_integer(n)}

  defp fd_order(fd) do
    case Integer.parse(fd) do
      {n, _} -> {1, n}
      :error -> {0, fd}
    end
  end

  @doc "The entries, as lsof's table."
  def format(entries) do
    head = ~w(COMMAND PID USER FD TYPE DEVICE SIZE/OFF NODE NAME)
    rows = [head | for(e <- entries, do: Enum.map([e.command, e.pid, e.user, e.fd, e.type, e.device, e.size, e.node, e.name], &to_string/1))]
    widths = for i <- 0..7, do: rows |> Enum.map(&String.length(Enum.at(&1, i))) |> Enum.max()
    # (PID, DEVICE, SIZE/OFF and NODE line up on the right, as lsof's)
    right = [1, 5, 6, 7]

    for row <- rows do
      cells =
        for {cell, i} <- Enum.with_index(Enum.take(row, 8)) do
          if i in right, do: String.pad_leading(cell, Enum.at(widths, i)), else: String.pad_trailing(cell, Enum.at(widths, i))
        end

      Enum.join(cells ++ [List.last(row)], " ") <> "\n"
    end
  end

  defp os_uid(dir) do
    with {:ok, status} <- File.read(Path.join(dir, "status")),
         [_, uid] <- Regex.run(~r/^Uid:\s+(\d+)/m, status) do
      String.to_integer(uid)
    else
      _ -> nil
    end
  end

  defp safe(fun, default \\ nil) do
    fun.()
  rescue
    _ -> default
  catch
    _, _ -> default
  end
end
