defmodule Lepton.Photon.Scales do
  @moduledoc """
  The displays' scales (`photon display scale`), kept in the state
  directory (`displays`) across restarts: a line `scale ID PERCENT` for
  each display that isn't at 100%, its ID from `Lepton.Photon.Output.id/2`.

  A monitor doesn't always say which it is (plugged in again, a virtual
  one's identity is empty): it then gets the scale of the only monitor
  known on its device.
  """

  alias Lepton.Photon.Output

  @range 50..300
  # A scale that leaves a desktop smaller than this is refused.
  @least {640, 400}

  def range, do: @range
  def path, do: Lepton.Persist.state_path("displays")

  @doc "`pct` if a display can have that scale: `:ok` or `{:error, message}`."
  def check(%Output{width: w, height: h}, pct) do
    {lw, lh} = {div(w * 100, max(pct, 1)), div(h * 100, max(pct, 1))}
    {mw, mh} = @least

    cond do
      pct not in @range -> {:error, "a scale is from #{@range.first}% to #{@range.last}%"}
      pct > 100 and (lw < mw or lh < mh) -> {:error, "#{pct}% would leave a desktop of only #{lw}x#{lh} on this display"}
      true -> :ok
    end
  end

  @doc "The scale a step (25%) above (`d` 1) or below (-1) `pct` that a `w` x `h` display can have, or nil."
  def step(w, h, pct, d) do
    new = if d > 0, do: (div(pct, 25) + 1) * 25, else: (div(pct + 24, 25) - 1) * 25
    if check(%Output{width: w, height: h}, new) == :ok, do: new
  end

  @doc "The display with the scale kept for it in `file` (nil: none are kept)."
  def apply(out, nil), do: out

  def apply(%Output{} = out, file) do
    pct = find(load(file), Output.id(out))
    if pct && check(out, pct) == :ok, do: %{out | scale: pct}, else: out
  end

  @doc "Keep the display's scale."
  def save(_out, nil), do: :ok

  def save(%Output{scale: pct} = out, file) do
    id = Output.id(out)
    scales = Map.reject(load(file), fn {other, _} -> other == id or of_device?(other, id) end)
    scales = if pct == 100, do: scales, else: Map.put(scales, id, pct)
    File.mkdir_p(Path.dirname(file))
    File.write(file, for({id, pct} <- Enum.sort(scales), do: "scale #{id} #{pct}\n"))
  end

  defp find(scales, id) do
    case {scales[id], for({other, pct} <- scales, of_device?(other, id), do: pct)} do
      {nil, [pct]} -> pct
      {pct, _} -> pct
    end
  end

  # Is `other` a monitor on the device `id` (`fb1-10ac...` on `fb1`)?
  defp of_device?(other, id), do: String.starts_with?(other, id <> "-")

  defp load(file) do
    case File.read(file) do
      {:ok, text} ->
        for line <- String.split(text, "\n"), ["scale", id, pct] <- [String.split(line)], {pct, ""} <- [Integer.parse(pct)], into: %{}, do: {id, pct}

      _ ->
        %{}
    end
  end
end
