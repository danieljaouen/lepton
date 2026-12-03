defmodule Lepton.Brightness do
  @moduledoc """
  The screen's brightness: its backlight (`/sys/class/backlight/NAME`,
  `brightness` out of `max_brightness`), as a percentage. On a Mac with
  Apple silicon that is the built-in display's (`apple-panel-bl`); a
  laptop's (`intel_backlight`, ...) likewise. A virtual machine's display
  has none.

  A MacBook Pro's Touch Bar has a backlight of its own (its panel's,
  `panel-summit`), which `Lepton.TouchBar` keeps; it is never the
  screen's.
  """

  @sys "/sys/class/backlight"

  @doc "The screen's backlights, in name order: `[path]` (the Touch Bar's left out)."
  def backlights(sys \\ @sys) do
    for dir <- Enum.sort(Path.wildcard(Path.join(sys, "*"))),
        File.exists?(Path.join(dir, "max_brightness")),
        not touch_bar?(dir),
        do: dir
  end

  @doc "Is the backlight at `dir` a MacBook Pro's Touch Bar's (its panel's driver, or a DSI panel's name)?"
  def touch_bar?(dir) do
    driver =
      case File.read_link(Path.join([dir, "device", "driver"])) do
        {:ok, link} -> Path.basename(link)
        _ -> nil
      end

    driver == "panel-summit" or Path.basename(dir) =~ ~r/\.dsi\.\d+$/
  end

  @doc "The Touch Bar's backlight, if there is one: its path, or nil."
  def touch_bar(sys \\ @sys) do
    Enum.find(Enum.sort(Path.wildcard(Path.join(sys, "*"))), &(File.exists?(Path.join(&1, "max_brightness")) and touch_bar?(&1)))
  end

  @doc "The brightness: `{:ok, %{percent, name}}`, or `{:error, reason}` without a backlight."
  def status(sys \\ @sys) do
    case backlights(sys) do
      [] -> {:error, "no backlight (a virtual machine's display has none)"}
      [bl | _] -> read(bl)
    end
  end

  @doc "Set the brightness to `percent` (0 to 100): every backlight of the screen."
  def set(percent, sys \\ @sys) when is_number(percent) do
    percent = percent |> round() |> max(0) |> min(100)

    case backlights(sys) do
      [] ->
        status(sys)

      bls ->
        case Enum.find(Enum.map(bls, &write(&1, percent)), &match?({:error, _}, &1)) do
          nil -> read(hd(bls))
          error -> error
        end
    end
  end

  @doc """
  Brighter or dimmer by `delta` percent. Dimming stops at 1%: the screen
  isn't turned off this way (`brightness 0` does that).
  """
  def change(delta, sys \\ @sys) do
    with {:ok, %{percent: p}} <- status(sys) do
      floor = if delta < 0, do: min(p, 1), else: 0
      set(max(p + delta, floor), sys)
    end
  end

  @doc "A backlight's brightness as `{:ok, %{percent, name}}`."
  def read(dir) do
    with {:ok, max} <- int(Path.join(dir, "max_brightness")),
         true <- max > 0 || {:error, "#{Path.basename(dir)}: no brightness range"},
         {:ok, now} <- int(Path.join(dir, "brightness")) do
      {:ok, %{percent: round(now * 100 / max), name: Path.basename(dir)}}
    end
  end

  @doc "Set a backlight to `percent` of its range (any percent above 0 at least 1 step)."
  def write(dir, percent) do
    with {:ok, max} <- int(Path.join(dir, "max_brightness")) do
      raw = round(max * percent / 100)
      raw = if percent > 0, do: max(raw, 1), else: 0

      case File.write(Path.join(dir, "brightness"), Integer.to_string(raw)) do
        :ok -> :ok
        {:error, e} -> {:error, "#{Path.basename(dir)}: #{:file.format_error(e)}"}
      end
    end
  end

  defp int(path) do
    with {:ok, text} <- File.read(path),
         {n, _} <- Integer.parse(String.trim(text)) do
      {:ok, n}
    else
      {:error, e} -> {:error, "#{path}: #{:file.format_error(e)}"}
      :error -> {:error, "#{path}: not a number"}
    end
  end
end
