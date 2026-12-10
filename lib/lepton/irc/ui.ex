defmodule Lepton.IRC.UI do
  @moduledoc """
  `irc` on a terminal, laid out as irssi is: the topic on top, the
  window's text, a status bar (the time, your nick, the window, `Act:`
  the windows with something new), the input line. A window list runs
  down the left on a wide terminal (C-x w shows or hides it).

  Keys: the input line edits with the shell's keys (`Lepton.IRC.Input`);
  M-1..M-0 and M-q..M-p go to windows 1-20, M-a to the next one with
  activity, M-n/M-p and M-<right>/M-<left> to the next and previous,
  C-x o back to the last one, C-x b picks one with fzf (as /go does),
  C-x k closes it, C-x C-c quits. PgUp/PgDn, M-v/C-v scroll, M-</M-> go
  to the top and the end; C-r picks from what you typed before, C-s
  finds a line in the window. The mouse: the wheel scrolls, a click in
  the window list goes there. C-c and C-g empty the input line.
  """

  alias Lepton.{Fzf, TTY, Width}
  alias Lepton.IRC.{Client, Commands, Config, Input, Log, Message, Session}

  @list_width 20

  # The theme: Lepton's own dark one (256 colours).
  @theme %{
    topic: "48;5;24;38;5;255",
    bar: "48;5;236;38;5;252",
    bracket: "38;5;75",
    time: "38;5;244",
    info: "38;5;38",
    join: "38;5;71",
    part: "38;5;167",
    error: "38;5;203",
    own: "1;38;5;255",
    hl: "1;48;5;125;38;5;231",
    hl_text: "38;5;218",
    action: "38;5;177",
    notice: "38;5;179",
    trackbar: "38;5;240",
    act1: "38;5;250",
    act2: "1;38;5;231",
    act3: "1;38;5;213",
    list: "38;5;250",
    current: "7",
    dim: "2"
  }

  @nick_colors [33, 37, 41, 75, 107, 113, 141, 167, 173, 179, 209, 215, 147, 111, 150, 174, 80, 186]

  @doc "Run the client on `ctx`'s terminal, connecting to `targets` (network names or HOST[:PORT])."
  def run(ctx, targets, opts \\ []) do
    tty = ctx.tty
    config = Config.load(ctx)
    config = if opts[:nick], do: %{config | nick: opts[:nick]}, else: config
    version = to_string(Application.spec(:lepton, :vsn) || "?")
    st = Session.new(config, version)
    targets = if targets == [], do: config.autoconnect, else: targets

    st =
      if targets == [] do
        nets = Enum.map_join(config.networks, ", ", & &1.name)
        Enum.reduce(["Welcome to Lepton IRC.", "/connect NETWORK to start (#{nets}), or /connect HOST[:PORT]; then /join #channel.", "/help lists the commands; man irc has the keys and the settings (~/.config/lepton/irc)."], st, &Session.status(&2, nil, &1))
      else
        st
      end

    ui = %{ctx: ctx, tty: tty, input: %Input{}, message: nil, list: :auto, color: Lepton.Style.color?(ctx), key_ref: nil, last_click: nil, prefix: nil, plain: opts[:plain] == true, log_dir: Log.dir(ctx, config), opened: %{}, title: nil, restore_title: desktop_title(), notices: %{},
      # reconnecting after a connection is lost: per network, how many tries and when the next
      retry: %{}, retry_delays: opts[:retry_delays] || [5_000, 10_000, 30_000, 60_000, 120_000, 300_000], client_opts: opts[:client_opts] || []}

    TTY.set_mode(tty, :raw)
    TTY.write(tty, "\e[?1049h\e[?25l\e[?2004h" <> Lepton.ListMouse.on())

    try do
      {st, ui} = Enum.reduce(targets, {st, ui}, fn t, {st, ui} -> effect({:connect, Config.target(config, t, if(ui.plain, do: [tls: false], else: []))}, st, ui) end)
      loop(st, ui)
    after
      TTY.write(tty, Lepton.ListMouse.off() <> "\e[?2004l\e[0m\e[?25h\e[?1049l")
      # (the window's title as it was)
      if ui.restore_title, do: TTY.write(tty, "\e]2;" <> ui.restore_title <> "\a")
      TTY.set_mode(tty, :cooked)
    end
  end

  defp loop(st, ui) do
    {st, ui} = logs(st, ui)
    ui = Lepton.StatusMessage.expire(ui)
    size = TTY.size(ui.tty)
    draw(st, ui, size)
    ui = retitle(st, ui)
    ui = if ui.key_ref, do: ui, else: %{ui | key_ref: want_key(ui.tty)}
    ref = ui.key_ref

    receive do
      {:key, ^ref, key} ->
        case key(st, %{ui | key_ref: nil}, key, size) do
          {:quit, st, ui} -> quit(st, ui)
          {st, ui} -> loop(st, ui)
        end

      {:irc, pid, event} ->
        {st, ui} = irc(st, ui, pid, event)
        {st, ui} = drain(st, ui)
        loop(st, ui)

      {:retry, net, ref} ->
        {st, ui} = retry(st, ui, net, ref)
        loop(st, ui)

      {:notice_closed, id, reason} ->
        {st, ui} = notice_closed(st, ui, id, reason)
        loop(st, ui)
    after
      1000 -> loop(st, ui)
    end
  end

  # Everything that has come in since: one redraw for a burst (a channel's names, the MOTD).
  defp drain(st, ui) do
    receive do
      {:irc, pid, event} ->
        {st, ui} = irc(st, ui, pid, event)
        drain(st, ui)
    after
      0 -> {st, ui}
    end
  end

  defp want_key(tty) do
    ref = make_ref()
    GenServer.cast(tty, {:want_key, self(), ref})
    ref
  end

  defp quit(st, ui) do
    {_st, ui} = logs(st, ui)
    Log.close(ui.ctx, ui.opened)
    if ui.key_ref, do: GenServer.cast(ui.tty, {:cancel_key, ui.key_ref})
    for {_, %{client: c}} <- st.nets, c != nil, do: Client.quit(c, Map.get(ui, :quit_message, "Leaving"))
    0
  end

  # -- the desktop: the window's title, notices ------------------------------------

  @doc false
  # Whether a notice about `target` would only repeat what's on screen:
  # it's the window shown, and the IRC window has the keyboard.
  def quiet?(st, {net, name}, focused?) when is_binary(name) do
    focused? and Session.find(st, net, name) == st.current
  end

  def quiet?(_st, _target, _focused?), do: false

  # On the desktop: the title of the terminal window irc started in (the
  # one with the keyboard), to put back when it quits; else nil, and irc
  # leaves titles alone.
  defp desktop_title do
    with pid when pid != nil <- Process.whereis(Lepton.Photon),
         %{} = w <- Enum.find(Lepton.Photon.info(pid).windows, &(&1.focused and &1.app_id == "lepton.term")) do
      w.title
    else
      _ -> nil
    end
  catch
    :exit, _ -> nil
  end

  # "IRC: #channel", so its taskbar button says where you are and irc can find its window.
  defp retitle(_st, %{restore_title: nil} = ui), do: ui

  defp retitle(st, ui) do
    w = Session.current(st)
    title = "IRC: " <> w.name <> if(w.net && map_size(st.nets) > 1, do: " (#{w.net})", else: "")

    if title == ui.title do
      ui
    else
      TTY.write(ui.tty, "\e]2;" <> title <> "\a")
      %{ui | title: title}
    end
  end

  defp focused?(_pid, %{title: nil}), do: false

  defp focused?(pid, ui) do
    Enum.any?(Lepton.Photon.info(pid).windows, &(&1.title == ui.title and &1.focused))
  catch
    :exit, _ -> false
  end

  # A notice clicked (2): its window, and the IRC window brought forward.
  defp notice_closed(st, ui, id, reason) do
    {target, notices} = Map.pop(ui.notices, id)
    ui = %{ui | notices: notices}

    case {reason, target} do
      {2, {net, name}} ->
        i = name && Session.find(st, net, name)
        st = if i, do: Session.switch(st, i), else: st
        ui = retitle(st, ui)
        pid = Process.whereis(Lepton.Photon)
        if pid && ui.title, do: Lepton.Photon.activate(pid, ui.title)
        {st, ui}

      _ ->
        {st, ui}
    end
  catch
    :exit, _ -> {st, ui}
  end

  # -- logs ------------------------------------------------------------------------

  # A window just made shows the end of its log (dimmed: what was said
  # before); then what's new goes into the logs.
  defp logs(st, ui) do
    st =
      st.windows
      |> Enum.with_index()
      |> Enum.reduce(st, fn {w, i}, st ->
        if w.loaded or w.kind not in [:channel, :query] do
          st
        else
          old = ui.log_dir |> Log.path(w.net, w.name) |> Log.tail(100) |> Enum.map(&%{time: "", kind: :backlog, nick: nil, prefix: "", text: &1, hl: false, own: false, net: nil})
          Session.update_window(st, i, &%{&1 | loaded: true, lines: &1.lines ++ Enum.reverse(old)})
        end
      end)

    {entries, st} = Session.take_log(st)
    opened = if entries == [], do: ui.opened, else: Log.write(ui.ctx, ui.log_dir, entries, ui.opened)
    {st, %{ui | opened: opened}}
  end

  # -- what the connections say ----------------------------------------------

  defp irc(st, ui, pid, event) do
    case Session.net_of(st, pid) do
      nil -> {st, ui}
      net ->
        case event do
          {:message, m} ->
            {st, effects} = Session.event(st, net, m)
            effects(effects, st, ui)

          {:status, text} -> {Session.status(st, net, text), ui}
          # (in: the next loss starts the waits over)
          {:registered, nick} -> {Session.update_net(st, net, &%{&1 | nick: nick}), %{ui | retry: Map.delete(ui.retry, net)}}
          {:closed, reason} -> st |> Session.closed(net, reason) |> schedule_retry(ui, net)
        end
    end
  end

  # -- reconnecting ------------------------------------------------------------------

  # The connection was lost (not /disconnect, not /quit): try again after a
  # wait, longer after each failed try (5 s, 10 s, 30 s, 1 min, 2 min, then
  # every 5 min), until it's back or you /disconnect.
  defp schedule_retry(st, %{quitting: true} = ui, _net), do: {st, ui}

  defp schedule_retry(st, ui, net) do
    attempt = (get_in(ui.retry, [net, :attempt]) || 0) + 1
    delay = Enum.at(ui.retry_delays, attempt - 1) || List.last(ui.retry_delays)
    ref = make_ref()
    Process.send_after(self(), {:retry, net, ref}, delay)
    secs = max(div(delay + 999, 1000), 1)
    st = Session.status(st, net, "Reconnecting to #{net} in #{secs} s (try #{attempt}; /disconnect #{net} stops it)")
    {st, %{ui | retry: Map.put(ui.retry, net, %{attempt: attempt, ref: ref, at: System.monotonic_time(:millisecond) + delay})}}
  end

  # The wait is over: connect again (unless it was called off, or it's back already).
  defp retry(st, ui, net, ref) do
    with %{ref: ^ref} = r <- ui.retry[net],
         %{client: nil, network: n} <- Session.net(st, net) do
      {st, ui} = effect({:connect, n}, st, ui)
      {st, %{ui | retry: Map.put(ui.retry, net, %{r | ref: nil, at: nil})}}
    else
      _ -> {st, ui}
    end
  end

  defp effects(effects, st, ui), do: Enum.reduce(effects, {st, ui}, fn e, {st, ui} -> effect(e, st, ui) end)

  defp effect({:send, net, line}, st, ui) do
    case Session.net(st, net) do
      %{client: c} when c != nil -> Client.send_line(c, line)
      _ -> :ok
    end

    {st, ui}
  end

  defp effect({:connect, n}, st, ui) do
    {:ok, pid} = Client.start(self(), Config.client_opts(st.config, n, ui.ctx.env) ++ ui.client_opts)
    st = Session.connecting(st, n, pid)
    via = if Map.get(n, :tor), do: ", through Tor", else: ""
    {Session.status(st, n.name, "Connecting to #{n.name} (#{n.host}:#{n.port}#{if n.tls, do: ", TLS", else: ", not encrypted"}#{via})"), ui}
  end

  # (and no more reconnecting to it)
  defp effect({:disconnect, net, msg}, st, ui) do
    waiting = ui.retry[net] != nil and ui.retry[net].ref != nil
    ui = %{ui | retry: Map.delete(ui.retry, net)}

    case Session.net(st, net) do
      %{client: c} when c != nil ->
        Client.quit(c, msg)
        {Session.closed(st, net, "you disconnected"), ui}

      _ when waiting -> {Session.status(st, net, "Stopped reconnecting to #{net}"), %{ui | message: "Stopped reconnecting to #{net}"}}
      _ -> {st, %{ui | message: "Not connected to #{net}"}}
    end
  end

  # A mention, a private message, an invitation: a notice on the desktop,
  # unless you're looking at that window already (it's shown and the IRC
  # window has the keyboard). Clicking the notice comes back here.
  defp effect({:notify, summary, body, target}, st, ui) do
    with pid when pid != nil <- Process.whereis(Lepton.Photon),
         false <- quiet?(st, target, focused?(pid, ui)) do
      id = Lepton.Photon.notify(pid, summary, app: "IRC", body: body, notify: self())
      # (the latest hundred are remembered)
      notices = ui.notices |> Map.put(id, target) |> Enum.sort() |> Enum.take(-100) |> Map.new()
      {st, %{ui | notices: notices}}
    else
      _ -> {st, ui}
    end
  catch
    :exit, _ -> {st, ui}
  end

  defp effect({:message, text}, st, ui), do: {st, %{ui | message: text}}

  defp effect({:log_status}, st, ui) do
    w = Session.current(st)

    text =
      cond do
        w.kind not in [:channel, :query] -> "Logs: #{ui.log_dir} (a file per channel and person; /log search WORDS searches them)"
        Session.logging?(st, w) -> "#{w.name} is logged in #{Log.path(ui.log_dir, w.net, w.name)} (/log off stops)"
        true -> "#{w.name} isn't logged (/log on starts)"
      end

    {st, %{ui | message: text}}
  end

  # /log search: every log's lines in fzf; Enter goes to that window (if it's open) and says where the line is.
  defp effect({:log_search, words}, st, ui) do
    {st, ui} = logs(st, ui)

    case Log.all_lines(ui.log_dir) do
      [] ->
        {st, %{ui | message: "No logs yet in #{ui.log_dir}"}}

      lines ->
        result = fzf(ui, Enum.reverse(lines), prompt: "Logs: ", query: words, tiebreak: :index, header: "Every log, newest first: NETWORK/WINDOW  date time line. Enter goes there")
        ui = %{ui | key_ref: nil}

        case result do
          {:ok, [line], _} ->
            [where | _] = String.split(line, "  ", parts: 2)
            [net, name] = String.split(where, "/", parts: 2)
            st = case Session.find(st, net, name) do
              nil -> st
              i -> Session.switch(st, i)
            end

            {st, %{ui | message: "In #{Path.join(ui.log_dir, where)}.log: #{line |> String.split("  ", parts: 2) |> List.last()}"}}

          _ ->
            {st, ui}
        end
    end
  end

  # The channel list is in: pick one with fzf (busiest first); Enter joins it.
  defp effect({:channel_list, net, []}, st, ui), do: {st, %{ui | message: "#{net} listed no channels (for those filters)"}}

  defp effect({:channel_list, net, entries}, st, ui) do
    width = entries |> Enum.map(&Lepton.Width.string(&1.name)) |> Enum.max() |> min(30)
    lines = Enum.map(entries, fn e -> Lepton.Width.pad(e.name, width) <> String.pad_leading(Integer.to_string(e.users), 7) <> "  " <> e.topic end)
    header = "#{length(entries)} channels on #{net}, busiest first. Type parts of a name or topic; Enter joins, Esc goes back"

    result = fzf(ui, lines, prompt: "Join: ", header: header, tiebreak: :index)
    # (fzf took the key the loop was waiting for: it asks again)
    ui = %{ui | key_ref: nil}

    case result do
      {:ok, [line], _} ->
        chan = line |> String.split(" ", parts: 2) |> hd()

        case Session.find(st, net, chan) do
          i when is_integer(i) -> if Enum.at(st.windows, i).joined, do: {Session.switch(st, i), ui}, else: effect({:send, net, Message.build("JOIN", [chan])}, st, ui)
          nil -> effect({:send, net, Message.build("JOIN", [chan])}, st, ui)
        end

      _ ->
        {st, %{ui | message: "#{length(entries)} channels on #{net} (/list shows them again)"}}
    end
  end

  defp effect({:config, fun}, st, ui) do
    Config.edit(ui.ctx, fun)
    nick = st.config.nick
    {%{st | config: %{Config.load(ui.ctx) | nick: nick}}, ui}
  end

  defp effect({:quit, msg}, st, ui), do: {st, ui |> Map.put(:quit_message, msg) |> Map.put(:quitting, true)}

  # -- keys ----------------------------------------------------------------------

  @doc false
  def key(st, ui, key, size)

  # C-x, then: b (pick a window), k (close it), o (the last one), w (the window list), C-c (quit).
  def key(st, %{prefix: "C-x"} = ui, key, size) do
    ui = %{ui | prefix: nil}

    case key do
      "b" -> pick_window(st, ui)
      "k" -> command(st, ui, "/close")
      "o" -> {Session.switch(st, st.last), ui}
      "w" -> {st, %{ui | list: if(show_list?(ui, size), do: false, else: true)}}
      "C-c" -> command(st, ui, "/quit")
      _ -> {st, %{ui | message: "C-x #{inspect_key(key)} does nothing (C-x b, k, o, w, C-c)"}}
    end
  end

  def key(st, ui, key, size) do
    page = max(text_height(size) - 2, 1)

    case key do
      "C-x" -> {st, %{ui | prefix: "C-x"}}
      "RET" ->
        {line, input} = Input.take(ui.input)
        command(st, %{ui | input: input}, line)

      {:paste, text} ->
        case String.split(String.trim_trailing(text, "\n"), ~r/\r?\n|\r/) do
          [one] -> edit(st, ui, {:paste, one})
          many ->
            # (several lines: each is sent, as irssi does)
            Enum.reduce(many, {st, ui}, fn l, {st, ui} -> if ui[:quitting], do: {st, ui}, else: command(st, ui, l) end)
            |> quitting()
        end

      k when k in ["C-c", "C-g"] -> {st, %{ui | input: Input.set(ui.input, "")}}
      "C-l" -> {scroll(st, :bottom), ui}
      "C-r" -> pick_history(st, ui)
      "C-s" -> find_line(st, ui)
      "M-a" ->
        case Session.next_active(st) do
          nil -> {st, %{ui | message: "No window has anything new"}}
          i -> {Session.switch(st, i), ui}
        end

      k when k in ["M-n", "M-<right>"] -> {Session.switch(st, rem(st.current + 1, length(st.windows))), ui}
      k when k in ["M-p", "M-<left>"] -> {Session.switch(st, rem(st.current - 1 + length(st.windows), length(st.windows))), ui}
      k when k in ["<prior>", "M-v"] -> {scroll(st, page), ui}
      k when k in ["<next>", "C-v"] -> {scroll(st, -page), ui}
      "M-<" -> {scroll(st, :top), ui}
      "M->" -> {scroll(st, :bottom), ui}
      {:mouse, _, _, _, _, _} = m -> mouse(st, ui, m, size)
      {:resize, _, _} -> {st, ui}
      "M-" <> c when byte_size(c) == 1 ->
        case window_key(c) do
          nil -> edit(st, ui, key)
          n when n <= length(st.windows) -> {Session.switch(st, n - 1), ui}
          n -> {st, %{ui | message: "No window #{n}"}}
        end

      _ ->
        edit(st, ui, key)
    end
    |> quitting()
  end

  defp quitting({st, %{quitting: true} = ui}), do: {:quit, st, ui}
  defp quitting(other), do: other

  # M-1..M-9, M-0: windows 1-10; M-q..M-p: 11-20 (irssi's).
  defp window_key(c) do
    case Integer.parse(c) do
      {0, ""} -> 10
      {n, ""} -> n
      _ ->
        case Enum.find_index(~w(q w e r t y u i o p), &(&1 == c)) do
          nil -> nil
          i -> 11 + i
        end
    end
  end

  defp edit(st, ui, key) do
    case Input.key(ui.input, key, fn -> completions(st, ui) end) do
      {:edit, input} -> {st, %{ui | input: input}}
      :unbound -> {st, ui}
    end
  end

  defp command(st, ui, line) do
    st = scroll(st, :bottom)
    {st, effects} = Commands.run(st, line)
    effects(effects, st, ui)
  end

  # Tab: commands after "/", else the window's nicks (who spoke last first) and channels.
  defp completions(st, ui) do
    w = Session.current(st)
    {before, _} = String.split_at(ui.input.buf, ui.input.pos)

    if not String.contains?(before, " ") and String.starts_with?(before, "/") do
      Enum.map(Commands.names(), &("/" <> &1))
    else
      spoke = w.lines |> Enum.map(& &1.nick) |> Enum.reject(&is_nil/1) |> Enum.uniq()
      nicks = spoke ++ Enum.sort_by(Map.keys(w.names), &String.downcase/1)
      me = Session.nick(st, w.net)
      chans = for x <- st.windows, x.kind == :channel, do: x.name
      Enum.reject(nicks, &(&1 == me)) ++ (if w.kind == :query, do: [w.name], else: []) ++ chans
    end
  end

  defp scroll(st, how) do
    Session.update_window(st, st.current, fn w ->
      max_scroll = max(length(w.lines) - 1, 0)

      s =
        case how do
          :bottom -> 0
          :top -> max_scroll
          n -> (w.scroll + n) |> min(max_scroll) |> max(0)
        end

      %{w | scroll: s}
    end)
  end

  # -- fzf ---------------------------------------------------------------------------

  defp pick_window(st, ui) do
    names = Enum.with_index(st.windows, fn w, i -> "#{i + 1}: #{w.name}#{if w.net, do: " (#{w.net})", else: ""}" end)

    case fzf(ui, names, prompt: "Window: ", header: "Type part of a name; Enter goes there, Esc goes back") do
      {:ok, [line], _} -> {Session.switch(st, Enum.find_index(names, &(&1 == line))), ui}
      _ -> {st, ui}
    end
  end

  defp pick_history(st, ui) do
    case ui.input.hist do
      [] -> {st, %{ui | message: "Nothing typed yet"}}
      hist ->
        case fzf(ui, Enum.uniq(hist), prompt: "> ", query: ui.input.buf, header: "What you typed before; Enter puts it on the input line") do
          {:ok, [line], _} -> {st, %{ui | input: Input.set(ui.input, line)}}
          _ -> {st, ui}
        end
    end
  end

  # C-s: a line of this window; the view goes back to it.
  defp find_line(st, ui) do
    w = Session.current(st)
    lines = Enum.with_index(w.lines, fn l, i -> {"#{l.time} #{plain_line(l)}", i} end)

    if lines == [] do
      {st, %{ui | message: "This window is empty"}}
    else
      shown = Enum.map(lines, &elem(&1, 0))

      case fzf(ui, shown, prompt: "Find: ", tiebreak: :index, header: "Type parts of a line; Enter shows it, Esc goes back") do
        {:ok, [line], _} ->
          i = Enum.find_value(lines, 0, fn {l, i} -> if l == line, do: i end)
          {Session.update_window(st, st.current, &%{&1 | scroll: i}), ui}

        _ -> {st, ui}
      end
    end
  end

  defp fzf(ui, source, opts) do
    if ui.key_ref, do: GenServer.cast(ui.tty, {:cancel_key, ui.key_ref})
    result = Fzf.select(ui.ctx, source, [screen: :shared] ++ opts)
    TTY.write(ui.tty, "\e[?25l\e[?2004h" <> Lepton.ListMouse.on())
    result
  end

  # -- the mouse -------------------------------------------------------------------

  defp mouse(st, ui, {:mouse, :press, button, x, row, _}, size) when button in [:wheel_up, :wheel_down] do
    _ = {x, row, size}
    {scroll(st, if(button == :wheel_up, do: 3, else: -3)), ui}
  end

  defp mouse(st, ui, {:mouse, :press, :left, x, row, _}, size) do
    i = row - 1

    if show_list?(ui, size) and x < @list_width and i >= 0 and i < length(st.windows) and row < text_height(size) + 1,
      do: {Session.switch(st, i), ui},
      else: {st, ui}
  end

  defp mouse(st, ui, _m, _size), do: {st, ui}

  # -- drawing ------------------------------------------------------------------

  defp show_list?(ui, {_rows, cols}) do
    case ui.list do
      :auto -> cols >= 100
      v -> v and cols >= 50
    end
  end

  defp text_height({rows, _}), do: max(rows - 3, 1)

  defp draw(st, ui, size) do
    {rows, _} = size
    lines = screen(st, ui, size)
    out = lines |> Enum.with_index(1) |> Enum.map(fn {l, r} -> ["\e[", Integer.to_string(r), ";1H\e[2K", l, "\e[0m"] end)
    {col, _} = input_line(st, ui, size)
    TTY.write(ui.tty, ["\e[?25l", out, "\e[#{rows};#{col + 1}H\e[?25h"])
  end

  @doc false
  # The screen's lines (as text, with escapes when in colour).
  def screen(st, ui, {rows, cols} = size) do
    w = Session.current(st)
    h = text_height(size)
    list? = show_list?(ui, size)
    tw = if list?, do: cols - @list_width - 1, else: cols
    text = text_rows(w, st, ui, h, tw)

    body =
      if list? do
        side = window_list(st, ui, h)
        Enum.zip_with(side, text, fn s, t -> s <> style(ui, "│", :trackbar) <> t end)
      else
        text
      end

    {_, input} = input_line(st, ui, size)
    [topic_bar(st, ui, w, cols) | body] ++ [status_bar(st, ui, w, cols), input]
    |> Enum.take(rows)
  end

  defp topic_bar(st, ui, w, cols) do
    text =
      case w.kind do
        :status -> " Lepton IRC #{st.version}: /connect a network, /join a channel, /help"
        :channel -> " " <> Message.strip(w.topic || "")
        :query -> " Talking with #{w.name}"
      end

    bar(ui, Width.pad(text, cols), :topic)
  end

  defp status_bar(st, ui, w, cols) do
    br = fn t -> style(ui, "[", :bracket) <> t <> style(ui, "]", :bracket) <> sgr(ui, :bar) end
    n = Session.net(st, w.net)
    nick = Session.nick(st, w.net) <> if(n && n.away, do: "(away)", else: "")
    where =
      "#{st.current + 1}:" <>
        if(w.net && map_size(st.nets) > 1, do: w.net <> "/", else: "") <>
        w.name <> if(w.modes != "", do: "(+#{w.modes})", else: "") <>
        if(w.net && match?(%{up: false}, n), do: " (connecting)", else: "") <>
        if(w.net && n == nil, do: " (not connected)", else: "")

    act =
      st.windows
      |> Enum.with_index(1)
      |> Enum.filter(fn {x, _} -> x.activity > 0 end)
      |> Enum.map(fn {x, i} -> style(ui, Integer.to_string(i), :"act#{x.activity}") <> sgr(ui, :bar) end)

    parts = [br.(Calendar.strftime(local_now(), "%H:%M")), br.(nick), br.(where)] ++
      if(act != [], do: [br.("Act: " <> Enum.join(act, ","))], else: []) ++
      if(w.scroll > 0, do: [style(ui, "-- more --", :act3) <> sgr(ui, :bar)], else: []) ++
      # (a /list coming in: how many so far)
      for({net, got} <- st.listing, do: br.("listing #{net}: #{length(got)} channels")) ++
      # (a connection lost: when the next try is)
      for({net, %{at: at}} when at != nil <- ui.retry, do: br.("#{net}: reconnecting in #{max(div(at - System.monotonic_time(:millisecond) + 999, 1000), 0)} s"))

    line = if ui.message, do: " " <> ui.message, else: " " <> Enum.join(parts, " ")
    sgr(ui, :bar) <> fit(line, cols) <> sgr(ui, :bar) <> reset(ui)
  end

  # The prompt and the input (its end, when it's longer than the screen); the cursor's column.
  defp input_line(st, ui, {_, cols}) do
    w = Session.current(st)
    prompt = if ui.prefix, do: "C-x- ", else: "[#{w.name}] "
    pw = Width.string(prompt)
    room = max(cols - pw - 1, 5)
    buf = ui.input.buf
    before = String.slice(buf, 0, ui.input.pos)
    bw = Width.string(before)
    # (scrolled so that the cursor shows)
    skip = if bw > room, do: bw - room, else: 0
    {shown, _} = Width.slice(buf, skip, room)
    {pw + bw - skip, style(ui, prompt, :bracket) <> shown}
  end

  defp window_list(st, ui, h) do
    rows =
      st.windows
      |> Enum.with_index()
      |> Enum.map(fn {w, i} ->
        label = Width.pad(" #{i + 1}.#{w.name}", @list_width)

        cond do
          i == st.current -> style(ui, label, :current)
          w.activity > 0 -> style(ui, label, :"act#{w.activity}")
          true -> style(ui, label, :list)
        end
      end)

    Enum.take(rows, h) ++ List.duplicate(String.duplicate(" ", @list_width), max(h - length(rows), 0))
  end

  # The window's text: its newest lines (or from where it's scrolled to), wrapped, at the bottom.
  defp text_rows(w, st, ui, h, width) do
    new_since_mark = if w.mark && w.mark > 0 && w.count > w.mark, do: w.count - w.mark, else: nil
    me = Session.nick(st, w.net)
    _ = st
    trackbar = style(ui, String.duplicate("─", width), :trackbar)

    rows =
      w.lines
      |> Enum.with_index()
      |> Enum.drop(w.scroll)
      |> Enum.reduce_while([], fn {l, i}, acc ->
        # (the trackbar: above the lines that came since you left)
        acc = if new_since_mark && i == new_since_mark && i > w.scroll, do: [trackbar | acc], else: acc
        acc = render_line(l, ui, width, me, nil) ++ acc
        if length(acc) >= h, do: {:halt, acc}, else: {:cont, acc}
      end)

    rows = rows |> Enum.take(-h)
    List.duplicate("", max(h - length(rows), 0)) ++ Enum.map(rows, &(&1 <> reset(ui)))
  end

  @doc false
  # One line as screen rows: `HH:MM <@nick> text`, wrapped under the text's start.
  def render_line(%{kind: :backlog} = l, ui, width, _me, _kind), do: wrap(style(ui, l.text, :trackbar), width, 17)

  def render_line(l, ui, width, me, _kind) do
    time = style(ui, l.time, :time) <> " "
    nick_part = nick_part(l, ui, me)
    body = body(l, ui)
    head = time <> nick_part
    indent = min(Lepton.Style.width(head), div(width, 2))
    wrap(head <> body, width, indent)
  end

  defp nick_part(%{kind: kind} = l, ui, _me) when kind in [:msg] do
    n = l.prefix <> l.nick
    cond do
      l.own -> "<" <> style(ui, n, :own) <> "> "
      l.hl -> "<" <> style(ui, n, :hl) <> "> "
      true -> "<" <> style(ui, l.prefix, :dim) <> nick_color(ui, l.nick) <> "> "
    end
  end

  defp nick_part(%{kind: :action} = l, ui, _), do: style(ui, " * ", :action) <> (if l.own, do: style(ui, l.nick, :own), else: nick_color(ui, l.nick)) <> " "
  defp nick_part(%{kind: :notice} = l, ui, _), do: style(ui, "-", :notice) <> nick_color(ui, l.nick) <> style(ui, "-", :notice) <> " "

  defp nick_part(l, ui, _) do
    marker = case l.kind do
      :error -> style(ui, "-!-", :error)
      :join -> style(ui, "-->", :join)
      k when k in [:part, :quit] -> style(ui, "<--", :part)
      _ -> style(ui, "-!-", :info)
    end

    net = if l.net && l.net != "", do: style(ui, l.net, :dim) <> " ", else: ""
    marker <> " " <> net
  end

  defp body(%{kind: kind} = l, ui) when kind in [:msg, :action, :notice] do
    text = Message.format(l.text, ui.color)
    if l.hl and ui.color, do: sgr(ui, :hl_text) <> String.replace(text, "\e[0m", "\e[0m" <> sgr(ui, :hl_text)), else: text
  end

  defp body(%{kind: :error} = l, ui), do: style(ui, Message.strip(l.text), :error)
  defp body(l, ui), do: Message.format(l.text, ui.color)

  defp plain_line(%{kind: :backlog} = l), do: l.text
  defp plain_line(%{kind: :msg} = l), do: "<#{l.prefix}#{l.nick}> #{Message.strip(l.text)}"
  defp plain_line(%{kind: :action} = l), do: "* #{l.nick} #{Message.strip(l.text)}"
  defp plain_line(%{kind: :notice} = l), do: "-#{l.nick}- #{Message.strip(l.text)}"
  defp plain_line(l), do: "-!- " <> Message.strip(l.text)

  @doc "`text` (with escapes) in rows of `width` columns, rows after the first indented by `indent`."
  def wrap(text, width, indent \\ 0) do
    width = max(width, 10)
    tokens = Regex.split(~r/(\e\[[0-9;]*m)/, text, include_captures: true, trim: true)

    pad = String.duplicate(" ", indent)

    # (`sp`: the row's last space, {its byte offset, the width up to it}, to break there)
    {rows, cur, _w, _sgr, _sp} =
      Enum.reduce(tokens, {[], "", 0, "", nil}, fn tok, {rows, cur, w, sgr, sp} ->
        if String.starts_with?(tok, "\e[") do
          {rows, cur <> tok, w, if(tok == "\e[0m", do: "", else: sgr <> tok), sp}
        else
          Enum.reduce(String.graphemes(tok), {rows, cur, w, sgr, sp}, fn g, {rows, cur, w, sgr, sp} ->
            gw = Width.grapheme(g)

            cond do
              w + gw <= width and g == " " -> {rows, cur <> g, w + gw, sgr, {byte_size(cur), w}}
              w + gw <= width -> {rows, cur <> g, w + gw, sgr, sp}
              # at the last space, when it isn't too far back
              sp != nil and elem(sp, 1) > indent and w - elem(sp, 1) < div(width, 3) ->
                {at, sw} = sp
                rest = binary_part(cur, at + 1, byte_size(cur) - at - 1)
                {[binary_part(cur, 0, at) | rows], pad <> sgr <> rest <> g, indent + (w - sw - 1) + gw, sgr, nil}

              true -> {[cur | rows], pad <> sgr <> g, indent + gw, sgr, nil}
            end
          end)
        end
      end)

    Enum.reverse([cur | rows])
  end

  # `text` (with escapes) cut or padded to `cols` columns.
  defp fit(text, cols) do
    first = text |> wrap(cols, 0) |> hd()
    first <> String.duplicate(" ", max(cols - Lepton.Style.width(first), 0))
  end

  defp nick_color(_ui, nil), do: ""
  defp nick_color(%{color: false}, nick), do: nick

  defp nick_color(_ui, nick) do
    c = Enum.at(@nick_colors, rem(:erlang.phash2(String.downcase(nick)), length(@nick_colors)))
    "\e[38;5;#{c}m" <> nick <> "\e[0m"
  end

  defp style(%{color: false}, text, _), do: text
  defp style(ui, text, :current), do: "\e[7m" <> text <> reset(ui)
  defp style(ui, text, which), do: sgr(ui, which) <> text <> reset(ui)

  defp sgr(%{color: false}, _), do: ""
  defp sgr(_ui, which), do: "\e[" <> @theme[which] <> "m"

  defp reset(%{color: false}), do: ""
  defp reset(_), do: "\e[0m"

  defp bar(%{color: false}, text, _), do: text
  defp bar(ui, text, which), do: sgr(ui, which) <> text <> reset(ui)

  defp inspect_key(k) when is_binary(k), do: k
  defp inspect_key(k), do: inspect(k)

  defp local_now do
    :calendar.local_time() |> NaiveDateTime.from_erl!()
  end
end
