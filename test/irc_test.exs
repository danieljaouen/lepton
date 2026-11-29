defmodule Lepton.IRCTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.IRC.{Commands, Config, Input, Message, Session, UI}

  defp eventually(fun, tries) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(100); eventually(fun, tries - 1)
    end
  end

  test "messages: tags, prefix, params, the trailing one; lines to send" do
    m = Message.parse("@time=2026-11-29T10:00:00.000Z;account=bob :bob!b@host PRIVMSG #elixir :hello there :)\r\n")
    assert %Message{nick: "bob", prefix: "bob!b@host", command: "PRIVMSG", params: ["#elixir", "hello there :)"]} = m
    assert m.tags["account"] == "bob" and Message.time(m) == ~U[2026-11-29 10:00:00.000Z]
    assert %Message{prefix: nil, command: "PING", params: ["irc.example"]} = Message.parse("PING :irc.example")
    assert Message.parse(":srv 353 me = #c :@op +voice plain").params == ["me", "=", "#c", "@op +voice plain"]
    assert Message.parse(":srv 005 me  PREFIX=(ov)@+  :are supported").params == ["me", "PREFIX=(ov)@+", "are supported"]
    assert Message.build("PRIVMSG", ["#c", "hi there"]) == "PRIVMSG #c :hi there"
    assert Message.build("JOIN", ["#c"]) == "JOIN #c"
    assert Message.build("PRIVMSG", ["#c", ":)"]) == "PRIVMSG #c ::)"
    # (no smuggling a second command in)
    assert Message.build("PRIVMSG", ["#c", "a\r\nQUIT :x"]) == "PRIVMSG #c :a  QUIT :x"
    assert Message.ctcp("\x01ACTION waves\x01") == {"ACTION", "waves"}
    assert Message.ctcp("plain") == nil
    assert Message.strip("\x02bold\x02 \x0304,01red\x03 x\x0f") == "bold red x"
    assert Message.format("\x02b\x02", true) =~ "\e[1m"
    assert Message.format("\x0304red", false) == "red"
  end

  test "settings: networks (TLS unless plain), autojoin, SASL, highlights; the defaults" do
    c = Config.parse("""
    # mine
    nick dan
    realname Dan J
    network libera irc.libera.chat
    network home 10.0.0.5 6667 plain
    network lab lab.example 7000 insecure
    autoconnect libera
    autojoin libera #elixir
    autojoin libera #lepton
    sasl libera dan s3cret
    highlight lepton beam
    """)

    assert c.nick == "dan" and c.realname == "Dan J" and c.autoconnect == ["libera"]
    assert [%{name: "libera", port: 6697, tls: true}, %{name: "home", port: 6667, tls: false}, %{name: "lab", port: 7000, tls: true, insecure: true}] = c.networks
    assert c.autojoin == %{"libera" => ["#elixir", "#lepton"]} and c.sasl["libera"] == {"dan", "s3cret"} and c.highlight == ["lepton", "beam"]
    assert Enum.map(Config.parse("").networks, & &1.name) == ["libera", "oftc"]
    assert %{host: "irc.example", port: 6697, tls: true} = Config.target(c, "irc.example")
    assert %{host: "irc.example", port: 6667, tls: false} = Config.target(c, "irc.example:6667")
    assert %{name: "home"} = Config.target(c, "HOME")
    assert Config.client_opts(c, Config.network(c, "libera"))[:sasl] == {"dan", "s3cret"}
  end

  defp session do
    c = %{Config.parse("highlight beam\nautojoin net #auto") | nick: "me", user: "me", realname: "me"}
    st = Session.new(c, "1.0") |> Session.connecting(%{name: "net", host: "h", port: 1, tls: false, insecure: false}, self())
    {st, effects} = ev(st, ":srv 001 me :Welcome, me")
    assert effects == [{:send, "net", "JOIN #auto"}]
    {st, _} = ev(st, ":srv 005 me PREFIX=(qov)~@+ CHANTYPES=# :are supported")
    st
  end

  defp ev(st, line), do: Session.event(st, "net", Message.parse(line))
  defp texts(w), do: w.lines |> Enum.reverse() |> Enum.map(& &1.text)

  test "server messages: joining, names, modes, talk, highlights, nick changes, leaving" do
    st = session()
    {st, effects} = ev(st, ":me!u@h JOIN #elixir")
    # (its window is made, and shown; its modes are asked for)
    assert effects == [{:send, "net", "MODE #elixir"}]
    assert Session.current(st).name == "#elixir" and st.current == 1
    {st, _} = ev(st, ":srv 332 me #elixir :Elixir talk")
    {st, _} = ev(st, ":srv 353 me = #elixir :~founder @op +voice me")
    {st, _} = ev(st, ":srv 353 me = #elixir :plain")
    {st, _} = ev(st, ":srv 366 me #elixir :End of /NAMES list.")
    {st, _} = ev(st, ":srv 324 me #elixir +tn")
    w = Session.current(st)
    assert w.topic == "Elixir talk" and w.modes == "nt"
    assert Session.sorted_names(w, Session.net(st, "net")) == ["~founder", "@op", "+voice", "me", "plain"]
    assert List.last(texts(w)) =~ "Total of 5 nicks [2 ops, 1 voices, 2 normal]"

    # talk: a highlight (the nick, or a highlight word) notifies
    {st, []} = ev(st, ":op!o@h PRIVMSG #elixir :hello all")
    {st, [{:notify, "op in #elixir", "hey me, look", {"net", "#elixir"}}]} = ev(st, ":op!o@h PRIVMSG #elixir :hey me, look")
    {st, [{:notify, _, _, _}]} = ev(st, ":plain!p@h PRIVMSG #elixir :the BEAM is nice")
    {st, []} = ev(st, ":plain!p@h PRIVMSG #elixir :meme")
    [last, beam, hey, hello | _] = Session.current(st).lines
    assert {hello.hl, hey.hl, beam.hl, last.hl} == {false, true, true, false} and hello.prefix == "@" and hello.kind == :msg
    {st, _} = ev(st, ":plain!p@h PRIVMSG #elixir :\x01ACTION waves\x01")
    assert hd(Session.current(st).lines).kind == :action

    # +o and -v change the nick list's prefixes
    {st, _} = ev(st, ":op!o@h MODE #elixir +o-v plain voice")
    assert Session.sorted_names(Session.current(st), Session.net(st, "net")) |> Enum.take(3) == ["~founder", "@op", "@plain"]

    # a private message: its own window, with activity 3, and a notice on the desktop
    {st, [{:notify, "friend", "psst", {"net", "friend"}}]} = ev(st, ":friend!f@h PRIVMSG me :psst")
    q = Session.find(st, "net", "friend")
    assert Enum.at(st.windows, q).kind == :query and Enum.at(st.windows, q).activity == 3
    assert Session.next_active(st) == q
    # nick changes follow into the query; quits show where they were
    {st, _} = ev(st, ":friend!f@h NICK pal")
    assert Enum.at(st.windows, q).name == "pal"
    {st, _} = ev(st, ":plain!p@h QUIT :bye")
    refute Map.has_key?(Session.current(st).names, "plain")
    assert hd(Session.current(st).lines).text =~ "plain [p@h] has quit [bye]"
    # CTCP VERSION: answered
    {_, [{:send, "net", reply}]} = ev(st, ":op!o@h PRIVMSG me :\x01VERSION\x01")
    assert reply =~ "NOTICE op :\x01VERSION Lepton IRC 1.0"
    # leaving: the window goes
    {st, _} = ev(st, ":me!u@h PART #elixir :done")
    assert Session.find(st, "net", "#elixir") == nil and hd(Enum.at(st.windows, 0).lines).text =~ "You left #elixir [done]"
    # the connection lost: said everywhere, channels marked to rejoin
    st = Session.closed(st, "net", "timeout")
    assert hd(Enum.at(st.windows, 0).lines).text =~ "Disconnected from net: timeout"
  end

  test "/list: the server's channels, collected and sorted busiest first; asked for, else in the status window" do
    st = session()
    assert {st, [{:send, "net", "LIST >50,#el*"}, {:message, _}]} = Commands.run(st, "/list -min 50 #el*")
    {st, []} = ev(st, ":srv 321 me Channel :Users  Name")
    {st, []} = ev(st, ":srv 322 me #small 3 :a quiet one")
    {st, []} = ev(st, ":srv 322 me #elixir 900 :[+nt] \x02Elixir\x02 talk")
    {st, []} = ev(st, ":srv 322 me #erlang 400 :")
    {st, [{:channel_list, "net", entries}]} = ev(st, ":srv 323 me :End of /LIST")
    assert Enum.map(entries, &{&1.name, &1.users}) == [{"#elixir", 900}, {"#erlang", 400}, {"#small", 3}]
    assert hd(entries).topic == "[+nt] Elixir talk" and st.listing == %{}
    # (not asked for with /list: /quote LIST's replies are lines in the status window)
    {st, []} = ev(st, ":srv 322 me #raw 7 :raw")
    assert hd(Enum.at(st.windows, 0).lines).text == "#raw 7 raw"
    assert {_, [{:message, "/list -min N" <> _}]} = Commands.run(st, "/list -min lots")
    assert {_, [{:message, "/list: no option -x" <> _}]} = Commands.run(st, "/list -x")
    assert {_, [{:send, "net", "LIST"}, _]} = Commands.run(st, "/list")
  end

  test "logs: a file per window, dated lines, day changes, private to you; the tail" do
    alias Lepton.IRC.Log
    dir = Path.join(tmp_dir("irclogs"), "irclogs")
    ctx = %Lepton.Ctx{env: %{"HOME" => Path.dirname(dir)}, user: nil}
    assert Log.dir(ctx, %{logdir: nil}) == dir
    assert Log.dir(ctx, %{logdir: "~/chat"}) == Path.join(Path.dirname(dir), "chat")
    assert Log.path(dir, "libera", "#elixir") == Path.join(dir, "libera/#elixir.log")
    assert Log.path(dir, "libera", "../x") == Path.join(dir, "libera/__x.log")
    l = fn kind, nick, text -> %{time: "14:02", kind: kind, nick: nick, prefix: "", text: text} end
    day1 = ~N[2026-11-29 14:02:00]
    opened = Log.write(ctx, dir, [{"libera", "#elixir", l.(:msg, "bob", "hi \x02all\x02")}, {"libera", "#elixir", l.(:action, "amy", "waves")}], %{}, day1)
    opened = Log.write(ctx, dir, [{"libera", "#elixir", l.(:join, nil, "joe [j@h] has joined #elixir")}], opened, ~N[2026-11-30 09:00:00])
    Log.close(ctx, opened, ~N[2026-11-30 10:00:00])
    file = Log.path(dir, "libera", "#elixir")
    assert String.split(File.read!(file), "\n", trim: true) == [
             "--- Log opened Sun Nov 29 14:02:00 2026",
             "2026-11-29 14:02 <bob> hi all",
             "2026-11-29 14:02 * amy waves",
             "--- Day changed Mon Nov 30 2026",
             "2026-11-30 14:02 -!- joe [j@h] has joined #elixir",
             "--- Log closed Mon Nov 30 10:00:00 2026"
           ]

    assert Bitwise.band(File.stat!(file).mode, 0o777) == 0o600 and Bitwise.band(File.stat!(Path.dirname(file)).mode, 0o777) == 0o700
    assert Log.tail(file, 2) == ["--- Day changed Mon Nov 30 2026", "2026-11-30 14:02 -!- joe [j@h] has joined #elixir"]
    assert Log.tail(Path.join(dir, "none.log")) == []
    assert ["libera/#elixir  2026-11-29 14:02 <bob> hi all" | _] = Log.all_lines(dir)
  end

  test "what's logged: channels and conversations, not the status window; /log off stops it" do
    st = session()
    {st, _} = ev(st, ":me!u@h JOIN #elixir")
    {st, _} = ev(st, ":bob!b@h PRIVMSG #elixir :hello")
    {st, _} = ev(st, ":friend!f@h PRIVMSG me :psst")
    {entries, st} = Session.take_log(st)
    assert Enum.map(entries, fn {net, name, l} -> {net, name, l.text} end) == [{"net", "#elixir", "You have joined #elixir"}, {"net", "#elixir", "hello"}, {"net", "friend", "psst"}]
    assert st.pending_log == []
    st = Session.switch(st, Session.find(st, "net", "#elixir"))
    {st, [{:message, _}]} = Commands.run(st, "/log off")
    {st, _} = ev(st, ":bob!b@h PRIVMSG #elixir :unlogged")
    assert elem(Session.take_log(st), 0) == []
    assert {_, [{:log_search, "foo bar"}]} = Commands.run(st, "/log search foo bar")
    assert {_, [{:log_status}]} = Commands.run(st, "/log")
    # log off in the settings: none
    st2 = %{st | config: %{st.config | log: false}}
    {st2, _} = ev(st2, ":friend!f@h PRIVMSG me :again")
    assert elem(Session.take_log(st2), 0) == []
  end

  test "joining shows a new channel's window; joining it again (after a reconnect) leaves you where you are" do
    st = session()
    {st, _} = ev(st, ":me!u@h JOIN #a")
    assert Session.current(st).name == "#a"
    st = Session.switch(st, 0)
    st = Session.closed(st, "net", "timeout")
    {st, _} = ev(st, ":srv 001 me :Welcome again")
    {st, _} = ev(st, ":me!u@h JOIN #a")
    assert st.current == 0 and Enum.at(st.windows, 1).joined
  end

  test "desktop notices: not for the window you're looking at while IRC has the keyboard" do
    st = session()
    {st, _} = ev(st, ":me!u@h JOIN #a")
    {st, _} = ev(st, ":me!u@h JOIN #b")
    assert Session.current(st).name == "#b"
    assert UI.quiet?(st, {"net", "#b"}, true)
    refute UI.quiet?(st, {"net", "#b"}, false)
    refute UI.quiet?(st, {"net", "#a"}, true)
    refute UI.quiet?(st, {"net", nil}, true)
  end

  test "windows: switching sees the activity and leaves a trackbar; /go; closing renumbers" do
    st = session()
    {st, _} = ev(st, ":me!u@h JOIN #a")
    {st, _} = ev(st, ":me!u@h JOIN #b")
    assert st.current == 2
    {st, _} = ev(st, ":x!x@h PRIVMSG #a :one")
    assert Enum.at(st.windows, 1).activity == 2
    st = Session.switch(st, 1)
    assert Enum.at(st.windows, 1).activity == 0 and st.last == 2 and Enum.at(st.windows, 2).mark == Enum.at(st.windows, 2).count
    assert Session.go(st, "b") == 2 and Session.go(st, "stat") == 0 and Session.go(st, "zz") == nil
    st = Session.close(st, 1)
    assert Enum.map(st.windows, & &1.name) == ["(status)", "#b"] and st.current == 1
  end

  test "commands: text to the window, /join, /me, /msg, /query, /close, long text in pieces" do
    st = session()
    assert {_, [{:message, m}]} = Commands.run(st, "hello")
    assert m =~ "status window"
    assert {_, [{:send, "net", "JOIN #lepton"}]} = Commands.run(st, "/join lepton")
    assert {_, [{:send, "net", "JOIN #k secret"}]} = Commands.run(st, "/j #k secret")
    {st, _} = ev(st, ":me!u@h JOIN #lepton")
    {st, [{:send, "net", "PRIVMSG #lepton :hi all"}]} = Commands.run(st, "hi all")
    assert %{own: true, nick: "me", text: "hi all"} = hd(Session.current(st).lines)
    assert {_, [{:send, "net", "PRIVMSG #lepton /slash"}]} = Commands.run(st, "//slash")
    assert {_, [{:send, "net", "PRIVMSG #lepton :\x01ACTION waves\x01"}]} = Commands.run(st, "/me waves")
    assert {_, [{:send, "net", "PRIVMSG bob :yo there"}]} = Commands.run(st, "/msg bob yo there")
    assert {_, [{:send, "net", "TOPIC #lepton :New topic"}]} = Commands.run(st, "/topic New topic")
    assert {_, [{:send, "net", "MODE #lepton +oo a b"}]} = Commands.run(st, "/op a b")
    assert {_, [{:send, "net", "PART #lepton Leaving"}]} = Commands.run(st, "/part")
    {st2, []} = Commands.run(st, "/query bob")
    assert Session.current(st2).name == "bob" and Session.current(st2).kind == :query
    {st3, [{:send, "net", "PART #lepton Leaving"}]} = Commands.run(st, "/close")
    assert Session.find(st3, "net", "#lepton") == nil
    {_, sends} = Commands.run(st, String.duplicate("word ", 200))
    assert length(sends) == 3 and Enum.all?(sends, fn {:send, _, l} -> byte_size(l) < 512 end)
    assert {_, [:quit | _]} = Commands.run(st, "/quit") |> then(fn {s, [{:quit, m}]} -> {s, [:quit, m]} end)
    assert {_, [{:message, "Unknown command /frob" <> _}]} = Commands.run(st, "/frob")
    assert {_, [{:connect, %{host: "irc.example", port: 6697, tls: true}}]} = Commands.run(st, "/connect irc.example")
    assert {_, [{:connect, %{port: 6667, tls: false}}]} = Commands.run(st, "/connect irc.example -plain")
    {st4, _} = Commands.run(st, "/help")
    assert Enum.any?(Session.current(st4).lines, &(&1.text =~ "/join"))
  end

  test "commands that change the settings: /network and /channel edit the file" do
    home = tmp_dir("irchome")
    ctx = %Lepton.Ctx{env: %{"HOME" => home}, user: nil}
    st = session()
    {_, [{:config, f1}, _]} = Commands.run(st, "/network add lab lab.example 7000")
    Config.edit(ctx, f1)
    {_, [{:config, f2}, _]} = Commands.run(st, "/channel add #elixir lab")
    Config.edit(ctx, f2)
    c = Config.load(ctx)
    assert [%{name: "lab", port: 7000}] = c.networks
    assert c.autojoin == %{"lab" => ["#elixir"]}
    {_, [{:config, f3}, _]} = Commands.run(st, "/network remove lab")
    Config.edit(ctx, f3)
    assert Config.load(ctx).autojoin == %{}
  end

  test "the input line: the shell's keys, history, Tab completion" do
    s = Enum.reduce(String.graphemes("hello world"), %Input{}, fn k, s -> elem(Input.key(s, k), 1) end)
    {:edit, s} = Input.key(s, "C-w")
    assert s.buf == "hello " and s.kill == "world"
    {:edit, s} = Input.key(s, "C-a")
    {:edit, s} = Input.key(s, "C-y")
    assert s.buf == "worldhello " and s.pos == 5
    {:edit, s} = Input.key(s, "C-k")
    assert s.buf == "world"
    {:edit, s} = Input.key(s, "M-b")
    assert s.pos == 0
    {line, s} = Input.take(s)
    assert line == "world" and s.buf == "" and s.hist == ["world"]
    {:edit, s} = Input.key(s, "C-p")
    assert s.buf == "world"
    {:edit, s} = Input.key(s, "C-n")
    assert s.buf == ""
    # Tab: a nick at the start gets ": "; again, the next match
    s = Input.set(s, "jo")
    {:edit, s} = Input.key(s, "TAB", fn -> ["joe", "john", "amy"] end)
    assert s.buf == "joe: "
    {:edit, s} = Input.key(s, "TAB", fn -> ["joe", "john", "amy"] end)
    assert s.buf == "john: "
    s = Input.set(s, "hi am")
    {:edit, s} = Input.key(s, "TAB", fn -> ["joe", "amy"] end)
    assert s.buf == "hi amy "
    assert Input.key(s, "<f5>") == :unbound
  end

  test "wrapping: escapes take no room, the rest of a line is indented" do
    assert UI.wrap("abcdefghijklmno", 10, 2) == ["abcdefghij", "  klmno"]
    # (at a space, when there's one)
    assert UI.wrap("12:00 <bob> one two three four", 20, 12) == ["12:00 <bob> one two", "            three", "            four"]
    [a, b] = UI.wrap("\e[1mabcdefghij\e[0mxyz", 10, 0)
    assert Lepton.Style.strip(a) == "abcdefghij" and Lepton.Style.strip(b) == "xyz"
    # (a style still on carries over to the next row)
    assert [_, "\e[1mk"] = UI.wrap("\e[1mabcdefghijk", 10, 0)
  end

  # A server on this machine, enough of one: registration, JOIN, what's said.
  defp fake_server(test) do
    {:ok, l} = :gen_tcp.listen(0, [:binary, packet: :line, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(l)

    spawn_link(fn ->
      {:ok, s} = :gen_tcp.accept(l)
      serve(s, test, nil)
    end)

    port
  end

  defp serve(s, test, nick) do
    case :gen_tcp.recv(s, 0, 10_000) do
      {:ok, line} ->
        m = Message.parse(line)
        send(test, {:server_got, String.trim(line)})
        put = fn l -> :gen_tcp.send(s, l <> "\r\n") end

        nick =
          case m do
            %{command: "CAP", params: ["LS" | _]} -> put.(":srv CAP * LS :multi-prefix"); nick
            %{command: "CAP", params: ["REQ", caps]} -> put.(":srv CAP * ACK :" <> caps); nick
            # the first nick is taken: the client tries another
            %{command: "NICK", params: [n]} when nick == nil -> put.(":srv 433 * #{n} :Nickname is already in use"); :taken
            %{command: "NICK", params: [n]} -> put.(":srv 001 #{n} :Welcome to the test network #{n}"); put.(":srv 005 #{n} PREFIX=(ov)@+ :are supported"); n
            %{command: "JOIN", params: [c | _]} ->
              put.(":#{nick}!u@h JOIN #{c}")
              put.(":srv 332 #{nick} #{c} :A test channel")
              put.(":srv 353 #{nick} = #{c} :@alice #{nick}")
              put.(":srv 366 #{nick} #{c} :End")
              put.(":alice!a@h PRIVMSG #{c} :welcome #{nick}!")
              nick

            %{command: "PING", params: [t]} -> put.(":srv PONG srv :" <> t); nick
            %{command: "LIST"} ->
              put.(":srv 321 #{nick} Channel :Users Name")
              for {c, n, t} <- [{"#lepton", 12, "Lepton OS"}, {"#rust", 3000, "Rust talk"}, {"#tiny", 2, "shh"}], do: put.(":srv 322 #{nick} #{c} #{n} :#{t}")
              put.(":srv 323 #{nick} :End of /LIST")
              nick
            _ -> nick
          end

        serve(s, test, nick)

      _ ->
        :ok
    end
  end

  test "irc on a terminal: connects, joins, shows what's said, sends what you type, quits" do
    port = fake_server(self())
    home = tmp_dir("ircui")
    {:ok, tty} = Lepton.TTY.start(backend: {Lepton.TTY.Capture, nil})
    ctx = %Lepton.Ctx{cwd: home, env: %{"HOME" => home, "TERM" => "xterm", "NO_COLOR" => "1"}, user: nil, tty: tty, stdin: tty, stdout: tty, stderr: tty}
    # (a log from before: shown, dimmed, when #lepton's window opens)
    File.mkdir_p!(Path.join(home, "irclogs/127.0.0.1"))
    File.write!(Path.join(home, "irclogs/127.0.0.1/#lepton.log"), "2026-11-01 10:00 <old> said before\n")
    task = Task.async(fn -> UI.run(ctx, ["127.0.0.1:#{port}"], nick: "tester", plain: true) end)

    shown = fn ->
      {_, agent} = :sys.get_state(tty).backend
      Lepton.Screen.new(24, 80) |> Lepton.Screen.feed(Lepton.TTY.Capture.output(agent)) |> Lepton.Screen.text()
    end

    type = fn text -> for k <- String.graphemes(text), do: Lepton.TTY.input(tty, k) end

    assert_receive {:server_got, "NICK tester"}, 5000
    assert_receive {:server_got, "NICK tester_"}, 5000
    assert eventually(fn -> shown.() =~ "Welcome to the test network tester_" end, 50)
    type.("/join lepton")
    Lepton.TTY.input(tty, "\r")
    assert_receive {:server_got, "JOIN #lepton"}, 5000
    eventually(fn -> shown.() =~ "<@alice> welcome tester_!" end, 50) || IO.puts(shown.())
    assert shown.() =~ "<@alice> welcome tester_!"
    screen = shown.()
    assert screen =~ "A test channel" and screen =~ "[2:#lepton]" and screen =~ "[#lepton]"
    type.("hello there")
    Lepton.TTY.input(tty, "\r")
    assert_receive {:server_got, "PRIVMSG #lepton :hello there"}, 5000
    assert eventually(fn -> shown.() =~ "<tester_> hello there" end, 50)
    assert shown.() =~ "2026-11-01 10:00 <old> said before"
    # M-1: the status window
    Lepton.TTY.input(tty, "\e1")
    assert eventually(fn -> shown.() =~ "[1:(status)]" end, 50)
    # /list: the channels in fzf, busiest first; Enter joins the one chosen
    type.("/list -min 1")
    Lepton.TTY.input(tty, "\r")
    assert_receive {:server_got, "LIST >1"}, 5000
    assert eventually(fn -> shown.() =~ "3 channels on 127.0.0.1" end, 50)
    assert shown.() =~ ~r/#rust\s+3000\s+Rust talk/
    type.("rust")
    Process.sleep(200)
    Lepton.TTY.input(tty, "\r")
    assert_receive {:server_got, "JOIN #rust"}, 5000
    assert eventually(fn -> shown.() =~ "[3:#rust]" end, 50)
    type.("/quit see you")
    Lepton.TTY.input(tty, "\r")
    assert_receive {:server_got, "QUIT :see you"}, 5000
    assert Task.await(task, 5000) == 0
    # the log: what was said, after what was there
    log = File.read!(Path.join(home, "irclogs/127.0.0.1/#lepton.log"))
    assert log =~ ~r/\A2026-11-01 10:00 <old> said before\n--- Log opened /
    assert log =~ ~r/\d{4}-\d\d-\d\d \d\d:\d\d <tester_> hello there\n/ and log =~ "<@alice> welcome tester_!" and log =~ "--- Log closed"
  end
end

defmodule Lepton.IRCTLSTest do
  use ExUnit.Case

  alias Lepton.Certs
  alias Lepton.IRC.Client

  # A TLS server with a certificate for "localhost": from an authority, or self-signed.
  defp tls_server(issuer, name \\ "localhost") do
    key = Certs.generate_key()
    der = Certs.certificate(key, name, [name], issuer)
    opts = [:binary, packet: :line, active: false, reuseaddr: true, cert: der, key: {:ECPrivateKey, :public_key.der_encode(:ECPrivateKey, key)}]
    {:ok, l} = :ssl.listen(0, opts)
    {:ok, {_, port}} = :ssl.sockname(l)
    test = self()

    spawn_link(fn ->
      {:ok, s} = :ssl.transport_accept(l)

      case :ssl.handshake(s, 5000) do
        {:ok, s} ->
          for _ <- 1..3 do
            case :ssl.recv(s, 0, 5000) do
              {:ok, line} -> if String.starts_with?(line, "USER"), do: :ssl.send(s, ":srv 001 tls :Welcome over TLS\r\n")
              _ -> :ok
            end
          end

          Process.sleep(500)

        _ ->
          send(test, :handshake_failed)
      end
    end)

    port
  end

  test "TLS: the certificate is checked (an authority trusted; a self-signed one isn't, unless insecure)" do
    ca_key = Certs.generate_key()
    ca = {Certs.certificate(ca_key, "Test CA", [], nil, ca: true), ca_key}
    port = tls_server(ca)
    {:ok, c} = Client.start(self(), host: "localhost", port: port, tls: true, nick: "tls", cacerts: [elem(ca, 0)])
    assert_receive {:irc, ^c, {:registered, "tls"}}, 10_000
    assert_receive {:irc, ^c, {:message, %{command: "001", params: ["tls", "Welcome over TLS"]}}}, 5000

    port = tls_server(nil)
    {:ok, c} = Client.start(self(), host: "localhost", port: port, tls: true, nick: "tls")
    assert_receive {:irc, ^c, {:closed, why}}, 10_000
    assert why =~ "TLS: the server's certificate"

    port = tls_server(nil)
    {:ok, c} = Client.start(self(), host: "localhost", port: port, tls: true, insecure: true, nick: "tls")
    assert_receive {:irc, ^c, {:registered, "tls"}}, 10_000
  end

  # A SOCKS5 proxy that resolves names itself (as Tor does): every name is this machine.
  defp socks5h(test) do
    {:ok, l} = :gen_tcp.listen(0, [:binary, active: false, packet: :raw, reuseaddr: true, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(l)

    spawn_link(fn ->
      {:ok, c} = :gen_tcp.accept(l)
      {:ok, <<5, n>>} = :gen_tcp.recv(c, 2)
      {:ok, _} = :gen_tcp.recv(c, n)
      :gen_tcp.send(c, <<5, 0>>)
      {:ok, <<5, 1, 0, 3, len>>} = :gen_tcp.recv(c, 5)
      {:ok, name} = :gen_tcp.recv(c, len)
      {:ok, <<p::16>>} = :gen_tcp.recv(c, 2)
      send(test, {:socks5h, name, p})
      {:ok, up} = :gen_tcp.connect(~c"127.0.0.1", p, [:binary, active: false])
      :gen_tcp.send(c, <<5, 0, 0, 1, 0, 0, 0, 0, 0, 0>>)
      Lepton.Proxy.splice(c, up)
    end)

    port
  end

  test "through a SOCKS proxy (all_proxy: Tor's, say), names resolved by it; TLS inside" do
    ca_key = Certs.generate_key()
    ca = {Certs.certificate(ca_key, "Test CA", [], nil, ca: true), ca_key}
    port = tls_server(ca, "irc.example.test")
    proxy = socks5h(self())
    env = %{"all_proxy" => "socks5h://127.0.0.1:#{proxy}"}
    {:ok, c} = Client.start(self(), host: "irc.example.test", port: port, tls: true, nick: "tls", cacerts: [elem(ca, 0)], env: env)
    assert_receive {:socks5h, "irc.example.test", ^port}, 10_000
    assert_receive {:irc, ^c, {:registered, "tls"}}, 10_000
  end

  @tag :network
  test "TLS to a real network: Libera.Chat" do
    # (up to three tries: a server out there, reached over whatever network the machine has)
    registered =
      Enum.find_value(1..3, fn _ ->
        {:ok, c} = Client.start(self(), host: "irc.libera.chat", port: 6697, tls: true, nick: "lepton#{:rand.uniform(99999)}")

        receive do
          {:irc, ^c, {:registered, nick}} -> Client.quit(c, "test"); nick
          {:irc, ^c, {:closed, _}} -> nil
        after
          30_000 -> Client.quit(c, "test"); nil
        end
      end)

    assert registered
  end
end

defmodule Lepton.IRCCertTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Certs
  alias Lepton.IRC.{Cert, Client, Config}

  test "irc cert: a key and certificate, yours only; the settings line; its fingerprints" do
    home = tmp_dir("irccert")
    env = [env: %{"HOME" => home}, cwd: home]
    assert {out, 0} = sh("irc cert libera -n dan", env)
    path = Path.join(home, ".config/lepton/irc-certs/libera.pem")
    assert out =~ "Made #{path}" and out =~ ~r/SHA-512  [0-9a-f]{128}/ and out =~ "/msg NickServ CERT ADD"
    assert Bitwise.band(File.stat!(path).mode, 0o777) == 0o600
    assert {:ok, [cert: der, key: {:ECPrivateKey, _}]} = Cert.ssl_opts(path)
    assert out =~ Cert.fingerprints(der).sha512
    # a client's certificate: clientAuth, the nick as its name
    {:Certificate, tbs, _, _} = :public_key.der_decode(:Certificate, der)
    assert inspect(tbs) =~ "dan"
    c = Config.load(%Lepton.Ctx{env: %{"HOME" => home}, user: nil})
    assert c.certs == %{"libera" => path}
    assert Config.client_opts(c, Config.network(c, "libera"))[:cert] == path
    # again: the same one (--new makes another)
    assert {out, 0} = sh("irc cert libera", env)
    assert out =~ "Using #{path}" and out =~ Cert.fingerprints(der).sha512
    assert {_, 0} = sh("irc cert libera --new", env)
    refute elem(Cert.ssl_opts(path), 1)[:cert] == der
    assert {_, 2} = sh("irc cert 2>&1", env)
    # files that won't do
    bad = Path.join(home, "bad.pem")
    File.write!(bad, Certs.cert_pem(der))
    assert {:error, why} = Cert.ssl_opts(bad)
    assert why =~ "no private key in it"
    assert Config.parse("cert oftc ~/k.pem").certs == %{"oftc" => "~/k.pem"}
    # a network that always goes through Tor
    t = Config.parse("network libera-tor palladium.libera.chat 6697 tor")
    n = Config.network(t, "libera-tor")
    assert n.tor and n.tls and not n.insecure
    assert Config.client_opts(t, n, %{"HOME" => "/h"})[:env]["all_proxy"] == "socks5h://127.0.0.1:9050"
    refute Config.client_opts(t, Config.network(Config.parse(""), "libera"))[:env]["all_proxy"]
    assert Config.client_opts(Config.parse("cert oftc ~/k.pem"), %{name: "oftc", host: "h", port: 1, tls: true, insecure: false}, %{"HOME" => "/home/x"})[:cert] == "/home/x/k.pem"
  end

  # A TLS server that asks for a client certificate, and SASL EXTERNAL.
  defp certfp_server(test) do
    ca_key = Certs.generate_key()
    ca = {Certs.certificate(ca_key, "Test CA", [], nil, ca: true), ca_key}
    key = Certs.generate_key()
    der = Certs.certificate(key, "localhost", ["localhost"], ca)
    accept_any = {fn _, _, s -> {:valid, s} end, nil}
    opts = [:binary, packet: :line, active: false, reuseaddr: true, cert: der, key: {:ECPrivateKey, :public_key.der_encode(:ECPrivateKey, key)}, verify: :verify_peer, cacerts: [elem(ca, 0)], fail_if_no_peer_cert: true, verify_fun: accept_any]
    {:ok, l} = :ssl.listen(0, opts)
    {:ok, {_, port}} = :ssl.sockname(l)

    spawn_link(fn ->
      {:ok, s} = :ssl.transport_accept(l)
      {:ok, s} = :ssl.handshake(s, 5000)
      {:ok, peer} = :ssl.peercert(s)
      send(test, {:peer_cert, peer})
      serve(s, test)
    end)

    {port, elem(ca, 0)}
  end

  defp serve(s, test) do
    case :ssl.recv(s, 0, 5000) do
      {:ok, line} ->
        line = String.trim(line)
        send(test, {:got, line})
        put = &:ssl.send(s, &1 <> "\r\n")

        case line do
          "CAP LS" <> _ -> put.(":srv CAP * LS :sasl=PLAIN,EXTERNAL")
          "CAP REQ :sasl" -> put.(":srv CAP * ACK :sasl")
          "CAP REQ sasl" -> put.(":srv CAP * ACK :sasl")
          "AUTHENTICATE EXTERNAL" -> put.("AUTHENTICATE +")
          "AUTHENTICATE +" -> put.(":srv 900 key key!u@h key :You are now logged in as key"); put.(":srv 903 key :SASL authentication successful")
          "CAP END" -> put.(":srv 001 key :Welcome")
          _ -> :ok
        end

        serve(s, test)

      _ ->
        :ok
    end
  end

  test "SASL EXTERNAL: the certificate in the TLS connection, then AUTHENTICATE EXTERNAL and +" do
    home = tmp_dir("irccertfp")
    path = Path.join(home, "key.pem")
    {:ok, der} = Cert.create(%Lepton.Ctx{env: %{"HOME" => home}, user: nil}, path, "key")
    {port, ca} = certfp_server(self())
    {:ok, c} = Client.start(self(), host: "localhost", port: port, tls: true, nick: "key", cert: path, cacerts: [ca])
    assert_receive {:peer_cert, ^der}, 10_000
    assert_receive {:got, "AUTHENTICATE EXTERNAL"}, 5000
    assert_receive {:got, "AUTHENTICATE +"}, 5000
    assert_receive {:irc, ^c, {:registered, "key"}}, 5000
    refute_received {:irc, ^c, {:status, "SASL login failed" <> _}}
  end
end

defmodule Lepton.IRCReconnectTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.IRC.{Client, Message, UI}

  defp eventually(fun, tries) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(100); eventually(fun, tries - 1)
    end
  end

  # A server for `plan`'s connections, one after another: for each, :pong
  # (answers PINGs) or :silent (never does), and :drop_after_join (closes
  # the connection once the client has joined a channel).
  defp server(test, plan) do
    {:ok, l} = :gen_tcp.listen(0, [:binary, packet: :line, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(l)

    spawn_link(fn ->
      for {how, n} <- Enum.with_index(plan, 1) do
        {:ok, s} = :gen_tcp.accept(l)
        send(test, {:accepted, n})
        serve(s, test, how, n)
      end

      Process.sleep(:infinity)
    end)

    port
  end

  defp serve(s, test, how, n) do
    case :gen_tcp.recv(s, 0, 20_000) do
      {:ok, line} ->
        line = String.trim(line)
        send(test, {:got, n, line})
        put = &:gen_tcp.send(s, &1 <> "\r\n")
        m = Message.parse(line)

        case {m.command, how} do
          {"NICK", _} -> put.(":srv 001 #{hd(m.params)} :Welcome #{n}")
          {"PING", :pong} -> put.(":srv PONG srv :" <> List.last(m.params))
          {"JOIN", :drop_after_join} -> put.(":t!u@h JOIN #{hd(m.params)}"); Process.sleep(100); :gen_tcp.close(s)
          {"JOIN", _} -> put.(":t!u@h JOIN #{hd(m.params)}")
          _ -> :ok
        end

        if m.command == "JOIN" and how == :drop_after_join, do: :ok, else: serve(s, test, how, n)

      _ ->
        :ok
    end
  end

  test "keep-alive: a PING when it's quiet; no answer, the connection is called dead" do
    port = server(self(), [:silent])
    {:ok, c} = Client.start(self(), host: "127.0.0.1", port: port, tls: false, nick: "t", ping_after: 300, ping_timeout: 400, tick: 50)
    assert_receive {:irc, ^c, {:registered, "t"}}, 5000
    assert_receive {:got, 1, "PING :lepton-" <> _}, 3000
    assert_receive {:irc, ^c, {:closed, why}}, 3000
    assert why =~ "ping timeout"

    port = server(self(), [:pong])
    {:ok, c} = Client.start(self(), host: "127.0.0.1", port: port, tls: false, nick: "t", ping_after: 200, ping_timeout: 300, tick: 50)
    assert_receive {:irc, ^c, {:registered, "t"}}, 5000
    assert_receive {:got, 1, "PING :lepton-" <> _}, 3000
    # answered: still there, pinging again when it's quiet again
    assert_receive {:got, 1, "PING :lepton-" <> _}, 3000
    refute_received {:irc, ^c, {:closed, _}}
    Client.quit(c)
  end

  test "irc reconnects when the connection is lost, and rejoins its channels; /disconnect stops it" do
    port = server(self(), [:drop_after_join, :drop_after_join, :pong])
    home = tmp_dir("ircre")
    {:ok, tty} = Lepton.TTY.start(backend: {Lepton.TTY.Capture, nil})
    ctx = %Lepton.Ctx{cwd: home, env: %{"HOME" => home, "TERM" => "xterm", "NO_COLOR" => "1"}, user: nil, tty: tty, stdin: tty, stdout: tty, stderr: tty}
    task = Task.async(fn -> UI.run(ctx, ["127.0.0.1:#{port}"], nick: "t", plain: true, retry_delays: [5000]) end)

    shown = fn ->
      {_, agent} = :sys.get_state(tty).backend
      Lepton.Screen.new(24, 100) |> Lepton.Screen.feed(Lepton.TTY.Capture.output(agent)) |> Lepton.Screen.text()
    end

    count = fn text -> length(String.split(shown.(), text)) - 1 end
    type = fn text -> for k <- String.graphemes(text <> "\r"), do: Lepton.TTY.input(tty, k) end

    assert_receive {:got, 1, "NICK t"}, 5000
    assert eventually(fn -> shown.() =~ "Welcome 1" end, 50)
    type.("/join #lepton")
    assert_receive {:got, 1, "JOIN #lepton"}, 5000
    # dropped: said in the channel's window; the wait counts down in the status bar
    assert eventually(fn -> shown.() =~ "Disconnected: the server closed the connection" end, 50)
    assert eventually(fn -> shown.() =~ ~r/127\.0\.0\.1: reconnecting in [1-5] s/ end, 30)
    # then connected again, and #lepton joined again, by itself
    assert_receive {:accepted, 2}, 15_000
    assert_receive {:got, 2, "JOIN #lepton"}, 5000
    Lepton.TTY.input(tty, "\e1")
    assert eventually(fn -> shown.() =~ "Welcome 2" end, 50)
    assert shown.() =~ "Reconnecting to 127.0.0.1 in 5 s (try 1;"
    # dropped again (in again in between: the waits start over); /disconnect calls it off
    assert eventually(fn -> count.("Reconnecting to 127.0.0.1 in 5 s (try 1;") == 2 end, 50)
    type.("/disconnect 127.0.0.1")
    assert eventually(fn -> shown.() =~ "Stopped reconnecting to 127.0.0.1" end, 30)
    refute_receive {:accepted, 3}, 6000
    type.("/quit bye")
    assert Task.await(task, 5000) == 0
  end
end
