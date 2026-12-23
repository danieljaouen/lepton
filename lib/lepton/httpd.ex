defmodule Lepton.HTTPD do
  @moduledoc """
  `httpd`: a web server, for files and in front of web apps (as nginx is
  in front of Phoenix).

  Each **site** is chosen by the request's host name (`*` for any) and
  either serves a directory (`root`), sends every request on to another
  address (`redirect`, as `https://example.com`: a 301 keeping the path
  and query) or passes requests on to an app
  (`proxy`, as `http://127.0.0.1:4000`), adding `X-Forwarded-For`,
  `-Proto`, `-Host` and `-Port` (which Phoenix's `Plug.RewriteOn` reads).
  A WebSocket (Phoenix's LiveView and channels) is passed through as it
  is: the upgrade, then bytes both ways until either side closes.

  It listens on `port` (HTTP) and, with `tls_port`, HTTPS, the
  certificate chosen by the name the browser asks for (SNI): the site's
  `cert`/`key`, else one kept by `Lepton.Certs` for that name. With
  `redirect_https`, plain HTTP is sent to HTTPS, except Let's Encrypt's
  challenges (`/.well-known/acme-challenge/`), which every site answers
  from `Lepton.Certs.challenge_dir/0`.
  """

  alias Lepton.Certs
  alias Lepton.HTTPD.{Bans, RateLimit}

  # reader: whose rights files are served with (the context of who started
  # it; nil: the system's, as root's)
  # max_body: the largest request body passed on to an app (bytes; nil:
  # no limit), max_connections: open at once (beyond: 503), conns: their
  # count, head_time: ms for the request's headers, all of them (beyond: 408).
  # rate_limit: requests per client address ({n, window_ms}, as
  # RateLimit.parse/1 reads "120/m"; a site's own rate_limit, or :off,
  # wins), counted in limits (an ETS table) of at most rate_limit_max counts.
  # ban_after: failed requests in a row (301s, 4xx) before an address is
  # refused, for ban_for ms (0: never), kept in bans (Lepton.HTTPD.Bans).
  defstruct port: 8080, tls_port: nil, redirect_https: false, sites: [], log: nil, cert: nil, key: nil, reader: nil,
            max_body: nil, max_connections: 1024, conns: nil, head_time: 20_000, rate_limit: nil, limits: nil,
            rate_limit_max: 100_000, ban_after: 30, ban_for: 3_600_000, bans: nil

  @types %{
    ".html" => "text/html; charset=utf-8", ".htm" => "text/html; charset=utf-8", ".css" => "text/css", ".js" => "text/javascript",
    ".mjs" => "text/javascript", ".json" => "application/json", ".txt" => "text/plain; charset=utf-8", ".md" => "text/plain; charset=utf-8",
    ".png" => "image/png", ".jpg" => "image/jpeg", ".jpeg" => "image/jpeg", ".gif" => "image/gif", ".svg" => "image/svg+xml",
    ".ico" => "image/x-icon", ".webp" => "image/webp", ".woff" => "font/woff", ".woff2" => "font/woff2", ".pdf" => "application/pdf",
    ".wasm" => "application/wasm", ".xml" => "application/xml", ".mp4" => "video/mp4", ".webm" => "video/webm"
  }

  # -- configuration -----------------------------------------------------------------------------

  @doc """
  The configuration in a TOML file:

      port = 80
      tls_port = 443
      redirect_https = true

      [site.myapp]
      host = "myapp.example.com"
      proxy = "http://127.0.0.1:4000"

      [site.myapp-www]
      host = "www.myapp.example.com"
      redirect = "https://myapp.example.com"

      [site.files]
      host = "*"
      root = "/srv/www"

  `rate_limit = "120/m"` (at the top, or in a site) limits requests per
  client address; a site's `"off"` exempts it. `ban_after = 30` and
  `ban_for = "1h"` ban an address after that many failed requests in a
  row (0: never).
  """
  def config(path) do
    with {:ok, text} <- File.read(path),
         t = Lepton.TOML.parse(text),
         {:ok, limit} <- limit(t["rate_limit"], "rate_limit"),
         {:ok, ban_after} <- ban_after(t["ban_after"]),
         {:ok, ban_for} <- ban_for(t["ban_for"]),
         {:ok, port} <- int(t, "port", 8080, 0),
         {:ok, tls_port} <- int(t, "tls_port", nil, 0),
         {:ok, max_connections} <- int(t, "max_connections", 1024, 1),
         {:ok, rate_limit_max} <- int(t, "rate_limit_max", RateLimit.default_max(), 1),
         {:ok, max_body} <- max_body(t["max_body"]),
         {:ok, sites} <- sites(t["site"] || %{}) do
      {:ok, %__MODULE__{port: port, tls_port: tls_port, redirect_https: t["redirect_https"] == true, sites: sites,
                        max_body: max_body, max_connections: max_connections, rate_limit: limit,
                        rate_limit_max: rate_limit_max, ban_after: ban_after, ban_for: ban_for}}
    end
  end

  # A whole number of at least `min` (`1_000_000` as TOML writes it, or
  # "8080"), or the default when unset; anything else is a mistake, said
  # so rather than read as what its first digits say.
  defp int(t, key, default, min) do
    case t[key] do
      nil -> {:ok, default}
      n when is_integer(n) and n >= min -> {:ok, n}
      v -> with true <- is_binary(v), n when is_integer(n) and n >= min <- Lepton.TOML.number(String.trim(v)), do: {:ok, n}, else: (_ -> {:error, "#{key} = #{inspect(v)}: a whole number, at least #{min}"})
    end
  end

  defp max_body(nil), do: {:ok, nil}

  defp max_body(v) do
    case size(v) do
      nil -> {:error, "max_body = #{inspect(v)}: a size in bytes, or with K, M or G, as \"10M\""}
      n -> {:ok, n}
    end
  end

  defp ban_after(nil), do: {:ok, 30}
  defp ban_after(n) when is_integer(n) and n >= 0, do: {:ok, n}
  defp ban_after(v), do: {:error, "ban_after = #{inspect(v)}: a number of failed requests in a row (0: never ban)"}

  defp ban_for(nil), do: {:ok, 3_600_000}

  defp ban_for(v) do
    case Bans.duration(v) do
      nil -> {:error, "ban_for = #{inspect(v)}: a time, as \"1h\", \"30m\" or \"2d\""}
      ms -> {:ok, ms}
    end
  end

  defp sites(tables) do
    Enum.reduce_while(Enum.sort(tables), {:ok, []}, fn {name, s}, {:ok, acc} ->
      with {:ok, limit} <- limit(s["rate_limit"], "site.#{name}.rate_limit"),
           {:ok, redirect} <- redirect(s["redirect"], "site.#{name}.redirect"),
           :ok <- if(redirect && (s["root"] || s["proxy"]), do: {:error, "site.#{name}: redirect, root and proxy: one of them"}, else: :ok) do
        site = %{host: s["host"] || "*", root: s["root"] && Path.expand(s["root"]), proxy: s["proxy"], redirect: redirect,
                 cert: s["cert"], key: s["key"], rate_limit: limit}
        {:cont, {:ok, acc ++ [site]}}
      else
        error -> {:halt, error}
      end
    end)
  end

  @doc false
  # Where a site sends every request: an http(s) address with a host, its
  # path (if any) put before the request's, without a query or fragment
  # (the request's are kept). `{:ok, url}` (no trailing slash), or
  # `{:error, why}`.
  def redirect(nil, _), do: {:ok, nil}

  def redirect(url, name) when is_binary(url) do
    u = URI.parse(url)

    if u.scheme in ["http", "https"] and is_binary(u.host) and u.host != "" and u.query == nil and u.fragment == nil and
         u.userinfo == nil and not String.match?(url, ~r/[\s"<>\\^`{|}]/) do
      {:ok, String.trim_trailing(url, "/")}
    else
      {:error, "#{name} = #{inspect(url)}: an address to send visitors to, as \"https://example.com\" (no query or #fragment)"}
    end
  end

  def redirect(v, name), do: {:error, "#{name} = #{inspect(v)}: an address, as \"https://example.com\""}

  defp limit(nil, _), do: {:ok, nil}

  defp limit(value, name) do
    case RateLimit.parse(value) do
      nil -> {:error, "#{name} = #{inspect(value)}: a number of requests per second, minute or hour, as \"120/m\" (or \"off\")"}
      limit -> {:ok, limit}
    end
  end

  @doc "A size: bytes, or with K, M or G (KiB, MiB, GiB): \"100M\". nil if it isn't one."
  def size(n) when is_integer(n) and n >= 0, do: n

  def size(text) when is_binary(text) do
    case Regex.run(~r/^\s*(\d+)\s*([KMG]?)i?B?\s*$/i, text) do
      [_, n, unit] -> String.to_integer(n) * %{"" => 1, "K" => 1024, "M" => 1024 ** 2, "G" => 1024 ** 3}[String.upcase(unit)]
      nil -> nil
    end
  end

  def size(_), do: nil

  # -- running ------------------------------------------------------------------------------------

  @doc "Start the listeners: `{:ok, %{http: port, https: port}}` (the ports really bound)."
  def start(%__MODULE__{} = cfg) do
    log = cfg.log || fn _ -> :ok end
    cfg = %{cfg | log: log, conns: :atomics.new(1, [])}

    # (counts per address, when any site has a limit, and the bans; old
    # ones swept each minute)
    limits = if Enum.any?([cfg.rate_limit | Enum.map(cfg.sites, &Map.get(&1, :rate_limit))], &is_tuple/1), do: RateLimit.new()
    bans = if cfg.ban_after > 0, do: Bans.new()
    if limits || bans, do: spawn_link(fn -> sweep(limits, bans, cfg.ban_for) end)
    cfg = %{cfg | limits: limits, bans: bans}

    with {:ok, http} <- listen_tcp(cfg.port),
         {:ok, tls} <- if(cfg.tls_port, do: listen_tls(cfg), else: {:ok, nil}) do
      {:ok, http_port} = :inet.port(http)
      https_port = if tls, do: elem(elem(:ssl.sockname(tls), 1), 1)
      cfg = %{cfg | port: http_port, tls_port: https_port}
      spawn_link(fn -> accept(:gen_tcp, http, cfg, false) end)
      if tls, do: spawn_link(fn -> accept(:ssl, tls, cfg, true) end)
      {:ok, %{http: http_port, https: https_port}}
    end
  end

  defp sweep(limits, bans, ban_for) do
    Process.sleep(60_000)
    if limits, do: RateLimit.sweep(limits)
    if bans, do: Bans.sweep(bans, ban_for)
    sweep(limits, bans, ban_for)
  end

  # The longest request target or header line taken, and the most header
  # bytes in all (beyond: 414, 431). The sockets take lines up to
  # @max_head, so that a longer one is still read and answered (Erlang's
  # default closed the connection, with no answer, at 9 KiB; over TLS a
  # line beyond the socket's limit closes it still).
  @max_line 65_536
  @max_head 262_144
  # (each read of a body: a client sending nothing for this long is dropped)
  @body_time 30_000

  defp listen_tcp(port) do
    :gen_tcp.listen(port, [:binary, active: false, packet: :raw, reuseaddr: true, exit_on_close: false, backlog: 128, packet_size: @max_head])
  end

  defp listen_tls(cfg) do
    default = cfg.cert && cfg.key && [certfile: String.to_charlist(cfg.cert), keyfile: String.to_charlist(cfg.key)]

    sni = fn host ->
      case cert_for(cfg, to_string(host)) do
        {c, k} -> [certfile: String.to_charlist(c), keyfile: String.to_charlist(k)]
        nil -> default || :undefined
      end
    end

    # Without a default certificate a client that sends no name (an IP
    # address), or one no certificate has, gets the first certificate
    # kept. With none kept at all, TLS couldn't start (the client sees
    # only "illegal parameter"): one is made from the local CA, for this
    # machine (localhost, its name, 127.0.0.1, ::1).
    fallback =
      default ||
        case Certs.list() do
          [c | _] -> cert_opts(c.name)
          [] -> local_cert(cfg)
        end

    :ssl.listen(cfg.tls_port, [:binary, active: false, packet: :raw, packet_size: @max_head, reuseaddr: true, versions: [:"tlsv1.3", :"tlsv1.2"],
      alpn_preferred_protocols: ["http/1.1"], sni_fun: sni] ++ Lepton.PostQuantum.tls_opts() ++ fallback)
  end

  defp cert_opts(name), do: [certfile: String.to_charlist(Path.join(Certs.dir(), name <> ".crt")), keyfile: String.to_charlist(Path.join(Certs.dir(), name <> ".key"))]

  @doc false
  def local_cert(cfg) do
    hosts = Enum.uniq(["localhost", Lepton.Sys.hostname(), "127.0.0.1", "::1"])

    {:ok, name} = Certs.local(hosts, "localhost")
    cfg.log.("httpd: no certificate kept: made one from Lepton's local CA for #{Enum.join(hosts, ", ")} " <>
      "(cert list; for a domain: cert letsencrypt DOMAIN, or cert local DOMAIN)")
    cert_opts(name)
  rescue
    e ->
      cfg.log.("httpd: no certificate kept, and none could be made: #{Exception.message(e)}")
      []
  end

  defp cert_for(cfg, host) do
    case site(cfg, host) do
      %{cert: c, key: k} when is_binary(c) and is_binary(k) -> {c, k}
      _ -> Certs.lookup(host)
    end
  end

  @doc "Run until told to stop (the `httpd` command). Returns 0."
  def run(cfg) do
    Process.flag(:trap_exit, true)

    case start(cfg) do
      {:ok, ports} ->
        cfg.log.("httpd: http on port #{ports.http}" <> if(ports.https, do: ", https on port #{ports.https}", else: ""))
        for s <- cfg.sites, do: cfg.log.("httpd: #{s.host} -> #{if s[:redirect], do: "301 " <> s.redirect, else: s.proxy || s.root}" <> limit_note(cfg, s))
    if cfg.ban_after > 0, do: cfg.log.("httpd: an address is banned for #{Bans.describe(cfg.ban_for)} after #{cfg.ban_after} failed requests in a row (ban_after, ban_for)")
        send(self(), :renew)
        wait(cfg)

      {:error, reason} ->
        cfg.log.("httpd: cannot listen: #{inspect(reason)}")
        1
    end
  end

  defp limit_note(cfg, site) do
    case site_limit(cfg, site) do
      {_, _} = limit -> " (at most #{RateLimit.describe(limit)} per address)"
      _ -> ""
    end
  end

  # Let's Encrypt's certificates last 90 days: twice a day, those within
  # 30 days of expiry are renewed (httpd answers the challenge), and TLS
  # picks up the new files.
  @renew_every 12 * 3600 * 1000

  defp wait(cfg) do
    receive do
      {:signal, s} when s in [:term, :int] -> 0
      {:EXIT, _, reason} -> cfg.log.("httpd: stopped: #{inspect(reason)}"); 1
      :renew ->
        me = self()
        spawn(fn -> send(me, {:renewed, Certs.renew(30)}) end)
        Process.send_after(self(), :renew, @renew_every)
        wait(cfg)

      {:renewed, results} ->
        for {name, r} <- results, do: cfg.log.("httpd: certificate #{name}: " <> if(match?({:ok, _}, r), do: "renewed", else: "not renewed: #{elem(r, 1)}"))
        if results != [], do: :ssl.clear_pem_cache()
        wait(cfg)

      _ ->
        wait(cfg)
    end
  end

  defp accept(mod, listen, cfg, tls?) do
    result = if mod == :ssl, do: :ssl.transport_accept(listen), else: :gen_tcp.accept(listen)

    case result do
      {:ok, sock} ->
        if :atomics.add_get(cfg.conns, 1, 1) > cfg.max_connections do
          # (too many at once: slow clients holding them, say)
          :atomics.sub(cfg.conns, 1, 1)
          if mod == :gen_tcp, do: :gen_tcp.send(sock, "HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
          mod.close(sock)
        else
          pid =
            spawn(fn ->
              try do
                receive do: (:go -> connection({mod, sock}, cfg, tls?))
              after
                :atomics.sub(cfg.conns, 1, 1)
              end
            end)

          mod.controlling_process(sock, pid)
          send(pid, :go)
        end

        accept(mod, listen, cfg, tls?)

      {:error, :closed} ->
        :ok

      {:error, _} ->
        accept(mod, listen, cfg, tls?)
    end
  end

  # -- one connection ------------------------------------------------------------------------------

  defp connection({:ssl, sock}, cfg, true) do
    case :ssl.handshake(sock, 15_000) do
      {:ok, sock} -> requests({:ssl, sock}, cfg, true)
      _ -> :ssl.close(sock)
    end
  end

  defp connection(conn, cfg, tls?), do: requests(conn, cfg, tls?)

  defp requests(conn, cfg, tls?) do
    case read_request(conn, cfg) do
      {:ok, req} ->
        case handle(conn, req, cfg, tls?) do
          :keep_alive -> requests(conn, cfg, tls?)
          :close -> close(conn)
        end

      {:error, status} when is_integer(status) ->
        refuse(conn, cfg, status)

      _ ->
        close(conn)
    end
  end

  # A request too large (or not HTTP) answered, not just closed: what the
  # client sent still is read (a while), so that it gets the answer.
  defp refuse(conn, cfg, status) do
    why = %{408 => "the headers took over #{div(cfg.head_time, 1000)}s", 400 => "not an HTTP request", 414 => "request line over #{div(@max_line, 1024)} KiB", 431 => "a header line over #{div(@max_line, 1024)} KiB, or headers over #{div(@max_head, 1024)} KiB in all"}[status]
    body = "#{status} #{reason(status)}: #{why}\n"
    setopts(conn, packet: :raw)
    send_data(conn, [head(status, [{"Content-Type", "text/plain; charset=utf-8"}, {"Content-Length", to_string(byte_size(body))}, {"Connection", "close"}]), body])
    {ip, _} = peer(conn)
    cfg.log.("#{ip} - #{status} (#{why})")
    with {mod, sock} <- conn, {:ok, {addr, _}} <- (if mod == :ssl, do: :ssl.peername(sock), else: :inet.peername(sock)), do: strike(cfg, addr, status)
    linger(conn)
    close(conn)
  end

  @doc """
  The request's path with each `%2F` (or `%2f`) in it a `/`: an escaped
  slash is a slash, for files and for an app behind httpd alike, so both
  (and the log, and bans) see one path. The query is kept as it came.
  """
  def slashes(target) do
    case String.split(target, "?", parts: 2) do
      [path, query] -> String.replace(path, ["%2F", "%2f"], "/") <> "?" <> query
      [path] -> String.replace(path, ["%2F", "%2f"], "/")
    end
  end

  defp linger(conn) do
    with {:gen_tcp, sock} <- conn, do: :gen_tcp.shutdown(sock, :write)
    setopts(conn, packet: :raw)
    drain(conn, System.monotonic_time(:millisecond) + 2000, 4_194_304)
  end

  defp drain(conn, deadline, left) do
    wait = deadline - System.monotonic_time(:millisecond)

    with true <- wait > 0 and left > 0, {:ok, data} <- recv(conn, 0, wait), do: drain(conn, deadline, left - byte_size(data))
  end

  defp read_request(conn, cfg) do
    setopts(conn, packet: :http_bin)

    case recv(conn, 0, 60_000) do
      {:ok, {:http_request, method, target, version}} ->
        # A path (of a full URL, its path only: the Host header picks the
        # site, as for any request), or * for OPTIONS; nothing else.
        path =
          case target do
            {:abs_path, "/" <> _ = p} -> slashes(p)
            {:absoluteURI, _, _, _, "/" <> _ = p} -> slashes(p)
            :* when method == :OPTIONS -> "*"
            _ -> nil
          end

        # (the headers, all of them, within head_time: a client sending them
        # a byte at a time doesn't hold the connection for long)
        with true <- path != nil || {:error, 400},
             true <- byte_size(path) <= @max_line || {:error, 414},
             {:ok, headers} <- read_headers(conn, [], 0, System.monotonic_time(:millisecond) + cfg.head_time) do
          setopts(conn, packet: :raw)
          map = Map.new(headers, fn {k, v} -> {String.downcase(k), v} end)
          {:ok, %{method: to_string(method), path: path, version: version, headers: headers, h: map}}
        end

      {:error, :emsgsize} -> {:error, 414}
      {:ok, {:http_error, _}} -> {:error, 400}
      _ -> :error
    end
  end

  defp read_headers(conn, acc, size, deadline) do
    case recv(conn, 0, max(deadline - System.monotonic_time(:millisecond), 0)) do
      {:ok, {:http_header, _, name, _, value}} ->
        name = to_string(name)
        line = byte_size(name) + byte_size(value) + 4
        if line > @max_line or size + line > @max_head, do: {:error, 431}, else: read_headers(conn, [{name, value} | acc], size + line, deadline)

      {:error, :timeout} -> {:error, 408}

      {:ok, :http_eoh} -> {:ok, Enum.reverse(acc)}
      {:error, :emsgsize} -> {:error, 431}
      {:ok, {:http_error, _}} -> {:error, 400}
      _ -> :error
    end
  end

  # The body's framing checked first: one that two servers could read two
  # ways (Content-Length and chunked, or two lengths) is how requests are
  # smuggled past a proxy.
  defp handle(conn, req, cfg, tls?) do
    case framing(req) do
      {:error, why} ->
        respond(conn, req, cfg, 400, [{"Connection", "close"}], "400 Bad Request: #{why}\n")
        :close

      body ->
        req = Map.put(req, :body, body)

        # A body nothing read (a file site's, an upload refused): the
        # connection closed after the answer (what the client still sends
        # read a while, so that it gets the answer), rather than the body
        # read as the next request.
        case route(conn, req, cfg, tls?) do
          :proxied -> :close
          other when body == :none -> other
          _ -> linger(conn); :close
        end
    end
  end

  @doc false
  # :none, {:length, n}, :chunked, or {:error, why}.
  def framing(req) do
    values = fn name -> for {k, v} <- req.headers, String.downcase(k) == name, part <- String.split(v, ","), do: part |> String.trim() |> String.downcase() end
    te = values.("transfer-encoding")
    cl = values.("content-length")

    cond do
      te != [] and List.last(te) == "chunked" and Enum.count(te, &(&1 == "chunked")) == 1 -> :chunked
      te != [] -> {:error, "Transfer-Encoding must end with chunked"}
      cl == [] -> :none
      length(Enum.uniq(cl)) > 1 -> {:error, "conflicting Content-Length"}
      not Regex.match?(~r/^\d{1,15}$/, hd(cl)) -> {:error, "bad Content-Length"}
      String.to_integer(hd(cl)) == 0 -> :none
      true -> {:length, String.to_integer(hd(cl))}
    end
  end

  defp route(conn, req, cfg, tls?) do
    host = (req.h["host"] || "") |> String.split(":") |> hd() |> String.downcase()
    site = site(cfg, host)

    banned = banned(conn, req, cfg)
    limited = !banned && rate_limited(conn, req, cfg, site)

    cond do
      String.starts_with?(req.path, "/.well-known/acme-challenge/") and challenge(conn, req, cfg) ->
        :close

      banned ->
        respond(conn, req, cfg, 403, [{"Retry-After", to_string(banned)}],
                "403 Forbidden: too many failed requests from your address; try again in #{banned}s\n")
        keep(req)

      limited ->
        {seconds, limit} = limited
        respond(conn, req, cfg, 429, [{"Retry-After", to_string(seconds)}, {"Content-Type", "text/plain"}],
                "429 Too Many Requests: over #{RateLimit.describe(limit)} from your address; try again in #{seconds}s\n")
        keep(req)

      # (a site that sends visitors elsewhere, as www. to the name without
      # it: straight there, before HTTP is sent to HTTPS, in one step; not
      # a failed request, nor a success, for bans)
      site && site[:redirect] ->
        path = if String.starts_with?(req.path, "/"), do: req.path, else: "/"
        respond(conn, req, cfg, 301, [{"Location", site.redirect <> path}], "", false)
        keep(req)

      cfg.redirect_https and not tls? and cfg.tls_port != nil and forwarded(conn, req)[:proto] != "https" ->
        port = if cfg.tls_port == 443, do: "", else: ":#{cfg.tls_port}"
        respond(conn, req, cfg, 301, [{"Location", "https://#{host}#{port}#{req.path}"}], "")
        :close

      site == nil ->
        respond(conn, req, cfg, 404, [], "no site for #{host}\n")
        :close

      site.proxy ->
        proxy(conn, req, site, cfg, tls?)
        :proxied

      site.root ->
        static(conn, req, site.root, cfg)

      true ->
        respond(conn, req, cfg, 404, [], "")
        :close
    end
  end

  # The site's limit, else httpd's (a site's :off exempts it).
  defp site_limit(cfg, site) do
    case site && Map.get(site, :rate_limit) do
      nil -> cfg.rate_limit
      :off -> nil
      limit -> limit
    end
  end

  # Over the limit: {seconds to wait, the limit}; else nil. Let's
  # Encrypt's challenges aren't counted. A site with its own limit counts
  # on its own; the others share httpd's.
  defp rate_limited(conn, req, cfg, site) do
    limit = site_limit(cfg, site)

    if limit && cfg.limits && not String.starts_with?(req.path, "/.well-known/acme-challenge/") do
      scope = if site && is_tuple(Map.get(site, :rate_limit)), do: site.host, else: :all

      now = System.system_time(:millisecond)

      case RateLimit.hit(cfg.limits, {scope, address_key(conn_client(conn, req))}, limit, now, cfg.rate_limit_max) do
        :ok -> nil
        {:limited, seconds} -> {seconds, limit}

        # (the table full, of addresses seen within its windows: new ones
        # let through uncounted; said once a minute)
        :full ->
          if RateLimit.once(cfg.limits, :full_said_at, now, 60_000),
            do: cfg.log.("httpd: rate limits: #{cfg.rate_limit_max} counts kept (rate_limit_max); new addresses not counted until old ones are swept")

          nil
      end
    end
  end

  # Seconds the client's ban has left, or nil.
  defp banned(conn, req, cfg) do
    with bans when bans != nil <- cfg.bans,
         ip when ip != nil <- conn_client(conn, req),
         do: Bans.banned(bans, address_key(ip))
  end

  # A response counted against (or for) the client's address. Addresses
  # on this machine or a private network are never banned: one of them is
  # the proxy in front (cloudflared), which every visitor comes through.
  defp strike(cfg, ip, status, path \\ "") do
    if cfg.bans && ip && not private_ip?(ip) && not String.starts_with?(path, "/.well-known/acme-challenge/") do
      if Bans.count(cfg.bans, address_key(ip), status, cfg.ban_after, cfg.ban_for, cfg.rate_limit_max) == :banned,
        do: cfg.log.("httpd: banned #{:inet.ntoa(ip)} for #{Bans.describe(cfg.ban_for)} after #{cfg.ban_after} failed requests in a row (#{status} last)")
    end
  end

  # (IPv6: one /64 is one home, or one server, which has billions)
  defp address_key({a, b, c, d, _, _, _, _}), do: {a, b, c, d}
  defp address_key(ip), do: ip

  defp conn_client(conn, req) do
    peername = with {mod, sock} <- conn, do: if(mod == :ssl, do: :ssl.peername(sock), else: :inet.peername(sock))

    case peername do
      {:ok, {ip, _}} -> client_ip(ip, req.headers)
      _ -> nil
    end
  end

  @doc false
  # The client's address: the peer's, or, when the peer is a proxy on this
  # machine or a private network (cloudflared), the one it names: its
  # CF-Connecting-IP, else the last public address in X-Forwarded-For
  # (each proxy adds the one it saw at the end; those before are the
  # client's word).
  def client_ip(peer, headers) do
    if private_ip?(peer) do
      named = fn name -> for({k, v} <- headers, String.downcase(k) == name, part <- String.split(v, ","), do: String.trim(part)) end
      parse = fn text -> case :inet.parse_strict_address(String.to_charlist(text)) do {:ok, ip} -> ip; _ -> nil end end

      cf = Enum.find_value(named.("cf-connecting-ip"), parse)
      xff = named.("x-forwarded-for") |> Enum.reverse() |> Enum.map(parse) |> Enum.find(&(&1 && not private_ip?(&1)))
      cf || xff || peer
    else
      peer
    end
  end

  @doc false
  def site(cfg, host) do
    Enum.find(cfg.sites, &(String.downcase(&1.host) == host)) ||
      Enum.find(cfg.sites, &(String.starts_with?(&1.host, "*.") and String.ends_with?(host, String.trim_leading(&1.host, "*")))) ||
      Enum.find(cfg.sites, &(&1.host == "*"))
  end

  # Let's Encrypt's HTTP-01 challenge: the key authorization Lepton.Certs left.
  defp challenge(conn, req, cfg) do
    token = req.path |> String.split("/") |> List.last() |> String.split("?") |> hd()

    if Regex.match?(~r/^[A-Za-z0-9_-]+$/, token) do
      case File.read(Path.join(Certs.challenge_dir(), token)) do
        {:ok, body} -> respond(conn, req, cfg, 200, [{"Content-Type", "application/octet-stream"}], body); true
        _ -> false
      end
    else
      false
    end
  end

  # -- files ---------------------------------------------------------------------------------------

  defp static(conn, req, root, cfg) do
    path = req.path |> String.split("?") |> hd() |> URI.decode()
    parts = String.split(path, "/", trim: true)

    cond do
      req.method not in ["GET", "HEAD"] ->
        respond(conn, req, cfg, 405, [{"Allow", "GET, HEAD"}], "")
        :close

      # (a NUL: no file's name; %zz stays as it is, a name like any other)
      String.contains?(path, <<0>>) ->
        respond(conn, req, cfg, 400, [{"Content-Type", "text/plain"}], "bad path\n")
        :close

      ".." in parts ->
        respond(conn, req, cfg, 403, [], "")
        :close

      # Hidden files and folders (.git, .env, .htpasswd) aren't served,
      # but for /.well-known/ (security.txt, and the like).
      hidden?(parts) ->
        respond(conn, req, cfg, 404, [{"Content-Type", "text/plain"}], "not found\n")
        keep(req)

      true ->
        full = Path.join([root | parts])
        slash? = String.ends_with?(path, "/")
        # (/sub/page/ is sub/page.html, when there's no sub/page/index.html)
        page = parts != [] && Path.join([root | Enum.drop(parts, -1)] ++ [List.last(parts) <> ".html"])

        file =
          cond do
            File.dir?(full) and not slash? -> :redirect
            File.regular?(Path.join(full, "index.html")) -> Path.join(full, "index.html")
            File.regular?(full) and not slash? -> full
            page && File.regular?(page) && slash? -> page
            page && File.regular?(page) -> :redirect
            true -> nil
          end

        cond do
          file == :redirect ->
            respond(conn, req, cfg, 301, [{"Location", local_url(parts, req.path)}], "")
            keep(req)

          file == nil ->
            respond(conn, req, cfg, 404, [{"Content-Type", "text/plain"}], "not found\n")
            keep(req)

          servable?(file, root, cfg) ->
            send_file(conn, req, file, cfg)

          true ->
            respond(conn, req, cfg, 403, [{"Content-Type", "text/plain"}], "forbidden\n")
            keep(req)
        end
    end
  end

  @doc false
  # The address a redirect to a folder's slash names: built from the
  # path's parts, each escaped again, so it is always a path on this site
  # (//other/ would be another host's) and never a header's line break;
  # the query kept.
  def local_url(parts, target) do
    query = case String.split(target, "?", parts: 2) do [_, q] -> "?" <> URI.encode(q, &(&1 > 32 and &1 < 127)); _ -> "" end
    "/" <> Enum.map_join(parts, "/", &URI.encode(&1, fn c -> URI.char_unreserved?(c) or c in ~c"!$&'()*+,;=:@" end)) <> "/" <> query
  end

  @doc false
  def hidden?(["." <> _ = first | rest]), do: not (first == ".well-known" and not hidden?(rest))
  def hidden?([_ | rest]), do: hidden?(rest)
  def hidden?([]), do: false

  @doc """
  May `file` be served from the site whose folder is `root`? Only if,
  its links followed, it is inside that folder (a link out of it, to
  `/etc` say, isn't followed), and the account that started the server
  may read it (`cfg.reader`; `Lepton.Users.check_read/2`: never the
  password hashes but for root).
  """
  def servable?(file, root, cfg) do
    real = real_path(file)
    top = real_path(root)
    inside = real != nil and top != nil and (real == top or String.starts_with?(real, String.trim_trailing(top, "/") <> "/"))
    inside and Lepton.Users.check_read(cfg.reader, real) == :ok
  end

  @doc "`path` with every symbolic link in it followed (nil for a loop)."
  def real_path(path), do: real(Path.split(Path.expand(path)), "/", 0)

  defp real(_parts, _acc, 40), do: nil
  defp real([], acc, _n), do: acc
  defp real(["/" | rest], _acc, n), do: real(rest, "/", n)

  defp real([part | rest], acc, n) do
    p = Path.join(acc, part)

    case File.read_link(p) do
      {:ok, target} -> real(Path.split(Path.expand(target, acc)) ++ rest, "/", n + 1)
      _ -> real(rest, p, n)
    end
  end

  @doc "A file's MIME type, by its extension (`application/octet-stream` when unknown)."
  def content_type(file), do: Map.get(@types, String.downcase(Path.extname(file)), "application/octet-stream")

  defp send_file(conn, req, file, cfg) do
    %{size: size, mtime: mtime} = File.stat!(file, time: :posix)
    type = content_type(file)
    modified = mtime |> DateTime.from_unix!() |> Calendar.strftime("%a, %d %b %Y %H:%M:%S GMT")
    headers = [{"Content-Type", type}, {"Content-Length", to_string(size)}, {"Last-Modified", modified}]
    send_data(conn, head(200, headers ++ connection_header(req)))
    log(cfg, conn, req, 200)

    if req.method == "GET" do
      {:ok, f} = :file.open(file, [:read, :raw, :binary])

      try do
        copy_file(conn, f)
      after
        :file.close(f)
      end
    end

    keep(req)
  end

  defp copy_file(conn, f) do
    case :file.read(f, 65_536) do
      {:ok, data} -> send_data(conn, data); copy_file(conn, f)
      _ -> :ok
    end
  end

  defp keep(req) do
    close? = String.downcase(req.h["connection"] || "") == "close" or req.version == {1, 0}
    if close?, do: :close, else: :keep_alive
  end

  defp connection_header(req), do: if(keep(req) == :close, do: [{"Connection", "close"}], else: [])

  # -- the proxy ---------------------------------------------------------------------------------------

  @hop ~w(connection keep-alive proxy-connection te trailer upgrade proxy-authorization)

  defp proxy(conn, req, site, cfg, tls?) do
    case req.body do
      {:length, n} when cfg.max_body != nil and n > cfg.max_body -> too_large(conn, req, cfg)
      _ -> proxy_to(conn, req, site, cfg, tls?)
    end
  end

  defp too_large(conn, req, cfg) do
    respond(conn, req, cfg, 413, [{"Connection", "close"}], "413 Content Too Large: over #{cfg.max_body} bytes\n")
  end

  defp proxy_to(conn, req, site, cfg, tls?) do
    uri = URI.parse(site.proxy)
    websocket? = String.downcase(req.h["upgrade"] || "") == "websocket"

    case :gen_tcp.connect(String.to_charlist(uri.host), uri.port || 80, [:binary, active: false, packet: :raw, exit_on_close: false], 10_000) do
      {:ok, up} ->
        {client_ip, _} = peer(conn)
        trusted? = trusted_peer?(conn)
        {kept, forwarded_for} = client_headers(req.headers, client_ip, trusted?, req.body == :chunked)
        # (what a proxy in front said, as a Cloudflare Tunnel's https: else this connection)
        fwd = forwarded(conn, req)
        proto = fwd[:proto] || if(tls?, do: "https", else: "http")
        port = fwd[:port] || if(fwd[:proto], do: if(proto == "https", do: 443, else: 80), else: if(tls?, do: cfg.tls_port, else: cfg.port))

        extra =
          [{"X-Forwarded-For", forwarded_for}, {"X-Forwarded-Proto", proto},
           {"X-Forwarded-Host", fwd[:host] || req.h["host"] || ""}, {"X-Forwarded-Port", to_string(port)}] ++
            if(websocket?, do: [{"Connection", "Upgrade"}, {"Upgrade", req.h["upgrade"]}], else: [{"Connection", "close"}])

        prefix = if uri.path in [nil, "", "/"], do: "", else: String.trim_trailing(uri.path, "/")
        :gen_tcp.send(up, ["#{req.method} #{prefix}#{req.path} HTTP/1.1\r\n", Enum.map(kept ++ extra, fn {k, v} -> "#{k}: #{v}\r\n" end), "\r\n"])

        # The request's body, as it came (length or chunks).
        sent =
          case req.body do
            :chunked -> relay_chunks(conn, up, cfg.max_body)
            {:length, n} -> relay_bytes(conn, up, n)
            :none -> :ok
          end

        case sent do
          :ok -> answer(conn, req, cfg, up)
          {:error, :too_large} -> :gen_tcp.close(up); too_large(conn, req, cfg)
          {:error, :bad_chunk} -> :gen_tcp.close(up); respond(conn, req, cfg, 400, [{"Connection", "close"}], "400 Bad Request: bad chunk\n")
          _ -> :gen_tcp.close(up)
        end

      {:error, reason} ->
        respond(conn, req, cfg, 502, [{"Content-Type", "text/plain"}], "the app at #{site.proxy} isn't answering (#{:inet.format_error(reason)})\n")
    end
  end

  # The app's answer, passed back.
  defp answer(conn, req, cfg, up) do
    case read_head(up, "") do
      {:ok, head, rest} ->
        status = head |> String.split(" ", parts: 3) |> Enum.at(1, "502") |> String.to_integer()
        log(cfg, conn, req, status)

        if status == 101 do
          send_data(conn, [head, rest])
          splice(conn, {:gen_tcp, up})
        else
          # One request per upstream connection: tell the client so too.
          send_data(conn, [close_head(head), rest])
          copy_until_closed({:gen_tcp, up}, conn)
          :gen_tcp.close(up)
        end

      :error ->
        :gen_tcp.close(up)
        respond(conn, req, cfg, 502, [{"Content-Type", "text/plain"}], "the app didn't answer\n")
    end
  end

  # A response head with `Connection: close` in place of whatever was there.
  defp close_head(head) do
    [status | lines] = head |> String.trim_trailing("\r\n\r\n") |> String.split("\r\n")
    kept = Enum.reject(lines, &(String.downcase(&1) =~ ~r/^(connection|keep-alive):/))
    Enum.join([status | kept] ++ ["Connection: close", "", ""], "\r\n")
  end

  defp read_head(sock, acc) do
    case :binary.match(acc, "\r\n\r\n") do
      {i, 4} -> {:ok, binary_part(acc, 0, i + 4), binary_part(acc, i + 4, byte_size(acc) - i - 4)}
      :nomatch ->
        case :gen_tcp.recv(sock, 0, 60_000) do
          {:ok, data} when byte_size(acc) < 65_536 -> read_head(sock, acc <> data)
          _ -> :error
        end
    end
  end

  defp relay_bytes(_conn, _up, 0), do: :ok

  defp relay_bytes(conn, up, n) do
    case recv(conn, min(n, 65_536), @body_time) do
      {:ok, data} -> :gen_tcp.send(up, data); relay_bytes(conn, up, n - byte_size(data))
      _ -> :error
    end
  end

  # Chunks are passed on as they are (sizes and all), up to `max` bytes in all.
  defp relay_chunks(conn, up, max, total \\ 0) do
    setopts(conn, packet: :line)
    line = recv(conn, 0, @body_time)
    setopts(conn, packet: :raw)

    with {:ok, line} <- line,
         {:ok, size} <- chunk_size(line) do
      cond do
        size == 0 -> :gen_tcp.send(up, "0\r\n"); trailers(conn, up, 0, System.monotonic_time(:millisecond) + @body_time)
        max != nil and total + size > max -> {:error, :too_large}
        true ->
          :gen_tcp.send(up, Integer.to_string(size, 16) <> "\r\n")

          with :ok <- relay_bytes(conn, up, size),
               {:ok, "\r\n"} <- recv(conn, 2, @body_time) || :error do
            :gen_tcp.send(up, "\r\n")
            relay_chunks(conn, up, max, total + size)
          else
            {:ok, _} -> {:error, :bad_chunk}
            _ -> :error
          end
      end
    else
      {:error, :bad_chunk} -> {:error, :bad_chunk}
      _ -> :error
    end
  end

  @doc false
  # A chunk's size line, as RFC 9112 has it and nothing looser (no +, no
  # spaces, no bare LF, at most 16 hex digits): {:ok, size} or {:error,
  # :bad_chunk}. Its extensions are dropped: the app gets the size alone.
  def chunk_size(line) do
    case Regex.run(~r/\A([0-9A-Fa-f]{1,16})(;[\t\x20-\x7e]*)?\r\n\z/, line) do
      [_, hex | _] -> {:ok, String.to_integer(hex, 16)}
      _ -> {:error, :bad_chunk}
    end
  end

  # The trailer fields after the last chunk: name: value lines, within the
  # limits on headers (@max_head in all, @body_time), else a bad chunk.
  defp trailers(conn, up, size, deadline) do
    setopts(conn, packet: :line)
    got = recv(conn, 0, max(deadline - System.monotonic_time(:millisecond), 0))
    setopts(conn, packet: :raw)

    case got do
      {:ok, "\r\n"} ->
        :gen_tcp.send(up, "\r\n")
        :ok

      {:ok, line} ->
        cond do
          size + byte_size(line) > @max_head -> {:error, :bad_chunk}
          not Regex.match?(~r/\A[!#$%&'*+.^_`|~0-9A-Za-z-]+:[\t\x20-\x7e\x80-\xff]*\r\n\z/, line) -> {:error, :bad_chunk}
          true -> :gen_tcp.send(up, line); trailers(conn, up, size + byte_size(line), deadline)
        end

      _ ->
        :error
    end
  end

  defp copy_until_closed({mod, from}, to) do
    case mod.recv(from, 0, 300_000) do
      {:ok, data} -> send_data(to, data); copy_until_closed({mod, from}, to)
      _ -> :ok
    end
  end

  # Both ways, until either side closes (a WebSocket).
  defp splice({cmod, c} = client, {umod, u} = upstream) do
    me = self()
    other = spawn(fn -> receive do: (:go -> pump(upstream, client)); send(me, :done) end)
    umod.controlling_process(u, other)
    send(other, :go)
    pump(client, upstream)

    receive do
      :done -> :ok
    after
      5_000 -> Process.exit(other, :kill)
    end

    cmod.close(c)
    umod.close(u)
  end

  defp pump({fmod, f}, {tmod, t}) do
    case fmod.recv(f, 0, :infinity) do
      {:ok, data} ->
        case tmod.send(t, data) do
          :ok -> pump({fmod, f}, {tmod, t})
          _ -> :ok
        end

      _ ->
        tmod.close(t)
    end
  end

  # -- responses -----------------------------------------------------------------------------------

  @reasons %{101 => "Switching Protocols", 200 => "OK", 301 => "Moved Permanently", 400 => "Bad Request", 403 => "Forbidden", 404 => "Not Found",
             405 => "Method Not Allowed", 408 => "Request Timeout", 413 => "Content Too Large", 414 => "URI Too Long", 429 => "Too Many Requests", 431 => "Request Header Fields Too Large", 502 => "Bad Gateway", 503 => "Service Unavailable"}

  defp reason(status), do: @reasons[status] || ""

  defp head(status, headers) do
    ["HTTP/1.1 #{status} #{@reasons[status] || ""}\r\n", "Server: Lepton httpd\r\n", Enum.map(headers, fn {k, v} -> "#{k}: #{v}\r\n" end), "\r\n"]
  end

  # (count?: false: the answer counts neither for nor against the client's
  # address, for bans)
  defp respond(conn, req, cfg, status, headers, body, count? \\ true) do
    body = if req.method == "HEAD", do: "", else: body
    headers = if List.keymember?(headers, "Content-Type", 0), do: headers, else: [{"Content-Type", "text/plain; charset=utf-8"} | headers]
    send_data(conn, [head(status, headers ++ [{"Content-Length", to_string(byte_size(body))}] ++ connection_header(req)), body])
    log(cfg, conn, req, status, count?)
  end

  # (the client's address: a proxy's, cloudflared's, says whose request it is)
  defp log(cfg, conn, req, status, count? \\ true) do
    client = conn_client(conn, req)
    ip = case client do nil -> "-"; ip -> to_string(:inet.ntoa(ip)) end
    cfg.log.("#{ip} \"#{req.method} #{loggable(req.path)}\" #{status} #{req.h["host"] || "-"}")
    if count?, do: strike(cfg, client, status, req.path)
  end

  # Query parameters whose values are secrets (session and CSRF tokens,
  # OAuth codes, keys, passwords, signatures): logged as REDACTED.
  @secret_params ~w(code sig auth key pwd passwd x-amz-credential)
  @secret_suffixes ~r/(token|secret|password|signature|api[_-]?key|access[_-]?key|session[_-]?id|sessid)$/

  @doc false
  # A request target for the log: its secret parameters' values hidden.
  def loggable(target) do
    case String.split(target, "?", parts: 2) do
      [path, query] ->
        query =
          query
          |> String.split("&")
          |> Enum.map_join("&", fn param ->
            case String.split(param, "=", parts: 2) do
              [name, _value] -> if secret_param?(name), do: name <> "=REDACTED", else: param
              _ -> param
            end
          end)

        path <> "?" <> query

      _ ->
        target
    end
  end

  defp secret_param?(name) do
    name = name |> URI.decode_www_form() |> String.downcase() |> String.replace(~r/\[[^\]]*\]$/, "")
    name in @secret_params or Regex.match?(@secret_suffixes, name)
  rescue
    ArgumentError -> false
  end

  # A proxy's X-Forwarded-Proto, -Host and -Port, believed when it connects
  # from this machine or a private network (cloudflared in Docker, at
  # 172.17.0.1's side; nginx's real_ip does the same): %{proto:, host:,
  # port:} as far as given, or %{} (anyone else's are replaced).
  defp forwarded({mod, sock}, req) do
    peername = if mod == :ssl, do: :ssl.peername(sock), else: :inet.peername(sock)

    with {:ok, {ip, _}} <- peername,
         true <- private_ip?(ip),
         proto when proto in ["http", "https"] <- req.h["x-forwarded-proto"] |> to_string() |> String.split(",") |> hd() |> String.trim() |> String.downcase() do
      port = case Integer.parse(to_string(req.h["x-forwarded-port"])) do {n, ""} -> n; _ -> nil end
      %{proto: proto, host: req.h["x-forwarded-host"], port: port}
    else
      _ -> %{}
    end
  end

  # Headers that name the client or the proxy in front: an app takes them
  # at their word (a rate limit by CF-Connecting-IP), so they are passed
  # on from a proxy on this machine or a private network only.
  @client_ip ~w(forwarded x-real-ip true-client-ip cf-connecting-ip cf-connecting-ipv6 x-client-ip fastly-client-ip)

  @doc false
  # The request's headers for the app, and its X-Forwarded-For: a trusted
  # proxy's list with the peer added, else the peer alone. (With chunks,
  # any Content-Length goes: the app reads the body as httpd does.)
  def client_headers(headers, client_ip, trusted?, chunked?) do
    drop = if chunked?, do: ["content-length" | @hop], else: @hop
    drop = if trusted?, do: drop, else: drop ++ @client_ip

    kept = Enum.reject(headers, fn {k, _} -> k = String.downcase(k); k in drop or String.starts_with?(k, "x-forwarded-") end)
    before = if trusted?, do: for({k, v} <- headers, String.downcase(k) == "x-forwarded-for", do: v), else: []
    {kept, Enum.join(before ++ [client_ip], ", ")}
  end

  defp trusted_peer?({mod, sock}) do
    peername = if mod == :ssl, do: :ssl.peername(sock), else: :inet.peername(sock)
    match?({:ok, {ip, _}} when is_tuple(ip), peername) and private_ip?(elem(elem(peername, 1), 0))
  end

  @doc false
  def private_ip?({127, _, _, _}), do: true
  def private_ip?({10, _, _, _}), do: true
  def private_ip?({172, b, _, _}) when b in 16..31, do: true
  def private_ip?({192, 168, _, _}), do: true
  def private_ip?({0, 0, 0, 0, 0, 0, 0, 1}), do: true
  def private_ip?({0, 0, 0, 0, 0, 0xFFFF, ab, cd}), do: private_ip?({div(ab, 256), rem(ab, 256), div(cd, 256), rem(cd, 256)})
  def private_ip?({a, _, _, _, _, _, _, _}) when Bitwise.band(a, 0xFE00) == 0xFC00, do: true
  def private_ip?(_), do: false

  defp peer({mod, sock}) do
    peername = if mod == :ssl, do: :ssl.peername(sock), else: :inet.peername(sock)

    case peername do
      {:ok, {ip, port}} -> {to_string(:inet.ntoa(ip)), port}
      _ -> {"-", 0}
    end
  end

  defp recv({mod, s}, n, t), do: mod.recv(s, n, t)
  defp send_data({mod, s}, data), do: mod.send(s, data)
  defp setopts({:ssl, s}, o), do: :ssl.setopts(s, o)
  defp setopts({:gen_tcp, s}, o), do: :inet.setopts(s, o)
  defp close({mod, s}), do: mod.close(s)
end
