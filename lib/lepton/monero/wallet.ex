defmodule Lepton.Monero.Wallet do
  @moduledoc """
  A `monero-wallet-rpc` running as the user, for one window: started on
  a port of 127.0.0.1, with a random login only the window has (in a file
  only the user can read, gone once it has started). It ends with the
  process that started it.

  These are called one at a time (the wallet does one thing at a time),
  from the window's worker.
  """

  alias Lepton.Monero
  alias Lepton.Monero.RPC

  @doc """
  Start one: `{:ok, server}` once it answers. Options: `:user`, `:home`,
  `:node`, `:dir` (for its configuration: the runtime folder), `:extra`
  (more arguments, for tests).
  """
  def start(opts) do
    home = opts[:home]
    user = opts[:user]
    wallets = Monero.wallets_dir(home)
    server = %{port: Monero.free_port(), user: "lepton", password: Monero.secret()}


    config = """
    rpc-bind-ip=127.0.0.1
    rpc-bind-port=#{server.port}
    rpc-login=#{server.user}:#{server.password}
    rpc-ssl=disabled
    wallet-dir=#{wallets}
    daemon-address=#{opts[:node]}
    log-file=/dev/null
    log-level=0
    #{tls(opts[:node])}
    """

    with {:ok, conf} <- Monero.private_file(opts[:dir], config, user),
         {:ok, port, os_pid} <- Monero.spawn_program("monero-wallet-rpc", ["--config-file", conf, "--non-interactive"] ++ (opts[:extra] || []), user, home: home, cd: home, mkdir: wallets) do
      answer = wait(server, port, System.monotonic_time(:millisecond) + 20_000, [])
      File.rm(conf)
      with {:ok, server} <- answer, do: {:ok, Map.merge(server, %{program: port, os_pid: os_pid})}
    end
  end

  # HTTPS nodes: only the certificate checked here (`Monero.fingerprint/1`).
  # One that can't be reached or trusted now gets none (zeros), so the
  # wallet opens without it; `connect/2` tries again.
  defp tls("https://" <> _ = node) do
    fp = case Monero.fingerprint(node) do {:ok, fp} -> fp; _ -> <<0::256>> end
    "daemon-ssl=enabled\ndaemon-ssl-allowed-fingerprints=" <> (for(<<b <- fp>>, do: Base.encode16(<<b>>)) |> Enum.join(":"))
  end

  defp tls(_), do: "daemon-ssl=disabled"

  @doc "Have the open wallet use `node` (its certificate checked again): `:ok` or `{:error, why}`."
  def connect(s, node) do
    with {:ok, fp} <- Monero.fingerprint(node) do
      params = %{address: node, trusted: false, ssl_support: if(fp, do: "enabled", else: "disabled"), ssl_allow_any_cert: false}
      params = if fp, do: Map.put(params, :ssl_allowed_fingerprints, [Base.encode16(fp)]), else: params
      with {:ok, _} <- RPC.call(s, "set_daemon", params, 30_000), do: :ok
    end
  end

  defp wait(server, port, until, said) do
    receive do
      {^port, {:data, {_, line}}} -> wait(server, port, until, [line | said])
      {^port, {:exit_status, _}} -> {:error, why(said)}
    after
      100 ->
        case RPC.call(server, "get_version", %{}, 5000) do
          {:ok, _} -> {:ok, server}
          _ -> if System.monotonic_time(:millisecond) > until, do: {:error, "the wallet program didn't start"}, else: wait(server, port, until, said)
        end
    end
  end

  # (the first thing it complained of, without its colours, time and place)
  defp why(said) do
    said
    |> Enum.reverse()
    |> Enum.map(&(&1 |> String.replace(~r/\e\[[0-9;]*m/, "") |> String.replace(~r/^\S+ \S+\s+[EWI]\s+/, "") |> String.trim()))
    |> Enum.find("the wallet program stopped", &(&1 =~ ~r/error|fail|not |unable/i))
    |> String.slice(0, 200)
  end

  def stop(nil), do: :ok

  def stop(server) do
    RPC.call(server, "stop_wallet", %{}, 15_000)
    :ok
  end

  @doc "Look for new blocks now: `:ok`, or `{:error, why}` (no connection to the node)."
  def refresh(s) do
    case RPC.call(s, "refresh", %{}, 600_000) do
      {:ok, _} -> :ok
      {_, why} -> {:error, why}
    end
  end

  # -- wallets ---------------------------------------------------------------------------------

  def create(s, name, password) do
    with {:ok, _} <- RPC.call(s, "create_wallet", %{filename: name, password: password, language: "English"}, 60_000), do: seed(s)
  end

  def restore(s, name, password, words, height) do
    with {:ok, _} <- RPC.call(s, "restore_deterministic_wallet", %{filename: name, password: password, seed: words, restore_height: height, language: "English", autosave_current: true}, 120_000), do: :ok
  end

  def open(s, name, password) do
    with {:ok, _} <- RPC.call(s, "open_wallet", %{filename: name, password: password, autosave_current: true}, 120_000), do: :ok
  end

  def close(s), do: RPC.call(s, "close_wallet", %{}, 60_000)

  def seed(s) do
    with {:ok, %{"key" => words}} <- RPC.call(s, "query_key", %{key_type: "mnemonic"}), do: {:ok, words}
  end

  @doc "Where it is: `{:ok, %{balance, unlocked, height, address, transfers}}` (transfers newest first)."
  def status(s) do
    with {:ok, b} <- RPC.call(s, "get_balance", %{account_index: 0}),
         {:ok, %{"height" => h}} <- RPC.call(s, "get_height"),
         {:ok, a} <- RPC.call(s, "get_address", %{account_index: 0}),
         {:ok, t} <- transfers(s) do
      transfers = for({_, list} <- t, is_list(list), x <- list, do: transfer(x)) |> Enum.sort_by(&{-&1.time, if(&1.height == 0, do: 0, else: 1), -&1.height, &1.id})

      {:ok,
       %{
         balance: b["balance"],
         unlocked: b["unlocked_balance"],
         unlock_blocks: b["blocks_to_unlock"] || 0,
         height: h,
         address: a["address"],
         receive: a["addresses"] |> Enum.max_by(& &1["address_index"]) |> Map.take(["address", "address_index", "used"]),
         transfers: transfers
       }}
    end
  end

  # (those not in a block yet come from the node: without one, the rest)
  defp transfers(s) do
    ask = %{in: true, out: true, pending: true, failed: true, account_index: 0}
    with {:error, _} <- RPC.call(s, "get_transfers", Map.put(ask, :pool, true)), do: RPC.call(s, "get_transfers", ask)
  end

  defp transfer(x) do
    %{id: x["txid"], kind: x["type"], amount: x["amount"], fee: x["fee"] || 0, time: x["timestamp"] || 0, height: x["height"] || 0, confirmations: x["confirmations"] || 0, locked: x["locked"] == true}
  end

  @doc "A new address for this wallet (a subaddress: nobody can tell it's the same wallet)."
  def new_address(s) do
    with {:ok, %{"address" => a}} <- RPC.call(s, "create_address", %{account_index: 0}), do: {:ok, a}
  end

  @doc "Is `address` one this network knows? `:ok` or `{:error, why}`."
  def check_address(s, address) do
    case RPC.call(s, "validate_address", %{address: address, any_net_type: false, allow_openalias: false}) do
      {:ok, %{"valid" => true}} -> :ok
      {:ok, _} -> {:error, "That isn't a Monero address: check it was copied whole."}
      err -> err
    end
  end

  # -- sending ---------------------------------------------------------------------------------

  @doc """
  Make the transaction, without sending it: `{:ok, %{address, amount,
  fee, parts}}`, to be shown, and then given to `relay/2`. `amount` is
  `:all` for everything that can be spent.
  """
  def prepare(s, address, amount, priority \\ 0) do
    common = %{account_index: 0, priority: priority, do_not_relay: true, get_tx_metadata: true}

    with :ok <- check_address(s, address) do
      answer =
        case amount do
          :all -> RPC.call(s, "sweep_all", Map.merge(common, %{address: address, subaddr_indices_all: true}), 180_000)
          n -> RPC.call(s, "transfer_split", Map.merge(common, %{destinations: [%{amount: n, address: address}]}), 180_000)
        end

      case answer do
        {:ok, %{"tx_metadata_list" => parts, "amount_list" => amounts, "fee_list" => fees}} when parts != [] ->
          {:ok, %{address: address, amount: Enum.sum(amounts), fee: Enum.sum(fees), parts: parts}}

        {:ok, _} -> {:error, "There is nothing to send."}
        {:unsure, why} -> {:error, why}
        err -> err
      end
    end
  end

  @doc """
  Send a prepared transaction: `{:ok, ids}`; `{:error, why}`: nothing
  was sent; `{:partly, ids, why}`: some of its parts were, or may have
  been. Never tried again by itself: that could pay twice.
  """
  def relay(s, %{parts: parts}), do: relay(s, parts, [])

  defp relay(_s, [], ids), do: {:ok, Enum.reverse(ids)}

  defp relay(s, [part | rest], ids) do
    case RPC.call(s, "relay_tx", %{hex: part}, 120_000) do
      {:ok, %{"tx_hash" => id}} -> relay(s, rest, [id | ids])
      # (the connection to the node lost: it may have had the transaction already)
      {:error, why} when ids == [] -> if why =~ ~r/connection|timeout/i, do: {:partly, [], why}, else: {:error, why}
      {_, why} -> {:partly, Enum.reverse(ids), why}
    end
  end
end
