defmodule Lepton.Photon.Input do
  @moduledoc """
  Keyboards and pointers, from the kernel's evdev devices
  (`/dev/input/event*`).

  Each device gets a reader process that sends its target Photon events:

    * `{:key, code, pressed?}` - a key (Linux key code)
    * `{:button, code, pressed?}` - a mouse button (`BTN_LEFT` = 0x110, ...)
    * `{:motion, dx, dy}` - a mouse moved
    * `{:abs, fx, fy, n}` - tablet `n` (QEMU's and UTM's pointer, a
      drawing tablet, a touchscreen; numbered in device order) at a
      fraction of its display: with several displays, tablet `n` points
      at display `n` (QEMU binds one tablet to each display; UTM's one
      tablet is the primary display's)
    * `{:abs_px, x, y, n}` - the pointer at pixel (x, y) of display `n`
      (UTM's mouse while its SPICE agent is connected: `Lepton.VDAgent`)
    * `{:wheel, steps}` - the wheel turned (positive: down);
      `{:hwheel, steps}` - tilted, or a horizontal wheel (positive: right)

  A touchpad moves the pointer like a mouse: the finger's movement, in
  millimetres where the device says how big it is. An absolute device's
  range comes from the device (`EVIOCGABS`, through `Lepton.FD.ioctl/3`).
  As on a Mac: a tap clicks (two fingers: the right button, three: the
  middle one), two fingers moving scroll (`{:wheel, _}` and `{:hwheel,
  _}`, which Photon turns natural or not), and pressing the pad with two
  fingers on it is a right click. Pressing the pad with one finger and
  dragging another selects or drags, as on a Mac: while the pad is
  pressed, the pointer follows the finger that moves (each finger's
  position comes from the multitouch slots). As on a Mac (and with libinput), a tap
  while typing isn't a click: one whose touch starts within half a second
  of a key press, or during which a key is pressed, is a palm resting by
  the keyboard (modifiers don't count, so Ctrl+tap still clicks).
  Pressing the pad still clicks, and the pointer still moves.
  While a touch could still be a tap (down under 200 ms, moved under
  18 pixels) the pointer stays put, and the movement held back is sent
  once it can't be: a tapping finger's wobble doesn't move it off what
  it taps. So with a click (the pad pressed): while it is pressed, and
  for 400 ms after (a double click's time), the pointer stays put until
  the finger has moved 18 pixels. A finger pressing the pad rolls a
  little, and that would start a drag, or put the second click of a
  double click elsewhere (selecting a few letters instead of the word).
  Touchpads on USB, Bluetooth and I2C
  (laptops' built-in ones) all arrive the same way.

  Devices plugged in while Photon runs are picked up within a second.
  The devices are not grabbed: keys also reach the text console, which
  Photon mutes while it runs (`Lepton.TTY.mute/2`).
  """

  import Bitwise

  @ev_syn 0
  @ev_key 1
  @ev_rel 2
  @ev_abs 3
  @btn_left 0x110
  @btn_right 0x111
  @btn_middle 0x112
  @btn_touch 0x14A
  # multitouch (protocol B): the slot reported next, its finger's ID (-1: lifted), where it is
  @abs_mt_slot 0x2F
  @abs_mt_x 0x35
  @abs_mt_y 0x36
  @abs_mt_tracking_id 0x39
  @btn_tool_finger 0x145
  # How many fingers are down (BTN_TOOL_DOUBLETAP, TRIPLETAP, QUADTAP, QUINTTAP).
  @btn_tools %{0x145 => 1, 0x14D => 2, 0x14E => 3, 0x14F => 4, 0x148 => 5}
  @key_mute 113
  @key_volumeup 115
  # QEMU's and UTM's tablets report 0..32767 on both axes (the range when
  # the device can't be asked).
  @abs_range {0, 32767}
  # A touchpad's pointer moves this many pixels per millimetre.
  @touchpad_px_per_mm 6
  # A tap: the finger(s) down and up within this many milliseconds,
  # moving no more than this many pixels (of pointer movement).
  @tap_ms 200
  @tap_px 18
  # A click holds the pointer still the same way, while the pad is
  # pressed and this long after (the double-click time of GTK and Photon).
  @click_ms 400
  # Disable while typing: a tap this soon after a key press is a palm.
  @typing_ms 500
  # Modifier keys (Ctrl, Shift, Alt, Super, both sides) aren't typing.
  @modifiers [29, 42, 54, 56, 97, 100, 125, 126]
  # Two-finger scrolling: one wheel step per this many pixels moved.
  @scroll_px 24

  @doc "Input devices Photon can use: `[{path, :keyboard | :mouse | :tablet | :touchpad}]`."
  def devices do
    for dir <- Enum.sort_by(Path.wildcard("/sys/class/input/event*"), &number/1),
        kind = kind(Path.join(dir, "device/capabilities")),
        kind != nil,
        do: {"/dev/input/" <> Path.basename(dir), kind}
  end

  defp number(path), do: path |> Path.basename() |> String.trim_leading("event") |> String.to_integer()

  defp kind(caps) do
    ev = bits(caps, "ev")
    key = bits(caps, "key")
    # INPUT_PROP_POINTER: a touchpad (it points indirectly)
    pointer? = bit?(bits(Path.join(caps, ".."), "properties"), 0)
    abs? = bit?(ev, @ev_abs) and bit?(bits(caps, "abs"), 0)

    cond do
      # (a MacBook Pro's Touch Bar: Lepton.TouchBar's, not a pointer)
      Lepton.TouchBar.input?(Path.join(caps, "..")) -> nil
      abs? and pointer? and bit?(key, @btn_tool_finger) -> :touchpad
      abs? and (bit?(key, @btn_left) or bit?(key, @btn_touch)) -> :tablet
      bit?(ev, @ev_rel) and bit?(bits(caps, "rel"), 0) -> :mouse
      # (a keyboard, or the media keys a keyboard has as a device of their own)
      # (or the Touch Bar's Esc and F1 to F12: Lepton.TouchBar.Keys)
      bit?(ev, @ev_key) and (bit?(key, 30) or bit?(key, @key_volumeup) or bit?(key, @key_mute) or (bit?(key, 1) and bit?(key, 59))) -> :keyboard
      true -> nil
    end
  end

  @doc "A device's name, as the kernel has it (`QEMU USB Keyboard`)."
  def name(path) do
    case File.read(Path.join(["/sys/class/input", Path.basename(path), "device/name"])) do
      {:ok, n} -> String.trim(n)
      _ -> nil
    end
  end

  @doc "Every input device: `[%{path, name, kind, usb}]` (`kind` nil for ones Photon ignores; `usb` the port path)."
  def all do
    for dir <- Enum.sort_by(Path.wildcard("/sys/class/input/event*"), &number/1) do
      path = "/dev/input/" <> Path.basename(dir)

      # The USB port path (1-1.2) is in the device's place in sysfs.
      usb =
        with {:ok, link} <- File.read_link(dir),
             [_, port] <- Regex.run(~r{/(\d+-[\d.]+):[\d.]+/}, link) do
          port
        else
          _ -> nil
        end

      %{path: path, name: name(path), kind: kind(Path.join(dir, "device/capabilities")), usb: usb}
    end
  end

  @doc "Parse a sysfs capability bitmap (hex words, most significant first)."
  def bitmap(text) do
    text
    |> String.split()
    |> Enum.reverse()
    |> Enum.with_index()
    |> Enum.reduce(0, fn {word, i}, acc -> acc ||| String.to_integer(word, 16) <<< (64 * i) end)
  end

  defp bits(caps, name) do
    case File.read(Path.join(caps, name)) do
      {:ok, text} -> bitmap(text)
      _ -> 0
    end
  end

  defp bit?(map, n), do: (map >>> n &&& 1) == 1

  @rescan 1_000

  @doc """
  Read every device for `target`, including ones plugged in later (a USB
  keyboard or mouse, directly or through a hub): a watcher looks for new
  devices every second and starts a reader for each. A reader stops when
  its device goes away (the read fails), or after `target` has.
  """
  def start(target) do
    spawn(fn ->
      # When a key was last pressed (event time, ms): the keyboards'
      # readers set it, the touchpads' read it.
      typed = :atomics.new(1, signed: true)
      :atomics.put(typed, 1, -1_000_000)
      watch(target, Process.monitor(target), %{}, typed)
    end)
  end

  defp watch(target, ref, readers, typed) do
    devices = devices()
    tablets = for {path, :tablet} <- devices, do: path

    readers =
      Enum.reduce(devices, readers, fn {path, kind}, readers ->
        if Map.has_key?(readers, path) do
          readers
        else
          kind = if kind == :tablet, do: {:tablet, Enum.find_index(tablets, &(&1 == path))}, else: kind
          {pid, mref} = spawn_monitor(fn -> read(path, kind, target, typed) end)
          Map.put(readers, path, {pid, mref})
        end
      end)

    receive do
      {:DOWN, ^ref, _, _, _} ->
        :ok

      {:DOWN, mref, _, _, _} ->
        watch(target, ref, Map.reject(readers, fn {_, {_, r}} -> r == mref end), typed)
    after
      @rescan -> watch(target, ref, readers, typed)
    end
  end

  defp read(path, kind, target, typed) do
    ref = Process.monitor(target)

    case :file.open(String.to_charlist(path), [:raw, :binary, :read]) do
      {:ok, f} -> loop(f, device(f, kind), target, ref, typed, %{})
      _ -> :ok
    end
  end

  # The pointer's speeds (1 to 10): how many times a mouse's or touchpad's
  # movement it moves, on a display up to 1280 pixels wide.
  @speeds {0.4, 0.5, 0.63, 0.8, 1.0, 1.25, 1.6, 2.0, 2.5, 3.2}
  @base_width 1280

  @doc """
  How many pixels the pointer moves for each pixel of a mouse's or
  touchpad's movement, at `speed` (1 to 10, 5 the default) on a display
  `width` pixels wide: on a wider display (a Mac's 2560), as much faster,
  so a movement crosses as much of the screen as on a 1280-pixel one.
  """
  def speed_factor(speed, width) do
    elem(@speeds, (speed |> max(1) |> min(10)) - 1) * max(width / @base_width, 1.0)
  end

  @doc false
  # A key pressed on a keyboard (not a modifier, not a repeat): typing.
  def typing?(%{kind: :keyboard}, @ev_key, code, 1), do: code < 0x100 and code not in @modifiers
  def typing?(_dev, _type, _code, _value), do: false

  # What decoding needs to know: the kind, and an absolute device's ranges.
  defp device(f, {:tablet, n}), do: %{device(f, :tablet) | index: n}

  defp device(f, kind) when kind in [:tablet, :touchpad] do
    {x, rx} = absinfo(f, 0)
    {y, ry} = absinfo(f, 1)
    %{kind: kind, index: 0, x: x, y: y, res: {rx, ry}}
  end

  defp device(_f, kind), do: %{kind: kind, index: 0}

  # EVIOCGABS(axis): struct input_absinfo {value, minimum, maximum, fuzz, flat, resolution}.
  defp absinfo(f, axis) do
    case Lepton.FD.ioctl(f, 0x80184540 + axis, <<0::size(24 * 8)>>) do
      {:ok, _, <<_::signed-native-32, min::signed-native-32, max::signed-native-32, _::binary-8, res::signed-native-32>>} when max > min -> {{min, max}, res}
      _ -> {@abs_range, 0}
    end
  end

  # One read returns one 24-byte input_event; a blocked read ends at the
  # next event, after which a reader whose Photon has gone stops.
  defp loop(f, kind, target, ref, typed, acc) do
    receive do
      {:DOWN, ^ref, _, _, _} -> :file.close(f)
    after
      0 ->
        case :file.read(f, 24) do
          {:ok, <<sec::native-64, usec::native-64, type::native-16, code::native-16, value::native-signed-32>>} ->
            time = sec * 1000 + div(usec, 1000)
            if typing?(kind, type, code, value), do: :atomics.put(typed, 1, time)
            acc = if kind.kind == :touchpad, do: Map.put(acc, :typed, :atomics.get(typed, 1)), else: acc
            {events, acc} = decode(type, code, value, kind, Map.put(acc, :time, time))
            Enum.each(events, &send(target, {:input, tag(&1, kind)}))
            loop(f, kind, target, ref, typed, acc)

          _ ->
            :file.close(f)
        end
    end
  end

  defp tag({:abs, fx, fy}, %{kind: :tablet, index: n}), do: {:abs, fx, fy, n}
  defp tag(event, _dev), do: event

  @doc """
  Turn one evdev event into Photon events. Motion is gathered until the
  `SYN_REPORT` that ends the frame. `dev` is a kind (`:mouse`, ...) or a
  device with its ranges (`%{kind, x: {min, max}, y: {min, max}, res}`).
  Returns `{events, acc}`.
  """
  def decode(type, code, value, kind, acc) when is_atom(kind),
    do: decode(type, code, value, %{kind: kind, index: 0, x: @abs_range, y: @abs_range, res: {0, 0}}, acc)

  # A touchpad's finger: where it was is kept from frame to frame.
  # (a finger put down starts from where it lands: no jump)
  def decode(@ev_key, @btn_touch, value, %{kind: :touchpad}, acc) do
    acc = acc |> Map.put(:touch, value != 0) |> Map.drop([:last, :held])
    # A touch starts a possible tap: when, how far it has moved, how many fingers.
    acc = if value != 0, do: Map.put(acc, :tap, %{t0: acc[:time], moved: 0, fingers: max(acc[:fingers] || 1, 1), pressed: false}), else: Map.put(acc, :lifted, true)
    {[], acc}
  end

  # How many fingers: the most down at once counts for a tap. A change
  # restarts the movement (the pad's one position jumps to another finger).
  def decode(@ev_key, code, value, %{kind: :touchpad}, acc) when is_map_key(@btn_tools, code) do
    n = @btn_tools[code]

    acc =
      cond do
        value == 1 -> acc |> Map.put(:fingers, n) |> Map.delete(:last) |> update_tap(&%{&1 | fingers: max(&1.fingers, n)})
        acc[:fingers] == n -> Map.put(acc, :fingers, 0)
        true -> acc
      end

    {[], acc}
  end

  # The pad pressed (a clickpad) or its button: with two fingers on it, the right button.
  def decode(@ev_key, @btn_left, value, %{kind: :touchpad}, acc) when value in [0, 1] do
    as = if value == 1, do: (if (acc[:fingers] || 1) >= 2, do: @btn_right, else: @btn_left), else: acc[:pressed_as] || @btn_left
    # The pointer held still: from the press (`until` nil: while it is
    # down), then for @click_ms after the release, unless it was a drag.
    still =
      case {value, acc[:still], acc[:time]} do
        {1, _, _} -> %{moved: 0, until: nil}
        {0, %{moved: m}, t} when m <= @tap_px and is_integer(t) -> %{moved: 0, until: t + @click_ms}
        _ -> nil
      end

    acc = if still, do: Map.put(acc, :still, still), else: Map.delete(acc, :still)
    # (what a touch held back before the press is dropped: it clicks where the pointer is)
    {[{:button, as, value == 1}], acc |> Map.put(:pressed_as, as) |> Map.put(:down, value == 1) |> Map.delete(:held) |> update_tap(&%{&1 | pressed: true})}
  end

  def decode(@ev_key, code, value, _dev, acc) when value in [0, 1] do
    cond do
      code >= @btn_left and code < @btn_left + 8 -> {[{:button, code, value == 1}], acc}
      # Other buttons (a tablet's pen, touch, tools) aren't keys.
      code >= 0x100 and code < 0x160 -> {[], acc}
      true -> {[{:key, code, value == 1}], acc}
    end
  end

  # Auto-repeat (value 2) is the client's business.
  def decode(@ev_key, _code, _value, _dev, acc), do: {[], acc}
  def decode(@ev_rel, 0, v, _dev, acc), do: {[], Map.update(acc, :dx, v, &(&1 + v))}
  def decode(@ev_rel, 1, v, _dev, acc), do: {[], Map.update(acc, :dy, v, &(&1 + v))}
  def decode(@ev_rel, 6, v, _dev, acc), do: {[], Map.update(acc, :hwheel, v, &(&1 + v))}
  def decode(@ev_rel, 8, v, _dev, acc), do: {[], Map.update(acc, :wheel, -v, &(&1 - v))}
  # A touchpad's fingers, each in its slot (multitouch protocol B): where
  # each is, for a drag with the pad pressed (`mt_drag/2`).
  def decode(@ev_abs, @abs_mt_slot, v, %{kind: :touchpad}, acc), do: {[], Map.put(acc, :slot, v)}

  def decode(@ev_abs, @abs_mt_tracking_id, v, %{kind: :touchpad}, acc) do
    slot = acc[:slot] || 0
    mt = acc[:mt] || %{}
    # (a finger lifted leaves its slot; one put down starts from where it lands)
    mt = if v < 0, do: Map.delete(mt, slot), else: Map.put(mt, slot, {nil, nil})
    {[], acc |> Map.put(:mt, mt) |> Map.update(:mt_last, %{}, &Map.delete(&1, slot))}
  end

  def decode(@ev_abs, axis, v, %{kind: :touchpad}, acc) when axis in [@abs_mt_x, @abs_mt_y] do
    slot = acc[:slot] || 0
    {x, y} = Map.get(acc[:mt] || %{}, slot, {nil, nil})
    pos = if axis == @abs_mt_x, do: {v, y}, else: {x, v}
    {[], Map.put(acc, :mt, Map.put(acc[:mt] || %{}, slot, pos))}
  end

  def decode(@ev_abs, 0, v, _dev, acc), do: {[], Map.put(acc, :ax, v)}
  def decode(@ev_abs, 1, v, _dev, acc), do: {[], Map.put(acc, :ay, v)}

  def decode(@ev_syn, 0, _v, %{kind: :touchpad} = dev, acc) do
    {lx, ly} = acc[:last] || {nil, nil}
    x = acc[:ax] || lx
    y = acc[:ay] || ly
    {events, _} = decode(@ev_syn, 0, 0, %{dev | kind: :mouse}, Map.take(acc, [:dx, :dy, :wheel, :hwheel]))

    # Movement while the finger is down, scaled to pixels. An axis moves
    # only once it has a position to move from: a report may carry X
    # without Y (evdev sends the axes that changed), and `last` then
    # has none for Y.
    {dx, dy} =
      if acc[:touch] != false and acc[:last] != nil and {x, y} != {lx, ly} do
        {sx, sy} = touch_scale(dev)
        {if(x && lx, do: (x - lx) * sx, else: 0.0), if(y && ly, do: (y - ly) * sy, else: 0.0)}
      else
        {0, 0}
      end

    acc = update_tap(acc, &%{&1 | moved: &1.moved + abs(dx) + abs(dy)})
    acc = update_still(acc, abs(dx) + abs(dy))

    # One finger points; two scroll, a wheel step per @scroll_px (a finger
    # moving down is the wheel turning down: Photon makes it natural).
    drag = mt_drag(acc, dev)

    {moved, scroll, held} =
      cond do
        # The pad pressed with a finger, another dragging: the pointer
        # follows the one moving (as on a Mac); no scrolling.
        drag != nil -> {if(drag == {0, 0}, do: [], else: [{:motion, elem(drag, 0), elem(drag, 1)}]), {0, 0}, nil}
        {dx, dy} == {0, 0} -> {[], acc[:scroll] || {0, 0}, acc[:held]}
        (acc[:fingers] || 1) >= 2 -> Tuple.insert_at(scroll_steps(acc[:scroll] || {0, 0}, dx, dy), 2, nil)
        true -> point(acc, dx, dy)
      end

    {taps, acc} = if acc[:lifted], do: tap(acc), else: {[], acc}
    keep = acc |> Map.take([:fingers, :tap, :still, :pressed_as, :time, :down, :slot, :mt]) |> Map.put(:mt_last, acc[:mt] || %{})
    keep = if held && acc[:touch] != false, do: Map.put(keep, :held, held), else: keep
    {moved ++ events ++ taps, Map.merge(keep, %{touch: Map.get(acc, :touch, true), last: if(x, do: {x, y}), scroll: scroll})}
  end

  def decode(@ev_syn, 0, _v, dev, acc) do
    motion = if Map.has_key?(acc, :dx) or Map.has_key?(acc, :dy), do: [{:motion, acc[:dx] || 0, acc[:dy] || 0}], else: []
    abs = if Map.has_key?(acc, :ax) or Map.has_key?(acc, :ay), do: [{:abs, fraction(acc[:ax], dev[:x]), fraction(acc[:ay], dev[:y])}], else: []
    wheel = if acc[:wheel], do: [{:wheel, acc[:wheel]}], else: []
    hwheel = if acc[:hwheel], do: [{:hwheel, acc[:hwheel]}], else: []
    {motion ++ abs ++ wheel ++ hwheel, %{}}
  end

  def decode(_type, _code, _value, _dev, acc), do: {[], acc}

  # With the pad pressed and two or more fingers on it: the movement of
  # the finger that moved most since the last frame (in pixels), or {0, 0};
  # nil otherwise. The pad's single position (ABS_X/Y) is the oldest
  # finger's, the one holding the click, which doesn't move.
  @doc false
  def mt_drag(acc, dev) do
    mt = acc[:mt] || %{}
    last = acc[:mt_last] || %{}

    if acc[:down] == true and map_size(mt) >= 2 do
      {sx, sy} = touch_scale(dev)

      moves =
        for {slot, {x, y}} <- mt, {lx, ly} = Map.get(last, slot, {nil, nil}), x && y && lx && ly,
            do: {(x - lx) * sx, (y - ly) * sy}

      Enum.max_by(moves, fn {dx, dy} -> abs(dx) + abs(dy) end, fn -> {0, 0} end)
    end
  end

  defp update_tap(%{tap: %{} = t} = acc, f), do: %{acc | tap: f.(t)}
  defp update_tap(acc, _f), do: acc

  # A click's stillness: what the finger moved added; gone once over.
  defp update_still(%{still: %{until: u}, time: t} = acc, _d) when is_integer(u) and is_integer(t) and t >= u, do: Map.delete(acc, :still)
  defp update_still(%{still: %{moved: m} = s} = acc, d), do: %{acc | still: %{s | moved: m + d}}
  defp update_still(acc, _d), do: acc

  # One finger points. While the touch could still be a tap (down less
  # than @tap_ms, moved no more than @tap_px) its movement is held back:
  # a finger tapping wobbles, and the pointer would slip off what it
  # taps. A tap then clicks where the pointer was; a touch that turns
  # out to be a movement sends what was held at once, so none is lost.
  defp point(acc, dx, dy) do
    {hx, hy} = acc[:held] || {0, 0}
    {dx, dy} = {hx + dx, hy + dy}
    if holding?(acc) or still?(acc), do: {[], {0, 0}, {dx, dy}}, else: {[{:motion, dx, dy}], {0, 0}, nil}
  end

  defp still?(%{still: %{moved: moved}}), do: moved <= @tap_px
  defp still?(_acc), do: false

  defp holding?(%{tap: %{t0: t0, moved: moved, pressed: false}, time: t}) when is_integer(t0) and is_integer(t),
    do: t - t0 < @tap_ms and moved <= @tap_px

  defp holding?(_acc), do: false

  # Whole wheel steps out of what two fingers moved; the rest is kept for
  # the next frame. Mostly vertical scrolls vertically, else sideways.
  defp scroll_steps({rx, ry}, dx, dy) do
    {rx, ry} = if abs(dy) >= abs(dx), do: {0, ry + dy}, else: {rx + dx, 0}
    v = trunc(ry / @scroll_px)
    h = trunc(rx / @scroll_px)
    events = if(v != 0, do: [{:wheel, v}], else: []) ++ if(h != 0, do: [{:hwheel, h}], else: [])
    {events, {rx - h * @scroll_px, ry - v * @scroll_px}}
  end

  # The fingers lifted: a tap when quick, still, not a press of the pad,
  # and not a palm while typing (`:typed`, when a key was last pressed,
  # from the reader: from @typing_ms before the touch on).
  defp tap(acc) do
    acc = Map.drop(acc, [:lifted, :scroll])

    case acc[:tap] do
      %{t0: t0, moved: moved, fingers: n, pressed: false} when is_integer(t0) ->
        quick? = is_integer(acc[:time]) and acc[:time] - t0 <= @tap_ms
        typing? = is_integer(acc[:typed]) and acc[:typed] > t0 - @typing_ms
        button = Enum.at([@btn_left, @btn_right, @btn_middle], min(n, 3) - 1)
        events = if quick? and moved <= @tap_px and not typing?, do: [{:button, button, true}, {:button, button, false}], else: []
        {events, Map.delete(acc, :tap)}

      _ ->
        {[], Map.delete(acc, :tap)}
    end
  end

  defp fraction(nil, _), do: nil
  defp fraction(v, {min, max}), do: min(max((v - min) / (max - min), 0.0), 1.0)

  # Pixels per device unit: by the device's resolution (units per mm),
  # else as if the pad were 100 mm wide (and its units square).
  defp touch_scale(%{x: {x0, x1}, res: {rx, ry}}) do
    sx = if rx > 0, do: @touchpad_px_per_mm / rx, else: 100 * @touchpad_px_per_mm / (x1 - x0)
    sy = if ry > 0, do: @touchpad_px_per_mm / ry, else: sx
    {sx, sy}
  end
end
