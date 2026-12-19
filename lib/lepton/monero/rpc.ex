defmodule Lepton.Monero.RPC do
  @moduledoc """
  JSON-RPC to a `monero-wallet-rpc` on this computer: HTTP on 127.0.0.1,
  with the digest authentication it uses (RFC 7616, MD5), so that other
  users of the computer can't use the wallet.
  """

  @doc """
  Call `method`: `{:ok, result}`, `{:error, message}` (the wallet's), or
  `{:unsure, why}`: the request was sent and no answer came, so it may
  have been done.
  """
  def call(%{port: port} = server, method, params \\ %{}, timeout \\ 60_000) do
    body = JSON.encode!(%{jsonrpc: "2.0", id: "0", method: method, params: params})

    case :gen_tcp.connect({127, 0, 0, 1}, port, [:binary, active: false, packet: :raw], 5000) do
      {:ok, s} ->
        try do
          # (the first answer is the challenge, asked without the request's
          # body; its nonce is good for this connection only)
          case request(s, "", nil, timeout) do
            {:ok, 401, headers, _} ->
              case request(s, body, authorization(headers, server), timeout) do
                {:ok, 200, _, answer} -> result(answer)
                {:ok, code, _, _} -> {:error, "the wallet answered with error #{code}"}
                {:error, why} -> {:unsure, "no answer from the wallet (#{inspect(why)})"}
              end

            {:ok, code, _, _} -> {:error, "the wallet answered with #{code}, not asking for its login"}
            {:error, why} -> {:error, "can't reach the wallet (#{inspect(why)})"}
          end
        after
          :gen_tcp.close(s)
        end

      {:error, why} ->
        {:error, "can't reach the wallet (#{inspect(why)})"}
    end
  end



  defp result(answer) do
    case JSON.decode(answer) do
      {:ok, %{"error" => %{"message" => m}}} -> {:error, m}
      {:ok, %{"result" => r}} -> {:ok, r}
      _ -> {:unsure, "the wallet's answer made no sense"}
    end
  end

  defp request(s, body, auth, timeout) do
    head = [
      "POST /json_rpc HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\nContent-Length: #{byte_size(body)}\r\n",
      if(auth, do: ["Authorization: ", auth, "\r\n"], else: []),
      "\r\n"
    ]

    with :ok <- :gen_tcp.send(s, [head, body]),
         {:ok, data} <- read(s, "", System.monotonic_time(:millisecond) + timeout),
         do: data
  end

  # A whole response: its headers, then Content-Length bytes.
  defp read(s, acc, until) do
    with [head, body] <- :binary.split(acc, "\r\n\r\n"),
         [status | lines] = String.split(head, "\r\n"),
         headers = for(l <- lines, [k, v] <- [String.split(l, ":", parts: 2)], do: {String.downcase(k), String.trim(v)}),
         len = headers |> List.keyfind("content-length", 0, {nil, "0"}) |> elem(1) |> String.to_integer(),
         true <- byte_size(body) >= len do
      [_, code | _] = String.split(status, " ")
      {:ok, {:ok, String.to_integer(code), headers, binary_part(body, 0, len)}}
    else
      _ ->
        case :gen_tcp.recv(s, 0, max(until - System.monotonic_time(:millisecond), 0)) do
          {:ok, more} -> read(s, acc <> more, until)
          err -> err
        end
    end
  end

  @doc false
  def authorization(headers, %{user: user, password: password}) do
    # (it offers MD5 and MD5-sess: MD5's challenge)
    challenges = for {"www-authenticate", "Digest " <> c} <- headers, do: fields(c)
    c = Enum.find(challenges, hd(challenges), &(String.upcase(&1["algorithm"] || "MD5") == "MD5"))
    cnonce = Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)
    ha1 = md5("#{user}:#{c["realm"]}:#{password}")
    ha2 = md5("POST:/json_rpc")
    response = md5("#{ha1}:#{c["nonce"]}:00000001:#{cnonce}:auth:#{ha2}")

    ~s(Digest username="#{user}", realm="#{c["realm"]}", nonce="#{c["nonce"]}", uri="/json_rpc", algorithm=MD5, qop=auth, nc=00000001, cnonce="#{cnonce}", response="#{response}")
  end

  defp fields(text), do: for([_, k, q, v] <- Regex.scan(~r/(\w+)=(?:"([^"]*)"|([^\s,]+))/, text <> " ") |> Enum.map(&pad/1), into: %{}, do: {String.downcase(k), if(q != "", do: q, else: v)})
  defp pad([a, b, c]), do: [a, b, c, ""]
  defp pad(l), do: l

  defp md5(s), do: :crypto.hash(:md5, s) |> Base.encode16(case: :lower)
end
