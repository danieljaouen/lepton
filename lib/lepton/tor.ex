defmodule Lepton.Tor do
  @moduledoc """
  Tor: the anonymity network's client, as a SOCKS proxy on this machine.

  Tor is Alpine's, installed as an app (`Lepton.Apps`, `tor`; `sudo tor
  setup` installs it). It's **off until you turn it on**: the `tor`
  service isn't started by the install, nor at boot until you `svc
  enable` it. It runs as the `tor` system account (not root), through
  `Lepton.RunAs`, with its settings in `/etc/tor/torrc` and its state in
  `/var/lib/lepton/tor`.

  Running, it listens for SOCKS on `127.0.0.1:9050` (this machine only).
  Nothing goes through it on its own: `proxy set socks5h://127.0.0.1:9050`
  sends Lepton's connections there (`Lepton.Proxy`), or `all_proxy=...`
  one command's.
  """

  alias Lepton.{Apps, Persist}

  @app "tor"
  @uid 75
  @gid 75
  @socks 9050
  @torrc "/etc/tor/torrc"

  def app, do: @app
  def socks_port, do: @socks
  def proxy_url, do: "socks5h://127.0.0.1:#{@socks}"
  def torrc_path, do: @torrc

  @doc "Libera.Chat's onion service (its guide maps palladium.libera.chat to it)."
  def libera_onion, do: "libera75jm6of4wxpxt4aynol3xjmbtxgfyjpu34ss4d7r7q2v5zrpyd.onion"

  @doc "OFTC's onion service (port 6697, TLS)."
  def oftc_onion, do: "oftcnet6xg6roj6d7id4y4cu6dchysacqj2ldgea73qzdagufflqxrid.onion"
  def installed?, do: Apps.installed?(@app)
  def version, do: Apps.version(@app)
  def prefix, do: Apps.dir(@app)
  def bin, do: Path.join(prefix(), "usr/bin/tor")
  def state_dir, do: Persist.state_path("tor")
  def data_dir, do: Path.join(state_dir(), "data")

  @doc "The `tor` system account, as `Lepton.RunAs` takes it."
  def user, do: %Lepton.Users{name: "tor", uid: @uid, gid: @gid, gecos: "Tor", home: state_dir(), shell: "/bin/false"}

  def env(prefix \\ prefix()) do
    %{"LD_LIBRARY_PATH" => Enum.map_join(["usr/lib", "lib"], ":", &Path.join(prefix, &1)), "HOME" => state_dir()}
  end

  @doc "Lepton's `torrc`, written when there isn't one."
  def default_torrc do
    """
    # Tor's settings (man tor: torrc). Lepton runs tor as the tor account;
    # sudo svc restart tor after a change.

    # SOCKS on this machine only (proxy set socks5h://127.0.0.1:#{@socks}).
    SocksPort 127.0.0.1:#{@socks}
    DataDirectory #{data_dir()}
    # The log goes to the service's (svc logs tor).
    Log notice stdout

    # Libera.Chat's onion service, by the name its guide connects to
    # (irc: trylepton.app/docs/irc-login.html#over-tor).
    MapAddress palladium.libera.chat #{libera_onion()}
    """
  end

  @doc "The torrc in place and the state folder the tor account's (each start)."
  def prepare(torrc \\ @torrc) do
    unless File.exists?(torrc) do
      File.mkdir_p!(Path.dirname(torrc))
      File.write!(torrc, default_torrc())
    end

    for d <- [state_dir(), data_dir()] do
      File.mkdir_p!(d)
      File.chown(d, @uid)
      File.chgrp(d, @gid)
      # (tor refuses a DataDirectory others may read)
      File.chmod(d, 0o700)
    end

    :ok
  end

  @doc """
  Run tor until it exits, `out` getting its output (the `tor server`
  command, which the service runs). Returns its exit status; if the
  calling process ends first (the service stopped), tor is stopped.
  """
  def serve(out) do
    with true <- installed?() || {:error, "Tor isn't installed (sudo tor setup)"},
         :ok <- prepare() do
      # A tor just told to stop (svc restart) takes a few seconds to exit,
      # holding the SOCKS port: wait for it (killed after 10 s, the unit's
      # TimeoutStopSec), or this one couldn't bind and would fail.
      if pids() != [] do
        out.("Waiting for the previous tor to exit...\n")
        await_stopped(10_000)
      end

      {exe, argv} = Lepton.RunAs.command(user(), bin(), ["-f", @torrc])
      port = Port.open({:spawn_executable, exe}, [:binary, :exit_status, :use_stdio, :stderr_to_stdout, args: argv, cd: state_dir(), env: charlists(env())])
      Lepton.Sys.guard(port, self())
      out.("Tor #{version()} is starting: SOCKS on 127.0.0.1:#{@socks}\n")
      relay(port, out)
    end
  end

  defp relay(port, out) do
    receive do
      {^port, {:data, d}} ->
        out.(d)
        relay(port, out)

      {^port, {:exit_status, s}} ->
        s
    end
  end

  @doc """
  At power-off, after the services are stopped: wait (up to `timeout`
  ms) until the tor program has really exited (it's told to by
  `Lepton.Sys.guard/3` once its service is gone), then make sure, so it
  isn't still writing its state when the data partition goes read-only.
  `proc` for tests.
  """
  def await_stopped(timeout \\ 5_000, proc \\ "/proc") do
    deadline = System.monotonic_time(:millisecond) + timeout
    wait_gone(deadline, proc)
  end

  defp wait_gone(deadline, proc) do
    case pids(proc) do
      [] ->
        :ok

      pids ->
        if System.monotonic_time(:millisecond) < deadline do
          Process.sleep(100)
          wait_gone(deadline, proc)
        else
          for p <- pids, do: Lepton.Sys.shim("kill", ["-KILL", p])
          :killed
        end
    end
  end

  @doc "The tor programs running (as the tor account): their process IDs."
  def pids(proc \\ "/proc") do
    for entry <- File.ls!(proc),
        entry =~ ~r/^\d+$/,
        {:ok, status} <- [File.read(Path.join([proc, entry, "status"]))],
        status =~ ~r/^Name:\s+tor\s*$/m,
        status =~ ~r/^Uid:\s+#{@uid}\s/m,
        not (status =~ ~r/^State:\s+Z/m),
        do: entry
  rescue
    _ -> []
  end

  @doc "Is something answering on 127.0.0.1:#{@socks}?"
  def listening? do
    case :gen_tcp.connect(~c"127.0.0.1", @socks, [:binary, active: false], 500) do
      {:ok, s} ->
        :gen_tcp.close(s)
        true

      _ ->
        false
    end
  end

  @doc "How far tor got connecting to the network: `{percent, what}` from its log, or nil."
  def bootstrap(log \\ Lepton.Services.log_path("tor")) do
    case File.read(log) do
      {:ok, text} ->
        case Regex.scan(~r/Bootstrapped (\d+)%[^:]*: ?(.*)/, text) |> List.last() do
          [_, pct, what] -> {String.to_integer(pct), String.trim(what)}
          nil -> nil
        end

      _ ->
        nil
    end
  end

  @doc """
  Ask the Tor Project whether a connection through `proxy` (Tor's SOCKS
  port) comes out of Tor: `{:ok, %{tor: bool, ip: address}}` or `{:error, why}`.
  """
  def check(proxy \\ proxy_url()) do
    host = "check.torproject.org"

    with {:ok, hop} <- Lepton.Proxy.parse(proxy),
         {:ok, sock} <- Lepton.Proxy.connect(host, 443, [hop], 60_000),
         {:ok, tls} <- tls(sock, host),
         :ok <- :ssl.send(tls, "GET /api/ip HTTP/1.1\r\nHost: #{host}\r\nUser-Agent: Lepton\r\nConnection: close\r\n\r\n"),
         {:ok, resp} <- read_all(tls, []) do
      body = resp |> String.split("\r\n\r\n", parts: 2) |> List.last()

      case JSON.decode(body) do
        {:ok, %{"IsTor" => tor, "IP" => ip}} -> {:ok, %{tor: tor, ip: ip}}
        _ -> {:error, "unexpected answer from #{host}"}
      end
    else
      {:error, why} when is_binary(why) -> {:error, why}
      {:error, why} -> {:error, Lepton.IRC.Client.describe(why)}
      other -> {:error, inspect(other)}
    end
  end

  defp tls(sock, host) do
    opts = Lepton.Git.Remote.ssl_opts([]) ++ [server_name_indication: String.to_charlist(host), mode: :binary, active: false]
    :ssl.connect(sock, opts, 60_000)
  end

  defp read_all(tls, acc) do
    case :ssl.recv(tls, 0, 60_000) do
      {:ok, d} -> read_all(tls, [acc, d])
      {:error, :closed} -> {:ok, IO.iodata_to_binary(acc)}
      {:error, why} -> if acc == [], do: {:error, why}, else: {:ok, IO.iodata_to_binary(acc)}
    end
  end

  defp charlists(env), do: Enum.map(env, fn {k, v} -> {String.to_charlist(k), String.to_charlist(v)} end)
end
