defmodule Lepton.TouchBar do
  @moduledoc """
  A MacBook Pro's Touch Bar: the screen's brightness and the sound's
  volume, on the strip above the keyboard.

  The Asahi kernel sees the Touch Bar as two devices: a small display
  (the `adpdrm` driver, its panel `panel-summit`: a DRM card of its own,
  2008 by 60 pixels, though the panel scans it out on its side, 60 wide
  and 2008 tall) and a touchscreen (`apple-z2`, which needs the Mac's
  firmware, `apple/dfrmtfw-*.bin`, from `Lepton.Asahi`). Photon leaves
  both out of the desktop.

  `start/0` (at boot, on a Mac that has one) waits for them, takes the
  display (`Lepton.DRM`) and draws the strip:

      [ ☼ ] [====brightness====] [ ☀ ]    [ fn ]    [ mute ] [ 🔈 ] [=====volume=====] [ 🔊 ]

  A tap on a button changes the brightness (`Lepton.Brightness`) or the
  volume (`Lepton.Sound`) by 5; holding it repeats. A touch on a slider
  sets the level where the finger is, and follows it.

  `fn` opens the function keys, which stay until `×` closes them:

      [ × ] [ esc ] [ F1 ] [ F2 ] ... [ F12 ]

  They type through a keyboard of their own (`Lepton.TouchBar.Keys`):
  pressed while the finger is down, released when it lifts (so holding
  one repeats, as a key does).

  The strip is an OLED panel, so it isn't left lit: after a minute
  untouched it dims, after five it goes dark, and a touch (which does
  nothing else then) lights it again.
  """

  require Logger

  alias Lepton.Photon.{Canvas, Render}

  # struct input_event on 64-bit: timeval (16) + type (2) + code (2) + value (4)
  @event_size 24
  @ev_syn 0
  @ev_key 1
  @ev_abs 3
  @btn_touch 330
  @abs_x 0
  @abs_mt_position_x 0x35
  @abs_mt_tracking_id 0x39

  # A held button repeats after this long, this often (ms).
  @repeat_delay 400
  @repeat_every 120
  # Untouched this long (ms): dimmed, then dark.
  @dim_after 60_000
  @off_after 300_000
  # The levels and the volume, read again this often (ms): other programs change them.
  @refresh 2_000
  # How long the display and the touchscreen are waited for at boot (the
  # touchscreen waits for the Mac's firmware, up to 45 s): tries a second.
  @wait 90

  @step 5

  @bg "#000000"
  @button "#2c2c2e"
  @pressed "#636366"
  @icon "#ffffff"
  @track "#48484a"
  @sun "#ffd60a"
  @level "#ffffff"
  @muted "#ff453a"

  # -- finding it --------------------------------------------------------

  @doc """
  Does this Mac have a Touch Bar? Its device tree says so: a touchscreen
  `apple,jNNN-touchbar` or the strip's panel `apple,summit`. Other Macs
  (and every other machine) have neither: nothing runs there, and the
  drivers, loaded by hardware ID, never load.
  """
  def present?(dt \\ "/proc/device-tree") do
    Path.wildcard(Path.join(dt, "soc/*/*/compatible"))
    |> Enum.any?(fn file ->
      case File.read(file) do
        {:ok, text} -> text |> String.split(<<0>>, trim: true) |> Enum.any?(&(&1 =~ ~r/^apple,j\d+-touchbar$/ or &1 == "apple,summit"))
        _ -> false
      end
    end)
  end

  @doc "The Touch Bar's DRM card (`/dev/dri/cardN`, the one `adpdrm` drives), or nil."
  def card(sys \\ "/sys/class/drm") do
    Path.wildcard(Path.join(sys, "card*"))
    |> Enum.filter(&Regex.match?(~r/card\d+$/, &1))
    |> Enum.sort()
    |> Enum.find_value(fn dir -> if driver(Path.join(dir, "device")) in ["adp", "adpdrm"], do: "/dev/dri/" <> Path.basename(dir) end)
  end

  @doc "The Touch Bar's touchscreen (`/dev/input/eventN`), or nil."
  def input(sys \\ "/sys/class/input") do
    Path.wildcard(Path.join(sys, "event*"))
    |> Enum.sort()
    |> Enum.find_value(fn dir -> if input?(Path.join(dir, "device")), do: "/dev/input/" <> Path.basename(dir) end)
  end

  @doc """
  Is the input device at `dir` (its sysfs directory, `/sys/class/input/eventN/device`)
  the Touch Bar (`MacBookPro17,1 Touch Bar`, driven by `apple-z2`)? Photon leaves it alone.
  """
  def input?(dir) do
    name =
      case File.read(Path.join(dir, "name")) do
        {:ok, n} -> String.trim(n)
        _ -> ""
      end

    name =~ ~r/Touch Bar$/ or driver(Path.join(dir, "device")) == "apple-z2"
  end

  defp driver(dev) do
    case File.read_link(Path.join(dev, "driver")) do
      {:ok, link} -> Path.basename(link)
      _ -> nil
    end
  end

  # -- the strip: what is where -------------------------------------------

  @doc """
  The controls on a strip `w` pixels long (2008): `[%{id, kind, x, w}]`,
  `kind` `:button`, `:slider` or `:key` (`key` its name in
  `Lepton.TouchBar.Keys.codes/0`). `mode` `:controls`: brightness on
  the left, volume on the right, as on the Mac's own Control Strip, and
  `fn` between them; `:keys`: `×` (back to the controls), Esc and F1 to
  F12.
  """
  def layout(w, mode \\ :controls)

  def layout(w, :keys) do
    m = 16
    gap = 8
    b = 120
    names = [:esc | for(n <- 1..12, do: :"f#{n}")]
    k = div(w - 2 * m - b - 2 * gap - (length(names) - 1) * gap, length(names))

    [%{id: :close, kind: :button, x: m, w: b}] ++
      for {name, i} <- Enum.with_index(names) do
        %{id: name, kind: :key, key: name, x: m + b + 2 * gap + i * (k + gap), w: k}
      end
  end

  def layout(w, :controls) do
    m = 16
    gap = 8
    b = 120
    # (two sliders, six buttons and the gaps between them, at most 360 each)
    s = min(360, max(div(w - 2 * m - 6 * b - 8 * gap - 64, 2), 120))
    right = w - m - (b + gap + b + gap + s + gap + b)
    left_end = m + b + gap + s + gap + b

    [
      %{id: :brightness_down, kind: :button, x: m, w: b},
      %{id: :brightness, kind: :slider, x: m + b + gap, w: s},
      %{id: :brightness_up, kind: :button, x: m + b + gap + s + gap, w: b},
      %{id: :fn, kind: :button, x: div(left_end + right - b, 2), w: b},
      %{id: :mute, kind: :button, x: right, w: b},
      %{id: :volume_down, kind: :button, x: right + b + gap, w: b},
      %{id: :volume, kind: :slider, x: right + 2 * (b + gap), w: s},
      %{id: :volume_up, kind: :button, x: right + 2 * (b + gap) + s + gap, w: b}
    ]
  end

  @doc "The control at `x` (pixels along the strip), or nil."
  def hit(items, x), do: Enum.find(items, &(x >= &1.x and x < &1.x + &1.w))

  # A slider's track: inside its box, a knob's radius from each end.
  @knob 12
  defp track(%{x: x, w: w}), do: {x + 20, w - 40}

  @doc "The level (0 to 100) a touch at `x` sets on `slider`."
  def level(slider, x) do
    {tx, tw} = track(slider)
    round(max(0, min(1, (x - tx) / tw)) * 100)
  end

  # -- drawing ------------------------------------------------------------

  @doc """
  The strip, `w` by `h` (2008 by 60), drawn: the levels in `st`
  (`brightness`: a percentage or nil without a backlight; `volume`,
  `muted`) and the control being touched (`pressed`). A `Canvas`.
  """
  def draw(w, h, st) do
    c = Canvas.new(w, h, Render.rgb(@bg))

    Enum.reduce(layout(w, st[:mode] || :controls), c, fn item, c ->
      face = if st[:pressed] == item.id, do: @pressed, else: @button

      c
      |> rounded(item.x, 2, item.w, h - 4, 10, Render.rgb(face))
      |> control(item, h, Map.put(st, :face, Render.rgb(face)))
    end)
  end

  defp control(c, %{kind: :slider, id: id} = item, h, st) do
    {tx, tw} = track(item)
    cy = div(h, 2)
    {value, color} = if id == :brightness, do: {st[:brightness], @sun}, else: {st[:volume], if(st[:muted], do: @muted, else: @level)}
    c = rounded(c, tx, cy - 4, tw, 8, 4, Render.rgb(@track))

    case value do
      nil ->
        c

      v ->
        fill = round(tw * max(0, min(100, v)) / 100)
        c |> rounded(tx, cy - 4, max(fill, 8), 8, 4, Render.rgb(color)) |> disc(tx + fill, cy, @knob, Render.rgb(color))
    end
  end

  defp control(c, %{kind: :key, key: key, x: x, w: w}, h, st) do
    text = if key == :esc, do: "esc", else: key |> Atom.to_string() |> String.upcase()
    label(c, x + div(w, 2), div(h, 2), text, Render.rgb(@icon), st.face)
  end

  defp control(c, %{id: :fn, x: x, w: w}, h, st), do: label(c, x + div(w, 2), div(h, 2), "fn", Render.rgb(@icon), st.face)
  defp control(c, %{id: :close, x: x, w: w}, h, _st), do: cross(c, x + div(w, 2), div(h, 2), Render.rgb(@icon))

  defp control(c, %{id: id, x: x, w: w}, h, st) do
    cx = x + div(w, 2)
    cy = div(h, 2)
    white = Render.rgb(@icon)

    case id do
      :brightness_down -> sun(c, cx, cy, 6, 12, 3, white)
      :brightness_up -> sun(c, cx, cy, 9, 17, 4, white)
      :volume_down -> c |> speaker(cx - 12, cy, white) |> waves(cx - 12, cy, 1, white)
      :volume_up -> c |> speaker(cx - 16, cy, white) |> waves(cx - 16, cy, 3, white)
      :mute -> c |> speaker(cx - 14, cy, if(st[:muted], do: Render.rgb(@muted), else: white)) |> cross(cx + 10, cy, if(st[:muted], do: Render.rgb(@muted), else: white))
    end
  end

  # A box with rounded corners of radius r.
  defp rounded(c, x, y, w, h, r, color) do
    r = min(r, div(min(w, h), 2))

    Enum.reduce(0..(h - 1)//1, c, fn i, c ->
      d = min(i, h - 1 - i)
      inset = if d < r, do: r - round(:math.sqrt(r * r - (r - d - 0.5) * (r - d - 0.5))), else: 0
      Canvas.fill(c, x + inset, y + i, w - 2 * inset, 1, color)
    end)
  end

  defp disc(c, cx, cy, r, color) do
    Enum.reduce(-r..r, c, fn dy, c ->
      half = round(:math.sqrt(max(r * r - dy * dy, 0)))
      Canvas.fill(c, cx - half, cy + dy, 2 * half + 1, 1, color)
    end)
  end

  # A sun: a disc and eight rays (squares of side `ray`) at distance `d`.
  defp sun(c, cx, cy, r, d, ray, color) do
    Enum.reduce(0..7, disc(c, cx, cy, r, color), fn k, c ->
      a = k * :math.pi() / 4
      rx = cx + round(d * :math.cos(a)) - div(ray, 2)
      ry = cy + round(d * :math.sin(a)) - div(ray, 2)
      Canvas.fill(c, rx, ry, ray, ray, color)
    end)
  end

  # A speaker facing right, its back at x: a box and a cone.
  defp speaker(c, x, cy, color) do
    c = Canvas.fill(c, x, cy - 5, 7, 11, color)
    Enum.reduce(0..9, c, fn i, c -> Canvas.fill(c, x + 7 + i, cy - 5 - i, 1, 11 + 2 * i, color) end)
  end

  # Sound waves in front of a speaker whose back is at x: arcs.
  defp waves(c, x, cy, n, color) do
    for k <- 1..n, deg <- -45..45//5, reduce: c do
      c ->
        r = 10 + 7 * k
        a = deg * :math.pi() / 180
        Canvas.fill(c, x + 10 + round(r * :math.cos(a)), cy + round(r * :math.sin(a)) - 1, 3, 3, color)
    end
  end

  # Text twice the font's size (16 by 32 a character), centred on (cx, cy), on `face`.
  defp label(c, cx, cy, text, color, face) do
    tw = Canvas.text_width(text)
    small = Canvas.new(tw, 16, face) |> Canvas.text(0, 0, text, color, face, bold: true)
    rows = for row <- Canvas.rows(small), big = for(<<px::binary-size(4) <- row>>, into: <<>>, do: px <> px), r <- [big, big], do: r
    Canvas.blit(c, cx - tw, cy - 16, rows)
  end

  defp cross(c, cx, cy, color) do
    for i <- -6..6, reduce: c do
      c -> c |> Canvas.fill(cx + i - 1, cy + i - 1, 3, 3, color) |> Canvas.fill(cx + i - 1, cy - i - 1, 3, 3, color)
    end
  end

  @doc """
  The strip's rows for the panel: `[{0, y, pixels}]`. Landscape panels
  take them as drawn; the Touch Bar's (60 wide, 2008 tall) a quarter
  turn clockwise: the strip's left end at the top, its top edge on the
  right.
  """
  def panel_rows(%Canvas{} = c, panel_w, panel_h) when panel_w >= panel_h do
    c |> Canvas.rows() |> Enum.with_index() |> Enum.map(fn {px, y} -> {0, y, px} end)
  end

  def panel_rows(%Canvas{} = c, _panel_w, _panel_h) do
    rows = c |> Canvas.rows() |> Enum.reverse() |> List.to_tuple()
    h = tuple_size(rows)

    for x <- 0..(c.w - 1) do
      {0, x, IO.iodata_to_binary(for(y <- 0..(h - 1), do: binary_part(elem(rows, y), x * 4, 4)))}
    end
  end

  # -- touches ------------------------------------------------------------

  @doc """
  One input event, decoded: `{touches, state}`, a touch being `{:down, x}`,
  `{:move, x}` or `:up` (x the raw position along the strip), reported at
  each SYN_REPORT. A finger is the kernel's single-touch emulation
  (`BTN_TOUCH`, `ABS_X`), else the first multitouch slot's.
  """
  def decode(type, code, value, st \\ touch_state())

  def decode(@ev_key, @btn_touch, v, st), do: {[], %{st | touch: v != 0, btn: true}}
  def decode(@ev_abs, @abs_x, v, st), do: {[], %{st | x: v}}
  def decode(@ev_abs, @abs_mt_position_x, v, %{btn: false} = st), do: {[], %{st | x: v}}
  def decode(@ev_abs, @abs_mt_tracking_id, v, %{btn: false} = st), do: {[], %{st | touch: v >= 0}}

  def decode(@ev_syn, 0, _v, st) do
    events =
      cond do
        st.x == nil -> []
        st.touch and not st.was -> [{:down, st.x}]
        st.touch and st.x != st.sent_x -> [{:move, st.x}]
        not st.touch and st.was -> [:up]
        true -> []
      end

    {events, %{st | was: st.touch, sent_x: if(st.touch, do: st.x, else: nil)}}
  end

  def decode(_type, _code, _value, st), do: {[], st}

  @doc "No finger down yet: `decode/4`'s first state."
  def touch_state, do: %{x: nil, touch: false, was: false, btn: false, sent_x: nil}

  # -- running ------------------------------------------------------------

  @doc "At boot, on a Mac with a Touch Bar: bring it up in the background."
  def start do
    if Lepton.Asahi.mac?() and present?() do
      spawn(fn -> run() end)
    end

    :ok
  end

  defp run do
    case wait_for(&card/0, @wait) do
      nil ->
        Logger.warning("touchbar: the Touch Bar's display didn't come up (adpdrm, panel-summit)")

      card ->
        case Lepton.DRM.open(card) do
          {:ok, drm} ->
            Logger.info("touchbar: #{card}, #{drm.width}x#{drm.height}")
            me = self()
            w = max(drm.width, drm.height)
            h = min(drm.width, drm.height)
            spawn_link(fn -> read_touches(me, w) end)
            backlight = Lepton.Brightness.touch_bar()
            lit = backlight && lit_level(backlight)
            st = %{drm: drm, w: w, h: h, items: layout(w), mode: :controls, keys: keys(), pressed: nil, repeat: nil, touched: now(), light: :on, backlight: backlight, lit: lit, shown: nil}
            Process.send_after(self(), :tick, @refresh)
            # (the kernel starts the strip's backlight at 0: dark)
            loop(st |> light(100) |> levels() |> show())

          {:error, reason} ->
            Logger.warning("touchbar: #{card}: #{inspect(reason)}")
        end
    end
  end

  defp wait_for(fun, 0), do: fun.()

  defp wait_for(fun, n) do
    case fun.() do
      nil -> Process.sleep(1000); wait_for(fun, n - 1)
      found -> found
    end
  end

  # The Touch Bar backlight's level when lit: as the kernel set it (its full brightness if off).
  defp lit_level(dir) do
    case Lepton.Brightness.read(dir) do
      {:ok, %{percent: p}} when p > 0 -> p
      _ -> 100
    end
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp loop(st) do
    receive do
      {:touch, event} -> st |> touch(latest(event)) |> loop()
      :repeat -> st |> repeat() |> loop()
      :tick -> st |> tick() |> loop()
      _ -> loop(st)
    end
  end

  # (a finger moving sends more than the strip can be drawn: the last place it moved to)
  defp latest({:move, _} = event) do
    receive do
      {:touch, {:move, _} = newer} -> latest(newer)
    after
      0 -> event
    end
  end

  defp latest(event), do: event

  # A touch while dark only lights the strip.
  defp touch(%{light: :off} = st, {:down, _}), do: st |> wake() |> show()
  defp touch(%{light: :off} = st, _), do: st

  defp touch(st, {:down, x}) do
    st = wake(st)

    case hit(st.items, x) do
      nil ->
        st

      %{kind: :slider} = item ->
        act(item, x)
        show(levels(%{st | pressed: item.id}))

      %{kind: :key} = item ->
        Lepton.TouchBar.Keys.key(st.keys, item.key, true)
        show(%{st | pressed: item.id})

      %{id: :fn} ->
        mode(st, :keys)

      %{id: :close} ->
        mode(st, :controls)

      item ->
        act(item, x)
        timer = if item.id != :mute, do: Process.send_after(self(), :repeat, @repeat_delay)
        show(levels(%{st | pressed: item.id, repeat: {item, timer, x}}))
    end
  end

  defp touch(%{pressed: nil} = st, {:move, _}), do: st

  defp touch(st, {:move, x}) do
    st = %{st | touched: now()}

    case Enum.find(st.items, &(&1.id == st.pressed)) do
      %{kind: :slider} = item -> act(item, x); show(levels(st))
      # (a held button repeats while the finger stays on it)
      _ -> %{st | repeat: with({item, t, _} <- st.repeat, do: {item, t, x})}
    end
  end

  defp touch(st, :up) do
    cancel(st.repeat)

    case Enum.find(st.items, &(&1.id == st.pressed)) do
      %{kind: :key, key: key} -> Lepton.TouchBar.Keys.key(st.keys, key, false)
      _ -> :ok
    end
    show(%{st | pressed: nil, repeat: nil, touched: now()})
  end

  defp repeat(%{repeat: {item, _, x}} = st) do
    if hit(st.items, x) == item, do: act(item, x)
    show(levels(%{st | repeat: {item, Process.send_after(self(), :repeat, @repeat_every), x}}))
  end

  defp repeat(st), do: st

  # The controls or the function keys (the touch that switched isn't a press).
  defp mode(st, mode), do: show(levels(%{st | mode: mode, items: layout(st.w, mode), pressed: nil}))

  # The function keys' keyboard, made at start.
  defp keys do
    case Lepton.TouchBar.Keys.open() do
      {:ok, dev} ->
        dev

      {:error, reason} ->
        Logger.warning("touchbar: no function keys (uinput: #{inspect(reason)})")
        nil
    end
  end

  defp cancel({_, timer, _}) when is_reference(timer), do: Process.cancel_timer(timer)
  defp cancel(_), do: :ok

  defp act(%{id: :brightness} = item, x), do: Lepton.Brightness.set(max(level(item, x), 1))
  defp act(%{id: :volume} = item, x), do: Lepton.Sound.set_volume(level(item, x))
  defp act(%{id: :brightness_down}, _), do: Lepton.Brightness.change(-@step)
  defp act(%{id: :brightness_up}, _), do: Lepton.Brightness.change(@step)
  defp act(%{id: :volume_down}, _), do: Lepton.Sound.change(-@step)
  defp act(%{id: :volume_up}, _), do: Lepton.Sound.change(@step)
  defp act(%{id: :mute}, _), do: Lepton.Sound.mute(:toggle)

  # Every @refresh: the levels again (others change them), and the light.
  defp tick(st) do
    Process.send_after(self(), :tick, @refresh)
    idle = now() - st.touched

    cond do
      st.pressed != nil -> show(levels(st))
      st.light != :off and idle >= @off_after -> dark(st)
      st.light == :on and idle >= @dim_after -> light(%{st | light: :dim}, 20)
      st.light == :off -> st
      true -> show(levels(st))
    end
  end

  defp wake(%{light: :on} = st), do: %{st | touched: now()}
  defp wake(st), do: light(%{st | light: :on, touched: now(), shown: nil}, 100) |> levels()

  # The Touch Bar's backlight at `percent` of its lit level.
  defp light(%{backlight: nil} = st, _), do: st

  defp light(st, percent) do
    Lepton.Brightness.write(st.backlight, max(round(st.lit * percent / 100), 1))
    st
  end

  defp dark(st) do
    black = :binary.copy(Render.rgb(@bg), st.drm.width)
    Lepton.DRM.write(st.drm, for(y <- 0..(st.drm.height - 1), do: {0, y, black}))
    if st.backlight, do: Lepton.Brightness.write(st.backlight, 0)
    %{st | light: :off, shown: :dark}
  end

  defp levels(st) do
    sound = Lepton.Sound.status()

    bright =
      case Lepton.Brightness.status() do
        {:ok, %{percent: p}} -> p
        _ -> nil
      end

    Map.merge(st, %{brightness: bright, volume: sound.volume, muted: sound.muted})
  end

  # Draw the strip if anything on it changed.
  defp show(%{light: :off} = st), do: st

  defp show(st) do
    view = Map.take(st, [:brightness, :volume, :muted, :pressed, :mode])

    if view == st.shown do
      st
    else
      rows = draw(st.w, st.h, view) |> panel_rows(st.drm.width, st.drm.height)
      Lepton.DRM.write(st.drm, rows)
      %{st | shown: view}
    end
  end

  # The touchscreen's reader: touches to `to` as {:touch, {:down, x}} (x
  # in pixels along the strip), {:touch, {:move, x}}, {:touch, :up}.
  defp read_touches(to, w) do
    case wait_for(&input/0, @wait) do
      nil ->
        Logger.warning("touchbar: no Touch Bar touchscreen (apple-z2: the Mac's firmware, apple/dfrmtfw-*.bin?)")

      dev ->
        {:ok, f} = :file.open(dev, [:read, :raw, :binary])
        range = absinfo(f, @abs_x) || absinfo(f, @abs_mt_position_x) || {0, 23_045}
        Logger.info("touchbar: touches from #{dev}")
        touches(f, to, {range, w}, touch_state())
    end
  end

  @doc "A raw position along the strip (`lo..hi`, the touchscreen's range) in pixels of a strip `w` long."
  def scale(x, {lo, hi}, w), do: round((x - lo) * w / max(hi - lo, 1))

  defp touches(f, to, {range, w} = scale, st) do
    case :file.read(f, @event_size) do
      {:ok, <<_time::binary-size(16), type::little-16, code::little-16, value::little-signed-32>>} ->
        {events, st} = decode(type, code, value, st)
        for e <- events, do: send(to, {:touch, with({kind, x} <- e, do: {kind, scale(x, range, w)})})
        touches(f, to, scale, st)

      {:ok, _short} ->
        touches(f, to, scale, st)

      error ->
        Logger.warning("touchbar: reading touches failed: #{inspect(error)}")
    end
  end

  # EVIOCGABS(axis): struct input_absinfo {value, minimum, maximum, fuzz, flat, resolution}.
  defp absinfo(f, axis) do
    case Lepton.FD.ioctl(f, 0x80184540 + axis, <<0::size(24 * 8)>>) do
      {:ok, _, <<_::signed-native-32, min::signed-native-32, max::signed-native-32, _::binary>>} when max > min -> {min, max}
      _ -> nil
    end
  end
end
