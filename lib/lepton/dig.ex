defmodule Lepton.Dig do
  @moduledoc """
  `dig`: ask a DNS server a question and show its whole answer, as BIND's
  dig does. The query is made here (OTP's `inet_dns` encodes and decodes
  it): over UDP with EDNS (a 1232-byte answer), again over TCP when the
  answer comes back truncated, or over TCP from the start (`+tcp`).
  """

  # Types by name (`inet_dns` knows the atoms; the rest go by number).
  @atoms ~w(a ns md mf cname soa mb mg mr null wks ptr hinfo minfo mx txt aaaa loc srv naptr spf caa uri any axfr ixfr)a
  @numbers %{"DS" => 43, "SSHFP" => 44, "RRSIG" => 46, "NSEC" => 47, "DNSKEY" => 48, "NSEC3" => 50, "NSEC3PARAM" => 51, "TLSA" => 52, "SMIMEA" => 53, "CDS" => 59, "CDNSKEY" => 60, "OPENPGPKEY" => 61, "SVCB" => 64, "HTTPS" => 65}
  @rcodes %{0 => "NOERROR", 1 => "FORMERR", 2 => "SERVFAIL", 3 => "NXDOMAIN", 4 => "NOTIMP", 5 => "REFUSED", 6 => "YXDOMAIN", 7 => "YXRRSET", 8 => "NXRRSET", 9 => "NOTAUTH", 10 => "NOTZONE"}

  @doc "A record type from its name (`MX`, `TYPE65`, `https`): an atom or a number, or nil."
  def type(name) do
    up = String.upcase(name)
    atom = Enum.find(@atoms, &(Atom.to_string(&1) == String.downcase(name)))

    cond do
      atom -> atom
      Map.has_key?(@numbers, up) -> @numbers[up]
      match?("TYPE" <> _, up) -> case Integer.parse(String.slice(up, 4..-1//1)) do
        {n, ""} when n in 0..65535 -> n
        _ -> nil
      end
      true -> nil
    end
  end

  @doc "A type's name, as dig shows it."
  def type_name(t) when is_atom(t), do: t |> Atom.to_string() |> String.upcase()
  def type_name(n) when is_integer(n), do: Enum.find_value(@numbers, "TYPE#{n}", fn {k, v} -> if v == n, do: k end)

  def class(name) do
    case String.upcase(name) do
      "IN" -> :in
      "CH" -> :chaos
      "CHAOS" -> :chaos
      "HS" -> :hs
      "ANY" -> :any
      _ -> nil
    end
  end

  def class_name(:in), do: "IN"
  def class_name(:chaos), do: "CH"
  def class_name(:hs), do: "HS"
  def class_name(:any), do: "ANY"
  def class_name(c), do: to_string(c) |> String.upcase()

  @doc "The name `-x ADDRESS` asks about: `4.4.8.8.in-addr.arpa`, or the nibbles of an IPv6 address under `ip6.arpa`."
  def reverse(address) do
    case :inet.parse_address(String.to_charlist(address)) do
      {:ok, {a, b, c, d}} -> {:ok, "#{d}.#{c}.#{b}.#{a}.in-addr.arpa"}
      {:ok, v6} when tuple_size(v6) == 8 ->
        nibbles = for w <- Tuple.to_list(v6), <<n::4 <- <<w::16>> >>, do: Integer.to_string(n, 16) |> String.downcase()
        {:ok, Enum.join(Enum.reverse(nibbles), ".") <> ".ip6.arpa"}
      _ -> {:error, "#{address}: not an IP address"}
    end
  end

  @doc """
  The servers the system asks: `/etc/resolv.conf`'s `nameserver` lines
  (which DHCP writes), else what OTP's resolver has (it reads the file
  only when first used), else this machine.
  """
  def system_servers(resolv \\ "/etc/resolv.conf") do
    from_file =
      case File.read(resolv) do
        {:ok, text} ->
          for ["nameserver", addr | _] <- Enum.map(String.split(text, "\n"), &String.split/1),
              {:ok, ip} <- [:inet.parse_address(String.to_charlist(addr))],
              do: {ip, 53}

        _ ->
          []
      end

    cond do
      from_file != [] -> from_file
      match?([_ | _], :inet_db.res_option(:nameservers)) -> for {ip, port} <- :inet_db.res_option(:nameservers), do: {ip, port}
      true -> [{{127, 0, 0, 1}, 53}]
    end
  end

  @doc """
  Ask `server` (`{ip, port}`) about `name`: `opts` `:type`, `:class`,
  `:recurse` (true), `:tcp`, `:timeout` (ms, 5000). Returns
  `{:ok, %{msg: dns_rec, size: bytes, ms: time, proto: "UDP" | "TCP"}}`
  or `{:error, why}`.
  """
  def query(server, name, opts \\ []) do
    id = :rand.uniform(65535) - 1
    q = :inet_dns.make_dns_query(domain: String.to_charlist(name), type: opts[:type] || :a, class: opts[:class] || :in)
    header = :inet_dns.make_header(id: id, opcode: :query, rd: Keyword.get(opts, :recurse, true))
    # (EDNS: inet_dns.hrl's #dns_rr_opt{udp_payload_size = 1232}; OTP has no maker for it)
    opt = {:dns_rr_opt, ~c"", :opt, 1232, 0, 0, 0, [], false}
    packet = :inet_dns.encode(:inet_dns.make_msg(header: header, qdlist: [q], arlist: [opt]))
    timeout = opts[:timeout] || 5000
    t0 = System.monotonic_time(:millisecond)

    result =
      if opts[:tcp] do
        tcp(server, packet, timeout)
      else
        with {:ok, reply} <- udp(server, packet, id, timeout) do
          # (cut short: the whole answer over TCP)
          if truncated?(reply), do: tcp(server, packet, timeout), else: {:ok, reply, "UDP"}
        end
      end

    with {:ok, bytes, proto} <- result,
         {:ok, msg} <- decode(bytes) do
      {:ok, %{msg: msg, size: byte_size(bytes), ms: System.monotonic_time(:millisecond) - t0, proto: proto}}
    end
  end

  defp truncated?(<<_id::16, _::6, 1::1, _::9, _::binary>>), do: true
  defp truncated?(_), do: false

  defp decode(bytes) do
    case :inet_dns.decode(bytes) do
      {:ok, msg} -> {:ok, msg}
      _ -> {:error, "an answer that isn't DNS"}
    end
  end

  defp udp({ip, port}, packet, id, timeout) do
    family = if tuple_size(ip) == 8, do: :inet6, else: :inet

    case :gen_udp.open(0, [:binary, family, active: false]) do
      {:ok, s} ->
        try do
          :ok = :gen_udp.send(s, ip, port, packet)
          wait_udp(s, id, System.monotonic_time(:millisecond) + timeout)
        after
          :gen_udp.close(s)
        end

      {:error, why} ->
        {:error, "can't open a socket: #{:inet.format_error(why)}"}
    end
  end

  # (only the answer to this query: same ID)
  defp wait_udp(s, id, deadline) do
    left = max(deadline - System.monotonic_time(:millisecond), 0)

    case :gen_udp.recv(s, 0, left) do
      {:ok, {_, _, <<^id::16, _::binary>> = reply}} -> {:ok, reply}
      {:ok, _} -> wait_udp(s, id, deadline)
      {:error, :timeout} -> {:error, :timeout}
      {:error, why} -> {:error, :inet.format_error(why) |> to_string()}
    end
  end

  defp tcp({ip, port}, packet, timeout) do
    with {:ok, s} <- :gen_tcp.connect(ip, port, [:binary, active: false, packet: 2], timeout) do
      try do
        with :ok <- :gen_tcp.send(s, packet),
             {:ok, reply} <- :gen_tcp.recv(s, 0, timeout) do
          {:ok, reply, "TCP"}
        end
      after
        :gen_tcp.close(s)
      end
    end
    |> case do
      {:ok, _, _} = ok -> ok
      {:error, :timeout} -> {:error, :timeout}
      {:error, why} when is_atom(why) -> {:error, to_string(:inet.format_error(why))}
      other -> other
    end
  end

  # -- showing it ---------------------------------------------------------------------------

  @doc "The answer's sections, as dig shows them (`show`: which parts: :comments, :question, :answer, :authority, :additional, :stats)."
  def format(%{msg: msg} = r, show, extra \\ %{}) do
    h = :inet_dns.header(:inet_dns.msg(msg, :header))
    an = :inet_dns.msg(msg, :anlist)
    ns = :inet_dns.msg(msg, :nslist)
    {opts, ar} = Enum.split_with(:inet_dns.msg(msg, :arlist), &(elem(&1, 0) == :dns_rr_opt))
    qd = :inet_dns.msg(msg, :qdlist)
    on = &(&1 in show)
    # (blank lines between sections only with the comments, as dig's)
    blank = fn -> if on.(:comments), do: [""], else: [] end

    flags = for {k, f} <- [qr: "qr", aa: "aa", tc: "tc", rd: "rd", ra: "ra"], h[k], do: f

    comments =
      if on.(:comments) do
        [";; Got answer:",
         ";; ->>HEADER<<- opcode: #{h[:opcode] |> to_string() |> String.upcase()}, status: #{@rcodes[h[:rcode]] || h[:rcode]}, id: #{h[:id]}",
         ";; flags: #{Enum.join(flags, " ")}; QUERY: #{length(qd)}, ANSWER: #{length(an)}, AUTHORITY: #{length(ns)}, ADDITIONAL: #{length(ar) + length(opts)}", ""] ++
          case opts do
            [o | _] -> [";; OPT PSEUDOSECTION:", "; EDNS: version: #{:inet_dns.rr(o, :version)}, flags:; udp: #{:inet_dns.rr(o, :udp_payload_size)}", ""]
            [] -> []
          end
      else
        []
      end

    question =
      if on.(:question) do
        [if(on.(:comments), do: ";; QUESTION SECTION:", else: nil)] ++
          for(q <- qd, do: tab(";" <> fqdn(:inet_dns.dns_query(q, :domain)), 32) <> class_name(:inet_dns.dns_query(q, :class)) <> "\t" <> type_name(:inet_dns.dns_query(q, :type))) ++ blank.()
      else
        []
      end

    section = fn key, title, rrs ->
      if on.(key) and rrs != [], do: [if(on.(:comments), do: ";; #{title} SECTION:", else: nil) | Enum.map(rrs, &rr_line/1)] ++ blank.(), else: []
    end

    stats =
      if on.(:stats) do
        [";; Query time: #{r.ms} msec", ";; SERVER: #{extra[:server] || "?"} (#{r.proto})", ";; WHEN: #{extra[:when] || ""}", ";; MSG SIZE  rcvd: #{r.size}", ""]
      else
        []
      end

    (comments ++ question ++ section.(:answer, "ANSWER", an) ++ section.(:authority, "AUTHORITY", ns) ++ section.(:additional, "ADDITIONAL", ar) ++ stats)
    |> Enum.reject(&is_nil/1)
  end

  @doc "The answer's records' data alone (`+short`)."
  def short(%{msg: msg}), do: for(rr <- :inet_dns.msg(msg, :anlist), do: data(:inet_dns.rr(rr, :type), :inet_dns.rr(rr, :data)))

  defp rr_line(rr) do
    r = :inet_dns.rr(rr)
    tab(fqdn(r[:domain]), 24) <> Integer.to_string(r[:ttl]) <> "\t" <> class_name(r[:class]) <> "\t" <> type_name(r[:type]) <> "\t" <> data(r[:type], r[:data])
  end

  # `s` and tabs up to column `col` (8-column tabs; at least one), as dig lines up its columns.
  defp tab(s, col), do: s <> String.duplicate("\t", max(div(col - String.length(s) + 7, 8), 1))

  defp fqdn(name) do
    n = to_string(name)
    if String.ends_with?(n, "."), do: n, else: n <> "."
  end

  @doc "A record's data as text."
  def data(type, d) when type in [:a, :aaaa], do: d |> :inet.ntoa() |> to_string()
  def data(type, d) when type in [:ns, :cname, :ptr, :md, :mf, :mb, :mg, :mr], do: fqdn(d)
  def data(:mx, {pref, host}), do: "#{pref} #{fqdn(host)}"
  def data(:soa, {m, r, serial, refresh, retry, expire, min}), do: "#{fqdn(m)} #{fqdn(r)} #{serial} #{refresh} #{retry} #{expire} #{min}"
  def data(type, strings) when type in [:txt, :spf], do: Enum.map_join(strings, " ", &quote_text/1)
  def data(:srv, {prio, weight, port, target}), do: "#{prio} #{weight} #{port} #{fqdn(target)}"
  def data(:caa, {flags, tag, value}), do: "#{flags} #{tag} #{quote_text(value)}"
  def data(:hinfo, {cpu, os}), do: "#{quote_text(cpu)} #{quote_text(os)}"
  def data(:naptr, {order, pref, flags, services, regexp, repl}), do: "#{order} #{pref} #{quote_text(flags)} #{quote_text(services)} #{quote_text(regexp)} #{fqdn(repl)}"
  def data(_type, bin) when is_binary(bin), do: "\\# #{byte_size(bin)} " <> Base.encode16(bin)
  def data(_type, other), do: inspect(other)

  defp quote_text(s) do
    s = IO.iodata_to_binary(s)
    "\"" <> (s |> String.replace("\\", "\\\\") |> String.replace("\"", "\\\"")) <> "\""
  end
end
