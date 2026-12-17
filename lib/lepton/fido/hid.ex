defmodule Lepton.FIDO.HID do
  @moduledoc """
  CTAPHID from the host's side: talking to a FIDO2 security key (a
  YubiKey, a SoloKey...) plugged in over USB, through its `/dev/hidrawN`.
  `Lepton.FIDO` is the CTAP2 spoken over it.

  A key is a HID device whose report descriptor has FIDO's usage page,
  0xF1D0. Lepton's own virtual key (`Lepton.Passkeys.Device`, HID_PHYS
  `lepton`) is one too, and is left out: asking it would ask the
  Passwords window, which may be what is asking.

  The device is held by a helper, as `/dev/uhid` is for the virtual key
  (a raw file can only be used by the process that opened it, and its
  reads block): two busybox `dd`s on one descriptor of it, one reading
  64-byte reports to Lepton, one writing Lepton's (65 bytes: report ID 0,
  then the report). The process that opens a device owns it, and is the
  one to call `cbor/3` and `close/1`.

  Messages are framed in reports: an initialization packet (channel,
  command with its top bit set, length, 57 bytes of data), then
  continuation packets (channel, sequence number, 59 bytes). INIT on the
  broadcast channel gets a channel of our own; while a CBOR request waits
  for a touch, the key sends KEEPALIVE; CANCEL ends the wait.
  """

  import Bitwise

  @report 64
  @broadcast 0xFFFFFFFF

  @init 0x86
  @cbor 0x90
  @cancel 0x91
  @keepalive 0xBB
  @error 0xBF

  defstruct [:port, :path, :cid, buf: ""]

  @doc """
  The security keys plugged in: `[%{path: "/dev/hidrawN", name: name}]`,
  Lepton's own virtual key left out. `sys` is `/sys/class/hidraw` (tests
  give another).
  """
  def devices(sys \\ "/sys/class/hidraw") do
    case File.ls(sys) do
      {:ok, names} ->
        for n <- Enum.sort(names), dir = Path.join(sys, n), fido?(dir), uevent = uevent(dir), uevent["HID_PHYS"] != "lepton" do
          %{path: "/dev/" <> n, name: uevent["HID_NAME"] || n}
        end

      _ ->
        []
    end
  end

  defp fido?(dir) do
    case File.read(Path.join(dir, "device/report_descriptor")) do
      # (a usage page item, 2 bytes: 0xF1D0)
      {:ok, desc} -> :binary.match(desc, <<0x06, 0xD0, 0xF1>>) != :nomatch
      _ -> false
    end
  end

  defp uevent(dir) do
    case File.read(Path.join(dir, "device/uevent")) do
      {:ok, text} -> for line <- String.split(text, "\n", trim: true), [k, v] <- [String.split(line, "=", parts: 2)], into: %{}, do: {k, v}
      _ -> %{}
    end
  end

  @doc "Open a key and get a channel on it: `{:ok, dev}` or `{:error, why}`."
  def open(path) do
    if path =~ ~r{\A/dev/hidraw\d+\z} and File.exists?(path) do
      script = "exec 3<>#{path} || exit 1; /bin/busybox dd bs=#{@report} <&3 2>/dev/null & r=$!; /bin/busybox dd bs=#{@report + 1} iflag=fullblock >&3 2>/dev/null; kill $r 2>/dev/null"
      port = Port.open({:spawn_executable, "/bin/sh"}, [:binary, :exit_status, args: ["-c", script]])
      dev = %__MODULE__{port: port, path: path}
      nonce = :crypto.strong_rand_bytes(8)
      write(dev, frames(@broadcast, @init, nonce))

      case init_reply(dev, nonce, System.monotonic_time(:millisecond) + 3000) do
        {:ok, cid, dev} -> {:ok, %{dev | cid: cid}}
        {:error, _} = e -> (close(dev); e)
      end
    else
      {:error, :no_device}
    end
  end

  defp init_reply(dev, nonce, deadline) do
    case recv(dev, @broadcast, deadline) do
      {:ok, @init, <<^nonce::binary-8, cid::32, _::binary>>, dev} -> {:ok, cid, dev}
      # (someone else's INIT: every opener of the device sees every report)
      {:ok, _, _, dev} -> init_reply(dev, nonce, deadline)
      {:error, _} = e -> e
    end
  end

  def close(%__MODULE__{port: port}) do
    if Port.info(port), do: Port.close(port)
    :ok
  catch
    _, _ -> :ok
  end

  @doc """
  A CTAP2 request (its command byte, then its CBOR), answered: `{:ok,
  reply}` (a status byte, then CBOR), `{:error, :cancelled}` after a
  `:fido_cancel` message to the calling process (the key is told to stop
  waiting), `{:error, :timeout}` or `{:error, :gone}` (unplugged).
  `keepalive:` is called with `:processing` or `:touch` while the key
  works or waits for a touch.
  """
  def cbor(%__MODULE__{} = dev, request, opts \\ []) do
    write(dev, frames(dev.cid, @cbor, request))
    wait(dev, opts[:keepalive], System.monotonic_time(:millisecond) + (opts[:timeout] || 60_000), false)
  end

  defp wait(dev, keepalive, deadline, cancelled?) do
    case recv(dev, dev.cid, deadline) do
      {:ok, @keepalive, <<status, _::binary>>, dev} ->
        if keepalive, do: keepalive.(if(status == 2, do: :touch, else: :processing))
        wait(dev, keepalive, deadline, cancelled?)

      # (cancelled: whatever the answer, as the request may have been one that doesn't wait)
      {:ok, @cbor, reply, _dev} ->
        if cancelled?, do: {:error, :cancelled}, else: {:ok, reply}

      {:ok, @error, <<code, _::binary>>, _dev} ->
        {:error, {:hid, code}}

      {:ok, _, _, dev} ->
        wait(dev, keepalive, deadline, cancelled?)

      {:cancel, dev} ->
        write(dev, frames(dev.cid, @cancel, ""))
        wait(dev, keepalive, min(deadline, System.monotonic_time(:millisecond) + 2000), true)

      {:error, :timeout} when cancelled? ->
        {:error, :cancelled}

      {:error, _} = e ->
        e
    end
  end

  # One whole message on `cid`: `{:ok, cmd, data, dev}`; `{:cancel, dev}`
  # when asked to stop.
  defp recv(dev, cid, deadline) do
    case take_message(dev.buf, cid) do
      {:ok, cmd, data, rest} ->
        {:ok, cmd, data, %{dev | buf: rest}}

      :more ->
        port = dev.port

        left = deadline - System.monotonic_time(:millisecond)

        receive do
          {^port, {:data, data}} -> recv(%{dev | buf: dev.buf <> data}, cid, deadline)
          {^port, {:exit_status, _}} -> {:error, :gone}
          :fido_cancel -> {:cancel, dev}
        after
          # (each second: still plugged in? The helper reading it says nothing when it isn't)
          min(max(left, 0), 1000) ->
            cond do
              left <= 0 -> {:error, :timeout}
              not File.exists?(dev.path) -> {:error, :gone}
              true -> recv(dev, cid, deadline)
            end
        end
    end
  end

  # The first message for `cid` in the reports buffered (others' reports
  # dropped), or :more when it isn't all there yet.
  @doc false
  def take_message(buf, cid), do: take_message(buf, cid, buf)

  defp take_message(<<c::32, cmd, len::16, data::binary-57, rest::binary>>, cid, _all) when c == cid and (cmd &&& 0x80) != 0 do
    if len <= 57 do
      {:ok, cmd, binary_part(data, 0, len), rest}
    else
      continuation(rest, cid, cmd, len, data, 0)
    end
  end

  defp take_message(<<_::binary-size(@report), rest::binary>>, cid, _all), do: take_message(rest, cid, rest)
  defp take_message(_partial, _cid, _all), do: :more

  defp continuation(<<c::32, seq, data::binary-59, rest::binary>>, cid, cmd, len, acc, seq) when c == cid do
    acc = acc <> data
    if byte_size(acc) >= len, do: {:ok, cmd, binary_part(acc, 0, len), rest}, else: continuation(rest, cid, cmd, len, acc, seq + 1)
  end

  # (another channel's report in between: skipped)
  defp continuation(<<c::32, _::binary-60, rest::binary>>, cid, cmd, len, acc, seq) when c != cid, do: continuation(rest, cid, cmd, len, acc, seq)
  defp continuation(_, _cid, _cmd, _len, _acc, _seq), do: :more

  @doc false
  # A message as reports: an initialization packet, then continuation packets.
  def frames(cid, cmd, data) do
    first = binary_part(data, 0, min(byte_size(data), 57))
    rest = binary_part(data, byte_size(first), byte_size(data) - byte_size(first))
    conts = for {chunk, seq} <- Enum.with_index(chunks(rest)), do: pad(<<cid::32, seq>> <> chunk)
    [pad(<<cid::32, cmd, byte_size(data)::16>> <> first) | conts]
  end

  defp chunks(""), do: []
  defp chunks(<<chunk::binary-59, rest::binary>>), do: [chunk | chunks(rest)]
  defp chunks(chunk), do: [chunk]

  defp pad(report), do: report <> :binary.copy(<<0>>, @report - byte_size(report))

  # (report ID 0 first: FIDO's reports have no IDs)
  defp write(dev, reports), do: Enum.each(reports, &Port.command(dev.port, <<0>> <> &1))
end
