defmodule Lepton.IRC.Commands do
  @moduledoc """
  What a line typed in `irc` does: text goes to the window's channel or
  person; a line starting with `/` is a command (`//` sends a line that
  starts with `/`). Returns `{session, effects}` (see `Lepton.IRC.Session`).
  """

  alias Lepton.IRC.{Config, Message, Session}

  # {name, aliases, usage, what it does}: /help shows them.
  @commands [
    {"connect", ["server"], "/connect [NETWORK | HOST[:PORT]] [-plain]", "connect to a network (named in your settings) or a server"},
    {"disconnect", [], "/disconnect [NETWORK] [MESSAGE]", "leave the window's network (or NETWORK), or stop reconnecting to it"},
    {"reconnect", [], "/reconnect [NETWORK]", "disconnect and connect again"},
    {"join", ["j"], "/join CHANNEL [KEY]", "join a channel (and go to its window)"},
    {"part", ["leave"], "/part [CHANNEL] [MESSAGE]", "leave a channel (this one)"},
    {"msg", ["m"], "/msg NICK|CHANNEL TEXT", "send a message"},
    {"query", ["q"], "/query NICK [TEXT]", "open a window to talk with NICK"},
    {"me", ["action"], "/me TEXT", "an action: * you TEXT"},
    {"notice", [], "/notice NICK|CHANNEL TEXT", "send a notice"},
    {"nick", [], "/nick NEW", "change your nick"},
    {"topic", ["t"], "/topic [TEXT]", "show or change the channel's topic"},
    {"names", ["n"], "/names [CHANNEL]", "the channel's nicks"},
    {"whois", ["wi"], "/whois NICK", "who NICK is"},
    {"away", [], "/away [MESSAGE]", "mark yourself away (without a message: back)"},
    {"mode", [], "/mode [TARGET] MODES [ARGS]", "change a channel's or your modes"},
    {"op", [], "/op NICK...", "give NICK operator status (+o)"},
    {"deop", [], "/deop NICK...", "take it away (-o)"},
    {"voice", [], "/voice NICK...", "give NICK voice (+v)"},
    {"kick", ["k"], "/kick NICK [REASON]", "kick NICK out of the channel"},
    {"invite", [], "/invite NICK [CHANNEL]", "invite NICK to the channel"},
    {"ctcp", [], "/ctcp NICK COMMAND [ARGS]", "a CTCP request (VERSION, PING, TIME)"},
    {"list", [], "/list [-min N] [PATTERN...]", "the server's channels, busiest first, in fzf: Enter joins one"},
    {"log", [], "/log [on | off | search WORDS]", "this window's log: where it is, keep it or not; search every log (fzf)"},
    {"quote", ["raw"], "/quote LINE", "send LINE to the server as it is"},
    {"window", ["win"], "/window N | close | next | prev", "go to window N, close this one"},
    {"go", [], "/go NAME", "go to the window whose name matches NAME"},
    {"close", ["wc"], "/close", "close this window (leaving its channel)"},
    {"clear", ["c"], "/clear", "empty this window"},
    {"network", [], "/network [list | add NAME HOST [PORT] [plain] | remove NAME]", "the networks in your settings"},
    {"channel", [], "/channel [list | add CHANNEL NETWORK | remove CHANNEL NETWORK]", "channels joined when you connect"},
    {"help", ["h"], "/help [COMMAND]", "the commands, or one"},
    {"quit", ["exit"], "/quit [MESSAGE]", "leave every network and quit irc"}
  ]

  def commands, do: @commands

  @doc "Every command name, for completion."
  def names, do: Enum.flat_map(@commands, fn {n, a, _, _} -> [n | a] end) |> Enum.sort()

  @doc "Run a line typed in the current window."
  def run(st, line) do
    cond do
      String.starts_with?(line, "//") -> say(st, String.slice(line, 1..-1//1))
      String.starts_with?(line, "/") ->
        [cmd | rest] = String.split(String.slice(line, 1..-1//1), " ", parts: 2)
        command(canonical(String.downcase(cmd)), String.trim(Enum.join(rest)), st)

      String.trim(line) == "" -> {st, []}
      true -> say(st, line)
    end
  end

  defp canonical(cmd) do
    Enum.find_value(@commands, cmd, fn {n, aliases, _, _} -> if cmd == n or cmd in aliases, do: n end)
  end

  # Text: to the window's channel or person.
  defp say(st, text) do
    w = Session.current(st)

    cond do
      w.kind == :status -> {st, [{:message, "This is the status window: /join a channel, /query someone, or /msg NICK TEXT"}]}
      not up?(st, w.net) -> {st, [{:message, "Not connected to #{w.net}: /connect #{w.net}"}]}
      true -> privmsg(st, w.net, w.name, text, :msg)
    end
  end

  # Send a PRIVMSG (or an action) and show it, as you said it.
  defp privmsg(st, net, target, text, kind) do
    wire = if kind == :action, do: Message.action(text), else: text
    sends = for chunk <- split_text(wire), do: {:send, net, Message.build("PRIVMSG", [target, chunk])}

    st =
      case Session.find(st, net, target) do
        nil -> Session.add(st, st.current, %{kind: :info, text: "-> *#{target}* #{text}"}, 0)
        i ->
          prefix = Session.top_prefix(Map.get(Enum.at(st.windows, i).names, Session.nick(st, net), ""), Session.net(st, net))
          Session.add(st, i, %{kind: kind, nick: Session.nick(st, net), prefix: prefix, text: text, own: true}, 0)
      end

    {st, sends}
  end

  # A line is at most 512 bytes with its prefix: long text goes in pieces.
  defp split_text(text, max \\ 400) do
    if byte_size(text) <= max do
      [text]
    else
      {chunk, rest} = take_bytes(String.graphemes(text), max, [])
      # (at a space, if there's one near the end)
      {chunk, rest} =
        case :binary.matches(chunk, " ") do
          [] -> {chunk, rest}
          ms ->
            {at, _} = List.last(ms)
            if at > max - 80, do: {binary_part(chunk, 0, at), binary_part(chunk, at + 1, byte_size(chunk) - at - 1) <> rest}, else: {chunk, rest}
        end

      [chunk | split_text(rest, max)]
    end
  end

  defp take_bytes([], _n, acc), do: {IO.iodata_to_binary(Enum.reverse(acc)), ""}

  defp take_bytes([g | rest] = all, n, acc) do
    if byte_size(g) > n, do: {IO.iodata_to_binary(Enum.reverse(acc)), Enum.join(all)}, else: take_bytes(rest, n - byte_size(g), [g | acc])
  end

  defp up?(st, net), do: match?(%{up: true}, Session.net(st, net))

  # The network a command is for: the window's, else the only one connected.
  defp net_here(st) do
    case Session.current(st).net do
      nil ->
        case for({n, %{client: c}} <- st.nets, c != nil, do: n) do
          [n] -> n
          _ -> nil
        end

      n -> n
    end
  end

  # Commands that need a connection: `fun` gets the network.
  defp on_net(st, fun) do
    case net_here(st) do
      nil -> {st, [{:message, "Not connected: /connect NETWORK (or go to its window)"}]}
      net -> if up?(st, net), do: fun.(net), else: {st, [{:message, "Not connected to #{net} yet"}]}
    end
  end

  defp send_raw(st, net, cmd, params), do: {st, [{:send, net, Message.build(cmd, params)}]}

  # -- the commands ---------------------------------------------------------

  defp command("connect", "", st) do
    nets = Enum.map_join(st.config.networks, ", ", & &1.name)
    {st, [{:message, "/connect NETWORK (#{nets}) or /connect HOST[:PORT]"}]}
  end

  defp command("connect", args, st) do
    {plain, words} = Enum.split_with(String.split(args), &(&1 in ["-plain", "-notls"]))

    case words do
      [target | _] ->
        n = Config.target(st.config, target, if(plain != [], do: [tls: false], else: []))
        n = if plain != [], do: %{n | tls: false, port: if(n.port == 6697, do: 6667, else: n.port)}, else: n

        case Session.net(st, n.name) do
          %{client: c} when c != nil -> {st, [{:message, "Already connected to #{n.name}: /reconnect #{n.name}"}]}
          _ -> {st, [{:connect, n}]}
        end

      [] ->
        command("connect", "", st)
    end
  end

  defp command("disconnect", args, st) do
    {net, msg} = net_arg(st, args)

    # (also while it's waiting to reconnect: that stops)
    case Session.net(st, net) do
      %{} -> {st, [{:disconnect, net, if(msg == "", do: "Leaving", else: msg)}]}
      _ -> {st, [{:message, "Not connected#{if net, do: " to " <> net, else: ""}"}]}
    end
  end

  defp command("reconnect", args, st) do
    {net, _} = net_arg(st, args)

    case net && Session.net(st, net) do
      nil -> {st, [{:message, "Which network? /reconnect NETWORK"}]}
      n -> {st, (if n.client, do: [{:disconnect, net, "Reconnecting"}], else: []) ++ [{:connect, n.network}]}
    end
  end

  defp command("join", "", st), do: {st, [{:message, "/join CHANNEL"}]}

  defp command("join", args, st) do
    on_net(st, fn net ->
      [chan | key] = String.split(args)
      chan = if Session.channel?(st, net, chan), do: chan, else: "#" <> chan

      i = Session.find(st, net, chan)

      if i && Enum.at(st.windows, i).joined,
        do: {Session.switch(st, i), []},
        else: send_raw(st, net, "JOIN", [chan | key])
    end)
  end

  defp command("part", args, st) do
    on_net(st, fn net ->
      w = Session.current(st)
      {chan, msg} =
        case String.split(args, " ", parts: 2) do
          [c | rest] when c != "" -> if Session.channel?(st, net, c), do: {c, Enum.join(rest)}, else: {w.name, args}
          _ -> {w.name, ""}
        end

      if Session.channel?(st, net, chan), do: send_raw(st, net, "PART", [chan, if(msg == "", do: "Leaving", else: msg)]), else: {st, [{:message, "Not a channel: /part CHANNEL"}]}
    end)
  end

  defp command("msg", args, st) do
    case String.split(args, " ", parts: 2) do
      [target, text] when text != "" -> on_net(st, &privmsg(st, &1, target, text, :msg))
      _ -> {st, [{:message, "/msg NICK|CHANNEL TEXT"}]}
    end
  end

  defp command("query", "", st), do: {st, [{:message, "/query NICK"}]}

  defp command("query", args, st) do
    on_net(st, fn net ->
      [nick | text] = String.split(args, " ", parts: 2)
      {st, i} = Session.ensure(st, net, nick, :query)
      st = Session.switch(st, i)
      if text != [] and hd(text) != "", do: privmsg(st, net, nick, hd(text), :msg), else: {st, []}
    end)
  end

  defp command("me", text, st) do
    w = Session.current(st)

    cond do
      w.kind == :status -> {st, [{:message, "/me works in a channel's or a person's window"}]}
      not up?(st, w.net) -> {st, [{:message, "Not connected to #{w.net}"}]}
      true -> privmsg(st, w.net, w.name, text, :action)
    end
  end

  defp command("notice", args, st) do
    case String.split(args, " ", parts: 2) do
      [target, text] ->
        on_net(st, fn net ->
          st = Session.add(st, st.current, %{kind: :info, text: "-> -#{target}- #{text}"}, 0)
          send_raw(st, net, "NOTICE", [target, text])
        end)

      _ -> {st, [{:message, "/notice NICK|CHANNEL TEXT"}]}
    end
  end

  defp command("nick", "", st), do: {st, [{:message, "/nick NEW"}]}
  defp command("nick", args, st), do: on_net(st, &send_raw(st, &1, "NICK", [hd(String.split(args))]))

  defp command("topic", args, st) do
    w = Session.current(st)

    cond do
      w.kind != :channel -> {st, [{:message, "/topic works in a channel's window"}]}
      args == "" -> {Session.add(st, st.current, %{kind: :topic, text: "Topic for #{w.name}: #{w.topic || "(none)"}"}, 0), []}
      true -> on_net(st, &send_raw(st, &1, "TOPIC", [w.name, args]))
    end
  end

  defp command("names", args, st) do
    w = Session.current(st)
    chan = if args == "", do: w.name, else: args

    case Session.find(st, w.net, chan) do
      i when is_integer(i) and w.net != nil ->
        cw = Enum.at(st.windows, i)
        names = Session.sorted_names(cw, Session.net(st, w.net))
        line = "#{chan}: " <> if(names == [], do: "(nobody)", else: Enum.join(names, " "))
        {Session.add(st, st.current, %{kind: :info, text: line}, 0), []}

      _ ->
        on_net(st, &send_raw(st, &1, "NAMES", [chan]))
    end
  end

  defp command("whois", "", st), do: {st, [{:message, "/whois NICK"}]}
  defp command("whois", args, st), do: on_net(st, &send_raw(st, &1, "WHOIS", [hd(String.split(args))]))

  defp command("away", "", st), do: on_net(st, &send_raw(st, &1, "AWAY", []))
  defp command("away", msg, st), do: on_net(st, &send_raw(st, &1, "AWAY", [msg]))

  defp command("mode", "", st), do: {st, [{:message, "/mode [TARGET] MODES [ARGS]"}]}

  defp command("mode", args, st) do
    on_net(st, fn net ->
      words = String.split(args)
      w = Session.current(st)

      words =
        case words do
          [<<s, _::binary>> | _] when s in [?+, ?-] -> [if(w.kind == :channel, do: w.name, else: Session.nick(st, net)) | words]
          _ -> words
        end

      {st, [{:send, net, Enum.join(["MODE" | words], " ")}]}
    end)
  end

  defp command(cmd, args, st) when cmd in ["op", "deop", "voice"] do
    w = Session.current(st)
    nicks = String.split(args)
    {sign, mode} = %{"op" => {"+", "o"}, "deop" => {"-", "o"}, "voice" => {"+", "v"}}[cmd]

    cond do
      w.kind != :channel -> {st, [{:message, "/#{cmd} works in a channel's window"}]}
      nicks == [] -> {st, [{:message, "/#{cmd} NICK..."}]}
      true -> on_net(st, &send_raw(st, &1, "MODE", [w.name, sign <> String.duplicate(mode, length(nicks)) | nicks]))
    end
  end

  defp command("kick", args, st) do
    w = Session.current(st)

    case String.split(args, " ", parts: 2) do
      [nick | why] when nick != "" and w.kind == :channel -> on_net(st, &send_raw(st, &1, "KICK", [w.name, nick, Enum.join(why)]))
      _ -> {st, [{:message, "/kick NICK [REASON], in a channel's window"}]}
    end
  end

  defp command("invite", args, st) do
    w = Session.current(st)

    case String.split(args) do
      [nick, chan] -> on_net(st, &send_raw(st, &1, "INVITE", [nick, chan]))
      [nick] when w.kind == :channel -> on_net(st, &send_raw(st, &1, "INVITE", [nick, w.name]))
      _ -> {st, [{:message, "/invite NICK [CHANNEL]"}]}
    end
  end

  defp command("ctcp", args, st) do
    case String.split(args, " ", parts: 3) do
      [nick, cmd | rest] ->
        cmd = String.upcase(cmd)
        rest = if cmd == "PING" and rest == [], do: [Integer.to_string(System.os_time(:millisecond))], else: rest
        body = Enum.join([cmd | rest], " ")
        on_net(st, fn net ->
          st = Session.add(st, st.current, %{kind: :info, text: "CTCP #{cmd} to #{nick}"}, 0)
          send_raw(st, net, "PRIVMSG", [nick, <<1>> <> body <> <<1>>])
        end)

      _ -> {st, [{:message, "/ctcp NICK COMMAND [ARGS]"}]}
    end
  end

  # /list: the server sends every channel (filtered by it: more than N
  # people, names matching PATTERN); the program shows them when they're in.
  defp command("list", args, st) do
    on_net(st, fn net ->
      case list_filters(String.split(args), []) do
        {:error, msg} ->
          {st, [{:message, msg}]}

        filters ->
          line = if filters == [], do: "LIST", else: "LIST " <> Enum.join(filters, ",")
          st = %{st | listing: Map.put(st.listing, net, [])}
          {st, [{:send, net, line}, {:message, "Asking #{net} for its channels (thousands on a big network: up to half a minute)..."}]}
      end
    end)
  end

  defp command("log", args, st) do
    w = Session.current(st)

    case String.split(args, " ", parts: 2) do
      ["search" | words] -> {st, [{:log_search, Enum.join(words)}]}
      [v] when v in ["on", "off"] and w.kind in [:channel, :query] ->
        st = Session.update_window(st, st.current, &%{&1 | log: v == "on"})
        {st, [{:message, "#{w.name}: #{if v == "on", do: "logged", else: "not logged"} (from now on, while irc runs; log on|off in the settings: every window)"}]}

      [v] when v in ["on", "off"] -> {st, [{:message, "/log on|off works in a channel's or a person's window"}]}
      [""] -> {st, [{:log_status}]}
      _ -> {st, [{:message, "/log [on | off | search WORDS]"}]}
    end
  end

  defp command("quote", "", st), do: {st, [{:message, "/quote LINE"}]}
  defp command("quote", line, st), do: on_net(st, &{st, [{:send, &1, line}]})

  defp command("window", args, st) do
    case String.downcase(args) do
      "close" -> command("close", "", st)
      "next" -> {Session.switch(st, rem(st.current + 1, length(st.windows))), []}
      "prev" -> {Session.switch(st, rem(st.current - 1 + length(st.windows), length(st.windows))), []}
      "list" -> list_windows(st)
      "" -> list_windows(st)
      n ->
        case Integer.parse(n) do
          {i, ""} when i >= 1 and i <= length(st.windows) -> {Session.switch(st, i - 1), []}
          _ -> {st, [{:message, "No window #{args}"}]}
        end
    end
  end

  defp command("go", "", st), do: {st, [{:message, "/go NAME (or C-x b)"}]}

  defp command("go", name, st) do
    case Session.go(st, name) do
      nil -> {st, [{:message, "No window matches #{name}"}]}
      i -> {Session.switch(st, i), []}
    end
  end

  defp command("close", _args, st) do
    w = Session.current(st)

    cond do
      w.kind == :status -> {st, [{:message, "The status window stays (/quit leaves irc)"}]}
      w.kind == :channel and w.joined and up?(st, w.net) -> {Session.close(st, st.current), [{:send, w.net, Message.build("PART", [w.name, "Leaving"])}]}
      true -> {Session.close(st, st.current), []}
    end
  end

  defp command("clear", _args, st), do: {Session.update_window(st, st.current, &%{&1 | lines: [], scroll: 0, mark: nil, count: 0}), []}

  defp command("network", args, st) do
    case String.split(args) do
      w when w in [[], ["list"]] ->
        lines =
          for n <- st.config.networks do
            state = case Session.net(st, n.name) do
              %{up: true, nick: nick} -> "connected as #{nick}"
              %{client: c} when c != nil -> "connecting"
              _ -> "not connected"
            end

            "  #{n.name}: #{n.host}:#{n.port}#{if n.tls, do: " (TLS)", else: " (plain)"}#{if Map.get(n, :tor), do: " through Tor", else: ""}, #{state}" <>
              case st.config.autojoin[n.name] do
                nil -> ""
                chans -> "; joins #{Enum.join(chans, " ")}"
              end
          end

        {Enum.reduce(["Networks (/connect NAME):" | lines], st, &Session.add(&2, &2.current, %{kind: :info, text: &1}, 0)), []}

      ["add", name, host | rest] ->
        line = Enum.join(["network", name, host | rest], " ")
        {st, [{:config, fn lines -> Enum.reject(lines, &match?(["network", ^name | _], String.split(&1))) ++ [line] end}, {:message, "Added network #{name} (/connect #{name})"}]}

      ["remove", name] ->
        {st, [{:config, fn lines -> Enum.reject(lines, &(Enum.take(String.split(&1), 2) in [["network", name], ["autojoin", name], ["autoconnect", name]])) end}, {:message, "Removed network #{name}"}]}

      _ -> {st, [{:message, "/network [list | add NAME HOST [PORT] [plain] | remove NAME]"}]}
    end
  end

  defp command("channel", args, st) do
    case String.split(args) do
      w when w in [[], ["list"]] ->
        lines = for {net, chans} <- st.config.autojoin, do: "  #{net}: #{Enum.join(chans, " ")}"
        lines = if lines == [], do: ["  none (/channel add CHANNEL NETWORK)"], else: lines
        {Enum.reduce(["Channels joined on connecting:" | lines], st, &Session.add(&2, &2.current, %{kind: :info, text: &1}, 0)), []}

      ["add" | rest] when rest != [] ->
        {chan, net} = chan_net(st, rest)
        if net, do: {st, [{:config, &autojoin(&1, net, chan, :add)}, {:message, "#{chan} is joined whenever you connect to #{net}"}]}, else: {st, [{:message, "/channel add CHANNEL NETWORK"}]}

      ["remove" | rest] when rest != [] ->
        {chan, net} = chan_net(st, rest)
        if net, do: {st, [{:config, &autojoin(&1, net, chan, :remove)}, {:message, "#{chan} is no longer joined on connecting to #{net}"}]}, else: {st, [{:message, "/channel remove CHANNEL NETWORK"}]}

      _ -> {st, [{:message, "/channel [list | add CHANNEL NETWORK | remove CHANNEL NETWORK]"}]}
    end
  end

  defp command("help", "", st) do
    lines =
      ["Commands (/help COMMAND for one; keys: man irc):"] ++
        for({n, aliases, _usage, what} <- @commands, do: "  /#{String.pad_trailing(n, 11)} #{what}" <> if(aliases != [], do: " (also /" <> Enum.join(aliases, ", /") <> ")", else: ""))

    {Enum.reduce(lines, st, &Session.add(&2, &2.current, %{kind: :info, text: &1}, 0)), []}
  end

  defp command("help", name, st) do
    case Enum.find(@commands, fn {n, _, _, _} -> n == canonical(String.downcase(String.trim_leading(name, "/"))) end) do
      nil -> {st, [{:message, "No command /#{name} (/help lists them)"}]}
      {_, _, usage, what} -> {st |> Session.add(st.current, %{kind: :info, text: usage}, 0) |> then(&Session.add(&1, &1.current, %{kind: :info, text: "  " <> what}, 0)), []}
    end
  end

  defp command("quit", msg, st), do: {st, [{:quit, if(msg == "", do: "Leaving", else: msg)}]}

  defp command(cmd, _args, st), do: {st, [{:message, "Unknown command /#{cmd} (/help lists them; /quote sends a raw line)"}]}

  defp list_filters([], acc), do: Enum.reverse(acc)

  defp list_filters([flag, n | rest], acc) when flag in ["-min", "-minusers"] do
    case Integer.parse(n) do
      {n, ""} when n >= 0 -> list_filters(rest, [">#{n}" | acc])
      _ -> {:error, "/list -min N: N is a number of people"}
    end
  end

  defp list_filters(["-" <> _ = flag | _], _acc), do: {:error, "/list: no option #{flag} (/list [-min N] [PATTERN...])"}
  defp list_filters([pattern | rest], acc), do: list_filters(rest, [pattern | acc])

  defp list_windows(st) do

    lines = for {w, i} <- Enum.with_index(st.windows), do: "  #{i + 1}: #{w.name}#{if w.net, do: " (#{w.net})", else: ""}"
    {Enum.reduce(["Windows (M-1..M-0, /window N):" | lines], st, &Session.add(&2, &2.current, %{kind: :info, text: &1}, 0)), []}
  end

  defp net_arg(st, args) do
    case String.split(args, " ", parts: 2) do
      [first | rest] when first != "" ->
        if Session.net(st, first) || Config.network(st.config, first), do: {first, Enum.join(rest)}, else: {net_here(st), args}

      _ -> {net_here(st), ""}
    end
  end

  defp chan_net(st, [chan]), do: {chan, net_here(st)}
  defp chan_net(_st, [chan, net | _]), do: {chan, net}

  defp autojoin(lines, net, chan, op) do
    {mine, others} = Enum.split_with(lines, &match?(["autojoin", ^net | _], String.split(&1)))
    chans = Enum.flat_map(mine, &(String.split(&1) |> Enum.drop(2)))
    chans = if op == :add, do: Enum.uniq(chans ++ [chan]), else: Enum.reject(chans, &(String.downcase(&1) == String.downcase(chan)))
    if chans == [], do: others, else: others ++ ["autojoin #{net} " <> Enum.join(chans, " ")]
  end
end
