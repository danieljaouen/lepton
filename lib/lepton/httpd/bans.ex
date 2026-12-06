defmodule Lepton.HTTPD.Bans do
  @moduledoc """
  `httpd`'s bans: an address whose requests keep failing is refused for a
  while, as fail2ban does elsewhere.

  Each response counts for the client's address: a redirect (301) or a
  client error (4xx, but for 429, the rate limit's own) is a strike, and
  anything that worked (2xx, 304) wipes its strikes out. `limit` strikes
  in a row and the address is banned for `ban_ms`. A scanner trying
  paths (`/.env`, `/wp-login.php`, ...) gets one 404 after another; a
  person's pages bring their CSS and pictures with them, which work.

  Kept in an ETS table, `{key, strikes, banned_until_ms, last_seen_ms}`,
  of at most `max` addresses (when full, new ones go uncounted), swept by
  `sweep/3`.
  """

  @doc "A new table (owned by the caller)."
  def new, do: :ets.new(__MODULE__, [:set, :public, write_concurrency: true])

  @doc "Seconds `key`'s ban has left, or nil when it isn't banned."
  def banned(table, key, now \\ System.system_time(:millisecond)) do
    case :ets.lookup(table, key) do
      [{_, _, until, _}] when until > now -> max(div(until - now + 999, 1000), 1)
      _ -> nil
    end
  end

  @doc "Is `status` a strike (true), a success (false), or neither (nil)?"
  def strike?(301), do: true
  def strike?(429), do: nil
  def strike?(status) when status in 400..499, do: true
  def strike?(status) when status in 200..299 or status == 304, do: false
  def strike?(_), do: nil

  @doc """
  Count a response with `status` for `key`: `:banned` when it bans the
  address (its `limit`th strike in a row), else `:ok`.
  """
  def count(table, key, status, limit, ban_ms, max, now \\ System.system_time(:millisecond)) do
    case {strike?(status), :ets.lookup(table, key)} do
      # (a banned address's requests change nothing)
      {_, [{_, _, until, _}]} when until > now ->
        :ok

      {true, [{_, strikes, _, _}]} when strikes + 1 >= limit ->
        :ets.insert(table, {key, 0, now + ban_ms, now})
        :banned

      {true, [{_, strikes, _, _}]} ->
        :ets.insert(table, {key, strikes + 1, 0, now})
        :ok

      {true, []} ->
        cond do
          limit <= 1 -> :ets.insert(table, {key, 0, now + ban_ms, now}); :banned
          :ets.info(table, :size) < max -> :ets.insert(table, {key, 1, 0, now}); :ok
          true -> :ok
        end

      {false, [_]} ->
        :ets.delete(table, key)
        :ok

      _ ->
        :ok
    end
  end

  @doc "Drop bans that have run out, and strikes not added to for `idle_ms`."
  def sweep(table, idle_ms, now \\ System.system_time(:millisecond)) do
    :ets.select_delete(table, [{{:_, :_, :"$1", :"$2"}, [{:andalso, {:"=<", :"$1", now}, {:<, :"$2", now - idle_ms}}], [true]}])
  end

  @doc "A time as `ban_for` takes it: \"1h\", \"30m\", \"90s\", \"2d\", or seconds. Milliseconds, or nil."
  def duration(n) when is_integer(n) and n > 0, do: n * 1000

  def duration(text) when is_binary(text) do
    case Regex.run(~r/^\s*(\d+)\s*([smhd]?)\s*$/i, text) do
      [_, n, unit] when n != "0" -> String.to_integer(n) * %{"" => 1, "s" => 1, "m" => 60, "h" => 3600, "d" => 86_400}[String.downcase(unit)] * 1000
      _ -> nil
    end
  end

  def duration(_), do: nil

  @doc "A duration as people say it: \"1h\", \"30m\"."
  def describe(ms) do
    s = div(ms, 1000)

    cond do
      rem(s, 86_400) == 0 -> "#{div(s, 86_400)}d"
      rem(s, 3600) == 0 -> "#{div(s, 3600)}h"
      rem(s, 60) == 0 -> "#{div(s, 60)}m"
      true -> "#{s}s"
    end
  end
end
