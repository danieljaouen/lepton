defmodule Lepton.Whois do
  @moduledoc """
  `whois`: who a domain name, an IP address or an AS number belongs to
  (RFC 3912: a line to TCP port 43, the answer until the server closes).

  As the usual clients do, it starts at IANA (`whois.iana.org`), which
  names the registry's server (`refer:`); asks that; and follows the
  registry to the registrar's server (`Registrar WHOIS Server:`, as
  Verisign's answers for `.com` and `.net` say) or to another region's
  (ARIN's `ReferralServer: whois://...`). A few servers want the
  question put their way: Verisign `domain NAME` (not names containing
  it), ARIN `n + ADDRESS` and `a + NUMBER`. Connections go through
  Lepton's proxy, when one is set.
  """

  @iana "whois.iana.org"
  @rdap_host "rdap.org"
  @timeout 15_000
  @max_hops 4

  @doc """
  Ask about `query`: `[{server, answer}]`, each server asked in turn
  (IANA's answer left out when it pointed elsewhere), or `{:error, why}`.
  `opts`: `:server` (ask that one, and follow from there), `:port` (43),
  `:follow` (true), `:env` (for `all_proxy`), `:connect` (a function of
  host and port giving `{:ok, socket}`: tests).
  """
  def lookup(query, opts \\ []) do
    query = String.trim(query)
    start = opts[:server] || @iana

    case ask(start, query, opts) do
      {:ok, text} ->
        answers = follow([{start, text}], query, opts, 1)

        cond do
          # (IANA's answer only matters when nothing else came)
          start == @iana and length(answers) > 1 ->
            {:ok, tl(answers)}

          # A domain whose registry has no WHOIS server (many since 2025:
          # .app, .dev and others publish only RDAP): what RDAP says.
          start == @iana and domain?(query) and referral(text) == nil and Keyword.get(opts, :rdap, true) ->
            case rdap(query, opts) do
              {:ok, summary} -> {:ok, [{"RDAP (#{@rdap_host})", summary}]}
              # (not registered: that, not IANA's record of the whole TLD)
              {:error, "no such domain" <> _ = why} -> {:ok, [{"RDAP (#{@rdap_host})", upcase_first(why) <> ".\n"}]}
              {:error, why} -> {:ok, answers ++ [{"RDAP (#{@rdap_host})", "(no answer: #{why})\n"}]}
            end

          true ->
            {:ok, answers}
        end

      {:error, why} ->
        {:error, why}
    end
  end

  defp upcase_first(<<c::utf8, rest::binary>>), do: String.upcase(<<c::utf8>>) <> rest

  defp domain?(q), do: q =~ ~r/^[^\s.]+(\.[^\s.]+)+\.?$/ and not ip?(q)

  # -- RDAP (RFC 9083): registration data as JSON over HTTPS ----------------------------------


  @doc "A domain's registration over RDAP (rdap.org sends the question to the registry's server), as whois-style lines."
  def rdap(domain, opts \\ []) do
    get = opts[:rdap_get] || (&https_get(&1, opts[:env] || %{}))

    with {:ok, body} <- get.("https://#{@rdap_host}/domain/#{String.trim_trailing(domain, ".")}"),
         {:ok, json} <- JSON.decode(body) do
      {:ok, rdap_text(json)}
    else
      {:error, %{} = _} -> {:error, "an answer that isn't JSON"}
      {:error, why} when is_binary(why) -> {:error, why}
      {:error, why} -> {:error, inspect(why)}
    end
  end

  @doc false
  def rdap_text(json) do
    events = Map.new(json["events"] || [], &{&1["eventAction"], &1["eventDate"]})
    registrar = Enum.find(json["entities"] || [], &("registrar" in (&1["roles"] || [])))
    registrant = Enum.find(json["entities"] || [], &("registrant" in (&1["roles"] || [])))
    iana_id = registrar && Enum.find_value(registrar["publicIds"] || [], &(&1["type"] =~ ~r/IANA/i && &1["identifier"]))
    rdap_url = Enum.find_value(json["links"] || [], &(&1["rel"] == "self" && &1["href"]))

    [
      {"Domain Name", json["ldhName"] && String.upcase(json["ldhName"])},
      {"Registrar", registrar && vcard(registrar, "fn")},
      {"Registrar IANA ID", iana_id},
      {"Registrant", registrant && (vcard(registrant, "org") || vcard(registrant, "fn"))}
    ] ++
      Enum.map(json["status"] || [], &{"Status", &1}) ++
      [
        {"Created", events["registration"]},
        {"Updated", events["last changed"]},
        {"Expires", events["expiration"]}
      ] ++
      Enum.map(json["nameservers"] || [], &{"Name Server", &1["ldhName"] && String.upcase(&1["ldhName"])}) ++
      [
        {"DNSSEC", case get_in(json, ["secureDNS", "delegationSigned"]) do
          true -> "signed"
          false -> "unsigned"
          _ -> nil
        end},
        {"RDAP", rdap_url}
      ]
    |> Enum.reject(fn {_, v} -> v in [nil, ""] end)
    |> Enum.map_join("", fn {k, v} -> String.pad_trailing(k <> ":", 20) <> to_string(v) <> "\n" end)
  end

  # A jCard ([\"vcard\", [[name, params, type, value], ...]]) property's value.
  defp vcard(entity, prop) do
    case entity["vcardArray"] do
      ["vcard", props] -> Enum.find_value(props, fn [name, _, _, value | _] -> name == prop && is_binary(value) && value != "" && value end)
      _ -> nil
    end
  end

  defp https_get(url, env) do
    :inets.start()
    :ssl.start()
    headers = [{~c"user-agent", ~c"lepton-whois"}, {~c"accept", ~c"application/rdap+json, application/json"}]

    case :httpc.request(:get, {String.to_charlist(url), headers}, [ssl: Lepton.Git.Remote.ssl_opts([]), timeout: @timeout, autoredirect: true], [body_format: :binary], Lepton.Proxy.httpc_profile(url, env)) do
      {:ok, {{_, 200, _}, _, body}} -> {:ok, body}
      {:ok, {{_, 404, _}, _, _}} -> {:error, "no such domain registered (RDAP: not found)"}
      {:ok, {{_, code, _}, _, _}} -> {:error, "HTTP #{code}"}
      {:error, e} -> {:error, "network error: #{inspect(e)}"}
    end
  end

  defp follow([{_server, text} | _] = acc, query, opts, hops) do
    next = if Keyword.get(opts, :follow, true) and hops < @max_hops, do: referral(text), else: nil
    asked = Enum.map(acc, &(&1 |> elem(0) |> String.downcase()))

    if next && String.downcase(next) not in asked do
      case ask(next, query, opts) do
        {:ok, more} -> follow([{next, more} | acc], query, opts, hops + 1)
        # (a registrar's server that doesn't answer: what the registry said stands)
        {:error, why} -> Enum.reverse([{next, "(no answer: #{why})\n"} | acc])
      end
    else
      Enum.reverse(acc)
    end
  end

  @doc "The server an answer points to, if any (whois:// referrals only; not ones back to the same kind of place)."
  def referral(text) do
    patterns = [
      ~r/^\s*refer:\s*(\S+)/mi,
      ~r/^\s*whois:\s*(\S+)/mi,
      ~r/^\s*Registrar WHOIS Server:\s*(\S+)/mi,
      ~r/^\s*ReferralServer:\s*whois:\/\/(\S+)/mi
    ]

    Enum.find_value(patterns, fn re ->
      case Regex.run(re, text) do
        [_, host] ->
          host = host |> String.replace_prefix("whois://", "") |> String.replace_prefix("http://", "") |> String.replace_prefix("https://", "") |> String.trim_trailing("/")
          # ("whois.example.com:4321" -> the host; a port isn't followed)
          host = host |> String.split(":") |> hd()
          if host =~ ~r/^[A-Za-z0-9.-]+\.[A-Za-z]{2,}$/, do: host

        _ ->
          nil
      end
    end)
  end

  @doc "The line to send `server` about `query` (some servers want it their way)."
  def question(server, query) do
    server = String.downcase(server)

    cond do
      server == "whois.verisign-grs.com" and not ip?(query) and not asn?(query) -> "domain " <> query
      server == "whois.arin.net" and ip?(query) -> "n + " <> query
      server == "whois.arin.net" and asn?(query) -> "a + " <> String.replace(query, ~r/^AS/i, "")
      true -> query
    end
  end

  defp ip?(q), do: match?({:ok, _}, :inet.parse_address(String.to_charlist(q |> String.split("/") |> hd())))
  defp asn?(q), do: q =~ ~r/^AS\d+$/i

  defp ask(server, query, opts) do
    port = if server == (opts[:server] || @iana), do: opts[:port] || 43, else: 43
    connect = opts[:connect] || (&connect(&1, &2, opts[:env] || %{}))

    with {:ok, sock} <- connect.(server, port) do
      try do
        :ok = :gen_tcp.send(sock, question(server, query) <> "\r\n")
        read_all(sock, [])
      after
        :gen_tcp.close(sock)
      end
    end
  end

  defp connect(host, port, env) do
    case Lepton.Proxy.chain(host, :tcp, env) do
      [] ->
        case :gen_tcp.connect(String.to_charlist(host), port, [:binary, active: false], @timeout) do
          {:ok, s} -> {:ok, s}
          {:error, why} -> {:error, "#{host}: #{reason(why)}"}
        end

      hops ->
        Lepton.Proxy.connect(host, port, hops, @timeout)
    end
  end

  defp read_all(sock, acc) do
    case :gen_tcp.recv(sock, 0, @timeout) do
      {:ok, d} -> read_all(sock, [acc, d])
      {:error, :closed} -> {:ok, text(IO.iodata_to_binary(acc))}
      {:error, :timeout} when acc != [] -> {:ok, text(IO.iodata_to_binary(acc))}
      {:error, why} -> {:error, reason(why)}
    end
  end

  # As text: CRLF lines as LF; an answer that isn't UTF-8 read as Latin-1.
  defp text(bin) do
    bin = String.replace(bin, "\r\n", "\n")

    if String.valid?(bin) do
      bin
    else
      case :unicode.characters_to_binary(bin, :latin1) do
        s when is_binary(s) -> s
        _ -> bin
      end
    end
  end

  defp reason(:nxdomain), do: "no such host"
  defp reason(:econnrefused), do: "connection refused"
  defp reason(:timeout), do: "no answer (timed out)"
  defp reason(why) when is_atom(why), do: to_string(:inet.format_error(why))
  defp reason(why), do: inspect(why)
end
