defmodule Lepton.HTTPDTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.{Certs, HTTPD}

  setup do
    state = tmp_dir("httpdstate")
    System.put_env("LEPTON_STATE_DIR", state)
    on_exit(fn -> System.delete_env("LEPTON_STATE_DIR") end)
    :ok
  end

  defp start(cfg) do
    {:ok, ports} = HTTPD.start(%{cfg | port: 0, tls_port: cfg.tls_port && 0})
    ports
  end

  # A request on a fresh connection: {status, headers (lower-case), body}.
  defp get(port, path, headers \\ [], opts \\ []) do
    {:ok, s} = connect(port, opts)
    send_(s, ["GET #{path} HTTP/1.1\r\n", Enum.map([{"Connection", "close"} | headers], fn {k, v} -> "#{k}: #{v}\r\n" end), "\r\n"])
    parse(read_all(s, ""))
  end

  defp connect(port, opts) do
    case opts[:tls] do
      nil -> :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
      tls -> :ssl.connect(~c"127.0.0.1", port, [:binary, active: false] ++ tls, 5000)
    end
  end

  defp send_(s, d) when elem(s, 0) == :sslsocket, do: :ssl.send(s, d)
  defp send_(s, d), do: :gen_tcp.send(s, d)

  defp read_all(s, acc) when elem(s, 0) == :sslsocket, do: (case :ssl.recv(s, 0, 5000) do {:ok, d} -> read_all(s, acc <> d); _ -> acc end)
  defp read_all(s, acc), do: (case :gen_tcp.recv(s, 0, 5000) do {:ok, d} -> read_all(s, acc <> d); _ -> acc end)

  defp parse(resp) do
    [head, body] = String.split(resp, "\r\n\r\n", parts: 2)
    [status | lines] = String.split(head, "\r\n")
    code = status |> String.split(" ") |> Enum.at(1) |> String.to_integer()
    {code, Map.new(lines, &(String.split(&1, ": ", parts: 2) |> then(fn [k, v] -> {String.downcase(k), v} end))), body}
  end

  # An app (as Phoenix behind a proxy): answers with what it was sent, and
  # turns a WebSocket upgrade into an echo.
  defp fake_app do
    {:ok, l} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(l)
    spawn_link(fn -> app_loop(l) end)
    "http://127.0.0.1:#{port}"
  end

  defp app_loop(l) do
    {:ok, c} = :gen_tcp.accept(l)
    pid = spawn(fn -> receive do: (:go -> app_conn(c)) end)
    :gen_tcp.controlling_process(c, pid)
    send(pid, :go)
    app_loop(l)
  end

  defp app_conn(c) do
    {head, rest} = read_head(c, "")
    [line | hs] = String.split(head, "\r\n", trim: true)
    h = Map.new(hs, &(String.split(&1, ": ", parts: 2) |> then(fn [k, v] -> {String.downcase(k), v} end)))

    if h["upgrade"] == "websocket" do
      :gen_tcp.send(c, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: x\r\n\r\n" <> rest)
      echo(c)
    else
      body = read_body(c, h, rest)
      seen = JSON.encode!(%{"line" => line, "headers" => h, "body" => body})
      :gen_tcp.send(c, "HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: #{byte_size(seen)}\r\nconnection: keep-alive\r\n\r\n" <> seen)
      :gen_tcp.close(c)
    end
  end

  defp echo(c) do
    case :gen_tcp.recv(c, 0) do
      {:ok, d} -> :gen_tcp.send(c, "echo:" <> d); echo(c)
      _ -> :ok
    end
  end

  defp read_head(c, acc) do
    case String.split(acc, "\r\n\r\n", parts: 2) do
      [h, rest] -> {h, rest}
      _ -> {:ok, d} = :gen_tcp.recv(c, 0, 5000); read_head(c, acc <> d)
    end
  end

  defp read_body(c, h, acc) do
    # (the last chunk, then trailers or none, then a blank line)
    last? = String.ends_with?(acc, "\r\n\r\n") and (String.starts_with?(acc, "0\r\n") or String.contains?(acc, "\r\n0\r\n"))

    cond do
      h["transfer-encoding"] == "chunked" -> if last?, do: dechunk(acc), else: read_body(c, h, acc <> more(c))
      len = h["content-length"] -> if byte_size(acc) >= String.to_integer(len), do: acc, else: read_body(c, h, acc <> more(c))
      true -> acc
    end
  end

  # (httpd gave up on the request: so does the app)
  defp more(c) do
    case :gen_tcp.recv(c, 0, 5000) do
      {:ok, d} -> d
      _ -> exit(:normal)
    end
  end

  defp dechunk(data) do
    [size, rest] = String.split(data, "\r\n", parts: 2)
    {n, _} = Integer.parse(size, 16)
    if n == 0, do: "", else: binary_part(rest, 0, n) <> dechunk(binary_part(rest, n + 2, byte_size(rest) - n - 2))
  end

  defp site(fields), do: Map.merge(%{host: "*", root: nil, proxy: nil, redirect: nil, cert: nil, key: nil}, Map.new(fields))

  # httpd runs in Lepton's VM, as root: files are served with the rights
  # of who started it, and links don't lead out of the folder.
  test "files: no links out of the folder; the starter's rights (never the password hashes); low ports need root" do
    root = tmp_dir("wwwlinks")
    outside = tmp_dir("wwwoutside")
    File.write!(Path.join(outside, "secret"), "no")
    File.write!(Path.join(root, "page.html"), "yes")
    File.ln_s!(Path.join(outside, "secret"), Path.join(root, "leak"))
    File.ln_s!(outside, Path.join(root, "dir"))
    File.ln_s!("page.html", Path.join(root, "alias.html"))
    %{http: port} = start(%HTTPD{sites: [site(root: root)]})
    assert {200, _, "yes"} = get(port, "/alias.html")
    assert {403, _, "forbidden\n"} = get(port, "/leak")
    assert {403, _, _} = get(port, "/dir/secret")

    # The state folder served: its shadow file only to root.
    state = System.get_env("LEPTON_STATE_DIR")
    File.write!(Path.join(state, "shadow"), "alice:$hash")
    File.write!(Path.join(state, "other"), "ok")
    %{http: as_alice} = start(%HTTPD{sites: [site(root: state)], reader: %Lepton.Ctx{user: "alice"}})
    assert {403, _, _} = get(as_alice, "/shadow")
    assert {200, _, "ok"} = get(as_alice, "/other")
    %{http: as_root} = start(%HTTPD{sites: [site(root: state)]})
    assert {200, _, "alice:$hash"} = get(as_root, "/shadow")

    assert HTTPD.real_path(Path.join(root, "dir/secret")) == HTTPD.real_path(Path.join(outside, "secret"))
    assert {out, 1} = sh("httpd -p 80 #{root} 2>&1", user: "alice")
    assert out =~ "port 80: ports below 1024 need root"
    assert {out, 1} = sh("httpd -p 8080 -s 443 #{root} 2>&1", user: "alice")
    assert out =~ "port 443:"
  end

  # /sub/page/ is sub/page.html (the address stays); hidden files aren't
  # served (a site's .git, .env); a path that's no file's name is 400.
  test "rate limits: per address (a trusted proxy's CF-Connecting-IP or X-Forwarded-For), per site, 429" do
    alias Lepton.HTTPD.RateLimit

    assert RateLimit.parse("120/m") == {120, 60_000} and RateLimit.parse("10 / second") == {10, 1000} and RateLimit.parse(30) == {30, 60_000}
    assert RateLimit.parse("1000/h") == {1000, 3_600_000} and RateLimit.parse("off") == :off and RateLimit.parse("40") == {40, 60_000}
    assert RateLimit.parse("0/m") == nil and RateLimit.parse("5/week") == nil and RateLimit.parse("lots") == nil

    # A sliding window: the last minute's count, weighed by how much of it is still in the window.
    t = RateLimit.new()
    for _ <- 1..3, do: assert(RateLimit.hit(t, :a, {3, 60_000}, 120_000) == :ok)
    assert RateLimit.hit(t, :a, {3, 60_000}, 150_000) == {:limited, 30}
    assert RateLimit.hit(t, :b, {3, 60_000}, 150_000) == :ok
    # (half the next minute gone: 4 x 1/2 + 1 = 3 is fine, a second one isn't)
    assert RateLimit.hit(t, :a, {3, 60_000}, 210_000) == :ok
    assert {:limited, _} = RateLimit.hit(t, :a, {3, 60_000}, 210_000)
    RateLimit.sweep(t, 300_000)
    assert :ets.tab2list(t) |> Enum.map(fn {{_, _, w}, _} -> w end) |> Enum.uniq() == [3]

    # The cap (rate_limit_max): full, a new address isn't counted (let
    # through); those already counted still are; old windows swept to make room.
    t = RateLimit.new()
    for k <- [:a, :b, :c], do: assert(RateLimit.hit(t, k, {1, 60_000}, 60_000, 3) == :ok)
    assert RateLimit.hit(t, :d, {1, 60_000}, 60_000, 3) == :full
    assert {:limited, _} = RateLimit.hit(t, :a, {1, 60_000}, 61_000, 3)
    assert RateLimit.hit(t, :d, {1, 60_000}, 61_500, 3) == :full
    # (two minutes on: the old counts swept at once, and :d counted)
    assert RateLimit.hit(t, :d, {1, 60_000}, 181_000, 3) == :ok
    assert :ets.info(t, :size) <= 3 + 1
    assert RateLimit.once(t, :said, 0, 60_000) and not RateLimit.once(t, :said, 59_999, 60_000) and RateLimit.once(t, :said, 60_000, 60_000)

    # Whose request: the peer's, or what a proxy on a private network says.
    assert HTTPD.client_ip({203, 0, 113, 5}, [{"CF-Connecting-IP", "1.2.3.4"}]) == {203, 0, 113, 5}
    assert HTTPD.client_ip({172, 17, 0, 2}, [{"CF-Connecting-IP", "1.2.3.4"}, {"X-Forwarded-For", "5.6.7.8"}]) == {1, 2, 3, 4}
    assert HTTPD.client_ip({127, 0, 0, 1}, [{"X-Forwarded-For", "9.9.9.9, 5.6.7.8, 10.0.0.3"}]) == {5, 6, 7, 8}
    assert HTTPD.client_ip({127, 0, 0, 1}, [{"X-Forwarded-For", "nonsense"}, {"CF-Connecting-IP", "also"}]) == {127, 0, 0, 1}
    assert HTTPD.client_ip({127, 0, 0, 1}, [{"CF-Connecting-IP", "2001:db8::1"}]) == {0x2001, 0xDB8, 0, 0, 0, 0, 0, 1}

    root = tmp_dir("wwwlimit")
    File.write!(Path.join(root, "index.html"), "ok")
    %{http: port} = start(%HTTPD{rate_limit: {2, 60_000}, sites: [site(host: "free.test", root: root, rate_limit: :off), site(host: "own.test", root: root, rate_limit: {1, 1000}), site(root: root)]})
    from = fn ip, host -> get(port, "/", [{"Host", host}, {"CF-Connecting-IP", ip}]) end

    assert {200, _, "ok"} = from.("198.51.100.1", "x.test")
    assert {200, _, "ok"} = from.("198.51.100.1", "x.test")
    assert {429, %{"retry-after" => after_}, body} = from.("198.51.100.1", "x.test")
    assert String.to_integer(after_) in 1..60 and body =~ "over 2 a minute from your address"
    # (someone else, behind the same proxy: their own count; a site with "off": none)
    assert {200, _, _} = from.("198.51.100.2", "x.test")
    for _ <- 1..4, do: assert({200, _, _} = from.("198.51.100.1", "free.test"))
    # (a site's own limit, counted on its own)
    assert {200, _, _} = from.("198.51.100.1", "own.test")
    assert {429, _, _} = from.("198.51.100.1", "own.test")

    # The config file, and what isn't a limit.
    conf = Path.join(tmp_dir("limitconf"), "httpd.toml")
    File.write!(conf, "rate_limit = \"300/m\"\nrate_limit_max = 5000\n[site.a]\nhost = \"a.test\"\nroot = \"/tmp\"\nrate_limit = \"off\"\n")
    assert {:ok, %HTTPD{rate_limit: {300, 60_000}, rate_limit_max: 5000, sites: [%{rate_limit: :off}]}} = HTTPD.config(conf)
    File.write!(conf, "rate_limit = \"lots\"\n")
    assert {:error, "rate_limit = \"lots\": " <> _} = HTTPD.config(conf)

    # Numbers as TOML writes them (1_000_000 was once read as 1: one
    # address counted, so neither limits nor bans worked past the first);
    # one that isn't a number is refused, not read by its first digits.
    File.write!(conf, "rate_limit_max = 1_000_000\nmax_connections = 2_048\nport = \"8081\"\nmax_body = 10_485_760\n")
    assert {:ok, %HTTPD{rate_limit_max: 1_000_000, max_connections: 2048, port: 8081, max_body: 10_485_760}} = HTTPD.config(conf)

    for {line, error} <- [{"rate_limit_max = 1__000", "rate_limit_max = \"1__000\": a whole number, at least 1"},
                          {"rate_limit_max = \"10k\"", "rate_limit_max = \"10k\": a whole number, at least 1"},
                          {"rate_limit_max = 0", "rate_limit_max = 0: a whole number, at least 1"},
                          {"port = 80.5", "port = 80.5: a whole number, at least 0"},
                          {"max_body = \"lots\"", "max_body = \"lots\": a size in bytes, or with K, M or G, as \"10M\""}] do
      File.write!(conf, line <> "\n")
      assert HTTPD.config(conf) == {:error, error}
    end
  end

  test "the log hides secret query parameters (tokens, keys, passwords, signatures)" do
    assert HTTPD.loggable("/live/longpoll?_csrf_token=abc&vsn=2.0.0&token=SFMyNTY.xyz") ==
             "/live/longpoll?_csrf_token=REDACTED&vsn=2.0.0&token=REDACTED"

    assert HTTPD.loggable("/cb?code=c&state=s&access_token=a&Client_Secret=b&api-key=k&apiKey=k&X-Amz-Signature=x&page=2&q") ==
             "/cb?code=REDACTED&state=s&access_token=REDACTED&Client_Secret=REDACTED&api-key=REDACTED&apiKey=REDACTED&X-Amz-Signature=REDACTED&page=2&q"

    assert HTTPD.loggable("/a%20b?password%5B0%5D=x&%zz=1&key=") == "/a%20b?password%5B0%5D=REDACTED&%zz=1&key=REDACTED"
    assert HTTPD.loggable("/plain") == "/plain"

    root = tmp_dir("wwwlogsecrets")
    File.write!(Path.join(root, "index.html"), "ok")
    {:ok, log} = Agent.start_link(fn -> [] end)
    %{http: port} = start(%HTTPD{sites: [site(root: root)], log: fn l -> Agent.update(log, &[l | &1]) end})
    assert {200, _, "ok"} = get(port, "/?token=s3cret&page=1", [{"Host", "x"}])
    lines = Agent.get(log, & &1)
    assert Enum.any?(lines, &(&1 =~ "\"GET /?token=REDACTED&page=1\" 200 x"))
    refute Enum.any?(lines, &(&1 =~ "s3cret"))
  end

  test "bans: failed requests in a row (301s, 4xx) ban an address for a while; a success wipes them out; private ones never" do
    alias Lepton.HTTPD.Bans

    root = tmp_dir("wwwbans")
    File.write!(Path.join(root, "index.html"), "ok")
    File.mkdir_p!(Path.join(root, "dir"))
    {:ok, log} = Agent.start_link(fn -> [] end)
    %{http: port} = start(%HTTPD{ban_after: 3, ban_for: 60_000, sites: [site(root: root)], log: fn l -> Agent.update(log, &[l | &1]) end})
    from = fn ip, path -> get(port, path, [{"Host", "x"}, {"CF-Connecting-IP", ip}]) end

    # two failures, then a page that works: the count starts again
    assert {404, _, _} = from.("198.51.100.50", "/.env")
    assert {301, _, _} = from.("198.51.100.50", "/dir")
    assert {200, _, "ok"} = from.("198.51.100.50", "/")
    assert {404, _, _} = from.("198.51.100.50", "/wp-login.php")
    assert {404, _, _} = from.("198.51.100.50", "/admin")
    assert {200, _, _} = from.("198.51.100.51", "/")
    # the third in a row: banned, even for pages that exist
    assert {404, _, _} = from.("198.51.100.50", "/phpmyadmin")
    assert {403, %{"retry-after" => s}, body} = from.("198.51.100.50", "/")
    assert String.to_integer(s) in 1..60 and body =~ "too many failed requests"
    assert Enum.any?(Agent.get(log, & &1), &(&1 =~ "httpd: banned 198.51.100.50 for 1m after 3 failed requests in a row (404 last)"))
    # someone else isn't; nor is this machine (a proxy every visitor comes through)
    assert {200, _, _} = from.("198.51.100.51", "/")
    for _ <- 1..5, do: assert({404, _, _} = get(port, "/nope", [{"Host", "x"}]))
    assert {200, _, _} = get(port, "/", [{"Host", "x"}])

    # The table: bans run out; 429 counts for nothing; idle strikes swept.
    t = Bans.new()
    assert Bans.count(t, :a, 404, 2, 1000, 10, 0) == :ok
    assert Bans.count(t, :a, 429, 2, 1000, 10, 1) == :ok
    assert Bans.count(t, :a, 403, 2, 1000, 10, 2) == :banned
    assert Bans.banned(t, :a, 500) == 1 and Bans.banned(t, :a, 1002) == nil
    assert Bans.count(t, :b, 404, 2, 1000, 1, 3) == :ok
    assert Bans.count(t, :c, 404, 2, 1000, 1, 3) == :ok and :ets.lookup(t, :c) == []
    Bans.sweep(t, 1000, 5000)
    assert :ets.tab2list(t) == []
    assert {Bans.duration("1h"), Bans.duration("30m"), Bans.duration(90), Bans.duration("2d"), Bans.duration("0"), Bans.duration("soon")} ==
             {3_600_000, 1_800_000, 90_000, 172_800_000, nil, nil}

    conf = Path.join(tmp_dir("banconf"), "httpd.toml")
    File.write!(conf, "ban_after = 10\nban_for = \"2h\"\n")
    assert {:ok, %HTTPD{ban_after: 10, ban_for: 7_200_000}} = HTTPD.config(conf)
    File.write!(conf, "ban_after = 0\n")
    assert {:ok, %HTTPD{ban_after: 0}} = HTTPD.config(conf)
    File.write!(conf, "")
    assert {:ok, %HTTPD{ban_after: 30, ban_for: 3_600_000}} = HTTPD.config(conf)
    File.write!(conf, "ban_for = \"soon\"\n")
    assert {:error, "ban_for = \"soon\": " <> _} = HTTPD.config(conf)
  end

  test "files: clean URLs, hidden files, bad paths" do
    root = tmp_dir("wwwclean")
    File.mkdir_p!(Path.join(root, "sub/both"))
    File.write!(Path.join(root, "sub/page.html"), "page")
    File.write!(Path.join(root, "sub/both.html"), "both page")
    File.mkdir_p!(Path.join(root, "sub/indexed"))
    File.write!(Path.join(root, "sub/indexed/index.html"), "indexed")
    File.write!(Path.join(root, "sub/indexed.html"), "not this")
    File.mkdir_p!(Path.join(root, ".git"))
    File.write!(Path.join(root, ".git/config"), "secret")
    File.write!(Path.join(root, ".env"), "SECRET=1")
    File.mkdir_p!(Path.join(root, ".well-known"))
    File.write!(Path.join(root, ".well-known/security.txt"), "Contact: x")
    %{http: port} = start(%HTTPD{sites: [site(root: root)]})

    assert {200, %{"content-type" => "text/html; charset=utf-8"}, "page"} = get(port, "/sub/page/")
    assert {301, %{"location" => "/sub/page/"}, _} = get(port, "/sub/page")
    assert {200, _, "page"} = get(port, "/sub/page.html")
    # (a folder without index.html, and a page by its name: the page)
    assert {200, _, "both page"} = get(port, "/sub/both/")
    assert {301, %{"location" => "/sub/both/"}, _} = get(port, "/sub/both")
    # (index.html first, as ever)
    assert {200, _, "indexed"} = get(port, "/sub/indexed/")
    assert {404, _, _} = get(port, "/sub/nothing/")
    assert {404, _, _} = get(port, "/sub/page.html/")

    for p <- ["/.git/config", "/.env", "/.git/", "/sub/../.env", "/%2egit/config", "/.well-known/.hidden"] do
      assert {code, _, body} = get(port, p)
      assert code in [403, 404] and not (body =~ "secret" or body =~ "SECRET"), p
    end

    assert {200, _, "Contact: x"} = get(port, "/.well-known/security.txt")
    # (an escaped slash is a slash: no way around the hidden files either)
    assert {200, _, "Contact: x"} = get(port, "/.well-known%2fsecurity.txt")
    assert {200, _, "page"} = get(port, "/sub%2Fpage/")
    assert {301, %{"location" => "/sub/page/"}, _} = get(port, "/sub%2fpage")
    for p <- ["/%2f.git%2fconfig", "/sub%2f..%2f.env", "/%2f%2eenv"] do
      assert {code, _, _} = get(port, p)
      assert code in [403, 404], p
    end
    assert HTTPD.slashes("/a%2Fb%2fc/?next=%2Fd%2f") == "/a/b/c/?next=%2Fd%2f"
    assert {404, _, _} = get(port, "/%zz")
    assert {400, _, _} = get(port, "/a%00b")
    assert HTTPD.hidden?([".well-known", "acme-challenge", "t"]) == false and HTTPD.hidden?(["a", ".b"])

    # Redirects stay on this site: //sub/page is /sub/page/, not the host
    # "sub"; the query kept; the parts escaped again (no line breaks).
    assert {301, %{"location" => "/sub/page/"}, _} = get(port, "//sub/page")
    assert {301, %{"location" => "/sub/page/?x=1&y=%20"}, _} = get(port, "/sub/page?x=1&y=%20")
    assert HTTPD.local_url(["a b", "c\r\nSet-Cookie: x"], "/a%20b/c") == "/a%20b/c%0D%0ASet-Cookie:%20x/"

    # The request target: a path (a full URL's path only), * for OPTIONS; else 400.
    raw = fn req ->
      {:ok, s} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
      :gen_tcp.send(s, req)
      read_all(s, "") |> String.split("\r\n") |> hd()
    end
    assert raw.("GET http://elsewhere.test/sub/page/ HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n") == "HTTP/1.1 200 OK"
    for target <- ["sub/page/", "mailto:x", "*"] do
      assert raw.("GET #{target} HTTP/1.1\r\nHost: x\r\n\r\n") == "HTTP/1.1 400 Bad Request", target
    end
  end

  test "files: pages, types, directories, keep-alive, HEAD, and nothing outside the root" do
    root = tmp_dir("www")
    File.mkdir_p!(Path.join(root, "docs"))
    File.write!(Path.join(root, "index.html"), "<h1>hi</h1>")
    File.write!(Path.join(root, "docs/app.js"), "x()")
    File.write!(Path.join(Path.dirname(root), "secret"), "no")
    %{http: port} = start(%HTTPD{sites: [site(root: root)]})

    assert {200, %{"content-type" => "text/html; charset=utf-8"}, "<h1>hi</h1>"} = get(port, "/")
    assert {200, %{"content-type" => "text/javascript"}, "x()"} = get(port, "/docs/app.js?v=1")
    assert {301, %{"location" => "/docs/"}, _} = get(port, "/docs")
    assert {404, _, _} = get(port, "/nope")
    assert {403, _, _} = get(port, "/../secret")

    # two requests on one connection
    {:ok, s} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
    :gen_tcp.send(s, "HEAD / HTTP/1.1\r\nHost: x\r\n\r\nGET /docs/app.js HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n")
    both = read_all(s, "")
    assert [_, second] = String.split(both, "HTTP/1.1 200 OK", trim: true) |> then(&if(length(&1) == 2, do: &1, else: [nil]))
    assert String.ends_with?(second, "x()")
  end

  test "an app behind it: X-Forwarded headers, request bodies (chunked too), and a WebSocket passed through" do
    app = fake_app()
    %{http: port} = start(%HTTPD{sites: [site(host: "myapp.test", proxy: app), site(host: "*", root: tmp_dir("other"))]})

    {200, _, body} = get(port, "/live?x=1", [{"Host", "myapp.test"}, {"X-Forwarded-For", "10.0.0.9"}])
    seen = JSON.decode!(body)
    assert seen["line"] == "GET /live?x=1 HTTP/1.1"
    # (an escaped slash reaches the app as a slash: it sees the path httpd judged; the query as it came)
    {200, _, body} = get(port, "/live%2fsocket%2Fx?next=%2Fhome", [{"Host", "myapp.test"}])
    assert JSON.decode!(body)["line"] == "GET /live/socket/x?next=%2Fhome HTTP/1.1"
    assert seen["headers"]["host"] == "myapp.test"
    assert seen["headers"]["x-forwarded-for"] == "10.0.0.9, 127.0.0.1"
    assert seen["headers"]["x-forwarded-proto"] == "http"
    assert seen["headers"]["x-forwarded-host"] == "myapp.test"
    assert seen["headers"]["x-forwarded-port"] == "#{port}"

    # Behind a proxy on this machine or the LAN (a Cloudflare Tunnel,
    # cloudflared in Docker): its https kept, or force_ssl redirects forever.
    {200, _, body} = get(port, "/", [{"Host", "myapp.test"}, {"X-Forwarded-Proto", "https"}, {"X-Forwarded-For", "203.0.113.5"}])
    fwd = JSON.decode!(body)["headers"]
    assert {fwd["x-forwarded-proto"], fwd["x-forwarded-port"], fwd["x-forwarded-host"]} == {"https", "443", "myapp.test"}
    assert HTTPD.private_ip?({172, 17, 0, 2}) and HTTPD.private_ip?({0, 0, 0, 0, 0, 0xFFFF, 0xC0A8, 0x0101}) and HTTPD.private_ip?({0xFD00, 0, 0, 0, 0, 0, 0, 1})
    refute HTTPD.private_ip?({203, 0, 113, 5}) or HTTPD.private_ip?({172, 32, 0, 1}) or HTTPD.private_ip?({0x2001, 0xDB8, 0, 0, 0, 0, 0, 1})

    # Headers naming the client (CF-Connecting-IP, X-Real-IP, ...): passed
    # on from a proxy on a private network only; anyone else's X-Forwarded-For
    # replaced by their own address.
    headers = [{"Host", "a"}, {"CF-Connecting-IP", "1.2.3.4"}, {"X-Real-IP", "1.2.3.4"}, {"X-Forwarded-For", "9.9.9.9"}, {"X-Forwarded-Proto", "https"}]
    assert HTTPD.client_headers(headers, "203.0.113.5", false, false) == {[{"Host", "a"}], "203.0.113.5"}
    assert HTTPD.client_headers(headers, "172.17.0.2", true, false) ==
             {[{"Host", "a"}, {"CF-Connecting-IP", "1.2.3.4"}, {"X-Real-IP", "1.2.3.4"}], "9.9.9.9, 172.17.0.2"}
    {200, _, body} = get(port, "/", [{"Host", "myapp.test"}, {"CF-Connecting-IP", "198.51.100.7"}])
    assert JSON.decode!(body)["headers"]["cf-connecting-ip"] == "198.51.100.7"
    %{http: redirecting} = start(%HTTPD{redirect_https: true, tls_port: 8443, sites: [site(proxy: app)]})
    assert {200, _, _} = get(redirecting, "/", [{"Host", "myapp.test"}, {"X-Forwarded-Proto", "https"}])
    assert {301, _, _} = get(redirecting, "/", [{"Host", "myapp.test"}])

    for {enc, payload} <- [{"Content-Length: 11", "hello=world"}, {"Transfer-Encoding: chunked", "5\r\nhello\r\n6\r\n=world\r\n0\r\n\r\n"}] do
      {:ok, s} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
      :gen_tcp.send(s, "POST /form HTTP/1.1\r\nHost: myapp.test\r\n#{enc}\r\n\r\n" <> payload)
      {200, h, body} = parse(read_all(s, ""))
      assert h["connection"] == "close"
      assert JSON.decode!(body)["body"] == "hello=world"
    end

    # the WebSocket: the upgrade, then bytes both ways
    {:ok, s} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
    :gen_tcp.send(s, "GET /live/websocket HTTP/1.1\r\nHost: myapp.test\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: k\r\nSec-WebSocket-Version: 13\r\n\r\n")
    {:ok, head} = :gen_tcp.recv(s, 0, 5000)
    assert head =~ "HTTP/1.1 101"
    for msg <- ["one", "two"] do
      :gen_tcp.send(s, msg)
      assert {:ok, "echo:" <> ^msg} = :gen_tcp.recv(s, 0, 5000)
    end

    :gen_tcp.close(s)

    # no app there
    %{http: dead} = start(%HTTPD{sites: [site(proxy: "http://127.0.0.1:1")]})
    assert {502, _, body} = get(dead, "/")
    assert body =~ "isn't answering"
  end

  test "HTTPS: the certificate for the name asked (SNI), from Lepton's local CA, and HTTP sent to HTTPS" do
    {:ok, "app.test"} = Certs.local(["app.test", "127.0.0.1"])
    {:ok, "other.test"} = Certs.self_signed(["other.test"])
    app = fake_app()
    %{http: http, https: https} = start(%HTTPD{redirect_https: true, tls_port: 0, sites: [site(proxy: app)]})
    {ca, _} = Certs.ca()

    tls = [verify: :verify_peer, cacerts: [ca], server_name_indication: ~c"app.test"]
    {200, _, body} = get(https, "/", [{"Host", "app.test"}], tls: tls)
    assert JSON.decode!(body)["headers"]["x-forwarded-proto"] == "https"

    {:ok, s} = :ssl.connect(~c"127.0.0.1", https, [verify: :verify_none, server_name_indication: ~c"other.test"], 5000)
    {:ok, der} = :ssl.peercert(s)
    assert Certs.info(der).subject == "other.test"
    :ssl.close(s)

    assert {301, %{"location" => location}, _} = get(http, "/a?b", [{"Host", "app.test"}])
    assert location == "https://app.test:#{https}/a?b"
  end

  # X25519MLKEM768, as Firefox and Chrome offer it, from Lepton's clients
  # too (curl, git, mail...: Lepton.Git.Remote.ssl_opts/1); a client or a
  # server without it gets X25519, as before.
  test "HTTPS key exchange is post-quantum (X25519MLKEM768), classical with a peer without it" do
    {:ok, "pq.test"} = Certs.self_signed(["pq.test"])
    %{https: https} = start(%HTTPD{tls_port: 0, sites: []})
    group = fn opts ->
      {:ok, s} = :ssl.connect(~c"127.0.0.1", https, [server_name_indication: ~c"pq.test"] ++ opts, 5000)
      {:ok, [selected_group: g]} = :ssl.connection_information(s, [:selected_group])
      :ssl.close(s)
      g
    end

    assert group.(Lepton.Git.Remote.ssl_opts(insecure: true)) == :x25519mlkem768
    assert group.(verify: :verify_none, supported_groups: [:x25519, :secp256r1]) == :x25519
    assert Lepton.PostQuantum.post_quantum?(:x25519mlkem768) and not Lepton.PostQuantum.post_quantum?(:x25519)

    {:ok, l} = :ssl.listen(0, [certfile: ~c"#{Path.join(Certs.dir(), "pq.test.crt")}", keyfile: ~c"#{Path.join(Certs.dir(), "pq.test.key")}",
      supported_groups: [:x25519], reuseaddr: true])
    {:ok, {_, port}} = :ssl.sockname(l)
    parent = self()
    spawn_link(fn -> {:ok, t} = :ssl.transport_accept(l); {:ok, s} = :ssl.handshake(t); send(parent, :done); Process.sleep(500); :ssl.close(s) end)
    {:ok, s} = :ssl.connect(~c"127.0.0.1", port, Lepton.Git.Remote.ssl_opts(insecure: true), 5000)
    assert {:ok, [selected_group: :x25519]} = :ssl.connection_information(s, [:selected_group])
    assert_receive :done, 5000
    :ssl.close(s)
    :ssl.close(l)
  end

  # `httpd -s 443` before any certificate is kept: one is made from the
  # local CA for this machine, so https://127.0.0.1 and localhost work
  # (Lepton's curl trusts the CA), where TLS used to fail ("illegal parameter").
  test "HTTPS with no certificate kept: one from the local CA, for localhost and 127.0.0.1" do
    assert Certs.list() == []
    {:ok, log} = Agent.start_link(fn -> [] end)
    %{https: https} = start(%HTTPD{tls_port: 0, sites: [], log: fn line -> Agent.update(log, &[line | &1]) end})
    assert Enum.any?(Agent.get(log, & &1), &(&1 =~ "made one from Lepton's local CA for localhost"))
    assert [%{name: "localhost", hosts: hosts}] = Certs.list()
    assert "127.0.0.1" in hosts and "::1" in hosts

    assert {_, 22} = sh("curl -s https://127.0.0.1:#{https}/nothing-here")
    assert {out, 22} = sh("curl -sI https://localhost:#{https}/nothing-here")
    assert out =~ "HTTP/1.1 404"
  end

  # Lines up to 64 KiB (big cookies, long query strings); beyond, an
  # answer, where the connection used to close at 9 KiB with none.
  test "large requests: 64 KiB lines taken; longer ones, too many headers and non-HTTP answered 414, 431, 400" do
    {:ok, "big.test"} = Certs.self_signed(["big.test"])
    root = tmp_dir("wwwbig")
    File.write!(Path.join(root, "index.html"), "ok")
    {:ok, log} = Agent.start_link(fn -> [] end)
    %{http: http, https: https} = start(%HTTPD{tls_port: 0, sites: [site(root: root)], log: fn l -> Agent.update(log, &[l | &1]) end})
    tls = [verify: :verify_none, server_name_indication: ~c"big.test"]
    raw = fn port, opts, req ->
      {:ok, s} = connect(port, opts)
      send_(s, req)
      read_all(s, "") |> String.split("\r\n") |> hd()
    end
    big = fn n -> String.duplicate("a", n) end

    for {port, opts} <- [{http, []}, {https, [tls: tls]}] do
      assert {200, _, "ok"} = get(port, "/?q=" <> big.(60_000), [{"Cookie", "c=" <> big.(60_000)}], opts)
      assert raw.(port, opts, "GET /?q=#{big.(70_000)} HTTP/1.1\r\nHost: x\r\n\r\n") == "HTTP/1.1 414 URI Too Long"
      assert raw.(port, opts, "GET / HTTP/1.1\r\nHost: x\r\nCookie: #{big.(70_000)}\r\n\r\n") == "HTTP/1.1 431 Request Header Fields Too Large"
      many = Enum.map_join(1..10, fn i -> "X-#{i}: #{big.(30_000)}\r\n" end)
      assert raw.(port, opts, "GET / HTTP/1.1\r\nHost: x\r\n#{many}\r\n") == "HTTP/1.1 431 Request Header Fields Too Large"
    end

    # (beyond what the socket takes, over HTTP: answered all the same)
    assert raw.(http, [], "GET / HTTP/1.1\r\nHost: x\r\nCookie: #{big.(300_000)}\r\n\r\n") == "HTTP/1.1 431 Request Header Fields Too Large"
    assert raw.(http, [], "\x16\x03\x01 not http at all\r\n\r\n") == "HTTP/1.1 400 Bad Request"
    assert Enum.any?(Agent.get(log, & &1), &(&1 =~ "414 (request line over 64 KiB)"))
  end

  # Bodies two servers could read two ways (how requests are smuggled past
  # a proxy), a limit on them, bodies nothing reads, slow and many clients.
  test "bodies and clients: framing checked, Content-Length dropped with chunks, -b's 413, unread bodies, 408, 503" do
    app = fake_app()
    root = tmp_dir("wwwbodies")
    File.write!(Path.join(root, "index.html"), "ok")
    %{http: port} = start(%HTTPD{sites: [site(host: "app.test", proxy: app), site(root: root)], max_body: 10})
    raw = fn req ->
      {:ok, s} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
      :gen_tcp.send(s, req)
      read_all(s, "")
    end
    status = fn resp -> resp |> String.split("\r\n") |> hd() end
    post = fn headers, body -> raw.("POST /f HTTP/1.1\r\nHost: app.test\r\n#{headers}\r\n" <> body) end

    # Chunks win, and the app never sees the Content-Length that disagrees.
    resp = post.("Content-Length: 3\r\nTransfer-Encoding: chunked\r\n", "5\r\nhello\r\n0\r\n\r\n")
    assert status.(resp) == "HTTP/1.1 200 OK"
    seen = resp |> String.split("\r\n\r\n", parts: 2) |> List.last() |> JSON.decode!()
    assert seen["body"] == "hello"
    refute Map.has_key?(seen["headers"], "content-length")

    # Framing two servers could read two ways: refused.
    assert post.("Content-Length: 5\r\nContent-Length: 6\r\n", "hello!") =~ "400 Bad Request: conflicting Content-Length"
    assert post.("Content-Length: 5, 6\r\n", "hello!") =~ "conflicting Content-Length"
    assert post.("Content-Length: +5\r\n", "hello") =~ "bad Content-Length"
    assert post.("Transfer-Encoding: gzip\r\n", "x") =~ "Transfer-Encoding must end with chunked"
    assert post.("Transfer-Encoding: chunked\r\n", "zz\r\nhello\r\n0\r\n\r\n") =~ "400 Bad Request: bad chunk"

    # Chunks as RFC 9112 has them, nothing looser: the app gets clean sizes
    # (extensions dropped) and trailers, within the limits on headers.
    for body <- ["+5\r\nhello\r\n0\r\n\r\n", " 5\r\nhello\r\n0\r\n\r\n", "5\nhello\r\n0\r\n\r\n", "5\r\nhelloXY0\r\n\r\n",
                 "00000000000000005\r\nhello\r\n0\r\n\r\n", "5\r\nhello\r\n0\r\nnot a field\r\n\r\n"] do
      assert post.("Transfer-Encoding: chunked\r\n", body) =~ "400 Bad Request: bad chunk", inspect(body)
    end
    resp = post.("Transfer-Encoding: chunked\r\n", "5;name=\"v\"\r\nhello\r\n0\r\nX-Sum: 1\r\n\r\n")
    assert status.(resp) == "HTTP/1.1 200 OK"
    assert (resp |> String.split("\r\n\r\n", parts: 2) |> List.last() |> JSON.decode!())["body"] == "hello"
    trailers = String.duplicate("X-Pad: #{String.duplicate("a", 1000)}\r\n", 300)
    assert post.("Transfer-Encoding: chunked\r\n", "5\r\nhello\r\n0\r\n" <> trailers <> "\r\n") =~ "400 Bad Request: bad chunk"
    assert HTTPD.chunk_size("1a;x\r\n") == {:ok, 26} and HTTPD.chunk_size("1a \r\n") == {:error, :bad_chunk}

    # The limit on bodies (-b, max_body): by length, before the app; by chunks, as they come.
    assert status.(post.("Content-Length: 5\r\n", "hello")) == "HTTP/1.1 200 OK"
    assert post.("Content-Length: 11\r\n", "hello world") =~ "413 Content Too Large"
    assert post.("Transfer-Encoding: chunked\r\n", "6\r\nhello \r\n5\r\nworld\r\n0\r\n\r\n") =~ "413 Content Too Large"

    # A file site: an upload refused (and answered); a GET's body never read as the next request.
    assert status.(raw.("POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 5\r\n\r\nhello")) == "HTTP/1.1 405 Method Not Allowed"
    resp = raw.("GET / HTTP/1.1\r\nHost: x\r\nContent-Length: 40\r\n\r\nGET /index.html HTTP/1.1\r\nHost: x\r\n\r\n")
    assert length(String.split(resp, "HTTP/1.1 200 OK")) == 2

    # Slow headers: 408 (head_time; 20 s by default). Too many at once: 503.
    %{http: slow} = start(%HTTPD{sites: [site(root: root)], head_time: 300, max_connections: 2})
    {:ok, s} = :gen_tcp.connect(~c"127.0.0.1", slow, [:binary, active: false])
    :gen_tcp.send(s, "GET / HTTP/1.1\r\nHost: x\r\n")
    Process.sleep(500)
    :gen_tcp.send(s, "X-Late: y\r\n\r\n")
    assert read_all(s, "") =~ "408 Request Timeout"
    # (another server, whose two connections outlast the third: on an emulated CPU, 300 ms may not)
    %{http: full} = start(%HTTPD{sites: [site(root: root)], head_time: 10_000, max_connections: 2})
    {:ok, a} = :gen_tcp.connect(~c"127.0.0.1", full, [:binary, active: false])
    {:ok, b} = :gen_tcp.connect(~c"127.0.0.1", full, [:binary, active: false])
    Process.sleep(500)
    {:ok, c} = :gen_tcp.connect(~c"127.0.0.1", full, [:binary, active: false])
    assert read_all(c, "") =~ "503 Service Unavailable"
    :gen_tcp.close(a)
    :gen_tcp.close(b)
    Process.sleep(100)
    assert {200, _, "ok"} = get(slow, "/")

    # The sizes -b and max_body take.
    assert {HTTPD.size("100M"), HTTPD.size("64k"), HTTPD.size("2GiB"), HTTPD.size(5), HTTPD.size("lots")} == {104_857_600, 65_536, 2_147_483_648, 5, nil}
    assert {out, 1} = sh("httpd -b lots 2>&1")
    assert out =~ "-b lots: a size"
    assert {out, 1} = sh("httpd -l lots 2>&1")
    assert out =~ "-l lots: requests per second, minute or hour"
  end

  # As browsers offer it (x25519mlkem768 first): ML-KEM needs OpenSSL 3.5,
  # in Lepton's runtime since 1.12.0. TLS 1.2 has no post-quantum groups.
  test "HTTPS key exchange is post-quantum: x25519mlkem768" do
    {:ok, "pq.test"} = Certs.self_signed(["pq.test"])
    %{https: https} = start(%HTTPD{tls_port: 0, sites: []})
    {:ok, s} = :ssl.connect(~c"127.0.0.1", https, [verify: :verify_none, server_name_indication: ~c"pq.test"], 5000)
    assert {:ok, info} = :ssl.connection_information(s, [:protocol, :selected_group])
    assert info[:protocol] == :"tlsv1.3"
    assert info[:selected_group] == :x25519mlkem768
    :ssl.close(s)
  end

  test "Let's Encrypt: the order, the HTTP-01 challenge (answered by httpd), the certificate, renewal" do
    %{http: port} = start(%HTTPD{sites: [site(root: tmp_dir("www2"))]})
    acme = Lepton.FakeACME.start(port)
    me = self()

    assert {:ok, "example.test"} = Certs.acme(["example.test", "www.example.test"], email: "a@example.test", directory: acme, log: &send(me, {:log, &1}))
    assert_received {:log, "answering the challenge for example.test"}
    [c] = Certs.list()
    assert c.hosts == ["example.test", "www.example.test"]
    assert c.issuer == "Fake ACME CA"
    assert Certs.lookup("www.example.test") == {Path.join(Certs.dir(), "example.test.crt"), Path.join(Certs.dir(), "example.test.key")}
    assert File.ls!(Certs.challenge_dir()) == []

    # not near expiry (397 days left): nothing to renew; asked to renew within 400 days: renewed
    assert Certs.renew(30) == []
    assert [{"example.test", {:ok, "example.test"}}] = Certs.renew(400)
  end

  test "Let's Encrypt by DNS-01 through Cloudflare: TXT records added and removed, a wildcard, the token, renewal" do
    cf = Lepton.FakeCloudflare.start()
    acme = Lepton.FakeACME.start(0, txt: &Lepton.FakeCloudflare.txt(cf.agent, &1))
    me = self()
    opts = [cloudflare_api: cf.api, dns_wait: fn name, _ -> send(me, {:waited, name}); :ok end]

    # The token: checked with Cloudflare, kept for root alone.
    assert {:error, "Cloudflare: Invalid API Token (1000)"} = Lepton.Certs.Cloudflare.save_token("wrong", opts)
    assert :ok = Lepton.Certs.Cloudflare.save_token("good-token\n", opts)
    assert File.read!(Lepton.Certs.Cloudflare.token_path()) == "good-token\n"
    assert %{mode: mode} = File.stat!(Lepton.Certs.Cloudflare.token_path())
    assert Bitwise.band(mode, 0o777) == 0o600

    # The name and its wildcard: two TXT records at one name, in the zone above it; gone after.
    assert {:ok, "example.test"} = Certs.acme(["example.test", "*.example.test"], [directory: acme, dns: "cloudflare", log: &send(me, {:log, &1})] ++ opts)
    assert_received {:log, "adding the TXT record _acme-challenge.example.test at Cloudflare"}
    assert_received {:waited, "_acme-challenge.example.test"}
    assert Lepton.FakeCloudflare.added(cf.agent) == 2
    assert Lepton.FakeCloudflare.records(cf.agent) == []
    [c] = Certs.list()
    assert c.hosts == ["example.test", "*.example.test"]
    assert Certs.lookup("app.example.test") == {Path.join(Certs.dir(), "example.test.crt"), Path.join(Certs.dir(), "example.test.key")}

    # Renewal the same way (kept with the certificate).
    assert JSON.decode!(File.read!(Path.join(Certs.dir(), "example.test.acme")))["dns"] == "cloudflare"
    assert [{"example.test", {:ok, "example.test"}}] = Certs.renew(400, opts)
    assert Lepton.FakeCloudflare.records(cf.agent) == []

    # A name in no zone the token can see; a wildcard without the DNS check.
    assert {:error, "no Cloudflare zone for _acme-challenge.other.test that the token can see"} = Certs.acme(["other.test"], [directory: acme, dns: "cloudflare"] ++ opts)
    assert {:error, "a wildcard name (*.) needs the DNS check: --dns cloudflare"} = Certs.acme(["*.example.test"], directory: acme)
    assert {_, 2} = sh("cert letsencrypt --dns")
  end

  test "cert: made, listed and removed by root; the CA for anyone" do
    assert {out, 0} = sh("cert local dev.test localhost")
    assert out =~ "dev.test.crt (from Lepton's local CA)"
    assert {_, 0} = sh("cert self-signed box.test")
    {out, 0} = sh("cert list")
    assert out =~ ~r/dev\.test\s+\d+ days\s+dev\.test localhost  \(Lepton local CA/
    assert out =~ "box.test"
    {out, 0} = sh("cert ca", user: "nobody")
    assert out =~ "-----BEGIN CERTIFICATE-----"
    assert {_, 1} = sh("cert local x.test", user: "nobody")
    assert {"", 0} = sh("cert rm box.test")
    assert {_, 1} = sh("cert rm box.test")
  end

  test "a site that redirects: www. to the name without it, the path and query kept, in one step from HTTP; never a ban" do
    root = tmp_dir("wwwredirect")
    File.write!(Path.join(root, "index.html"), "home")
    File.mkdir_p!(Certs.challenge_dir())
    File.write!(Path.join(Certs.challenge_dir(), "tok-www"), "tok-www.key")
    on_exit(fn -> File.rm(Path.join(Certs.challenge_dir(), "tok-www")) end)

    %{http: port} =
      start(%HTTPD{redirect_https: true, tls_port: 8443, ban_after: 2, ban_for: 60_000,
                   sites: [site(host: "www.quiz.test", redirect: "https://quiz.test"), site(host: "quiz.test", root: root)]})

    www = fn path, extra -> get(port, path, [{"Host", "www.quiz.test"} | extra]) end
    assert {301, %{"location" => "https://quiz.test/"}, ""} = www.("/", [])
    assert {301, %{"location" => "https://quiz.test/about?x=1&y=2"}, _} = www.("/about?x=1&y=2", [])
    # (over HTTPS too, as a proxy in front says: the same place)
    assert {301, %{"location" => "https://quiz.test/a/b/"}, _} = www.("/a/b/", [{"X-Forwarded-Proto", "https"}])
    # Let's Encrypt can still check the www name, for its certificate.
    assert {200, _, "tok-www.key"} = www.("/.well-known/acme-challenge/tok-www", [])
    # Redirects aren't failed requests: a visitor sent on many times isn't banned.
    for _ <- 1..5, do: assert({301, _, _} = www.("/", [{"CF-Connecting-IP", "198.51.100.60"}]))
    assert {301, %{"location" => "https://quiz.test/"}, _} = www.("/", [{"CF-Connecting-IP", "198.51.100.60"}])
    # The other site: as before (HTTP sent to HTTPS, keeping its name).
    assert {301, %{"location" => "https://quiz.test:" <> _}, _} = get(port, "/", [{"Host", "quiz.test"}])

    # In the config file: checked.
    conf = Path.join(tmp_dir("redirconf"), "httpd.toml")
    File.write!(conf, "[site.www]\nhost = \"www.quiz.test\"\nredirect = \"https://quiz.test/\"\n")
    assert {:ok, cfg} = HTTPD.config(conf)
    assert HTTPD.site(cfg, "www.quiz.test").redirect == "https://quiz.test"
    File.write!(conf, "[site.www]\nhost = \"www.quiz.test\"\nredirect = \"https://quiz.test/docs\"\n")
    assert {:ok, cfg} = HTTPD.config(conf)
    assert HTTPD.site(cfg, "www.quiz.test").redirect == "https://quiz.test/docs"

    for bad <- ["quiz.test", "ftp://quiz.test", "https://quiz.test/?a=1", "https://quiz.test/#top", "https://a b.test", "https://user@quiz.test"] do
      File.write!(conf, "[site.www]\nhost = \"www.quiz.test\"\nredirect = #{inspect(bad)}\n")
      assert {:error, "site.www.redirect = " <> _} = HTTPD.config(conf), bad
    end

    File.write!(conf, "[site.www]\nhost = \"www.quiz.test\"\nredirect = \"https://quiz.test\"\nroot = \"/srv/www\"\n")
    assert {:error, "site.www: redirect, root and proxy: one of them"} = HTTPD.config(conf)
  end

  test "the config file: sites by name" do
    dir = tmp_dir("httpdconf")
    conf = Path.join(dir, "httpd.toml")
    File.write!(conf, """
    port = 8081
    tls_port = 8444
    redirect_https = true

    [site.app]
    host = "app.test"
    proxy = "http://127.0.0.1:4000"

    [site.files]
    host = "*"
    root = "/srv/www"
    """)

    {:ok, cfg} = HTTPD.config(conf)
    assert %{port: 8081, tls_port: 8444, redirect_https: true} = cfg
    assert HTTPD.site(cfg, "app.test").proxy == "http://127.0.0.1:4000"
    assert HTTPD.site(cfg, "else.test").root == "/srv/www"
  end
end

defmodule Lepton.FakeACME do
  @moduledoc false
  # Just enough of an ACME server (RFC 8555) to issue a certificate: it
  # checks each request's signature and the HTTP-01 challenge (at httpd).

  def start(httpd_port, opts \\ []) do
    {:ok, l} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(l)
    base = "http://127.0.0.1:#{port}"
    ca_key = Lepton.Certs.generate_key()
    ca = Lepton.Certs.certificate(ca_key, "Fake ACME CA", [], nil, ca: true)
    {:ok, agent} = Agent.start(fn -> %{jwk: nil, orders: %{}} end)
    spawn(fn -> loop(l, %{base: base, httpd: httpd_port, ca: {ca, ca_key}, agent: agent, txt: opts[:txt]}) end)
    base <> "/directory"
  end

  defp loop(l, st) do
    case :gen_tcp.accept(l) do
      {:ok, c} -> handle(c, st); :gen_tcp.close(c); loop(l, st)
      _ -> :ok
    end
  end

  defp handle(c, st) do
    {:ok, data} = :gen_tcp.recv(c, 0, 5000)
    {head, body} = read(c, data)
    [method, path | _] = String.split(head, " ")
    b = st.base

    case {method, path} do
      {"GET", "/directory"} ->
        reply(c, 200, [], JSON.encode!(%{"newNonce" => b <> "/nonce", "newAccount" => b <> "/account", "newOrder" => b <> "/order"}))

      {"HEAD", "/nonce"} ->
        reply(c, 200, [], "")

      {"POST", p} ->
        payload = verify!(body, st)

        case p do
          "/account" -> reply(c, 201, [{"Location", b <> "/acct/1"}], "{}")
          "/order" ->
            domains = for %{"value" => v} <- payload["identifiers"], do: v
            Agent.update(st.agent, &put_in(&1.orders[1], %{domains: domains, cert: nil}))
            reply(c, 201, [{"Location", b <> "/order/1"}], JSON.encode!(%{"status" => "pending", "authorizations" => Enum.map(domains, &(b <> "/authz/" <> String.replace(&1, "*.", "wild-"))), "finalize" => b <> "/finalize/1"}))
          "/authz/" <> id ->
            # (a wildcard's identifier is the name under it, as Let's Encrypt has it)
            d = String.replace(id, "wild-", "")
            status = if Agent.get(st.agent, &Map.get(&1, {:valid, id})), do: "valid", else: "pending"
            http = %{"type" => "http-01", "token" => "tok" <> String.replace(d, ".", ""), "url" => b <> "/chall/" <> d}
            dns = %{"type" => "dns-01", "token" => "dtok" <> String.replace(id, ".", ""), "url" => b <> "/dchall/" <> id}
            reply(c, 200, [], JSON.encode!(%{"status" => status, "identifier" => %{"value" => d}, "wildcard" => d != id, "challenges" => if(String.starts_with?(id, "wild-"), do: [dns], else: [http, dns])}))
          "/dchall/" <> id ->
            # the TXT record at _acme-challenge.NAME, as Let's Encrypt looks it up
            d = String.replace(id, "wild-", "")
            jwk = Agent.get(st.agent, & &1.jwk)
            thumb = Base.url_encode64(:crypto.hash(:sha256, ~s({"crv":"P-256","kty":"EC","x":"#{jwk["x"]}","y":"#{jwk["y"]}"})), padding: false)
            want = Base.url_encode64(:crypto.hash(:sha256, "dtok" <> String.replace(id, ".", "") <> "." <> thumb), padding: false)
            if want in st.txt.("_acme-challenge." <> d), do: Agent.update(st.agent, &Map.put(&1, {:valid, id}, true))
            reply(c, 200, [], "{}")
          "/chall/" <> d ->
            # fetch the key authorization from httpd, as Let's Encrypt does
            token = "tok" <> String.replace(d, ".", "")
            {:ok, s} = :gen_tcp.connect(~c"127.0.0.1", st.httpd, [:binary, active: false])
            :gen_tcp.send(s, "GET /.well-known/acme-challenge/#{token} HTTP/1.1\r\nHost: #{d}\r\nConnection: close\r\n\r\n")
            got = recv_all(s, "") |> String.split("\r\n\r\n", parts: 2) |> List.last()
            jwk = Agent.get(st.agent, & &1.jwk)
            want = token <> "." <> Base.url_encode64(:crypto.hash(:sha256, ~s({"crv":"P-256","kty":"EC","x":"#{jwk["x"]}","y":"#{jwk["y"]}"})), padding: false)
            if got == want, do: Agent.update(st.agent, &Map.put(&1, {:valid, d}, true))
            reply(c, 200, [], "{}")
          "/finalize/1" ->
            csr = Base.url_decode64!(payload["csr"], padding: false)
            {:CertificationRequest, info, _, _} = :public_key.der_decode(:CertificationRequest, csr)
            {:CertificationRequestInfo, _, _, {:CertificationRequestInfo_subjectPKInfo, _, pub}, _} = info
            order = Agent.get(st.agent, & &1.orders[1])
            {ca, ca_key} = st.ca
            # a key with the request's public point, to reuse Certs.certificate
            subject = {:ECPrivateKey, 1, <<>>, {:namedCurve, {1, 2, 840, 10045, 3, 1, 7}}, pub, :asn1_NOVALUE}
            leaf = Lepton.Certs.certificate(subject, hd(order.domains), order.domains, {ca, ca_key})
            Agent.update(st.agent, &put_in(&1.orders[1].cert, Lepton.Certs.cert_pem(leaf)))
            reply(c, 200, [], JSON.encode!(%{"status" => "processing"}))
          "/order/1" ->
            reply(c, 200, [], JSON.encode!(%{"status" => "valid", "certificate" => b <> "/cert/1"}))
          "/cert/1" ->
            reply(c, 200, [], Agent.get(st.agent, & &1.orders[1].cert))
        end
    end
  end

  # The JWS's signature, by the account's key (sent with newAccount).
  defp verify!(body, st) do
    %{"protected" => p, "payload" => pl, "signature" => sig} = JSON.decode!(body)
    prot = JSON.decode!(Base.url_decode64!(p, padding: false))
    if prot["jwk"], do: Agent.update(st.agent, &%{&1 | jwk: prot["jwk"]})
    jwk = Agent.get(st.agent, & &1.jwk)
    <<r::256, s::256>> = Base.url_decode64!(sig, padding: false)
    der = :public_key.der_encode(:"ECDSA-Sig-Value", {:"ECDSA-Sig-Value", r, s})
    point = <<4>> <> Base.url_decode64!(jwk["x"], padding: false) <> Base.url_decode64!(jwk["y"], padding: false)
    true = :public_key.verify(p <> "." <> pl, :sha256, der, {{:ECPoint, point}, {:namedCurve, {1, 2, 840, 10045, 3, 1, 7}}})
    if pl == "", do: nil, else: JSON.decode!(Base.url_decode64!(pl, padding: false))
  end

  defp read(c, data) do
    case String.split(data, "\r\n\r\n", parts: 2) do
      [head, body] ->
        case Regex.run(~r/content-length: *(\d+)/i, head) do
          [_, n] -> if byte_size(body) < String.to_integer(n), do: read(c, data <> elem(:gen_tcp.recv(c, 0, 5000), 1)), else: {head, body}
          nil -> {head, body}
        end

      _ ->
        read(c, data <> elem(:gen_tcp.recv(c, 0, 5000), 1))
    end
  end

  defp recv_all(s, acc), do: (case :gen_tcp.recv(s, 0, 5000) do {:ok, d} -> recv_all(s, acc <> d); _ -> acc end)

  defp reply(c, code, headers, body) do
    hs = [{"Replay-Nonce", Base.url_encode64(:crypto.strong_rand_bytes(8), padding: false)}, {"Content-Length", "#{byte_size(body)}"}, {"Connection", "close"} | headers]
    :gen_tcp.send(c, ["HTTP/1.1 #{code} X\r\n", Enum.map(hs, fn {k, v} -> "#{k}: #{v}\r\n" end), "\r\n", body])
  end
end

defmodule Lepton.FakeCloudflare do
  @moduledoc false
  # Cloudflare's API, as much as the DNS-01 challenge uses: the token's
  # check, zones by name (example.test only), TXT records added and removed.

  def start do
    {:ok, l} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(l)
    {:ok, agent} = Agent.start(fn -> %{records: [], added: 0} end)
    spawn(fn -> loop(l, agent) end)
    %{api: "http://127.0.0.1:#{port}/client/v4", agent: agent}
  end

  def records(agent), do: Agent.get(agent, & &1.records)
  def added(agent), do: Agent.get(agent, & &1.added)
  def txt(agent, name), do: for(r <- records(agent), r["name"] == name, do: r["content"])

  defp loop(l, agent) do
    case :gen_tcp.accept(l) do
      {:ok, c} -> handle(c, agent); :gen_tcp.close(c); loop(l, agent)
      _ -> :ok
    end
  end

  defp handle(c, agent) do
    {:ok, data} = :gen_tcp.recv(c, 0, 5000)
    {head, body} = read(c, data)
    [method, path | _] = String.split(head, " ")
    good? = head =~ ~r/authorization: Bearer good-token\r\n/i
    path = String.replace_prefix(path, "/client/v4", "")

    result =
      cond do
        not good? -> {:error, 1000, "Invalid API Token"}
        path == "/user/tokens/verify" -> {:ok, %{"status" => "active"}}
        path == "/zones?name=example.test" -> {:ok, [%{"id" => "z1", "name" => "example.test"}]}
        String.starts_with?(path, "/zones?name=") -> {:ok, []}
        method == "POST" and path == "/zones/z1/dns_records" ->
          rec = JSON.decode!(body)
          "TXT" = rec["type"]
          id = "r#{System.unique_integer([:positive])}"
          Agent.update(agent, &%{&1 | records: [Map.put(rec, "id", id) | &1.records], added: &1.added + 1})
          {:ok, %{"id" => id}}

        method == "DELETE" and String.starts_with?(path, "/zones/z1/dns_records/") ->
          id = String.replace_prefix(path, "/zones/z1/dns_records/", "")
          Agent.update(agent, &%{&1 | records: Enum.reject(&1.records, fn r -> r["id"] == id end)})
          {:ok, %{"id" => id}}
      end

    resp =
      case result do
        {:ok, r} -> JSON.encode!(%{"success" => true, "errors" => [], "result" => r})
        {:error, code, msg} -> JSON.encode!(%{"success" => false, "errors" => [%{"code" => code, "message" => msg}], "result" => nil})
      end

    :gen_tcp.send(c, ["HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: #{byte_size(resp)}\r\nconnection: close\r\n\r\n", resp])
  end

  defp read(c, data) do
    case String.split(data, "\r\n\r\n", parts: 2) do
      [head, body] ->
        case Regex.run(~r/content-length: *(\d+)/i, head) do
          [_, n] -> if byte_size(body) < String.to_integer(n), do: read(c, data <> elem(:gen_tcp.recv(c, 0, 5000), 1)), else: {head, body}
          nil -> {head, body}
        end

      _ ->
        read(c, data <> elem(:gen_tcp.recv(c, 0, 5000), 1))
    end
  end
end
