defmodule Lepton.Battery do
  @moduledoc """
  The battery: how full it is, whether it's charging, how long it lasts.

  The kernel reports it under `/sys/class/power_supply` (on a Mac with
  Apple silicon its SMC driver does, `macsmc-battery`; on a laptop,
  ACPI's `BAT0`). `status/1` reads the system's battery from there; a
  keyboard's or a mouse's (`scope` "Device") isn't the system's.
  Charging, the CPU's speed and idle are the kernel's own business:
  Lepton only shows the battery (`battery`, the classic desktop's
  taskbar) and warns when it runs low (`watch/0`: a notification at 10%,
  a critical one at 5%).
  """

  require Logger

  @root "/sys/class/power_supply"

  # (tests point it at a pretend battery: the :power_supply setting)
  defp root, do: Application.get_env(:lepton, :power_supply, @root)
  @low 10
  @very_low 5

  @doc """
  The system's battery: `%{name, percent, state, seconds, ac}`, or nil
  when there is none (a desktop PC, a VM). `state` is `:charging`,
  `:discharging`, `:full`, `:not_charging` (plugged in, held below full)
  or `:unknown`; `seconds` is the time to empty (discharging) or to full
  (charging), when the kernel says or it can be worked out; `ac` whether
  a charger is connected.
  """
  def status(root \\ root()) do
    supplies =
      case File.ls(root) do
        {:ok, names} -> for n <- Enum.sort(names), do: {n, Path.join(root, n)}
        _ -> []
      end

    ac = Enum.any?(supplies, fn {_, dir} -> read(dir, "type") in ["Mains", "USB", "USB_C", "USB_PD"] and read(dir, "online") == "1" end)

    Enum.find_value(supplies, fn {name, dir} ->
      if read(dir, "type") == "Battery" and read(dir, "scope") != "Device" and read(dir, "present") != "0" do
        state = state(read(dir, "status"))
        %{name: name, percent: percent(dir), state: state, seconds: seconds(dir, state), ac: ac or state in [:charging, :full, :not_charging]}
      end
    end)
  end

  defp state("Charging"), do: :charging
  defp state("Discharging"), do: :discharging
  defp state("Full"), do: :full
  defp state("Not charging"), do: :not_charging
  defp state(_), do: :unknown

  defp percent(dir) do
    case int(dir, "capacity") do
      nil ->
        with now when is_integer(now) <- int(dir, "energy_now") || int(dir, "charge_now"),
             full when is_integer(full) and full > 0 <- int(dir, "energy_full") || int(dir, "charge_full") do
          min(round(now * 100 / full), 100)
        else
          _ -> nil
        end

      p ->
        min(max(p, 0), 100)
    end
  end

  # The kernel's estimate, or energy (µWh) over power (µW), or charge
  # (µAh) over current (µA).
  defp seconds(dir, :discharging) do
    positive(int(dir, "time_to_empty_now")) || rate(int(dir, "energy_now"), int(dir, "power_now")) || rate(int(dir, "charge_now"), int(dir, "current_now"))
  end

  defp seconds(dir, :charging) do
    positive(int(dir, "time_to_full_now")) ||
      rate(diff(int(dir, "energy_full"), int(dir, "energy_now")), int(dir, "power_now")) ||
      rate(diff(int(dir, "charge_full"), int(dir, "charge_now")), int(dir, "current_now"))
  end

  defp seconds(_, _), do: nil

  defp positive(n) when is_integer(n) and n > 0, do: n
  defp positive(_), do: nil

  defp diff(a, b) when is_integer(a) and is_integer(b), do: max(a - b, 0)
  defp diff(_, _), do: nil

  defp rate(amount, per_hour) when is_integer(amount) and is_integer(per_hour) and per_hour != 0, do: round(amount * 3600 / abs(per_hour))
  defp rate(_, _), do: nil

  defp read(dir, file) do
    case File.read(Path.join(dir, file)) do
      {:ok, v} -> String.trim(v)
      _ -> nil
    end
  end

  defp int(dir, file) do
    case read(dir, file) && Integer.parse(read(dir, file)) do
      {n, _} -> n
      _ -> nil
    end
  end

  @doc "A battery `status/1` in words: `83%, discharging, 4:12 left`."
  def text(%{percent: p, state: state, seconds: secs}) do
    pct = if p, do: "#{p}%", else: "?%"

    what =
      case {state, secs} do
        {:discharging, s} when is_integer(s) -> "discharging, #{hm(s)} left"
        {:discharging, _} -> "discharging"
        {:charging, s} when is_integer(s) -> "charging, full in #{hm(s)}"
        {:charging, _} -> "charging"
        {:full, _} -> "full, on the charger"
        {:not_charging, _} -> "plugged in, not charging"
        _ -> "state unknown"
      end

    "#{pct}, #{what}"
  end

  @doc "Seconds as hours and minutes: `4:12`."
  def hm(seconds) do
    m = div(seconds + 30, 60)
    "#{div(m, 60)}:#{String.pad_leading(to_string(rem(m, 60)), 2, "0")}"
  end

  # -- warnings ---------------------------------------------------------------------------------

  @doc """
  Watch the battery, once a minute: a notification when it gets down to
  10% while discharging, a critical one (and a line on the consoles) at
  5%. Each once, until it's charged again. Returns at once without one.
  """
  def watch(root \\ root(), interval \\ 60_000) do
    if status(root), do: watch_loop(root, interval, nil)
  end

  defp watch_loop(root, interval, warned) do
    warned = status(root) |> warning(warned) |> tap(&warn/1) |> elem(1)
    Process.sleep(interval)
    watch_loop(root, interval, warned)
  end

  @doc """
  What to say for battery `status` after warning `warned` (nil, :low or
  :very_low): `{nil | {:low | :very_low, text}, warned_now}`.
  """
  def warning(%{state: :discharging, percent: p} = st, warned) when is_integer(p) do
    cond do
      p <= @very_low and warned != :very_low -> {{:very_low, text(st)}, :very_low}
      p <= @low and warned == nil -> {{:low, text(st)}, :low}
      true -> {nil, warned}
    end
  end

  # Charging (or no battery any more): warn again next time it runs low.
  def warning(%{state: s}, _warned) when s in [:charging, :full, :not_charging], do: {nil, nil}
  def warning(_, warned), do: {nil, warned}

  defp warn({nil, _}), do: :ok

  defp warn({{level, text}, _}) do
    {title, urgency} = if level == :very_low, do: {"Battery very low", :critical}, else: {"Battery low", :normal}
    body = text <> if(level == :very_low, do: ". Plug in the charger, or save your work.", else: ".")
    Logger.warning("battery: #{title}: #{text}")

    if Process.whereis(Lepton.Photon) do
      try do
        Lepton.Photon.notify(Lepton.Photon, title, body: body, app: "Battery", urgency: urgency)
      catch
        :exit, _ -> :ok
      end
    end

    if level == :very_low, do: Lepton.Power.broadcast("\r\n\e[1;31m#{title}: #{body}\e[0m\r\n")
    :ok
  end
end
