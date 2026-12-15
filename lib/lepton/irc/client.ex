defmodule Lepton.IRC.Client do
  @moduledoc """
  One connection to an IRC server: TLS (the default) or plain TCP,
  registration (`CAP` negotiation, SASL PLAIN when a password is
  configured, `NICK`/`USER`, another nick when the one asked for is
  taken), and answering the server's `PING`s.

  Every message the server sends goes to the owner as
  `{:irc, client, {:message, %Lepton.IRC.Message{}}}`; the owner also
  gets `{:irc, client, {:status, text}}` (connecting, connected),
  `{:irc, client, {:registered, nick}}` and, when the connection ends,
  `{:irc, client, {:closed, reason}}` (the process then stops). It stops
  with its owner, too.
  """

  use GenServer

  alias Lepton.IRC.Message

  # What we ask the server for, when it offers it.
  @caps ~w(server-time multi-prefix away-notify account-notify)

  @doc """
  Connect, for `owner`. `opts`: `:host`, `:port`, `:tls` (true),
  `:insecure` (don't check the certificate), `:cacerts` (more
  authorities to trust, DER), `:env` (a command's, for its `all_proxy`),
  `:nick`, `:user`,
  `:realname`, `:password` (the server's), `:sasl` (`{user, password}`: SASL
  PLAIN), `:cert` (a PEM file: a client certificate, CertFP, and SASL
  EXTERNAL when there's no `:sasl`).
  """
  def start(owner, opts), do: GenServer.start(__MODULE__, {owner, Map.new(opts)})

  @doc "Send a raw line (`Message.build/2` makes one)."
  def send_line(client, line), do: GenServer.cast(client, {:send, line})

  @doc "Leave the server with `message`, and stop."
  def quit(client, message \\ "Leaving"), do: GenServer.cast(client, {:quit, message})

  @doc "The nick the connection has now."
  def nick(client), do: GenServer.call(client, :nick)

  @impl true
  def init({owner, opts}) do
    Process.monitor(owner)
    # Keep-alive: a PING after `ping_after` ms of silence; no answer in `ping_timeout` ms, the connection's dead (checked each `tick` ms).
    opts = Map.merge(%{port: if(Map.get(opts, :tls, true), do: 6697, else: 6667), tls: true, insecure: false, password: nil, sasl: nil, cert: nil, ping_after: 60_000, ping_timeout: 60_000, tick: 10_000}, opts)
    nick = opts[:nick] || "lepton"
    st = %{owner: owner, opts: opts, sock: nil, mod: nil, nick: nick, tries: 0, registered: false, caps: [], ls: [], last_rx: now(), ping_sent: nil}
    {:ok, st, {:continue, :connect}}
  end

  @impl true
  def handle_continue(:connect, st) do
    %{host: host, port: port, tls: tls} = st.opts
    tell(st, {:status, "Connecting to #{host}:#{port}#{if tls, do: " (TLS)", else: ""}..."})

    with c when is_binary(c) <- st.opts.cert,
         {:error, why} <- Lepton.IRC.Cert.ssl_opts(c) do
      tell(st, {:status, "Not using the certificate: #{why}"})
    end

    case connect(host, port, st.opts) do
      {:ok, mod, sock} ->
        st = %{st | sock: sock, mod: mod, last_rx: now()}
        Process.send_after(self(), :keepalive, st.opts.tick)
        tell(st, {:status, "Connected to #{host}:#{port}; logging in as #{st.nick}"})
        if st.opts.password, do: out(st, Message.build("PASS", [st.opts.password]))
        out(st, "CAP LS 302")
        out(st, Message.build("NICK", [st.nick]))
        out(st, Message.build("USER", [st.opts[:user] || st.nick, "0", "*", st.opts[:realname] || st.nick]))
        {:noreply, st}

      {:error, why} ->
        tell(st, {:closed, "can't connect to #{host}:#{port}: #{describe(why)}"})
        {:stop, :normal, st}
    end
  end

  defp connect(host, port, opts) do
    tcp = [:binary, packet: :line, active: :once, recbuf: 65536, buffer: 65536, send_timeout: 15_000]
    host_c = String.to_charlist(host)

    ssl = if opts.insecure, do: Lepton.Git.Remote.ssl_opts(insecure: true), else: Lepton.Git.Remote.ssl_opts([])
    # (more authorities to trust: DER certificates)
    ssl = if opts[:cacerts], do: Keyword.update(ssl, :cacerts, opts[:cacerts], &(&1 ++ opts[:cacerts])), else: ssl

    # (a client certificate: CertFP)
    ssl =
      case opts[:cert] && Lepton.IRC.Cert.ssl_opts(opts[:cert]) do
        {:ok, mine} -> ssl ++ mine
        _ -> ssl
      end

    # Through the proxies Lepton's set to use (`proxy set`, `all_proxy`: Tor's SOCKS port, say)
    case Lepton.Proxy.chain(host, :tcp, opts[:env] || %{}) do
      [] ->
        if opts.tls do
          with {:ok, s} <- :ssl.connect(host_c, port, tcp ++ ssl ++ sni(host), 20_000), do: {:ok, :ssl, s}
        else
          with {:ok, s} <- :gen_tcp.connect(host_c, port, tcp, 20_000), do: {:ok, :gen_tcp, s}
        end

      hops ->
        with {:ok, sock} <- Lepton.Proxy.connect(host, port, hops, 60_000) do
          if opts.tls do
            :inet.setopts(sock, packet: :raw, active: false)
            with {:ok, s} <- :ssl.connect(sock, [:binary, packet: :line, active: :once] ++ ssl ++ sni(host), 60_000), do: {:ok, :ssl, s}
          else
            :inet.setopts(sock, Keyword.drop(tcp, [:binary]))
            {:ok, :gen_tcp, sock}
          end
        end
    end
  end

  # (an address isn't a name to ask the server for)
  defp sni(host) do
    case :inet.parse_address(String.to_charlist(host)) do
      {:ok, _} -> []
      _ -> [server_name_indication: String.to_charlist(host)]
    end
  end

  @doc false
  def describe({:tls_alert, {_, text}}) do
    text = to_string(text)

    cond do
      text =~ "hostname_check_failed" -> "TLS: the server's certificate is for another name (\"insecure\" in its network line skips the check)"
      text =~ ~r/unknown_ca|Unknown CA|selfsigned|Bad Certificate/i -> "TLS: the server's certificate isn't from an authority Lepton trusts (\"insecure\" in its network line skips the check)"
      text =~ ~r/expired/i -> "TLS: the server's certificate has expired"
      true -> "TLS: " <> (text |> String.split("\n") |> hd())
    end
  end
  def describe(:nxdomain), do: "no such host"
  def describe(:econnrefused), do: "connection refused"
  def describe(:timeout), do: "timed out"
  def describe(:closed), do: "the server closed the connection"
  def describe(other) when is_binary(other), do: other
  def describe(other) when is_atom(other), do: to_string(:inet.format_error(other))
  def describe(other), do: inspect(other)

  @impl true
  def handle_call(:nick, _from, st), do: {:reply, st.nick, st}

  @impl true
  def handle_cast({:send, line}, st) do
    out(st, line)
    {:noreply, st}
  end

  def handle_cast({:quit, msg}, st) do
    out(st, Message.build("QUIT", [msg]))
    close(st)
    tell(st, {:closed, "quit"})
    {:stop, :normal, %{st | sock: nil}}
  end

  @impl true
  def handle_info({proto, sock, data}, %{sock: sock} = st) when proto in [:tcp, :ssl] do
    # (anything from the server: it's there)
    st = %{st | last_rx: now(), ping_sent: nil}

    st =
      case String.trim_trailing(data, "\n") |> String.trim_trailing("\r") do
        "" -> st
        line -> handle(Message.parse(line), st)
      end

    active(st)
    {:noreply, st}
  end

  def handle_info({closed, sock}, %{sock: sock} = st) when closed in [:tcp_closed, :ssl_closed] do
    tell(st, {:closed, "the server closed the connection"})
    {:stop, :normal, %{st | sock: nil}}
  end

  def handle_info({err, sock, why}, %{sock: sock} = st) when err in [:tcp_error, :ssl_error] do
    tell(st, {:closed, describe(why)})
    {:stop, :normal, %{st | sock: nil}}
  end

  def handle_info({:DOWN, _, :process, owner, _}, %{owner: owner} = st) do
    out(st, Message.build("QUIT", ["Leaving"]))
    close(st)
    {:stop, :normal, st}
  end

  # Quiet for a while: a PING; still nothing long after it: the connection's gone
  # (a Tor circuit broken, a network that dropped it without a word).
  def handle_info(:keepalive, %{sock: nil} = st), do: {:noreply, st}

  def handle_info(:keepalive, st) do
    t = now()

    cond do
      st.ping_sent && t - st.ping_sent >= st.opts.ping_timeout ->
        close(st)
        tell(st, {:closed, "no answer from the server for #{div(t - st.last_rx, 1000)} s (ping timeout)"})
        {:stop, :normal, %{st | sock: nil}}

      st.ping_sent == nil and t - st.last_rx >= st.opts.ping_after ->
        out(st, "PING :lepton-#{t}")
        Process.send_after(self(), :keepalive, st.opts.tick)
        {:noreply, %{st | ping_sent: t}}

      true ->
        Process.send_after(self(), :keepalive, st.opts.tick)
        {:noreply, st}
    end
  end

  def handle_info(_, st), do: {:noreply, st}

  defp now, do: System.monotonic_time(:millisecond)

  # -- the protocol's housekeeping; everything goes on to the owner too --

  defp handle(%Message{command: "PING", params: p}, st) do
    out(st, Message.build("PONG", p))
    st
  end

  defp handle(%Message{command: "CAP", params: [_, sub | rest]}, st), do: cap(String.upcase(sub), rest, st)

  defp handle(%Message{command: "AUTHENTICATE", params: ["+"]}, %{opts: %{sasl: nil}} = st) do
    # EXTERNAL: the certificate says who; the identity's left empty
    out(st, "AUTHENTICATE +")
    st
  end

  defp handle(%Message{command: "AUTHENTICATE", params: ["+"]}, %{opts: %{sasl: {user, pass}}} = st) do
    out(st, "AUTHENTICATE " <> Base.encode64(user <> <<0>> <> user <> <<0>> <> pass))
    st
  end

  # SASL done (903), or failed (902, 904, 905, 906, 908): carry on either way.
  defp handle(%Message{command: c} = m, st) when c in ~w(900 903 902 904 905 906 908) do
    hint = if mechanism(st) == "EXTERNAL", do: " (with the certificate: has it been added to your account? /msg NickServ CERT ADD, once logged in with your password)", else: ""
    if c not in ~w(900 903), do: tell(st, {:status, "SASL login failed: " <> (List.last(m.params) || "") <> hint})
    if c != "900", do: out(st, "CAP END")
    forward(m, st)
  end

  defp handle(%Message{command: "001", params: [nick | _]} = m, st) do
    st = %{st | nick: nick, registered: true}
    tell(st, {:registered, nick})
    forward(m, st)
  end

  # The nick is taken (433) or not allowed (432) before we're in: try another.
  defp handle(%Message{command: c} = m, %{registered: false} = st) when c in ["433", "432", "436"] do
    st = %{st | tries: st.tries + 1}
    nick = alternative(st.opts[:nick] || "lepton", st.tries)
    out(st, Message.build("NICK", [nick]))
    forward(m, %{st | nick: nick})
  end

  defp handle(%Message{command: "NICK", nick: old, params: [new | _]} = m, st) do
    st = if String.downcase(old || "") == String.downcase(st.nick), do: %{st | nick: new}, else: st
    forward(m, st)
  end

  defp handle(m, st), do: forward(m, st)

  defp forward(m, st) do
    tell(st, {:message, m})
    st
  end

  @doc "The nick to try after `nick` was taken `n` times: nick_, nick__, then nick1, nick2..."
  def alternative(nick, n) when n <= 2, do: nick <> String.duplicate("_", n)
  def alternative(nick, n), do: nick <> Integer.to_string(n - 2)

  # CAP LS: the server's capabilities (maybe over several lines, "*" before the last).
  defp cap("LS", rest, st) do
    {more, list} =
      case rest do
        ["*", list] -> {true, list}
        [list | _] -> {false, list}
        [] -> {false, ""}
      end

    offered = for c <- String.split(list), do: c |> String.split("=", parts: 2) |> hd()
    ls = st.ls ++ offered

    if more do
      %{st | ls: ls}
    else
      want = Enum.filter(@caps, &(&1 in ls)) ++ if(mechanism(st) && "sasl" in ls, do: ["sasl"], else: [])
      if want == [], do: out(st, "CAP END"), else: out(st, Message.build("CAP", ["REQ", Enum.join(want, " ")]))
      %{st | ls: ls}
    end
  end

  defp cap("ACK", rest, st) do
    acked = String.split(List.last(rest) || "")
    st = %{st | caps: st.caps ++ acked}
    if "sasl" in acked, do: out(st, "AUTHENTICATE " <> mechanism(st)), else: out(st, "CAP END")
    st
  end

  defp cap("NAK", _rest, st) do

    out(st, "CAP END")
    st
  end

  defp cap(_, _rest, st), do: st

  # PLAIN with a password; EXTERNAL with a certificate (over TLS) and no password.
  defp mechanism(%{opts: %{sasl: {_, _}}}), do: "PLAIN"
  defp mechanism(%{opts: %{cert: c, tls: true}}) when is_binary(c), do: "EXTERNAL"
  defp mechanism(_), do: nil

  defp out(%{sock: nil}, _line), do: :ok
  defp out(%{mod: mod, sock: sock}, line), do: mod.send(sock, line <> "\r\n")

  defp active(%{mod: :ssl, sock: s}), do: :ssl.setopts(s, active: :once)
  defp active(%{mod: :gen_tcp, sock: s}), do: :inet.setopts(s, active: :once)
  defp active(_), do: :ok

  defp close(%{sock: nil}), do: :ok
  defp close(%{mod: mod, sock: s}), do: mod.close(s)

  defp tell(st, event), do: send(st.owner, {:irc, self(), event})
end
