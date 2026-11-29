defmodule Lepton.MailTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.{Certs, Mail}
  alias Lepton.Mail.SMTP

  # -- a mail server, enough of one ---------------------------------------------------------

  # `opts`: :tls (:plain, :starttls (offered), :implicit), :auth (mechanisms offered,
  # [] none), :creds ({user, pass}), :reject (recipients refused), :ca ({der, key}).
  defp smtp_server(test, opts) do
    {:ok, l} = :gen_tcp.listen(0, [:binary, active: false, packet: :line, reuseaddr: true, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(l)

    spawn_link(fn ->
      {:ok, s} = :gen_tcp.accept(l)
      c = %{mod: :gen_tcp, sock: s}
      c = if opts[:tls] == :implicit, do: tls(c, opts), else: c
      put(c, "220 mail.test ESMTP ready")
      serve(c, test, opts, %{tls: opts[:tls] == :implicit})
    end)

    port
  end

  defp tls(c, opts) do
    {ca_der, ca_key} = opts[:ca]
    key = Certs.generate_key()
    der = Certs.certificate(key, "localhost", ["localhost"], {ca_der, ca_key})
    :inet.setopts(c.sock, packet: :raw)
    # (a client that refuses the certificate: this server's done)
    case :ssl.handshake(c.sock, [cert: der, key: {:ECPrivateKey, :public_key.der_encode(:ECPrivateKey, key)}, packet: :line, active: false, mode: :binary], 5000) do
      {:ok, s} -> %{mod: :ssl, sock: s}
      _ -> exit(:normal)
    end
  end

  defp put(c, line), do: c.mod.send(c.sock, line <> "\r\n")

  defp serve(c, test, opts, st) do
    case c.mod.recv(c.sock, 0, 10_000) do
      {:ok, line} ->
        line = String.trim_trailing(line, "\r\n")
        send(test, {:smtp, line})
        auth = opts[:auth] || []
        {u, p} = opts[:creds] || {"me", "pw"}

        case String.upcase(line) do
          "EHLO " <> _ ->
            caps = ["250-mail.test"] ++ if(opts[:tls] == :starttls and not st.tls, do: ["250-STARTTLS"], else: []) ++ if(auth != [], do: ["250-AUTH " <> Enum.join(auth, " ")], else: []) ++ ["250 8BITMIME"]
            for l <- caps, do: put(c, l)
            serve(c, test, opts, st)

          "STARTTLS" ->
            put(c, "220 go ahead")
            serve(tls(c, opts), test, opts, %{st | tls: true})

          "AUTH PLAIN " <> _ ->
            [_, b64] = String.split(line, " ", parts: 3) |> tl()
            ok = Base.decode64!(b64) == <<0>> <> u <> <<0>> <> p
            put(c, if(ok, do: "235 ok", else: "535 5.7.8 bad credentials"))
            serve(c, test, opts, st)

          "AUTH LOGIN" ->
            put(c, "334 VXNlcm5hbWU6")
            {:ok, user} = c.mod.recv(c.sock, 0, 5000)
            put(c, "334 UGFzc3dvcmQ6")
            {:ok, pass} = c.mod.recv(c.sock, 0, 5000)
            ok = {Base.decode64!(String.trim(user)), Base.decode64!(String.trim(pass))} == {u, p}
            put(c, if(ok, do: "235 ok", else: "535 5.7.8 bad credentials"))
            serve(c, test, opts, st)

          "MAIL FROM:" <> _ -> put(c, "250 ok"); serve(c, test, opts, st)

          "RCPT TO:" <> _ ->
            [_, r] = Regex.run(~r/<([^>]*)>/, line)
            put(c, if(r in (opts[:reject] || []), do: "550 5.1.1 no such user", else: "250 ok"))
            serve(c, test, opts, st)

          "DATA" ->
            put(c, "354 go on")
            data = read_data(c, [])
            send(test, {:smtp_data, data})
            put(c, "250 2.0.0 queued as X")
            serve(c, test, opts, st)

          "QUIT" -> put(c, "221 bye")
          _ -> put(c, "500 what?"); serve(c, test, opts, st)
        end

      _ ->
        :ok
    end
  end

  defp read_data(c, acc) do
    {:ok, line} = c.mod.recv(c.sock, 0, 5000)
    if line == ".\r\n", do: IO.iodata_to_binary(Enum.reverse(acc)), else: read_data(c, [line | acc])
  end

  defp ca do
    k = Certs.generate_key()
    {Certs.certificate(k, "Test CA", [], nil, ca: true), k}
  end

  defp lines_sent do
    receive do
      {:smtp, l} -> [l | lines_sent()]
    after
      0 -> []
    end
  end

  # -- the client ------------------------------------------------------------------------------

  test "STARTTLS, then AUTH PLAIN, then the message, its leading dots doubled" do
    ca = ca()
    port = smtp_server(self(), tls: :starttls, auth: ["LOGIN", "PLAIN"], ca: ca)
    msg = "Subject: hi\r\n\r\n.a line with a dot\r\nbye\r\n"
    log = fn l -> send(self(), {:log, l}) end
    me = self()
    assert :ok = SMTP.send([host: "localhost", port: port, tls: :starttls, user: "me", password: "pw", cacerts: [elem(ca, 0)], helo: "box", log: &send(me, {:log, &1})], "me@x.test", ["you@y.test"], msg)
    _ = log
    assert_received {:smtp_data, data}
    assert data == "Subject: hi\r\n\r\n..a line with a dot\r\nbye\r\n"
    sent = lines_sent()
    assert ["EHLO box", "STARTTLS", "EHLO box", "AUTH PLAIN " <> _, "MAIL FROM:<me@x.test>", "RCPT TO:<you@y.test>", "DATA", "QUIT"] = sent
    # the log leaves the password out
    logged = for {:log, l} <- Process.info(self(), :messages) |> elem(1), do: l
    assert "> AUTH PLAIN (password)" in logged and not Enum.any?(logged, &(&1 =~ Base.encode64(<<0>> <> "me" <> <<0>> <> "pw")))
  end

  test "TLS from the start, AUTH LOGIN; a refused recipient is reported, the rest get it" do
    ca = ca()
    port = smtp_server(self(), tls: :implicit, auth: ["LOGIN"], ca: ca, reject: ["nobody@y.test"])
    assert {:partial, [{"nobody@y.test", "550 5.1.1 no such user"}]} = SMTP.send([host: "localhost", port: port, tls: :on, user: "me", password: "pw", cacerts: [elem(ca, 0)]], "me@x.test", ["you@y.test", "nobody@y.test"], "Subject: x\r\n\r\nhi\r\n")
    assert_received {:smtp_data, _}
  end

  test "refusals: no STARTTLS offered (no password in the clear), a bad password, an untrusted certificate, no server" do
    port = smtp_server(self(), tls: :plain, auth: ["PLAIN"])
    assert {:error, :permanent, why} = SMTP.send([host: "127.0.0.1", port: port, tls: :starttls, user: "me", password: "pw"], "a@x", ["b@y"], "x")
    assert why =~ "doesn't offer STARTTLS"
    refute Enum.any?(lines_sent(), &String.starts_with?(&1, "AUTH"))

    port = smtp_server(self(), tls: :plain, auth: ["PLAIN"])
    assert {:error, :permanent, "535 5.7.8 bad credentials"} = SMTP.send([host: "127.0.0.1", port: port, tls: :off, user: "me", password: "wrong"], "a@x", ["b@y"], "x")

    port = smtp_server(self(), tls: :implicit, ca: ca())
    assert {:error, :temporary, why} = SMTP.send([host: "localhost", port: port, tls: :on], "a@x", ["b@y"], "x")
    assert why =~ "TLS with localhost"

    {:ok, l} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
    {:ok, closed} = :inet.port(l)
    :gen_tcp.close(l)
    assert {:error, :temporary, "can't connect to 127.0.0.1:" <> _} = SMTP.send([host: "127.0.0.1", port: closed, tls: :off], "a@x", ["b@y"], "x")
  end

  # -- messages and settings --------------------------------------------------------------------

  test "a message: From, Date and Message-ID added when missing; Bcc out; CRLF lines" do
    {headers, msg} = Mail.prepare("To: A <a@x.test>, \"B, b\" <b@y.test>\nCc: c@z.test\nBcc: secret@w.test\nSubject: hi\n\nbody\nmore\n", "me@x.test", "Me Myself", ~U[2026-11-29 14:02:00Z])
    assert msg =~ "\r\nTo: A <a@x.test>, \"B, b\" <b@y.test>\r\n" or String.starts_with?(msg, "From:")
    assert msg =~ ~r/^From: Me Myself <me@x.test>\r\n/
    assert msg =~ ~r/\r\nDate: Sun, 29 Nov 2026 \d\d:\d\d:00 [+-]\d{4}\r\n/
    assert msg =~ ~r/\r\nMessage-ID: <[a-z2-7]+\.\d+@x\.test>\r\n/
    refute msg =~ "Bcc" or msg =~ "secret"
    assert String.ends_with?(msg, "\r\n\r\nbody\r\nmore\r\n")
    assert Mail.header_recipients(headers) == ["a@x.test", "b@y.test", "c@z.test", "secret@w.test"]
    # kept when there: no second From
    {_, msg} = Mail.prepare("From: x@y.test\nSubject: s\n\nb", "me@x.test", nil)
    assert length(String.split(msg, "From:")) == 2
    # no headers at all: all of it is the body
    {[], msg} = Mail.prepare("just text\n", "me@x.test", nil)
    assert msg =~ ~r/\r\n\r\njust text\r\n$/
    assert Mail.addresses("Joe (work) <joe@x.test>, ann@y.test, not-an-address") == ["joe@x.test", "ann@y.test"]
  end

  test "settings: TLS from the port, ports from TLS" do
    assert %{host: "smtp.x.test", port: 465, tls: :on, user: "me", password: "p w", from: "me@x.test", name: "Me Myself"} =
             Mail.parse("# mine\nhost smtp.x.test\nport 465\nuser me\npassword p w\nfrom me@x.test\nname Me Myself\n")
    assert %{port: 587, tls: :starttls} = Mail.parse("host h")
    assert %{port: 25, tls: :off} = Mail.parse("host h\ntls off")
    assert %{port: 2525, tls: :starttls} = Mail.parse("host h\nport 2525")
    assert {:error, "no mail server set up" <> _} = Mail.config(%Lepton.Ctx{env: %{"HOME" => tmp_dir("mailnone")}}, [Path.join(tmp_dir("mailnone2"), "none")])
  end

  # -- the command -------------------------------------------------------------------------------

  test "sendmail: -t takes the recipients from the message; settings from ~/.config/lepton/mail" do
    port = smtp_server(self(), tls: :plain, auth: ["PLAIN"])
    home = tmp_dir("mailhome")
    File.mkdir_p!(Path.join(home, ".config/lepton"))
    conf = Path.join(home, ".config/lepton/mail")
    File.write!(conf, "host 127.0.0.1\nport #{port}\ntls off\nuser me\npassword pw\nfrom me@x.test\nname Me\n")
    File.chmod!(conf, 0o600)
    env = [env: %{"HOME" => home}, cwd: home]
    msg = Path.join(home, "msg.txt")
    File.write!(msg, "To: you@y.test\nBcc: hidden@z.test\nSubject: test\n\nHello.\n.\nnot sent\n")

    assert {out, 0} = sh("sendmail -t < msg.txt 2>&1", env)
    assert out == ""
    assert_received {:smtp_data, data}
    # (a dot alone ended it, as sendmail's do; -i would have kept going)
    assert data =~ "Subject: test\r\n" and data =~ "From: Me <me@x.test>\r\n" and data =~ "\r\n\r\nHello.\r\n"
    refute data =~ "not sent" or data =~ "hidden"
    sent = lines_sent()
    assert "RCPT TO:<you@y.test>" in sent and "RCPT TO:<hidden@z.test>" in sent and "MAIL FROM:<me@x.test>" in sent

    # -i, -f, a recipient named, and -v's conversation
    port = smtp_server(self(), tls: :plain, auth: ["PLAIN"])
    File.write!(conf, "host 127.0.0.1\nport #{port}\ntls off\nuser me\npassword pw\nfrom me@x.test\n")
    assert {out, 0} = sh("sendmail -v -i -f other@x.test them@y.test < msg.txt 2>&1", env)
    assert out =~ "> MAIL FROM:<other@x.test>" and out =~ "< 250 2.0.0 queued as X" and not (out =~ "pw")
    assert_received {:smtp_data, data}
    assert data =~ "not sent"

    # a file others can read: a warning (it holds the password)
    File.chmod!(conf, 0o644)
    port = smtp_server(self(), tls: :plain, auth: ["PLAIN"])
    File.write!(conf, "host 127.0.0.1\nport #{port}\ntls off\nuser me\npassword pw\n")
    assert {out, 0} = sh("echo hi | sendmail a@b.test 2>&1", env)
    assert out =~ "others can read it (chmod 600"

    assert {out, 64} = sh("echo hi | sendmail 2>&1", env)
    assert out =~ "no recipients"
    assert {_, 64} = sh("sendmail -bp 2>&1", env)
    File.rm!(conf)
    assert {out, 78} = sh("echo hi | sendmail a@b.test 2>&1", env)
    assert out =~ "no mail server set up"
  end
end

defmodule Lepton.MailCommandTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Mail

  test "compose: plain UTF-8 text; a subject that isn't ASCII encoded; attachments in base64 parts" do
    m = Mail.compose(%{to: ["a@x.test"], cc: ["c@x.test"], subject: "Hi", body: "Hello"})
    assert m == "To: a@x.test\nCc: c@x.test\nSubject: Hi\nMIME-Version: 1.0\nContent-Type: text/plain; charset=utf-8\nContent-Transfer-Encoding: 8bit\n\nHello\n"
    assert Mail.encode_word("Grüße") == "=?UTF-8?B?" <> Base.encode64("Grüße") <> "?="
    long = Mail.encode_word(String.duplicate("é", 40))
    assert length(String.split(long, "\n ")) == 2 and Enum.all?(String.split(long, "\n "), &(String.length(&1) <= 75))

    bytes = :crypto.strong_rand_bytes(200)
    m = Mail.compose(%{to: ["a@x.test"], bcc: ["b@x.test"], subject: "Files", body: "See attached.\n", attachments: [{"photo.png", "image/png", bytes}]})
    [_, boundary] = Regex.run(~r/boundary="([^"]+)"/, m)
    assert m =~ "Bcc: b@x.test\n" and m =~ "Content-Type: multipart/mixed"
    [_, text, file, "--\n"] = String.split(m, "--" <> boundary)
    assert text =~ "text/plain; charset=utf-8" and text =~ "See attached."
    assert file =~ ~s|Content-Type: image/png; name="photo.png"| and file =~ ~s|filename="photo.png"|
    [_, b64] = String.split(file, "\n\n", parts: 2)
    assert Enum.all?(String.split(b64, "\n", trim: true), &(byte_size(&1) <= 76))
    assert Base.decode64!(String.replace(b64, "\n", "")) == bytes
  end

  # One connection: what's sent, back to the test.
  defp smtp_server(test) do
    {:ok, l} = :gen_tcp.listen(0, [:binary, active: false, packet: :line, reuseaddr: true, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(l)

    spawn_link(fn ->
      {:ok, s} = :gen_tcp.accept(l)
      :gen_tcp.send(s, "220 ok\r\n")
      loop(s, test, [])
    end)

    port
  end

  defp loop(s, test, rcpts) do
    case :gen_tcp.recv(s, 0, 10_000) do
      {:ok, line} ->
        reply = fn r -> :gen_tcp.send(s, r <> "\r\n") end

        case String.trim_trailing(line) do
          "EHLO " <> _ -> reply.("250 ok"); loop(s, test, rcpts)
          "RCPT TO:<" <> r -> reply.("250 ok"); loop(s, test, [String.trim_trailing(r, ">") | rcpts])
          "DATA" ->
            reply.("354 go")
            data = data(s, [])
            send(test, {:mail, Enum.reverse(rcpts), data})
            reply.("250 queued")
            loop(s, test, rcpts)

          "QUIT" -> reply.("221 bye")
          _ -> reply.("250 ok"); loop(s, test, rcpts)
        end

      _ -> :ok
    end
  end

  defp data(s, acc) do
    {:ok, l} = :gen_tcp.recv(s, 0, 5000)
    if l == ".\r\n", do: IO.iodata_to_binary(Enum.reverse(acc)), else: data(s, [l | acc])
  end

  defp setup_home(port) do
    home = tmp_dir("mailcmd")
    File.mkdir_p!(Path.join(home, ".config/lepton"))
    File.write!(Path.join(home, ".config/lepton/mail"), "host 127.0.0.1\nport #{port}\ntls off\nfrom me@x.test\nname Me\n")
    home
  end

  test "mail: from a pipe, with -s, copies and an attachment" do
    home = setup_home(smtp_server(self()))
    File.write!(Path.join(home, "notes.txt"), "the notes\n")
    env = [env: %{"HOME" => home}, cwd: home]
    assert {"", 0} = sh("echo 'All done.' | mail -s 'Build: ok' -c c@x.test,d@x.test -b e@x.test -a notes.txt you@y.test 2>&1", env)
    assert_received {:mail, rcpts, data}
    assert Enum.sort(rcpts) == ["c@x.test", "d@x.test", "e@x.test", "you@y.test"]
    assert data =~ "From: Me <me@x.test>\r\n" and data =~ "To: you@y.test\r\n" and data =~ "Cc: c@x.test, d@x.test\r\n" and data =~ "Subject: Build: ok\r\n"
    refute data =~ "Bcc" or data =~ ", e@x.test" or data =~ " e@x.test\r\n"
    assert data =~ "All done." and data =~ ~s|filename="notes.txt"| and data =~ Base.encode64("the notes\n")

    assert {out, 64} = sh("echo x | mail 2>&1", env)
    assert out =~ "who to?"
    assert {out, 64} = sh("mail -s 2>&1", env)
    assert out =~ "-s needs a value"
    assert {out, 66} = sh("echo x | mail -a nothing.txt a@b.test 2>&1", env)
    assert out =~ "nothing.txt"
  end

  test "mail at a terminal: asks for the subject, then the text up to a dot" do
    home = setup_home(smtp_server(self()))
    {:ok, tty} = Lepton.TTY.start(backend: {Lepton.TTY.Capture, nil})
    ctx = %Lepton.Ctx{cwd: home, env: %{"HOME" => home, "TERM" => "xterm"}, user: nil, tty: tty, stdin: tty, stdout: tty, stderr: tty}
    task = Task.async(fn -> Lepton.Shell.Exec.exec("mail", ["you@y.test"], %Lepton.Shell{ctx: ctx}) end)
    Process.sleep(300)
    for line <- ["Lunch?", "Noon at the usual place.", "See you.", "."], do: Lepton.TTY.input(tty, line <> "\r")
    assert Task.await(task, 10_000) == 0
    assert_received {:mail, ["you@y.test"], data}
    assert data =~ "Subject: Lunch?\r\n" and data =~ "\r\n\r\nNoon at the usual place.\r\nSee you.\r\n"
    {_, agent} = :sys.get_state(tty).backend
    out = Lepton.TTY.Capture.output(agent)
    assert out =~ "Subject: " and out =~ "Sent to you@y.test."
  end
end
