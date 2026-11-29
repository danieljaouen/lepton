defmodule Lepton.StatusMessage do
  @moduledoc """
  A full-screen app's message on its bottom line ("Added ...", "Stopped
  ..."), which gives way to the key bindings again after a few seconds.
  The app keeps `message` in its state; `expire/2`, called before each
  draw, notes when a message first showed (under `:shown`) and clears it
  once it has been up for `ms/0`. The app must redraw at least once a
  second or so (a key read with a timeout) for it to go.
  """

  @ms 4000

  @doc "How long a message stays, in milliseconds."
  def ms, do: @ms

  @doc "`st` with its `message` cleared once it has shown for `ms/0` (`now` in milliseconds)."
  def expire(st, now \\ System.monotonic_time(:millisecond))

  def expire(%{message: nil} = st, _now), do: Map.put(st, :shown, nil)

  def expire(%{message: m} = st, now) do
    case Map.get(st, :shown) do
      {^m, t} when now - t >= @ms -> %{st | message: nil} |> Map.put(:shown, nil)
      {^m, _} -> st
      _ -> Map.put(st, :shown, {m, now})
    end
  end
end
