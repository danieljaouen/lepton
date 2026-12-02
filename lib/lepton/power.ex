defmodule Lepton.Power do
  @moduledoc """
  The power key, the lid, and shutting down cleanly.

  **The power key.** When UTM's stop button requests a power-down (or
  QEMU's `system_powerdown`), the firmware raises an ACPI power-button
  event (on QEMU's `virt` machine through the PL061 GPIO controller);
  with the `gpio-pl061` and `button` drivers loaded the kernel reports it
  as `KEY_POWER`. On a Mac with Apple silicon the power key comes the
  same way from the Mac's SMC (`macsmc-input`). Either runs `shutdown/1`:
  warn the consoles, flush and remount the data partition read-only,
  then power off.

  **The lid** (a laptop's; the Mac's SMC reports it as the switch
  `SW_LID`). What closing it does is a setting (`lid_action/0`, the
  `power lid` command): `display-off` (the default: the screen's
  backlight off until it opens again), `poweroff`, or `nothing`.

  The devices are found by what they report, not by name: one that has
  `KEY_POWER` but no letter keys (a power button, not a keyboard that
  happens to have a power key), and one with `SW_LID`.
  """

  require Logger

  @ev_key 1
  @ev_sw 5
  @key_power 116
  @key_a 30
  @sw_lid 0
  # struct input_event on 64-bit: timeval (16) + type (2) + code (2) + value (4)
  @event_size 24

  @actions ~w(display-off poweroff nothing)

  def start do
    # (the battery: warnings when it runs low; nothing without one)
    spawn(fn -> Lepton.Battery.watch() end)

    spawn(fn ->
      for m <- ~w(gpio-pl061 button evdev), do: Lepton.Kmod.modprobe(m)

      case find_devices(30) do
        [] ->
          Logger.warning("power: no power button input device; use `poweroff` to shut down")

        devs ->
          for {dev, what} <- devs do
            Logger.info("power: watching #{dev} (#{Enum.join(what, ", ")})")
            spawn(fn -> watch(dev) end)
          end
      end
    end)
  end

  # [{"/dev/input/eventN", [:power_key, :lid]}]; a moment for the drivers.
  defp find_devices(0), do: []

  defp find_devices(tries) do
    case devices() do
      [] -> Process.sleep(100); find_devices(tries - 1)
      found -> found
    end
  end

  @doc "The input devices with a power key or a lid: `[{device, [:power_key | :lid]}]`."
  def devices(sys \\ "/sys/class/input") do
    with {:ok, names} <- File.ls(sys) do
      for ev <- Enum.sort(names),
          String.starts_with?(ev, "event"),
          what = kinds(Path.join([sys, ev, "device"])),
          what != [],
          do: {"/dev/input/" <> ev, what}
    else
      _ -> []
    end
  end

  @doc false
  # What an input device (its sysfs directory) is to us: a power key (a
  # "Power Button", or KEY_POWER without letter keys) and/or a lid.
  def kinds(dir) do
    name = read(Path.join(dir, "name")) || ""
    keys = bits(read(Path.join(dir, "capabilities/key")))
    sw = bits(read(Path.join(dir, "capabilities/sw")))
    power? = name =~ ~r/power button/i or (MapSet.member?(keys, @key_power) and not MapSet.member?(keys, @key_a))
    lid? = MapSet.member?(sw, @sw_lid)
    Enum.filter([power_key: power?, lid: lid?], &elem(&1, 1)) |> Enum.map(&elem(&1, 0))
  end

  @doc false
  # A sysfs capability bitmap ("10000 0 0": hex words, most significant
  # first, 64 bits each) as the set of its bits.
  def bits(nil), do: MapSet.new()

  def bits(text) do
    text
    |> String.split()
    |> Enum.reverse()
    |> Enum.with_index()
    |> Enum.flat_map(fn {word, i} ->
      n = String.to_integer(word, 16)
      for b <- 0..63, Bitwise.band(Bitwise.bsr(n, b), 1) == 1, do: i * 64 + b
    end)
    |> MapSet.new()
  end

  defp read(path) do
    case File.read(path) do
      {:ok, v} -> String.trim(v)
      _ -> nil
    end
  end

  defp watch(dev) do
    {:ok, fd} = :file.open(dev, [:read, :raw, :binary])
    loop(fd, dev)
  end

  defp loop(fd, dev) do
    case :file.read(fd, @event_size) do
      {:ok, <<_time::binary-size(16), type::little-16, code::little-16, value::little-signed-32>>} ->
        handle(event(type, code, value))
        loop(fd, dev)

      {:ok, _short} ->
        loop(fd, dev)

      error ->
        Logger.warning("power: reading #{dev} failed: #{inspect(error)}")
    end
  end

  @doc false
  # An input event as what it means: :power_key, {:lid, :closed | :open}, or nil.
  def event(@ev_key, @key_power, 1), do: :power_key
  def event(@ev_sw, @sw_lid, 1), do: {:lid, :closed}
  def event(@ev_sw, @sw_lid, 0), do: {:lid, :open}
  def event(_, _, _), do: nil

  defp handle(:power_key), do: shutdown("power button")
  defp handle({:lid, how}), do: lid(how, lid_action())
  defp handle(nil), do: :ok

  @doc false
  # The lid closed or opened, with `action` the setting.
  def lid(:closed, "poweroff", _backlight), do: shutdown("lid closed")
  def lid(:closed, "display-off", backlight), do: display(:off, backlight)
  def lid(:open, "display-off", backlight), do: display(:on, backlight)
  def lid(_, _, _), do: :ok

  defp lid(how, action) do
    Logger.info("power: lid #{how} (#{action})")
    lid(how, action, "/sys/class/backlight")
  end

  @doc """
  Each backlight under `sys` off (`bl_power` 4, or brightness 0, the
  brightness before kept) or on again as it was.
  """
  def display(how, sys \\ "/sys/class/backlight") do
    for bl <- (case File.ls(sys) do
                 {:ok, names} -> Enum.map(names, &Path.join(sys, &1))
                 _ -> []
               end) do
      power = Path.join(bl, "bl_power")
      bright = Path.join(bl, "brightness")
      key = {__MODULE__, :brightness, bl}

      case how do
        :off ->
          :persistent_term.put(key, read(bright))
          if File.write(power, "4") != :ok, do: File.write(bright, "0")

        :on ->
          File.write(power, "0")

          case :persistent_term.get(key, nil) do
            nil -> :ok
            b -> File.write(bright, b)
          end
      end
    end

    :ok
  end

  # -- the setting ------------------------------------------------------------------------------

  @doc "What closing the lid does: \"display-off\" (the default), \"poweroff\" or \"nothing\"."
  def lid_action(path \\ settings_path()) do
    case File.read(path) do
      {:ok, text} -> Enum.find_value(String.split(text, "\n"), "display-off", fn "lid " <> a -> if(String.trim(a) in @actions, do: String.trim(a)); _ -> nil end)
      _ -> "display-off"
    end
  end

  @doc "Set what closing the lid does (`:ok`, or `{:error, reason}` for an unknown action)."
  def set_lid_action(action, path \\ settings_path()) when is_binary(action) do
    if action in @actions do
      File.mkdir_p(Path.dirname(path))
      File.write(path, "lid #{action}\n")
    else
      {:error, "unknown action #{inspect(action)} (#{Enum.join(@actions, ", ")})"}
    end
  end

  def actions, do: @actions

  defp settings_path, do: Lepton.Persist.state_path("power")

  # -- shutting down ----------------------------------------------------------------------------

  @doc "Announce, flush storage and power off."
  def shutdown(reason) do
    broadcast("\r\n\e[1;33mThe system is going down for power-off (#{reason}).\e[0m\r\n")
    Logger.info("power: shutting down (#{reason})")
    Process.sleep(500)
    Lepton.Sys.poweroff()
  end

  @doc "Write `msg` on the console and every terminal someone is using."
  def broadcast(msg) do
    Lepton.Init.say(String.trim(msg))

    Lepton.Proc.list()
    |> Enum.map(& &1.tty)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.each(fn tty ->
      try do
        Lepton.TTY.write(tty, msg)
      catch
        :exit, _ -> :ok
      end
    end)
  end
end
