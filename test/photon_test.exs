defmodule Lepton.PhotonTest do
  use ExUnit.Case
  import Lepton.TestHelpers
  import Bitwise

  alias Lepton.Photon
  alias Lepton.Photon.{Input, Output, Render, Screen}
  alias Lepton.Wayland.{Client, Font, Keymap, Wire}

  # Unix socket paths are short: keep the runtime directory in /tmp.
  defp runtime_dir do
    dir = "/tmp/lph-#{System.unique_integer([:positive])}"
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf(dir) end)
    dir
  end

  defp start_photon(opts \\ []) do
    dir = runtime_dir()
    {{w, h}, opts} = Keyword.pop(opts, :size, {640, 400})
    out = Output.file(Path.join(dir, "fb"), w, h)
    {:ok, ph} = Photon.start([output: out, socket: Path.join(dir, "wayland-0")] ++ opts)
    on_exit(fn -> if Process.alive?(ph), do: Photon.stop(ph) end)
    env = %{"XDG_RUNTIME_DIR" => dir, "WAYLAND_DISPLAY" => "wayland-0", "HOME" => tmp_dir("phhome"), "PATH" => "/bin", "NO_COLOR" => "1"}
    {ph, out, env}
  end

  # Events that arrive within `ms`.
  defp events(c, ms \\ 300) do
    sock = c.sock

    receive do
      {:wl_data, ^sock, data, fds} ->
        {evs, c} = Client.handle_data(c, data, fds)
        {more, c} = events(c, ms)
        {evs ++ more, c}
    after
      ms -> {[], c}
    end
  end

  # Events until `done?` holds for them (or 3 seconds pass).
  defp events_until(c, done?, acc \\ [], deadline \\ nil) do
    deadline = deadline || System.monotonic_time(:millisecond) + 3000
    {evs, c} = events(c, 50)
    acc = acc ++ evs

    if done?.(acc) or System.monotonic_time(:millisecond) > deadline,
      do: {acc, c},
      else: events_until(c, done?, acc, deadline)
  end

  defp names(evs), do: Enum.map(evs, fn {_, iface, name, _} -> {iface, name} end)

  # A client with a mapped xdg_toplevel showing a w x h buffer of `pixel`.
  defp window(env, w, h, pixel, shm_iface \\ "wl_shm", app_id \\ nil) do
    {:ok, c} = Client.connect(Lepton.Wayland.Conn.socket_path(env))
    {c, _globals} = Client.registry(c)
    {c, comp} = Client.bind(c, "wl_compositor", 4)
    {c, shm} = Client.bind(c, shm_iface, 1)
    {c, wm} = Client.bind(c, "xdg_wm_base", 1)
    {c, seat} = Client.bind(c, "wl_seat", 5)
    {c, surf} = Client.create(c, comp, :create_surface, "wl_surface")
    {c, xdg} = Client.create(c, wm, :get_xdg_surface, "xdg_surface", [:new, surf])
    {c, top} = Client.create(c, xdg, :get_toplevel, "xdg_toplevel")
    c = Client.request(c, top, :set_title, ["test window"])
    c = if app_id, do: Client.request(c, top, :set_app_id, [app_id]), else: c
    c = Client.request(c, surf, :commit, [])
    # (until the surface's configure arrives: slow where the CPU is emulated and busy)
    {evs, c} = events_until(c, fn evs -> Enum.any?(evs, &match?({_, "xdg_surface", :configure, _}, &1)) end)
    assert {_, "xdg_toplevel", :configure, [0, 0, states]} = Enum.find(evs, &match?({_, "xdg_toplevel", :configure, _}, &1))
    assert states == <<4::native-32>>, "the first window is activated"
    {_, _, :configure, [serial]} = Enum.find(evs, &match?({_, "xdg_surface", :configure, _}, &1))
    c = Client.request(c, xdg, :ack_configure, [serial])

    {c, pool, file} = Client.shm_pool(c, shm, w * h * 4, env["XDG_RUNTIME_DIR"])
    :ok = :file.pwrite(file, 0, :binary.copy(pixel, w * h))
    {c, buf} = Client.create(c, pool, :create_buffer, "wl_buffer", [:new, 0, w, h, w * 4, 1])
    c = c |> Client.request(surf, :attach, [buf, 0, 0]) |> Client.request(surf, :damage_buffer, [0, 0, w, h])
    {c, cb} = Client.create(c, surf, :frame, "wl_callback")
    c = Client.request(c, surf, :commit, [])
    {evs, c} = events_until(c, fn evs -> Enum.any?(evs, &match?({^cb, "wl_callback", :done, _}, &1)) end)
    assert {buf, "wl_buffer", :release, []} in evs
    assert Enum.any?(evs, &match?({^cb, "wl_callback", :done, _}, &1))
    %{c: c, seat: seat, surface: surf, top: top, xdg: xdg, buffer: buf, file: file, pool: pool, w: w, h: h, events: evs}
  end

  defp eventually(fun, tries \\ 50) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(100); eventually(fun, tries - 1)
    end
  end

  defp pixel_at(out, x, y), do: Output.read(out, x, y, 1, 1)

  test "the wire format: every argument type, both ways" do
    types = [:int, :uint, :fixed, :string, :string, {:object, "x"}, {:new_id, "y"}, :array, :fd, {:new_id, nil}]
    args = [-5, 7, -1.5, "héllo", nil, nil, 9, <<1, 2, 3>>, 42, {"wl_seat", 5, 12}]
    {data, fds} = Wire.encode(3, 2, types, args)
    bin = IO.iodata_to_binary(data)
    assert rem(byte_size(bin), 4) == 0 and fds == [42]
    assert {[{3, 2, payload}], ""} = Wire.split(bin <> <<1, 2>>) |> then(fn {m, r} -> {m, if(r == <<1, 2>>, do: "", else: r)} end)
    assert {^args, []} = Wire.decode(types, payload, [42])
    assert_raise ArgumentError, fn -> Wire.decode([:string], <<9::native-32, "ab">>, []) end
    assert_raise ArgumentError, fn -> Wire.decode([:fd], <<>>, []) end

    # The header's second word is size << 16 | opcode, as libwayland writes it:
    # wl_display.get_registry(new id 2), little-endian.
    assert IO.iodata_to_binary(elem(Wire.encode(1, 1, [{:new_id, "wl_registry"}], [2]), 0)) == <<1, 0, 0, 0, 1, 0, 12, 0, 2, 0, 0, 0>>
    assert {[{1, 1, <<2, 0, 0, 0>>}], ""} = Wire.split(<<1, 0, 0, 0, 1, 0, 12, 0, 2, 0, 0, 0>>)
  end

  test "the US keymap: keys for clients, and the XKB keymap sent to them" do
    assert Keymap.key_name(30, 0) == "a"
    assert Keymap.key_name(30, Keymap.shift()) == "A"
    assert Keymap.key_name(30, Keymap.caps()) == "A"
    assert Keymap.key_name(30, Keymap.ctrl()) == "C-a"
    assert Keymap.key_name(45, Keymap.alt()) == "M-x"
    assert Keymap.key_name(2, Keymap.shift()) == "!"
    assert Keymap.key_name(28, 0) == "RET"
    assert Keymap.key_name(57, 0) == "SPC"
    assert Keymap.key_name(103, 0) == "<up>"
    assert Keymap.key_name(42, Keymap.shift()) == nil
    xkb = Keymap.xkb()
    assert xkb =~ "<K30> = 38;"
    assert xkb =~ ~s(key <K30> { type = "ALPHABETIC", [ a, A ] };)
    assert xkb =~ ~s(key <K2> { type = "TWO_LEVEL", [ 1, exclam ] };)
    assert xkb =~ "modifier_map Control { <K29>, <K97> };"
  end

  test "evdev: events, motion gathered per frame, capability bitmaps" do
    assert {[{:key, 30, true}], %{}} = Input.decode(1, 30, 1, :keyboard, %{})
    assert {[], %{}} = Input.decode(1, 30, 2, :keyboard, %{})
    assert {[{:button, 0x110, false}], %{}} = Input.decode(1, 0x110, 0, :mouse, %{})
    {[], acc} = Input.decode(2, 0, 5, :mouse, %{})
    {[], acc} = Input.decode(2, 1, -3, :mouse, acc)
    {[], acc} = Input.decode(2, 8, -1, :mouse, acc)
    assert {[{:motion, 5, -3}, {:wheel, 1}], %{}} = Input.decode(0, 0, 0, :mouse, acc)
    {[], acc} = Input.decode(3, 0, 32767, :tablet, %{})
    assert {[{:abs, 1.0, nil}], %{}} = Input.decode(0, 0, 0, :tablet, acc)
    # A drawing tablet's own range; its pen's buttons aren't keys.
    pen = %{kind: :tablet, index: 0, x: {0, 1000}, y: {-50, 50}, res: {0, 0}}
    {[], acc} = Input.decode(3, 0, 250, pen, %{})
    {[], acc} = Input.decode(3, 1, 0, pen, acc)
    assert {[], ^acc} = Input.decode(1, 0x14A, 1, pen, acc)
    assert {[{:abs, 0.25, 0.5}], %{}} = Input.decode(0, 0, 0, pen, acc)
    # A horizontal wheel.
    {[], acc} = Input.decode(2, 6, -2, :mouse, %{})
    assert {[{:hwheel, -2}], %{}} = Input.decode(0, 0, 0, :mouse, acc)

    # A touchpad moves the pointer by the finger's movement (10 units per
    # mm here: 6 pixels per mm), and not when a finger lands.
    pad = %{kind: :touchpad, index: 0, x: {0, 1000}, y: {0, 700}, res: {10, 10}}
    feed = fn events, acc ->
      Enum.reduce(events, {[], acc}, fn {t, c, v}, {out, acc} ->
        {evs, acc} = Input.decode(t, c, v, pad, acc)
        {out ++ evs, acc}
      end)
    end

    {[], acc} = feed.([{1, 0x14A, 1}, {3, 0, 100}, {3, 1, 100}, {0, 0, 0}], %{})
    {moved, acc} = feed.([{3, 0, 150}, {3, 1, 80}, {0, 0, 0}], acc)
    assert [{:motion, dx, dy}] = moved
    assert_in_delta dx, 30.0, 0.001
    assert_in_delta dy, -12.0, 0.001
    {[], acc} = feed.([{1, 0x14A, 0}, {0, 0, 0}, {1, 0x14A, 1}, {3, 0, 900}, {0, 0, 0}], acc)
    assert {[{:button, 0x110, true}], _} = feed.([{1, 0x110, 1}, {0, 0, 0}], acc)

    # A report with only X (evdev sends the axes that changed: a finger
    # landing on a Mac's trackpad), then Y: no crash; it moves on X alone
    # until there is a Y to move from.
    {[], acc} = feed.([{1, 0x14A, 1}, {3, 0, 100}, {0, 0, 0}], %{})
    {moved, acc} = feed.([{3, 0, 150}, {3, 1, -5146}, {0, 0, 0}], acc)
    assert [{:motion, dx, +0.0}] = moved
    assert_in_delta dx, 30.0, 0.001
    {moved, _} = feed.([{3, 1, -5136}, {0, 0, 0}], acc)
    assert [{:motion, +0.0, dy}] = moved
    assert_in_delta dy, 6.0, 0.001

    assert Input.bitmap("120013") == 0x120013
    assert Input.bitmap("1 0") == Bitwise.bsl(1, 64)
  end

  test "touchpad gestures: tap to click (two fingers: right, three: middle), two-finger scrolling and right click" do
    pad = %{kind: :touchpad, index: 0, x: {0, 1000}, y: {0, 700}, res: {10, 10}}
    # Events with their times (ms), as the reader gives them.
    feed = fn events, acc ->
      Enum.reduce(events, {[], acc}, fn {ms, t, c, v}, {out, acc} ->
        {evs, acc} = Input.decode(t, c, v, pad, Map.put(acc, :time, ms))
        {out ++ evs, acc}
      end)
    end

    click = fn b -> [{:button, b, true}, {:button, b, false}] end
    down = fn ms, tool, x, y -> [{ms, 1, 0x14A, 1}, {ms, 1, tool, 1}, {ms, 3, 0, x}, {ms, 3, 1, y}, {ms, 0, 0, 0}] end
    up = fn ms, tool -> [{ms, 1, 0x14A, 0}, {ms, 1, tool, 0}, {ms, 0, 0, 0}] end

    # One finger, down and up quickly: a left click.
    {[], acc} = feed.(down.(1000, 0x145, 100, 100), %{})
    {taps, acc} = feed.(up.(1080, 0x145), acc)
    assert taps == click.(0x110)
    # Too slow, or moved: not a tap.
    {[], acc} = feed.(down.(2000, 0x145, 100, 100), acc)
    assert {[], acc} = feed.(up.(2500, 0x145), acc)
    {[], acc} = feed.(down.(3000, 0x145, 100, 100), acc)
    {[{:motion, _, _}], acc} = feed.([{3050, 3, 0, 300}, {3050, 0, 0, 0}], acc)
    assert {[], acc} = feed.(up.(3100, 0x145), acc)

    # A tapping finger wobbles: the pointer stays put (nothing to slip off
    # the tab's ×) and the tap clicks where it is.
    {[], acc} = feed.(down.(3200, 0x145, 100, 100), acc)
    assert {[], acc} = feed.([{3230, 3, 0, 102}, {3230, 3, 1, 99}, {3230, 0, 0, 0}], acc)
    assert {[], acc} = feed.([{3260, 3, 0, 103}, {3260, 0, 0, 0}], acc)
    {taps, acc} = feed.(up.(3290, 0x145), acc)
    assert taps == click.(0x110)
    # A movement starting slowly loses nothing: what was held comes with
    # the first frame past the tap's limit (here 5 + 26 units: 18.6 px).
    {[], acc} = feed.(down.(3400, 0x145, 100, 100), acc)
    {[], acc} = feed.([{3420, 3, 0, 105}, {3420, 0, 0, 0}], acc)
    {[{:motion, dx, +0.0}], acc} = feed.([{3440, 3, 0, 131}, {3440, 0, 0, 0}], acc)
    assert_in_delta dx, 18.6, 0.001
    {[{:motion, dx, _}], acc} = feed.([{3460, 3, 0, 135}, {3460, 0, 0, 0}], acc)
    assert_in_delta dx, 2.4, 0.001
    assert {[], acc} = feed.(up.(3480, 0x145), acc)
    # Or once the touch is too long to be a tap.
    {[], acc} = feed.(down.(3500, 0x145, 100, 100), acc)
    {[], acc} = feed.([{3550, 3, 0, 105}, {3550, 0, 0, 0}], acc)
    {[{:motion, dx, _}], acc} = feed.([{3750, 3, 0, 106}, {3750, 0, 0, 0}], acc)
    assert_in_delta dx, 3.6, 0.001
    assert {[], acc} = feed.(up.(3800, 0x145), acc)

    # Two fingers: a tap is a right click; three, a middle click.
    {[], acc} = feed.(down.(4000, 0x14D, 100, 100), acc)
    {taps, acc} = feed.(up.(4090, 0x14D), acc)
    assert taps == click.(0x111)
    {[], acc} = feed.(down.(5000, 0x145, 100, 100) ++ [{5020, 1, 0x145, 0}, {5020, 1, 0x14E, 1}, {5020, 0, 0, 0}], acc)
    {taps, acc} = feed.(up.(5100, 0x14E), acc)
    assert taps == click.(0x112)

    # Two fingers moving scroll instead of pointing: down 10 mm (60 px)
    # is two wheel steps (24 px each), the rest kept; sideways, hwheel.
    {[], acc} = feed.(down.(6000, 0x14D, 100, 100), acc)
    assert {[{:wheel, 2}], acc} = feed.([{6100, 3, 1, 200}, {6100, 0, 0, 0}], acc)
    assert {[{:wheel, 1}], acc} = feed.([{6200, 3, 1, 220}, {6200, 0, 0, 0}], acc)
    assert {[{:hwheel, -2}], acc} = feed.([{6300, 3, 0, 20}, {6300, 0, 0, 0}], acc)
    assert {[], acc} = feed.(up.(6400, 0x14D), acc)

    # Pressing the pad with two fingers on it: the right button, released as such.
    {[], acc} = feed.(down.(7000, 0x14D, 100, 100), acc)
    assert {[{:button, 0x111, true}], acc} = feed.([{7100, 1, 0x110, 1}, {7100, 0, 0, 0}], acc)
    assert {[{:button, 0x111, false}], acc} = feed.([{7150, 1, 0x110, 0}, {7150, 0, 0, 0}], acc)
    # (a press is not also a tap)
    assert {[], acc} = feed.(up.(7180, 0x14D), acc)
    # Pressing the pad with one finger, dragging another (to select text):
    # the pointer follows the finger that moves, from the multitouch
    # slots (the pad's single position is the pressing finger's, still);
    # no scrolling. As a Mac's trackpad sends it.
    slot = fn ms, s, id, x, y -> [{ms, 3, 0x2F, s}] ++ if(id, do: [{ms, 3, 0x39, id}], else: []) ++ [{ms, 3, 0x35, x}, {ms, 3, 0x36, y}] end
    {[], acc} = feed.(slot.(9000, 0, 10, 100, 100) ++ down.(9000, 0x145, 100, 100), acc)
    assert {[{:button, 0x110, true}], acc} = feed.([{9100, 1, 0x110, 1}, {9100, 0, 0, 0}], acc)
    # (the second finger lands: no jump)
    assert {[], acc} = feed.(slot.(9200, 1, 11, 500, 300) ++ [{9200, 1, 0x145, 0}, {9200, 1, 0x14D, 1}, {9200, 0, 0, 0}], acc)
    {moved, acc} = feed.([{9250, 3, 0x35, 550}, {9250, 3, 0x36, 280}, {9250, 0, 0, 0}], acc)
    assert [{:motion, dx, dy}] = moved
    assert_in_delta dx, 30.0, 0.001
    assert_in_delta dy, -12.0, 0.001
    # The pressing finger wobbles a little; the dragging one moves the pointer.
    {moved, acc} = feed.([{9300, 3, 0x2F, 0}, {9300, 3, 0x35, 101}, {9300, 3, 0x2F, 1}, {9300, 3, 0x35, 600}, {9300, 0, 0, 0}], acc)
    assert [{:motion, dx, +0.0}] = moved
    assert_in_delta dx, 30.0, 0.001
    assert {[{:button, 0x110, false}], acc} = feed.([{9400, 1, 0x110, 0}, {9400, 0, 0, 0}], acc)
    # Released, two fingers moving scroll again.
    assert {[], acc} = feed.([{9500, 3, 0, 100}, {9500, 3, 1, 100}, {9500, 0, 0, 0}], acc)
    assert {[{:wheel, 2}], acc} = feed.([{9550, 3, 0x35, 600}, {9550, 3, 0x36, 480}, {9550, 3, 1, 200}, {9550, 0, 0, 0}], acc)
    {[], acc} = feed.([{9600, 3, 0x39, -1}, {9600, 3, 0x2F, 0}, {9600, 3, 0x39, -1}] ++ up.(9600, 0x14D), acc)
    assert acc[:mt] == %{}

    # One finger: the left button.
    {[], acc} = feed.(down.(8000, 0x145, 100, 100), acc)
    assert {[{:button, 0x110, true}], acc} = feed.([{8100, 1, 0x110, 1}, {8100, 0, 0, 0}], acc)
    {[{:button, 0x110, false}], acc} = feed.([{8150, 1, 0x110, 0}, {8150, 0, 0, 0}], acc)
    {[], acc} = feed.(up.(8180, 0x145), acc)

    # While typing, a tap is a palm: one starting within half a second of
    # a key press (`:typed`, from the reader), or during which a key is
    # pressed, doesn't click; long enough after, it does.
    typing = fn events, acc, typed -> feed.(events, Map.put(acc, :typed, typed)) end
    {[], acc} = typing.(down.(9000, 0x145, 100, 100), acc, 8700)
    assert {[], acc} = typing.(up.(9080, 0x145), acc, 8700)
    {[], acc} = typing.(down.(10_000, 0x145, 100, 100), acc, 9000)
    assert {[], acc} = typing.(up.(10_080, 0x145), acc, 10_050)
    {[], acc} = typing.(down.(11_000, 0x145, 100, 100), acc, 10_050)
    {taps, _} = typing.(up.(11_080, 0x145), acc, 10_050)
    assert taps == click.(0x110)

    # Typing: a keyboard's key, not a modifier (Ctrl+tap still clicks), a release or a repeat.
    kb = %{kind: :keyboard, index: 0}
    assert Input.typing?(kb, 1, 30, 1)
    refute Input.typing?(kb, 1, 29, 1)
    refute Input.typing?(kb, 1, 30, 2)
    refute Input.typing?(kb, 1, 30, 0)
    refute Input.typing?(pad, 1, 0x110, 1)
  end

  test "touchpad clicks: the pointer still while the pad is pressed and just after, so a double click selects the word" do
    pad = %{kind: :touchpad, index: 0, x: {0, 1000}, y: {0, 700}, res: {10, 10}}
    feed = fn events, acc ->
      Enum.reduce(events, {[], acc}, fn {ms, t, c, v}, {out, acc} ->
        {evs, acc} = Input.decode(t, c, v, pad, Map.put(acc, :time, ms))
        {out ++ evs, acc}
      end)
    end

    at = fn ms, x -> [{ms, 3, 0, x}, {ms, 0, 0, 0}] end
    press = fn ms, v -> [{ms, 1, 0x110, v}, {ms, 0, 0, 0}] end
    # A finger rests on the pad, past a tap's time: it points.
    {[], acc} = feed.([{1000, 1, 0x14A, 1}, {1000, 1, 0x145, 1}] ++ at.(1000, 100), %{})
    {[{:motion, _, _}], acc} = feed.(at.(1300, 101), acc)
    # A double click, the finger rolling 2 mm (12 px) as it presses: no
    # movement between the presses, so the second is a double click on
    # the same word, not a drag selecting a few letters of it.
    assert {[{:button, 0x110, true}], acc} = feed.(press.(1400, 1), acc)
    assert {[], acc} = feed.(at.(1420, 106), acc)
    assert {[], acc} = feed.(at.(1440, 111), acc)
    assert {[{:button, 0x110, false}], acc} = feed.(press.(1480, 0), acc)
    assert {[], acc} = feed.(at.(1520, 108), acc)
    assert {[{:button, 0x110, true}], acc} = feed.(press.(1600, 1), acc)
    assert {[], acc} = feed.(at.(1620, 113), acc)
    assert {[{:button, 0x110, false}], acc} = feed.(press.(1680, 0), acc)
    # Lifted and put down again in between: the same.
    {[], acc} = feed.([{1700, 1, 0x14A, 0}, {1700, 0, 0, 0}, {1750, 1, 0x14A, 1}] ++ at.(1750, 300), acc)
    assert {[], acc} = feed.(at.(1800, 304), acc)
    assert {[{:button, 0x110, true}], acc} = feed.(press.(1820, 1), acc)
    assert {[{:button, 0x110, false}], acc} = feed.(press.(1860, 0), acc)
    # After a double click's time, it points again at once.
    {[{:motion, dx, _}], acc} = feed.(at.(2300, 306), acc)
    assert_in_delta dx, 1.2, 0.001

    # Pressed and dragged (selecting text): held back for 3 mm, then all
    # of it, so nothing is lost; the release doesn't hold the pointer.
    assert {[{:button, 0x110, true}], acc} = feed.(press.(3000, 1), acc)
    assert {[], acc} = feed.(at.(3050, 316), acc)
    {[{:motion, dx, _}], acc} = feed.(at.(3100, 340), acc)
    assert_in_delta dx, 20.4, 0.001
    {[{:motion, _, _}], acc} = feed.(at.(3150, 350), acc)
    assert {[{:button, 0x110, false}], acc} = feed.(press.(3200, 0), acc)
    {[{:motion, dx, _}], _} = feed.(at.(3220, 352), acc)
    assert_in_delta dx, 1.2, 0.001
  end

  test "terminal windows: a drag's selection, by rows as text runs; its text, wide characters once, blanks trimmed" do
    alias Lepton.Photon.Term
    scr = Lepton.Screen.new(3, 12, history_limit: 0) |> Lepton.Screen.feed("hello world\r\n日本 ok\r\nlast")
    # (dragged backwards: the same)
    sel = %{from: {6, 0}, to: {1, 1}, active: false}
    assert Term.selected?(sel, 6, 0) and Term.selected?(sel, 11, 0) and Term.selected?(sel, 0, 1) and Term.selected?(sel, 1, 1)
    refute Term.selected?(sel, 5, 0) or Term.selected?(sel, 2, 1) or Term.selected?(sel, 0, 2)
    refute Term.selected?(nil, 0, 0)
    assert Term.selection_text(scr, sel, 12) == "world\n日"
    assert Term.selection_text(scr, %{from: {0, 0}, to: {11, 2}}, 12) == "hello world\n日本 ok\nlast"
  end

  test "the font: PSF glyphs, text rows, and PNG screenshots" do
    assert Font.bitmap(?A) |> byte_size() == 16
    assert Font.has?(?é) and Font.has?(0x2500)
    [row | _] = rows = Font.text_rows("hi", <<1, 1, 1, 255>>, <<0, 0, 0, 255>>, 40)
    assert length(rows) == 16 and byte_size(row) == 40 * 4
    png = Output.png(:binary.copy(Render.px(255, 0, 0), 4), 2, 2)
    assert <<0x89, "PNG\r\n", 0x1A, "\n", 13::32, "IHDR", 2::32, 2::32, 8, 2, _::binary>> = png
  end

  test "registry, shm buffers and xdg toplevels: a window appears with its pixels" do
    # (without a GPU: with one, as on a Mac, linux-dmabuf is offered too)
    {ph, out, env} = start_photon(gpu: false)
    {:ok, c} = Client.connect(Lepton.Wayland.Conn.socket_path(env))
    {c, globals} = Client.registry(c)
    assert globals |> Map.new(fn {k, {_, v}} -> {k, v} end) == %{"wl_compositor" => 4, "wl_shm" => 1, "wl_seat" => 5, "wl_output" => 2, "xdg_wm_base" => 1, "lepton_shm" => 1, "wl_subcompositor" => 1, "wl_data_device_manager" => 3, "org_kde_kwin_server_decoration_manager" => 1, "zwp_text_input_manager_v3" => 1}
    {c, shm} = Client.bind(c, "wl_shm", 1)
    {c, output} = Client.bind(c, "wl_output", 2)
    {evs, _c} = events(c)
    assert {shm, "wl_shm", :format, [0]} in evs and {shm, "wl_shm", :format, [1]} in evs
    assert {output, "wl_output", :mode, [3, 640, 400, 60_000]} in evs
    assert {output, "wl_output", :done, []} in evs

    red = Render.px(255, 0, 0)
    win = window(env, 50, 20, red)
    assert [%{title: "test window", width: 50, height: 20, focused: true, x: x, y: y}] = Photon.info(ph).windows
    {cx, cy} = Render.content_origin(x, y)
    assert pixel_at(out, cx, cy) == red
    assert pixel_at(out, cx + 49, cy + 19) == red
    assert pixel_at(out, cx + 50, cy + 19) != red

    # Partial update: only the damaged rows are copied.
    green = Render.px(0, 255, 0)
    :ok = :file.pwrite(win.file, 0, :binary.copy(green, 50 * 20))
    c = win.c |> Client.request(win.surface, :attach, [win.buffer, 0, 0]) |> Client.request(win.surface, :damage_buffer, [0, 5, 50, 1]) |> Client.request(win.surface, :commit, [])
    {c, _} = Client.roundtrip(c)
    Photon.sync(ph)
    assert pixel_at(out, cx, cy + 5) == green
    assert pixel_at(out, cx, cy + 6) == red

    # Destroying the toplevel unmaps the window; destroyed IDs come back.
    c = Client.request(c, win.top, :destroy, [])
    {c, _} = Client.roundtrip(c)
    refute Map.has_key?(c.objects, win.top)
    Photon.sync(ph)
    assert Photon.info(ph).windows == []
    assert pixel_at(out, cx, cy) != red
  end

  test "a client's pool cut short draws black, and Photon carries on" do
    {ph, out, env} = start_photon()
    win = window(env, 50, 20, Render.px(255, 0, 0))
    {:ok, 0} = :file.position(win.file, 0)
    :ok = :file.truncate(win.file)
    c = win.c |> Client.request(win.surface, :attach, [win.buffer, 0, 0]) |> Client.request(win.surface, :damage_buffer, [0, 0, 50, 20]) |> Client.request(win.surface, :commit, [])
    {_c, _} = Client.roundtrip(c)
    Photon.sync(ph)
    assert Process.alive?(ph)
    assert [%{x: x, y: y}] = Photon.info(ph).windows
    {cx, cy} = Render.content_origin(x, y)
    assert pixel_at(out, cx, cy) == <<0, 0, 0, 0>>
  end

  test "subsurfaces are drawn over their window, where they are put" do
    {ph, out, env} = start_photon()
    # (the pointer starts at the centre, over the window: move it aside)
    Photon.input(ph, {:abs, 0.0, 0.0})
    win = window(env, 60, 40, Render.px(255, 0, 0))
    {c, comp} = Client.bind(win.c, "wl_compositor", 4)
    {c, subc} = Client.bind(c, "wl_subcompositor", 1)
    {c, shm} = Client.bind(c, "wl_shm", 1)
    {c, child} = Client.create(c, comp, :create_surface, "wl_surface")
    {c, sub} = Client.create(c, subc, :get_subsurface, "wl_subsurface", [:new, child, win.surface])
    c = Client.request(c, sub, :set_position, [10, 5])
    {c, pool, file} = Client.shm_pool(c, shm, 8 * 4 * 4, env["XDG_RUNTIME_DIR"])
    green = Render.px(0, 255, 0)
    :ok = :file.pwrite(file, 0, :binary.copy(green, 32))
    {c, buf} = Client.create(c, pool, :create_buffer, "wl_buffer", [:new, 0, 8, 4, 32, 1])
    c = c |> Client.request(child, :attach, [buf, 0, 0]) |> Client.request(child, :damage_buffer, [0, 0, 8, 4]) |> Client.request(child, :commit, [])
    {c, _} = Client.roundtrip(c)
    Photon.sync(ph)
    [%{x: x, y: y}] = Photon.info(ph).windows
    {cx, cy} = Render.content_origin(x, y)
    assert pixel_at(out, cx + 10, cy + 5) == green
    assert pixel_at(out, cx + 17, cy + 8) == green
    assert pixel_at(out, cx + 18, cy + 5) == Render.px(255, 0, 0)
    assert pixel_at(out, cx + 9, cy + 5) == Render.px(255, 0, 0)

    # Moving it redraws both places; destroying it uncovers the window.
    c = Client.request(c, sub, :set_position, [30, 20])
    {c, _} = Client.roundtrip(c)
    Photon.sync(ph)
    assert pixel_at(out, cx + 10, cy + 5) == Render.px(255, 0, 0)
    assert pixel_at(out, cx + 30, cy + 20) == green
    c = Client.request(c, sub, :destroy, [])
    {c, _} = Client.roundtrip(c)
    Photon.sync(ph)
    assert pixel_at(out, cx + 30, cy + 20) == Render.px(255, 0, 0)

    # The data device manager exists (toolkits bind it), with no clipboard yet.
    {c, ddm} = Client.bind(c, "wl_data_device_manager", 3)
    {c, _dev} = Client.create(c, ddm, :get_data_device, "wl_data_device", [:new, win.seat])
    {c, src} = Client.create(c, ddm, :create_data_source, "wl_data_source")
    c = Client.request(c, src, :offer, ["text/plain"])
    assert {c, _} = Client.roundtrip(c)

    # Server-side decorations: the default, and the answer to any request.
    {c, mgr} = Client.bind(c, "org_kde_kwin_server_decoration_manager", 1)
    {c, deco} = Client.create(c, mgr, :create, "org_kde_kwin_server_decoration", [:new, win.surface])
    c = Client.request(c, deco, :request_mode, [1])
    {evs, _} = events_until(c, fn evs -> length(for {^deco, _, :mode, _} <- evs, do: 1) == 2 end)
    assert {mgr, "org_kde_kwin_server_decoration_manager", :default_mode, [2]} in evs
    assert [[2], [2]] = for({^deco, _, :mode, args} <- evs, do: args)
  end

  test "a maximized window keeps its size when it loses and regains the focus" do
    {ph, _out, env} = start_photon()
    a = window(env, 100, 50, Render.px(1, 1, 1))
    c = Client.request(a.c, a.top, :set_maximized, [])
    {evs, c} = events(c)
    {bw, bh} = Render.frame_size(0, 0)
    max = [640 - bw, 400 - bh]
    assert Enum.any?(evs, fn {id, _, :configure, [w, h, _]} -> id == a.top and [w, h] == max; _ -> false end)

    # Another window takes the focus, then the first gets it back: every
    # configure it receives still says maximized, at the maximized size.
    b = window(env, 80, 40, Render.px(2, 2, 2))
    Photon.input(ph, {:key, 56, true})
    Photon.input(ph, {:key, 15, true})
    Photon.input(ph, {:key, 15, false})
    Photon.input(ph, {:key, 56, false})
    {evs, _} = events(c)
    configures = for {id, "xdg_toplevel", :configure, [w, h, states]} <- evs, id == a.top, do: {[w, h], for(<<x::native-32 <- states>>, do: x)}
    assert length(configures) >= 2
    for {size, states} <- configures, do: assert(size == max and 1 in states)
    assert [%{maximized: true, x: 0, y: 0} | _] = Enum.sort_by(Photon.info(ph).windows, &(&1.title != "test window" or &1.width == 80))
    _ = b
  end

  # A video's fullscreen button in Firefox: xdg_toplevel.set_fullscreen.
  test "fullscreen: the whole display, no frame, over the taskbar while focused; back as it was" do
    {ph, out, env} = start_photon(wm: "classic")
    a = window(env, 100, 50, Render.px(1, 1, 1))
    {c, shm} = Client.bind(a.c, "wl_shm", 1)
    # The client draws a w x h buffer of `pixel`, as asked.
    draw = fn c, w, h, pixel ->
      {c, pool, file} = Client.shm_pool(c, shm, w * h * 4, env["XDG_RUNTIME_DIR"])
      :ok = :file.pwrite(file, 0, :binary.copy(pixel, w * h))
      {c, buf} = Client.create(c, pool, :create_buffer, "wl_buffer", [:new, 0, w, h, w * 4, 1])
      c = c |> Client.request(a.surface, :attach, [buf, 0, 0]) |> Client.request(a.surface, :damage_buffer, [0, 0, w, h]) |> Client.request(a.surface, :commit, [])
      {c, _} = Client.roundtrip(c)
      Photon.sync(ph)
      c
    end

    configured = fn c ->
      {evs, c} = events(c)
      [{w, h, states} | _] = Enum.reverse(for {id, "xdg_toplevel", :configure, [w, h, st]} <- evs, id == a.top, do: {w, h, for(<<x::native-32 <- st>>, do: x)})
      {{w, h, Enum.sort(states)}, c}
    end

    # Maximized first, then fullscreen: the display's size, "fullscreen" (2) and activated (4).
    c = Client.request(c, a.top, :set_maximized, [])
    {{mw, mh, [1, 4]}, c} = configured.(c)
    c = draw.(c, mw, mh, Render.px(1, 1, 1))
    c = Client.request(c, a.top, :set_fullscreen, [0])
    assert {{640, 400, [1, 2, 4]}, c} = configured.(c)
    c = draw.(c, 640, 400, Render.px(3, 3, 3))
    assert [%{fullscreen: true, x: 0, y: 0, width: 640, height: 400}] = Photon.info(ph).windows

    # No title bar or border, and the taskbar is under it.
    for {x, y} <- [{0, 0}, {639, 0}, {320, 390}, {5, 395}], do: assert(pixel_at(out, x, y) == Render.px(3, 3, 3))
    # A click where the Start button was is the window's, not the taskbar's.
    Photon.input(ph, {:abs_px, 20, 390, 0})
    Photon.input(ph, {:button, 0x110, true})
    Photon.input(ph, {:button, 0x110, false})
    Photon.sync(ph)
    assert pixel_at(out, 100, 400 - 28 - 20) == Render.px(3, 3, 3)
    # Maximizing does nothing while it's fullscreen.
    c = Client.request(c, a.top, :set_maximized, [])
    assert [%{fullscreen: true, x: 0, y: 0}] = Photon.info(ph).windows

    # Another window takes the focus: the taskbar is back on top; the window stays fullscreen.
    b = window(env, 80, 40, Render.px(2, 2, 2))
    Photon.sync(ph)
    assert pixel_at(out, 320, 390) == Render.rgb("#c0c0c0")
    assert {{640, 400, [1, 2]}, c} = configured.(c)
    Photon.input(ph, {:key, 56, true})
    Photon.input(ph, {:key, 15, true})
    Photon.input(ph, {:key, 15, false})
    Photon.input(ph, {:key, 56, false})
    Photon.sync(ph)
    assert pixel_at(out, 320, 390) == Render.px(3, 3, 3)

    # Leaving fullscreen: maximized again, framed, above the taskbar.
    {_, c} = configured.(c)
    c = Client.request(c, a.top, :unset_fullscreen, [])
    assert {{^mw, ^mh, [1, 4]}, c} = configured.(c)
    _c = draw.(c, mw, mh, Render.px(1, 1, 1))
    assert pixel_at(out, 320, 390) == Render.rgb("#c0c0c0")
    assert Enum.any?(Photon.info(ph).windows, &match?(%{fullscreen: false, maximized: true, width: ^mw}, &1))
    _ = b
  end

  test "a window bigger than the screen is asked to fit it" do
    {ph, _out, env} = start_photon()
    win = window(env, 700, 500, Render.px(9, 9, 9))
    {bw, bh} = Render.frame_size(0, 0)
    assert {win.top, "xdg_toplevel", :configure, [640 - bw, 400 - bh, <<4::native-32>>]} in win.events
    assert [%{x: 0, y: 0}] = Photon.info(ph).windows

    # One that grows later moves back up into the screen.
    small = window(env, 100, 50, Render.px(8, 8, 8))
    {c, shm} = Client.bind(small.c, "wl_shm", 1)
    {c, pool, _file} = Client.shm_pool(c, shm, 100 * 340 * 4, env["XDG_RUNTIME_DIR"])
    {c, buf} = Client.create(c, pool, :create_buffer, "wl_buffer", [:new, 0, 100, 340, 400, 1])
    c = c |> Client.request(small.surface, :attach, [buf, 0, 0]) |> Client.request(small.surface, :commit, [])
    {_c, _} = Client.roundtrip(c)
    [%{y: y, height: 340} | _] = Photon.info(ph).windows
    assert y + elem(Render.frame_size(100, 340), 1) <= 400

    # The cascade of new windows stays inside it too.
    for _ <- 1..6, do: window(env, 300, 330, Render.px(7, 7, 7))
    for w <- Photon.info(ph).windows, w.height == 330, do: assert(w.y + elem(Render.frame_size(300, 330), 1) <= 400)
  end

  test "protocol errors are reported and end the connection" do
    {_ph, _out, env} = start_photon()
    {:ok, c} = Client.connect(Lepton.Wayland.Conn.socket_path(env))
    {c, _} = Client.registry(c)
    # A request on an object that does not exist.
    :ok = Lepton.Wayland.Conn.send_data(c.sock, <<77::native-32, 8 * 65536::native-32>>)
    assert_raise RuntimeError, ~r/invalid object 77/, fn -> events(c) end
    assert_receive {:wl_closed, _}, 2000
  end

  test "lepton_shm: pools by path, only in the runtime directory, and no keymap" do
    {ph, out, env} = start_photon()
    blue = Render.px(0, 0, 255)
    win = window(env, 30, 10, blue, "lepton_shm")
    [%{x: x, y: y}] = Photon.info(ph).windows
    {cx, cy} = Render.content_origin(x, y)
    assert pixel_at(out, cx, cy) == blue
    # Photon removed the pool file once it had it open.
    assert File.ls!(env["XDG_RUNTIME_DIR"]) |> Enum.filter(&String.starts_with?(&1, "lepton-shm")) == []
    {c, kbd} = Client.create(win.c, win.seat, :get_keyboard, "wl_keyboard")
    {evs, _c} = events(c)
    refute Enum.any?(evs, &match?({^kbd, _, :keymap, _}, &1))

    # A file anywhere else is refused.
    {:ok, c} = Client.connect(Lepton.Wayland.Conn.socket_path(env))
    {c, _} = Client.registry(c)
    {c, shm} = Client.bind(c, "lepton_shm", 1)
    outside = Path.join(tmp_dir("shm"), "pool")
    File.write!(outside, :binary.copy(<<0>>, 64))
    {c, pool} = Client.new_id(c, "wl_shm_pool")
    c = Client.request(c, shm, :create_pool, [pool, outside, 64])
    assert_raise RuntimeError, ~r/not a file in/, fn -> events(c) end
    assert File.exists?(outside)
  end

  test "scrolling: natural by default (the content follows the fingers, as on a Mac), or traditional; `mouse scroll` sets it" do
    System.put_env("LEPTON_STATE_DIR", tmp_dir("scrollstate"))

    on_exit(fn ->
      Lepton.Keyboard.set_scroll(:natural)
      System.delete_env("LEPTON_STATE_DIR")
    end)

    {:ok, _} = Lepton.Keyboard.set_scroll(:natural)
    {ph, _out, env} = start_photon()
    win = window(env, 200, 100, Render.px(1, 1, 1))
    {c, seat} = Client.bind(win.c, "wl_seat", 5)
    {c, pointer} = Client.create(c, seat, :get_pointer, "wl_pointer")
    [%{x: x, y: y}] = Photon.info(ph).windows
    {cx, cy} = Render.content_origin(x, y)
    Photon.input(ph, {:abs_px, cx + 50, cy + 50, 0})

    axes = fn c ->
      {evs, c} = events(c)
      {for({^pointer, "wl_pointer", :axis, [_, axis, value]} <- evs, do: {axis, value}), c}
    end

    {_, c} = axes.(c)
    # The wheel turned down (and tilted right): natural, the content moves up (left).
    Photon.input(ph, {:wheel, 1})
    Photon.input(ph, {:hwheel, 1})
    assert {[{0, v}, {1, h}], c} = axes.(c)
    assert v < 0 and h < 0

    # Traditional: down is down, right is right; and it's kept.
    {"Scrolling is now traditional.\n", 0} = sh("mouse scroll traditional")
    assert File.read!(Lepton.Persist.state_path("keyboard")) =~ "scroll traditional"
    Photon.sync(ph)
    Photon.input(ph, {:wheel, 1})
    Photon.input(ph, {:hwheel, 1})
    assert {[{0, v}, {1, h}], _c} = axes.(c)
    assert v > 0 and h > 0
    {out, 0} = sh("mouse")
    assert out =~ "traditional"
    assert {_, 2} = sh("mouse scroll sideways")
  end

  test "pointer speed: `mouse speed` sets it (1 to 10, 5 the default); a wide display moves the pointer as much faster" do
    System.put_env("LEPTON_STATE_DIR", tmp_dir("speedstate"))

    on_exit(fn ->
      Lepton.Keyboard.set_speed(5)
      System.delete_env("LEPTON_STATE_DIR")
    end)

    {:ok, _} = Lepton.Keyboard.set_speed(5)
    assert Input.speed_factor(5, 640) == 1.0
    assert Input.speed_factor(5, 2560) == 2.0
    assert Input.speed_factor(10, 1280) == 3.2
    assert Input.speed_factor(1, 1280) == 0.4
    assert Input.speed_factor(42, 1280) == 3.2

    moved = fn ph, dx ->
      Photon.input(ph, {:abs_px, 100, 100, 0})
      Photon.input(ph, {:motion, dx, 0})
      {x, _} = Photon.info(ph).pointer
      x - 100
    end

    {ph, _out, _env} = start_photon()
    assert moved.(ph, 10) == 10.0
    {"The pointer's speed is now 10 of 10.\n", 0} = sh("mouse speed 10")
    assert File.read!(Lepton.Persist.state_path("keyboard")) =~ "speed 10"
    Photon.sync(ph)
    assert_in_delta moved.(ph, 10), 32.0, 0.001
    {"The pointer's speed is now 8 of 10.\n", 0} = sh("mouse speed -2")
    {"The pointer's speed is now 10 of 10.\n", 0} = sh("mouse speed +5")
    {out, 0} = sh("mouse speed")
    assert out =~ "10 of 10"
    {out, 0} = sh("mouse")
    assert out =~ "Speed: 10" and out =~ "Scrolling"
    assert {_, 2} = sh("mouse speed 11")
    assert {_, 2} = sh("mouse speed fast")
    {_, 0} = sh("mouse speed 5")
    refute File.read!(Lepton.Persist.state_path("keyboard")) =~ "speed"

    # A MacBook's 2560-pixel display: twice as far.
    {wide, _out, _env} = start_photon(size: {2560, 400})
    assert moved.(wide, 10) == 20.0
  end

  test "settings: one screen for the pointer's speed, scrolling, Caps Lock, Alt/Cmd, dark mode and the wallpaper; keys and clicks change them" do
    alias Lepton.Settings
    v = Settings.values(%{speed: 5, scroll: :natural, caps: :lock, swap_alt: false})
    st = %{sel: 0}

    # The speed: Right (or Enter) a step faster, Left slower, within 1..10.
    assert {^st, {:speed, 6}} = Settings.key(st, "<right>", v)
    assert {^st, {:speed, 4}} = Settings.key(st, "<left>", v)
    assert {^st, nil} = Settings.key(st, "<right>", %{v | speed: 10})
    assert {^st, nil} = Settings.key(st, "<left>", %{v | speed: 1})
    # A click on the bar's 8th cell (the bar starts at column 24, row 2): speed 8.
    assert {^st, {:speed, 8}} = Settings.key(st, {:mouse, :press, :left, 31, 2, ""}, v)

    # Down to the others; each switches.
    {st1, nil} = Settings.key(st, "<down>", v)
    assert {_, {:scroll, :traditional}} = Settings.key(st1, "RET", v)
    {st2, nil} = Settings.key(st1, "j", v)
    assert {_, {:caps, :ctrl}} = Settings.key(st2, "<left>", v)
    {st3, nil} = Settings.key(st2, "<down>", v)
    assert {_, {:swap_alt, true}} = Settings.key(st3, "SPC", v)
    assert {_, {:swap_alt, false}} = Settings.key(st3, "RET", %{v | swap_alt: true})
    # Dark mode switches; the wallpaper goes through the built-in ones, both ways.
    {st4, nil} = Settings.key(st3, "<down>", v)
    assert {_, {:dark, true}} = Settings.key(st4, "RET", v)
    {st5, nil} = Settings.key(st4, "<down>", v)
    assert {_, {:wallpaper, "navy"}} = Settings.key(st5, "<right>", v)
    assert {_, {:wallpaper, "night"}} = Settings.key(st5, "<left>", v)
    assert {_, {:wallpaper, "teal"}} = Settings.key(st5, "<right>", %{v | wallpaper: "/home/me/a.jpg"})
    assert {^st5, nil} = Settings.key(st5, "<down>", v)
    # A click on a row chooses it and switches it.
    assert {%{sel: 2}, {:caps, :ctrl}} = Settings.key(st, {:mouse, :press, :left, 5, 4, ""}, v)
    assert :quit = Settings.key(st, "q", v)
    assert :quit = Settings.key(st, "ESC", v)

    # What it shows, the chosen one highlighted.
    text = Settings.lines(1, %{v | speed: 7, caps: :ctrl}, 80) |> Enum.join("\n")
    assert text =~ "Mouse speed" and text =~ "███████░░░  7"
    assert text =~ "\e[7m  Scrolling             Natural"
    assert text =~ "Caps Lock             Ctrl"
    assert text =~ "Swap Alt and Cmd      Off"
    assert text =~ "Dark mode             Off"
    assert text =~ "Wallpaper             ◀ Teal ▶"

    # It needs a terminal (without one, the commands set the same things).
    assert {_, 2} = sh("settings")
  end

  test "settings: a scale for each display the desktop is on, and only those" do
    alias Lepton.Settings
    kb = %{speed: 5, scroll: :natural, caps: :lock, swap_alt: false}
    look = %{theme: :light, wallpaper: "teal"}
    mac = %{name: "Built-in", width: 2560, height: 1600, scale: 150, desktop: {1707, 1067}}
    dell = %{name: "DELL U2720Q", width: 3840, height: 2160, scale: 100, desktop: {3840, 2160}}

    # No desktop: nothing about displays. One: its line, without a number.
    refute Enum.join(Settings.lines(0, Settings.values(kb, look), 80)) =~ "scale"
    one = Settings.values(kb, look, [mac])
    assert [line] = Enum.filter(Settings.lines(0, one, 80), &(&1 =~ "scale"))
    assert line == "  Display scale         ◀ 150% ▶  Built-in, 2560x1600"
    assert {%{sel: 6}, nil} = Settings.key(%{sel: 6}, "<down>", one)

    # Two: a line each.
    two = Settings.values(kb, look, [mac, dell])
    text = Settings.lines(7, two, 80) |> Enum.join("\n")
    assert text =~ "  Display 1 scale       ◀ 150% ▶  Built-in, 2560x1600\n"
    assert text =~ "\e[7m  Display 2 scale       ◀ 100% ▶  DELL U2720Q, 3840x2160"
    assert text =~ "3840x2160 fits"

    # 25% a step, to what the display can have; its own line's display.
    st = %{sel: 7}
    assert {^st, {:scale, 1, 125}} = Settings.key(st, "<right>", two)
    assert {^st, {:scale, 1, 75}} = Settings.key(st, "<left>", two)
    assert {_, {:scale, 0, 175}} = Settings.key(%{sel: 6}, "RET", two)
    at = fn d, pct -> Settings.values(kb, look, [%{d | scale: pct}]) end
    assert {_, nil} = Settings.key(%{sel: 6}, "<left>", at.(mac, 50))
    assert {_, nil} = Settings.key(%{sel: 6}, "<right>", at.(mac, 300))
    assert {_, {:scale, 0, 125}} = Settings.key(%{sel: 6}, "<right>", at.(mac, 110))
    assert {_, {:scale, 0, 100}} = Settings.key(%{sel: 6}, "<left>", at.(mac, 110))
    assert {_, nil} = Settings.key(%{sel: 6}, "<right>", at.(%{mac | width: 1280, height: 800}, 200))
    # Clicks: the arrows a step down or up; elsewhere only chooses the line.
    click = fn x, row -> Settings.key(%{sel: 0}, {:mouse, :press, :left, x, row, ""}, two) end
    assert {%{sel: 7}, {:scale, 1, 75}} = click.(24, 9)
    assert {%{sel: 7}, {:scale, 1, 125}} = click.(31, 9)
    assert {%{sel: 7}, nil} = click.(5, 9)
    assert {%{sel: 0}, nil} = click.(5, 10)
  end

  test "settings on the screen: the running desktop's displays, gone when the desktop is" do
    dir = runtime_dir()
    second = Output.file(Path.join(dir, "fb1"), 1280, 800)
    {ph, _out, _env} = start_photon(name: Photon, displays: [second])
    {:ok, tty} = Lepton.TTY.start(backend: {Lepton.TTY.Capture, nil})
    run = Task.async(fn -> Lepton.Settings.run(%Lepton.Ctx{cwd: "/", env: %{}, tty: tty, stdin: tty, stdout: tty, stderr: tty}) end)
    {_, agent} = :sys.get_state(tty).backend
    # (what's on the screen: since it was last cleared)
    screen = fn -> Lepton.TTY.Capture.output(agent) |> String.split("\e[H\e[2J") |> List.last() end
    shows? = fn want -> eventually(fn -> screen.() =~ want end) end

    assert shows?.("Display 2 scale       ◀ 100% ▶  1280x800")
    assert screen.() =~ "Display 1 scale"
    # Down to the second one, a step up.
    for _ <- 1..7, do: Lepton.TTY.input(tty, "\e[B")
    Lepton.TTY.input(tty, "\e[C")
    assert shows?.("\e[7m  Display 2 scale       ◀ 125% ▶  1280x800")
    assert [%{scale: 100}, %{scale: 125}] = Photon.displays(ph).displays
    # Mirrored: the first one's counts.
    Photon.display_mode(ph, :mirror)
    assert shows?.("\e[7m  Display scale         ◀ 100% ▶  640x400")
    refute screen.() =~ "Display 2"
    # No desktop, no displays; the line before is chosen.
    Photon.stop(ph)
    assert shows?.("\e[7m  Wallpaper")
    refute screen.() =~ "Display"
    Lepton.TTY.input(tty, "q")
    assert Task.await(run) == 0
  end

  test "input sources: Korean composes over text-input v3, layouts are XKB groups, Super+Space switches" do
    System.put_env("LEPTON_STATE_DIR", tmp_dir("kbstate"))

    on_exit(fn ->
      Lepton.Keyboard.set_sources(["us"])
      System.delete_env("LEPTON_STATE_DIR")
    end)

    {:ok, _} = Lepton.Keyboard.set_sources(["ko", "th"])
    {ph, _out, env} = start_photon()
    win = window(env, 100, 60, Render.px(0, 0, 255))
    {c, kbd} = Client.create(win.c, win.seat, :get_keyboard, "wl_keyboard")
    {c, tim} = Client.bind(c, "zwp_text_input_manager_v3", 1)
    {c, ti} = Client.create(c, tim, :get_text_input, "zwp_text_input_v3", [:new, win.seat])
    {evs, c} = events(c)
    assert {ti, "zwp_text_input_v3", :enter, [win.surface]} in evs
    # Korean types with the US keys: group 0.
    assert {_, _, :modifiers, [_, 0, 0, 0, 0]} = Enum.find(evs, &match?({^kbd, _, :modifiers, _}, &1))

    tap = fn code -> Photon.input(ph, {:key, code, true}); Photon.input(ph, {:key, code, false}) end
    ti_events = fn evs -> for {^ti, _, ev, args} <- evs, do: {ev, args} end
    key_events = fn evs -> for {^kbd, _, :key, [_, _, code, state]} <- evs, do: {code, state} end

    # No text field yet: the keys go to the program as they are.
    tap.(34)
    {evs, c} = events(c)
    assert key_events.(evs) == [{34, 1}, {34, 0}] and ti_events.(evs) == []

    # A text field: g k s (ㅎ ㅏ ㄴ) compose 한, shown as preedit; the program gets no keys.
    c = c |> Client.request(ti, :enable, []) |> Client.request(ti, :commit, [])
    {c, _} = Client.roundtrip(c)
    Enum.each([34, 37, 31], tap)
    {evs, c} = events(c)
    assert key_events.(evs) == []
    assert ti_events.(evs) == [{:preedit_string, ["ㅎ", 3, 3]}, {:done, [1]}, {:preedit_string, ["하", 3, 3]}, {:done, [1]}, {:preedit_string, ["한", 3, 3]}, {:done, [1]}]

    # r k: 한 is done, 가 is composed; Backspace takes back the ㅏ.
    Enum.each([19, 37, 14], tap)
    {evs, c} = events(c)
    assert [{:commit_string, ["한"]}, {:preedit_string, ["ㄱ", 3, 3]}, {:done, [1]} | rest] = ti_events.(evs)
    assert Enum.take(rest, -2) == [{:preedit_string, ["ㄱ", 3, 3]}, {:done, [1]}]
    assert key_events.(evs) == []

    # Return: ㄱ is committed, then the key goes on.
    tap.(28)
    {evs, c} = events(c)
    assert ti_events.(evs) == [{:commit_string, ["ㄱ"]}, {:preedit_string, [nil, 0, 0]}, {:done, [1]}]
    assert key_events.(evs) == [{28, 1}, {28, 0}]

    # Right Alt (한/영): English, the letter keys go to the program.
    tap.(100)
    tap.(34)
    {evs, c} = events(c)
    assert key_events.(evs) == [{34, 1}, {34, 0}] and ti_events.(evs) == []
    assert Lepton.Keyboard.state().native == false

    # Super+Space: Thai, group 1 (the keymap already has it as group 2).
    Photon.input(ph, {:key, 125, true})
    tap.(57)
    Photon.input(ph, {:key, 125, false})
    {evs, c} = events(c)
    assert Lepton.Keyboard.state().current == "th"
    assert Enum.any?(evs, &match?({^kbd, _, :modifiers, [_, _, 0, 0, 1]}, &1))
    refute {57, 1} in key_events.(evs)

    # New sources: a new keymap.
    {:ok, _} = Lepton.Keyboard.set_sources(["us", "ar"])
    {evs, _c} = events_until(c, fn evs -> Enum.any?(evs, &match?({^kbd, _, :keymap, _}, &1)) end)
    assert {_, _, :keymap, [1, fd, _]} = Enum.find(evs, &match?({^kbd, _, :keymap, _}, &1))
    {:ok, f} = Lepton.Wayland.Conn.open_fd(fd)
    {:ok, text} = :file.pread(f, 0, 200_000)
    assert text =~ ~s(name[Group2] = "Arabic";)
  end

  test "popups: a menu that would leave the screen flips or slides back onto it, as its positioner allows" do
    {ph, _out, env} = start_photon()
    win = window(env, 100, 60, Render.px(0, 0, 255))
    {c, wm} = Client.bind(win.c, "xdg_wm_base", 1)
    {c, comp} = Client.bind(c, "wl_compositor", 4)

    st = :sys.get_state(ph)
    pw = Enum.find(st.windows, &(&1.kind == :toplevel))
    {dx, dy} = st.wm.content_offset()
    {ox, oy} = {pw.x + dx, pw.y + dy}
    {_, _, aw, ah} = st.wm.work_area(st.wm_state, {0, 0, st.output.width, st.output.height})

    # Firefox's context menu: anchored at the pointer (top-left corner,
    # growing right and down), 200 x 150; `adjust`: 1 slide x, 2 slide y,
    # 4 flip x, 8 flip y. The pointer is near the bottom-right corner.
    {px, py} = {aw - 40, ah - 30}

    popup = fn c, adjust ->
      {c, pos} = Client.create(c, wm, :create_positioner, "xdg_positioner")
      c =
        c
        |> Client.request(pos, :set_size, [200, 150])
        |> Client.request(pos, :set_anchor_rect, [px - ox, py - oy, 1, 1])
        |> Client.request(pos, :set_anchor, [5])
        |> Client.request(pos, :set_gravity, [8])
        |> Client.request(pos, :set_constraint_adjustment, [adjust])

      {c, surf} = Client.create(c, comp, :create_surface, "wl_surface")
      {c, xdg} = Client.create(c, wm, :get_xdg_surface, "xdg_surface", [:new, surf])
      {c, pop} = Client.create(c, xdg, :get_popup, "xdg_popup", [:new, win.xdg, pos])
      c = Client.request(c, surf, :commit, [])
      {evs, c} = events_until(c, fn evs -> Enum.any?(evs, &match?({^pop, "xdg_popup", :configure, _}, &1)) end)
      {_, _, :configure, [x, y, 200, 150]} = Enum.find(evs, &match?({^pop, "xdg_popup", :configure, _}, &1))
      {c, {ox + x, oy + y}}
    end

    # Flips allowed: to the left of the pointer and above it (from the
    # anchor rectangle's other corner: it is 1 x 1).
    {c, at} = popup.(c, 15)
    assert at == {px + 1 - 200, py + 1 - 150}
    # Only slides: moved in against the right and bottom edges.
    {c, at} = popup.(c, 3)
    assert at == {aw - 200, ah - 150}
    # No adjustment asked for: where the positioner says.
    {_c, at} = popup.(c, 0)
    assert at == {px, py}
  end

  test "input sources: Japanese composes kana, converts with Space, lists candidates under the cursor; かな and 英数" do
    System.put_env("LEPTON_STATE_DIR", tmp_dir("jastate"))
    Lepton.Japanese.Dict.forget()
    Lepton.Japanese.Dict.put(%{"にほんご" => ["日本語"]}, %{})

    on_exit(fn ->
      Lepton.Keyboard.set_sources(["us"])
      Lepton.Japanese.Dict.forget()
      System.delete_env("LEPTON_STATE_DIR")
    end)

    {:ok, _} = Lepton.Keyboard.set_sources(["ja", "us"])
    {:ok, _} = Lepton.Keyboard.use("ja")
    {ph, _out, env} = start_photon()
    win = window(env, 100, 60, Render.px(0, 0, 255))
    {c, kbd} = Client.create(win.c, win.seat, :get_keyboard, "wl_keyboard")
    {c, tim} = Client.bind(c, "zwp_text_input_manager_v3", 1)
    {c, ti} = Client.create(c, tim, :get_text_input, "zwp_text_input_v3", [:new, win.seat])
    {_evs, c} = events(c)

    tap = fn code -> Photon.input(ph, {:key, code, true}); Photon.input(ph, {:key, code, false}) end
    ti_events = fn evs -> for {^ti, _, ev, args} <- evs, do: {ev, args} end
    key_events = fn evs -> for {^kbd, _, :key, [_, _, code, state]} <- evs, do: {code, state} end
    preedits = fn evs -> for {:preedit_string, [p | _]} <- ti_events.(evs), do: p end

    # A text field, its cursor at (10, 20), 16 high: n i h o n g o is にほんご, as preedit.
    c = c |> Client.request(ti, :enable, []) |> Client.request(ti, :set_cursor_rectangle, [10, 20, 2, 16]) |> Client.request(ti, :commit, [])
    {c, _} = Client.roundtrip(c)
    Enum.each([49, 23, 35, 24, 49, 34, 24], tap)
    {evs, c} = events(c)
    assert key_events.(evs) == []
    assert List.last(preedits.(evs)) == "にほんご"
    assert {:preedit_string, ["にほんご", 12, 12]} in ti_events.(evs)

    # Space: 日本語, highlighted; Space again: the next, and the list, under the cursor.
    tap.(57)
    {evs, c} = events(c)
    assert {:preedit_string, ["日本語", 0, 9]} in ti_events.(evs)
    assert :sys.get_state(ph).ime_layer == nil
    tap.(57)
    {evs, c} = events(c)
    assert {:preedit_string, ["にほんご", 0, 12]} in ti_events.(evs)
    st = :sys.get_state(ph)
    w = Enum.find(st.windows, &(&1.key == st.keyboard_focus))
    {dx, dy} = st.wm.content_offset()
    assert %{x: x, y: y} = st.ime_layer
    assert {x, y} == {w.x + dx + 10, w.y + dy + 20 + 16 + 2}

    # Return: entered; the list goes; the key doesn't reach the program.
    tap.(28)
    {evs, c} = events(c)
    assert ti_events.(evs) == [{:commit_string, ["にほんご"]}, {:preedit_string, [nil, 0, 0]}, {:done, [1]}]
    assert key_events.(evs) == [] and :sys.get_state(ph).ime_layer == nil

    # Space with nothing typed: a space, for the program.
    tap.(57)
    {evs, c} = events(c)
    assert key_events.(evs) == [{57, 1}, {57, 0}] and ti_events.(evs) == []

    # Tab: a key, not text: what is typed is entered, and Tab goes on.
    tap.(30)
    tap.(15)
    {evs, c} = events(c)
    assert {:commit_string, ["あ"]} in ti_events.(evs) and key_events.(evs) == [{15, 1}, {15, 0}]

    # 英数 (a Japanese Mac's key, Linux's Hanja): English; かな (Hangul): Japanese again.
    tap.(123)
    tap.(23)
    {evs, c} = events(c)
    assert Lepton.Keyboard.state().native == false
    assert key_events.(evs) == [{23, 1}, {23, 0}]
    tap.(122)
    tap.(30)
    {evs, c} = events(c)
    assert Lepton.Keyboard.state().native == true
    assert List.last(preedits.(evs)) == "あ"
    # Right Alt: English (what was typed is entered).
    tap.(100)
    {evs, _c} = events(c)
    assert Lepton.Keyboard.state().native == false
    assert {:commit_string, ["あ"]} in ti_events.(evs)
  end

  test "accents over text-input v3: Alt+e then e commits é, Alt+u u ü; without a text field the keys go on" do
    System.put_env("LEPTON_STATE_DIR", tmp_dir("kbstate"))
    on_exit(fn -> System.delete_env("LEPTON_STATE_DIR") end)
    {ph, _out, env} = start_photon()
    win = window(env, 100, 60, Render.px(0, 0, 255))
    {c, kbd} = Client.create(win.c, win.seat, :get_keyboard, "wl_keyboard")
    {c, tim} = Client.bind(c, "zwp_text_input_manager_v3", 1)
    {c, ti} = Client.create(c, tim, :get_text_input, "zwp_text_input_v3", [:new, win.seat])
    {_, c} = events(c)

    tap = fn code -> Photon.input(ph, {:key, code, true}); Photon.input(ph, {:key, code, false}) end
    alt = fn code -> Photon.input(ph, {:key, 56, true}); tap.(code); Photon.input(ph, {:key, 56, false}) end
    ti_events = fn evs -> for {^ti, _, ev, args} <- evs, ev != :done, do: {ev, args} end
    key_events = fn evs -> for {^kbd, _, :key, [_, _, code, state]} <- evs, do: {code, state} end

    # No text field: Alt+e is the program's.
    alt.(18)
    {evs, c} = events(c)
    assert key_events.(evs) == [{56, 1}, {18, 1}, {18, 0}, {56, 0}] and ti_events.(evs) == []

    c = c |> Client.request(ti, :enable, []) |> Client.request(ti, :commit, [])
    {c, _} = Client.roundtrip(c)

    # Alt+e: ´ waits as preedit; the program sees a key without a symbol
    # between Alt's press and release (no menu bar), not the e.
    alt.(18)
    {evs, c} = events(c)
    assert ti_events.(evs) == [{:preedit_string, ["´", 2, 2]}]
    assert key_events.(evs) == [{56, 1}, {240, 1}, {240, 0}, {56, 0}]
    tap.(18)
    {evs, c} = events(c)
    assert ti_events.(evs) == [{:commit_string, ["é"]}, {:preedit_string, [nil, 0, 0]}]
    assert key_events.(evs) == []

    # Alt+u, Shift+u: Ü.
    alt.(22)
    Photon.input(ph, {:key, 42, true})
    tap.(22)
    Photon.input(ph, {:key, 42, false})
    {evs, c} = events(c)
    assert {:commit_string, ["Ü"]} in ti_events.(evs)
    refute {22, 1} in key_events.(evs)

    # Alt+n, then Return: the accent is dropped and Return goes on.
    alt.(49)
    tap.(28)
    {evs, _c} = events(c)
    assert List.last(ti_events.(evs)) == {:preedit_string, [nil, 0, 0]}
    assert {28, 1} in key_events.(evs) and not Enum.any?(ti_events.(evs), &match?({:commit_string, _}, &1))
  end

  test "Greek's tonos key over text-input v3: ; a commits ά, accents on or off; without a text field the keys go on" do
    System.put_env("LEPTON_STATE_DIR", tmp_dir("kbstate"))
    on_exit(fn -> Lepton.Keyboard.set_accents(true); Lepton.Keyboard.set_sources(["us"]); System.delete_env("LEPTON_STATE_DIR") end)
    {ph, _out, env} = start_photon()
    win = window(env, 100, 60, Render.px(0, 0, 255))
    {c, kbd} = Client.create(win.c, win.seat, :get_keyboard, "wl_keyboard")
    {c, tim} = Client.bind(c, "zwp_text_input_manager_v3", 1)
    {c, ti} = Client.create(c, tim, :get_text_input, "zwp_text_input_v3", [:new, win.seat])
    {_, c} = events(c)
    {:ok, _} = Lepton.Keyboard.set_sources(["us", "el"])
    {:ok, _} = Lepton.Keyboard.use("el")
    {:ok, _} = Lepton.Keyboard.set_accents(false)
    {_, c} = events_until(c, fn evs -> Enum.any?(evs, &match?({^kbd, _, :modifiers, [_, _, 0, 0, 1]}, &1)) end)

    tap = fn code -> Photon.input(ph, {:key, code, true}); Photon.input(ph, {:key, code, false}) end
    ti_events = fn evs -> for {^ti, _, ev, args} <- evs, ev != :done, do: {ev, args} end
    key_events = fn evs -> for {^kbd, _, :key, [_, _, code, state]} <- evs, do: {code, state} end

    # No text field: the keys go on (the program composes with the keymap's dead_acute).
    tap.(39)
    {evs, c} = events(c)
    assert key_events.(evs) == [{39, 1}, {39, 0}] and ti_events.(evs) == []

    c = c |> Client.request(ti, :enable, []) |> Client.request(ti, :commit, [])
    {c, _} = Client.roundtrip(c)

    # ; waits as preedit, a commits ά; Shift+; Shift+i: Ϊ
    tap.(39)
    {evs, c} = events(c)
    assert ti_events.(evs) == [{:preedit_string, ["´", 2, 2]}] and key_events.(evs) == []
    tap.(30)
    {evs, c} = events(c)
    assert ti_events.(evs) == [{:commit_string, ["ά"]}, {:preedit_string, [nil, 0, 0]}] and key_events.(evs) == []
    Photon.input(ph, {:key, 42, true})
    tap.(39)
    tap.(23)
    Photon.input(ph, {:key, 42, false})
    {evs, _c} = events(c)
    assert {:commit_string, ["Ϊ"]} in ti_events.(evs)
    refute {23, 1} in key_events.(evs)
  end

  test "keyboard caps ctrl: Caps Lock reaches programs as Left Ctrl, with the Ctrl modifier; Caps Lock otherwise" do
    System.put_env("LEPTON_STATE_DIR", tmp_dir("kbstate"))
    on_exit(fn -> Lepton.Keyboard.set_caps(:lock); System.delete_env("LEPTON_STATE_DIR") end)
    {ph, _out, env} = start_photon()
    win = window(env, 100, 60, Render.px(0, 0, 255))
    {c, kbd} = Client.create(win.c, win.seat, :get_keyboard, "wl_keyboard")
    {_, c} = events(c)
    keys = fn evs -> for {^kbd, _, ev, args} <- evs, ev in [:key, :modifiers], do: {ev, if(ev == :key, do: Enum.slice(args, 2, 2), else: Enum.slice(args, 1, 3))} end
    caps_c = fn -> for {k, p} <- [{58, true}, {46, true}, {46, false}, {58, false}], do: Photon.input(ph, {:key, k, p}) end

    caps_c.()
    {evs, c} = events(c)
    assert keys.(evs) == [{:key, [58, 1]}, {:modifiers, [0, 0, 2]}, {:key, [46, 1]}, {:key, [46, 0]}, {:key, [58, 0]}, {:modifiers, [0, 0, 2]}]

    # Caps Lock was on: made a Ctrl, it goes off.
    {:ok, _} = Lepton.Keyboard.set_caps(:ctrl)
    {evs, c} = events(c)
    assert {:modifiers, [0, 0, 0]} in keys.(evs)
    caps_c.()
    {evs, _c} = events(c)
    ctrl = Lepton.Wayland.Keymap.ctrl()
    assert keys.(evs) == [{:key, [29, 1]}, {:modifiers, [ctrl, 0, 0]}, {:key, [46, 1]}, {:key, [46, 0]}, {:key, [29, 0]}, {:modifiers, [0, 0, 0]}]
  end

  test "keyboard swap-alt on: Alt reaches programs as Super and Super as Alt (a Mac's Cmd is Alt), the right ones too" do
    System.put_env("LEPTON_STATE_DIR", tmp_dir("kbstate"))
    on_exit(fn -> Lepton.Keyboard.set_swap_alt(false); Lepton.Keyboard.set_accents(true); System.delete_env("LEPTON_STATE_DIR") end)
    # (accents off: Alt+key goes to programs as it is)
    {:ok, _} = Lepton.Keyboard.set_accents(false)
    me = self()
    {ph, _out, env} = start_photon(spawn: fn _ -> send(me, :spawned) end)
    win = window(env, 100, 60, Render.px(0, 0, 255))
    {c, kbd} = Client.create(win.c, win.seat, :get_keyboard, "wl_keyboard")
    {_, c} = events(c)
    keys = fn evs -> for {^kbd, _, ev, args} <- evs, ev in [:key, :modifiers], do: {ev, if(ev == :key, do: Enum.slice(args, 2, 2), else: Enum.slice(args, 1, 1))} end
    with_mod = fn mod -> for {k, p} <- [{mod, true}, {59, true}, {59, false}, {mod, false}], do: Photon.input(ph, {:key, k, p}) end
    {alt, super} = {Lepton.Wayland.Keymap.alt(), Lepton.Wayland.Keymap.super()}

    with_mod.(125)
    {evs, c} = events(c)
    assert keys.(evs) == [{:key, [125, 1]}, {:modifiers, [super]}, {:key, [59, 1]}, {:key, [59, 0]}, {:key, [125, 0]}, {:modifiers, [0]}]

    {:ok, _} = Lepton.Keyboard.set_swap_alt(true)
    {_, c} = events(c)

    # Super (Cmd) is Alt now, and Alt (Option) is Super; the right ones as well.
    with_mod.(125)
    {evs, c} = events(c)
    assert keys.(evs) == [{:key, [56, 1]}, {:modifiers, [alt]}, {:key, [59, 1]}, {:key, [59, 0]}, {:key, [56, 0]}, {:modifiers, [0]}]
    with_mod.(56)
    {evs, c} = events(c)
    assert keys.(evs) == [{:key, [125, 1]}, {:modifiers, [super]}, {:key, [59, 1]}, {:key, [59, 0]}, {:key, [125, 0]}, {:modifiers, [0]}]
    with_mod.(126)
    {evs, c} = events(c)
    assert {:key, [100, 1]} in keys.(evs)

    # Photon's own shortcuts follow: Cmd+Return opens a terminal, as Alt+Return does.
    for {k, p} <- [{125, true}, {28, true}, {28, false}, {125, false}], do: Photon.input(ph, {:key, k, p})
    assert_receive :spawned, 2000
    {:ok, _} = Lepton.Keyboard.set_swap_alt(false)
    {_, _c} = events(c)
    assert Lepton.Keyboard.state().swap_alt == false
  end

  test "input: pointer focus and coordinates, buttons, keyboard focus, keys and modifiers" do
    {ph, _out, env} = start_photon()
    win = window(env, 100, 60, Render.px(0, 0, 255))
    {c, ptr} = Client.create(win.c, win.seat, :get_pointer, "wl_pointer")
    {c, kbd} = Client.create(c, win.seat, :get_keyboard, "wl_keyboard")
    {evs, c} = events(c)
    assert {_, "wl_keyboard", :keymap, [1, fd, size]} = Enum.find(evs, &match?({^kbd, _, :keymap, _}, &1))
    assert size > 1000
    {:ok, keymap} = Lepton.Wayland.Conn.open_fd(fd)
    assert {:ok, "xkb_keymap {" <> _} = :file.pread(keymap, 0, 12)
    assert {kbd, "wl_keyboard", :repeat_info, [25, 400]} in evs
    assert Enum.any?(evs, &match?({^kbd, _, :enter, [_, _, ""]}, &1))

    [%{x: x, y: y}] = Photon.info(ph).windows
    {cx, cy} = Render.content_origin(x, y)
    Photon.input(ph, {:abs, (cx + 10) / 639, (cy + 20) / 399})
    {evs, c} = events(c)
    assert [{"wl_pointer", :enter}, {"wl_pointer", :frame}, {"wl_pointer", :motion}, {"wl_pointer", :frame}] = names(evs)
    {_, _, :motion, [_t, sx, sy]} = Enum.at(evs, 2)
    assert_in_delta sx, 10, 1
    assert_in_delta sy, 20, 1

    Photon.input(ph, {:button, 0x110, true})
    Photon.input(ph, {:button, 0x110, false})
    {evs, c} = events(c)
    assert [[_, _, 0x110, 1], [_, _, 0x110, 0]] = for({^ptr, _, :button, args} <- evs, do: args)

    # Shift+A
    Photon.input(ph, {:key, 42, true})
    Photon.input(ph, {:key, 30, true})
    Photon.input(ph, {:key, 30, false})
    Photon.input(ph, {:key, 42, false})
    {evs, _c} = events(c)
    keys = for {^kbd, _, ev, args} <- evs, ev in [:key, :modifiers], do: {ev, if(ev == :key, do: Enum.slice(args, 2, 2), else: Enum.at(args, 1))}
    assert keys == [{:key, [42, 1]}, {:modifiers, 1}, {:key, [30, 1]}, {:key, [30, 0]}, {:key, [42, 0]}, {:modifiers, 0}]
  end

  test "drag and drop: offered to the window under the pointer, accepted, data passed by descriptor, dropped" do
    {ph, _out, env} = start_photon()
    win = window(env, 200, 100, Render.px(0, 0, 255))
    {c, ddm} = Client.bind(win.c, "wl_data_device_manager", 3)
    {c, dev} = Client.create(c, ddm, :get_data_device, "wl_data_device", [:new, win.seat])
    {c, _ptr} = Client.create(c, win.seat, :get_pointer, "wl_pointer")
    {c, src} = Client.create(c, ddm, :create_data_source, "wl_data_source")
    c = c |> Client.request(src, :offer, ["text/x-moz-url"]) |> Client.request(src, :offer, ["text/plain"]) |> Client.request(src, :set_actions, [1 ||| 2])

    [%{x: x, y: y}] = Photon.info(ph).windows
    {cx, cy} = Render.content_origin(x, y)
    Photon.input(ph, {:abs, (cx + 10) / 639, (cy + 10) / 399})
    Photon.input(ph, {:button, 0x110, true})
    {c, _} = Client.roundtrip(c)

    # A tab is dragged: the pointer leaves, the data device enters with an offer.
    c = Client.request(c, dev, :start_drag, [src, win.surface, nil, 1])
    {evs, c} = events(c)
    assert Enum.any?(evs, &match?({_, "wl_pointer", :leave, _}, &1))
    assert [{^dev, _, :data_offer, [offer]}] = for({_, "wl_data_device", :data_offer, _} = e <- evs, do: e)
    assert offer >= 0xFF000000
    assert for({^offer, _, :offer, [m]} <- evs, do: m) == ["text/x-moz-url", "text/plain"]
    assert {offer, "wl_data_offer", :source_actions, [3]} in evs
    assert {_, _, :enter, [_serial, surf, sx, sy, ^offer]} = Enum.find(evs, &match?({^dev, _, :enter, _}, &1))
    assert surf == win.surface
    assert_in_delta sx, 10, 1
    assert_in_delta sy, 10, 1

    Photon.input(ph, {:abs, (cx + 60) / 639, (cy + 10) / 399})
    {evs, c} = events(c)
    assert [{^dev, _, :motion, [_, mx, _]}] = for({_, "wl_data_device", :motion, _} = e <- evs, do: e)
    assert_in_delta mx, 60, 1

    # Accepted, with an action: the source hears of both.
    c = c |> Client.request(offer, :accept, [1, "text/x-moz-url"]) |> Client.request(offer, :set_actions, [1 ||| 2, 2])
    {evs, c} = events(c)
    assert {src, "wl_data_source", :target, ["text/x-moz-url"]} in evs
    assert {src, "wl_data_source", :action, [2]} in evs
    assert {offer, "wl_data_offer", :action, [2]} in evs

    # The data: the source writes it to the descriptor the target gave.
    path = Path.join(tmp_dir("dnd"), "data")
    {:ok, f} = :file.open(String.to_charlist(path), [:raw, :binary, :read, :write])
    c = Client.request(c, offer, :receive, ["text/x-moz-url", Lepton.Wayland.Conn.file_fd(f)])
    {evs, c} = events(c)
    assert [{^src, _, :send, ["text/x-moz-url", fd]}] = for({_, "wl_data_source", :send, _} = e <- evs, do: e)
    {:ok, out} = Lepton.Wayland.Conn.open_fd(fd, [:write])
    :ok = :file.write(out, "https://trylepton.app")
    :file.close(out)
    :file.close(f)
    assert File.read!(path) == "https://trylepton.app"

    # Let go: dropped, then finished.
    Photon.input(ph, {:button, 0x110, false})
    {evs, c} = events(c)
    assert {"wl_data_device", :drop} in names(evs) and {"wl_data_device", :leave} in names(evs)
    assert {src, "wl_data_source", :dnd_drop_performed, []} in evs
    refute Enum.any?(evs, &match?({_, "wl_pointer", :button, _}, &1))
    assert Enum.any?(evs, &match?({_, "wl_pointer", :enter, _}, &1)), "the pointer comes back"
    c = c |> Client.request(offer, :finish, []) |> Client.request(offer, :destroy, [])
    {evs, c} = events(c)
    assert {src, "wl_data_source", :dnd_finished, []} in evs

    # Let go with nothing accepted: cancelled.
    {c, src2} = Client.create(c, ddm, :create_data_source, "wl_data_source")
    c = c |> Client.request(src2, :offer, ["text/plain"]) |> Client.request(src2, :set_actions, [1])
    Photon.input(ph, {:button, 0x110, true})
    {c, _} = Client.roundtrip(c)
    c = Client.request(c, dev, :start_drag, [src2, win.surface, nil, 2])
    {_evs, c} = events(c)
    Photon.input(ph, {:button, 0x110, false})
    {evs, _c} = events(c)
    assert {src2, "wl_data_source", :cancelled, []} in evs
    refute {"wl_data_device", :drop} in names(evs)
  end

  test "the clipboard: a program's copy reaches Lepton's clipboard, and Lepton's is offered to programs" do
    {_ph, _out, env} = start_photon()
    win = window(env, 200, 100, Render.px(0, 0, 255))
    {c, ddm} = Client.bind(win.c, "wl_data_device_manager", 3)
    {c, dev} = Client.create(c, ddm, :get_data_device, "wl_data_device", [:new, win.seat])
    {evs, c} = events(c)
    assert Enum.any?(evs, &match?({^dev, _, :selection, _}, &1)), "the focused window hears what the clipboard holds"

    # Copied in the program: Photon asks for the text and Lepton's clipboard gets it.
    {c, src} = Client.create(c, ddm, :create_data_source, "wl_data_source")
    c = c |> Client.request(src, :offer, ["text/html"]) |> Client.request(src, :offer, ["text/plain;charset=utf-8"]) |> Client.request(dev, :set_selection, [src, 1])
    {evs, c} = events_until(c, fn evs -> Enum.any?(evs, &match?({_, "wl_data_source", :send, _}, &1)) end)
    assert [{^src, _, :send, ["text/plain;charset=utf-8", fd]}] = for({_, "wl_data_source", :send, _} = e <- evs, do: e)
    assert [offer] = for({^dev, _, :data_offer, [o]} <- evs, do: o)
    assert {dev, "wl_data_device", :selection, [offer]} in evs
    assert for({^offer, _, :offer, [m]} <- evs, do: m) == ["text/html", "text/plain;charset=utf-8"]
    {:ok, out} = Lepton.Wayland.Conn.open_fd(fd, [:write])
    :ok = :file.write(out, "copied in Firefox ✓")
    :file.close(out)
    # (the text is complete when the received descriptor is closed too,
    # which takes Lepton.FD: inside Lepton, not on a Mac)
    if Lepton.FD.supported?(), do: assert(eventually(fn -> Lepton.Clipboard.get() == "copied in Firefox ✓" end))

    # Copied in Lepton (pbcopy, tmux, the editor): offered to the focused window, and pasted.
    Lepton.Clipboard.put("from pbcopy")
    {evs, c} = events(c)
    assert {src, "wl_data_source", :cancelled, []} in evs, "the program no longer has the clipboard"
    assert [offer2] = for({^dev, _, :data_offer, [o]} <- evs, do: o)
    assert {dev, "wl_data_device", :selection, [offer2]} in evs
    assert "text/plain;charset=utf-8" in for({^offer2, _, :offer, [m]} <- evs, do: m)
    path = Path.join(tmp_dir("paste"), "data")
    {:ok, f} = :file.open(String.to_charlist(path), [:raw, :binary, :read, :write])
    c = Client.request(c, offer2, :receive, ["text/plain;charset=utf-8", Lepton.Wayland.Conn.file_fd(f)])
    {c, _} = Client.roundtrip(c)
    assert eventually(fn -> File.read!(path) == "from pbcopy" end)
    :file.close(f)

    # The program's source goes away: the clipboard is empty for it.
    {c, src2} = Client.create(c, ddm, :create_data_source, "wl_data_source")
    c = c |> Client.request(src2, :offer, ["image/png"]) |> Client.request(dev, :set_selection, [src2, 2])
    {_evs, c} = events(c)
    c = Client.request(c, src2, :destroy, [])
    {evs, _c} = events(c)
    assert {dev, "wl_data_device", :selection, [nil]} in evs
  end

  test "window management: move by the title bar, close button, Alt+Return, Alt+Tab, Ctrl+Alt+Backspace" do
    me = self()
    {ph, _out, env} = start_photon(spawn: fn _ -> send(me, :spawned) end)
    a = window(env, 80, 40, Render.px(9, 9, 9))
    _b = window(env, 80, 40, Render.px(8, 8, 8))
    [%{title: "test window", focused: true}, %{focused: false, x: ax, y: ay}] = Photon.info(ph).windows

    # Drag A's title bar: it is raised, focused and moved.
    Photon.input(ph, {:abs, (ax + 20) / 639, (ay + 8) / 399})
    Photon.input(ph, {:button, 0x110, true})
    Photon.input(ph, {:motion, 30, 15})
    Photon.input(ph, {:button, 0x110, false})
    assert [%{focused: true, x: nx, y: ny}, %{focused: false}] = Photon.info(ph).windows
    assert {nx, ny} == {ax + 30, ay + 15}
    {evs, c} = events(a.c)
    assert Enum.any?(evs, &match?({_, "xdg_toplevel", :configure, [0, 0, <<4::native-32>>]}, &1))

    # The close button asks the client to close.
    {fw, _} = Render.frame_size(80, 40)
    Photon.input(ph, {:abs, (nx + fw - 10) / 639, (ny + 12) / 399})
    Photon.input(ph, {:button, 0x110, true})
    Photon.input(ph, {:button, 0x110, false})
    {evs, _c} = events(c)
    assert {a.top, "xdg_toplevel", :close, []} in evs

    # Alt+Tab focuses the other window.
    Photon.input(ph, {:key, 56, true})
    Photon.input(ph, {:key, 15, true})
    Photon.input(ph, {:key, 15, false})
    # Alt+Return opens a terminal.
    Photon.input(ph, {:key, 28, true})
    Photon.input(ph, {:key, 28, false})
    Photon.input(ph, {:key, 56, false})
    assert_receive :spawned, 1000
    assert [%{focused: true, x: bx}, %{x: ^nx}] = Photon.info(ph).windows
    assert bx != nx

    ref = Process.monitor(ph)
    for {k, down} <- [{29, true}, {56, true}, {14, true}], do: Photon.input(ph, {:key, k, down})
    assert_receive {:DOWN, ^ref, _, _, :normal}, 2000
  end

  test "the classic desktop: frames, taskbar, minimize and restore, maximize, Start menu, icons" do
    alias Lepton.Photon.WM.Classic
    me = self()
    {ph, out, env} = start_photon(wm: "classic", size: {640, 480}, spawn: fn opts -> send(me, {:spawned, opts}) end)
    # Clicked as UTM's mouse arrives through the SPICE agent: pixels on display 0.
    click = fn x, y ->
      Photon.input(ph, {:abs_px, x, y, 0})
      Photon.input(ph, {:button, 0x110, true})
      Photon.input(ph, {:button, 0x110, false})
      Photon.sync(ph)
    end

    # The teal desktop and the grey taskbar at the bottom.
    Photon.sync(ph)
    assert pixel_at(out, 300, 150) == Render.rgb("#008080")
    assert pixel_at(out, 320, 470) == Render.rgb("#c0c0c0")

    a = window(env, 100, 50, Render.px(1, 1, 1))
    _b = window(env, 100, 50, Render.px(2, 2, 2))
    [%{focused: true} = top, %{focused: false}] = Photon.info(ph).windows
    # The content sits inside the bevelled frame and below the navy title bar.
    {dx, dy} = Classic.content_offset()
    assert pixel_at(out, top.x + dx, top.y + dy) == Render.px(2, 2, 2)
    assert pixel_at(out, top.x + 10, top.y + 4) == Render.rgb("#000080")
    assert top.y + elem(Classic.frame_size(100, 50), 1) <= 480 - 28

    # The minimize button hides the window; the other one gets the keyboard.
    {fw, _} = Classic.frame_size(100, 50)
    click.(top.x + fw - 48, top.y + 10)
    assert [%{focused: true}, %{minimized: true, focused: false}] = Photon.info(ph).windows
    assert pixel_at(out, top.x + dx, top.y + dy) != Render.px(2, 2, 2)

    # Its taskbar button (the second) brings it back; clicking again minimizes it.
    click.(74 + 164 + 20, 470)
    assert [%{minimized: false, focused: true}, _] = Photon.info(ph).windows
    click.(74 + 164 + 20, 470)
    assert [_, %{minimized: true}] = Photon.info(ph).windows
    click.(74 + 164 + 20, 470)

    # The maximize button fills the work area above the taskbar.
    [top | _] = Photon.info(ph).windows
    click.(top.x + fw - 32, top.y + 10)
    evs = a.events ++ elem(events(a.c), 0)
    {bw, bh} = Classic.frame_size(0, 0)
    assert Enum.any?(evs, &match?({_, "xdg_toplevel", :configure, [w, h, _]} when w == 640 - bw and h == 480 - 28 - bh, &1)) or
             match?([%{maximized: true, x: 0, y: 0} | _], Photon.info(ph).windows)

    # Ctrl+Alt+J: the bottom half of the work area, above the taskbar; again: back.
    ctrl_alt_j = fn -> for {k, down} <- [{29, true}, {56, true}, {36, true}, {36, false}, {56, false}, {29, false}], do: Photon.input(ph, {:key, k, down}) end
    ctrl_alt_j.()
    Photon.sync(ph)
    assert Enum.any?(Photon.info(ph).windows, &match?(%{focused: true, tile: :bottom, x: 0, y: 226}, &1))
    ctrl_alt_j.()
    Photon.sync(ph)
    assert Enum.any?(Photon.info(ph).windows, &match?(%{focused: true, tile: nil, maximized: false, x: x} when x == top.x, &1))
    # (maximized again, as it was)
    click.(top.x + fw - 32, top.y + 10)

    # The Start menu: Firefox first, then Firefox (Tor), Terminal; Ctrl+Esc opens it too.
    # (its items 18 pixels high: at 24 or 20, it wouldn't fit on this short screen)
    menu_top = 480 - 28 - 428 + 2
    click.(20, 470)
    Photon.sync(ph)
    assert pixel_at(out, 100, 480 - 28 - 20) == Render.rgb("#c0c0c0")
    click.(80, menu_top + 3 + 9)
    assert_receive {:spawned, [app_id: _, app: "firefox", title: "Firefox"]}, 1000
    # Firefox (Tor), the second: Firefox through Tor (or what's missing for it)
    click.(20, 470)
    click.(80, menu_top + 3 + 18 + 9)
    assert_receive {:spawned, [app_id: _, tor_firefox: true, title: "Firefox (Tor)"]}, 1000
    click.(20, 470)
    click.(80, menu_top + 3 + 2 * 18 + 9)
    assert_receive {:spawned, [app_id: "lepton.term"]}, 1000
    # The Typst Editor, the fifth: le on a Typst file
    click.(20, 470)
    click.(80, menu_top + 3 + 4 * 18 + 9)
    assert_receive {:spawned, [app_id: _, command: "le --typst", title: "Typst Editor"]}, 1000
    # The Reader, the sixth: its window
    click.(20, 470)
    click.(80, menu_top + 3 + 5 * 18 + 9)
    assert_receive {:spawned, [app_id: "lepton.reader", reader: true, title: "Reader"]}, 1000
    # Wikipedia, the seventh: from a drive, in Firefox
    click.(20, 470)
    click.(80, menu_top + 3 + 6 * 18 + 9)
    assert_receive {:spawned, [app_id: _, wikipedia: true, title: "Wikipedia"]}, 1000
    # The Media Player, the ninth: play's folder view in a terminal window
    click.(20, 470)
    click.(80, menu_top + 3 + 8 * 18 + 9)
    assert_receive {:spawned, [app_id: _, command: "play", title: "Media Player"]}, 1000
    # Camera, the eleventh: the camera's window
    click.(20, 470)
    click.(80, menu_top + 3 + 10 * 18 + 9)
    assert_receive {:spawned, [app_id: "lepton.camera", camera: true, title: "Camera"]}, 1000
    # Photo, the twelfth: the pictures' window
    click.(20, 470)
    click.(80, menu_top + 3 + 11 * 18 + 9)
    assert_receive {:spawned, [app_id: "lepton.photo", photo: true, title: "Photo"]}, 1000
    # GIMP, the thirteenth: the app (installed first, in a terminal, if it isn't)
    click.(20, 470)
    click.(80, menu_top + 3 + 12 * 18 + 9)
    assert_receive {:spawned, [app_id: _, app: "gimp", title: "GIMP"]}, 1000
    # IRC, the fifteenth: irc in a terminal window
    click.(20, 470)
    click.(80, menu_top + 3 + 14 * 18 + 9)
    assert_receive {:spawned, [app_id: _, command: "irc", title: "IRC"]}, 1000
    # SNES, the sixteenth: the game chooser in a terminal window
    click.(20, 470)
    click.(80, menu_top + 3 + 15 * 18 + 9)
    assert_receive {:spawned, [app_id: _, command: "snes", title: "SNES"]}, 1000
    # Burn ISO, the seventeenth: burn in a terminal window
    click.(20, 470)
    click.(80, menu_top + 3 + 16 * 18 + 9)
    assert_receive {:spawned, [app_id: _, command: "burn", title: "Burn ISO"]}, 1000
    # Printers, the eighteenth: the chooser in a terminal window
    click.(20, 470)
    click.(80, menu_top + 3 + 17 * 18 + 9)
    assert_receive {:spawned, [app_id: _, command: "printers" <> _, title: "Printers"]}, 1000
    # Passwords, the nineteenth: the password manager's window
    click.(20, 470)
    click.(80, menu_top + 3 + 18 * 18 + 9)
    assert_receive {:spawned, [app_id: _, vault: true, title: "Passwords"]}, 1000
    # Monero, the twentieth: the wallet's window
    click.(20, 470)
    click.(80, menu_top + 3 + 19 * 18 + 9)
    assert_receive {:spawned, [app_id: "lepton.monero", monero: true, title: "Monero"]}, 1000
    for {k, down} <- [{29, true}, {1, true}, {1, false}, {29, false}], do: Photon.input(ph, {:key, k, down})
    Photon.sync(ph)
    assert pixel_at(out, 100, 480 - 28 - 20) == Render.rgb("#c0c0c0")

    # Double-clicking an icon opens it. (An emulated VM can be slow enough
    # to let the two clicks fall more than 400 ms apart: then once more,
    # after a pause, so the next pair isn't taken as a third click.)
    double = fn x, y ->
      Enum.any?(1..3, fn _ ->
        Process.sleep(450)
        click.(x, y)
        click.(x, y)
        receive do
          {:spawned, opts} -> send(self(), {:spawned, opts}); true
        after
          1000 -> false
        end
      end)
    end

    # The Text Editor icon (the third) opens le.
    click.(500, 300)
    assert double.(60, 12 + 2 * 76 + 20)
    assert_receive {:spawned, [app_id: _, command: "le", title: "Text Editor"]}, 1000
    # ... SNES (the eleventh: at the top of the third column, each holding
    # five above this screen's taskbar), Burn ISO below it, then Passwords.
    assert Classic.icon_rect(10, 480) == {252, 12, 112, 56}
    assert Classic.icon_rect(8, 400) == {252, 12, 112, 56}
    assert double.(300, 12 + 20)
    assert_receive {:spawned, [app_id: _, command: "snes", title: "SNES"]}, 1000
    # (their left edge: a test window covers the rest)
    assert double.(258, 12 + 76 + 20)
    assert_receive {:spawned, [app_id: _, command: "burn", title: "Burn ISO"]}, 1000
    assert double.(258, 12 + 2 * 76 + 20)
    assert_receive {:spawned, [app_id: _, vault: true, title: "Passwords"]}, 1000
    # ... Monero below that, and the Camera.
    assert double.(258, 12 + 3 * 76 + 20)
    assert_receive {:spawned, [app_id: "lepton.monero", monero: true, title: "Monero"]}, 1000
    assert double.(258, 12 + 4 * 76 + 20)
    assert_receive {:spawned, [app_id: _, camera: true, title: "Camera"]}, 1000
    # ... Photo, after the Camera: at the top of the fourth column.
    assert Classic.icon_rect(15, 480) == {372, 12, 112, 56}
    # The Reader (the fifth, at the bottom of the first column): its window.
    assert double.(60, 12 + 4 * 76 + 20)
    assert_receive {:spawned, [app_id: "lepton.reader", reader: true, title: "Reader"]}, 1000

    # Exit Desktop... quits.
    ref = Process.monitor(ph)
    click.(20, 470)
    click.(80, 480 - 28 - 10)
    assert_receive {:DOWN, ^ref, _, _, :normal}, 2000
  end

  test "the classic search (Ctrl+Alt+Space): apps and windows; an open app's window is focused, not opened again" do
    alias Lepton.Photon.WM.Classic
    me = self()
    {ph, out, env} = start_photon(wm: "classic", size: {640, 480}, spawn: fn opts -> send(me, {:spawned, opts}) end)
    keys = fn codes -> for code <- codes, down <- [true, false], do: Photon.input(ph, {:key, code, down}) end
    search = fn -> for {k, down} <- [{29, true}, {56, true}, {57, true}, {57, false}, {56, false}, {29, false}], do: Photon.input(ph, {:key, k, down}) end
    spot = fn -> Photon.sync(ph); :sys.get_state(ph).wm_state.spot end

    # A "System Monitor" (its app id, as the desktop opens it), then another window on top.
    mon = window(env, 100, 50, Render.px(1, 1, 1))
    Client.request(mon.c, mon.top, :set_app_id, ["lepton.system-monitor"])
    _other = window(env, 100, 50, Render.px(2, 2, 2))
    Photon.sync(ph)
    focused = fn -> Enum.find(Photon.info(ph).windows, & &1.focused).app_id end
    assert focused.() == nil

    # Which: the open window as its app, not a second System Monitor; the rest by name.
    info = [%{key: :k, title: "top - 3 tasks", app_id: "lepton.system-monitor"}]
    assert [%{label: "System Monitor", detail: "top - 3 tasks", action: {:focus, :k}}] = Classic.spot_items(info, "system")
    assert [%{label: "Media Player", action: {:spawn, [app_id: "lepton.media-player", command: "play", title: "Media Player"]}}] = Classic.spot_items(info, "media")
    assert [%{label: "Text Editor"} | _] = Classic.spot_items(info, "te")
    assert [%{label: "Firefox"}, %{label: "Firefox (Tor)"} | _] = Classic.spot_items(info, "ffx")
    assert Classic.spot_items(info, "zzz") == []
    assert Enum.count(Classic.spot_items(info, ""), &(&1.label == "System Monitor")) == 1

    # Ctrl+Alt+Space, "syst", Return: the System Monitor's window comes forward.
    search.()
    assert %{query: ""} = spot.()
    Photon.sync(ph)
    assert pixel_at(out, 320, 480 * 0 + div(480 - 28, 5) + 3) == Render.rgb("#c0c0c0")
    keys.([31, 21, 31, 20])
    assert %{query: "syst"} = spot.()
    keys.([28])
    assert spot.() == nil
    assert focused.() == "lepton.system-monitor"
    refute_received {:spawned, _}

    # "media", Down/Up, Backspace, Return: opens the Media Player.
    search.()
    keys.([50, 18, 32, 23, 30, 30, 14])
    assert %{query: "media"} = spot.()
    keys.([108, 103, 28])
    assert_receive {:spawned, [app_id: "lepton.media-player", command: "play", title: "Media Player"]}, 1000

    # Esc closes it; so does Ctrl+Alt+Space again, and a click outside it.
    search.()
    keys.([1])
    assert spot.() == nil
    search.()
    search.()
    assert spot.() == nil
    search.()
    Photon.input(ph, {:abs_px, 5, 5, 0})
    Photon.input(ph, {:button, 0x110, true})
    Photon.input(ph, {:button, 0x110, false})
    assert spot.() == nil

    # A click on a result opens it (the first, with nothing typed: the open windows).
    search.()
    keys.([31, 21, 31])
    {x, y} = {div(640 - 480, 2) + 100, div(480 - 28, 5) + 36 + 5}
    Photon.input(ph, {:abs_px, x, y, 0})
    Photon.input(ph, {:button, 0x110, true})
    Photon.input(ph, {:button, 0x110, false})
    assert spot.() == nil
    refute_received {:spawned, _}
  end

  # A window's process killed (not closed): its connection goes with it,
  # and its window off the screen. (Its reader held the socket open: a
  # media player's window stayed, dead, after its video ended.)
  test "a client whose process is killed: its connection closes, and Photon drops it" do
    {ph, _out, env} = start_photon()
    me = self()

    owner =
      spawn(fn ->
        {:ok, _c} = Lepton.Wayland.Client.connect(Path.join(env["XDG_RUNTIME_DIR"], env["WAYLAND_DISPLAY"]))
        send(me, :connected)
        Process.sleep(:infinity)
      end)

    assert_receive :connected, 2000
    assert Enum.any?(1..30, fn _ -> Photon.info(ph).clients == 1 || (Process.sleep(50) && false) end)
    Process.exit(owner, :kill)
    assert Enum.any?(1..40, fn _ -> Photon.info(ph).clients == 0 || (Process.sleep(50) && false) end)
  end

  # IRC's notices: a click brings its window forward, by its title.
  test "activate: the window with a title comes forward and gets the keyboard" do
    {ph, _out, env} = start_photon(wm: "classic")
    a = window(env, 100, 50, Render.px(1, 1, 1))
    _b = window(env, 100, 50, Render.px(2, 2, 2))
    _ = a.c |> Client.request(a.top, :set_title, ["IRC: #elixir"]) |> Client.request(a.surface, :commit, [])
    assert eventually(fn -> Enum.any?(Photon.info(ph).windows, &(&1.title == "IRC: #elixir" and not &1.focused)) end)
    assert Photon.activate(ph, "IRC: #elixir") == :ok
    assert [%{title: "IRC: #elixir", focused: true} | _] = Enum.sort_by(Photon.info(ph).windows, &(not &1.focused))
    assert Photon.activate(ph, "nothing like it") == :none
  end

  test "the classic desktop's emoji picker: categories, typed into text fields and terminals, else copied" do
    alias Lepton.Photon.WM.Classic

    # Beside the speaker, before the clock; it opens and closes the picker.
    s = Classic.init(640, 400, [{0, 0, 640, 400}])
    tray = Classic.tray(s)
    assert tray.emoji == tray.speaker + 20
    assert {:handled, %{emoji: %{tab: 0}} = open, []} = Classic.click(s, [], {tray.emoji + 6, 390}, 0x110, false)
    assert {_below, [_taskbar, _picker]} = Classic.layers(open, [])
    assert {:handled, %{emoji: nil}, []} = Classic.click(open, [], {tray.emoji + 6, 390}, 0x110, false)

    # Every emoji is one code point the font draws, two cells wide.
    for {_, list} <- Classic.emoji(), e <- list do
      assert [cp] = String.to_charlist(e)
      assert Font.has?(cp) and Font.char_width(cp) == 16 and Lepton.Width.wide?(cp), "U+#{Integer.to_string(cp, 16)}"
    end

    # Tabs pick the category; the pointer over an emoji shows it; a click types it.
    {x, y, _, _} = Classic.emoji_rect(open)
    cell = fn i -> {x + 8 + rem(i, 10) * 24 + 12, y + 56 + div(i, 10) * 24 + 12} end
    assert {:handled, %{emoji: %{tab: 2}} = nature, []} = Classic.click(open, [], {x + 8 + 2 * 28 + 10, y + 36}, 0x110, false)
    [first | _] = Classic.emoji() |> Enum.at(2) |> elem(1)
    assert {:handled, _, [{:type, ^first}]} = Classic.click(nature, [], cell.(0), 0x110, false)
    assert %{emoji: %{hover: 11}} = Classic.motion(nature, [], cell.(11))
    assert %{emoji: %{status: "Typed " <> ^first}} = Classic.typed(nature, :typed, first)
    # Clicking elsewhere closes it.
    assert {_, %{emoji: nil}, _} = Classic.click(open, [], {100, 100}, 0x110, false)

    # In Photon: a terminal window types the emoji as it comes.
    {ph, _out, env} = start_photon(wm: "classic")
    click = fn {px, py} ->
      Photon.input(ph, {:abs_px, px, py, 0})
      Photon.input(ph, {:button, 0x110, true})
      Photon.input(ph, {:button, 0x110, false})
      Photon.sync(ph)
    end

    {:ok, term} = Photon.Term.start(env: env, user: "root", size: {10, 40})
    assert eventually(fn -> match?([%{app_id: "lepton.term", focused: true}], Photon.info(ph).windows) end)
    click.({tray.emoji + 6, 390})
    click.(cell.(0))
    assert eventually(fn -> Lepton.Screen.text(:sys.get_state(term).screen) =~ "😀" end)
    GenServer.stop(term)
    assert eventually(fn -> Photon.info(ph).windows == [] end)

    # A program with no text field on: the emoji goes to the clipboard.
    win = window(env, 100, 60, Render.px(0, 0, 255))
    {c, tim} = Client.bind(win.c, "zwp_text_input_manager_v3", 1)
    {c, ti} = Client.create(c, tim, :get_text_input, "zwp_text_input_v3", [:new, win.seat])
    {_, c} = events(c)
    Lepton.Clipboard.put("before")
    click.(cell.(1))
    assert Lepton.Clipboard.get() == "😁"
    {evs, c} = events(c)
    refute Enum.any?(evs, &match?({^ti, _, :commit_string, _}, &1))

    # With one on, it is committed there.
    c = c |> Client.request(ti, :enable, []) |> Client.request(ti, :commit, [])
    {c, _} = Client.roundtrip(c)
    click.(cell.(2))
    {evs, _c} = events(c)
    assert {ti, "zwp_text_input_v3", :commit_string, ["😂"]} in evs
    assert Lepton.Clipboard.get() == "😁"
  end

  test "the terminal: a shell in a window, typed into through the compositor" do
    {ph, out, env} = start_photon()
    {:ok, term} = Photon.Term.start(env: env, user: "root", size: {10, 40})
    ref = Process.monitor(term)
    assert eventually(fn -> match?([%{app_id: "lepton.term", width: 328, height: 168}], Photon.info(ph).windows) end)

    # "echo hi" RET
    for code <- [18, 46, 35, 24, 57, 35, 23, 28] do
      Photon.input(ph, {:key, code, true})
      Photon.input(ph, {:key, code, false})
    end

    assert eventually(fn -> Lepton.Screen.text(:sys.get_state(term).screen) =~ ~r/echo hi\n+hi\n/ end)

    # Ctrl+Shift+V pastes the clipboard. The shell asks for bracketed paste:
    # the lines arrive as text in the command line, and nothing runs until Return.
    assert eventually(fn -> :sys.get_state(term).screen.bracketed_paste end)
    Lepton.Clipboard.put("echo pasted-$((6*7))\necho second-$((2+3))\n")
    for {code, down} <- [{29, true}, {42, true}, {47, true}, {47, false}, {42, false}, {29, false}], do: Photon.input(ph, {:key, code, down})
    assert eventually(fn -> Lepton.Screen.text(:sys.get_state(term).screen) =~ "echo second-$((2+3))" end)
    Process.sleep(300)
    refute Lepton.Screen.text(:sys.get_state(term).screen) =~ "pasted-42"
    Photon.input(ph, {:key, 28, true})
    Photon.input(ph, {:key, 28, false})
    assert eventually(fn -> Lepton.Screen.text(:sys.get_state(term).screen) =~ ~r/\npasted-42\n+second-5\n/ end)

    # Shift+Enter: a new line in the command (ESC RET, as Alt+Enter), not run until Return.
    type = fn codes -> for code <- codes, down <- [true, false], do: Photon.input(ph, {:key, code, down}) end
    # "echo x1" Shift+Enter "echo y2" (x 45, y 21, 1 2, 2 3)
    type.([18, 46, 35, 24, 57, 45, 2])
    for {code, down} <- [{42, true}, {28, true}, {28, false}, {42, false}], do: Photon.input(ph, {:key, code, down})
    type.([18, 46, 35, 24, 57, 21, 3])
    assert eventually(fn -> Lepton.Screen.text(:sys.get_state(term).screen) =~ ~r/echo x1\n+echo y2/ end)
    refute Lepton.Screen.text(:sys.get_state(term).screen) =~ ~r/^x1$/m
    type.([28])
    assert eventually(fn -> Lepton.Screen.text(:sys.get_state(term).screen) =~ ~r/\nx1\n+y2\n/ end)
    Photon.sync(ph)
    # The text is on the screen: some pixel in the window is the foreground colour.
    [%{x: x, y: y}] = Photon.info(ph).windows
    {cx, cy} = Render.content_origin(x, y)
    assert Output.read(out, cx, cy, 328, 168) =~ Photon.Term.colors("") |> elem(0)

    # Dragging the bottom-right corner resizes the terminal in whole cells.
    {fw, fh} = Render.frame_size(328, 168)
    Photon.input(ph, {:abs, (x + fw - 3) / 639, (y + fh - 3) / 399})
    Photon.input(ph, {:button, 0x110, true})
    # (85 by 40 pixels, to a place: a relative motion is scaled by the
    # machine's mouse speed, and failed where it wasn't the default)
    Photon.input(ph, {:abs, (x + fw - 3 + 85) / 639, (y + fh - 3 + 40) / 399})
    Photon.input(ph, {:button, 0x110, false})
    assert eventually(fn -> match?([%{width: 408, height: 200}], Photon.info(ph).windows) end)
    assert %{rows: 12, cols: 50} = :sys.get_state(term)

    # "exit" RET: the shell ends and the window closes.
    for code <- [18, 45, 23, 20, 28] do
      Photon.input(ph, {:key, code, true})
      Photon.input(ph, {:key, code, false})
    end

    assert_receive {:DOWN, ^ref, _, _, _}, 5000
    assert eventually(fn -> Photon.info(ph).windows == [] end)
  end

  test "the terminal's mouse: reports for a program that asks (SGR, or the old form), at the cell under the pointer" do
    {ph, _out, env} = start_photon()
    {:ok, term} = Photon.Term.start(env: env, user: "root", size: {10, 40}, command: "sleep 60")
    tty = :sys.get_state(term).tty
    assert eventually(fn -> match?([%{focused: true}], Photon.info(ph).windows) end)
    [%{x: x, y: y}] = Photon.info(ph).windows
    {cx, cy} = Render.content_origin(x, y)
    # The middle of cell (col, row): 4 pixels of margin, cells 8x16.
    at = fn col, row -> Photon.input(ph, {:abs, (cx + 4 + col * 8 + 3) / 639, (cy + 4 + row * 16 + 7) / 399}) end
    keys = fn n -> for _ <- 1..n, do: Lepton.TTY.read_key(tty, 2000) end
    Lepton.TTY.set_mode(tty, :raw)

    # Nothing until a program asks.
    at.(1, 1)
    Photon.input(ph, {:button, 0x110, true})
    Photon.input(ph, {:button, 0x110, false})
    assert Lepton.TTY.read_key(tty, 300) == :timeout

    # Presses, drags (1002) and releases, in SGR form (1006); the wheel
    # (turned down: with natural scrolling, the default, that scrolls up).
    Lepton.TTY.write(tty, "\e[?1002;1006h")
    assert eventually(fn -> match?(%{mouse: :drag, mouse_sgr: true}, :sys.get_state(term).screen) end)
    at.(2, 1)
    Photon.input(ph, {:button, 0x110, true})
    at.(3, 1)
    at.(4, 1)
    Photon.input(ph, {:button, 0x110, false})
    Photon.input(ph, {:wheel, 1})
    wheel = if Lepton.Keyboard.scroll() == :natural, do: :wheel_up, else: :wheel_down
    assert keys.(5) == [{:mouse, :press, :left, 2, 1, ""}, {:mouse, :drag, :left, 3, 1, ""}, {:mouse, :drag, :left, 4, 1, ""}, {:mouse, :release, :left, 4, 1, ""}, {:mouse, :press, wheel, 4, 1, ""}]

    # Without 1006, the old form (ESC [ M and three bytes); with 1000, no drags.
    Lepton.TTY.write(tty, "\e[?1006l\e[?1000h")
    assert eventually(fn -> match?(%{mouse: :press, mouse_sgr: false}, :sys.get_state(term).screen) end)
    at.(0, 0)
    Photon.input(ph, {:button, 0x111, true})
    at.(1, 0)
    Photon.input(ph, {:button, 0x111, false})
    assert keys.(2) == [{:mouse, :press, :right, 0, 0, ""}, {:mouse, :release, :none, 1, 0, ""}]
    Lepton.TTY.write(tty, "\e[?1000l")
    Process.exit(term, :kill)
  end

  test "the terminal's text size: Ctrl+= and Ctrl++ bigger, Ctrl+- smaller, Ctrl+0 back; the window keeps its size" do
    {ph, out, env} = start_photon()
    on_exit(fn -> :persistent_term.erase({Photon.Term, :text_size}) end)
    {:ok, term} = Photon.Term.start(env: env, user: "root", size: {10, 40})
    assert eventually(fn -> match?([%{app_id: "lepton.term", width: 328, height: 168}], Photon.info(ph).windows) end)
    # "echo hi" RET
    for code <- [18, 46, 35, 24, 57, 35, 23, 28], down <- [true, false], do: Photon.input(ph, {:key, code, down})
    assert eventually(fn -> Lepton.Screen.text(:sys.get_state(term).screen) =~ ~r/echo hi\n+hi\n/ end)

    ctrl = fn codes -> for {code, down} <- [{29, true}] ++ Enum.flat_map(codes, &[{&1, true}, {&1, false}]) ++ [{29, false}], do: Photon.input(ph, {:key, code, down}) end
    size = fn -> st = :sys.get_state(term); {st.text_size, st.rows, st.cols} end

    # Ctrl+=: Terminus 10x18, as many cells as fit the 320x160 of text.
    ctrl.([13])
    assert eventually(fn -> size.() == {18, 8, 32} end)
    assert eventually(fn -> match?([%{width: 328, height: 152}], Photon.info(ph).windows) end)
    assert Photon.Term.text_size() == 18
    # Ctrl++ (Ctrl+Shift+=), twice: 22 pixels (11 wide).
    for _ <- 1..2, do: for({code, down} <- [{29, true}, {42, true}, {13, true}, {13, false}, {42, false}, {29, false}], do: Photon.input(ph, {:key, code, down}))
    assert eventually(fn -> size.() == {22, 7, 29} end)
    # The text is drawn at that size, and nothing was typed into the shell.
    Photon.sync(ph)
    [%{x: x, y: y}] = Photon.info(ph).windows
    {cx, cy} = Render.content_origin(x, y)
    assert Output.read(out, cx, cy, 323, 162) =~ Photon.Term.colors("") |> elem(0)
    refute Lepton.Screen.text(:sys.get_state(term).screen) =~ "C-"

    # Ctrl+0: 16 again, in the window's first size; Ctrl+- to 14, and no smaller.
    ctrl.([11])
    assert eventually(fn -> size.() == {16, 10, 40} end)
    assert eventually(fn -> match?([%{width: 328, height: 168}], Photon.info(ph).windows) end)
    ctrl.([12, 12])
    assert eventually(fn -> size.() == {14, 11, 40} end)
    # The shell was told: its terminal is 11 rows of 40.
    for code <- [31, 20, 20, 21, 57, 31, 23, 44, 18, 28], down <- [true, false], do: Photon.input(ph, {:key, code, down})
    assert eventually(fn -> Lepton.Screen.text(:sys.get_state(term).screen) =~ "\n11 40\n" end)

    # A new window opens at the size last chosen.
    Process.exit(term, :kill)
    {:ok, term2} = Photon.Term.start(env: env, user: "root")
    assert eventually(fn -> match?(%{text_size: 14, rows: 32, cols: 96}, :sys.get_state(term2)) end)
    Process.exit(term2, :kill)
  end

  test "closing a terminal window stops what runs in it (as System Monitor's top)" do
    {ph, _out, env} = start_photon()
    # (top needs Linux's /proc: sleep is a command the shell starts too)
    {:ok, term} = Photon.Term.start(env: env, user: "root", size: {10, 40}, command: "sleep 600", title: "System Monitor")
    ref = Process.monitor(term)
    tty = :sys.get_state(term).tty
    on_tty = fn -> Enum.filter(Lepton.Proc.list(), &(&1.tty == tty)) end
    # The shell running the command, and the command.
    assert eventually(fn -> length(on_tty.()) >= 2 end)
    procs = on_tty.()
    # The window is on the desktop and has the keyboard: Alt+F4 goes to the
    # focused window, so pressed before that, it closes nothing.
    assert eventually(fn -> match?([%{title: "System Monitor", focused: true}], Photon.info(ph).windows) end)

    # Alt+F4 closes the window.
    for {code, down} <- [{56, true}, {62, true}, {62, false}, {56, false}], do: Photon.input(ph, {:key, code, down})
    assert_receive {:DOWN, ^ref, _, _, _}, 5000
    assert eventually(fn -> on_tty.() == [] end)
    refute Enum.any?(procs, &Process.alive?(&1.beam))
  end

  test "screens: displays side by side, or mirrored and scaled to fit" do
    out = fn w, h -> %Output{path: "d#{w}", width: w, height: h, stride: w * 4} end
    [a, b, c] = [out.(640, 400), out.(320, 200), out.(1280, 1000)]
    px = for i <- 0..9, into: <<>>, do: <<i, 0, 0, 255>>

    ext = Screen.new([a, b])
    assert {ext.width, ext.height} == {960, 400}
    assert Screen.rects(ext) == [{0, 0, 640, 400}, {640, 0, 320, 200}]
    assert Screen.rect_at(ext, {700, 10}) == {640, 0, 320, 200}
    assert Screen.rect_at(ext, {700, 300}) == {0, 0, 640, 400}
    [da, db] = ext.displays
    # A row across the boundary is split between the displays.
    row = {635, 5, px}
    assert Screen.place(da, row) == [{635, 5, binary_part(px, 0, 20)}]
    assert Screen.place(db, row) == [{0, 5, binary_part(px, 20, 20)}]
    # Below the second display's bottom: on the primary only.
    assert Screen.place(db, {640, 250, px}) == []

    mir = Screen.new([a, b, c], :mirror)
    assert {mir.width, mir.height} == {640, 400}
    assert Screen.rects(mir) == [{0, 0, 640, 400}]
    [ma, mb, mc] = mir.displays
    assert Screen.place(ma, {0, 3, px}) == [{0, 3, px}]
    # Half size: every other pixel, every other row.
    assert Screen.place(mb, {0, 4, px}) == [{0, 2, <<0, 0, 0, 255, 2, 0, 0, 255, 4, 0, 0, 255, 6, 0, 0, 255, 8, 0, 0, 255>>}]
    assert Screen.place(mb, {0, 5, px}) == []
    # Twice the size, centred (1280x800 in 1280x1000): each pixel twice, each row twice.
    doubled = for <<p::binary-4 <- binary_part(px, 0, 8)>>, into: <<>>, do: p <> p
    assert Screen.place(mc, {0, 1, binary_part(px, 0, 8)}) == [{0, 102, doubled}, {0, 103, doubled}]
  end

  test "screens: a taller display is used whole, the pointer keeps to what shows, each display's scale" do
    out = fn w, h, pct -> %Output{path: "d#{w}", width: w, height: h, stride: w * 4, scale: pct} end

    # The desktop is as high as the tallest display.
    s = Screen.new([out.(2560, 1600, 100), out.(3840, 2160, 100)])
    assert {s.width, s.height} == {6400, 2160}
    assert Screen.rects(s) == [{0, 0, 2560, 1600}, {2560, 0, 3840, 2160}]
    px = <<1, 2, 3, 255>>
    assert Screen.place(List.last(s.displays), {2560, 2159, px}) == [{0, 2159, px}]
    # Below the first one nothing shows: the pointer stays on the nearest display.
    assert Screen.clamp(s, {100.5, 1700}) == {100.5, 1599}
    assert Screen.clamp(s, {2550, 2000}) == {2560, 2000}
    assert Screen.clamp(s, {-5, -5}) == {0, 0}
    # (between two displays it isn't held back: a slow mouse gets across)
    assert Screen.clamp(s, {2559.7, 10}) == {2559.7, 10}

    # Scales: half the size is twice the desktop; a monitor pixel as a point of it.
    s = Screen.rescale(s, 1, 50)
    assert Screen.rects(s) == [{0, 0, 2560, 1600}, {2560, 0, 7680, 4320}]
    assert Screen.from_display(s, 1, {100, 50}) == {2760.0, 100.0}
    s = Screen.new([out.(2560, 1600, 200), out.(1921, 1080, 150)])
    assert Screen.rects(s) == [{0, 0, 1280, 800}, {1280, 0, 1281, 720}]
    # Mirrored, the first one's: the others show its picture as big as fits.
    s = Screen.relayout(s, :mirror)
    assert {s.width, s.height} == {1280, 800}
    assert [%{scale: {2, 1}, origin: {0, 0}}, %{scale: {27, 20}, origin: {96, 0}}] = s.displays
  end

  test "a second display taller than the first, at another scale: windows fill it and go along with it" do
    dir = runtime_dir()
    second = Output.file(Path.join(dir, "fb1"), 1280, 800)
    scales = Path.join(dir, "displays")
    {ph, out, env} = start_photon(displays: [second], scales: scales)
    assert Photon.info(ph).output == {1920, 800}
    Photon.sync(ph)
    assert pixel_at(out, 0, 399) == pixel_at(second, 0, 799), "the background, to the bottom of both"

    red = Render.px(200, 0, 0)
    a = window(env, 60, 40, red)
    {bw, bh} = Render.frame_size(0, 0)
    key = fn mods, code -> for {k, d} <- Enum.map(mods, &{&1, true}) ++ [{code, true}, {code, false}] ++ Enum.map(mods, &{&1, false}), do: Photon.input(ph, {:key, k, d}) end
    told = fn c, size ->
      {evs, c} = events(c)
      assert Enum.any?(evs, fn {id, _, :configure, [w, h, _]} -> id == a.top and [w, h] == size; _ -> false end), inspect({size, evs})
      c
    end

    # To the second display, its bottom half: down to its last row.
    key.([56, 42], 106)
    key.([29, 56], 36)
    c = told.(a.c, [1280 - bw, 400 - bh])
    assert [%{x: 640, y: 400, tile: :bottom}] = Photon.info(ph).windows

    if match?({:ok, _}, Lepton.FD.syscall(172, [])) do
      # At 50% the display shows 2560x1600 of the desktop.
      assert {:ok, %{displays: [%{scale: 100}, %{scale: 50, desktop: {2560, 1600}, x: 640}]}} = Photon.display_scale(ph, 1, 50)
      assert Photon.info(ph).output == {3200, 1600}
      c = told.(c, [2560 - bw, 800 - bh])
      assert [%{x: 640, y: 800}] = Photon.info(ph).windows
      assert File.read!(scales) == "scale fb1 50\n"

      # Back to its own size: its content, at half size, in the right place; a screenshot has it whole.
      key.([29, 56], 36)
      _ = told.(c, [60, 40])
      Photon.sync(ph)
      [%{x: x, y: y}] = Photon.info(ph).windows
      assert x >= 640
      {cx, cy} = Render.content_origin(x, y)
      assert pixel_at(second, div(cx - 640 + 30, 2), div(cy + 20, 2)) == red
      {w, h, data} = Photon.frame(ph, {:rect, cx, cy, 60, 40})
      assert {w, h} == {60, 40}
      assert IO.iodata_to_binary(data) == :binary.copy(red, 60 * 40)

      # The first display twice as big isn't possible (too small a desktop is left)...
      assert {:error, "200% would leave a desktop of only 320x200" <> _} = Photon.display_scale(ph, 0, 200)
      assert {:error, "a scale is from 50% to 300%"} = Photon.display_scale(ph, 0, 10)
      assert {:error, "no display 3"} = Photon.display_scale(ph, 2, 100)
      # ... at 50%, the window moves along with the second display.
      assert {:ok, _} = Photon.display_scale(ph, 0, 50)
      assert [%{x: x2, y: ^y}] = Photon.info(ph).windows
      assert x2 == x + 640
      # The pointer, by the display's own pixels (the SPICE agent's mouse).
      Photon.input(ph, {:abs_px, 100, 50, 1})
      assert %{pointer: {1480.0, 100.0}} = Photon.info(ph)
      Photon.stop(ph)

      # Started again, each display has its scale back.
      {:ok, ph} = Photon.start(output: out, displays: [second], scales: scales, socket: Path.join(dir, "wayland-1"))
      assert %{displays: [%{scale: 50}, %{scale: 50, x: 1280}]} = Photon.displays(ph)
      assert {:ok, _} = Photon.display_scale(ph, 0, 100)
      assert File.read!(scales) == "scale fb1 50\n"
      Photon.stop(ph)
    end
  end

  test "classic on displays of different sizes: the taskbar on the first only, menus on the pointer's" do
    alias Lepton.Photon.WM.Classic
    first = {0, 0, 1280, 800}
    second = {1280, 0, 1920, 1080}
    s = Classic.init(3200, 1080, [first, second])
    assert {0, 0, 1280, h} = Classic.work_area(s, first)
    assert h < 800
    assert Classic.work_area(s, second) == second
    {_, [bar]} = Classic.layers(s, [])
    assert {bar.x, bar.y, bar.w} == {0, h, 1280}

    menu = fn at ->
      {s, _} = Classic.desktop_menu(s, [], at)
      s.context
    end

    # Near the second display's bottom right corner, and the first one's right edge.
    m = menu.({3190, 1070})
    assert m.x + m.w <= 3200 and m.x > 1280 and m.y + m.h <= 1080 and m.y > h
    m = menu.({1270, 780})
    assert m.x + m.w <= 1280 and m.y + m.h <= h
  end

  # After a restart, the classic desktop opens the apps that had windows
  # (Lepton.Commands.Desktop.restore_windows/4); each window goes back.
  test "app windows after a restart: on their display, where they were, maximized or fullscreen" do
    dir = runtime_dir()
    second = Output.file(Path.join(dir, "fb1"), 320, 200)
    {ph, _out, env} = start_photon(displays: [second])
    {bw, bh} = Render.frame_size(0, 0)
    red = Render.px(200, 0, 0)
    base = %{tile: nil, maximized: false, fullscreen: false, minimized: false}

    Photon.expect(ph, [
      # (stack: bottom to top; the focus was the terminal's, though it's not the last to open)
      Map.merge(base, %{app_id: "lepton.term", display: second.path, x: 30, y: 20, width: 100, height: 50, stack: 2, focused: true}),
      # (a display that's gone: the primary)
      Map.merge(base, %{app_id: "lepton.text-editor", display: "/dev/fb9", x: 10, y: 10, width: 200, height: 100, maximized: true, tile: :left, stack: 0}),
      Map.merge(base, %{app_id: "firefox", display: second.path, x: 5, y: 5, width: 150, height: 80, fullscreen: true, stack: 1})
    ])

    # (not expected: where new windows go)
    _other = window(env, 40, 30, red, "wl_shm", "lepton.other")
    a = window(env, 60, 40, red, "wl_shm", "lepton.term")
    evs = a.events ++ elem(events(a.c), 0)
    assert Enum.any?(evs, fn {id, _, :configure, [w, h, _]} -> id == a.top and [w, h] == [100, 50]; _ -> false end)
    b = window(env, 60, 40, red, "wl_shm", "lepton.text-editor")
    evs = b.events ++ elem(events(b.c), 0)
    assert Enum.any?(evs, fn {id, _, :configure, [w, h, _]} -> id == b.top and [w, h] == [320 - bw, 400 - bh]; _ -> false end)
    f = window(env, 60, 40, red, "wl_shm", "firefox")
    evs = f.events ++ elem(events(f.c), 0)
    assert Enum.any?(evs, fn {id, _, :configure, [w, h, _]} -> id == f.top and [w, h] == [320, 200]; _ -> false end)

    by_app = fn -> Map.new(Photon.info(ph).windows, &{&1.app_id, &1}) end
    assert %{x: 670, y: 20, maximized: false} = by_app.()["lepton.term"]
    assert %{x: 0, y: 0, maximized: true, tile: :left} = by_app.()["lepton.text-editor"]
    assert %{x: 640, y: 0, fullscreen: true} = by_app.()["firefox"]
    # stacked as they were (top first), the focus where it was
    assert Enum.map(Photon.info(ph).windows |> Enum.filter(&(&1.kind == :toplevel)), & &1.app_id) == ["lepton.term", "firefox", "lepton.text-editor", "lepton.other"]
    assert %{focused: true} = by_app.()["lepton.term"]
    # a second window of the app: placed as new windows are
    window(env, 60, 40, red, "wl_shm", "lepton.term")
    assert Enum.count(Photon.info(ph).windows, &(&1.app_id == "lepton.term" and &1.x == 670)) == 1

    # what's kept for the next restart: each where it goes back to
    session = Photon.session(ph) |> Enum.reverse() |> Map.new(&{&1.app_id, &1})
    assert %{display: d2, x: 30, y: 20, maximized: false} = session["lepton.term"]
    assert d2 == second.path
    assert %{display: d1, x: 10, y: 10, width: 200, height: 100, maximized: true, tile: :left} = session["lepton.text-editor"]
    assert d1 != second.path
    assert %{display: ^d2, x: 5, y: 5, width: 150, height: 80, fullscreen: true} = session["firefox"]
    # (the second terminal, opened since, is on top with the focus)
    assert %{stack: 4, focused: true} = Photon.session(ph) |> List.last()
    assert %{stack: 3, focused: false} = session["lepton.term"]
    assert %{stack: 1} = session["lepton.text-editor"]

    # saved, then opened again at the next start: Firefox once (it brings its windows back)
    ctx = %Lepton.Ctx{env: %{"HOME" => tmp_dir("winhome")}}
    alias Lepton.Commands.Desktop
    Desktop.save_windows(ctx, Photon.session(ph) ++ [session["firefox"]])
    me = self()
    open = fn o -> send(me, {:opened, o}) end
    assert Desktop.restore_windows(ctx, "photon", ph, open) == 0
    assert Desktop.restore_windows(ctx, "classic", ph, open) == 5
    opened = Stream.repeatedly(fn -> receive do {:opened, o} -> o[:app_id] after 200 -> nil end end) |> Enum.take_while(& &1) |> Enum.sort()
    assert opened == ["firefox", "lepton.term", "lepton.term", "lepton.text-editor"]
    # (once)
    assert Desktop.restore_windows(ctx, "classic", ph, open) == 0
  end

  test "two displays: the desktop extends across them, maximize fills one, mirror copies" do
    dir = runtime_dir()
    second = Output.file(Path.join(dir, "fb1"), 320, 200)
    {ph, out, env} = start_photon(displays: [second])
    assert Photon.info(ph).output == {960, 400}
    assert %{mode: :extend, displays: [%{width: 640, x: 0}, %{width: 320, x: 640}]} = Photon.displays(ph)

    red = Render.px(200, 0, 0)
    a = window(env, 60, 40, red)
    [%{x: x, y: y}] = Photon.info(ph).windows
    {cx, cy} = Render.content_origin(x, y)
    assert x + 100 < 640, "new windows open on the primary display"
    assert pixel_at(out, cx, cy) == red

    # Drag it by the title bar onto the second display.
    Photon.input(ph, {:abs, (x + 10) / 959, (y + 5) / 399})
    Photon.input(ph, {:button, 0x110, true})
    # (the second tablet points at the second display: 60, 30 there)
    Photon.input(ph, {:abs, 60 / 319, 30 / 199, 1})
    Photon.input(ph, {:button, 0x110, false})
    Photon.sync(ph)
    [%{x: x2, y: y2}] = Photon.info(ph).windows
    assert x2 >= 640
    {cx2, cy2} = Render.content_origin(x2, y2)
    assert pixel_at(second, cx2 - 640, cy2) == red

    # Maximized there, it fills the second display only.
    c = Client.request(a.c, a.top, :set_maximized, [])
    {evs, c} = events(c)
    {bw, bh} = Render.frame_size(0, 0)
    assert Enum.any?(evs, fn {id, _, :configure, [w, h, _]} -> id == a.top and [w, h] == [320 - bw, 200 - bh]; _ -> false end)
    assert [%{x: 640, y: 0}] = Photon.info(ph).windows

    # Alt+Shift+Left takes it back to the primary display, still maximized there.
    for {code, down} <- [{56, true}, {42, true}, {105, true}, {105, false}, {42, false}, {56, false}], do: Photon.input(ph, {:key, code, down})
    {evs, _c} = events(c)
    assert Enum.any?(evs, fn {id, _, :configure, [w, h, _]} -> id == a.top and [w, h] == [640 - bw, 400 - bh]; _ -> false end)
    assert [%{x: 0, y: 0, maximized: true}] = Photon.info(ph).windows
    for {code, down} <- [{56, true}, {42, true}, {106, true}, {106, false}, {42, false}, {56, false}], do: Photon.input(ph, {:key, code, down})
    assert [%{x: 640, y: 0}] = Photon.info(ph).windows

    {_evs, c} = events(c)

    # Ctrl+Alt+F, H, L, K, J: maximized, or a half of the display; the same key again puts it back.
    Client.request(c, a.top, :unset_maximized, [])
    assert eventually(fn -> match?([%{maximized: false}], Photon.info(ph).windows) end)
    [%{x: ox, y: oy, maximized: false, width: ow, height: oh}] = Photon.info(ph).windows
    ctrl_alt = fn code -> for {k, down} <- [{29, true}, {56, true}, {code, true}, {code, false}, {56, false}, {29, false}], do: Photon.input(ph, {:key, k, down}) end
    told = fn c, size ->
      {evs, c} = events(c)
      assert Enum.any?(evs, fn {id, _, :configure, [w, h, _]} -> id == a.top and [w, h] == size; _ -> false end), inspect({size, evs})
      c
    end

    # (it's on the second display)
    assert ox >= 640
    ctrl_alt.(38)
    c = told.(c, [160 - bw, 200 - bh])
    assert [%{x: 800, y: 0, maximized: true, tile: :right}] = Photon.info(ph).windows
    # (none further right)
    ctrl_alt.(106)
    assert [%{x: 800, y: 0}] = Photon.info(ph).windows
    # Ctrl+Alt+Left: the display to the left, the same half of it
    ctrl_alt.(105)
    c = told.(c, [320 - bw, 400 - bh])
    assert [%{x: 320, y: 0, tile: :right}] = Photon.info(ph).windows
    ctrl_alt.(106)
    c = told.(c, [160 - bw, 200 - bh])
    assert [%{x: 800, y: 0, tile: :right}] = Photon.info(ph).windows
    ctrl_alt.(105)
    c = told.(c, [320 - bw, 400 - bh])
    ctrl_alt.(36)
    c = told.(c, [640 - bw, 200 - bh])
    assert [%{x: 0, y: 200, tile: :bottom}] = Photon.info(ph).windows
    ctrl_alt.(37)
    c = told.(c, [640 - bw, 200 - bh])
    assert [%{x: 0, y: 0, tile: :top}] = Photon.info(ph).windows
    ctrl_alt.(35)
    c = told.(c, [320 - bw, 400 - bh])
    assert [%{x: 0, y: 0, tile: :left}] = Photon.info(ph).windows
    ctrl_alt.(33)
    c = told.(c, [640 - bw, 400 - bh])
    assert [%{x: 0, y: 0, maximized: true, tile: nil}] = Photon.info(ph).windows
    # again: back where it was before any of them
    ctrl_alt.(33)
    c = told.(c, [ow, oh])
    assert [%{x: ^ox, y: ^oy, maximized: false, tile: nil}] = Photon.info(ph).windows
    ctrl_alt.(35)
    c = told.(c, [160 - bw, 200 - bh])
    ctrl_alt.(35)
    _c = told.(c, [ow, oh])
    assert [%{x: ^ox, y: ^oy, maximized: false}] = Photon.info(ph).windows

    # Mirrored: one 640x400 desktop, shown at half size on the second display.
    assert %{mode: :mirror} = Photon.display_mode(ph, :mirror)
    assert Photon.info(ph).output == {640, 400}
    [%{x: mx, y: my}] = Photon.info(ph).windows
    assert mx < 640
    {mcx, mcy} = Render.content_origin(mx, my)
    assert pixel_at(out, mcx + 4, mcy + 4) == red
    assert pixel_at(second, div(mcx + 4, 2), div(mcy + 4, 2)) == red
    assert byte_size(Photon.screenshot(ph)) > 0
  end

  # A PNG of Output.png/3's (one IDAT, filter 0): {w, h, pixel at (x, y) as {r, g, b}}.
  defp png_info(png, x, y) do
    <<0x89, "PNG\r\n", 0x1A, "\n", 13::32, "IHDR", w::32, h::32, _::binary-size(5), _crc::32, len::32, "IDAT", z::binary-size(len), _::binary>> = png
    raw = :zlib.uncompress(z)
    stride = 1 + w * 3
    <<r, g, b>> = binary_part(raw, y * stride + 1 + x * 3, 3)
    {w, h, {r, g, b}}
  end

  test "screenshots: the desktop, the focused window, a region; the keys save one and say where; picking a region" do
    me = self()
    save = fn png -> send(me, {:saved, png}); {:ok, "~/Pictures/shot.png"} end
    {ph, _out, env} = start_photon(screenshot: save)
    win = window(env, 100, 60, Render.px(255, 0, 0))
    [%{x: x, y: y}] = Photon.info(ph).windows
    {cx, cy} = Render.content_origin(x, y)
    {fw, fh} = Render.frame_size(100, 60)

    # The pointer, over the window, is left out.
    Photon.input(ph, {:abs_px, cx + 5, cy + 5, 0})
    Photon.sync(ph)
    assert {:ok, png, {0, 0, 640, 400}} = Photon.capture(ph)
    assert {640, 400, {255, 0, 0}} = png_info(png, cx + 5, cy + 5)
    assert {640, 400, {255, 0, 0}} = png_info(png, cx + 6, cy + 7)
    assert {:ok, png, {^x, ^y, ^fw, ^fh}} = Photon.capture(ph, :window)
    assert {^fw, ^fh, {255, 0, 0}} = png_info(png, cx - x + 1, cy - y + 1)
    # Cut to the desktop.
    assert {:ok, png, {600, 380, 40, 20}} = Photon.capture(ph, {:rect, 600, 380, 100, 100})
    assert {40, 20, _} = png_info(png, 0, 0)
    assert {:error, _} = Photon.capture(ph, {:rect, 700, 0, 10, 10})
    assert {:error, "no display 3"} = Photon.capture(ph, {:display, 3})

    keys = fn codes -> for {k, d} <- codes, do: Photon.input(ph, {:key, k, d}) end
    # Print: the desktop, saved by the session's function; a notice says where.
    keys.([{99, true}, {99, false}])
    assert_receive {:saved, png}, 2000
    assert {640, 400, _} = png_info(png, 0, 0)
    Process.sleep(100)
    Photon.sync(ph)
    # The notice is on screen, top right, but not in the next screenshot.
    {:ok, png, _} = Photon.capture(ph)
    assert {_, _, {r, _, _}} = png_info(png, 630, 20)
    assert r < 40

    # Alt+Print: the focused window.
    keys.([{56, true}, {99, true}, {99, false}, {56, false}])
    assert_receive {:saved, png}, 2000
    assert {^fw, ^fh, _} = png_info(png, 0, 0)

    # Super+Shift+4: a region, dragged.
    keys.([{125, true}, {42, true}, {5, true}, {5, false}, {42, false}, {125, false}])
    Photon.input(ph, {:abs_px, cx, cy, 0})
    Photon.input(ph, {:button, 0x110, true})
    Photon.input(ph, {:abs_px, cx + 19, cy + 9, 0})
    Photon.input(ph, {:button, 0x110, false})
    assert_receive {:saved, png}, 2000
    assert {20, 10, {255, 0, 0}} = png_info(png, 10, 5)

    # The window got none of those clicks.
    {evs, c} = events(win.c)
    refute Enum.any?(evs, &match?({_, "wl_pointer", :button, _}, &1))

    # select/1 (screenshot -s): a click takes the window under the pointer; Esc cancels.
    task = Task.async(fn -> Photon.select(ph) end)
    Process.sleep(100)
    Photon.input(ph, {:button, 0x110, true})
    Photon.input(ph, {:button, 0x110, false})
    assert {:ok, {^x, ^y, ^fw, ^fh}} = Task.await(task)
    task = Task.async(fn -> Photon.select(ph) end)
    Process.sleep(100)
    keys.([{1, true}, {1, false}])
    assert :cancel = Task.await(task)
    {evs, _c} = events(c)
    refute Enum.any?(evs, &match?({_, "wl_keyboard", :key, [_, _, 1, _]}, &1))
  end

  test "sharing in calls: picking a window, a region or the screen, and their frames" do
    {ph, _out, env} = start_photon()
    win = window(env, 100, 60, Render.px(255, 0, 0))
    [%{x: x, y: y}] = Photon.info(ph).windows
    {cx, cy} = Render.content_origin(x, y)
    {fw, fh} = Render.frame_size(100, 60)
    keys = fn codes -> for {k, d} <- codes, do: Photon.input(ph, {:key, k, d}) end
    pick = fn actions -> task = Task.async(fn -> Photon.pick_share(ph) end); Process.sleep(100); actions.(); Task.await(task) end
    click = fn px, py -> Photon.input(ph, {:abs_px, px, py, 0}); Photon.input(ph, {:button, 0x110, true}); Photon.input(ph, {:button, 0x110, false}) end

    # A click on a window: that window.
    assert {:ok, {:window, key, _title}} = pick.(fn -> click.(cx + 5, cy + 5) end)
    assert {:ok, {^x, ^y, ^fw, ^fh}} = Photon.window_rect(ph, key)
    Photon.sync(ph)
    {^fw, ^fh, pixels} = Photon.frame(ph, {:window, key})
    px = IO.iodata_to_binary(pixels)
    assert byte_size(px) == fw * fh * 4
    # (blue, green, red: the window's red, inside its frame)
    off = ((cy - y + 2) * fw + (cx - x + 2)) * 4
    assert <<0, 0, 255>> = binary_part(px, off, 3)

    # A click on the desktop, or Enter: the whole screen; a drag: a region; Esc: nothing.
    assert {:ok, :screen} = pick.(fn -> click.(600, 300) end)
    assert {:ok, :screen} = pick.(fn -> keys.([{28, true}, {28, false}]) end)

    assert {:ok, {:rect, ^cx, ^cy, 20, 10}} =
             pick.(fn ->
               Photon.input(ph, {:abs_px, cx, cy, 0})
               Photon.input(ph, {:button, 0x110, true})
               Photon.input(ph, {:abs_px, cx + 19, cy + 9, 0})
               Photon.input(ph, {:button, 0x110, false})
             end)

    assert :cancel = pick.(fn -> keys.([{1, true}, {1, false}]) end)
    assert {20, 10, rect} = Photon.frame(ph, {:rect, cx, cy, 20, 10})
    assert <<0, 0, 255, _>> = binary_part(IO.iodata_to_binary(rect), 0, 4)
    assert {640, 400, _} = Photon.frame(ph, :screen)

    # The window got none of it: neither the clicks nor Enter.
    {evs, _c} = events(win.c)
    refute Enum.any?(evs, &match?({_, "wl_pointer", :button, _}, &1))
    refute Enum.any?(evs, &match?({_, "wl_keyboard", :key, [_, _, 28, _]}, &1))

    # A window gone: no frame, no place.
    assert Photon.frame(ph, {:window, {:nobody, 1}}) == nil
    assert Photon.window_rect(ph, {:nobody, 1}) == :error
  end

  test "the screenshot command: needs the desktop; options; saves in ~/Pictures or FILE" do
    assert {out, 1} = sh("screenshot 2>&1")
    assert out =~ "the desktop isn't running"
    assert {out, 2} = sh("screenshot -g nonsense 2>&1")
    assert out =~ "X,Y,WxH"
    assert {_, 2} = sh("screenshot --frob")
    assert {_, 2} = sh("screenshot a.png b.png")

    {ph, _out, _env} = start_photon(name: Photon)
    home = tmp_dir("shothome")
    assert {out, 0} = sh("screenshot", env: %{"HOME" => home})
    assert [name] = File.ls!(Path.join(home, "Pictures"))
    assert name =~ ~r/^Screenshot-\d{4}-\d\d-\d\d-\d{6}\.png$/
    assert out == "Saved ~/Pictures/#{name} (640x400)\n"
    # Another in the same second gets its own name.
    assert {_, 0} = sh("screenshot", env: %{"HOME" => home})
    assert length(File.ls!(Path.join(home, "Pictures"))) == 2

    file = Path.join(home, "part")
    assert {out, 0} = sh("screenshot -g 10,20,30x40 -d 0.1 #{file}")
    assert out =~ "(30x40)"
    assert {30, 40, _} = png_info(File.read!(file <> ".png"), 0, 0)
    assert {out, 1} = sh("screenshot -w #{file}.png 2>&1")
    assert out =~ "no window has the focus"
    assert {_, 0} = sh("photon screenshot #{home}/old.png")
    assert File.exists?(Path.join(home, "old.png"))
    Photon.stop(ph)
  end

  test "16-bit displays (USB display adapters): RGB565, converted as rows are written" do
    assert Output.to_rgb565(Render.px(255, 0, 0)) == <<0x00, 0xF8>>
    assert Output.to_rgb565(Render.px(0, 255, 0)) == <<0xE0, 0x07>>
    assert Output.to_rgb565(Render.px(0, 0, 255)) == <<0x1F, 0x00>>
    for px <- [Render.px(255, 255, 255), Render.px(0, 0, 0), Render.px(255, 0, 255)], do: assert(Output.from_rgb565(Output.to_rgb565(px)) == px)

    dir = runtime_dir()
    small = Output.file(Path.join(dir, "fb16"), 64, 40, 16) |> Output.open()
    Output.write(small, [{2, 3, Render.px(255, 0, 0) <> Render.px(0, 0, 255)}])
    assert byte_size(File.read!(small.path)) == 64 * 40 * 2
    assert Output.read(small, 2, 3, 2, 1) == Render.px(255, 0, 0) <> Render.px(0, 0, 255)
    Output.close(small)
  end

  test "photon: info and term without a running compositor" do
    assert {"Photon is not running. Start it with: photon\n", 0} = sh("photon info")
    assert {"", 1} = sh("photon term")
    assert {"", 2} = sh("photon frobnicate")
  end

  test "stats: each frame's time composing and writing, and how the displays are driven" do
    {ph, _out, env} = start_photon()
    assert sh("photon stats") == {"", 1}
    win = window(env, 64, 32, Render.px(0, 255, 0))
    Photon.sync(ph)

    %{frames: frames, seconds: secs, displays: %{displays: [d]}} = Photon.stats(ph)
    assert secs in 1..10
    assert frames != []
    assert Enum.all?(frames, &(&1.compose >= 0 and &1.write >= 0 and &1.pixels > 0))
    # the first frame is the whole screen
    assert hd(frames).pixels == 640 * 400
    assert d.via == :file
    Client.close(win.c)
  end

  test "kms?: whether the desktop draws every display through KMS (videos and games in a VM size themselves by it)" do
    refute Process.whereis(Photon)
    refute Photon.kms?()
    # a desktop on a file (as on a plain framebuffer): no
    {ph, _out, _env} = start_photon(name: Photon)
    assert Process.whereis(Photon) == ph
    refute Photon.kms?()
  end

  test "a MacBook Pro's Touch Bar isn't one of the desktop's displays (by its driver, or by being a strip)" do
    sys = tmp_dir("graphics")

    for {fb, name, size} <- [{"fb0", "adpdrmfb", "60,2008"}, {"fb1", "appledrmdrmfb", "2560,1600"}, {"fb2", "udldrmfb", "1920,1080"}, {"fb3", "oddfb", "2008,80"}] do
      File.mkdir_p!(Path.join(sys, fb))
      File.write!(Path.join([sys, fb, "name"]), name <> "\n")
      File.write!(Path.join([sys, fb, "virtual_size"]), size <> "\n")
    end

    assert Output.framebuffers(sys) == ["/dev/fb1", "/dev/fb2"]
    # The desktop starts on the Mac's own display, not the Touch Bar.
    assert Output.primary(sys) == "/dev/fb1"
    assert Output.driver("/dev/fb0", sys) == "adp"
    assert Output.primary(tmp_dir("nographics")) == "/dev/fb0"
  end

  # Inside Lepton: a virtio-gpu display (the self-tests' VM has one, when
  # its QEMU does), driven through DRM: Photon's pixels go to a dumb
  # buffer the display shows, and the kernel hears which rectangles changed.
  @tag :native
  test "a display through KMS: Photon draws there, others can't take it, and it's given back" do
    case Enum.find(Output.framebuffers(), &Lepton.DRM.card_for/1) do
      nil ->
        IO.puts("(no DRM display in this VM: skipped)")

      fb ->
        {:ok, desc} = Output.framebuffer(fb)
        out = Output.open(desc)
        assert Output.via(out) == :kms
        assert out.width > 0 and out.height > 0
        red = Render.px(255, 0, 0)
        black = <<0, 0, 0, 255>>
        assert Output.write(out, [{10, 20, :binary.copy(red, 30)}, {10, 21, :binary.copy(red, 30)}]) == :ok
        assert Output.read(out, 9, 20, 3, 1) == black <> red <> red
        # past the edge: black
        assert Output.read(out, out.width - 1, 0, 2, 1) == black <> black

        # While Photon (here, `out`) has the display, another opener gets the framebuffer device.
        other = Output.open(desc)
        assert Output.via(other) == :fbdev
        Output.close(other)
        Output.close(out)
        again = Output.open(desc)
        assert Output.via(again) == :kms
        Output.close(again)
        assert Output.via(Output.open(desc, kms: false) |> tap(&Output.close/1)) == :fbdev

        dir = runtime_dir()
        {:ok, ph} = Photon.start(output: desc, socket: Path.join(dir, "wayland-0"))
        on_exit(fn -> if Process.alive?(ph), do: Photon.stop(ph) end)
        env = %{"XDG_RUNTIME_DIR" => dir, "WAYLAND_DISPLAY" => "wayland-0"}
        yellow = Render.px(255, 255, 0)
        win = window(env, 64, 32, yellow, "lepton_shm")
        Photon.sync(ph)
        assert [_] = Photon.info(ph).windows
        assert <<0x89, "PNG", _::binary>> = Photon.screenshot(ph)
        %{frames: frames, displays: %{displays: [d]}} = Photon.stats(ph)
        assert d.via == :kms and frames != []
        Client.close(win.c)
        :file.close(win.file)
        Photon.stop(ph)

        # Given back: it can be taken again.
        last = Output.open(desc)
        assert Output.via(last) == :kms
        Output.close(last)
    end
  end

  # Inside Lepton: the real framebuffer (QEMU's ramfb) and input devices.
  @tag :native
  test "the framebuffer and evdev devices of the VM" do
    assert {:ok, fb} = Output.framebuffer()
    assert fb.width > 0 and fb.height > 0
    kinds = Input.devices() |> Enum.map(&elem(&1, 1)) |> Enum.sort()
    assert :keyboard in kinds and :tablet in kinds

    # (the framebuffer device itself, which the test reads too; KMS has a test of its own)
    dir = runtime_dir()
    {:ok, ph} = Photon.start(output: fb, socket: Path.join(dir, "wayland-0"), kms: false)
    on_exit(fn -> if Process.alive?(ph), do: Photon.stop(ph) end)
    env = %{"XDG_RUNTIME_DIR" => dir, "WAYLAND_DISPLAY" => "wayland-0"}
    fb = Output.open(fb, kms: false)
    # (descriptors come and go while listing them: skip those)
    fds = fn -> for f <- File.ls!("/proc/self/fd"), t = elem(File.read_link("/proc/self/fd/" <> f), 1), is_binary(t), do: t end
    before = fds.()
    yellow = Render.px(255, 255, 0)
    win = window(env, 64, 32, yellow, "lepton_shm")
    [%{x: x, y: y}] = Photon.info(ph).windows
    {cx, cy} = Render.content_origin(x, y)
    assert Output.read(fb, cx, cy, 1, 1) == yellow

    # A lepton_shm client leaves no descriptors behind.
    Client.close(win.c)
    :file.close(win.file)
    assert eventually(fn -> Photon.info(ph).windows == [] end)
    assert eventually(fn -> fds.() -- before == [] end), "left open: #{inspect(fds.() -- before)}"

    # Nor does a wl_shm client, whose pools arrive as descriptors (closed by Lepton.FD).
    win = window(env, 64, 32, yellow, "wl_shm")
    {c, kbd} = Client.create(win.c, win.seat, :get_keyboard, "wl_keyboard")
    {evs, _} = events(c)
    {_, _, :keymap, [_, keymap_fd, _]} = Enum.find(evs, &match?({^kbd, _, :keymap, _}, &1))
    assert Lepton.FD.close(keymap_fd) == :ok
    assert Lepton.FD.close(keymap_fd) == {:error, :ebadf}
    Client.close(win.c)
    :file.close(win.file)
    assert eventually(fn -> Photon.info(ph).windows == [] end)
    assert eventually(fn -> fds.() -- before == [] end), "left open: #{inspect(fds.() -- before)}"
  end

  describe "notifications" do
    alias Lepton.Photon.{Notices, NotifyBus}

    test "the pure part: wrapping (at most three lines, then …), how long they stay, the history's lines" do
      assert Notices.wrap("short", 200, 3) == ["short"]
      lines = Notices.wrap(String.duplicate("word ", 60), 120, 3)
      assert length(lines) == 3 and String.ends_with?(List.last(lines), "…")
      assert Enum.all?(lines, &(Lepton.Photon.Canvas.text_width(&1) <= 120))
      assert Notices.wrap("one\ntwo", 200, 3) == ["one", "two"]
      assert Notices.wrap(String.duplicate("x", 100), 80, 2) |> hd() |> then(&(Lepton.Photon.Canvas.text_width(&1) <= 80))
      assert Notices.duration(Notices.new(1, "Hi")) == 5000
      assert Notices.duration(Notices.new(1, "Hi", body: String.duplicate("a", 400))) == 12_000
      assert Notices.duration(Notices.new(1, "Hi", timeout: 1500)) == 1500
      assert Notices.duration(Notices.new(1, "Hi", timeout: 0)) == :infinity
      assert Notices.duration(Notices.new(1, "Hi", urgency: :critical)) == :infinity
      at = ~U[2026-11-28 14:05:00Z]
      assert Notices.history_line(Notices.new(1, "Backup", body: "done\nall", app: "cron", at: at), fn dt -> dt end) == "14:05  cron  Backup: done all"
    end

    test "stacked newest first at the top right, expire, a click dismisses one, critical ones stay, updates, at most five" do
      {ph, out, _env} = start_photon()
      bg = Render.rgb("#202830")
      id1 = Photon.notify(ph, "First", body: "one", timeout: 400, notify: self())
      id2 = Photon.notify(ph, "Second", body: String.duplicate("a long line of text ", 10), app: "Tests")
      Photon.sync(ph)
      st = :sys.get_state(ph)
      assert Enum.map(st.showing, & &1.id) == [id2, id1]
      [{^id2, top}, {^id1, below}] = st.notice_layers
      assert top.y == 8 and below.y == top.y + top.h + 8 and top.x + top.w == 632
      # (a wrapped body: taller than one line)
      assert top.h > 60
      assert pixel_at(out, top.x + 5, top.y + 5) == bg and pixel_at(out, below.x + 5, below.y + 5) == bg
      # the first expires; the other moves up
      assert_receive {:notice_closed, ^id1, 1}, 2000
      Photon.sync(ph)
      assert [{^id2, %{y: 8}}] = :sys.get_state(ph).notice_layers
      # a click dismisses it, and the click goes no further
      Photon.input(ph, {:abs_px, top.x + 20, top.y + 10, 0})
      Photon.input(ph, {:button, 0x110, true})
      Photon.input(ph, {:button, 0x110, false})
      Photon.sync(ph)
      assert :sys.get_state(ph).showing == []
      refute pixel_at(out, top.x + 5, top.y + 5) == bg
      # critical: until clicked or closed
      id3 = Photon.notify(ph, "Battery", urgency: :critical, notify: self())
      Process.sleep(200)
      assert [%{id: ^id3}] = :sys.get_state(ph).showing
      Photon.close_notice(ph, id3)
      assert_receive {:notice_closed, ^id3, 3}
      # an update (replaces) keeps its place and id
      id4 = Photon.notify(ph, "Downloading", body: "10%")
      assert Photon.notify(ph, "Downloading", body: "90%", replaces: id4) == id4
      assert [%{id: ^id4, body: "90%"}] = :sys.get_state(ph).showing
      for i <- 1..6, do: Photon.notify(ph, "n#{i}")
      assert length(:sys.get_state(ph).showing) == 5
      # the history: newest first, an update counted once
      history = Photon.notifications(ph)
      assert hd(history).summary == "n6" and Enum.count(history, &(&1.id == id4)) == 1 and length(history) == 10
      # a notice (title only), as Lepton's own say things
      Photon.notice(ph, "Ejected")
      Photon.sync(ph)
      assert hd(:sys.get_state(ph).showing).summary == "Ejected"
    end

    test "notify-send and notifications; without a desktop they say so" do
      assert {out, 1} = sh("notify-send Hello 2>&1")
      assert out =~ "no desktop is running"
      {ph, _out, _env} = start_photon(name: Lepton.Photon)
      assert {id, 0} = sh("notify-send -p -a Backup 'Backup done' '3 files'")
      id = String.to_integer(String.trim(id))
      assert [%{id: ^id, app: "Backup", summary: "Backup done", body: "3 files"}] = :sys.get_state(ph).showing
      assert {"", 0} = sh("notify-send -u critical -t 0 Alert")
      assert hd(:sys.get_state(ph).showing).urgency == :critical
      assert {_, 2} = sh("notify-send -u loud x")
      assert {_, 2} = sh("notify-send")
      assert {out, 0} = sh("notifications")
      assert out =~ ~r/^\d\d:\d\d  Backup  Backup done: 3 files\n\d\d:\d\d  Alert\n$/
      assert {out, 0} = sh("notifications -n 1")
      assert out =~ "Alert" and not (out =~ "Backup")
      assert {"", 0} = sh("notifications clear")
      assert {"No notifications yet.\n", 0} = sh("notifications")
      # -w: until it goes
      task = Task.async(fn -> sh("notify-send -w -t 200 Soon") end)
      assert {"expired\n", 0} = Task.await(task, 5000)
    end

    test "org.freedesktop.Notifications: Notify (markup taken out, urgency hint), CloseNotification, capabilities" do
      {ph, _out, _env} = start_photon(name: Lepton.Photon)
      me = self()
      assert {:reply, "u", [id]} = NotifyBus.handle("Notify", ["Firefox", 0, "", "Download finished", "<b>film.mp4</b> &amp; more", [], %{"urgency" => 2}, -1], me)
      assert [%{id: ^id, app: "Firefox", body: "film.mp4 & more", urgency: :critical}] = :sys.get_state(ph).showing
      assert {:reply, "u", [^id]} = NotifyBus.handle("Notify", ["Firefox", id, "", "Download finished", "again", [], %{}, 3000], me)
      assert {:reply, "", []} = NotifyBus.handle("CloseNotification", [id], me)
      assert_receive {:notice_closed, ^id, 3}
      assert {:reply, "as", [["body"]]} = NotifyBus.handle("GetCapabilities", [], me)
      assert {:reply, "ssss", ["Photon", "Lepton", _, "1.2"]} = NotifyBus.handle("GetServerInformation", [], me)
      assert {:error, _, _} = NotifyBus.handle("Nope", [], me)
    end
  end
  # -- linux-dmabuf: frames a GPU drew --------------------------------------------------------

  # A dma-buf holding `bytes` (in `size` bytes), as a GPU's buffer would be:
  # a memfd made one by udmabuf (Linux's dma-bufs from ordinary memory).
  defp udmabuf(bytes, size) do
    alias Lepton.FD
    {:ok, page} = FD.mmap(4096, 3, 0x22, -1, 0)
    :ok = FD.poke(page, "lepton-test" <> <<0>>)
    # memfd_create(name, MFD_ALLOW_SEALING); ftruncate; fcntl(F_ADD_SEALS, F_SEAL_SHRINK)
    {:ok, memfd} = FD.syscall(279, [page, 2])
    FD.munmap(page, 4096)
    {:ok, _} = FD.syscall(46, [memfd, size])
    {:ok, _} = FD.syscall(25, [memfd, 1033, 2])
    {:ok, f} = :file.open(~c"/proc/self/fd/#{memfd}", [:raw, :binary, :read, :write])
    :ok = :file.pwrite(f, 0, bytes)
    :file.close(f)
    {:ok, dev} = :file.open(~c"/dev/udmabuf", [:raw, :binary, :read, :write])
    # UDMABUF_CREATE: { memfd, flags, offset, size }
    {:ok, dmabuf, _} = FD.ioctl(dev, 0x40187542, <<memfd::native-32, 0::32, 0::native-64, size::native-64>>)
    :file.close(dev)
    FD.close(memfd)
    dmabuf
  end

  test "without a GPU, no linux-dmabuf (programs draw into shared memory)" do
    {_ph, _out, env} = start_photon(gpu: false)
    {:ok, c} = Client.connect(Lepton.Wayland.Conn.socket_path(env))
    {_c, globals} = Client.registry(c)
    refute Map.has_key?(globals, "zwp_linux_dmabuf_v1")
  end

  @tag :native
  test "linux-dmabuf with a GPU: its feedback, a frame drawn in a dma-buf shown, and what isn't taken" do
    dev = Lepton.GPU.makedev(226, 128)
    {ph, out, env} = start_photon(gpu: %{dev: dev})
    red = Render.px(255, 0, 0)
    blue = Render.px(0, 0, 255)
    win = window(env, 64, 32, red)
    c = win.c
    assert {_, 4} = c.globals["zwp_linux_dmabuf_v1"]
    {c, dm} = Client.bind(c, "zwp_linux_dmabuf_v1", 4)

    # The feedback: the format table (a descriptor), the GPU, one tranche.
    {c, fb} = Client.create(c, dm, :get_default_feedback, "zwp_linux_dmabuf_feedback_v1")
    {evs, c} = events_until(c, fn evs -> Enum.any?(evs, &match?({^fb, _, :done, _}, &1)) end)
    {_, _, :format_table, [table_fd, 32]} = Enum.find(evs, &match?({^fb, _, :format_table, _}, &1))
    {:ok, table} = Lepton.Wayland.Conn.open_fd(table_fd)
    assert :file.pread(table, 0, 32) == {:ok, Lepton.GPU.format_table()}
    assert {fb, "zwp_linux_dmabuf_feedback_v1", :main_device, [<<dev::native-64>>]} in evs
    assert {fb, "zwp_linux_dmabuf_feedback_v1", :tranche_formats, [<<0::native-16, 1::native-16>>]} in evs
    assert Enum.map(evs, fn {_, _, name, _} -> name end) |> Enum.filter(&(&1 in [:tranche_done, :done])) == [:tranche_done, :done]

    # A frame in a dma-buf (XR24, linear): shown, and the buffer released.
    stride = 64 * 4
    buf_fd = udmabuf(:binary.copy(blue, 64 * 32), 65_536)
    {c, params} = Client.create(c, dm, :create_params, "zwp_linux_buffer_params_v1")
    c = Client.request(c, params, :add, [buf_fd, 0, 0, stride, 0, 0])
    {c, buf} = Client.create(c, params, :create_immed, "wl_buffer", [:new, 64, 32, 0x34325258, 0])
    c = c |> Client.request(win.surface, :attach, [buf, 0, 0]) |> Client.request(win.surface, :damage_buffer, [0, 0, 64, 32]) |> Client.request(win.surface, :commit, [])
    {evs, c} = events_until(c, fn evs -> {buf, "wl_buffer", :release, []} in evs end)
    assert {buf, "wl_buffer", :release, []} in evs
    Photon.sync(ph)
    [%{x: x, y: y}] = Photon.info(ph).windows
    {cx, cy} = Render.content_origin(x, y)
    assert pixel_at(out, cx, cy) == blue
    assert pixel_at(out, cx + 63, cy + 31) == blue

    # What isn't taken: a GPU's tiled layout (a modifier other than
    # linear), and a frame bigger than its buffer. A good one: created.
    try_create = fn c, hi, lo, h ->
      {c, p} = Client.create(c, dm, :create_params, "zwp_linux_buffer_params_v1")
      c = c |> Client.request(p, :add, [buf_fd, 0, 0, stride, hi, lo]) |> Client.request(p, :create, [64, h, 0x34325258, 0])
      {evs, c} = events_until(c, fn evs -> Enum.any?(evs, &match?({^p, _, n, _} when n in [:created, :failed], &1)) end)
      {Enum.find_value(evs, fn {^p, _, n, _} when n in [:created, :failed] -> n; _ -> nil end), c}
    end

    {r, c} = try_create.(c, 0x01000000, 1, 32)
    assert r == :failed
    {r, c} = try_create.(c, 0, 0, 1000)
    assert r == :failed
    {r, c} = try_create.(c, 0, 0, 32)
    assert r == :created
    Lepton.FD.close(buf_fd)
    {_c, _} = Client.roundtrip(c)
    assert Process.alive?(ph)
  end

  test "le in a terminal window: commands by the key in Hebrew and Korean, text as typed, right to left" do
    System.put_env("LEPTON_STATE_DIR", tmp_dir("termle"))

    on_exit(fn ->
      Lepton.Keyboard.set_sources(["us"])
      System.delete_env("LEPTON_STATE_DIR")
    end)

    {:ok, _} = Lepton.Keyboard.set_sources(["he", "ko", "us"])
    {:ok, _} = Lepton.Keyboard.use("he")
    {ph, _out, env} = start_photon()
    file = Path.join(tmp_dir("termlefile"), "a.txt")
    {:ok, term} = Photon.Term.start(env: env, user: "root", size: {10, 40}, command: "le #{file}")
    tst = fn -> :sys.get_state(term) end
    screen = fn -> Lepton.Screen.text(tst.().screen) end
    type = fn codes -> for code <- codes, down <- [true, false], do: Photon.input(ph, {:key, code, down}) end
    shift = fn code -> Photon.input(ph, {:key, 42, true}); type.([code]); Photon.input(ph, {:key, 42, false}) end
    # (the terminal says the keys are commands when le has started)
    assert eventually(fn -> tst.().commands end)

    # The i key (ן) inserts; a, k, u, o type שלום; Esc, : w (' in Hebrew) writes.
    type.([23])
    assert eventually(fn -> not tst.().screen.commands end)
    type.([30, 37, 22, 24])
    assert eventually(fn -> screen.() =~ "שלום" end)
    type.([1])
    assert eventually(fn -> tst.().screen.commands end)
    shift.(39)
    type.([17, 28])
    assert eventually(fn -> File.read(file) == {:ok, "שלום\n"} end), screen.()

    # The line is drawn from the right edge, and a click there finds its letter.
    assert eventually(fn -> tst.().screen.x == 7 end)
    assert Photon.Term.drawn_column(tst.().screen, 4, 0) == 39
    assert Photon.Term.drawn_column(tst.().screen, 7, 0) == 36
    [w] = Photon.info(ph).windows
    {dx, dy} = Render.content_origin(w.x, w.y)
    Photon.input(ph, {:abs_px, dx + 4 + 38 * 8 + 4, dy + 4 + 8, 0})
    Photon.input(ph, {:button, 0x110, true})
    Photon.input(ph, {:button, 0x110, false})
    assert eventually(fn -> tst.().screen.x == 5 end)

    # Korean: x deletes at once, nothing composes; after i it does.
    {:ok, _} = Lepton.Keyboard.use("ko")
    Photon.sync(ph)
    type.([45])
    assert eventually(fn -> screen.() =~ "שום" end), screen.()
    type.([23])
    assert eventually(fn -> not tst.().commands end)
    Photon.sync(ph)
    type.([34, 37, 31])
    assert eventually(fn -> match?({"한", _, _}, tst.().preedit) end)
    type.([1])
    assert eventually(fn -> tst.().commands and screen.() =~ "ש한ום" end), screen.()
    shift.(39)
    type.([17, 28])
    assert eventually(fn -> File.read(file) == {:ok, "ש한ום\n"} end), screen.()
    GenServer.stop(term)
  end

  test "Pashto in a terminal window: typed with its layout, the letters joined, from right to left" do
    System.put_env("LEPTON_STATE_DIR", tmp_dir("termps"))

    on_exit(fn ->
      Lepton.Keyboard.set_sources(["us"])
      System.delete_env("LEPTON_STATE_DIR")
    end)

    {:ok, _} = Lepton.Keyboard.set_sources(["us", "ps"])
    {:ok, _} = Lepton.Keyboard.use("ps")
    {ph, _out, env} = start_photon()
    file = Path.join(tmp_dir("termpsfile"), "a.txt")
    {:ok, term} = Photon.Term.start(env: env, user: "root", size: {10, 40}, command: "le #{file}")
    tst = fn -> :sys.get_state(term) end
    type = fn codes -> for code <- codes, down <- [true, false], do: Photon.input(ph, {:key, code, down}) end
    shift = fn code -> Photon.input(ph, {:key, 42, true}); type.([code]); Photon.input(ph, {:key, 42, false}) end
    assert eventually(fn -> tst.().commands end)

    # The i key (ه) inserts. f is ب, A is ښ, d is ی, B the non-joiner, i ه.
    type.([23])
    assert eventually(fn -> not tst.().screen.commands end)
    type.([33])
    shift.(30)
    type.([32])
    shift.(48)
    type.([23, 1])
    assert eventually(fn -> tst.().screen.commands end)
    # : w (Shift+; and ص), Return
    shift.(39)
    type.([17, 28])
    assert eventually(fn -> File.read(file) == {:ok, "بښی\u200Cه\n"} end), Lepton.Screen.text(tst.().screen)

    # Drawn from the right edge: ب initial, ښ medial (Lepton's own form), ی final, ه alone.
    screen = tst.().screen
    {cells, _} = Lepton.Bidi.visual(for(x <- 0..39, do: Lepton.Screen.cell(screen, x, 0)))
    {iso, :dual} = Lepton.Wayland.Font.Joined.letters()[0x069A]
    assert cells |> Enum.map(&elem(&1, 0)) |> Enum.take(-4) == ["ﻩ", "ﯽ\u200C", <<iso + 3::utf8>>, "ﺑ"]
    GenServer.stop(term)
  end

  test "terminal windows compose Korean and Japanese: the preedit at the cursor, the candidates under it" do
    System.put_env("LEPTON_STATE_DIR", tmp_dir("termime"))
    Lepton.Japanese.Dict.forget()
    Lepton.Japanese.Dict.put(%{"にほんご" => ["日本語"]}, %{})

    on_exit(fn ->
      Lepton.Keyboard.set_sources(["us"])
      Lepton.Japanese.Dict.forget()
      System.delete_env("LEPTON_STATE_DIR")
    end)

    {:ok, _} = Lepton.Keyboard.set_sources(["ko", "ja", "us"])
    {:ok, _} = Lepton.Keyboard.use("ko")
    {ph, _out, env} = start_photon()
    {:ok, term} = Photon.Term.start(env: env, user: "root", size: {10, 40})
    assert eventually(fn -> match?([%{app_id: "lepton.term", focused: true}], Photon.info(ph).windows) end)
    assert eventually(fn -> :sys.get_state(term).shell != nil and String.trim(Lepton.Screen.text(:sys.get_state(term).screen)) != "" end)
    type = fn codes -> for code <- codes, down <- [true, false], do: Photon.input(ph, {:key, code, down}) end
    screen = fn -> Lepton.Screen.text(:sys.get_state(term).screen) end

    # g k s: 한, composing (shown at the cursor, not yet typed); g k s again: 한 typed, 한 composing.
    type.([34, 37, 31])
    assert eventually(fn -> match?({"한", _, _}, :sys.get_state(term).preedit) end)
    refute screen.() =~ "한"
    type.([34, 37, 31, 57])
    assert eventually(fn -> screen.() =~ "❯ 한한" and :sys.get_state(term).preedit == nil end), inspect({screen.(), :sys.get_state(term).preedit})

    # Japanese: n i h o n g o, Space: 日本語 (the word reversed while converting); Return types it.
    {:ok, _} = Lepton.Keyboard.use("ja")
    Photon.sync(ph)
    type.([49, 23, 35, 24, 49, 34, 24])
    assert eventually(fn -> :sys.get_state(term).preedit == {"にほんご", 12, 12} end)
    type.([57])
    assert eventually(fn -> :sys.get_state(term).preedit == {"日本語", 0, 9} end)
    # The preedit's cells: on their background, the converted word reversed, two columns each.
    cells = Photon.Term.preedit_cells({"日本語", 0, 9}, {3, 1}, 40, 10)
    assert cells[{3, 1}] == {"日", "7"} and cells[{4, 1}] == {"", "7"} and cells[{7, 1}] == {"語", "7"}
    assert Photon.Term.preedit_cells({"にほ", 6, 6}, {39, 1}, 40, 10)[{0, 2}] |> elem(0) == "に"
    # Space again: the candidates, under the terminal's cursor.
    type.([57])
    Photon.sync(ph)
    st = :sys.get_state(ph)
    t = :sys.get_state(term)
    [w] = Enum.filter(st.windows, &(&1.kind == :toplevel))
    {dx, dy} = Render.content_origin(w.x, w.y)
    assert %{x: x, y: y} = st.ime_layer
    assert {x, y} == {dx + 4 + t.screen.x * t.cw, dy + 4 + (t.screen.y + 1) * t.ch + 2}
    type.([28])
    assert eventually(fn -> screen.() =~ "にほんご" and :sys.get_state(term).preedit == nil end)
    GenServer.stop(term)
  end

  test "the look: dark mode and wallpapers, kept; Photon draws the classic desktop in them" do
    alias Lepton.Look
    alias Lepton.Photon.Theme

    System.put_env("LEPTON_STATE_DIR", tmp_dir("look"))
    Look.reload()

    # (afterwards the defaults, not this machine's own look: other tests expect light grey)
    on_exit(fn ->
      System.delete_env("LEPTON_STATE_DIR")
      default_keyboard()
    end)

    assert Look.state() == %{theme: :light, wallpaper: "teal"}
    {ph, out, _env} = start_photon(wm: "classic")
    Photon.sync(ph)
    assert Output.read(out, 600, 10, 1, 1) == Render.rgb("#008080")

    # The wallpaper: kept in the state directory, and Photon draws it.
    assert {:ok, %{wallpaper: "dusk"}} = Look.set_wallpaper("dusk")
    assert File.read!(Lepton.Persist.state_path("look")) =~ "wallpaper dusk"
    assert eventually(fn -> Photon.sync(ph); Output.read(out, 600, 0, 1, 1) == Render.rgb("#2b1055") end)
    assert {:error, _} = Look.set_wallpaper("nonesuch")
    assert {:error, _} = Look.set_wallpaper("/nonexistent.jpg")
    assert Look.state().wallpaper == "dusk"
    # A gradient: the top colour, then the bottom's.
    rows = Look.rows("ocean", 4, 101)
    assert binary_part(rows.(0), 0, 4) == Render.rgb("#0f2027") and binary_part(rows.(100), 0, 4) == Render.rgb("#2c7a8c")

    # Dark mode: the taskbar's face turns dark, in Photon; it is kept too.
    face = fn -> Output.read(out, 300, 399 - 10, 1, 1) end
    assert face.() == Render.rgb("#c0c0c0")
    {:ok, %{theme: :dark}} = Look.set_theme(:dark)
    assert eventually(fn -> Photon.sync(ph); face.() == Render.rgb("#2d2d30") end)
    assert File.read!(Lepton.Persist.state_path("look")) =~ "theme dark"
    Look.reload()
    assert Look.dark?()

    # The process drawing chooses: Canvas's bevels follow it.
    Theme.use(:dark)
    assert Theme.color(:text) == "#e8e8e8"
    c = Lepton.Photon.Canvas.new(6, 6, Render.rgb("#000000")) |> Lepton.Photon.Canvas.bevel(0, 0, 6, 6, :raised)
    assert binary_part(elem(c.rows, 2), 8, 4) == Render.rgb("#2d2d30")
    Theme.use(:light)

    # Settings and the commands set the same.
    assert {"light\n", 0} = (Look.set_theme(:light); sh("theme")) |> then(fn {o, s} -> {String.replace(o, ~r/ \(.*/, ""), s} end)
    assert {_, 0} = sh("theme dark")
    assert Look.dark?()
    assert {_, 0} = sh("wallpaper forest")
    assert Look.state().wallpaper == "forest"
    assert {out_list, 0} = sh("wallpaper list")
    assert out_list =~ "* forest" and out_list =~ "sunrise"
    assert {_, 1} = sh("wallpaper nonesuch")
    assert {_, 2} = sh("theme blue")
  end

  test "the classic desktop's right-click menus: wallpapers and dark mode on the desktop, Eject on a drive" do
    alias Lepton.Photon.WM.Classic

    System.put_env("LEPTON_STATE_DIR", tmp_dir("ctxlook"))
    Lepton.Look.reload()
    # (in a VM the real drive watcher runs: its next look would take the pretend drive away)
    media = Process.whereis(Lepton.Media)
    if media, do: :sys.suspend(media)
    prev = :persistent_term.get({Lepton.Media, :mounted}, [])
    :persistent_term.put({Lepton.Media, :mounted}, [%{dir: "/media/STICK"}])

    on_exit(fn ->
      :persistent_term.put({Lepton.Media, :mounted}, prev)
      if media, do: :sys.resume(media)
      System.delete_env("LEPTON_STATE_DIR")
      default_keyboard()
    end)

    s = Classic.init(1280, 800, [{0, 0, 1280, 800}])

    # The empty desktop: the wallpapers (the one in use checked), Dark mode, Settings.
    {s1, []} = Classic.desktop_menu(s, [], {1000, 100})
    assert %{x: 1000, y: 100, items: [{:title, "Wallpaper"} | _] = items} = s1.context
    assert {:item, "Teal", {:wallpaper, "teal"}, opts} = Enum.at(items, 1)
    assert opts[:check] and opts[:swatch] == ["#008080"]
    assert Enum.any?(items, &match?({:item, "Dark mode", {:theme, :dark}, _}, &1))
    assert {_below, above} = Classic.layers(s1, [])
    assert length(above) == 2

    # Near the right and bottom edges it opens to the left and up.
    {edge, []} = Classic.desktop_menu(s, [], {1270, 790})
    assert edge.context.x + edge.context.w <= 1280 and edge.context.y + edge.context.h <= 800 - 28

    # Hovering highlights; a click on Dusk chooses it; outside closes, and the click goes on.
    row = fn i -> {1010, 100 + 3 + 20 * i + 5} end
    assert %{context: %{hover: 7}} = Classic.motion(s1, [], row.(7))
    assert {:handled, %{context: nil}, [{:wallpaper, "dusk"}]} = Classic.click(s1, [], row.(7), 0x110, false)
    assert {_, %{context: nil}, _} = Classic.click(s1, [], {300, 780}, 0x110, false)

    # A drive's icon: Open and Eject.
    {below, _} = Classic.layers(s, [])
    i = length(below) - 1
    {x, y, _, _} = Classic.icon_rect(i, 800)
    {s2, []} = Classic.desktop_menu(s, [], {x + 10, y + 10})
    assert s2.selected == i
    assert [{:item, "Open", {:spawn, _}, _}, {:item, "Eject", {:eject, "/media/STICK"}, _}] = s2.context.items
    assert {:handled, _, [{:eject, "/media/STICK"}]} = Classic.click(s2, [], {s2.context.x + 10, s2.context.y + 3 + 20 + 5}, 0x110, false)

    # In Photon: a right-click on the desktop opens the menu; Dark mode turns it dark.
    {ph, out, _env} = start_photon(wm: "classic", size: {1280, 800})
    Photon.input(ph, {:abs_px, 1000, 100, 0})
    Photon.input(ph, {:button, 0x111, true})
    Photon.input(ph, {:button, 0x111, false})
    Photon.sync(ph)
    m = :sys.get_state(ph).wm_state.context
    assert m != nil
    dark = Enum.find_index(m.items, &match?({:item, "Dark mode", _, _}, &1))
    y = m.y + 3 + Enum.reduce(Enum.take(m.items, dark), 0, fn :separator, h -> h + 8; _, h -> h + 20 end) + 5
    Photon.input(ph, {:abs_px, m.x + 20, y, 0})
    Photon.input(ph, {:button, 0x110, true})
    Photon.input(ph, {:button, 0x110, false})
    assert eventually(fn -> Lepton.Look.dark?() end)
    assert eventually(fn -> Photon.sync(ph); Output.read(out, 300, 799 - 10, 1, 1) == Render.rgb("#2d2d30") end)
    Lepton.Look.set_theme(:light)
  end

  test "dictation's requests: keys (Photon's own too), typing, the windows, opening; Super+H and the tray's microphone" do
    alias Lepton.Photon.WM.Classic

    {ph, _out, env} = start_photon()
    a = window(env, 100, 60, Render.px(255, 0, 0), "wl_shm", "first")
    b = window(env, 100, 60, Render.px(0, 0, 255), "wl_shm", "second")
    {c, kbd} = Client.create(b.c, b.seat, :get_keyboard, "wl_keyboard")
    {c, tim} = Client.bind(c, "zwp_text_input_manager_v3", 1)
    {c, ti} = Client.create(c, tim, :get_text_input, "zwp_text_input_v3", [:new, b.seat])
    {_, c} = events(c)
    key_events = fn evs -> for {^kbd, _, :key, [_, _, code, state]} <- evs, do: {code, state} end

    assert Photon.combo("ctrl+shift+tab") == {[29, 42], 15}
    assert Photon.combo("f5") == {[], 63} and Photon.combo("hyper+q") == nil

    # Keys, as if typed: Ctrl+L reaches the program, the modifiers with it.
    assert :ok = Photon.voice(ph, {:keys, ["ctrl+l", "enter"]})
    {evs, c} = events(c)
    assert key_events.(evs) == [{29, 1}, {38, 1}, {38, 0}, {29, 0}, {28, 1}, {28, 0}]

    # Text: into a text field, else copied.
    assert :copied = Photon.voice(ph, {:type, "hello"})
    assert Lepton.Clipboard.get() == "hello"
    c = c |> Client.request(ti, :enable, []) |> Client.request(ti, :commit, [])
    {c, _} = Client.roundtrip(c)
    assert :typed = Photon.voice(ph, {:type, "안녕 world"})
    {evs, _c} = events(c)
    assert {ti, "zwp_text_input_v3", :commit_string, ["안녕 world"]} in evs

    # The windows; Alt+Tab is Photon's own (the next window gets the focus).
    assert [%{title: _, focused: false} = first, %{focused: true}] = Photon.voice(ph, :windows)
    assert :ok = Photon.voice(ph, {:keys, ["alt+tab"]})
    assert eventually(fn -> Enum.find(Photon.voice(ph, :windows), & &1.focused).key == first.key end)
    assert :ok = Photon.voice(ph, {:focus, Enum.at(Photon.voice(ph, :windows), 1).key})
    # (Photon's own look has no search: a terminal, though, opens)
    assert :none = Photon.voice(ph, {:open, "frobnicator"})
    _ = a

    # Super+H turns dictation on or off: here it isn't set up, and says so.
    # (an empty state directory: not the machine's own apps and model,
    # which would listen to its microphone)
    System.put_env("LEPTON_STATE_DIR", tmp_dir("phnodict"))
    on_exit(fn -> System.delete_env("LEPTON_STATE_DIR") end)
    Photon.input(ph, {:key, 125, true})
    Photon.input(ph, {:key, 35, true})
    Photon.input(ph, {:key, 35, false})
    Photon.input(ph, {:key, 125, false})
    assert eventually(fn -> Enum.any?(Photon.notifications(ph), &(&1.summary =~ "Dictation")) end)

    # The classic tray's microphone, after the emoji picker: the same.
    s = Classic.init(640, 400, [{0, 0, 640, 400}])
    tray = Classic.tray(s)
    assert tray.mic == tray.emoji + 20
    assert {:handled, _, [:dictation]} = Classic.click(s, [], {tray.mic + 6, 390}, 0x110, false)
  end

  # With the speech and dictation apps and a model (see test_helper.exs):
  # an utterance heard is a command done, or text typed, in the focused window.
  test "dictation: what is said is done in the focused window, or typed there" do
    model = System.get_env("LEPTON_WHISPER_MODEL")

    if Lepton.Speech.installed?() and Lepton.Dictation.installed?() and model do
      pin_speech_apps()
      state = tmp_dir("phdict")
      System.put_env("LEPTON_STATE_DIR", state)
      on_exit(fn -> System.delete_env("LEPTON_STATE_DIR") end)
      File.mkdir_p!(Lepton.Dictation.dir())
      File.cp!(model, Lepton.Dictation.model_path("tiny"))
      Lepton.Dictation.put(:speak, false)

      {_ph, _out, env} = start_photon(name: Lepton.Photon)
      win = window(env, 100, 60, Render.px(0, 0, 255))
      {c, kbd} = Client.create(win.c, win.seat, :get_keyboard, "wl_keyboard")
      {c, tim} = Client.bind(c, "zwp_text_input_manager_v3", 1)
      {c, ti} = Client.create(c, tim, :get_text_input, "zwp_text_input_v3", [:new, win.seat])
      c = c |> Client.request(ti, :enable, []) |> Client.request(ti, :commit, [])
      {c, _} = Client.roundtrip(c)
      {_, c} = events(c)
      wav = Path.join(tmp_dir("phsaid"), "said.wav")

      :ok = Lepton.Speech.to_wav("Open a new tab.", wav, language: "en")
      refute Lepton.Dictation.understand(wav, %{typed: false, home: nil})
      {evs, c} = events(c)
      assert for({^kbd, _, :key, [_, _, code, st]} <- evs, do: {code, st}) == [{29, 1}, {20, 1}, {20, 0}, {29, 0}]

      :ok = Lepton.Speech.to_wav("The weather is nice today.", wav, language: "en")
      assert Lepton.Dictation.understand(wav, %{typed: true, home: nil})
      {evs, _c} = events(c)
      assert [said] = for({^ti, _, :commit_string, [t]} <- evs, do: t)
      # (after text typed before: a space first)
      assert said =~ ~r/^ \S.*nice today/i

      # Listening (to a file, as if to the microphone: ffmpeg, the pauses, Whisper): done as it's heard.
      if Lepton.FFmpeg.installed?() do
        :ok = Lepton.Speech.to_wav("Open a new tab.", wav, language: "en")
        assert :ok = Lepton.Dictation.start_with_file(wav)
        on_exit(fn -> Lepton.Dictation.stop() end)
        assert Lepton.Dictation.on?()
        {evs, _c} = events_until(c, fn evs -> Enum.any?(evs, &match?({^kbd, _, :key, [_, _, 20, 1]}, &1)) end, [], System.monotonic_time(:millisecond) + 20_000)
        assert for({^kbd, _, :key, [_, _, code, st]} <- evs, do: {code, st}) == [{29, 1}, {20, 1}, {20, 0}, {29, 0}]
        assert :ok = Lepton.Dictation.stop()
        refute Lepton.Dictation.on?()
      end
    end
  end
end
