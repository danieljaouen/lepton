defmodule Lepton.Monero do
  @moduledoc """
  Monero (XMR) on the desktop: a wallet that sends and receives, and a
  miner (`Lepton.Monero.Window`). The work is done by Monero's own
  wallet (`monero-wallet-rpc`, `Lepton.Monero.Wallet`) and XMRig
  (`Lepton.Monero.Miner`), the `monero` app, run as the user; nothing
  here does cryptography of its own, or sees a key except to show the
  25 words when asked.

  Wallets are Monero's own files, in `~/Monero/wallets` (where its other
  programs look too), encrypted with their password. The wallet asks a
  node, another computer by default, for the blocks: it learns the
  user's IP address, not their keys, balance or addresses. Settings are
  in `~/.config/lepton/monero.json`.

  Amounts are integers of the smallest unit throughout (10^12 to 1 XMR):
  never floats.
  """

  alias Lepton.Apps

  @app "monero"
  @unit 1_000_000_000_000

  # Nodes that answer wallets over HTTPS (asked 2026-12-19). Any other can be typed.
  @nodes ["https://node.sethforprivacy.com:443", "https://xmr-node.cakewallet.com:18081"]

  # Pools, over TLS. Any other (host:port) can be typed.
  @pools ["pool.hashvault.pro:443", "pool.supportxmr.com:443"]

  def app, do: @app
  def nodes, do: @nodes
  def pools, do: @pools
  def unit, do: @unit

  # (`config :lepton, monero_prefix: DIR`: an unpacked copy elsewhere, for development)
  defp prefix, do: Application.get_env(:lepton, :monero_prefix) || Apps.dir(@app)

  def installed?, do: if(Application.get_env(:lepton, :monero_prefix), do: File.exists?(program("monero-wallet-rpc")), else: Apps.installed?(@app))

  def program(name), do: Path.join(prefix(), "usr/bin/" <> name)

  def env(base \\ %{}), do: Map.put(base, "LD_LIBRARY_PATH", Enum.map_join(["usr/lib", "lib"], ":", &Path.join(prefix(), &1)))

  # -- amounts ---------------------------------------------------------------------------------

  @doc "An amount as people write it: `1500000000000` is `\"1.50\"` (two decimals at least, all that matter)."
  def format(n) when is_integer(n) and n < 0, do: "-" <> format(-n)

  def format(n) when is_integer(n) do
    fraction = n |> rem(@unit) |> Integer.to_string() |> String.pad_leading(12, "0") |> String.trim_trailing("0") |> String.pad_trailing(2, "0")
    "#{div(n, @unit)}.#{fraction}"
  end

  @doc "What was typed as an amount, exactly: `{:ok, n}` (more than 0) or `{:error, why}`."
  def parse(text) do
    case Regex.run(~r/^(\d*)(?:\.(\d*))?$/, String.trim(text)) do
      [_ | parts] ->
        whole = Enum.at(parts, 0, "")
        fraction = Enum.at(parts, 1, "")

        cond do
          whole == "" and fraction == "" -> {:error, "Type an amount, such as 0.25."}
          byte_size(fraction) > 12 -> {:error, "An amount has at most 12 decimals."}
          byte_size(whole) > 8 -> {:error, "That is more XMR than there is."}
          true ->
            n = String.to_integer("0" <> whole) * @unit + String.to_integer(String.pad_trailing(fraction, 12, "0"))
            if n > 0, do: {:ok, n}, else: {:error, "The amount must be more than 0."}
        end

      nil ->
        {:error, "Type the amount in digits, with a point: 0.25."}
    end
  end

  # -- wallets and settings --------------------------------------------------------------------

  def wallets_dir(home), do: Path.join(home, "Monero/wallets")

  @doc "The wallets' names: each has a NAME.keys."
  def wallets(home) do
    case File.ls(wallets_dir(home)) do
      {:ok, names} -> for(n <- names, String.ends_with?(n, ".keys"), do: String.replace_suffix(n, ".keys", "")) |> Enum.sort()
      _ -> []
    end
  end

  @doc "A name a new wallet can have: nil, or why not."
  def name_error(home, name) do
    cond do
      not Regex.match?(~r/^[A-Za-z0-9][A-Za-z0-9 _-]{0,39}$/, name) -> "A name is letters, digits, spaces, - and _."
      name in wallets(home) or File.exists?(Path.join(wallets_dir(home), name)) -> "There is a wallet called #{name} already."
      true -> nil
    end
  end

  def settings_file(home), do: Path.join(home, ".config/lepton/monero.json")

  def defaults, do: %{"node" => hd(@nodes), "pool" => hd(@pools), "threads" => default_threads(), "battery" => false, "wallet" => nil, "blocks" => nil, "pruned" => true, "caught_up" => false}

  # Half the cores: the computer stays usable.
  def default_threads, do: max(div(System.schedulers_online(), 2), 1)

  def load_settings(home) do
    with {:ok, text} <- File.read(settings_file(home)), {:ok, %{} = m} <- JSON.decode(text) do
      Map.merge(defaults(), Map.take(m, Map.keys(defaults())))
    else
      _ -> defaults()
    end
  end

  def save_settings(home, settings, user) do
    file = settings_file(home)
    Lepton.Users.own_new(%Lepton.Ctx{user: user}, Path.dirname(file), fn -> File.mkdir_p(Path.dirname(file)) end)

    # (a new file each time: Lepton is root, and the folder is the user's)
    File.rm(file <> ".new")

    with :ok <- File.write(file <> ".new", JSON.encode!(settings), [:exclusive]) do
      Lepton.Reader.give(file <> ".new", user)
      File.rename(file <> ".new", file)
    end
  end

  @doc "A node as typed, as `scheme://host:port`: `{:ok, node}` or `{:error, why}`. Without a scheme, HTTP (a node of your own)."
  def parse_node(text) do
    text = String.trim(text)
    uri = URI.parse(if text =~ "://", do: text, else: "http://" <> text)

    if uri.scheme in ["http", "https"] and is_binary(uri.host) and uri.host =~ ~r/^[A-Za-z0-9.-]+$/ and uri.path in [nil, "", "/"] do
      port = if uri.port == 80 and not (text =~ ~r/:80\/?$/), do: 18081, else: uri.port
      {:ok, "#{uri.scheme}://#{uri.host}:#{port}"}
    else
      {:error, "A node is an address such as https://node.example.org:18089."}
    end
  end

  def parse_pool(text) do
    case Regex.run(~r/^([A-Za-z0-9.-]+):(\d{1,5})$/, String.trim(text)) do
      [pool, _, port] -> if String.to_integer(port) in 1..65535, do: {:ok, pool}, else: {:error, "A port is 1 to 65535."}
      nil -> {:error, "A pool is host:port, such as pool.example.org:443."}
    end
  end

  # Block 3831092 was on 2026-12-19, and one comes every 2 minutes.
  @known_height 3_831_092
  @known_day ~D[2026-12-19]

  @doc "Where to start looking for a restored wallet's money: a block height, or a date (some days before, to be safe)."
  def restore_height(""), do: {:ok, 0}

  def restore_height(text) do
    text = String.trim(text)

    case {Date.from_iso8601(text), Integer.parse(text)} do
      {{:ok, day}, _} -> {:ok, max(@known_height + (Date.diff(day, @known_day) - 5) * 720, 0)}
      {_, {n, ""}} when n >= 0 -> {:ok, n}
      _ -> {:error, "Type a date (2024-03-31) or a block height, or nothing to look at every block."}
    end
  end

  # -- the network -----------------------------------------------------------------------------

  @doc "What a node says of the network: `{:ok, %{height, difficulty}}` or `{:error, why}`."
  def node_info(node) do
    with {:ok, body} <- Lepton.Alpine.get(node <> "/get_info"),
         {:ok, %{"height" => h, "difficulty" => d} = m} <- JSON.decode(body) do
      {:ok, %{height: h, difficulty: d, target: max(h, m["target_height"] || 0), synchronized: m["synchronized"] != false, nettype: m["nettype"]}}
    else
      {:ok, _} -> {:error, "that isn't a Monero node"}
      {:error, {:http, code, _}} -> {:error, "it answered with error #{code}"}
      {:error, _} -> {:error, "no answer"}
    end
  end

  @doc """
  What mining at `hashrate` (hashes a second) brings in a day on average,
  before the pool's fee: a share of the day's 720 blocks of 0.6 XMR as
  big as the hashrate's share of the network's (difficulty / 120 s).
  """
  def daily_estimate(hashrate, difficulty) when difficulty > 0, do: round(hashrate * 86_400 * 600_000_000_000 / difficulty)
  def daily_estimate(_, _), do: 0

  # -- QR codes --------------------------------------------------------------------------------

  @doc "`text` as a QR code: rows of true (dark) and false, or nil without the app."
  def qr(text) do
    case System.cmd(program("qrencode"), ["-t", "ASCII", "-m", "0", "-l", "M", "-o", "-", "--", text], env: Map.to_list(env()), stderr_to_stdout: false) do
      {out, 0} -> for line <- String.split(out, "\n", trim: true), do: for(<<a, _ <- line>>, do: a == ?#)
      _ -> nil
    end
  rescue
    _ -> nil
  end

  # -- native programs, as the user ------------------------------------------------------------

  @doc """
  Start `name` (a program of the app) as `user`, its output sent to the
  caller; it ends when the caller does.
  With `:mkdir`, that folder is made first, by the user; what the program
  writes only the user can read. `:grace`: how long it may take to end.
  `{:ok, port, os_pid}`.
  """
  def spawn_program(name, args, user, opts \\ []) do
    me = Lepton.Users.get(user || "root") || Lepton.Users.get("root")
    sh = if File.exists?("/bin/sh"), do: "/bin/sh", else: System.find_executable("sh")
    script = ~S'umask 077; if [ -n "$LEPTON_MKDIR" ]; then b=/bin/busybox; [ -x $b ] || b=; $b mkdir -p "$LEPTON_MKDIR"; fi; exec "$0" "$@" 2>&1 </dev/null'
    argv = ["-c", script, program(name) | args]
    {exe, argv} = if root?(), do: Lepton.RunAs.command(me, sh, argv), else: {sh, argv}
    env = for {k, v} <- env(%{"PATH" => "/bin:/usr/bin", "HOME" => opts[:home] || me.home || "/", "LEPTON_MKDIR" => opts[:mkdir] || ""}), do: {String.to_charlist(k), String.to_charlist(v)}
    port = Port.open({:spawn_executable, exe}, [:binary, {:line, 4096}, :exit_status, args: argv, cd: opts[:cd] || "/", env: env])
    {:os_pid, os_pid} = Port.info(port, :os_pid)
    Lepton.Sys.guard(os_pid, self(), opts[:grace] || 10_000)
    {:ok, port, os_pid}
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp root? do
    case File.read("/proc/self/status") do
      {:ok, status} -> status =~ ~r/^Uid:\s+0\s/m
      _ -> false
    end
  end

  @doc """
  A configuration file only `user` can read (it has a login in it):
  `{:ok, path}`. Root makes it in a folder of root's, where nobody can put
  a link in its place meanwhile; else it goes in `dir`.
  """
  def private_file(dir, text, user) do
    dir = if root?(), do: "/run/lepton", else: dir
    path = Path.join(dir, "monero-#{secret()}.conf")

    with :ok <- File.mkdir_p(dir),
         :ok <- File.write(path, "", [:exclusive]),
         :ok <- File.chmod(path, 0o600),
         :ok <- File.write(path, text) do
      Lepton.Reader.give(path, user)
      {:ok, path}
    end
  end

  @doc """
  The certificate of an HTTPS node, checked here as a browser would (who
  issued it, and for which name): `{:ok, fingerprint}` (SHA-256, bytes),
  for the wallet to accept that one only. Monero's own checks don't look
  at the name, and refuse good certificates. `{:ok, nil}` for an HTTP
  node.
  """
  def fingerprint("https://" <> _ = node) do
    uri = URI.parse(node)
    Application.ensure_all_started(:ssl)

    case :ssl.connect(String.to_charlist(uri.host), uri.port, [{:log_level, :none} | Lepton.Git.Remote.ssl_opts([])], 10_000) do
      {:ok, s} ->
        {:ok, der} = :ssl.peercert(s)
        :ssl.close(s)
        {:ok, :crypto.hash(:sha256, der)}

      {:error, {:tls_alert, {kind, _}}} ->
        {:error, "the node's certificate can't be trusted (#{kind |> to_string() |> String.replace("_", " ")})"}

      {:error, _} ->
        {:error, "the node can't be reached"}
    end
  end

  def fingerprint(_), do: {:ok, nil}

  def free_port do
    {:ok, s} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
    {:ok, port} = :inet.port(s)
    :gen_tcp.close(s)
    port
  end

  def secret, do: Base.encode16(:crypto.strong_rand_bytes(24), case: :lower)
end
