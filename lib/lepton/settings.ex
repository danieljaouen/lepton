defmodule Lepton.Settings do
  @moduledoc """
  `settings` (the Desktop's Start menu: Settings): the mouse's, the
  keyboard's and the displays' settings on one screen, changed with the
  arrow keys, Enter or a click, at once and for good (`Lepton.Keyboard`
  keeps the first ones, Photon follows them):

    * the pointer's speed, 1 to 10 (`mouse speed`);
    * scrolling, natural or traditional (`mouse scroll`);
    * Caps Lock as another Ctrl (`keyboard caps`);
    * Alt and Super (a Mac's Cmd) swapped (`keyboard swap-alt`);
    * the classic desktop's dark mode (`theme`) and wallpaper
      (`wallpaper`), which `Lepton.Look` keeps;
    * each display's scale (`photon display scale`): a line for every
      display the desktop is on now, which come and go as monitors are
      plugged in and out (looked at every second), and none without a
      desktop. Mirrored displays share the first one's.

  `key/3` (what a key does) is pure; `run/1` reads keys and applies what
  they change.
  """

  alias Lepton.{Keyboard, Photon, TTY}
  alias Lepton.Photon.Scales

  # (then {:scale, i} for each display: items/1)
  @items [:speed, :scroll, :caps, :swap_alt, :dark, :wallpaper]
  # How often to look for displays plugged in or out.
  @look 1000
  # Where the items' lines start (screen rows, from 0), the labels' width,
  # and the column of the speed bar's first cell.
  @first 2
  @label_w 22
  @bar_col 2 + @label_w

  def main(_args, ctx) do
    if ctx.tty == nil do
      Lepton.IO.err(ctx, "settings: needs a terminal (without one: mouse speed N, mouse scroll ..., keyboard caps ..., keyboard swap-alt ..., theme ..., wallpaper ..., photon display scale ...)")
      2
    else
      run(ctx)
    end
  end

  @doc "The settings screen on `ctx`'s terminal, until q (or Esc)."
  def run(ctx) do
    tty = ctx.tty
    TTY.set_mode(tty, :raw)
    TTY.write(tty, "\e[?1049h\e[?25l" <> Lepton.ListMouse.on())

    try do
      loop(%{tty: tty, sel: 0, drawn: nil})
    after
      TTY.write(tty, Lepton.ListMouse.off() <> "\e[0m\e[?25h\e[?1049l")
      TTY.set_mode(tty, :cooked)
    end
  end

  defp loop(st) do
    values = values(Keyboard.state(), Lepton.Look.state(), displays())
    # (the display it was on may be gone)
    st = %{st | sel: min(st.sel, length(items(values)) - 1)}
    {_rows, cols} = size = TTY.size(st.tty)
    lines = lines(st.sel, values, cols)
    if st.drawn != {size, lines}, do: TTY.write(st.tty, ["\e[H\e[2J", Enum.join(lines, "\r\n")])
    st = %{st | drawn: {size, lines}}

    case key(st, TTY.read_key(st.tty, @look), values) do
      :quit ->
        0

      {st, nil} ->
        loop(st)

      {st, change} ->
        apply_change(change)
        loop(st)
    end
  end

  defp apply_change({:speed, n}), do: Keyboard.set_speed(n)
  defp apply_change({:scroll, how}), do: Keyboard.set_scroll(how)
  defp apply_change({:caps, caps}), do: Keyboard.set_caps(caps)
  defp apply_change({:swap_alt, on?}), do: Keyboard.set_swap_alt(on?)
  defp apply_change({:dark, on?}), do: Lepton.Look.set_theme(if(on?, do: :dark, else: :light))
  defp apply_change({:wallpaper, id}), do: Lepton.Look.set_wallpaper(id)

  defp apply_change({:scale, i, pct}), do: Photon.display_scale(Photon, i, pct)

  # The displays whose scale can be set: those of the desktop that's running.
  defp displays do
    case Photon.displays(Photon) do
      %{mode: :mirror, displays: [first | _]} -> [first]
      %{displays: ds} -> ds
    end
  catch
    :exit, _ -> []
  end

  @doc false
  # The settings shown, from Lepton.Keyboard's state, Lepton.Look's and
  # the displays (Lepton.Photon.displays/1).
  def values(kb, look \\ %{theme: :light, wallpaper: "teal"}, displays \\ []) do
    %{speed: Map.get(kb, :speed, 5), scroll: Map.get(kb, :scroll, :natural), caps: Map.get(kb, :caps, :lock), swap_alt: Map.get(kb, :swap_alt, false),
      dark: look.theme == :dark, wallpaper: look.wallpaper, displays: displays}
  end

  defp items(%{displays: ds}), do: @items ++ for({_, i} <- Enum.with_index(ds), do: {:scale, i})

  @doc """
  What a key does, given `values` (`values/1`): `:quit`, or `{st, change}`
  where `change` is nil or the setting to make (`{:speed, 7}`,
  `{:scroll, :traditional}`, `{:caps, :ctrl}`, `{:swap_alt, true}`,
  `{:dark, true}`, `{:wallpaper, "dusk"}`, `{:scale, 0, 150}`: the first
  display).
  """
  def key(st, k, values) do
    items = items(values)
    item = Enum.at(items, st.sel)
    n = length(items)

    case k do
      k when k in ["q", "ESC", "C-c", "C-g"] -> :quit
      k when k in ["<down>", "j", "C-n", "TAB"] -> {%{st | sel: min(st.sel + 1, n - 1)}, nil}
      k when k in ["<up>", "k", "C-p"] -> {%{st | sel: max(st.sel - 1, 0)}, nil}
      k when k in ["<left>", "h", "-", "C-b"] -> {st, change(item, -1, values)}
      k when k in ["<right>", "l", "+", "=", "C-f", "RET", "SPC"] -> {st, change(item, 1, values)}
      {:mouse, :press, :left, x, row, _} -> click(st, x, row - @first, values)
      {:mouse, :press, :wheel_up, _, _, _} -> {%{st | sel: max(st.sel - 1, 0)}, nil}
      {:mouse, :press, :wheel_down, _, _, _} -> {%{st | sel: min(st.sel + 1, n - 1)}, nil}
      _ -> {st, nil}
    end
  end

  # A click on an item selects it; on the speed bar, sets the speed there;
  # on a scale's ◀ or ▶, a step down or up; on the others, changes them.
  defp click(st, x, i, values) when i >= 0 do
    st = if i < length(items(values)), do: %{st | sel: i}, else: st

    case Enum.at(items(values), i) do
      nil ->
        {st, nil}

      :speed ->
        cell = x - @bar_col
        if cell in 0..9 and cell + 1 != values.speed, do: {st, {:speed, cell + 1}}, else: {st, nil}

      # (◀ 150% ▶: the arrows with the space beside each)
      {:scale, _} = item ->
        cond do
          x - @bar_col in 0..1 -> {st, change(item, -1, values)}
          x - @bar_col in 6..8 -> {st, change(item, 1, values)}
          true -> {st, nil}
        end

      item ->
        {st, change(item, 1, values)}
    end
  end

  defp click(st, _x, _i, _values), do: {st, nil}

  # The setting one step on (+1) or back (-1); the two-way ones just flip.
  defp change(:speed, d, %{speed: s}) do
    new = (s + d) |> max(1) |> min(10)
    if new != s, do: {:speed, new}
  end

  defp change(:scroll, _d, %{scroll: s}), do: {:scroll, if(s == :natural, do: :traditional, else: :natural)}
  defp change(:caps, _d, %{caps: c}), do: {:caps, if(c == :ctrl, do: :lock, else: :ctrl)}
  defp change(:swap_alt, _d, %{swap_alt: on?}), do: {:swap_alt, not on?}
  defp change(:dark, _d, %{dark: on?}), do: {:dark, not on?}

  defp change({:scale, i}, d, %{displays: ds}) do
    %{width: w, height: h, scale: pct} = Enum.at(ds, i)
    if new = Scales.step(w, h, pct, d), do: {:scale, i, new}
  end

  # The built-in wallpapers in turn (from a picture: the first or the last).
  defp change(:wallpaper, d, %{wallpaper: w}) do
    ids = Enum.map(Lepton.Look.wallpapers(), &elem(&1, 0))
    i = Enum.find_index(ids, &(&1 == w)) || if(d > 0, do: -1, else: 0)
    {:wallpaper, Enum.at(ids, rem(i + d + length(ids), length(ids)))}
  end

  # -- drawing ----------------------------------------------------------------------------------

  @doc false
  def lines(sel, values, cols) do
    items =
      for {item, i} <- Enum.with_index(items(values)) do
        {label, value} = row(item, values)
        text = "  " <> String.pad_trailing(label, @label_w) <> value
        if i == sel, do: "\e[7m" <> String.pad_trailing(text, max(cols, 1)) <> "\e[0m", else: text
      end

    ["\e[1m Settings\e[0m", "" | items] ++
      ["", " " <> about(Enum.at(items(values), sel), values), "",
       "\e[2m ↑↓: choose   ←→, Enter or a click: change   q: done   (kept at once, across reboots)\e[0m"]
  end

  defp row(:speed, %{speed: s}), do: {"Mouse speed", String.duplicate("█", s) <> String.duplicate("░", 10 - s) <> "  #{s}" <> if(s == 5, do: " (default)", else: "")}
  defp row(:scroll, %{scroll: s}), do: {"Scrolling", if(s == :natural, do: "Natural (as on a Mac)", else: "Traditional")}
  defp row(:caps, %{caps: c}), do: {"Caps Lock", if(c == :ctrl, do: "Ctrl", else: "Caps Lock")}
  defp row(:swap_alt, %{swap_alt: on?}), do: {"Swap Alt and Cmd", if(on?, do: "On (Cmd is Alt)", else: "Off")}
  defp row(:dark, %{dark: on?}), do: {"Dark mode", if(on?, do: "On", else: "Off")}
  defp row(:wallpaper, %{wallpaper: w}), do: {"Wallpaper", "◀ " <> Lepton.Look.wallpaper_name(w) <> " ▶"}

  defp row({:scale, i}, %{displays: ds}) do
    d = Enum.at(ds, i)
    label = if length(ds) > 1, do: "Display #{i + 1} scale", else: "Display scale"
    # (as wide whatever the number: the ▶ stays under the pointer)
    {label, "◀ " <> String.pad_leading("#{d.scale}%", 4) <> " ▶  " <> Enum.join(Enum.reject([d.name, "#{d.width}x#{d.height}"], &is_nil/1), ", ")}
  end

  defp about({:scale, i}, %{displays: ds}) do
    {w, h} = Enum.at(ds, i).desktop
    "How big things are here: #{w}x#{h} fits. Sharpest at 100%, 200% and 300%."
  end

  defp about(item, _values), do: about(item)

  defp about(:speed), do: "How fast the pointer moves, for the mouse and the touchpad (faster on a wide display)."
  defp about(:scroll), do: "Natural: the content follows your fingers. Traditional: the wheel moves the view."
  defp about(:caps), do: "Ctrl: Caps Lock is another Ctrl, on the desktop and the console."
  defp about(:dark), do: "On: the classic desktop's taskbar, menus and window frames are dark."
  defp about(:wallpaper), do: "The desktop's background; for a picture: right-click the desktop, or wallpaper FILE."
  defp about(:swap_alt), do: "On: Super (a Mac's Cmd) is Alt and Alt is Super, so Cmd sits where Alt does on a PC."
end
