defmodule Lepton.HTTPD.RateLimit do
  @moduledoc """
  `httpd`'s limit on requests per client address, kept in an ETS table.

  A limit is `{n, window_ms}`: at most n requests in any window (a
  second, a minute or an hour). Requests are counted per window, and the
  previous window's count is weighed by how much of it the sliding window
  still covers (as nginx's and Cloudflare's limits do), so a client can't
  send n at the end of one minute and n more at the start of the next.

  The key is whatever the caller says (`httpd`'s: the site's scope and the
  client's address, an IPv6 one by its /64, which is one home or server).
  Old windows are swept by `sweep/1`, which `httpd` runs every minute.

  The table holds at most `max` counts (`rate_limit_max`, 100,000 by
  default: about 15 MiB; an address has one or two). When it's full the
  old windows are swept at once (at most once a second); if it's still
  full, an address with no count yet isn't counted (`:full`): let
  through, rather than refused, so a flood from many addresses can
  neither grow the table nor lock out everyone else.
  """

  @max 100_000

  @windows %{"s" => 1000, "sec" => 1000, "second" => 1000, "m" => 60_000, "min" => 60_000, "minute" => 60_000,
             "h" => 3_600_000, "hour" => 3_600_000}

  @doc """
  A limit as written: `"120/m"` (also `/min`, `/minute`, `/s`, `/h`...),
  a number alone (a minute's), or `"off"`. `{n, window_ms}`, `:off`, or
  nil if it isn't one.
  """
  def parse(n) when is_integer(n) and n > 0, do: {n, 60_000}
  def parse("off"), do: :off
  def parse(false), do: :off

  def parse(text) when is_binary(text) do
    case Regex.run(~r{^\s*(\d+)\s*(?:/\s*([a-z]+))?\s*$}i, text) do
      [_, n] -> parse(String.to_integer(n))
      [_, n, unit] -> (w = @windows[String.downcase(unit)]) && String.to_integer(n) > 0 && {String.to_integer(n), w} || nil
      _ -> nil
    end
  end

  def parse(_), do: nil

  @doc "A limit as people say it: \"120 a minute\"."
  def describe({n, w}), do: "#{n} a #{%{1000 => "second", 60_000 => "minute", 3_600_000 => "hour"}[w]}"

  @doc "A new table of counts (owned by the caller)."
  def new, do: :ets.new(__MODULE__, [:set, :public, write_concurrency: true])

  @doc """
  Count a request for `key` against `limit`: `:ok`, `{:limited,
  seconds}` (when to try again, for `Retry-After`), or `:full` (the table
  has `max` counts and none for `key`: not counted).
  """
  def hit(table, key, limit, now \\ System.system_time(:millisecond), max \\ @max)

  def hit(table, key, {n, w}, now, max) do
    window = div(now, w)

    case count(table, {key, w, window}, now, max) do
      :full -> :full
      current -> judge(table, key, {n, w}, now, window, current)
    end
  end

  defp count(table, id, now, max) do
    cond do
      :ets.info(table, :size) < max or :ets.member(table, id) -> :ets.update_counter(table, id, 1, {id, 0})
      once(table, :swept_at, now, 1000) and (sweep(table, now); :ets.info(table, :size) < max) -> :ets.update_counter(table, id, 1, {id, 0})
      true -> :full
    end
  end

  @doc "True at most once every `every` ms for `name` (its time kept in the table)."
  def once(table, name, now, every) do
    case :ets.lookup(table, name) do
      [{_, last}] when now - last < every -> false
      _ -> :ets.insert(table, {name, now}); true
    end
  end

  defp judge(table, key, {n, w}, now, window, current) do
    previous =
      case :ets.lookup(table, {key, w, window - 1}) do
        [{_, count}] -> count
        [] -> 0
      end

    into = rem(now, w)

    if previous * (w - into) / w + current > n do
      {:limited, max(div(w - into + 999, 1000), 1)}
    else
      :ok
    end
  end

  @doc "The most counts a table holds by default."
  def default_max, do: @max

  @doc "Drop the windows no count looks at any more."
  def sweep(table, now \\ System.system_time(:millisecond)) do
    # {key, w, window}: older than the window before the current one
    :ets.select_delete(table, [{{{:_, :"$1", :"$2"}, :_}, [{:<, {:*, {:+, :"$2", 2}, :"$1"}, now}], [true]}])
  end
end
