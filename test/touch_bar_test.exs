defmodule Lepton.TouchBarTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.{Brightness, Kmod, TouchBar}
  alias Lepton.Photon.{Canvas, Render}

  # /sys/class/backlight: a directory per backlight; `device/driver` a link.
  defp backlights(entries) do
    root = tmp_dir("backlight")

    for {name, now, max, driver} <- entries do
      dir = Path.join(root, name)
      File.mkdir_p!(Path.join(dir, "device"))
      File.write!(Path.join(dir, "brightness"), "#{now}\n")
      File.write!(Path.join(dir, "max_brightness"), "#{max}\n")

      if driver do
        File.mkdir_p!(Path.join(root, "drivers/#{driver}"))
        File.ln_s!(Path.join(root, "drivers/#{driver}"), Path.join(dir, "device/driver"))
      end
    end

    root
  end

  test "the screen's brightness: its backlight as a percentage, never the Touch Bar's" do
    sys = backlights([{"apple-panel-bl", 400, 509, nil}, {"228600000.dsi.0", 255, 255, "panel-summit"}])

    assert Brightness.backlights(sys) == [Path.join(sys, "apple-panel-bl")]
    assert Brightness.touch_bar(sys) == Path.join(sys, "228600000.dsi.0")
    assert Brightness.status(sys) == {:ok, %{percent: 79, name: "apple-panel-bl"}}

    assert {:ok, %{percent: 50}} = Brightness.set(50, sys)
    assert File.read!(Path.join(sys, "apple-panel-bl/brightness")) == "255"
    assert {:ok, %{percent: 55}} = Brightness.change(5, sys)
    assert {:ok, %{percent: 100}} = Brightness.set(140, sys)
    # (the Touch Bar's own is left as it was)
    assert File.read!(Path.join(sys, "228600000.dsi.0/brightness")) == "255\n"

    # Dimming stops at 1%: the screen isn't turned off that way; 0 does.
    Brightness.set(3, sys)
    assert {:ok, %{percent: 1}} = Brightness.change(-5, sys)
    assert {:ok, %{percent: 1}} = Brightness.change(-5, sys)
    assert {:ok, %{percent: 0}} = Brightness.set(0, sys)
    assert File.read!(Path.join(sys, "apple-panel-bl/brightness")) == "0"

    # A VM's display: no backlight.
    assert {:error, "no backlight" <> _} = Brightness.status(tmp_dir("nobacklight"))
    assert {:error, _} = Brightness.change(5, tmp_dir("nobacklight"))
  end

  test "the brightness command" do
    assert {"", 2} = sh("brightness bright")
    assert {"", 2} = sh("brightness 101")
    assert {"", 2} = sh("brightness 1 2")

    case sh("brightness") do
      {out, 0} -> assert out =~ ~r/^Brightness: \d+% \(.+\)\n$/
      {"", 1} -> assert {:error, _} = Brightness.status()
    end
  end

  test "only a Mac with a Touch Bar has one: its device tree says so" do
    dt = tmp_dir("dt")
    File.mkdir_p!(Path.join(dt, "soc/spi@235104000/flash@0"))
    File.write!(Path.join(dt, "soc/spi@235104000/flash@0/compatible"), "jedec,spi-nor\0")
    refute TouchBar.present?(dt)

    File.mkdir_p!(Path.join(dt, "soc/dsi@228600000/panel@0"))
    File.write!(Path.join(dt, "soc/dsi@228600000/panel@0/compatible"), "apple,j293-summit\0apple,summit\0")
    assert TouchBar.present?(dt)

    dt = tmp_dir("dt2")
    File.mkdir_p!(Path.join(dt, "soc/spi@235100000/touchbar@0"))
    File.write!(Path.join(dt, "soc/spi@235100000/touchbar@0/compatible"), "apple,j293-touchbar\0")
    assert TouchBar.present?(dt)
    refute TouchBar.present?(tmp_dir("nodt"))
  end

  test "the Touch Bar's display (adpdrm's card) and touchscreen (apple-z2's) are found by their drivers" do
    sys = tmp_dir("tbsys")

    for {card, driver} <- [{"card0", "apple-drm"}, {"card1", "asahi"}, {"card2", "adp"}] do
      File.mkdir_p!(Path.join([sys, "drm", card, "device"]))
      File.mkdir_p!(Path.join([sys, "drivers", driver]))
      File.ln_s!(Path.join([sys, "drivers", driver]), Path.join([sys, "drm", card, "device/driver"]))
    end

    File.mkdir_p!(Path.join([sys, "drm", "card2-DSI-1"]))
    assert TouchBar.card(Path.join(sys, "drm")) == "/dev/dri/card2"
    assert TouchBar.card(tmp_dir("nodrm")) == nil

    for {ev, name} <- [{"event2", "Apple SPI Keyboard"}, {"event3", "Apple SPI Trackpad"}, {"event5", "MacBookPro17,1 Touch Bar"}] do
      File.mkdir_p!(Path.join([sys, "input", ev, "device"]))
      File.write!(Path.join([sys, "input", ev, "device/name"]), name <> "\n")
    end

    assert TouchBar.input(Path.join(sys, "input")) == "/dev/input/event5"
    refute TouchBar.input?(Path.join(sys, "input/event3/device"))
    assert TouchBar.input(tmp_dir("noinput")) == nil
  end

  test "the strip: brightness on the left, volume on the right, fn between them, none overlapping" do
    items = TouchBar.layout(2008)
    assert Enum.map(items, & &1.id) == [:brightness_down, :brightness, :brightness_up, :fn, :mute, :volume_down, :volume, :volume_up]
    assert hd(items).x >= 0
    last = List.last(items)
    assert last.x + last.w <= 2008

    for [a, b] <- Enum.chunk_every(items, 2, 1, :discard), do: assert(a.x + a.w <= b.x)

    assert TouchBar.hit(items, 20).id == :brightness_down
    assert TouchBar.hit(items, 2000) == nil
    assert TouchBar.hit(items, 700) == nil
    assert TouchBar.hit(items, 940).id == :fn
    assert TouchBar.hit(items, last.x + 1).id == :volume_up

    # A slider: its level where the finger is, 0 to 100 (beyond the ends too).
    slider = Enum.find(items, &(&1.id == :volume))
    assert TouchBar.level(slider, slider.x) == 0
    assert TouchBar.level(slider, slider.x + slider.w - 1) == 100
    assert TouchBar.level(slider, slider.x + div(slider.w, 2)) == 50
  end

  test "the function keys: close, Esc and F1 to F12, across the strip" do
    items = TouchBar.layout(2008, :keys)
    assert Enum.map(items, & &1.id) == [:close, :esc | Enum.map(1..12, &:"f#{&1}")]
    assert hd(items).x >= 0
    last = List.last(items)
    assert last.x + last.w <= 2008
    assert last.x + last.w > 1960
    for [a, b] <- Enum.chunk_every(items, 2, 1, :discard), do: assert(a.x + a.w <= b.x)
    for item <- tl(items), do: assert(item.kind == :key and item.w >= 100)

    assert TouchBar.hit(items, 20).id == :close
    assert TouchBar.hit(items, last.x + 5).key == :f12
    assert Map.keys(Lepton.TouchBar.Keys.codes()) |> Enum.sort() == Enum.sort(Enum.map(tl(items), & &1.key))
    assert Lepton.TouchBar.Keys.codes()[:f1] == 59 and Lepton.TouchBar.Keys.codes()[:f12] == 88

    # Drawn: a label on each key (white on the key's face), the pressed one lighter.
    c = TouchBar.draw(2008, 60, %{brightness: 80, volume: 40, muted: false, pressed: :f5, mode: :keys})
    rows = Canvas.rows(c)
    white = Render.rgb("#ffffff")
    f5 = Enum.find(items, &(&1.id == :f5))
    f6 = Enum.find(items, &(&1.id == :f6))
    assert Enum.at(rows, 5) |> binary_part((f5.x + 15) * 4, 4) == Render.rgb("#636366")
    assert Enum.at(rows, 5) |> binary_part((f6.x + 15) * 4, 4) == Render.rgb("#2c2c2e")
    for item <- items, do: assert(Enum.any?(15..45, fn y -> Enum.at(rows, y) |> binary_part(item.x * 4, item.w * 4) |> :binary.match(white) != :nomatch end))
    assert c != TouchBar.draw(2008, 60, %{brightness: 80, volume: 40, muted: false, pressed: nil})
  end

  test "the function keys' keyboard: uinput's setup, and a key's events" do
    setup = Lepton.TouchBar.Keys.setup()
    assert byte_size(setup) == 92
    assert binary_part(setup, 8, byte_size(Lepton.TouchBar.Keys.name())) == Lepton.TouchBar.Keys.name()
    # EV_KEY F1 pressed, then SYN_REPORT: two 24-byte input_events.
    assert <<_::binary-size(16), 1::native-16, 59::native-16, 1::native-signed-32, _::binary-size(16), 0::native-16, 0::native-16, 0::native-32>> =
             Lepton.TouchBar.Keys.events(59, true)
    assert <<_::binary-size(16), 1::native-16, 88::native-16, 0::native-signed-32, _::binary>> = Lepton.TouchBar.Keys.events(88, false)
    assert Lepton.TouchBar.Keys.key(nil, :f3, true) == :ok

    # Only a device: a plain file at the path isn't one (nor is one made).
    plain = Path.join(tmp_dir("uinput"), "uinput")
    File.write!(plain, "")
    assert Lepton.TouchBar.Keys.open(plain) == {:error, {:not_a_device, plain}}
  end

  @tag :native
  test "the function keys type: a keyboard of their own, which Photon takes, and what it reads" do
    {:ok, dev} = Lepton.TouchBar.Keys.open()

    try do
      path =
        Enum.find_value(1..40, fn _ ->
          Enum.find_value(Lepton.Photon.Input.all(), &(&1.name == Lepton.TouchBar.Keys.name() && &1.path)) || (Process.sleep(50) && nil)
        end)

      assert path, "no input device named #{Lepton.TouchBar.Keys.name()}"
      assert {path, :keyboard} in Lepton.Photon.Input.devices()
      refute TouchBar.input?(Path.join(["/sys/class/input", Path.basename(path), "device"]))

      {:ok, f} = :file.open(String.to_charlist(path), [:read, :raw, :binary])
      :ok = Lepton.TouchBar.Keys.key(dev, :f5, true)
      :ok = Lepton.TouchBar.Keys.key(dev, :f5, false)

      events =
        for _ <- 1..4 do
          {:ok, <<_::binary-size(16), type::native-16, code::native-16, value::native-signed-32>>} = :file.read(f, 24)
          {type, code, value}
        end

      :file.close(f)
      assert events == [{1, 63, 1}, {0, 0, 0}, {1, 63, 0}, {0, 0, 0}]
    after
      Lepton.TouchBar.Keys.close(dev)
    end
  end

  test "drawing the strip, and turning it for the panel (60 wide, 2008 tall)" do
    c = TouchBar.draw(2008, 60, %{brightness: 80, volume: 40, muted: false, pressed: :mute})
    assert {c.w, c.h} == {2008, 60}
    black = Render.rgb("#000000")
    rows = Canvas.rows(c)
    # Something is drawn on each control, nothing between the groups.
    assert Enum.at(rows, 30) |> binary_part(1000 * 4, 4) == black
    assert Enum.at(rows, 30) |> binary_part(76 * 4, 4) != black
    # The pressed control is lighter than the others.
    mute = Enum.find(TouchBar.layout(2008), &(&1.id == :mute))
    assert Enum.at(rows, 5) |> binary_part((mute.x + 15) * 4, 4) == Render.rgb("#636366")
    assert Enum.at(rows, 5) |> binary_part(30 * 4, 4) == Render.rgb("#2c2c2e")
    # Muted: the volume in red; no backlight: no brightness level.
    muted = TouchBar.draw(2008, 60, %{brightness: nil, volume: 40, muted: true, pressed: nil})
    assert muted != c

    # A quarter turn: the strip's left end at the panel's top, its top edge on the right.
    small = Canvas.new(3, 2, black) |> Canvas.put(0, 0, Render.rgb("#ff0000")) |> Canvas.put(2, 1, Render.rgb("#00ff00"))
    turned = TouchBar.panel_rows(small, 2, 3)
    assert length(turned) == 3
    assert {0, 0, <<_::binary-size(4), red::binary-size(4)>>} = Enum.at(turned, 0)
    assert red == Render.rgb("#ff0000")
    assert {0, 2, <<green::binary-size(4), _::binary-size(4)>>} = Enum.at(turned, 2)
    assert green == Render.rgb("#00ff00")
    # A landscape panel takes the rows as drawn.
    assert TouchBar.panel_rows(small, 3, 2) == [{0, 0, Enum.at(Canvas.rows(small), 0)}, {0, 1, Enum.at(Canvas.rows(small), 1)}]
  end

  test "touches: a finger down, moving, up (single-touch emulation, else multitouch)" do
    events = fn evs ->
      Enum.reduce(evs, {[], TouchBar.touch_state()}, fn {t, c, v}, {out, st} ->
        {e, st} = TouchBar.decode(t, c, v, st)
        {out ++ e, st}
      end)
      |> elem(0)
    end

    # EV_KEY BTN_TOUCH, EV_ABS ABS_X, EV_SYN SYN_REPORT
    assert events.([{1, 330, 1}, {3, 0, 500}, {0, 0, 0}, {3, 0, 600}, {0, 0, 0}, {0, 0, 0}, {1, 330, 0}, {0, 0, 0}]) ==
             [{:down, 500}, {:move, 600}, :up]

    # Only multitouch (ABS_MT_TRACKING_ID, ABS_MT_POSITION_X).
    assert events.([{3, 0x39, 7}, {3, 0x35, 100}, {0, 0, 0}, {3, 0x39, -1}, {0, 0, 0}]) == [{:down, 100}, :up]

    # Raw positions in pixels along the strip.
    assert TouchBar.scale(0, {0, 23045}, 2008) == 0
    assert TouchBar.scale(23045, {0, 23045}, 2008) == 2008
    assert TouchBar.scale(11522, {0, 23045}, 2008) == 1004
  end

  test "drivers for MIPI DSI and SPMI devices, whose modalias is only in their uevent (the Touch Bar's panel, a Mac's PMIC)" do
    sys = tmp_dir("bus")
    panel = Path.join(sys, "mipi-dsi/devices/228600000.dsi.0")
    File.mkdir_p!(panel)
    File.write!(Path.join(panel, "uevent"), "OF_NAME=panel\nMODALIAS=of:NpanelT(null)Capple,j293-summitCapple,summit\n")
    spi = Path.join(sys, "spi/devices/spi0.0")
    File.mkdir_p!(spi)
    File.write!(Path.join(spi, "modalias"), "spi:j293-touchbar\n")
    File.write!(Path.join(spi, "uevent"), "MODALIAS=spi:ignored\n")

    # A Mac's PMIC, on the SPMI bus: its nvmem cells, which the SMC's
    # reboot driver waits for (without them, reboot had no Mac handler).
    pmic = Path.join(sys, "spmi/devices/0-0f")
    File.mkdir_p!(pmic)
    File.write!(Path.join(pmic, "uevent"), "MODALIAS=of:NpmicT(null)Capple,sera-pmicCapple,spmi-nvmem\n")

    aliases = Kmod.device_aliases(sys)
    assert Enum.sort(aliases) == ["of:NpanelT(null)Capple,j293-summitCapple,summit", "of:NpmicT(null)Capple,sera-pmicCapple,spmi-nvmem", "spi:j293-touchbar"]
    table = Kmod.parse_aliases("alias of:N*T*Capple,summit panel_summit\nalias of:N*T*Capple,summitC* panel_summit\nalias of:N*T*Capple,spmi-nvmem apple_nvmem_spmi\nalias of:N*T*Capple,spmi-nvmemC* apple_nvmem_spmi\n")
    assert Kmod.modules_for("of:NpanelT(null)Capple,j293-summitCapple,summit", table) == ["panel_summit"]
    assert Kmod.modules_for("of:NpmicT(null)Capple,sera-pmicCapple,spmi-nvmem", table) == ["apple_nvmem_spmi"]
  end

  test "auxiliary devices: the proxy for a GPIO the speaker amplifiers share (Linux 7.x), without which they never start" do
    sys = tmp_dir("auxbus")
    proxy = Path.join(sys, "auxiliary/devices/gpiolib_shared.proxy.0")
    File.mkdir_p!(proxy)
    File.write!(Path.join(proxy, "uevent"), "MODALIAS=auxiliary:gpiolib_shared.proxy\n")

    assert Kmod.device_aliases(sys) == ["auxiliary:gpiolib_shared.proxy"]
    table = Kmod.parse_aliases("alias auxiliary:gpiolib_shared.proxy gpio_shared_proxy\nalias auxiliary:reset.gpio reset_gpio\n")
    assert Kmod.modules_for("auxiliary:gpiolib_shared.proxy", table) == ["gpio_shared_proxy"]
  end
end
