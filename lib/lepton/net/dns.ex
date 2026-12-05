defmodule Lepton.Net.DNS do
  @moduledoc """
  Which DNS servers the system asks: those DHCP gives (the router's, as
  each network comes up), or servers of your own, set with `dns set`
  and kept (`/var/lib/lepton/dns`, one address a line) across reboots
  and reconnects until `dns dhcp` goes back to DHCP's.

  `apply/1` puts them to use: `/etc/resolv.conf` (what native programs,
  `dig` and `nslookup` read), and Erlang's resolver (what Lepton's own
  commands use), whose servers it replaces rather than adds to. DHCP's
  search domain is kept with servers of your own.
  """

  alias Lepton.Persist

  @resolv "/etc/resolv.conf"

  @doc "The file your servers are kept in."
  def file, do: Persist.state_path("dns")

  @doc "Your servers (`[ip]`), or nil: DHCP's are used."
  def custom do
    case File.read(file()) do
      {:ok, text} ->
        case for(line <- String.split(text, "\n", trim: true), ip = parse(String.trim(line)), do: ip) do
          [] -> nil
          ips -> ips
        end

      _ ->
        nil
    end
  end

  @doc "Parse an IPv4 or IPv6 address: a tuple, or nil."
  def parse(text) do
    case :inet.parse_strict_address(String.to_charlist(text)) do
      {:ok, ip} -> ip
      _ -> nil
    end
  end

  @doc "An address as text."
  def format(ip), do: to_string(:inet.ntoa(ip))

  @doc "Use `servers` from now on, and after reboots (they're written to `file/0`)."
  def set(servers, opts \\ []) when servers != [] do
    File.mkdir_p!(Path.dirname(file()))
    File.write!(file(), Enum.map_join(servers, "", &(format(&1) <> "\n")))
    apply(opts)
  end

  @doc "Back to the servers DHCP gives."
  def use_dhcp(opts \\ []) do
    File.rm(file())
    apply(opts)
  end

  @doc """
  What's in use: `%{servers: [ip], source: :custom | :dhcp, search: [domain]}`,
  from `leases` (`Lepton.Net.leases/0`: DHCP's servers and domains, in
  the order of the interfaces).
  """
  def current(leases \\ Lepton.Net.leases()) do
    from_dhcp = leases |> Enum.sort() |> Enum.flat_map(fn {_, l} -> l.dns || [] end) |> Enum.uniq()
    search = leases |> Enum.sort() |> Enum.map(fn {_, l} -> l[:domain] end) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    case custom() do
      nil -> %{servers: from_dhcp, source: :dhcp, search: search}
      ips -> %{servers: ips, source: :custom, search: search}
    end
  end

  @doc "`/etc/resolv.conf`'s text for `current/1`'s answer."
  def resolv_conf(%{servers: servers, search: search} = cur) do
    head = if cur.source == :custom, do: "# Lepton: your servers (dns set); dns dhcp goes back to DHCP's\n", else: ""
    search = if search == [], do: "", else: "search #{Enum.join(search, " ")}\n"
    head <> search <> Enum.map_join(servers, "", &"nameserver #{format(&1)}\n")
  end

  @doc """
  Put the servers in use: `/etc/resolv.conf`, and Erlang's resolver (its
  servers replaced). On Lepton itself; elsewhere (tests) only when
  `opts` say where (`:resolv`, a file) and `inet: true`. `:leases` for
  tests.
  """
  def apply(opts \\ []) do
    cur = current(Keyword.get_lazy(opts, :leases, &Lepton.Net.leases/0))
    native = Lepton.Sys.native?()
    resolv = opts[:resolv] || if(native, do: @resolv)
    if resolv, do: File.write(resolv, resolv_conf(cur))

    if Keyword.get(opts, :inet, native) do
      :inet_db.set_lookup([:file, :dns])
      # (the whole list each time: add_ns, as before, added DHCP's servers
      # again at every reconnect)
      :inet_db.res_option(:nameservers, Enum.map(cur.servers, &{&1, 53}))
      :inet_db.res_option(:search, Enum.map(cur.search, &String.to_charlist/1))
    end

    cur
  end
end
