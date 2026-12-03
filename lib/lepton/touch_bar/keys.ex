defmodule Lepton.TouchBar.Keys do
  @moduledoc """
  The Touch Bar's keys (Esc, F1 to F12) as a keyboard: a virtual input
  device made with the kernel's `uinput` (`/dev/uinput`), named "Lepton
  Touch Bar keys". What it types reaches everything a keyboard does:
  Photon (`Lepton.Photon.Input` picks it up as a keyboard) and the text
  console.

  `UI_SET_EVBIT` and `UI_SET_KEYBIT` take their argument by value, so
  they go through `Lepton.FD.syscall/2`; `UI_DEV_SETUP` takes a
  `struct uinput_setup` (`Lepton.FD.ioctl/3`). Keys are written as
  `struct input_event`s, each press or release followed by a
  `SYN_REPORT`.
  """

  @name "Lepton Touch Bar keys"

  @ev_syn 0
  @ev_key 1
  @ev_rep 0x14

  # _IOW('U', 100, int), _IOW('U', 101, int), _IOW('U', 3, struct uinput_setup), _IO('U', 1)
  @ui_set_evbit 0x40045564
  @ui_set_keybit 0x40045565
  @ui_dev_setup 0x405C5503
  @ui_dev_create 0x5501
  @ui_dev_destroy 0x5502
  @bus_virtual 0x06

  @doc "Linux key codes: Esc, F1 to F12."
  def codes do
    %{esc: 1, f1: 59, f2: 60, f3: 61, f4: 62, f5: 63, f6: 64, f7: 65, f8: 66, f9: 67, f10: 68, f11: 87, f12: 88}
  end

  @doc "The device's name, as input devices list it."
  def name, do: @name

  @doc """
  Make the device (loading `uinput` if the kernel has it as a module):
  `{:ok, device}` or `{:error, reason}`.
  """
  def open(path \\ "/dev/uinput") do
    unless File.exists?(path), do: Lepton.Kmod.modprobe("uinput")

    # (opening for writing would make a plain file where there's no device)
    with {:ok, %{type: :device}} <- File.stat(path),
         {:ok, f} <- :file.open(String.to_charlist(path), [:read, :write, :raw, :binary]),
         :ok <- create(f) do
      {:ok, f}
    else
      {:ok, _} -> {:error, {:not_a_device, path}}
      {:error, _} = e -> e
    end
  end

  defp create(f) do
    <<fd::native-32>> = :prim_file.get_handle(f)

    steps =
      [{:ui_set_evbit, fn -> call(fd, @ui_set_evbit, @ev_key) end}, {:ui_set_evbit, fn -> call(fd, @ui_set_evbit, @ev_rep) end}] ++
        for(code <- Map.values(codes()), do: {:ui_set_keybit, fn -> call(fd, @ui_set_keybit, code) end}) ++
        [
          {:ui_dev_setup, fn -> with({:ok, _, _} <- Lepton.FD.ioctl(fd, @ui_dev_setup, setup()), do: :ok) end},
          {:ui_dev_create, fn -> call(fd, @ui_dev_create, 0) end}
        ]

    # (an error says which step failed: {:error, {:ui_dev_setup, :enotty}})
    Enum.reduce_while(steps, :ok, fn {name, step}, :ok ->
      case step.() do
        :ok -> {:cont, :ok}
        {:error, reason} -> :file.close(f); {:halt, {:error, {name, reason}}}
      end
    end)
  end

  defp call(fd, request, arg), do: with({:ok, _} <- Lepton.FD.syscall(29, [fd, request, arg]), do: :ok)

  @doc "`struct uinput_setup`: id (bus, vendor, product, version), name[80], ff_effects_max."
  def setup do
    name = binary_part(@name, 0, min(byte_size(@name), 79))
    <<@bus_virtual::native-16, 0x05AC::native-16, 0x7462::native-16, 1::native-16>> <> name <> :binary.copy(<<0>>, 80 - byte_size(name)) <> <<0::native-32>>
  end

  @doc "The bytes for key `code` pressed (or released): the key's event and a SYN_REPORT."
  def events(code, pressed?) do
    event(@ev_key, code, if(pressed?, do: 1, else: 0)) <> event(@ev_syn, 0, 0)
  end

  defp event(type, code, value), do: <<0::size(16 * 8), type::native-16, code::native-16, value::signed-native-32>>

  @doc "Press (`true`) or release (`false`) key `key` (`:f1`, a code) on `device`."
  def key(device, key, pressed?) when is_atom(key), do: key(device, Map.fetch!(codes(), key), pressed?)
  def key(nil, _code, _pressed?), do: :ok

  def key(device, code, pressed?) when is_integer(code) and code >= 0 and code < 0x300 do
    :file.write(device, events(code, pressed?))
  end

  @doc "Remove the device."
  def close(nil), do: :ok

  def close(device) do
    <<fd::native-32>> = :prim_file.get_handle(device)
    Lepton.FD.syscall(29, [fd, @ui_dev_destroy, 0])
    :file.close(device)
  end
end
