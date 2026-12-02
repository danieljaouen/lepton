defmodule Lepton.Sound.Speakers do
  @moduledoc """
  A Mac's built-in speakers (Apple silicon, the Asahi kernel).

  A MacBook's speakers can be driven hard enough to overheat their coils
  and break, so the kernel's driver (`snd-soc-macaudio`) keeps their
  volume locked down until Asahi's speaker safety daemon, `speakersafetyd`,
  runs: it reads what each speaker draws (the card's "Speaker Sense"
  capture), models how hot its coil and magnet get, turns the amplifiers
  down before they get too hot, and keeps the volume unlocked
  (`Speaker Volume Unlock`) for as long as it runs. If it stops, the
  kernel locks the speakers again.

  This GenServer runs it (`/usr/libexec/lepton/speakersafetyd`, from
  Alpine, with its profile of each Mac's speakers in
  `/usr/share/speakersafetyd`), on the Macs Asahi enables it on, and
  starts it again if it stops. Lepton never writes the unlock control
  itself.

  Once unlocked, each amplifier's volume (`* Speaker Playback Volume`) is
  held at the most the kernel allows for the model, like any card's own
  volume (`Lepton.Sound`): the volume people set is Lepton's software
  one.
  """

  use GenServer
  require Logger

  @exe "/usr/libexec/lepton/speakersafetyd"
  @profiles "/usr/share/speakersafetyd"
  @tick 2_000

  # The Macs whose speakers Asahi drives with speakersafetyd (its udev
  # rule's list): others' profiles aren't ready, and stay unused.
  @models ~w(j274 j293 j313 j314 j316 j375 j413 j414 j415 j416 j473 j474 j475 j493)

  @doc "The Macs whose speakers Lepton turns on."
  def models, do: @models

  @doc """
  The speakers now: `:none` (not a Mac with speakers Lepton drives),
  `:missing` (no speakersafetyd in this image), `:starting`, `:on`
  (protected and unlocked) or `{:off, reason}`.
  """
  def status, do: :persistent_term.get({__MODULE__, :status}, :none)

  @doc """
  The model, from the device tree's first compatible (`apple,j293`), if
  Lepton drives its speakers: `{:ok, "j293"}` or `:error`.
  """
  def model(compatible \\ "/proc/device-tree/compatible") do
    with {:ok, data} <- File.read(compatible),
         ["apple," <> m | _] <- String.split(data, <<0>>, trim: true),
         true <- m in @models do
      {:ok, m}
    else
      _ -> :error
    end
  end

  @doc "The Mac's sound card (`macaudio`, id `AppleJ293`), if it has a speaker sense device: its index."
  def card(proc \\ "/proc/asound") do
    Enum.find_value(Path.wildcard(Path.join(proc, "card*")), fn dir ->
      with {:ok, id} <- File.read(Path.join(dir, "id")),
           "AppleJ" <> _ <- String.trim(id),
           true <- File.exists?(Path.join(dir, "pcm2c")),
           "card" <> n <- Path.basename(dir),
           {i, ""} <- Integer.parse(n) do
        i
      else
        _ -> nil
      end
    end)
  end

  # Each laptop's speakers: how many amplifiers (channels) the card's
  # second playback device feeds (Asahi's UCM, alsa-ucm-conf-asahi). The
  # desktops' one speaker takes stereo.
  @channels %{"j293" => 4, "j313" => 2, "j314" => 6, "j316" => 6, "j413" => 4, "j414" => 6, "j415" => 6, "j416" => 6, "j493" => 4}

  @doc """
  How a Mac's card plays on its speakers, as Asahi sets it up:
  `{device, channels, [{control, value}]}`, or nil for another card.

  The speakers play from the card's Secondary device (1), whose frames
  are wide enough for each amplifier's channel and, coming back, what it
  measures (the sense data speakersafetyd reads); its Primary device
  (0), the default, has room for two channels only, so the amplifiers
  sent no sense data, and the kernel locked the speakers again as soon
  as sound started. The headphone jack keeps Primary.
  """
  def routing(controls, model \\ model()) do
    if Enum.any?(controls, &(&1.name == "Speaker Playback Mux")) do
      channels =
        case model do
          {:ok, m} -> Map.get(@channels, m, 2)
          _ -> 2
        end

      {1, channels, [{"Headphone Playback Mux", 0}, {"Speaker Playback Mux", 1}]}
    end
  end

  @doc "The arguments speakersafetyd runs with (as Asahi's service runs it)."
  def args, do: ["-c", @profiles <> "/", "-m", "7"]

  # -- the service --------------------------------------------------------------------------------------

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    if Lepton.Sys.native?() and model() != :error, do: send(self(), :tick)
    {:ok, %{port: nil, failures: 0, card: nil, retry_at: nil}}
  end

  @impl true
  def handle_info(:tick, st) do
    Process.send_after(self(), :tick, @tick)
    {:noreply, st |> run() |> hold_volume()}
  end

  def handle_info({port, {:data, {_, line}}}, %{port: port} = st) do
    # (a few lines as it starts and as sound starts and stops: kept, for
    # when the speakers go quiet)
    Logger.info("speakersafetyd: #{line}")
    {:noreply, st}
  end

  def handle_info({port, {:exit_status, code}}, %{port: port} = st) do
    failures = st.failures + 1
    # Again soon, then less often if it keeps stopping.
    wait = min(60_000, 2_000 * failures)
    Logger.warning("speakers: speakersafetyd stopped (#{code}); starting it again in #{div(wait, 1000)} s")
    put({:off, "speakersafetyd stopped (#{code})"})
    {:noreply, %{st | port: nil, failures: failures, retry_at: now() + wait}}
  end

  def handle_info(_msg, st), do: {:noreply, st}

  defp run(%{port: port} = st) when port != nil, do: st

  defp run(st) do
    card = card()

    cond do
      not File.exists?(@exe) ->
        put(:missing)
        st

      card == nil ->
        st

      not due?(st.retry_at, now()) ->
        st

      true ->
        File.mkdir_p("/run/speakersafetyd")

        port =
          Port.open({:spawn_executable, @exe}, [:binary, :exit_status, :stderr_to_stdout, {:line, 1024}, args: args()])

        Logger.info("speakers: started speakersafetyd (card #{card})")
        put(:starting)
        %{st | port: port, card: card}
    end
  rescue
    e ->
      put({:off, Exception.message(e)})
      %{st | retry_at: now() + 60_000}
  end

  # The amplifiers' own volume at the most the kernel allows: the most
  # while locked is silent, unlocked it's the model's limit.
  defp hold_volume(%{port: port, card: card} = st) when port != nil and card != nil do
    alias Lepton.Sound.ALSA
    amps = for c <- ALSA.controls(card), String.ends_with?(c.name, "Speaker Playback Volume"), c.type == :integer, do: c
    unlocked = amps != [] and Enum.all?(amps, &(&1.max > 1))

    for c <- amps do
      case ALSA.read(card, c) do
        {:ok, values} -> if Enum.any?(values, &(&1 != c.max)), do: ALSA.write_control(card, c, c.max)
        _ -> :ok
      end
    end

    cond do
      unlocked ->
        if status() != :on, do: Logger.info("speakers: on (speakersafetyd keeps them safe)")
        put(:on)
        %{st | failures: 0}

      # Locked again while speakersafetyd runs: the kernel's lock timeout
      # (sound started and speakersafetyd didn't answer in time).
      status() == :on ->
        Logger.warning("speakers: locked by the kernel while speakersafetyd runs")
        put({:off, "locked by the kernel (speakersafetyd didn't answer in time)"})
        st

      true ->
        st
    end
  end

  defp hold_volume(st), do: st

  defp put(status), do: if(status() != status, do: :persistent_term.put({__MODULE__, :status}, status))
  # (Erlang's monotonic clock has an arbitrary origin, often far below 0:
  # only differences between two readings mean anything)
  defp now, do: System.monotonic_time(:millisecond)

  @doc false
  # Is it time to start speakersafetyd (again)? `retry_at` is nil until it
  # has stopped once.
  def due?(nil, _now), do: true
  def due?(retry_at, now), do: now >= retry_at
end
