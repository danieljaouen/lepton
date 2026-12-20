defmodule Lepton.Photon.Scales do
  @moduledoc """
  The displays' scales (`photon display scale`), kept in the state
  directory (`displays`) across restarts: a line `scale ID PERCENT` for
  each display that isn't at 100%, its ID from `Lepton.Photon.Output.id/2`.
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

  @doc "The display with the scale kept for it in `file` (nil: none are kept)."
  def apply(out, nil), do: out

  def apply(%Output{} = out, file) do
    pct = load(file)[Output.id(out)]
    if pct && check(out, pct) == :ok, do: %{out | scale: pct}, else: out
  end

  @doc "Keep the display's scale."
  def save(_out, nil), do: :ok

  def save(%Output{scale: pct} = out, file) do
    scales = if pct == 100, do: Map.delete(load(file), Output.id(out)), else: Map.put(load(file), Output.id(out), pct)
    File.mkdir_p(Path.dirname(file))
    File.write(file, for({id, pct} <- Enum.sort(scales), do: "scale #{id} #{pct}\n"))
  end

  defp load(file) do
    case File.read(file) do
      {:ok, text} ->
        for line <- String.split(text, "\n"), ["scale", id, pct] <- [String.split(line)], {pct, ""} <- [Integer.parse(pct)], into: %{}, do: {id, pct}

      _ ->
        %{}
    end
  end
end
