defmodule Lepton.Monero.Miner do
  @moduledoc """
  XMRig, mining Monero for an address at a pool, as the user and at the
  lowest priority, so that everything else goes first. It ends with the
  process that started it. What it's doing comes from its HTTP API, on
  127.0.0.1 with a token.

  The pool sees the address it pays (its user name there) and the
  computer's IP address. XMRig gives its authors 1% of the time, the
  least it can be set to.
  """

  alias Lepton.Monero

  @doc "Start mining: `{:ok, miner}`. Options: `:address`, `:pool` (host:port), `:threads`, `:user`, `:home`, `:dir`; `:pool_options` for tests."
  def start(opts) do
    miner = %{port: Monero.free_port(), token: Monero.secret()}

    with {:ok, conf} <- Monero.private_file(opts[:dir], JSON.encode!(config(miner, opts)), opts[:user]),
         {:ok, port, os_pid} <- Monero.spawn_program("xmrig", ["--config", conf], opts[:user], home: opts[:home]) do
      {:ok, Map.merge(miner, %{program: port, os_pid: os_pid, conf: conf})}
    end
  end

  @doc false
  def config(miner, opts) do
    %{
      "autosave" => false,
      "colors" => false,
      "watch" => false,
      "donate-level" => 1,
      "print-time" => 0,
      "cpu" => %{"enabled" => true, "huge-pages" => true, "priority" => 0, "rx" => %{"intensity" => 1, "threads" => opts[:threads], "affinity" => -1}},
      "opencl" => %{"enabled" => false},
      "cuda" => %{"enabled" => false},
      "http" => %{"enabled" => true, "host" => "127.0.0.1", "port" => miner.port, "access-token" => miner.token, "restricted" => true},
      "pools" => [
        Map.merge(
          %{"url" => opts[:pool], "user" => opts[:address], "pass" => "x", "coin" => "monero", "keepalive" => true, "tls" => not String.ends_with?(opts[:pool], ":3333")},
          opts[:pool_options] || %{}
        )
      ]
    }
  end

  def stop(nil), do: :ok

  def stop(m) do
    File.rm(m.conf)
    Lepton.Sys.shim("kill", ["-TERM", to_string(m.os_pid)])
    :ok
  end

  @doc "How it's going: `{:ok, %{hashrate, good, total, connected, seconds}}` or `:error` (still starting)."
  def status(m) do
    with {:ok, %{"results" => r, "connection" => c} = s} <- get(m, "/2/summary") do
      rates = for n <- get_in(s, ["hashrate", "total"]) || [], is_number(n), do: n
      {:ok, %{hashrate: List.first(rates) || 0, good: r["shares_good"] || 0, total: r["shares_total"] || 0, connected: (c["uptime"] || 0) > 0, seconds: s["uptime"] || 0}}
    else
      _ -> :error
    end
  end

  defp get(m, path) do
    with {:ok, s} <- :gen_tcp.connect({127, 0, 0, 1}, m.port, [:binary, active: false, packet: :raw], 2000) do
      try do
        :ok = :gen_tcp.send(s, "GET #{path} HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer #{m.token}\r\nConnection: close\r\n\r\n")
        with [_, body] <- s |> read_all("") |> :binary.split("\r\n\r\n"), do: JSON.decode(body)
      after
        :gen_tcp.close(s)
      end
    end
  rescue
    _ -> :error
  end

  defp read_all(s, acc) do
    case :gen_tcp.recv(s, 0, 3000) do
      {:ok, d} -> read_all(s, acc <> d)
      _ -> acc
    end
  end
end
