defmodule Lepton.IRC.Session do
  @moduledoc """
  What `irc` shows, as data: the networks, the windows (window 1 the
  status window, then a window per channel and per private conversation,
  numbered as irssi does), their lines, topics, nick lists and activity.

  `event/3` applies a message from a server; `Lepton.IRC.Commands` the
  lines you type. Both return `{session, effects}`, the effects being
  what the program around it does: `{:send, net, line}`, `{:connect,
  network}`, `{:disconnect, net, message}`, `{:notify, summary, body, {net, window}}` (the window it's
  about, nil: none in particular),
  `{:message, text}`, `{:config, fun}`, `:quit`.

  Activity, as irssi's: 1 for joins, parts and the like, 2 for messages,
  3 for a highlight (your nick or a `highlight` word) or a private
  message. The trackbar marks where you were when you left a window.
  """

  alias Lepton.IRC.Message

  @max_lines 2000

  # (listing: a channel list being received, per network: /list asked for it)
  defstruct config: nil, nets: %{}, windows: [], current: 0, last: 0, version: "?", listing: %{}, pending_log: []

  def new(config, version \\ "?") do
    %__MODULE__{config: config, windows: [window("(status)", nil, :status)], version: version}
  end

  @doc "A new window."
  def window(name, net, kind) do
    %{name: name, net: net, kind: kind, lines: [], count: 0, activity: 0, topic: nil, names: %{}, modes: "", joined: false, scroll: 0, mark: nil, loading_names: false, names_shown: false, log: nil, loaded: false}
  end

  # -- windows ------------------------------------------------------------

  def current(st), do: Enum.at(st.windows, st.current)

  @doc "The index of `net`'s window called `name` (nicks and channels: case doesn't matter)."
  def find(st, net, name) do
    key = String.downcase(name)
    Enum.find_index(st.windows, &(&1.net == net and String.downcase(&1.name) == key))
  end

  @doc "`net`'s window for `name`, made if there isn't one."
  def ensure(st, net, name, kind) do
    case find(st, net, name) do
      nil -> {%{st | windows: st.windows ++ [window(name, net, kind)]}, length(st.windows)}
      i -> {st, i}
    end
  end

  def update_window(st, i, fun), do: %{st | windows: List.update_at(st.windows, i, fun)}

  @doc "Go to window `i` (from 0): its activity is seen; the one left gets a trackbar."
  def switch(st, i) when i >= 0 do
    if i >= length(st.windows) or i == st.current do
      st
    else
      st
      |> update_window(st.current, &%{&1 | mark: &1.count})
      |> update_window(i, &%{&1 | activity: 0})
      |> Map.merge(%{current: i, last: st.current})
    end
  end

  def switch(st, _), do: st

  @doc "Close window `i` (not the status window)."
  def close(st, 0), do: st

  def close(st, i) do
    windows = List.delete_at(st.windows, i)
    cur = cond do
      st.current == i -> min(st.last, length(windows) - 1) |> max(0)
      st.current > i -> st.current - 1
      true -> st.current
    end

    last = if st.last >= i and st.last > 0, do: st.last - 1, else: st.last
    %{st | windows: windows, current: cur, last: min(last, length(windows) - 1)} |> update_window(cur, &%{&1 | activity: 0})
  end

  @doc "The next window with activity (the highest first, then the nearest): irssi's M-a."
  def next_active(st) do
    st.windows
    |> Enum.with_index()
    |> Enum.filter(fn {w, i} -> w.activity > 0 and i != st.current end)
    |> Enum.sort_by(fn {w, i} -> {-w.activity, i} end)
    |> case do
      [{_, i} | _] -> i
      [] -> nil
    end
  end

  @doc "The window best matching `name` (/go): exact, then starting with it, then containing it."
  def go(st, name) do
    n = String.downcase(String.trim_leading(name, "#"))
    ws = Enum.with_index(st.windows)
    clean = fn w -> String.downcase(String.trim_leading(w.name, "#")) end

    Enum.find_value(
      [&(&1 == n), &String.starts_with?(&1, n), &String.contains?(&1, n)],
      fn test -> Enum.find_value(ws, fn {w, i} -> if test.(clean.(w)), do: i end) end
    )
  end

  @doc "Add `line` to window `i`; `level` its activity (when it isn't the window shown)."
  def add(st, i, line, level \\ 1) do
    line = Map.merge(%{time: now(), kind: :info, nick: nil, prefix: "", text: "", hl: false, own: false, net: nil}, line)

    update_window(st, i, fn w ->
      lines = Enum.take([line | w.lines], @max_lines)
      act = if i == st.current, do: 0, else: max(w.activity, level)
      # (scrolled back: the view stays where it is)
      scroll = if w.scroll > 0, do: w.scroll + 1, else: 0
      %{w | lines: lines, count: w.count + 1, activity: act, scroll: min(scroll, length(lines))}
    end)
    |> log_line(i, line)
  end

  # Channels' and conversations' lines, for the log (the program writes them).
  defp log_line(st, i, line) do
    w = Enum.at(st.windows, i)
    if w.kind in [:channel, :query] and logging?(st, w), do: %{st | pending_log: [{w.net, w.name, line} | st.pending_log]}, else: st
  end

  @doc "Whether window `w` is logged: its own /log on|off, else the settings'."
  def logging?(st, w), do: if(w.log == nil, do: st.config.log != false, else: w.log)

  @doc "The lines to log since last time (oldest first), and the session without them."
  def take_log(st), do: {Enum.reverse(st.pending_log), %{st | pending_log: []}}

  @doc "A line in the status window."
  def status(st, net, text, kind \\ :info), do: add(st, 0, %{text: text, kind: kind, net: net}, 1)

  @doc "A line where `net`'s replies go: the window shown, if it's that network's, else the status window."
  def notice_here(st, net, line, level \\ 1) do
    i = if current(st).net == net, do: st.current, else: 0
    add(st, i, Map.put_new(line, :net, net), level)
  end

  # -- networks ----------------------------------------------------------

  def net(st, name), do: Map.get(st.nets, name)

  @doc "Note that `name` is being connected to with `client`."
  def connecting(st, network, client) do
    n = %{name: network.name, network: network, client: client, nick: st.config.nick, up: false, prefix: [{"o", "@"}, {"v", "+"}], chantypes: "#&", chanmodes: ["beI", "k", "l", "imnpst"], away: false}
    %{st | nets: Map.put(st.nets, network.name, n)}
  end

  def update_net(st, name, fun), do: %{st | nets: Map.update!(st.nets, name, fun)}

  @doc "The network of the client `pid`."
  def net_of(st, pid), do: Enum.find_value(st.nets, fn {name, n} -> if n.client == pid, do: name end)

  def nick(st, net), do: (net(st, net) || %{nick: st.config.nick}).nick

  @doc "The connection to `net` is gone."
  def closed(st, net, reason) do
    st = if net(st, net), do: update_net(st, net, &%{&1 | client: nil, up: false}), else: st

    st =
      Enum.reduce(Enum.with_index(st.windows), st, fn {w, i}, st ->
        if w.net == net and w.kind == :channel, do: update_window(st, i, &%{&1 | joined: false, names: %{}}), else: st
      end)

    Enum.reduce(Enum.with_index(st.windows), status(st, net, "Disconnected from #{net}: #{reason}", :error), fn {w, i}, st ->
      if w.net == net and i != 0, do: add(st, i, %{text: "Disconnected: #{reason}", kind: :error}, 1), else: st
    end)
  end

  def channel?(st, net, name) do
    types = (net(st, net) || %{chantypes: "#&"}).chantypes
    name != "" and String.contains?(types, String.first(name))
  end

  # -- server messages ---------------------------------------------------

  @doc "Apply message `m` from `net`'s server."
  def event(st, net, %Message{} = m) do
    me = nick(st, net)
    from_me = m.nick != nil and String.downcase(m.nick) == String.downcase(me)
    handle(m.command, m, %{net: net, me: me, from_me: from_me, time: local_time(m)}, st)
  end

  # Welcome: we're in. Join the autojoin channels and the ones we were in.
  defp handle("001", m, c, st) do
    st = update_net(st, c.net, &%{&1 | up: true, nick: hd(m.params)})
    st = status(st, c.net, List.last(m.params))
    auto = Map.get(st.config.autojoin, c.net, [])
    was = for w <- st.windows, w.net == c.net, w.kind == :channel, do: w.name
    chans = Enum.uniq_by(auto ++ was, &String.downcase/1)
    {st, Enum.map(chunk_joins(chans), &{:send, c.net, &1})}
  end

  # ISUPPORT: the nick prefixes, channel types, modes.
  defp handle("005", m, c, st) do
    opts = m.params |> Enum.drop(1) |> Enum.drop(-1)

    st =
      Enum.reduce(opts, st, fn opt, st ->
        case String.split(opt, "=", parts: 2) do
          ["PREFIX", v] ->
            case Regex.run(~r/^\(([^)]*)\)(.*)$/, v) do
              [_, modes, syms] -> update_net(st, c.net, &%{&1 | prefix: Enum.zip(String.graphemes(modes), String.graphemes(syms))})
              _ -> st
            end

          ["CHANTYPES", v] -> update_net(st, c.net, &%{&1 | chantypes: v})
          ["CHANMODES", v] -> update_net(st, c.net, &%{&1 | chanmodes: String.split(v, ",") ++ List.duplicate("", 4)})
          _ -> st
        end
      end)

    {st, []}
  end

  defp handle("PING", _m, _c, st), do: {st, []}

  # The channel list (/list asked for it: else as any reply, in the status window).
  defp handle("321", _m, c, st) when is_map_key(st.listing, c.net), do: {st, []}

  defp handle("322", m, c, st) when is_map_key(st.listing, c.net) do
    case m.params do
      [_, chan, users | rest] ->
        n = case Integer.parse(users) do
          {n, _} -> n
          _ -> 0
        end

        entry = %{name: chan, users: n, topic: Message.strip(List.first(rest) || "")}
        {%{st | listing: Map.update!(st.listing, c.net, &[entry | &1])}, []}

      _ ->
        {st, []}
    end
  end

  defp handle("323", _m, c, st) when is_map_key(st.listing, c.net) do
    entries = st.listing[c.net] |> Enum.sort_by(&{-&1.users, String.downcase(&1.name)})
    {%{st | listing: Map.delete(st.listing, c.net)}, [{:channel_list, c.net, entries}]}
  end

  defp handle("JOIN", m, c, st) do
    chan = hd(m.params)

    if c.from_me do
      new? = find(st, c.net, chan) == nil
      {st, i} = ensure(st, c.net, chan, :channel)
      st = update_window(st, i, &%{&1 | joined: true, names: %{}, name: chan, names_shown: false})
      st = add(st, i, %{kind: :join, text: "You have joined #{chan}"}, 1)
      # (a new window is shown; joining again after a reconnect leaves you where you are)
      {if(new?, do: switch(st, i), else: st), [{:send, c.net, Message.build("MODE", [chan])}]}
    else
      in_window(st, c.net, chan, fn st, i ->
        st
        |> update_window(i, &%{&1 | names: Map.put(&1.names, m.nick, "")})
        |> add(i, %{kind: :join, nick: m.nick, text: "#{m.nick} [#{host(m.prefix)}] has joined #{chan}"}, 1)
      end)
    end
  end

  defp handle("PART", m, c, st) do
    [chan | rest] = m.params
    why = if rest != [] and hd(rest) != "", do: " [#{hd(rest)}]", else: ""

    if c.from_me do
      case find(st, c.net, chan) do
        nil -> {st, []}
        i -> {st |> close(i) |> status(c.net, "You left #{chan}#{why}"), []}
      end
    else
      in_window(st, c.net, chan, fn st, i ->
        st
        |> update_window(i, &%{&1 | names: Map.delete(&1.names, m.nick)})
        |> add(i, %{kind: :part, nick: m.nick, text: "#{m.nick} [#{host(m.prefix)}] has left #{chan}#{why}"}, 1)
      end)
    end
  end

  defp handle("KICK", m, c, st) do
    [chan, who | rest] = m.params
    why = List.first(rest) || ""

    in_window(st, c.net, chan, fn st, i ->
      if String.downcase(who) == String.downcase(c.me) do
        st
        |> update_window(i, &%{&1 | joined: false, names: %{}})
        |> add(i, %{kind: :part, text: "You were kicked from #{chan} by #{m.nick} [#{why}]", hl: true}, 3)
      else
        st
        |> update_window(i, &%{&1 | names: Map.delete(&1.names, who)})
        |> add(i, %{kind: :part, nick: who, text: "#{who} was kicked from #{chan} by #{m.nick} [#{why}]"}, 1)
      end
    end)
  end

  defp handle("QUIT", m, c, st) do
    why = List.first(m.params) || ""

    st =
      every_window_with(st, c.net, m.nick, fn st, i, w ->
        st = if w.kind == :channel, do: update_window(st, i, &%{&1 | names: Map.delete(&1.names, m.nick)}), else: st
        add(st, i, %{kind: :quit, nick: m.nick, text: "#{m.nick} [#{host(m.prefix)}] has quit [#{why}]"}, 1)
      end)

    {st, []}
  end

  defp handle("NICK", m, c, st) do
    new = hd(m.params)
    st = if c.from_me, do: update_net(st, c.net, &%{&1 | nick: new}), else: st
    text = if c.from_me, do: "You're now known as #{new}", else: "#{m.nick} is now known as #{new}"

    st =
      every_window_with(st, c.net, m.nick, fn st, i, w ->
        st =
          case w.kind do
            :channel -> update_window(st, i, &%{&1 | names: &1.names |> Map.delete(m.nick) |> Map.put(new, Map.get(&1.names, m.nick, ""))})
            :query -> update_window(st, i, &%{&1 | name: new})
            _ -> st
          end

        add(st, i, %{kind: :nick, nick: new, text: text}, 1)
      end)

    st = if c.from_me and not Enum.any?(st.windows, &(&1.net == c.net and &1.kind == :channel and Map.has_key?(&1.names, new))), do: status(st, c.net, text), else: st
    {st, []}
  end

  defp handle("TOPIC", m, c, st) do
    [chan, topic | _] = m.params ++ [""]

    in_window(st, c.net, chan, fn st, i ->
      st
      |> update_window(i, &%{&1 | topic: topic})
      |> add(i, %{kind: :topic, nick: m.nick, text: "#{m.nick} changed the topic of #{chan} to: #{topic}"}, 1)
    end)
  end

  defp handle("332", m, c, st) do
    [_, chan, topic | _] = m.params ++ [""]

    in_window(st, c.net, chan, fn st, i ->
      st |> update_window(i, &%{&1 | topic: topic}) |> add(i, %{kind: :topic, text: "Topic for #{chan}: #{topic}"}, 1)
    end)
  end

  defp handle("333", m, c, st) do
    case m.params do
      [_, chan, who, at | _] ->
        when_text =
          case Integer.parse(at) do
            {t, _} -> " [#{t |> DateTime.from_unix!() |> to_local() |> Calendar.strftime("%a %b %d %H:%M:%S %Y")}]"
            _ -> ""
          end

        in_window(st, c.net, chan, fn st, i -> add(st, i, %{kind: :topic, text: "Topic set by #{who |> String.split("!") |> hd()}#{when_text}"}, 1) end)

      _ ->
        {st, []}
    end
  end

  # The channel's modes (asked for on joining).
  defp handle("324", m, c, st) do
    [_, chan, modes | _] = m.params ++ ["", ""]
    in_window(st, c.net, chan, fn st, i -> update_window(st, i, &%{&1 | modes: modes |> String.trim_leading("+") |> String.graphemes() |> Enum.sort() |> Enum.join()}) end)
  end

  defp handle("353", m, c, st) do
    [_, _sym, chan, names | _] = m.params ++ [""]
    syms = Enum.map(net(st, c.net).prefix, &elem(&1, 1))

    in_window(st, c.net, chan, fn st, i ->
      update_window(st, i, fn w ->
        start = if w.loading_names, do: w.names, else: %{}

        added =
          for n <- String.split(names), into: %{} do
            {pre, nick} = split_prefix(n, syms)
            {nick |> String.split("!") |> hd(), pre}
          end

        %{w | names: Map.merge(start, added), loading_names: true}
      end)
    end)
  end

  defp handle("366", m, c, st) do
    chan = Enum.at(m.params, 1)

    in_window(st, c.net, chan, fn st, i ->
      w = Enum.at(st.windows, i)
      st = update_window(st, i, &%{&1 | loading_names: false, names_shown: true})
      if w.names_shown, do: st, else: add(st, i, %{kind: :info, text: names_summary(st, c.net, chan, w.names)}, 1)
    end)
  end

  defp handle("MODE", m, c, st) do
    [target | rest] = m.params
    change = Enum.join(rest, " ")
    by = m.nick || m.prefix

    if channel?(st, c.net, target) do
      in_window(st, c.net, target, fn st, i ->
        st
        |> update_window(i, &apply_modes(&1, rest, net(st, c.net)))
        |> add(i, %{kind: :mode, text: "mode/#{target} [#{change}] by #{by}"}, 1)
      end)
    else
      {status(st, c.net, "Mode change [#{change}] for user #{target}"), []}
    end
  end

  defp handle("PRIVMSG", m, c, st), do: message(:msg, m, c, st)
  defp handle("NOTICE", m, c, st), do: message(:notice, m, c, st)

  defp handle("INVITE", m, c, st) do
    chan = List.last(m.params)
    {notice_here(st, c.net, %{kind: :info, text: "#{m.nick} invites you to #{chan} (/join #{chan})", hl: true}, 3), [{:notify, "IRC: invitation to #{chan}", "from #{m.nick}", {c.net, nil}}]}
  end

  defp handle("ERROR", m, c, st), do: {status(st, c.net, "Error: " <> (List.last(m.params) || ""), :error), []}

  # WHOIS and other replies about someone: where you asked.
  defp handle(num, m, c, st) when num in ~w(301 311 312 313 317 318 319 330 338 378 379 671 314 369 401 406) do
    text =
      case {num, m.params} do
        {"311", [_, nick, user, host, _, real]} -> "#{nick} [#{user}@#{host}]\n  ircname  : #{real}"
        {"314", [_, nick, user, host, _, real]} -> "#{nick} [#{user}@#{host}] was\n  ircname  : #{real}"
        {"312", [_, _nick, server, info]} -> "  server   : #{server} [#{info}]"
        {"319", [_, _nick, chans]} -> "  channels : #{chans}"
        {"317", [_, _nick, idle | more]} -> "  idle     : #{duration(idle)}" <> signon(more)
        {"330", [_, _nick, account | _]} -> "  account  : #{account}"
        {"671", _} -> "  secure   : yes (TLS)"
        {"313", [_, _nick, text]} -> "  operator : #{text}"
        {"301", [_, nick, msg]} -> "#{nick} is away: #{msg}"
        {"318", _} -> "End of WHOIS"
        {"369", _} -> "End of WHOWAS"
        {_, [_ | rest]} -> Enum.join(rest, " ")
        _ -> ""
      end

    st = Enum.reduce(String.split(text, "\n"), st, fn t, st -> notice_here(st, c.net, %{kind: if(num in ~w(401 406), do: :error, else: :info), text: t}) end)
    {st, []}
  end

  # Away and back.
  defp handle("305", _m, c, st), do: {notice_here(update_net(st, c.net, &%{&1 | away: false}), c.net, %{text: "You are no longer marked as away"}), []}
  defp handle("306", _m, c, st), do: {notice_here(update_net(st, c.net, &%{&1 | away: true}), c.net, %{text: "You have been marked as away"}), []}

  # The nick is taken (after we're in: before, the client tries another).
  defp handle(num, m, c, st) when num in ["433", "432"] do
    if net(st, c.net).up do
      {notice_here(st, c.net, %{kind: :error, text: Enum.join(Enum.drop(m.params, 1), ": ")}), []}
    else
      {status(st, c.net, Enum.join(Enum.drop(m.params, 1), ": ") <> "; trying another"), []}
    end
  end

  defp handle(<<d, _, _>>, m, c, st) when d in ?0..?9 do
    text = m.params |> Enum.drop(1) |> Enum.join(" ")
    if d in [?4, ?5], do: {notice_here(st, c.net, %{kind: :error, text: text}), []}, else: {status(st, c.net, text), []}
  end

  defp handle(_cmd, _m, _c, st), do: {st, []}

  # A PRIVMSG or NOTICE: to a channel, to you, or from the server.
  defp message(kind, m, c, st) do
    [target, text | _] = m.params ++ [""]

    cond do
      m.nick == nil or (kind == :notice and not String.contains?(m.prefix || "", "!") and not channel?(st, c.net, target)) ->
        {status(st, c.net, "-#{m.prefix || "server"}- #{text}"), []}

      ctcp = kind == :msg && Message.ctcp(text) ->
        ctcp(ctcp, m, target, c, st)

      kind == :notice and Message.ctcp(text) != nil ->
        {cmd, args} = Message.ctcp(text)
        {notice_here(st, c.net, %{text: "CTCP #{cmd} reply from #{m.nick}: #{args}"}), []}

      true ->
        said(kind, m.nick, target, text, c, st, %{time: c.time})
    end
  end

  defp ctcp({"ACTION", args}, m, target, c, st), do: said(:action, m.nick, target, args, c, st, %{time: c.time})

  defp ctcp({cmd, args}, m, _target, c, st) do
    reply =
      case cmd do
        "VERSION" -> "Lepton IRC #{st.version} (https://trylepton.app)"
        "PING" -> args
        "TIME" -> Calendar.strftime(to_local(DateTime.utc_now()), "%a %b %d %H:%M:%S %Y")
        "CLIENTINFO" -> "ACTION CLIENTINFO PING TIME VERSION"
        _ -> nil
      end

    st = notice_here(st, c.net, %{text: "CTCP #{cmd} request from #{m.nick}#{if args != "", do: ": " <> args, else: ""}"})
    effects = if reply, do: [{:send, c.net, Message.build("NOTICE", [m.nick, <<1>> <> cmd <> " " <> reply <> <<1>>])}], else: []
    {st, effects}
  end

  # What someone (or you, from elsewhere: a bouncer) said, where it goes.
  defp said(kind, nick, target, text, c, st, extra) do
    chan = channel?(st, c.net, target)
    {where, kind_of} = cond do
      chan -> {target, :channel}
      c.from_me -> {target, :query}
      true -> {nick, :query}
    end

    {st, i} =
      if kind == :notice and not chan and find(st, c.net, where) == nil,
        do: {st, if(current(st).net == c.net, do: st.current, else: 0)},
        else: ensure(st, c.net, where, kind_of)

    hl = not c.from_me and (kind_of == :query or highlight?(text, c.me, st.config.highlight))
    prefix = if chan, do: top_prefix(Map.get(Enum.at(st.windows, i).names, nick, ""), net(st, c.net)), else: ""
    level = cond do
      hl -> 3
      kind == :notice -> 2
      true -> 2
    end

    st = add(st, i, Map.merge(%{kind: kind, nick: nick, prefix: prefix, text: text, hl: hl, own: c.from_me}, extra), level)

    notify =
      if hl and kind != :notice,
        do: [{:notify, if(chan, do: "#{nick} in #{target}", else: nick), Message.strip(text), {c.net, Enum.at(st.windows, i).name}}],
        else: []

    {st, notify}
  end

  @doc "Whether `text` mentions `nick` or one of `words` (as words, any case)."
  def highlight?(text, nick, words \\ []) do
    plain = Message.strip(text)

    Enum.any?([nick | words], fn w ->
      w != "" and Regex.match?(~r/(^|[^\p{L}\p{N}_\-\[\]\\`^{}|])#{Regex.escape(w)}($|[^\p{L}\p{N}_\-\[\]\\`^{}|])/iu, plain)
    end)
  end

  defp in_window(st, net, chan, fun) do
    case find(st, net, chan) do
      nil -> {st, []}
      i -> {fun.(st, i), []}
    end
  end

  # Each window of `net` where `nick` is: channels with them in, their query.
  defp every_window_with(st, net, nick, fun) do
    key = String.downcase(nick || "")

    st.windows
    |> Enum.with_index()
    |> Enum.filter(fn {w, _} ->
      w.net == net and
        ((w.kind == :channel and Enum.any?(Map.keys(w.names), &(String.downcase(&1) == key))) or
           (w.kind == :query and String.downcase(w.name) == key))
    end)
    |> Enum.reduce(st, fn {w, i}, st -> fun.(st, i, w) end)
  end

  # JOINs, a few channels at a time (a line has 512 bytes).
  defp chunk_joins(chans), do: chans |> Enum.chunk_every(10) |> Enum.map(&Message.build("JOIN", [Enum.join(&1, ",")]))

  defp split_prefix(n, syms) do
    {pre, rest} = n |> String.graphemes() |> Enum.split_while(&(&1 in syms))
    {Enum.join(pre), Enum.join(rest)}
  end

  @doc "A nick's highest prefix (`@` over `+`), from those it has."
  def top_prefix("", _net), do: ""
  def top_prefix(pre, nil), do: String.first(pre)

  def top_prefix(pre, net) do
    Enum.find_value(net.prefix, "", fn {_, s} -> if String.contains?(pre, s), do: s end)
  end

  # +o-v nick nick: the nick lists' prefixes; the channel's own modes.
  defp apply_modes(w, [modes | args], n) do
    prefix_modes = Enum.map(n.prefix, &elem(&1, 0))
    [a, b, cm | _] = n.chanmodes ++ ["", "", ""]

    {w, _, _} =
      modes
      |> String.graphemes()
      |> Enum.reduce({w, "+", args}, fn
        ch, {w, _, args} when ch in ["+", "-"] -> {w, ch, args}
        ch, {w, sign, args} ->
          cond do
            ch in prefix_modes ->
              [who | args] = args ++ [""]
              sym = n.prefix |> List.keyfind(ch, 0) |> elem(1)
              names = if Map.has_key?(w.names, who), do: Map.update!(w.names, who, &prefix_change(&1, sym, sign, n)), else: w.names
              {%{w | names: names}, sign, args}

            String.contains?(a, ch) or String.contains?(b, ch) ->
              {w, sign, Enum.drop(args, 1)}

            String.contains?(cm, ch) ->
              {flag(w, ch, sign), sign, if(sign == "+", do: Enum.drop(args, 1), else: args)}

            true ->
              {flag(w, ch, sign), sign, args}
          end
      end)

    w
  end

  defp apply_modes(w, _, _), do: w

  defp prefix_change(pre, sym, "+", n), do: Enum.map_join(n.prefix, fn {_, s} -> if s == sym or String.contains?(pre, s), do: s, else: "" end)
  defp prefix_change(pre, sym, "-", _n), do: String.replace(pre, sym, "")

  defp flag(w, ch, "+"), do: %{w | modes: (String.graphemes(w.modes) ++ [ch]) |> Enum.uniq() |> Enum.sort() |> Enum.join()}
  defp flag(w, ch, "-"), do: %{w | modes: String.replace(w.modes, ch, "")}

  defp names_summary(st, net, chan, names) do
    n = map_size(names)
    tops = Enum.map(names, fn {_, p} -> top_prefix(p, net(st, net)) end)
    ops = Enum.count(tops, &(&1 in ["@", "&", "~"]))
    voices = Enum.count(tops, &(&1 == "+"))
    "#{chan}: Total of #{n} #{if n == 1, do: "nick", else: "nicks"} [#{ops} ops, #{voices} voices, #{n - ops - voices} normal] (/names lists them)"
  end

  @doc "The nicks of window `w`, ops first then voices then the rest, each with its prefix."
  def sorted_names(w, n) do
    rank = fn p ->
      top = top_prefix(p, n)
      Enum.find_index(Enum.map((n && n.prefix) || [], &elem(&1, 1)), &(&1 == top)) || 99
    end

    w.names
    |> Enum.sort_by(fn {nick, p} -> {rank.(p), String.downcase(nick)} end)
    |> Enum.map(fn {nick, p} -> top_prefix(p, n) <> nick end)
  end

  defp host(nil), do: ""
  defp host(prefix), do: prefix |> String.split("!", parts: 2) |> List.last()

  defp duration(secs) do
    s = String.to_integer(secs)
    "#{div(s, 86400)}d #{rem(div(s, 3600), 24)}h #{rem(div(s, 60), 60)}m #{rem(s, 60)}s"
  rescue
    _ -> secs
  end

  defp signon([t | _]) do
    case Integer.parse(t) do
      {u, ""} -> "\n  signon   : " <> Calendar.strftime(to_local(DateTime.from_unix!(u)), "%a %b %d %H:%M:%S %Y")
      _ -> ""
    end
  end

  defp signon(_), do: ""

  # -- time ----------------------------------------------------------------

  defp local_time(m), do: m |> Message.time() |> to_local() |> Calendar.strftime("%H:%M")
  defp now, do: DateTime.utc_now() |> to_local() |> Calendar.strftime("%H:%M")

  defp to_local(dt) do
    dt |> DateTime.to_naive() |> NaiveDateTime.to_erl() |> :calendar.universal_time_to_local_time() |> NaiveDateTime.from_erl!()
  rescue
    _ -> dt
  end
end
