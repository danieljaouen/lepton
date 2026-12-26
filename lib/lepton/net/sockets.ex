defmodule Lepton.Net.Sockets do
  @moduledoc """
  The sockets on this machine, for `ss`: TCP and UDP (IPv4 and IPv6) from
  `/proc/net/{tcp,tcp6,udp,udp6}`, Unix ones from `/proc/net/unix`, raw
  ones from `/proc/net/{raw,raw6}`.

  **Which process** (`-p`) a socket belongs to comes from `/proc/PID/fd`
  (a link `socket:[INODE]` for each). Lepton's own sockets are all the
  BEAM's (`beam.smp`), so those are taken further: Erlang knows each
  socket's file descriptor and owner process (`:socket`, and the ports
  of `gen_tcp`/`gen_udp`), and the owner is followed to the Lepton
  process it runs for (`Lepton.Proc`, as `ps` shows them), else named by
  its registered name (a service such as `Lepton.Sshd`). A native
  program (Firefox, a daemon) is shown with the Lepton process that
  started it, when there is one, else with its own PID.
  """

  alias Lepton.Proc

  @tcp_states %{1 => "ESTAB", 2 => "SYN-SENT", 3 => "SYN-RECV", 4 => "FIN-WAIT-1", 5 => "FIN-WAIT-2", 6 => "TIME-WAIT",
                7 => "UNCONN", 8 => "CLOSE-WAIT", 9 => "LAST-ACK", 10 => "LISTEN", 11 => "CLOSING"}

  @doc """
  Every socket of the kinds asked for (`:tcp`, `:udp`, `:raw`, `:unix`):
  `%{netid, state, recv_q, send_q, local, local_port, peer, peer_port,
  inode, uid, family}`.
  """
  def list(kinds, proc \\ "/proc") do
    Enum.flat_map(kinds, fn
      :tcp -> inet(proc, "tcp", :inet) ++ inet(proc, "tcp6", :inet6)
      :udp -> inet(proc, "udp", :inet) ++ inet(proc, "udp6", :inet6)
      :raw -> inet(proc, "raw", :inet) ++ inet(proc, "raw6", :inet6)
      :unix -> unix(proc)
    end)
  end

  defp inet(proc, file, family) do
    netid = String.trim_trailing(file, "6")

    case File.read(Path.join([proc, "net", file])) do
      {:ok, text} ->
        text
        |> String.split("\n", trim: true)
        |> Enum.drop(1)
        |> Enum.flat_map(fn line ->
          case String.split(line) do
            [_sl, local, remote, st, queues, _tr, _retr, uid, _timeout, inode | _] ->
              [tx, rx] = String.split(queues, ":")
              {la, lp} = address(local, family)
              {ra, rp} = address(remote, family)
              state = Map.get(@tcp_states, String.to_integer(st, 16), "UNKNOWN")
              state = if netid != "tcp" and state == "UNCONN", do: "UNCONN", else: state

              [%{netid: netid, state: state, recv_q: String.to_integer(rx, 16), send_q: String.to_integer(tx, 16), local: la, local_port: lp,
                 peer: ra, peer_port: rp, inode: String.to_integer(inode), uid: String.to_integer(uid), family: family}]

            _ ->
              []
          end
        end)

      _ ->
        []
    end
  end

  @doc false
  # "0100007F:0016" (little-endian words) -> {"127.0.0.1", 22}
  def address(hex, family) do
    [a, p] = String.split(hex, ":")
    bytes = Base.decode16!(a, case: :mixed)
    words = for <<w::binary-size(4) <- bytes>>, do: w |> :binary.bin_to_list() |> Enum.reverse()
    ip = List.flatten(words) |> List.to_tuple()

    ip =
      case {family, ip} do
        {:inet, t} -> t
        {:inet6, t} -> t |> Tuple.to_list() |> Enum.chunk_every(2) |> Enum.map(fn [h, l] -> h * 256 + l end) |> List.to_tuple()
      end

    {ip |> :inet.ntoa() |> to_string(), String.to_integer(p, 16)}
  end

  defp unix(proc) do
    case File.read(Path.join([proc, "net", "unix"])) do
      {:ok, text} ->
        text
        |> String.split("\n", trim: true)
        |> Enum.drop(1)
        |> Enum.flat_map(fn line ->
          case String.split(line) do
            [_num, _ref, _proto, flags, type, st, inode | path] ->
              listening = Bitwise.band(String.to_integer(flags, 16), 0x10000) != 0
              netid = %{"0001" => "u_str", "0002" => "u_dgr", "0005" => "u_seq"}[type] || "u_?"

              state =
                cond do
                  listening -> "LISTEN"
                  st == "03" -> "ESTAB"
                  true -> "UNCONN"
                end

              path = case path do
                [] -> "*"
                p -> Enum.join(p, " ")
              end

              [%{netid: netid, state: state, recv_q: 0, send_q: 0, local: path, local_port: String.to_integer(inode), peer: "*", peer_port: 0,
                 inode: String.to_integer(inode), uid: 0, family: :unix}]

            _ ->
              []
          end
        end)

      _ ->
        []
    end
  end

  # -- who owns them ---------------------------------------------------------------------------------

  @doc """
  `%{inode => [{name, pid, fd}]}`: the processes holding each socket.
  `pid` is a Lepton PID where there is one (as `ps` and `kill` take),
  else the program's own.
  """
  def owners(proc \\ "/proc") do
    beam = System.pid() |> String.to_integer()
    launched = launched()

    natives =
      for dir <- Path.wildcard(Path.join(proc, "[0-9]*")),
          pid = String.to_integer(Path.basename(dir)),
          pid != beam,
          {fd, inode} <- socket_fds(dir) do
        comm = case File.read(Path.join(dir, "comm")) do
          {:ok, c} -> String.trim(c)
          _ -> "?"
        end

        {inode, {comm, lepton_pid(pid, launched, proc) || pid, fd}}
      end

    own = beam_sockets(Path.join(proc, Integer.to_string(beam)))

    (natives ++ own)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp socket_fds(dir) do
    fd_dir = Path.join(dir, "fd")

    case File.ls(fd_dir) do
      {:ok, fds} ->
        for fd <- fds, {:ok, "socket:[" <> rest} <- [File.read_link(Path.join(fd_dir, fd))],
            do: {String.to_integer(fd), rest |> String.trim_trailing("]") |> String.to_integer()}

      _ ->
        []
    end
  end

  # Lepton's own sockets: by file descriptor, Erlang's owner of each.
  defp beam_sockets(dir) do
    by_fd = Map.new(socket_fds(dir))

    erlang =
      (for port <- Port.list(),
           {:name, name} <- [:erlang.port_info(port, :name)],
           name in [~c"tcp_inet", ~c"udp_inet", ~c"sctp_inet"],
           {:ok, fd} <- [safe(fn -> :prim_inet.getfd(port) end)],
           {:connected, owner} <- [:erlang.port_info(port, :connected)],
           do: {fd, owner}) ++
        (for s <- :socket.which_sockets(),
             {:ok, fd} <- [safe(fn -> :socket.getopt(s, {:otp, :fd}) end)],
             owner = :socket.info(s) |> Map.get(:owner),
             do: {fd, owner})

    for {fd, owner} <- erlang, inode = by_fd[fd], inode != nil do
      {name, pid} = describe(owner)
      {inode, {name, pid, fd}}
    end
  end

  @doc """
  Show the sockets of `group`'s processes (a process and those under it,
  such as OTP's SSH daemon, which runs in OTP's supervision tree rather
  than under whoever started it) as `owner`'s, until `unclaim/1`.
  """
  def claim(group, owner \\ self()), do: :persistent_term.put({__MODULE__, :claims}, Map.put(claims(), group, owner))

  def unclaim(group) do
    claims = claims()
    if Map.has_key?(claims, group), do: :persistent_term.put({__MODULE__, :claims}, Map.delete(claims, group))
    :ok
  end

  defp claims, do: :persistent_term.get({__MODULE__, :claims}, %{})

  # An Erlang process -> the Lepton process it runs for ({cmd, lepton pid}),
  # else its registered name (or an ancestor's) and no PID. (A process
  # claimed, or one of its ancestors, runs for its claimer.)
  defp describe(pid) do
    claims = claims()
    chain = Enum.flat_map([pid | ancestors(pid)], &(if claimer = claims[&1], do: [claimer, &1], else: [&1]))

    case Enum.find_value(chain, &(is_pid(&1) && Proc.lookup_beam(&1))) do
      %{cmd: cmd, pid: lpid} ->
        {cmd |> String.split() |> List.first() |> Kernel.||("lepton") |> Path.basename(), lpid}

      nil ->
        name = Enum.find_value(chain, &registered/1) || "beam.smp"
        {name, nil}
    end
  end

  defp ancestors(pid) do
    case safe(fn -> Process.info(pid, :dictionary) end) do
      {:dictionary, d} -> Keyword.get(d, :"$ancestors", []) ++ Keyword.get(d, :"$callers", [])
      _ -> []
    end
  end

  defp registered(a) when is_atom(a), do: a |> Atom.to_string() |> String.replace_prefix("Elixir.", "")

  defp registered(pid) when is_pid(pid) do
    case safe(fn -> Process.info(pid, :registered_name) end) do
      {:registered_name, a} when is_atom(a) -> registered(a)
      _ -> nil
    end
  end

  defp registered(_), do: nil

  # Native programs Lepton started: OS pid -> the Lepton process whose port it is.
  defp launched do
    for port <- Port.list(),
        {:os_pid, os} <- [:erlang.port_info(port, :os_pid)],
        {:connected, owner} <- [:erlang.port_info(port, :connected)],
        into: %{},
        do: {os, owner}
  end

  # (or one of its parents: Firefox's content processes are Firefox's)
  defp lepton_pid(os, launched, proc, depth \\ 0)
  defp lepton_pid(_os, _launched, _proc, 20), do: nil

  defp lepton_pid(os, launched, proc, depth) do
    case Map.get(launched, os) do
      nil ->
        case File.read(Path.join([proc, Integer.to_string(os), "stat"])) do
          {:ok, stat} ->
            # (after the command's name in brackets: state, then the parent)
            case Regex.run(~r/\) \S+ (\d+)/, stat) do
              [_, ppid] when ppid not in ["0", "1"] -> lepton_pid(String.to_integer(ppid), launched, proc, depth + 1)
              _ -> nil
            end

          _ ->
            nil
        end

      owner ->
        case describe(owner) do
          {_, lpid} when is_integer(lpid) -> lpid
          _ -> nil
        end
    end
  end

  defp safe(fun) do
    fun.()
  rescue
    _ -> nil
  catch
    _, _ -> nil
  end

  # -- names -----------------------------------------------------------------------------------------

  @services %{20 => "ftp-data", 21 => "ftp", 22 => "ssh", 23 => "telnet", 25 => "smtp", 53 => "domain", 67 => "bootps", 68 => "bootpc",
              69 => "tftp", 80 => "http", 110 => "pop3", 123 => "ntp", 137 => "netbios-ns", 138 => "netbios-dgm", 139 => "netbios-ssn",
              143 => "imap2", 161 => "snmp", 389 => "ldap", 443 => "https", 445 => "microsoft-ds", 465 => "submissions", 514 => "syslog",
              546 => "dhcpv6-client", 547 => "dhcpv6-server", 587 => "submission", 631 => "ipp", 853 => "domain-s", 873 => "rsync",
              993 => "imaps", 995 => "pop3s", 1194 => "openvpn", 1900 => "ssdp", 3306 => "mysql", 5353 => "mdns", 5432 => "postgresql",
              5900 => "rfb", 6379 => "redis", 6881 => "bittorrent", 8080 => "http-alt", 9418 => "git"}

  @doc "A port's service name (`/etc/services`, else the common ones), or the number."
  def service(port, proto) do
    from_file =
      :persistent_term.get({__MODULE__, :services}, nil) ||
        (fn ->
           m =
             case File.read("/etc/services") do
               {:ok, text} ->
                 for line <- String.split(text, "\n"), [name, pp | _] <- [String.split(line)], not String.starts_with?(name, "#"),
                     [n, pr] <- [String.split(pp, "/")], {i, ""} <- [Integer.parse(n)], into: %{}, do: {{i, pr}, name}

               _ ->
                 %{}
             end

           :persistent_term.put({__MODULE__, :services}, m)
           m
         end).()

    from_file[{port, proto}] || Map.get(@services, port) || Integer.to_string(port)
  end
end
