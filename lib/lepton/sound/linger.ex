defmodule Lepton.Sound.Linger do
  @moduledoc """
  Sound that ends is heard to its end.

  Programs that play through ALSA's mixer (Firefox: `Lepton.Sound.alsa_config/1`)
  share the card through dmix, which opens the card for the first
  program and closes it when the last one closes its stream. Closing it
  throws away what the card hasn't played yet: up to its buffer, about
  0.17 s. Firefox closes its stream about when it has handed over the
  last samples, not when they have been heard, so the end of every sound
  played alone was cut off (Merriam-Webster's "synthesize" lost its
  "ze"), unless something else (the Radio) was playing.

  So while the card is in use, Lepton uses it too: an aplay on the mixer
  that plays nothing (`Lepton.Sound.open_mixer/1`). The card stays open
  until it has been the only one there for three seconds, playing what
  the others left in its buffer, then silence. It looks every 50 ms: at
  the card's state (`/proc/asound`) and at how many programs share the
  mixer (its shared memory, `/proc/sysvipc/shm`).
  """

  use GenServer
  require Logger

  @poll 50
  @idle_poll 1_000
  # (alone this long: everyone has finished)
  @linger 3_000
  # (after leaving: our own aplay still going away)
  @cooldown 1_000

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Is Lepton holding the mixer open now?"
  def holding? do
    case Process.whereis(__MODULE__) do
      nil -> false
      pid -> GenServer.call(pid, :holding?)
    end
  end

  @impl true
  def init(opts) do
    if Keyword.get(opts, :run, Lepton.Sys.native?()), do: send(self(), :look)
    {:ok, new()}
  end

  @doc false
  # (the monotonic clock may be below zero: no cooldown is nil, not 0)
  def new, do: %{port: nil, key: nil, alone_since: nil, cooldown_until: nil}

  @impl true
  def handle_call(:holding?, _from, st), do: {:reply, st.port != nil, st}

  @impl true
  def handle_info(:look, st) do
    obs = observe()

    st =
      case decide(st, obs) do
        {:join, st} -> join(st, obs)
        {:leave, st} -> leave(st, obs.now)
        {:stay, st} -> st
      end

    Process.send_after(self(), :look, if(obs.key, do: @poll, else: @idle_poll))
    {:noreply, st}
  end

  # Our aplay stopped by itself (the card went away).
  def handle_info({port, {:exit_status, _}}, %{port: port} = st),
    do: {:noreply, %{st | port: nil, alone_since: nil, cooldown_until: now() + @cooldown}}

  def handle_info(_msg, st), do: {:noreply, st}

  @doc false
  # What to do, given what was seen (`%{key, open?, users, now}`: `key` the
  # output's {card, device, channels}, nil when it has no mixer; `users`
  # the programs sharing it, ours included, nil when that can't be read).
  def decide(%{port: nil} = st, obs) do
    in_use = if obs.users == nil, do: obs.open?, else: obs.users >= 1

    if obs.key != nil and in_use and (st.cooldown_until == nil or obs.now >= st.cooldown_until),
      do: {:join, %{st | key: obs.key, alone_since: nil}},
      else: {:stay, st}
  end

  def decide(st, obs) do
    cond do
      # (another card now: that one's, next time)
      obs.key != st.key ->
        {:leave, st}

      obs.users != nil and obs.users > 1 ->
        {:stay, %{st | alone_since: nil}}

      st.alone_since == nil ->
        {:stay, %{st | alone_since: obs.now}}

      obs.now - st.alone_since >= @linger ->
        {:leave, st}

      true ->
        {:stay, st}
    end
  end

  defp join(st, obs) do
    {card, device, channels} = obs.key

    case Lepton.Sound.open_mixer(%{card: card, device: device, channels: channels}) do
      {:ok, port} ->
        %{st | port: port}

      {:error, why} ->
        Logger.debug("sound: the mixer can't be held (#{why})")
        %{st | key: nil, cooldown_until: obs.now + @linger}
    end
  end

  defp leave(st, now) do
    # (its input closed, aplay plays nothing more and goes)
    try do
      Port.close(st.port)
    rescue
      ArgumentError -> :ok
    end

    %{st | port: nil, key: nil, alone_since: nil, cooldown_until: now + @cooldown}
  end

  defp observe do
    key =
      with true <- Lepton.Sound.mixer_program?(),
           {:ok, %{type: :alsa} = out} <- Lepton.Sound.output(),
           do: {out.card, out.device, Map.get(out, :channels, 2)},
           else: (_ -> nil)

    open? =
      case key do
        {card, device, _} ->
          match?({:ok, s} when s != "closed",
                  File.read("/proc/asound/card#{card}/pcm#{device}p/sub0/status") |> first_line())

        nil ->
          false
      end

    %{key: key, open?: open?, users: if(key, do: users(File.read("/proc/sysvipc/shm"))), now: now()}
  end

  defp first_line({:ok, text}), do: {:ok, text |> String.split("\n", parts: 2) |> hd()}
  defp first_line(other), do: other

  @doc false
  # The most programs attached to one of the mixers' shared memory
  # segments (dmix's keys: `Lepton.Sound.mix/3`'s 5381000 and on).
  def users({:ok, text}) do
    text
    |> String.split("\n", trim: true)
    |> Enum.drop(1)
    |> Enum.flat_map(fn line ->
      case String.split(line) do
        [key, _id, _perms, _size, _cpid, _lpid, nattch | _] ->
          with {k, ""} when k in 5_381_000..5_381_999 <- Integer.parse(key),
               {n, ""} <- Integer.parse(nattch),
               do: [n],
               else: (_ -> [])

        _ ->
          []
      end
    end)
    |> Enum.max(fn -> 0 end)
  end

  def users(_), do: nil

  defp now, do: System.monotonic_time(:millisecond)
end
