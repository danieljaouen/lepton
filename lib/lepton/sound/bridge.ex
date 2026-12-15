defmodule Lepton.Sound.Bridge do
  @moduledoc """
  Bluetooth headphones, shared: a mixer in front of them.

  bluez-alsa lets one program at a time play to a pair of headphones.
  Firefox opened them through its ALSA plugin and kept them, so the
  Radio, the Media Player and Lepton's sounds found them busy ("Resource
  busy") and played nothing, while a YouTube video went on.

  So sound goes to them as to a sound card: into a mixer (dmix) on ALSA's
  loopback card (`snd-aloop`, one substream), which everything plays to,
  Firefox too (`Lepton.Sound.alsa_config/1`). This process reads what
  the loopback card plays (its capture side, through `aplay -C`) and
  hands it to bluez-alsa (`bluealsactl open`; `bluealsa-cli` before
  bluez-alsa 5), at the headphones' rate
  and channels: it alone has them open.

  `Lepton.Sound` starts one while headphones are where sound goes, and
  stops it when they aren't.
  """

  use GenServer
  require Logger

  alias Lepton.Sound.ALSA

  @aplay "/usr/libexec/lepton/aplay"
  @rate 48_000

  @doc "The loopback card's index, or nil."
  def loop_card(cards \\ ALSA.cards()), do: Enum.find_value(cards, &(&1.id == "Loopback" && &1.index))

  @doc "Is `card` (from `ALSA.cards/0`) the loopback card?"
  def loopback?(card), do: card.id == "Loopback"

  @doc """
  The loopback card, loaded if need be (one substream: the mixer and this
  process meet on it), its devices open to everyone (Firefox plays as
  you): its index, or nil.
  """
  def setup do
    with nil <- loop_card(),
         :ok <- Lepton.Kmod.modprobe("snd-aloop", ["pcm_substreams=1"]) do
      Enum.find_value(1..20, fn _ -> loop_card() || (Process.sleep(50) && nil) end)
    else
      n when is_integer(n) -> n
      _ -> nil
    end
    |> tap(fn n -> if n, do: for(dev <- Path.wildcard("/dev/snd/*C#{n}*"), do: File.chmod(dev, 0o666)) end)
  end

  @doc """
  ALSA's configuration for reading the mixer on card `n`: its capture
  side as the mixer plays (48 kHz stereo), converted to the rate and
  channels `aplay` asks for (the headphones').
  """
  def capture_config(n) do
    ~s(pcm.lepton_bt_capture { type plug; slave { pcm "hw:#{n},1,0"; rate #{@rate}; channels 2; format S16_LE } }\n)
  end

  @doc """
  Start bridging loopback card `card` to headphones PCM `pcm` (`rate`,
  `channels`); `program` is bluealsactl. Not linked: it stops itself if
  either side does.
  """
  def start(opts), do: GenServer.start(__MODULE__, opts)

  def stop(pid) do
    GenServer.stop(pid, :normal, 5_000)
  catch
    :exit, _ -> :ok
  end

  @impl true
  def init(opts) do
    Process.flag(:trap_exit, true)
    conf = Path.join("/run/lepton", "bt-capture-#{opts[:card]}.conf")
    File.mkdir_p(Path.dirname(conf))
    File.write!(conf, capture_config(opts[:card]))

    capture =
      Port.open({:spawn_executable, opts[:aplay] || @aplay}, [
        :binary,
        :exit_status,
        args: ~w(-C -q -t raw -f S16_LE -r #{opts[:rate]} -c #{opts[:channels]} -D lepton_bt_capture),
        env: [{~c"ALSA_CONFIG_DIR", ~c"/usr/share/alsa"}, {~c"ALSA_CONFIG_PATH", ~c"/usr/share/alsa/alsa.conf:#{conf}"}]
      ])

    {:ok, open_sink(%{capture: capture, sink: nil, said: "", opts: opts, warned: false})}
  rescue
    e -> {:stop, Exception.message(e)}
  end

  defp open_sink(st) do
    sink =
      Port.open({:spawn_executable, st.opts[:program]}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        args: ["open", st.opts[:pcm]],
        env: Enum.map(st.opts[:env] || [], fn {k, v} -> {~c"#{k}", ~c"#{v}"} end)
      ])

    %{st | sink: sink}
  end

  @impl true
  def handle_info({port, {:data, d}}, %{capture: port} = st) do
    if st.sink do
      try do
        Port.command(st.sink, d)
      rescue
        ArgumentError -> :ok
      end
    end

    {:noreply, st}
  end

  # (what bluealsactl says: why it stopped, "Resource busy")
  def handle_info({port, {:data, d}}, %{sink: port} = st), do: {:noreply, %{st | said: st.said <> d}}

  def handle_info({port, {:exit_status, s}}, %{capture: port} = st) do
    Logger.warning("sound: the headphones' mixer stopped (aplay: #{s})")
    {:stop, :normal, %{st | capture: nil}}
  end

  # Busy (Firefox still had them open, from before its sound came here) or
  # gone: tried again in a second; what comes meanwhile is let go.
  def handle_info({port, {:exit_status, s}}, %{sink: port} = st) do
    unless st.warned, do: Logger.warning("sound: the headphones don't take sound yet (bluealsactl: #{s}#{if st.said != "", do: ", " <> String.trim(st.said)}); trying again")
    Process.send_after(self(), :reopen, 1_000)
    {:noreply, %{st | sink: nil, said: "", warned: true}}
  end

  def handle_info(:reopen, %{sink: nil} = st), do: {:noreply, open_sink(st)}

  def handle_info(_msg, st), do: {:noreply, st}

  @impl true
  def terminate(_reason, st) do
    # aplay records until stopped; bluealsactl ends when its input does.
    for port <- [st.capture], port != nil, {:os_pid, pid} <- [Port.info(port, :os_pid)] do
      Lepton.Sys.shim("kill", [to_string(pid)])
    end

    for port <- [st.capture, st.sink], port != nil do
      try do
        Port.close(port)
      rescue
        ArgumentError -> :ok
      end
    end

    :ok
  end
end
