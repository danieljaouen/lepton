defmodule Lepton.CurlTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  # A web server with a redirect, as GitHub's "latest release" link:
  # /latest/lepton.iso -> /files/lepton.iso, whose body is binary.
  @iso :binary.copy(<<0, 1, 2, 255, 0x1B, ?[, ?2, ?J>>, 40_000)

  defp server do
    {:ok, l} = :gen_tcp.listen(0, [:binary, active: false, packet: :raw, reuseaddr: true, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(l)
    spawn(fn -> accept(l, port) end)
    port
  end

  defp accept(l, port) do
    case :gen_tcp.accept(l) do
      {:ok, c} ->
        pid = spawn(fn -> receive do: (:go -> reply(c, port)) end)
        :gen_tcp.controlling_process(c, pid)
        send(pid, :go)
        accept(l, port)

      _ ->
        :ok
    end
  end

  defp reply(c, port) do
    {:ok, req} = :gen_tcp.recv(c, 0, 5000)
    [_, path | _] = String.split(req, " ", parts: 3)
    # /slow: never answers (curl -m)
    if path == "/slow", do: Process.sleep(:infinity)

    resp =
      case path do
        "/latest/lepton.iso" -> "HTTP/1.1 302 Found\r\nlocation: http://127.0.0.1:#{port}/files/lepton.iso\r\ncontent-length: 0\r\n"
        "/files/lepton.iso" -> "HTTP/1.1 200 OK\r\ncontent-type: application/octet-stream\r\ncontent-length: #{byte_size(@iso)}\r\n"
        "/text" -> "HTTP/1.1 200 OK\r\ncontent-length: 6\r\n"
        # /echo: the request, as it came
        "/echo" -> "HTTP/1.1 200 OK\r\ncontent-length: #{byte_size(req)}\r\n"
        _ -> "HTTP/1.1 404 Not Found\r\ncontent-length: 10\r\n"
      end

    body =
      case path do
        "/files/lepton.iso" -> @iso
        "/text" -> "hello\n"
        "/echo" -> req
        "/latest/lepton.iso" -> ""
        _ -> "not found\n"
      end

    :gen_tcp.send(c, resp <> "connection: close\r\n\r\n" <> body)
    :gen_tcp.close(c)
  end

  # An I/O device that says it's a terminal (as Lepton.TTY does), and what was written to it.
  defp fake_tty do
    tty =
      spawn_link(fn ->
        Process.put(:"$lepton_tty", true)
        tty_loop("")
      end)

    {tty, fn -> send(tty, {:written, self()}); receive do: ({:written, data} -> data) end}
  end

  defp tty_loop(acc) do
    receive do
      {:io_request, from, ref, {:put_chars, _enc, data}} -> send(from, {:io_reply, ref, :ok}); tty_loop(acc <> IO.iodata_to_binary(data))
      {:io_request, from, ref, _} -> send(from, {:io_reply, ref, {:error, :request}}); tty_loop(acc)
      {:written, pid} -> send(pid, {:written, acc}); tty_loop(acc)
    end
  end

  test "curl -H sends headers (several, and a User-Agent of yours), -X a method, -m gives up in time" do
    port = server()
    {out, 0} = sh(~s(curl -s -H "Icy-MetaData: 1" -H "X-Two: b" -H "User-Agent: Mine/1" http://127.0.0.1:#{port}/echo))
    assert out =~ ~r/^GET \/echo /
    assert out =~ ~r/icy-metadata: 1/i and out =~ ~r/x-two: b/i and out =~ ~r/user-agent: Mine\/1/i
    refute out =~ "curl/8.0"
    {out, 0} = sh(~s(curl -s -X PUT -H "Content-Type: application/json" -d '{"a":1}' http://127.0.0.1:#{port}/echo))
    assert out =~ ~r/^PUT \/echo / and out =~ ~r/content-type: application\/json/i and out =~ ~s({"a":1})
    {out, 0} = sh("curl -s --request=DELETE --header='X-Long: yes' http://127.0.0.1:#{port}/echo")
    assert out =~ ~r/^DELETE / and out =~ ~r/x-long: yes/i
    assert Lepton.Commands.Network.curl_headers(["-HA: 1", "-H", "B:2", "--header=C: three", "-H"]) == [{"A", "1"}, {"B", "2"}, {"C", "three"}]

    t = System.monotonic_time(:millisecond)
    {_, 28} = sh("curl -m 1 http://127.0.0.1:#{port}/slow")
    assert System.monotonic_time(:millisecond) - t < 10_000
    {_, 28} = sh("curl --max-time=0.5 http://127.0.0.1:#{port}/slow")
  end

  test "curl -LO saves the redirected file under the URL's name; -o names it" do
    port = server()
    dir = tmp_dir("curl")
    assert {_, 0} = sh("curl -LO http://127.0.0.1:#{port}/latest/lepton.iso", cwd: dir)
    assert File.read!(Path.join(dir, "lepton.iso")) == @iso
    assert {_, 0} = sh("curl -sL -o copy.iso http://127.0.0.1:#{port}/latest/lepton.iso", cwd: dir)
    assert File.read!(Path.join(dir, "copy.iso")) == @iso
    # --remote-name and --output, too; an error status is still saved, as curl does.
    assert {_, 0} = sh("curl -L --remote-name http://127.0.0.1:#{port}/latest/lepton.iso && curl --output=t.txt http://127.0.0.1:#{port}/text", cwd: dir)
    assert File.read!(Path.join(dir, "t.txt")) == "hello\n"
    assert {_, 22} = sh("curl -O http://127.0.0.1:#{port}/missing", cwd: dir)
    assert File.read!(Path.join(dir, "missing")) == "not found\n"
    # -O with nothing to name the file after
    assert {_, 23} = sh("curl -O http://127.0.0.1:#{port}/", cwd: dir)
  end

  test "curl -w prints the status and size after the transfer; --output FILE as --output=FILE" do
    port = server()
    dir = tmp_dir("curlw")
    assert {"200 6 hello.txt\n", 0} = sh(~s(curl -s --output hello.txt -w "%{http_code} %{size_download} hello.txt\\n" http://127.0.0.1:#{port}/text), cwd: dir)
    assert File.read!(Path.join(dir, "hello.txt")) == "hello\n"
    assert {"404\n", 22} = sh(~s(curl -s -o /dev/null --write-out "%{http_code}\\n" http://127.0.0.1:#{port}/missing), cwd: dir)
    assert {"hello\n100%", 0} = sh(~s(curl -s -w "100%%" http://127.0.0.1:#{port}/text))
    # No answer at all: 000, as curl.
    assert {out, 7} = sh(~s(curl -s -w "[%{http_code}]" http://127.0.0.1:1/ 2>/dev/null))
    assert out == "[000]"
    assert Lepton.Commands.Network.curl_write_out("%{nope}\\t%{http_code}", %{"http_code" => 301}) == "\t301"
  end

  test "redirects: followed with -L only, as curl; wget follows them" do
    port = server()
    assert {"", 0} = sh("curl -s http://127.0.0.1:#{port}/latest/lepton.iso")
    assert {out, 0} = sh("curl -I http://127.0.0.1:#{port}/latest/lepton.iso")
    assert out =~ "HTTP/1.1 302 Found"
    assert out =~ "location: http://127.0.0.1:#{port}/files/lepton.iso"
    assert {"hello\n", 0} = sh("curl --location http://127.0.0.1:#{port}/text")
  end

  test "errors as curl says them, with its exit statuses" do
    {:ok, l} = :gen_tcp.listen(0, [ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(l)
    :gen_tcp.close(l)
    {:ok, err} = StringIO.open("")
    assert {"", 7} = sh("curl http://127.0.0.1:#{port}/", stderr: err)
    assert StringIO.flush(err) == "curl: (7) Failed to connect to 127.0.0.1 port #{port}: Connection refused\n"

    assert {6, "Could not resolve host: nowhere.invalid"} = Lepton.Commands.Network.curl_error({:failed_connect, [{:to_address, {~c"nowhere.invalid", 80}}, {:inet, [:inet], :nxdomain}]})
    alert = fn who -> {:failed_connect, [{:to_address, {~c"h", 443}}, {:inet, [:inet], {:tls_alert, {:x, ~c"TLS client: In state certify at ssl_handshake.erl:2100 generated #{who} ALERT: Fatal - Unknown CA\n"}}}]} end
    assert {60, "SSL certificate problem: Unknown CA (h port 443). To connect anyway, unverified: curl -k"} = Lepton.Commands.Network.curl_error(alert.("CLIENT"))
    assert {35, "TLS connect error: h port 443 ended the handshake: Unknown CA"} = Lepton.Commands.Network.curl_error(alert.("SERVER"))
  end

  test "wget (and fetch) save to a file by default; -O FILE names it, -O - prints it" do
    port = server()
    dir = tmp_dir("wget")
    assert {_, 0} = sh("wget http://127.0.0.1:#{port}/latest/lepton.iso", cwd: dir)
    assert File.read!(Path.join(dir, "lepton.iso")) == @iso
    # (the server has no / page: 22, its answer saved, as wget does)
    assert {"", 22} = sh("wget -q -O t.txt http://127.0.0.1:#{port}/text && fetch -q 127.0.0.1:#{port}/", cwd: dir)
    assert File.read!(Path.join(dir, "t.txt")) == "hello\n"
    assert File.read!(Path.join(dir, "index.html")) == "not found\n"
    assert {"hello\n", 0} = sh("wget -qO - http://127.0.0.1:#{port}/text", cwd: dir)
    assert {_, 22} = sh("wget -q http://127.0.0.1:#{port}/missing", cwd: dir)
    assert {_, 2} = sh("wget", cwd: dir)
  end

  test "curl prints to a pipe, binary too; binary isn't for a terminal" do
    port = server()
    assert {"hello\n", 0} = sh("curl -s http://127.0.0.1:#{port}/text")
    {out, 0} = sh("curl -sL http://127.0.0.1:#{port}/latest/lepton.iso | cat")
    assert out == @iso

    # On a terminal: binary is refused (it would garble it, or end tmux),
    # text is printed; "-o -" prints binary anyway.
    {tty, written} = fake_tty()
    {:ok, err} = StringIO.open("")
    ctx = %Lepton.Ctx{cwd: tmp_dir("curl"), stdout: tty, stderr: err}
    assert Lepton.Commands.Network.cmd_curl(["-sL", "http://127.0.0.1:#{port}/latest/lepton.iso"], ctx) == 23
    assert written.() == ""
    assert elem(StringIO.contents(err), 1) =~ "binary output can mess up your terminal"
    assert Lepton.Commands.Network.cmd_curl(["-s", "http://127.0.0.1:#{port}/text"], ctx) == 0
    assert written.() == "hello\n"
    assert Lepton.Commands.Network.cmd_curl(["-s", "-o", "-", "http://127.0.0.1:#{port}/files/lepton.iso"], ctx) == 0
    assert written.() == "hello\n" <> @iso

    assert Lepton.Commands.Network.binary?(@iso)
    assert Lepton.Commands.Network.binary?(<<"abc", 0xFF>>)
    refute Lepton.Commands.Network.binary?("plain text, and UTF-8: é ✓\n")
    # (a character cut at 64 KiB is still text)
    refute Lepton.Commands.Network.binary?(:binary.copy("a", 65_535) <> "é")
  end
end
