defmodule Lepton.Firewall do
  @moduledoc """
  Lepton's firewall (`firewall`, and the `firewall` service, off until
  you turn it on): other machines can connect only to the ports allowed,
  `22/tcp` (SSH) at first; `sudo firewall allow PORT` adds one.

  Always let in, as a desktop's firewall does: answers to this machine's
  own connections (the web, DNS, NTP, a VPN), this machine to itself
  (loopback), ICMP (ping; IPv6 needs ICMPv6 to find its neighbours and
  routers), DHCP's answers, and mDNS answers from this network only (an
  IP TTL of 255, which no router passes on), with which `print` finds
  printers. Everything else that comes in is dropped, unanswered.

  The rules are one nftables table, `inet lepton` (IPv4 and IPv6), whose
  `input` chain drops what no rule accepts, written over netlink
  (`Lepton.Firewall.Nft`) as `nft` would write it. The table belongs to
  the `firewall server` process (nftables' owner flag): when the service
  stops, or that process ends in any way, the kernel removes it, and the
  firewall is off. What is forwarded (Docker's containers, and so their
  published ports) and what goes out aren't filtered.

  The ports allowed are kept in `/var/lib/lepton/firewall/allowed`, one
  per line: `22/tcp`, `6881-6889/udp`.
  """

  alias Lepton.Firewall.Nft

  @default [{:tcp, 22, 22}]
  @modules ~w(nf_tables nft_ct)
  # (for `firewall watch`: the kernel's log of what is turned away)
  @log_modules ~w(nft_limit nft_log nf_log_syslog)
  @prefix "lepton-firewall: "
  @limit "limit rate 20/second burst 40 packets"

  def path, do: Lepton.Persist.state_path("firewall/allowed")

  @doc "The ports allowed, `[{proto, first, last}]` (`proto`: `:tcp` or `:udp`)."
  def allowed do
    case File.read(path()) do
      {:ok, text} ->
        for line <- String.split(text, "\n"), line = String.trim(line), line != "", not String.starts_with?(line, "#"),
            {:ok, spec} <- [parse(line)],
            do: spec

      _ ->
        @default
    end
  end

  @doc "Keep `specs` as the ports allowed."
  def save(specs) do
    text =
      "# The ports other machines may connect to when the firewall is on\n" <>
        "# (sudo firewall allow PORT / sudo firewall deny PORT change them).\n" <>
        Enum.map_join(normalize(specs), "", &(format(&1) <> "\n"))

    with :ok <- File.mkdir_p(Path.dirname(path())), do: File.write(path(), text)
  end

  defp normalize(specs), do: specs |> Enum.uniq() |> Enum.sort_by(fn {proto, a, b} -> {a, b, proto} end)

  @doc """
  `"80"`, `"80/tcp"`, `"53/udp"`, `"6881-6889"` -> `{:ok, {proto, first, last}}`
  (TCP unless `/udp`), or `{:error, why}`.
  """
  def parse(text) do
    case Regex.run(~r"^(\d{1,5})(?:-(\d{1,5}))?(?:/(tcp|udp))?$"i, String.trim(text)) do
      [_, a | rest] ->
        # (the groups not matched at the end are left out)
        [b, p] = rest ++ List.duplicate("", 2 - length(rest))
        from = String.to_integer(a)
        to = if b == "", do: from, else: String.to_integer(b)
        proto = if String.downcase(p) == "udp", do: :udp, else: :tcp

        cond do
          from < 1 or to > 65_535 -> {:error, "#{text}: a port is a number from 1 to 65535"}
          to < from -> {:error, "#{text}: the range ends before it starts"}
          true -> {:ok, {proto, from, to}}
        end

      nil ->
        {:error, "#{text}: not a port (a number, such as 80; a range, such as 6881-6889; /udp for UDP)"}
    end
  end

  def format({proto, a, a}), do: "#{a}/#{proto}"
  def format({proto, a, b}), do: "#{a}-#{b}/#{proto}"

  @doc "Does `allowed` let other machines reach `port` over `proto`?"
  def covers?(allowed, proto, port), do: Enum.any?(allowed, fn {p, a, b} -> p == proto and port >= a and port <= b end)

  @doc """
  Allow `specs` too. `{:ok, added, already}` (the specs that weren't
  allowed yet, and those that were), the rules changed at once if the
  firewall is on; `{:error, why}`.
  """
  def allow(specs) do
    current = allowed()
    {already, added} = specs |> Enum.uniq() |> Enum.split_with(&(&1 in current))

    with :ok <- changed(current ++ added, added), do: {:ok, added, already}
  end

  @doc "Stop allowing `specs`: `{:ok, removed, absent}`, or `{:error, why}`."
  def deny(specs) do
    current = allowed()
    {removed, absent} = specs |> Enum.uniq() |> Enum.split_with(&(&1 in current))

    with :ok <- changed(current -- removed, removed), do: {:ok, removed, absent}
  end

  defp changed(_list, []), do: :ok

  defp changed(list, _) do
    with :ok <- save(list) |> file_error() do
      case reload() do
        :off -> :ok
        other -> other
      end
    end
  end

  defp file_error(:ok), do: :ok
  defp file_error({:error, why}), do: {:error, "can't write #{path()}: #{:file.format_error(why)}"}

  # -- the rules --------------------------------------------------------------------------------

  @doc """
  The `input` chain's rules for `allowed`, in order: `[{text, exprs}]`,
  `text` as `nft list ruleset` shows the rule. (`lo: false` leaves out
  loopback's rule, which the tests need: everything they can reach
  comes in through loopback.) `log: true` (while `firewall watch`
  runs) logs what is turned away to the kernel's log, at most 20
  packets a second, at debug level (no console shows it).
  """
  def rules(allowed, opts \\ []) do
    lo = if Keyword.get(opts, :lo, true), do: [{~s(iifname "lo" accept), Nft.iifname("lo") ++ [Nft.accept()]}], else: []
    log? = Keyword.get(opts, :log, false)

    log_invalid =
      if log?, do: [{~s(ct state invalid #{@limit} log prefix "#{@prefix}invalid: " level debug), Nft.ct_state([:invalid]) ++ [Nft.limit(20, 40), Nft.log(@prefix <> "invalid: ")]}], else: []

    log_rest = if log?, do: [{~s(#{@limit} log prefix "#{@prefix}" level debug), [Nft.limit(20, 40), Nft.log(@prefix)]}], else: []

    [{"ct state established,related accept", Nft.ct_state([:established, :related]) ++ [Nft.accept()]}] ++
      lo ++
      [
        {"meta l4proto icmp accept", Nft.l4proto(:icmp) ++ [Nft.accept()]},
        {"meta l4proto ipv6-icmp accept", Nft.l4proto(:icmpv6) ++ [Nft.accept()]}
      ] ++
      log_invalid ++
      [
        {"ct state invalid drop", Nft.ct_state([:invalid]) ++ [Nft.drop()]},
        {"udp sport 67 udp dport 68 accept", Nft.l4proto(:udp) ++ Nft.sport(67) ++ Nft.dport(68, 68) ++ [Nft.accept()]},
        {"udp sport 5353 ip ttl 255 accept", Nft.nfproto(:ipv4) ++ Nft.l4proto(:udp) ++ Nft.sport(5353) ++ Nft.hop_limit(:ipv4, 255) ++ [Nft.accept()]},
        {"udp sport 5353 ip6 hoplimit 255 accept", Nft.nfproto(:ipv6) ++ Nft.l4proto(:udp) ++ Nft.sport(5353) ++ Nft.hop_limit(:ipv6, 255) ++ [Nft.accept()]}
      ] ++
      for {proto, a, b} <- normalize(allowed) do
        ports = if a == b, do: "#{a}", else: "#{a}-#{b}"
        {"#{proto} dport #{ports} accept", Nft.l4proto(proto) ++ Nft.dport(a, b) ++ [Nft.accept()]}
      end ++
      log_rest
  end

  @doc "The rules for `allowed` as `nft list ruleset` shows them."
  def ruleset_text(allowed) do
    lines = for {text, _} <- rules(allowed), do: "\t\t" <> text <> "\n"

    "table inet #{Nft.table()} {\n\tchain #{Nft.chain()} {\n\t\ttype filter hook input priority filter; policy drop;\n" <>
      Enum.join(lines) <> "\t}\n}\n"
  end

  # -- connection tracking from boot -------------------------------------------------------------------

  @track_table "lepton-track"
  def track_table, do: @track_table

  @doc """
  Have the kernel track connections from now on, firewall on or not
  (at boot, before any network is up). Conntrack runs only while a rule
  uses it: without this, a firewall turned on later wouldn't know the
  connections already open (Firefox's QUIC ones, say), and turned away
  what came back on them until the program sent again. A table of its
  own, `inet lepton-track`, whose one rule reads a packet's conntrack
  state and decides nothing (its chain accepts everything). `:ok` or
  `{:error, why}`.
  """
  def track do
    for m <- @modules, do: Lepton.Kmod.modprobe(m)

    with {:ok, sock} <- Nft.open() do
      try do
        Nft.apply(sock, [Nft.ct_state([:established])], table: @track_table, owner: false, policy: :accept)
      after
        :socket.close(sock)
      end
    end
  end

  # -- the service ----------------------------------------------------------------------------------

  @doc """
  Turn the firewall on and keep it on until this process ends (`firewall
  server`, which the service runs); `out` gets what it has to say.
  Returns only on an error, `{:error, why}`.
  """
  def serve(out) do
    for m <- @modules, do: Lepton.Kmod.modprobe(m)

    with :ok <- register() do
      with {:ok, sock} <- Nft.open(),
           :ok <- first_apply(sock, 10) do
        out.("Firewall on: other machines can connect to #{describe(allowed())} only.\n")
        loop(%{sock: sock, out: out, watchers: %{}})
      else
        error ->
          Process.unregister(__MODULE__)
          error
      end
    end
  end

  defp register do
    Process.register(self(), __MODULE__)
    :ok
  rescue
    ArgumentError -> {:error, "the firewall is already on (firewall status)"}
  end

  # (a firewall just stopped may still hold the table for a moment)
  defp first_apply(sock, tries) do
    case Nft.apply(sock, rules(allowed())) do
      :ok -> :ok
      {:error, _} when tries > 1 -> Process.sleep(500); first_apply(sock, tries - 1)
      {:error, why} -> {:error, "the kernel refused the rules: #{Nft.describe_error(why)}"}
    end
  end

  defp loop(st) do
    receive do
      {:firewall_reload, from, ref} ->
        allowed = allowed()

        result =
          case apply_now(st) do
            :ok ->
              st.out.("Rules changed: other machines can connect to #{describe(allowed)} only.\n")
              :ok

            {:error, why} ->
              msg = "the kernel refused the new rules (the old ones stay): #{Nft.describe_error(why)}"
              st.out.(msg <> "\n")
              {:error, msg}
          end

        send(from, {ref, result})
        loop(st)

      # `firewall watch`: log while a watcher runs
      {:firewall_watch, from, ref} ->
        for m <- @log_modules, do: Lepton.Kmod.modprobe(m)
        mon = Process.monitor(from)
        watching = %{st | watchers: Map.put(st.watchers, mon, from)}

        case apply_now(watching) do
          :ok ->
            if st.watchers == %{}, do: st.out.("Logging what is turned away (firewall watch).\n")
            send(from, {ref, :ok})
            loop(watching)

          {:error, why} ->
            Process.demonitor(mon, [:flush])
            send(from, {ref, {:error, "the kernel can't log what is turned away: #{Nft.describe_error(why)}"}})
            loop(st)
        end

      {:DOWN, mon, :process, _, _} ->
        if Map.has_key?(st.watchers, mon) do
          st = %{st | watchers: Map.delete(st.watchers, mon)}

          if st.watchers == %{} do
            apply_now(st)
            st.out.("No longer logging what is turned away.\n")
          end

          loop(st)
        else
          loop(st)
        end
    end
  end

  defp apply_now(st), do: Nft.apply(st.sock, rules(allowed(), log: st.watchers != %{}))

  @doc "Is the firewall on (its server running, in this Lepton)?"
  def running?, do: Process.whereis(__MODULE__) != nil

  @doc "Apply the ports allowed now: `:ok`, `:off` (not running), or `{:error, why}`."
  def reload, do: call(:firewall_reload)

  @doc """
  Log what is turned away (to the kernel's log, prefixed `#{@prefix}`)
  while the calling process runs: `:ok`, `:off`, or `{:error, why}`.
  `dropped/2` reads it back.
  """
  def watch, do: call(:firewall_watch)

  defp call(tag) do
    case Process.whereis(__MODULE__) do
      nil ->
        :off

      pid ->
        ref = make_ref()
        mon = Process.monitor(pid)
        send(pid, {tag, self(), ref})

        receive do
          {^ref, result} -> Process.demonitor(mon, [:flush]); result
          {:DOWN, ^mon, _, _, _} -> {:error, "the firewall stopped"}
        after
          10_000 -> Process.demonitor(mon, [:flush]); {:error, "the firewall didn't answer"}
        end
    end
  end

  @doc """
  The packets turned away in the kernel's log (`dmesg` text) after the
  timestamp `since`: `{[%{proto, from, port, to, iface, invalid}], last}`.
  """
  def dropped(text, since) do
    {lines, last} = Lepton.KernelLog.new_lines(text, since)
    {for(line <- lines, String.starts_with?(line, @prefix), do: parse_logged(line)), last}
  end

  @doc false
  # nf_log_syslog's line: "IN=wlan0 OUT= MAC=... SRC=... DST=... ... PROTO=UDP SPT=443 DPT=39787 ..."
  def parse_logged(line) do
    f = for [_, k, v] <- Regex.scan(~r/\b([A-Z]+)=(\S*)/, line), into: %{}, do: {k, v}

    %{proto: f["PROTO"], from: f["SRC"], from_port: f["SPT"], to: f["DST"], port: f["DPT"], iface: f["IN"],
      type: f["TYPE"], invalid: String.starts_with?(line, @prefix <> "invalid: ")}
  end

  @doc "One packet turned away, as `firewall watch` shows it."
  def format_dropped(p) do
    from = if p.from_port, do: "#{p.from} port #{p.from_port}", else: p.from
    to = if p.port, do: "to port #{p.port}", else: if(p.type, do: "(type #{p.type})", else: "")
    notes = Enum.reject([p.iface, if(p.invalid, do: "not part of a connection the kernel knows: invalid")], &(&1 in [nil, ""]))
    String.trim("#{p.proto || "?"} from #{from} #{to}") <> if(notes == [], do: "", else: " (#{Enum.join(notes, ", ")})")
  end

  @doc "The kernel's log, as `dmesg` prints it (\"\" when it can't be read)."
  def kernel_log do
    case Lepton.Sys.shim("dmesg", []) do
      {out, 0} -> out
      _ -> ""
    end
  end

  def describe([]), do: "no port"
  def describe(allowed), do: allowed |> normalize() |> Enum.map_join(", ", &format/1)

  # -- what is exposed --------------------------------------------------------------------------------

  @doc """
  The ports programs listen on for other machines (any address but
  loopback): TCP, and UDP below the ephemeral range (above it, UDP
  sockets are a program's own end of its connections). `[%{proto, port,
  inodes}]`, by port.
  """
  def listening(sockets \\ Lepton.Net.Sockets.list([:tcp, :udp])) do
    sockets
    |> Enum.filter(fn s ->
      ((s.netid == "tcp" and s.state == "LISTEN") or (s.netid == "udp" and s.peer_port == 0 and s.local_port < 32_768)) and
        not loopback?(s.local)
    end)
    |> Enum.group_by(&{String.to_atom(&1.netid), &1.local_port}, & &1.inode)
    |> Enum.map(fn {{proto, port}, inodes} -> %{proto: proto, port: port, inodes: inodes} end)
    |> Enum.sort_by(&{&1.port, &1.proto})
  end

  defp loopback?(addr), do: String.starts_with?(addr, ["127.", "::ffff:127."]) or addr == "::1"
end

defmodule Lepton.Firewall.Nft do
  @moduledoc """
  nftables over netlink (`NETLINK_NETFILTER`), as `nft` writes it: one
  batch, a transaction the kernel applies whole or not at all, that
  replaces the table `inet lepton` with one whose `input` chain (a
  filter on the input hook, policy drop) has the rules given. The table
  has nftables' owner flag: it belongs to the socket that made it, which
  alone may change it, and goes when that socket closes.

  A rule is a list of expressions, `{name, attributes}`, as `nft --debug
  netlink` shows them: `meta` (or `payload`, `ct`) loads a register,
  `cmp` compares it (the rule stops at the first that fails), `bitwise`
  masks it, `immediate` gives the verdict.
  """

  import Bitwise

  @af_netlink 16
  @netlink_netfilter 12

  @request 1
  @ack 4
  @create 0x400
  @append 0x800
  @dump 0x300
  @nested 0x8000

  # NFNL_SUBSYS_NFTABLES, and its messages
  @subsys 10
  @batch_begin 0x10
  @batch_end 0x11
  @newtable 0
  @gettable 1
  @deltable 2
  @newchain 3
  @newrule 6
  @getrule 7

  @inet 1
  @owner_flag 2

  @table "lepton"
  @chain "input"
  def table, do: @table
  def chain, do: @chain

  # -- expressions ----------------------------------------------------------------------------------

  @reg 1
  @verdict_reg 0

  def meta(key), do: {"meta", u32(1, @reg) <> u32(2, key)}
  def payload(base, offset, len), do: {"payload", u32(1, @reg) <> u32(2, base) <> u32(3, offset) <> u32(4, len)}
  def ct(key), do: {"ct", u32(1, @reg) <> u32(2, key)}

  @ops %{eq: 0, neq: 1, lt: 2, lte: 3, gt: 4, gte: 5}
  def cmp(op, value), do: {"cmp", u32(1, @reg) <> u32(2, @ops[op]) <> nest(3, attr(1, value))}

  def bitwise(mask) do
    len = byte_size(mask)
    {"bitwise", u32(1, @reg) <> u32(2, @reg) <> u32(3, len) <> nest(4, attr(1, mask)) <> nest(5, attr(1, <<0::size(len * 8)>>))}
  end

  def verdict(code), do: {"immediate", u32(1, @verdict_reg) <> nest(2, nest(2, attr(1, <<code::signed-big-32>>)))}
  # (limit: so many packets a second, `burst` at once; log: to the kernel's
  # log through nf_log_syslog, at debug level, 7)
  def limit(rate, burst), do: {"limit", u64(1, rate) <> u64(2, 1) <> u32(3, burst) <> u32(4, 0) <> u32(5, 0)}
  def log(prefix), do: {"log", str(2, prefix) <> u32(5, 7)}

  def accept, do: verdict(1)
  def drop, do: verdict(0)

  # meta keys: IIFNAME, NFPROTO, L4PROTO
  def iifname(name), do: [meta(6), cmp(:eq, name <> <<0::size((16 - byte_size(name)) * 8)>>)]
  def nfproto(:ipv4), do: [meta(15), cmp(:eq, <<2>>)]
  def nfproto(:ipv6), do: [meta(15), cmp(:eq, <<10>>)]

  @l4 %{icmp: 1, tcp: 6, udp: 17, icmpv6: 58}
  def l4proto(proto), do: [meta(16), cmp(:eq, <<@l4[proto]>>)]

  # (payload bases: 1 the network header, 2 the transport header; ports
  # compare in network byte order, which memcmp orders as numbers)
  def sport(port), do: [payload(2, 0, 2), cmp(:eq, <<port::16>>)]
  def dport(a, a), do: [payload(2, 2, 2), cmp(:eq, <<a::16>>)]
  def dport(a, b), do: [payload(2, 2, 2), cmp(:gte, <<a::16>>), cmp(:lte, <<b::16>>)]
  def hop_limit(:ipv4, n), do: [payload(1, 8, 1), cmp(:eq, <<n>>)]
  def hop_limit(:ipv6, n), do: [payload(1, 7, 1), cmp(:eq, <<n>>)]

  # conntrack's state bits (in host byte order, as the kernel stores them)
  @states %{invalid: 1, established: 2, related: 4, new: 8, untracked: 64}
  def ct_state(states) do
    mask = states |> Enum.map(&@states[&1]) |> Enum.reduce(0, &bor/2)
    [ct(0), bitwise(<<mask::native-32>>), cmp(:neq, <<0::32>>)]
  end

  # -- messages -------------------------------------------------------------------------------------

  @doc """
  The batch that makes the table anew with `rules` (`[{text, exprs}]` or
  `[exprs]`): `{binary, seqs}`, the sequence numbers that must be
  acknowledged. (Adding the table first, without flags, makes the
  delete that follows work whether or not it was there.) `opts`:
  `table:` (`"lepton"`), `owner: false` (a table that stays when the
  socket closes), `policy: :accept` (the chain's; `:drop` by default).
  """
  def batch(rules, first_seq \\ 1, opts \\ []) do
    table = Keyword.get(opts, :table, @table)
    name = str(1, table)
    hook = nest(4, u32(1, 1) <> u32(2, 0))
    policy = if Keyword.get(opts, :policy, :drop) == :accept, do: 1, else: 0
    chain = str(1, table) <> str(3, @chain) <> hook <> u32(5, policy) <> str(7, "filter")
    flags = if Keyword.get(opts, :owner, true), do: u32(2, @owner_flag), else: <<>>

    msgs =
      [
        {@newtable, @create, name},
        {@deltable, 0, name},
        {@newtable, @create, name <> flags},
        {@newchain, @create, chain}
      ] ++
        for rule <- rules do
          exprs = if is_tuple(rule), do: elem(rule, 1), else: rule
          {@newrule, @create ||| @append, str(1, table) <> str(2, @chain) <> nest(4, Enum.map_join(exprs, &expr/1))}
        end

    numbered = Enum.with_index(msgs, first_seq + 1)
    last = first_seq + length(msgs) + 1

    body =
      for {{type, flags, attrs}, seq} <- numbered, into: <<>> do
        msg((@subsys <<< 8) ||| type, @request ||| @ack ||| flags, seq, @inet, attrs)
      end

    {batch_msg(@batch_begin, first_seq) <> body <> batch_msg(@batch_end, last), Enum.map(numbered, &elem(&1, 1))}
  end

  defp expr({name, data}), do: nest(1, str(1, name) <> nest(2, data))

  defp batch_msg(type, seq), do: hdr(type, @request, seq, <<0, 0, @subsys::big-16>>)
  defp msg(type, flags, seq, family, attrs), do: hdr(type, flags, seq, <<family, 0, 0::big-16>> <> attrs)
  defp hdr(type, flags, seq, payload), do: <<16 + byte_size(payload)::native-32, type::native-16, flags::native-16, seq::native-32, 0::native-32>> <> payload

  defp attr(type, data) do
    len = 4 + byte_size(data)
    <<len::native-16, type::native-16>> <> data <> <<0::size(rem(4 - rem(len, 4), 4) * 8)>>
  end

  defp nest(type, data), do: attr(type ||| @nested, data)
  defp str(type, s), do: attr(type, s <> <<0>>)
  defp u32(type, v), do: attr(type, <<v::big-32>>)
  defp u64(type, v), do: attr(type, <<v::big-64>>)

  @doc false
  # The messages in `data`: `[{type, flags, seq, payload}]`.
  def messages(<<len::native-32, type::native-16, flags::native-16, seq::native-32, _pid::native-32, rest::binary>>) when len >= 16 and byte_size(rest) >= len - 16 do
    <<payload::binary-size(^len - 16), rest::binary>> = rest
    pad = min(rem(4 - rem(len, 4), 4), byte_size(rest))
    [{type, flags, seq, payload} | messages(binary_part(rest, pad, byte_size(rest) - pad))]
  end

  def messages(_), do: []

  @doc false
  # The attributes in `data`: `[{type, value}]` (flags cleared).
  def attrs(<<len::native-16, type::native-16, rest::binary>>) when len >= 4 and byte_size(rest) >= len - 4 do
    <<data::binary-size(^len - 4), rest::binary>> = rest
    pad = min(rem(4 - rem(len, 4), 4), byte_size(rest))
    [{type &&& 0x3FFF, data} | attrs(binary_part(rest, pad, byte_size(rest) - pad))]
  end

  def attrs(_), do: []

  # -- talking to the kernel --------------------------------------------------------------------------

  @doc "A netfilter netlink socket, owned by the calling process."
  def open do
    case :socket.open(@af_netlink, :raw, @netlink_netfilter) do
      {:ok, sock} -> {:ok, sock}
      {:error, why} -> {:error, "can't open a netfilter socket: #{inspect(why)}"}
    end
  end

  @doc """
  Make the table anew with `rules` through `sock` (which then owns it):
  `:ok`, or `{:error, {:netlink, errno}}` (nothing changed), `{:error, why}`.
  """
  def apply(sock, rules, opts \\ []) do
    seq0 = :erlang.unique_integer([:positive]) &&& 0xFFFFFF
    {data, seqs} = batch(rules, seq0, opts)

    with :ok <- :socket.send(sock, data) do
      await(sock, MapSet.new(seqs), nil)
    end
  end

  # Every message asks for an ACK: wait for them all. (After an error the
  # kernel answers the rest too, then drops the whole batch.)
  defp await(sock, pending, error) do
    if MapSet.size(pending) == 0 do
      if error, do: {:error, error}, else: :ok
    else
      case :socket.recv(sock, 65_536, if(error, do: 500, else: 3000)) do
        {:ok, data} ->
          {pending, error} =
            Enum.reduce(messages(data), {pending, error}, fn
              {2, _, seq, <<err::native-signed-32, _::binary>>}, {p, e} ->
                {MapSet.delete(p, seq), if(err != 0 and e == nil, do: {:netlink, -err}, else: e)}

              _, acc ->
                acc
            end)

          await(sock, pending, error)

        {:error, :timeout} ->
          {:error, error || :timeout}

        {:error, why} ->
          {:error, why}
      end
    end
  end

  @doc "Is the table there (the firewall on)? `true`, `false`, or `nil` when the kernel can't be asked."
  def table?(name \\ @table) do
    case request(@gettable, 0, str(1, name)) do
      {:ok, _} -> true
      {:error, {:netlink, 2}} -> false
      _ -> nil
    end
  end

  @doc "How many rules the table's chain has: `{:ok, n}` or `{:error, why}`."
  def rule_count do
    with {:ok, msgs} <- request(@getrule, @dump, str(1, @table) <> str(2, @chain)) do
      {:ok, Enum.count(msgs, fn {type, _, _, _} -> type == ((@subsys <<< 8) ||| @newrule) end)}
    end
  end

  defp request(type, flags, attrs) do
    with {:ok, sock} <- open() do
      try do
        seq = :erlang.unique_integer([:positive]) &&& 0xFFFFFF
        ack = if flags == @dump, do: 0, else: @ack

        with :ok <- :socket.send(sock, msg((@subsys <<< 8) ||| type, @request ||| ack ||| flags, seq, @inet, attrs)) do
          collect(sock, seq, [])
        end
      after
        :socket.close(sock)
      end
    end
  end

  defp collect(sock, seq, acc) do
    case :socket.recv(sock, 65_536, 3000) do
      {:ok, data} ->
        result =
          Enum.reduce_while(messages(data), {:more, acc}, fn
            {_, _, s, _}, a when s != seq -> {:cont, a}
            {2, _, _, <<0::native-signed-32, _::binary>>}, {:more, a} -> {:halt, {:done, a}}
            {2, _, _, <<err::native-signed-32, _::binary>>}, _ -> {:halt, {:error, {:netlink, -err}}}
            {3, _, _, _}, {:more, a} -> {:halt, {:done, a}}
            m, {:more, a} -> {:cont, {:more, [m | a]}}
          end)

        case result do
          {:more, acc} -> collect(sock, seq, acc)
          {:done, acc} -> {:ok, Enum.reverse(acc)}
          error -> error
        end

      {:error, why} ->
        {:error, why}
    end
  end

  @errnos %{1 => "not permitted (only root may change it)", 2 => "no such table, chain or expression (a kernel module missing?)",
            16 => "busy", 22 => "invalid", 95 => "not supported by this kernel", 97 => "nftables isn't in this kernel"}

  @doc "An error from `apply/2` in words."
  def describe_error({:netlink, n}), do: "errno #{n}" <> if(@errnos[n], do: ", #{@errnos[n]}", else: "")
  def describe_error(:timeout), do: "no answer from the kernel"
  def describe_error(why) when is_binary(why), do: why
  def describe_error(why), do: inspect(why)
end
