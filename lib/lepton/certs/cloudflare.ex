defmodule Lepton.Certs.Cloudflare do
  @moduledoc """
  Let's Encrypt's DNS-01 challenge through Cloudflare's API: the TXT
  record `_acme-challenge.NAME` is added to the name's zone for the check
  and removed after. Nothing needs to reach this machine, so it works
  behind NAT or a Cloudflare Tunnel, and for wildcard names (`*.NAME`).

  The API token (Cloudflare: My Profile, API Tokens, "Edit zone DNS",
  for the zone) is kept in `/var/lib/lepton/certs/acme/cloudflare.token`
  (root only; `cert cloudflare` saves it), or comes from
  `CLOUDFLARE_API_TOKEN`.
  """

  @api "https://api.cloudflare.com/client/v4"

  def token_path, do: Path.join([Lepton.Certs.dir(), "acme", "cloudflare.token"])

  @doc "The API token: `CLOUDFLARE_API_TOKEN`, else the one kept; nil if none."
  def token do
    case System.get_env("CLOUDFLARE_API_TOKEN") do
      t when is_binary(t) and t != "" ->
        t

      _ ->
        case File.read(token_path()) do
          {:ok, t} -> if String.trim(t) != "", do: String.trim(t)
          _ -> nil
        end
    end
  end

  @doc "Check `token` with Cloudflare, then keep it. `:ok` or `{:error, msg}`."
  def save_token(token, opts \\ []) do
    token = String.trim(token || "")

    with true <- token != "" || {:error, "no token given"},
         {:ok, %{"status" => "active"}} <- call(:get, "/user/tokens/verify", nil, Keyword.put(opts, :token, token)) do
      File.mkdir_p!(Path.dirname(token_path()))
      File.write!(token_path(), token <> "\n")
      File.chmod!(token_path(), 0o600)
      :ok
    else
      {:ok, %{"status" => status}} -> {:error, "the token is #{status}"}
      {:error, msg} -> {:error, msg}
    end
  end

  @doc "Add the TXT record `name` = `value`; `{:ok, {zone_id, record_id}}` or `{:error, msg}`."
  def add_txt(name, value, opts \\ []) do
    with {:ok, zone} <- zone_id(name, opts),
         {:ok, %{"id" => id}} <- call(:post, "/zones/#{zone}/dns_records", %{"type" => "TXT", "name" => name, "content" => value, "ttl" => 60}, opts) do
      {:ok, {zone, id}}
    end
  end

  @doc "Remove a record `add_txt/3` added."
  def remove({zone, id}, opts \\ []), do: call(:delete, "/zones/#{zone}/dns_records/#{id}", nil, opts)

  # The zone a name is in: the name itself, or the nearest parent
  # Cloudflare has as a zone (_acme-challenge.www.example.com: example.com).
  defp zone_id(name, opts) do
    labels = String.split(name, ".")

    candidates = for i <- 0..max(length(labels) - 2, 0), do: labels |> Enum.drop(i) |> Enum.join(".")

    Enum.reduce_while(candidates, {:error, "no Cloudflare zone for #{name} that the token can see"}, fn zone, acc ->
      case call(:get, "/zones?name=#{zone}", nil, opts) do
        {:ok, [%{"id" => id} | _]} -> {:halt, {:ok, id}}
        {:ok, _} -> {:cont, acc}
        {:error, _} = e -> {:halt, e}
      end
    end)
  end

  # A request to the API: `{:ok, result}` or `{:error, msg}` (Cloudflare's errors said).
  defp call(method, path, body, opts) do
    token = opts[:token] || token()
    base = opts[:cloudflare_api] || @api

    if token == nil do
      {:error, "no Cloudflare API token: sudo cert cloudflare (or set CLOUDFLARE_API_TOKEN)"}
    else
      :inets.start()
      :ssl.start()
      url = base <> path
      headers = [{~c"authorization", String.to_charlist("Bearer " <> token)}]
      ssl = if url =~ ~r{^https://(127\.0\.0\.1|localhost)}, do: Lepton.Git.Remote.ssl_opts(insecure: true), else: Lepton.Git.Remote.ssl_opts([])

      req =
        if body,
          do: {String.to_charlist(url), headers, ~c"application/json", JSON.encode!(body)},
          else: {String.to_charlist(url), headers}

      case :httpc.request(method, req, [ssl: ssl, timeout: 30_000], [body_format: :binary], Lepton.Proxy.httpc_profile(url)) do
        {:ok, {{_, _code, _}, _, resp}} ->
          case JSON.decode(resp) do
            {:ok, %{"success" => true, "result" => result}} -> {:ok, result}
            {:ok, %{"errors" => [_ | _] = errors}} -> {:error, "Cloudflare: " <> Enum.map_join(errors, "; ", &"#{&1["message"]} (#{&1["code"]})")}
            _ -> {:error, "Cloudflare: unexpected answer to #{path}"}
          end

        {:error, e} ->
          {:error, "Cloudflare: #{inspect(e)}"}
      end
    end
  end

  @doc """
  Wait until public DNS (Cloudflare's and Google's resolvers) answers
  `name` with the TXT `value`, as Let's Encrypt will look: at most
  `timeout` ms. `:ok` or `{:error, msg}`.
  """
  def await_txt(name, value, timeout \\ 120_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    await(String.to_charlist(name), value, deadline)
  end

  defp await(name, value, deadline) do
    found? =
      Enum.all?([{1, 1, 1, 1}, {8, 8, 8, 8}], fn ns ->
        case :inet_res.resolve(name, :in, :txt, nameservers: [{ns, 53}], timeout: 3000, retry: 1) do
          {:ok, msg} -> Enum.any?(:inet_dns.msg(msg, :anlist), fn rr -> :inet_dns.rr(rr, :type) == :txt and value in Enum.map(:inet_dns.rr(rr, :data), &to_string/1) end)
          _ -> false
        end
      end)

    cond do
      found? -> :ok
      System.monotonic_time(:millisecond) > deadline -> {:error, "#{name}'s TXT record didn't show in public DNS in time"}
      true -> Process.sleep(3000); await(name, value, deadline)
    end
  end
end
