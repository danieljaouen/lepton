defmodule Lepton.PowerTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.{Battery, Power}

  # /sys/class/power_supply as the kernel lays it out: a directory per
  # supply, a file per property.
  defp supplies(entries) do
    root = tmp_dir("power_supply")

    for {name, props} <- entries do
      dir = Path.join(root, name)
      File.mkdir_p!(dir)
      for {k, v} <- props, do: File.write!(Path.join(dir, k), "#{v}\n")
    end

    root
  end

  defp mac(status, extra) do
    supplies([
      {"macsmc-ac", %{"type" => "Mains", "online" => if(status == "Discharging", do: 0, else: 1)}},
      {"macsmc-battery", Map.merge(%{"type" => "Battery", "present" => 1, "status" => status, "capacity" => 83}, extra)},
      # a Bluetooth keyboard's: not the system's
      {"hid-keyboard-battery", %{"type" => "Battery", "scope" => "Device", "capacity" => 40, "status" => "Discharging"}}
    ])
  end

  test "the battery as the Mac's SMC reports it: charge, state, time left, in words" do
    st = Battery.status(mac("Discharging", %{"time_to_empty_now" => 4 * 3600 + 12 * 60}))
    assert %{name: "macsmc-battery", percent: 83, state: :discharging, seconds: 15_120, ac: false} = st
    assert Battery.text(st) == "83%, discharging, 4:12 left"

    st = Battery.status(mac("Charging", %{"time_to_full_now" => 45 * 60}))
    assert %{state: :charging, ac: true} = st
    assert Battery.text(st) == "83%, charging, full in 0:45"

    assert Battery.text(Battery.status(mac("Full", %{}))) == "83%, full, on the charger"
    assert Battery.text(Battery.status(mac("Not charging", %{}))) == "83%, plugged in, not charging"
  end

  test "without the kernel's estimate: worked out from energy and power, or charge and current" do
    root = supplies([{"BAT0", %{"type" => "Battery", "status" => "Discharging", "energy_now" => 30_000_000, "energy_full" => 60_000_000, "power_now" => 10_000_000}}])
    assert %{percent: 50, seconds: 10_800} = Battery.status(root)

    root = supplies([{"BAT0", %{"type" => "Battery", "status" => "Charging", "capacity" => 20, "charge_now" => 1_000_000, "charge_full" => 5_000_000, "current_now" => -2_000_000}}])
    assert %{percent: 20, seconds: 7200} = Battery.status(root)

    # A desktop, a VM: none (a peripheral's doesn't count).
    assert Battery.status(supplies([{"AC", %{"type" => "Mains", "online" => 1}}])) == nil
    assert Battery.status(supplies([{"mouse", %{"type" => "Battery", "scope" => "Device", "capacity" => 5}}])) == nil
    assert Battery.status(Path.join(tmp_dir("nothing"), "none")) == nil
  end

  test "low battery: a warning at 10%, a critical one at 5%, each once until it's charged" do
    at = fn p, state -> %{percent: p, state: state, seconds: nil} end
    assert {nil, nil} = Battery.warning(at.(50, :discharging), nil)
    assert {{:low, "10%, discharging"}, :low} = Battery.warning(at.(10, :discharging), nil)
    assert {nil, :low} = Battery.warning(at.(9, :discharging), :low)
    assert {{:very_low, _}, :very_low} = Battery.warning(at.(5, :discharging), :low)
    assert {nil, :very_low} = Battery.warning(at.(3, :discharging), :very_low)
    assert {nil, nil} = Battery.warning(at.(6, :charging), :very_low)
    # Straight to 4% (the Mac was asleep, say): the critical one.
    assert {{:very_low, _}, :very_low} = Battery.warning(at.(4, :discharging), nil)
  end

  test "the power key and the lid: input devices found by what they report, not by name" do
    sys = tmp_dir("input")

    dev = fn ev, name, key, sw ->
      d = Path.join([sys, ev, "device"])
      File.mkdir_p!(Path.join(d, "capabilities"))
      File.write!(Path.join(d, "name"), name <> "\n")
      File.write!(Path.join(d, "capabilities/key"), key <> "\n")
      if sw, do: File.write!(Path.join(d, "capabilities/sw"), sw <> "\n")
    end

    # KEY_POWER (116): bit 52 of the second 64-bit word; SW_LID: bit 0.
    dev.("event0", "Power Button", "10000000000000 0", nil)
    dev.("event1", "Apple SMC power/lid events", "10000000000000 0", "1")
    # a USB keyboard with a power key among its letters (KEY_A is 30)
    dev.("event2", "USB Keyboard", "10000000000000 40000000", nil)
    dev.("event3", "Mouse", "0", nil)

    assert Power.devices(sys) == [{"/dev/input/event0", [:power_key]}, {"/dev/input/event1", [:power_key, :lid]}]
    assert MapSet.equal?(Power.bits("10000000000000 0"), MapSet.new([116]))
    assert Power.event(1, 116, 1) == :power_key
    assert Power.event(1, 116, 0) == nil
    assert Power.event(5, 0, 1) == {:lid, :closed}
    assert Power.event(5, 0, 0) == {:lid, :open}
  end

  test "closing the lid turns the backlight off, opening it on again as it was" do
    sys = tmp_dir("backlight")
    panel = Path.join(sys, "apple-panel-bl")
    File.mkdir_p!(panel)
    File.write!(Path.join(panel, "brightness"), "300\n")
    File.write!(Path.join(panel, "bl_power"), "0\n")
    # one without bl_power (a directory there, so it can't be written): its brightness goes to 0
    other = Path.join(sys, "other")
    File.mkdir_p!(Path.join(other, "bl_power"))
    File.write!(Path.join(other, "brightness"), "70\n")

    assert Power.lid(:closed, "display-off", sys) == :ok
    assert File.read!(Path.join(panel, "bl_power")) == "4"
    assert File.read!(Path.join(other, "brightness")) == "0"

    assert Power.lid(:open, "display-off", sys) == :ok
    assert File.read!(Path.join(panel, "bl_power")) == "0"
    assert File.read!(Path.join(panel, "brightness")) == "300"
    assert File.read!(Path.join(other, "brightness")) == "70"

    # "nothing": nothing changes
    assert Power.lid(:closed, "nothing", sys) == :ok
    assert File.read!(Path.join(panel, "bl_power")) == "0"
  end

  test "what the lid does: a setting, display-off unless changed" do
    path = Path.join(tmp_dir("powerconf"), "power")
    # (the machine's default: suspend on a Mac that can sleep)
    default = Power.default_lid_action()
    assert Power.lid_action(path) == default
    assert Power.set_lid_action("poweroff", path) == :ok
    assert Power.lid_action(path) == "poweroff"
    assert {:error, "unknown action" <> _} = Power.set_lid_action("hibernate", path)
    assert Power.lid_action(path) == "poweroff"
    File.write!(path, "lid sideways\n")
    assert Power.lid_action(path) == default
  end

  test "battery and power, the commands" do
    old = Application.get_env(:lepton, :power_supply)
    Application.put_env(:lepton, :power_supply, mac("Discharging", %{"time_to_empty_now" => 7200}))

    try do
      assert {"Battery: 83%, discharging, 2:00 left\n", 0} = sh("battery")
      assert {"83%\n", 0} = sh("battery -s")
      assert {_, 2} = sh("battery --what", stderr: StringIO.open("") |> elem(1))
      {out, 0} = sh("power")
      assert out =~ "Battery:    83%, discharging, 2:00 left"
      assert out =~ "Power key:  powers off cleanly"
      assert out =~ ~r/Lid closed: .+ \(power lid (display-off|suspend|poweroff|nothing)\)/
      assert {_, 2} = sh("power lid sideways", stderr: StringIO.open("") |> elem(1))

      Application.put_env(:lepton, :power_supply, Path.join(tmp_dir("nothing"), "none"))
      assert {"", 1} = sh("battery", stderr: StringIO.open("") |> elem(1))
      assert sh("power") |> elem(0) =~ "Battery:    none"
    after
      if old, do: Application.put_env(:lepton, :power_supply, old), else: Application.delete_env(:lepton, :power_supply)
    end
  end
  test "sleep: suspend-to-idle where the kernel offers it; one at a time; the lid's default on a Mac" do
    sys = tmp_dir("sys_power")
    File.write!(Path.join(sys, "state"), "freeze mem disk\n")
    File.write!(Path.join(sys, "mem_sleep"), "[s2idle]\n")
    assert Power.sleep_state(sys) == "mem"
    assert Power.can_suspend?(sys)

    # Where the kernel would sleep, the stand-in sees the state written, and a second sleep is refused meanwhile.
    me = self()

    wake = fn state ->
      send(me, {:slept, state, Power.suspend("again", sys, fn _ -> :ok end)})
      :ok
    end

    assert Power.suspend("test", sys, wake) == :ok
    assert_received {:slept, "mem", {:error, :already}}
    assert File.read!(Path.join(sys, "mem_sleep")) == "s2idle"
    # (and again, now that it's awake)
    assert Power.suspend("test", sys, fn _ -> :ok end) == :ok

    only_freeze = tmp_dir("sys_power2")
    File.write!(Path.join(only_freeze, "state"), "freeze\n")
    assert Power.sleep_state(only_freeze) == "freeze"
    none = tmp_dir("sys_power3")
    File.write!(Path.join(none, "state"), "disk\n")
    refute Power.can_suspend?(none)
    assert {:error, "this kernel can't sleep" <> _} = Power.suspend("test", none, fn _ -> :ok end)

    # The lid: suspend is a choice; the default is the Mac's (not this machine's).
    path = Path.join(tmp_dir("powerconf2"), "power")
    assert Power.lid_action(path, "suspend") == "suspend"
    assert Power.set_lid_action("suspend", path) == :ok
    assert Power.lid_action(path, "display-off") == "suspend"
    assert Power.default_lid_action() == if(Lepton.Asahi.mac?() and Power.can_suspend?(), do: "suspend", else: "display-off")
    assert "suspend" in Power.actions()
  end
end
