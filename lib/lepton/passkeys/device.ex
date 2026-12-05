defmodule Lepton.Passkeys.Device do
  @moduledoc """
  A user's virtual security key: a USB HID device made with the kernel's
  `uhid`, which Firefox finds as `/dev/hidrawN` (made the user's) and
  speaks CTAPHID to, FIDO's framing of CTAP2 over 64-byte HID reports.
  The CTAP2 itself is `Lepton.Passkeys`.

  `/dev/uhid` is held by a helper, not by Lepton's VM (a raw file can
  only be used by the process that opened it, and its reads block): two
  busybox `dd`s on one descriptor of it, one reading whole events (4376
  bytes each, `struct uhid_event`) to Lepton, one writing Lepton's.

  CTAPHID: INIT gives a channel (or resynchronizes one), PING echoes,
  WINK does nothing, CBOR runs a CTAP2 command; while one runs (it may
  wait for the user), KEEPALIVE every 100 ms, and CANCEL ends it. One
  transaction at a time: another channel meanwhile is told it's busy.
  Asking the user is the Passwords window (`prompt/3`).

  `ensure/2` starts one for a user (Firefox's start does: `Lepton.Apps`).
  """

  use GenServer, restart: :temporary

  require Logger

  alias Lepton.Passkeys.Log

  @event 4376
  @report 64
  @broadcast 0xFFFFFFFF

  # uhid's events.
  @destroy 1
  @output 6
  @get_report 9
  @get_report_reply 10
  @create2 11
  @input2 12
  @set_report 13
  @set_report_reply 14

  # CTAPHID's commands and errors.
  @ping 0x01
  @msg 0x03
  @init 0x06
  @wink 0x08
  @cbor 0x10
  @cancel 0x11
  @keepalive 0x3B
  @error 0x3F

  @err_invalid_cmd 0x01
  @err_invalid_len 0x03
  @err_invalid_seq 0x04
  @err_busy 0x06
  @err_invalid_channel 0x0B

  # FIDO's HID report descriptor: usage page 0xF1D0, 64-byte reports in and out.
  @descriptor <<0x06, 0xD0, 0xF1, 0x09, 0x01, 0xA1, 0x01, 0x09, 0x20, 0x15, 0x00, 0x26, 0xFF, 0x00, 0x75, 0x08, 0x95, 0x40, 0x81, 0x02, 0x09, 0x21, 0x15, 0x00, 0x26, 0xFF, 0x00,
                0x75, 0x08, 0x95, 0x40, 0x91, 0x02, 0xC0>>

  def descriptor, do: @descriptor

  @doc """
  Make sure `user` (a `Lepton.Users` account) has a key, its prompts
  shown on the desktop of `env` (`WAYLAND_DISPLAY`, `XDG_RUNTIME_DIR`,
  `HOME`). `{:ok, pid}`, or `:error` off a native system or without uhid.
  """
  def ensure(user, env, opts \\ []) do
    name = {:via, Registry, {Lepton.Passkeys.Registry, user.uid}}

    case GenServer.whereis(name) do
      pid when is_pid(pid) ->
        GenServer.cast(pid, {:env, env})
        {:ok, pid}

      nil ->
        if Lepton.Sys.native?() && Process.whereis(Lepton.Passkeys.Registry) != nil && uhid?() do
          case GenServer.start(__MODULE__, {user, env, opts}, name: name) do
            {:ok, pid} -> {:ok, pid}
            {:error, {:already_started, pid}} -> {:ok, pid}
            _ -> :error
          end
        else
          :error
        end
    end
  end

  defp uhid? do
    File.exists?("/dev/uhid") or (Lepton.Kmod.modprobe("uhid"); Process.sleep(200); File.exists?("/dev/uhid"))
  end

  @doc "The device node Firefox opens (`/dev/hidrawN`), once made."
  def hidraw(pid), do: GenServer.call(pid, :hidraw)

  def stop(pid), do: GenServer.stop(pid)

  # -- the server ------------------------------------------------------------------------------

  @impl true
  def init({user, env, opts}) do
    Process.flag(:trap_exit, true)
    script = "exec 3<>/dev/uhid || exit 1; /bin/busybox dd bs=#{@event} <&3 2>/dev/null & r=$!; /bin/busybox dd bs=#{@event} iflag=fullblock >&3 2>/dev/null; kill $r 2>/dev/null"
    port = Port.open({:spawn_executable, "/bin/sh"}, [:binary, :exit_status, args: ["-c", script]])
    uniq = "lepton-passkeys-#{user.uid}-#{System.unique_integer([:positive])}"
    Port.command(port, create2("Lepton Passkeys", uniq))

    st = %{
      port: port,
      buf: "",
      user: user,
      env: env,
      uniq: uniq,
      hidraw: nil,
      next_cid: 1,
      rx: nil,
      busy: nil,
      grants: %{},
      asked: nil,
      confirm: opts[:confirm]
    }

    send(self(), {:find_node, 50})
    {:ok, st}
  end

  @impl true
  def handle_call(:hidraw, _from, st), do: {:reply, st.hidraw, st}

  def handle_call({:granted?, cdh}, _from, st) do
    now = System.monotonic_time(:millisecond)
    # (monotonic time may be negative: no grant is no grant, not a time of 0)
    granted = match?({:ok, t} when t > now, Map.fetch(st.grants, cdh))
    {:reply, granted, %{st | grants: Map.reject(st.grants, fn {_, t} -> t <= now end)}}
  end

  def handle_call({:grant, cdh}, _from, st), do: {:reply, :ok, %{st | grants: Map.put(st.grants, cdh, System.monotonic_time(:millisecond) + 120_000)}}

  @impl true
  def handle_cast({:env, env}, st), do: {:noreply, %{st | env: env}}

  @impl true
  def handle_info({port, {:data, data}}, %{port: port} = st), do: {:noreply, events(%{st | buf: st.buf <> data})}

  def handle_info({port, {:exit_status, s}}, %{port: port} = st) do
    Logger.warning("passkeys: the uhid helper ended (#{s})")
    log(st, "the virtual key stopped (its helper ended: #{s})")
    {:stop, :normal, st}
  end

  # The node appears once the kernel has added the device: the user's, then.
  def handle_info({:find_node, tries}, st) do
    case node_of(st.uniq) do
      nil when tries > 0 ->
        Process.send_after(self(), {:find_node, tries - 1}, 100)
        {:noreply, st}

      nil ->
        Logger.warning("passkeys: no hidraw node for the virtual key")
        {:noreply, st}

      dev ->
        File.chown(dev, st.user.uid)
        File.chgrp(dev, st.user.gid)
        File.chmod(dev, 0o600)
        log(st, "the virtual key is ready: #{dev}")
        {:noreply, %{st | hidraw: dev}}
    end
  end

  def handle_info(:keepalive, %{busy: {cid, _, _}} = st) do
    send_msg(st, cid, @keepalive, <<2>>)
    Process.send_after(self(), :keepalive, 100)
    {:noreply, st}
  end

  def handle_info(:keepalive, st), do: {:noreply, st}

  def handle_info({:done, ref, answer}, %{busy: {cid, _, ref}} = st) do
    send_msg(st, cid, @cbor, answer)
    {:noreply, answered(st, Log.answer(answer))}
  end

  def handle_info({:EXIT, pid, reason}, %{busy: {cid, pid, _}} = st) when reason != :normal do
    Logger.warning("passkeys: a request failed: #{inspect(reason)}")
    send_msg(st, cid, @cbor, <<0x7F>>)
    {:noreply, answered(st, "failed: " <> String.slice(inspect(reason), 0, 300))}
  end

  def handle_info(_msg, st), do: {:noreply, st}

  @impl true
  def terminate(_reason, st) do
    Port.command(st.port, pad(<<@destroy::little-32>>))
    Port.close(st.port)
  catch
    _, _ -> :ok
  end

  defp node_of(uniq) do
    Enum.find_value(Path.wildcard("/sys/class/hidraw/hidraw*"), fn dir ->
      case File.read(Path.join(dir, "device/uevent")) do
        {:ok, text} -> if String.contains?(text, "HID_UNIQ=#{uniq}\n"), do: "/dev/" <> Path.basename(dir)
        _ -> nil
      end
    end)
  end

  # -- uhid ------------------------------------------------------------------------------------

  defp events(%{buf: <<event::binary-size(@event), rest::binary>>} = st), do: events(event(%{st | buf: rest}, event))
  defp events(st), do: st

  defp event(st, <<@output::little-32, data::binary-4096, size::little-16, _rtype, _::binary>>) do
    report = binary_part(data, 0, min(size, 4096))
    # (an unnumbered report written to hidraw comes with its report number, 0, first)
    report = if byte_size(report) == @report + 1, do: binary_part(report, 1, @report), else: report
    if byte_size(report) == @report, do: packet(st, report), else: st
  end

  defp event(st, <<@get_report::little-32, id::little-32, _::binary>>) do
    Port.command(st.port, pad(<<@get_report_reply::little-32, id::little-32, 5::little-16, 0::little-16>>))
    st
  end

  defp event(st, <<@set_report::little-32, id::little-32, _::binary>>) do
    Port.command(st.port, pad(<<@set_report_reply::little-32, id::little-32, 5::little-16>>))
    st
  end

  defp event(st, _), do: st

  defp pad(bin), do: bin <> :binary.copy(<<0>>, @event - byte_size(bin))

  defp fixed(s, n), do: binary_part(s <> :binary.copy(<<0>>, n), 0, n)

  @doc false
  def create2(name, uniq) do
    rd = @descriptor
    pad(<<@create2::little-32, fixed(name, 128)::binary, fixed("lepton", 64)::binary, fixed(uniq, 64)::binary, byte_size(rd)::little-16, 0x03::little-16, 0x1209::little-32, 0x4C50::little-32, 1::little-32, 0::little-32, rd::binary>>)
  end

  # -- CTAPHID ---------------------------------------------------------------------------------

  # An initialization packet: a new message (a continuation's expected meanwhile is dropped).
  defp packet(st, <<cid::32, 1::1, cmd::7, len::16, data::binary-57>>) do
    cond do
      len > 7609 -> (send_error(st, cid, @err_invalid_len); st)
      len <= 57 -> message(%{st | rx: nil}, cid, cmd, binary_part(data, 0, len))
      true -> %{st | rx: {cid, cmd, len, data, 0}}
    end
  end

  defp packet(%{rx: {cid, cmd, len, have, seq}} = st, <<cid::32, 0::1, seq::7, data::binary-59>>) do
    have = have <> data

    if byte_size(have) >= len,
      do: message(%{st | rx: nil}, cid, cmd, binary_part(have, 0, len)),
      else: %{st | rx: {cid, cmd, len, have, seq + 1}}
  end

  defp packet(%{rx: {cid, _, _, _, _}} = st, <<cid::32, 0::1, _::7, _::binary>>) do
    send_error(st, cid, @err_invalid_seq)
    %{st | rx: nil}
  end

  defp packet(st, _), do: st

  defp message(st, @broadcast, @init, <<nonce::binary-8>>) do
    cid = st.next_cid
    send_msg(st, @broadcast, @init, nonce <> <<cid::32, 2, 1, 0, 0, 0x0D>>)
    %{st | next_cid: if(cid >= 0xFFFFFFFE, do: 1, else: cid + 1)}
  end

  # INIT on a channel: start it over (ending what it was doing).
  defp message(st, cid, @init, <<nonce::binary-8>>) do
    st = abort(st, cid)
    send_msg(st, cid, @init, nonce <> <<cid::32, 2, 1, 0, 0, 0x0D>>)
    st
  end

  defp message(st, @broadcast, _cmd, _data), do: (send_error(st, @broadcast, @err_invalid_channel); st)

  defp message(st, cid, @cancel, _), do: cancel(st, cid)

  defp message(%{busy: {busy, _, _}} = st, cid, _cmd, _data) when busy != cid, do: (send_error(st, cid, @err_busy); st)

  defp message(st, cid, @ping, data), do: (send_msg(st, cid, @ping, data); st)
  defp message(st, cid, @wink, _), do: (send_msg(st, cid, @wink, ""); st)
  defp message(st, cid, @msg, _), do: (send_error(st, cid, @err_invalid_cmd); st)

  defp message(%{busy: nil} = st, cid, @cbor, <<cmd, params::binary>>) do
    me = self()
    ref = make_ref()
    ctx = %{user: st.user.name, path: Lepton.Vault.path(st.user.home, st.env), confirm: confirm_fun(st), granted?: &GenServer.call(me, {:granted?, &1}), grant: &GenServer.call(me, {:grant, &1})}
    pid = spawn_link(fn -> send(me, {:done, ref, Lepton.Passkeys.handle(cmd, params, ctx)}) end)
    Process.send_after(self(), :keepalive, 100)
    asked = Log.request(cmd, params)
    log(st, asked)
    %{st | busy: {cid, pid, ref}, asked: {asked |> String.split(" ") |> hd(), System.monotonic_time(:millisecond)}}
  end

  defp message(st, cid, @cbor, _), do: (send_error(st, cid, @err_invalid_len); st)
  defp message(st, cid, _cmd, _data), do: (send_error(st, cid, @err_invalid_cmd); st)

  defp cancel(%{busy: {cid, pid, _}} = st, cid) do
    Process.unlink(pid)
    Process.exit(pid, :kill)
    send_msg(st, cid, @cbor, <<0x2D>>)
    answered(st, "cancelled by Firefox")
  end

  defp cancel(st, _cid), do: st

  defp abort(%{busy: {cid, pid, _}} = st, cid) do
    Process.unlink(pid)
    Process.exit(pid, :kill)
    answered(st, "abandoned (Firefox started over)")
  end

  defp abort(st, _cid), do: st

  defp confirm_fun(%{confirm: f}) when is_function(f, 1), do: f
  defp confirm_fun(st), do: fn req -> prompt(st.user.name, st.env, req) end

  defp send_error(st, cid, code) do
    log(st, "CTAPHID error #{code}: " <> Map.get(%{1 => "invalid command", 3 => "invalid length", 4 => "invalid sequence", 6 => "busy", 11 => "invalid channel"}, code, "?"))
    send_msg(st, cid, @error, <<code>>)
  end

  # The request in progress, answered: the log says how, and how long it took.
  defp answered(st, how) do
    case st.asked do
      {name, t0} -> log(st, "  #{name}: #{how} after #{System.monotonic_time(:millisecond) - t0} ms")
      nil -> log(st, "  #{how}")
    end

    %{st | busy: nil, asked: nil}
  end

  defp log(st, line) do
    Log.add(Lepton.Vault.path(st.user.home, st.env), line, {st.user.uid, st.user.gid})
  catch
    _, _ -> :ok
  end

  @doc "A CTAPHID message as 64-byte reports: an initialization packet, then continuations."
  def frames(cid, cmd, data) do
    {first, rest} = split(data, 57)
    init = <<cid::32, 1::1, cmd::7, byte_size(data)::16>> <> fill(first, 57)

    conts =
      rest
      |> chunks(59)
      |> Enum.with_index()
      |> Enum.map(fn {chunk, seq} -> <<cid::32, 0::1, seq::7>> <> fill(chunk, 59) end)

    [init | conts]
  end

  defp split(data, n) when byte_size(data) <= n, do: {data, ""}
  defp split(data, n), do: {binary_part(data, 0, n), binary_part(data, n, byte_size(data) - n)}

  defp chunks("", _), do: []
  defp chunks(data, n), do: (fn {a, b} -> [a | chunks(b, n)] end).(split(data, n))

  defp fill(bin, n), do: bin <> :binary.copy(<<0>>, n - byte_size(bin))

  defp send_msg(st, cid, cmd, data) do
    for frame <- frames(cid, cmd, data), do: Port.command(st.port, pad(<<@input2::little-32, @report::little-16, frame::binary>>))
    :ok
  end

  # -- asking the user -------------------------------------------------------------------------

  @doc """
  Ask `user` about passkey request `req` in the Passwords window on the
  desktop of `env`: `:allow`, `{:allow, item_id}` (the passkey chosen),
  `:none` (none for that site), `:deny`, or `:timeout` after two minutes.
  The window closes when this process ends (a CANCEL).
  """
  def prompt(user, env, req) do
    ref = make_ref()

    case Lepton.Vault.App.start(env: env, user: user, request: Map.merge(req, %{from: self(), ref: ref}), size: {480, 300}) do
      {:ok, pid} ->
        mon = Process.monitor(pid)

        receive do
          {:passkey_answer, ^ref, answer} -> answer
          {:DOWN, ^mon, :process, _, _} -> :deny
        after
          120_000 ->
            GenServer.stop(pid)
            :timeout
        end

      _ ->
        :deny
    end
  end
end
