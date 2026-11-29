defmodule Lepton.Mail.SMTP do
  @moduledoc """
  Handing a message to a mail server (RFC 5321): TLS from the start
  (port 465) or STARTTLS (587; a server that doesn't offer it is refused
  rather than sent a password in the clear), `AUTH PLAIN` or `LOGIN`,
  then `MAIL FROM`, `RCPT TO`, `DATA`. Certificates are checked as
  everywhere in Lepton; connections go through Lepton's proxy, if one is
  set (`Lepton.Proxy`: Tor, say).
  """

  @timeout 60_000

  @doc """
  Send `data` (the message, CRLF lines, dots not yet doubled) from `from`
  to `rcpts`. `opts`: `:host`, `:port`, `:tls` (`:on`, `:starttls`,
  `:off`), `:user`, `:password`, `:env` (for `all_proxy`), `:cacerts`
  (more authorities, DER), `:helo` (this machine's name), `:log` (a
  function given each line of the conversation, passwords left out).
  Returns `:ok`, `{:partial, refused}` (some recipients refused), or
  `{:error, :temporary | :permanent, message}`.
  """
  def send(opts, from, rcpts, data) do
    opts = Map.new(opts)
    log = opts[:log] || fn _ -> :ok end

    with {:ok, c} <- connect(opts),
         c = Map.put(c, :log, log) do
      try do
        session(c, opts, from, rcpts, data)
      after
        close(c)
      end
    end
  end

  defp session(c, opts, from, rcpts, data) do
    helo = opts[:helo] || "localhost"

    with {:ok, _} <- expect(c, 220),
         {:ok, caps} <- ehlo(c, helo),
         {:ok, c, caps} <- starttls(c, opts, caps, helo),
         :ok <- auth(c, opts, caps),
         {:ok, _} <- command(c, "MAIL FROM:<#{from}>", 250),
         {:ok, refused} <- recipients(c, rcpts),
         {:ok, _} <- command(c, "DATA", 354),
         :ok <- put(c, dot_stuff(data) <> if(String.ends_with?(data, "\r\n"), do: ".\r\n", else: "\r\n.\r\n"), "(the message, #{byte_size(data)} bytes)"),
         {:ok, _} <- expect(c, 250) do
      _ = command(c, "QUIT", 221)
      if refused == [], do: :ok, else: {:partial, refused}
    end
  end

  # -- connecting ------------------------------------------------------------------------

  defp connect(opts) do
    host = opts.host
    tls = opts[:tls] || :starttls
    port = opts[:port] || %{on: 465, starttls: 587, off: 25}[tls]
    hops = Lepton.Proxy.chain(host, :tcp, opts[:env] || %{})

    tcp =
      case hops do
        [] ->
          case :gen_tcp.connect(String.to_charlist(host), port, [:binary, active: false, packet: :line], @timeout) do
            {:ok, s} -> {:ok, s}
            {:error, why} -> {:error, :temporary, "can't connect to #{host}:#{port}: #{reason(why)}"}
          end

        hops ->
          case Lepton.Proxy.connect(host, port, hops, @timeout) do
            {:ok, s} -> :inet.setopts(s, packet: :line); {:ok, s}
            {:error, why} -> {:error, :temporary, why}
          end
      end

    with {:ok, sock} <- tcp do
      c = %{mod: :gen_tcp, sock: sock, host: host, port: port}
      if tls == :on, do: upgrade(c, opts), else: {:ok, c}
    end
  end

  defp upgrade(c, opts) do
    ssl = Lepton.Git.Remote.ssl_opts([])
    ssl = if opts[:cacerts], do: Keyword.update(ssl, :cacerts, opts[:cacerts], &(&1 ++ opts[:cacerts])), else: ssl
    sni = case :inet.parse_address(String.to_charlist(c.host)) do
      {:ok, _} -> []
      _ -> [server_name_indication: String.to_charlist(c.host)]
    end

    :inet.setopts(c.sock, packet: :raw)

    case :ssl.connect(c.sock, [:binary, active: false, packet: :line] ++ ssl ++ sni, @timeout) do
      {:ok, s} -> {:ok, %{c | mod: :ssl, sock: s}}
      {:error, why} -> {:error, :temporary, "TLS with #{c.host}: #{Lepton.IRC.Client.describe(why)}"}
    end
  end

  defp close(c), do: c.mod.close(c.sock)

  # STARTTLS when asked for: refused if the server doesn't offer it.
  defp starttls(c, %{tls: :starttls} = opts, caps, helo) do
    if "STARTTLS" in caps do
      with {:ok, _} <- command(c, "STARTTLS", 220),
           {:ok, c2} <- upgrade(c, opts),
           c2 = Map.put(c2, :log, c.log),
           {:ok, caps} <- ehlo(c2, helo) do
        {:ok, c2, caps}
      end
    else
      {:error, :permanent, "#{c.host} doesn't offer STARTTLS: not sending over an unencrypted connection (\"tls off\" in the settings, if that's really meant)"}
    end
  end

  defp starttls(c, _opts, caps, _helo), do: {:ok, c, caps}

  defp ehlo(c, helo) do
    with {:ok, lines} <- command(c, "EHLO " <> helo, 250) do
      {:ok, lines |> tl() |> Enum.map(&(&1 |> String.split(" ") |> hd() |> String.upcase())) |> Kernel.++(auth_caps(lines))}
    end
  end

  # "AUTH PLAIN LOGIN" -> ["AUTH:PLAIN", "AUTH:LOGIN"]
  defp auth_caps(lines) do
    for l <- lines, [_, mechs] <- [Regex.run(~r/^AUTH[ =](.*)$/i, l)], m <- String.split(String.upcase(mechs)), do: "AUTH:" <> m
  end

  defp auth(_c, %{user: u}, _caps) when u in [nil, ""], do: :ok

  defp auth(c, %{user: user} = opts, caps) do
    pass = opts[:password] || ""

    cond do
      "AUTH:PLAIN" in caps ->
        with {:ok, _} <- command(c, "AUTH PLAIN " <> Base.encode64(<<0>> <> user <> <<0>> <> pass), 235, "AUTH PLAIN (password)"), do: :ok

      "AUTH:LOGIN" in caps ->
        with {:ok, _} <- command(c, "AUTH LOGIN", 334),
             {:ok, _} <- command(c, Base.encode64(user), 334, "(user name)"),
             {:ok, _} <- command(c, Base.encode64(pass), 235, "(password)") do
          :ok
        end

      true ->
        {:error, :permanent, "#{c.host} offers no login this client knows (PLAIN, LOGIN)"}
    end
  end

  defp recipients(c, rcpts) do
    {ok, refused} =
      Enum.reduce(rcpts, {[], []}, fn r, {ok, refused} ->
        case command(c, "RCPT TO:<#{r}>", [250, 251]) do
          {:ok, _} -> {[r | ok], refused}
          {:error, _, why} -> {ok, [{r, why} | refused]}
        end
      end)

    if ok == [] do
      {kind, why} = if Enum.any?(refused, fn {_, w} -> w =~ ~r/^4/ end), do: {:temporary, "every recipient was refused"}, else: {:permanent, "every recipient was refused"}
      {:error, kind, why <> ": " <> Enum.map_join(Enum.reverse(refused), "; ", fn {r, w} -> "#{r}: #{w}" end)}
    else
      {:ok, Enum.reverse(refused)}
    end
  end

  # -- the conversation ----------------------------------------------------------------------

  defp command(c, line, want, shown \\ nil) do
    with :ok <- put(c, line <> "\r\n", shown || line), do: expect(c, want)
  end

  defp put(c, data, shown) do
    c.log.("> " <> shown)

    case c.mod.send(c.sock, data) do
      :ok -> :ok
      {:error, why} -> {:error, :temporary, "connection to #{c.host} lost: #{reason(why)}"}
    end
  end

  # A reply (maybe several lines: "250-..." then "250 ..."): `{:ok, texts}` if its code is wanted.
  defp expect(c, want) do
    case read_reply(c, []) do
      {:ok, code, lines} ->
        if code in List.wrap(want) do
          {:ok, lines}
        else
          kind = if code >= 500, do: :permanent, else: :temporary
          {:error, kind, "#{code} #{Enum.join(lines, " ")}"}
        end

      {:error, why} ->
        {:error, :temporary, "#{c.host}: #{reason(why)}"}
    end
  end

  defp read_reply(c, acc) do
    case c.mod.recv(c.sock, 0, @timeout) do
      {:ok, line} ->
        line = String.trim_trailing(line, "\r\n") |> String.trim_trailing("\n")
        c.log.("< " <> line)

        case line do
          <<_code::binary-3, "-", text::binary>> -> read_reply(c, [text | acc])
          <<code::binary-3, rest::binary>> ->
            case Integer.parse(code) do
              {n, ""} -> {:ok, n, Enum.reverse([String.trim_leading(rest) | acc])}
              _ -> {:error, "a reply this client doesn't understand: #{line}"}
            end

          _ -> {:error, "a reply this client doesn't understand: #{line}"}
        end

      {:error, why} ->
        {:error, why}
    end
  end

  @doc "Lines starting with a dot get another (RFC 5321 4.5.2)."
  def dot_stuff(data), do: Regex.replace(~r/(^|\r\n)\./, data, "\\1..")

  defp reason(:closed), do: "the server closed the connection"
  defp reason(:timeout), do: "no answer (timed out)"
  defp reason(why) when is_binary(why), do: why
  defp reason(why), do: Lepton.IRC.Client.describe(why)
end
