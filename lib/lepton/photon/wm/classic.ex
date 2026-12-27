defmodule Lepton.Photon.WM.Classic do
  @moduledoc """
  The classic desktop: a Windows 95-style window manager for Photon.

  Grey 3D window frames with a navy title bar and minimize, maximize and
  close buttons; a teal desktop with icons (double-click to open); a
  taskbar with a Start button and menu, a button for each window (click
  to focus, again to minimize), a tray (the keyboard and its menu of
  input sources, Wi-Fi, Bluetooth, the volume,
  an emoji picker, dictation's microphone) and a clock. Ctrl+Esc opens the Start menu; Ctrl+Alt+Space, the search (apps and open windows). Drawn with `Lepton.Photon.Canvas` and Lepton's own pixel art.
  """

  @behaviour Lepton.Photon.WM

  alias Lepton.Photon.{Canvas, Render}

  @face "#c0c0c0"
  @white "#ffffff"
  @shadow "#808080"
  @dark "#000000"
  @navy "#000080"

  # frame: 4-pixel bevelled border, an 18-pixel title bar, 2 pixels of gap
  @border 4
  @title 18
  @top @border + @title + 2

  @taskbar 28
  @start_w 68
  @item_h 24
  @separator_h 8
  @menu_w 196
  @banner 22

  @menu [
    {"Firefox", :web, [app: "firefox", title: "Firefox"]},
    {"Firefox (Tor)", :tor_web, [tor_firefox: true, title: "Firefox (Tor)"]},
    {"Terminal", :terminal, []},
    {"Text Editor", :editor, [command: "le", title: "Text Editor"]},
    {"Typst Editor", :typst, [command: "le --typst", title: "Typst Editor"]},
    {"Reader", :reader, [reader: true, title: "Reader"]},
    {"Wikipedia", :wikipedia, [wikipedia: true, title: "Wikipedia"]},
    {"System Monitor", :monitor, [command: "top", title: "System Monitor"]},
    {"Media Player", :media, [command: "play", title: "Media Player"]},
    {"Radio", :radio, [command: "radio", title: "Radio"]},
    {"Camera", :camera, [camera: true, title: "Camera"]},
    {"Photo", :photo, [photo: true, title: "Photo"]},
    {"GIMP", :gimp, [app: "gimp", title: "GIMP"]},
    {"Torrents", :torrent, [command: "torrent", title: "Torrents"]},
    {"IRC", :irc, [command: "irc", title: "IRC"]},
    {"SNES", :snes, [command: "snes", title: "SNES"]},
    {"Burn ISO", :burn, [command: "burn", title: "Burn ISO"]},
    {"Printers", :printer, [command: "printers; read -p 'Press Enter to close. ' x", title: "Printers"]},
    {"Passwords", :vault, [vault: true, title: "Passwords"]},
    {"Monero", :monero, [monero: true, title: "Monero"]},
    {"Settings", :settings, [command: "settings", title: "Settings"]},
    {"Help", :help, [command: "help | less", title: "Help"]},
    :separator,
    {"Exit Desktop...", :exit, :quit}
  ]

  @icons [
    {"Firefox", :web, [app: "firefox", title: "Firefox"]},
    {"Terminal", :terminal, []},
    {"Text Editor", :editor, [command: "le", title: "Text Editor"]},
    {"Typst Editor", :typst, [command: "le --typst", title: "Typst Editor"]},
    {"Reader", :reader, [reader: true, title: "Reader"]},
    {"System Monitor", :monitor, [command: "top", title: "System Monitor"]},
    {"Media Player", :media, [command: "play", title: "Media Player"]},
    {"Radio", :radio, [command: "radio", title: "Radio"]},
    {"Torrents", :torrent, [command: "torrent", title: "Torrents"]},
    {"IRC", :irc, [command: "irc", title: "IRC"]},
    {"SNES", :snes, [command: "snes", title: "SNES"]},
    {"Burn ISO", :burn, [command: "burn", title: "Burn ISO"]},
    {"Passwords", :vault, [vault: true, title: "Passwords"]},
    {"Monero", :monero, [monero: true, title: "Monero"]},
    {"Camera", :camera, [camera: true, title: "Camera"]},
    {"Photo", :photo, [photo: true, title: "Photo"]},
    {"GIMP", :gimp, [app: "gimp", title: "GIMP"]}
  ]

  @impl true
  # The taskbar is on the primary display (`bar_w` wide, `h` high); the
  # desktop (`desk`) may extend past it.
  def init(w, h, [{_, _, pw, ph} | _] = displays), do: %{desk: {w, h}, displays: displays, h: ph, bar_w: pw, menu: false, hover: nil, selected: nil, volume: false, wifi: false, bluetooth: false, emoji: nil, spot: nil, keyboard: false, context: nil}

  # -- frames ----------------------------------------------------------------------------------

  @impl true
  def frame_size(w, h), do: {w + 2 * @border, h + @top + @border}

  @impl true
  def content_offset, do: {@border, @top}

  @impl true
  def frame_part(fw, fh, px, py) do
    by = @border + 2

    cond do
      px >= fw - 12 and py >= fh - 12 -> :corner
      py >= by and py < by + 14 and px >= fw - 22 and px < fw - 6 -> :close
      py >= by and py < by + 14 and px >= fw - 40 and px < fw - 24 -> :maximize
      py >= by and py < by + 14 and px >= fw - 56 and px < fw - 40 -> :minimize
      py < @top and py >= @border and px >= @border and px < fw - @border -> :title
      px < @border or px >= fw - @border or py < @border or py >= fh - @border -> :border
      py < @top -> :title
      true -> :content
    end
  end

  @impl true
  def decorations(title, fw, focused?, maximized?) do
    bar = Render.rgb(if focused?, do: pal(:navy), else: pal(:inactive))
    text = Render.rgb(if focused?, do: pal(:sel), else: pal(:inactive_text))

    c =
      Canvas.new(fw, @top, Render.rgb(pal(:face)))
      |> edges(fw)
      |> Canvas.fill(@border, @border, fw - 2 * @border, @title, bar)
      |> Canvas.text(@border + 4, @border + 1, title || "", text, bar, bold: true, max_w: max(fw - 2 * @border - 64, 0))

    c =
      [{fw - 22, :close}, {fw - 40, if(maximized?, do: :restore, else: :maximize)}, {fw - 56, :minimize}]
      |> Enum.reduce(c, fn {x, glyph}, c -> c |> Canvas.bevel(x, @border + 2, 16, 14, :raised) |> button_glyph(x, @border + 2, glyph) end)

    Canvas.rows(c)
  end

  # The frame's top bevel (rows 0-1) and its sides down the rows given.
  defp edges(c, fw) do
    light = Render.rgb(pal(:light))
    white = Render.rgb(pal(:hi))
    shadow = Render.rgb(pal(:shadow))
    dark = Render.rgb(pal(:dark))

    c
    |> Canvas.fill(0, 0, fw - 1, 1, light)
    |> Canvas.fill(fw - 1, 0, 1, c.h, dark)
    |> Canvas.fill(1, 1, fw - 3, 1, white)
    |> Canvas.fill(0, 1, 1, c.h - 1, light)
    |> Canvas.fill(1, 2, 1, c.h - 2, white)
    |> Canvas.fill(fw - 2, 1, 1, c.h - 1, shadow)
  end

  @impl true
  def frame_layer(x, y, cw, ch, rows, _focused?, content_row) do
    {fw, fh} = frame_size(cw, ch)
    px = &Render.rgb/1
    left = IO.iodata_to_binary([px.(pal(:light)), px.(pal(:hi)), px.(pal(:face)), px.(pal(:face))])
    right = IO.iodata_to_binary([px.(pal(:face)), px.(pal(:face)), px.(pal(:shadow)), px.(pal(:dark))])
    plain = left <> :binary.copy(px.(pal(:face)), fw - 8) <> right
    above_bottom = px.(pal(:light)) <> :binary.copy(px.(pal(:shadow)), fw - 2) <> px.(pal(:dark))
    bottom = :binary.copy(px.(pal(:dark)), fw)
    rows = List.to_tuple(rows)

    row = fn
      r when r < @top -> elem(rows, r)
      r when r == fh - 1 -> bottom
      r when r == fh - 2 -> above_bottom
      r when r >= fh - @border -> plain
      r -> <<left::binary, content_row.(r - @top)::binary, right::binary>>
    end

    # (a part of a content row without making the row: Render.compose/4)
    part = fn
      r, px, n when r >= @top and r < fh - @border -> Render.slice([left, content_row.(r - @top), right], px * 4, n * 4)
      r, px, n -> binary_part(row.(r), px * 4, n * 4)
    end

    %{x: x, y: y, w: fw, h: fh, row: row, part: part}
  end

  # -- the desktop -------------------------------------------------------------------------------

  @impl true
  # The wallpaper (Lepton.Look): a colour, a gradient or a picture.
  def background(%{desk: {w, h}}), do: Lepton.Look.rows(Lepton.Look.state().wallpaper, w, h)

  # A role's colour in the theme in use (Lepton.Photon.Theme: light or dark).
  defp pal(role), do: Lepton.Photon.Theme.color(role)

  @impl true
  # (the taskbar is on the primary display only)
  def work_area(_s, {0, 0, w, h}), do: {0, 0, w, h - @taskbar}
  def work_area(_s, display), do: display

  @impl true
  def signature(s, info) do
    {s.menu, s.hover, s.selected, s.context, Lepton.Look.state(), s.spot, s.volume, s.wifi, s.bluetooth, s.emoji, s.keyboard, s.desk, s.displays, clock(), battery(), Lepton.Media.mounted(), sound(), Lepton.Wifi.summary(), Lepton.VPN.summary(), Lepton.Bluetooth.summary(), Lepton.Keyboard.state(), Lepton.Postgres.installed?(), Lepton.Dictation.status(), Enum.map(info, &{&1.key, &1.title, &1.focused, &1.minimized})}
  end

  @impl true
  def layers(s, info) do
    # (a picture not decoded yet: Photon draws the icons again once it is)
    {w, h} = s.desk
    wall = Lepton.Look.rows(Lepton.Look.state().wallpaper, w, h, cached: true)

    icons =
      for {{label, kind, _}, i} <- Enum.with_index(icons()) do
        {x, y, w, h} = icon_rect(i, s.h)
        selected? = s.selected == i

        c =
          on_wallpaper(wall, x, y, w, h)
          |> icon(div(w - 32, 2), 2, kind, 32)
          |> label(label, w, 38, selected?)

        layer(c, x, y)
      end

    above =
      [taskbar(s, info)] ++
        if(s.menu, do: [menu(s)], else: []) ++ if(s.keyboard, do: [keyboard_popup(s)], else: []) ++ if(s.volume, do: [volume_popup(s)], else: []) ++ if(s.wifi, do: [wifi_popup(s)], else: []) ++ if(s.bluetooth, do: [bt_popup(s)], else: []) ++
        if(s.emoji, do: [emoji_popup(s)], else: []) ++ if(s.spot, do: [spot_layer(s, info)], else: []) ++ if(s.context, do: [context_layer(s)], else: [])
    {icons, above}
  end

  # The desktop's icons: the apps, then a drive for each USB drive or SD
  # card that is mounted (Lepton.Media), which opens a terminal there.
  defp icons do
    drives = for m <- Lepton.Media.mounted(), name = Path.basename(m.dir), do: {name, :drive, [title: name, cwd: m.dir]}
    @icons ++ [postgres_icon(), tor_icon()] ++ tor_firefox_icon() ++ drives
  end

  # PostgreSQL: "Install PostgreSQL" until it is (installs it, creates the
  # database and starts the service), then psql on it.
  defp postgres_icon do
    if Lepton.Postgres.installed?(),
      do: {"PostgreSQL", :database, [command: "psql", title: "PostgreSQL"]},
      else: {"Install PostgreSQL", :database, [command: "sudo postgresql setup; read -p 'Press Enter to close. ' x", title: "Install PostgreSQL"]}
  end

  # Tor: "Install Tor" until it is (installs it and leaves it off), then
  # its status (on or off, connected or not, and how to turn it on).
  defp tor_icon do
    if Lepton.Tor.installed?(),
      do: {"Tor", :tor, [command: "tor status; read -p 'Press Enter to close. ' x", title: "Tor"]},
      else: {"Install Tor", :tor, [command: "sudo tor setup; read -p 'Press Enter to close. ' x", title: "Install Tor"]}
  end

  # Firefox through Tor (its own profile; Lepton.Tor.Firefox): once Tor is installed.
  defp tor_firefox_icon do
    if Lepton.Tor.installed?(), do: [{"Firefox (Tor)", :tor_web, [tor_firefox: true, title: "Firefox (Tor)"]}], else: []
  end

  # A canvas holding the wallpaper's pixels from {x, y}, w x h.
  defp on_wallpaper(wall, x, y, w, h) do
    rows =
      for r <- 0..(h - 1) do
        row = wall.(y + r)
        avail = max(min(w, div(byte_size(row), 4) - x), 0)
        binary_part(row, min(x * 4, byte_size(row)), avail * 4) <> :binary.copy(<<0, 0, 0, 255>>, w - avail)
      end

    %Canvas{w: w, h: h, rows: List.to_tuple(rows)}
  end

  # Under the name, a box of the wallpaper's colour at its left (navy when selected).
  defp label(c, text, w, y, selected?) do
    tw = min(Canvas.text_width(text), w)
    x = div(w - tw, 2)
    bg = if selected?, do: Render.rgb(pal(:navy)), else: binary_part(elem(c.rows, y + 8), max(x - 1, 0) * 4, 4)
    c |> Canvas.fill(x - 1, y, tw + 2, 16, bg) |> Canvas.text(x, y, text, Render.rgb(@white), bg, max_w: w)
  end

  # Down the left, then (a column full above the taskbar) the next column.
  @doc false
  def icon_rect(i, h) do
    rows = max(div(h - @taskbar - 12, 76), 1)
    {12 + div(i, rows) * 120, 12 + rem(i, rows) * 76, 112, 56}
  end

  defp layer(%Canvas{} = c, x, y) do
    rows = c.rows
    %{x: x, y: y, w: c.w, h: c.h, row: &elem(rows, &1)}
  end

  # -- the taskbar --------------------------------------------------------------------------------

  defp taskbar(s, info) do
    w = s.bar_w
    face = Render.rgb(pal(:face))

    c =
      Canvas.new(w, @taskbar, face)
      |> Canvas.fill(0, 0, w, 1, Render.rgb(pal(:light)))
      |> Canvas.fill(0, 1, w, 1, Render.rgb(pal(:hi)))
      |> Canvas.bevel(2, 4, @start_w, 22, if(s.menu, do: :pressed, else: :raised))
      |> logo(6, 10)
      |> Canvas.text(23, 7, "Start", Render.rgb(pal(:text)), face, bold: true)

    c =
      info
      |> task_buttons(w)
      |> Enum.reduce(c, fn {win, x, bw}, c ->
        active? = win.focused and not win.minimized

        c
        |> Canvas.bevel(x, 4, bw, 22, if(active?, do: :pressed, else: :raised))
        |> icon(x + 4, 7, :terminal, 16)
        |> Canvas.text(x + 24, 7, win.title || "", Render.rgb(pal(:text)), face, bold: active?, max_w: bw - 28)
      end)

    # The tray: the keyboard (and the input source in use), Wi-Fi (with Wi-Fi
    # hardware), Bluetooth, the volume's speaker, the emoji picker,
    # dictation's microphone, the battery (with one) and the clock.
    tray = tray(s)
    %{muted: muted} = sound()
    wifi = Lepton.Wifi.summary()

    c
    |> Canvas.bevel(tray.x, 4, w - tray.x - 4, 22, :thin_sunken)
    |> keyboard_icon(tray.keyboard, 7, s.keyboard)
    |> Canvas.text(tray.keyboard + 19, 7, keyboard_label(), Render.rgb(pal(:text)), face)
    |> then(&if(tray.wifi, do: wifi_icon(&1, tray.wifi, 8, if(wifi.ssid, do: Lepton.Wifi.bars(wifi.signal) |> max(1), else: 0)), else: &1))
    # (a padlock on it while a VPN is connected)
    |> then(&if(tray.wifi && Lepton.VPN.summary().connected, do: Canvas.art(&1, tray.wifi + 9, 13, lock_art(), %{"k" => pal(:navy)}), else: &1))
    |> then(&if(tray.bluetooth, do: bt_icon(&1, tray.bluetooth + 2, 7, bt_on?()), else: &1))
    |> speaker(tray.speaker, 7, muted)
    |> smiley(tray.emoji, 7, s.emoji != nil)
    |> mic(tray.mic, 7, Lepton.Dictation.status())
    |> then(&if(tray.battery, do: battery_icon(&1, tray.battery, 7, battery(), face), else: &1))
    |> Canvas.text(w - Canvas.text_width(clock()) - 13, 7, clock(), Render.rgb(pal(:text)), face)
    |> layer(0, s.h - @taskbar)
  end

  # Where the tray starts and its icons are (taskbar x coordinates): the
  # keyboard (its icon and the source in use: `keyboard_w` wide), Wi-Fi and
  # Bluetooth (with their hardware), the speaker, the emoji picker,
  # dictation's microphone, the battery.
  @doc false
  def tray(s) do
    # (each icon only with its hardware: Wi-Fi, a Bluetooth adapter; the
    # Wi-Fi one also with a saved VPN, which its list connects)
    icons = Enum.filter([wifi: Lepton.Wifi.summary().iface != nil or Lepton.VPN.summary().saved != [], bluetooth: Lepton.Bluetooth.summary().controllers != []], &elem(&1, 1))
    kw = keyboard_w()
    battery_w = if b = battery(), do: 20 + Canvas.text_width(battery_label(b)) + 8, else: 0
    x = s.bar_w - Canvas.text_width(clock()) - 82 - kw - 20 * length(icons) - battery_w
    first = x + 4 + kw
    at = icons |> Enum.with_index() |> Map.new(fn {{name, _}, i} -> {name, first + 20 * i} end)
    n = length(icons)

    %{x: x, keyboard: x + 4, keyboard_w: kw, wifi: at[:wifi], bluetooth: at[:bluetooth], speaker: first + 20 * n, emoji: first + 20 + 20 * n,
      mic: first + 40 + 20 * n, battery: if(battery_w > 0, do: first + 60 + 20 * n)}
  end

  # The battery (nil without one): what the tray shows of it.
  defp battery do
    case Lepton.Battery.status() do
      nil -> nil
      st -> Map.take(st, [:percent, :state])
    end
  end

  defp battery_label(%{percent: p}), do: if(p, do: "#{p}%", else: "?%")

  # A battery's outline, filled as full as it is (green while charging,
  # red at 10% and below), and its percentage after it.
  defp battery_icon(c, x, y, %{percent: p, state: state} = b, face) do
    level = p || 0
    fill_w = div(12 * level + 99, 100)
    color = cond do
      state in [:charging, :full, :not_charging] -> "#008000"
      level <= 10 -> "#c00000"
      true -> pal(:text)
    end

    c
    |> Canvas.fill(x, y + 3, 14, 1, Render.rgb(pal(:text)))
    |> Canvas.fill(x, y + 11, 14, 1, Render.rgb(pal(:text)))
    |> Canvas.fill(x, y + 3, 1, 9, Render.rgb(pal(:text)))
    |> Canvas.fill(x + 13, y + 3, 1, 9, Render.rgb(pal(:text)))
    |> Canvas.fill(x + 14, y + 5, 2, 5, Render.rgb(pal(:text)))
    |> Canvas.fill(x + 1, y + 4, fill_w, 7, Render.rgb(color))
    |> Canvas.text(x + 19, y, battery_label(b), Render.rgb(pal(:text)), face)
  end

  # The input source in use: EN, あ or 한 (A when Japanese or Korean types
  # English), TH, HE, ...
  defp keyboard_label, do: Lepton.Keyboard.label(Lepton.Keyboard.state())

  # The keyboard's room in the tray: its icon and the label.
  defp keyboard_w, do: 19 + Canvas.text_width(keyboard_label()) + 5

  @keyboard_art [
    "kkkkkkkkkkkkkkkk",
    "kwwwwwwwwwwwwwwk",
    "kwkwkwkwkwkwkwwk",
    "kwwwwwwwwwwwwwwk",
    "kwwkwkwkwkwkwkwk",
    "kwwwwwwwwwwwwwwk",
    "kwwwkkkkkkkkwwwk",
    "kwwwwwwwwwwwwwwk",
    "kkkkkkkkkkkkkkkk"
  ]

  # A keyboard: navy keys while its menu is open.
  defp keyboard_icon(c, x, y, open?), do: Canvas.art(c, x, y + 3, @keyboard_art, %{"k" => if(open?, do: pal(:navy), else: pal(:text)), "w" => pal(:field)})

  # -- the keyboard menu (click the keyboard) --------------------------------------------------------

  @kb_w 220
  @row_h 20

  @doc false
  # The input sources menu, in screen coordinates: `%{rect, rows: [{id,
  # rect}], added, separator_y}`: the sources in use first (in their
  # order), then the others, each by its name in its own language.
  def keyboard_layout(s) do
    kb = Lepton.Keyboard.state()
    added = kb.sources
    others = for {id, _} <- Lepton.Keyboard.known(), id not in added, do: id
    sep_y = 26 + length(added) * @row_h + 2
    h = sep_y + 6 + length(others) * @row_h + 4 + 20 + 6
    x = min(s.bar_w - @kb_w - 2, tray(s).keyboard - 60) |> max(0)
    y = max(s.h - @taskbar - h, 0)
    row = fn i, y0 -> {x + 4, y + y0 + i * @row_h, @kb_w - 8, @row_h} end
    rows = Enum.with_index(added, &{&1, row.(&2, 26)}) ++ Enum.with_index(others, &{&1, row.(&2, sep_y + 6)})
    %{rect: {x, y, @kb_w, h}, rows: rows, added: added, current: kb.current, separator_y: sep_y}
  end

  defp keyboard_popup(s) do
    %{rect: {x, y, w, h}, rows: rows, added: added, current: current, separator_y: sep_y} = keyboard_layout(s)
    face = Render.rgb(pal(:face))
    dark = Render.rgb(pal(:text))
    grey = Render.rgb(pal(:dim))
    white = Render.rgb(pal(:sel))
    navy = Render.rgb(pal(:navy))

    c =
      Canvas.new(w, h, face)
      |> Canvas.bevel(0, 0, w, h, :raised)
      |> Canvas.text(8, 6, "Keyboard", dark, face, bold: true)
      |> Canvas.fill(6, sep_y + 2, w - 12, 1, grey)
      |> Canvas.fill(6, sep_y + 3, w - 12, 1, Render.rgb(pal(:hi)))

    c =
      Enum.reduce(rows, c, fn {id, {_, ry, _, _}}, c ->
        here? = id == current
        added? = id in added
        {fg, bg} = cond do
          here? -> {white, navy}
          added? -> {dark, face}
          true -> {grey, face}
        end

        r = ry - y
        tag = if added?, do: Lepton.Keyboard.label(id), else: "+"

        c
        |> Canvas.fill(4, r, w - 8, @row_h, bg)
        |> then(&if(here?, do: Canvas.fill(&1, 10, r + 8, 4, 4, white), else: &1))
        |> Canvas.text(22, r + 2, Lepton.Keyboard.native_name(id), fg, bg, max_w: w - 64)
        |> Canvas.text(w - 12 - Canvas.text_width(tag), r + 2, tag, fg, bg)
      end)

    c
    |> Canvas.text(8, h - 22, "Super+Space: the next one", grey, face, max_w: w - 16)
    |> layer(x, y)
  end

  # A click in the menu: a source to use (added first, when it isn't one
  # of yours), or outside it.
  defp keyboard_click(s, {px, py}) do
    %{rect: rect, rows: rows} = keyboard_layout(s)
    inside? = fn {x, y, w, h} -> px >= x and px < x + w and py >= y and py < y + h end

    cond do
      not inside?.(rect) -> :outside
      row = Enum.find(rows, fn {_, r} -> inside?.(r) end) -> {:pick, elem(row, 0)}
      true -> :ok
    end
  end

  @rune ["  kk  ", "  k k ", "k k  k", " kk k ", "  kk  ", " kk k ", "k k  k", "  k k ", "  kk  "]

  # Bluetooth's rune: navy when the radio is on, grey when not.
  defp bt_icon(c, x, y, on?), do: Canvas.art(c, x, y + 2, Enum.map(@rune, &String.replace(&1, "k", "kk")), %{"k" => if(on?, do: pal(:navy), else: pal(:dim))})

  defp bt_on?, do: match?(%{adapter: %{powered: true}}, Lepton.Bluetooth.summary())

  # Signal bars: `level` of 4 in `color`, the rest grey.
  defp wifi_icon(c, x, y, level, color \\ pal(:text)) do
    Enum.reduce(1..4, c, fn i, c ->
      h = 3 * i
      Canvas.fill(c, x + (i - 1) * 4, y + 12 - h, 3, h, Render.rgb(if i <= level, do: color, else: pal(:dim)))
    end)
  end

  defp sound, do: Map.take(Lepton.Sound.status(), [:volume, :muted])

  @speaker [
    "      kk      ",
    "     kwk   b  ",
    "kkkkkwwk b  b ",
    "kwwwwwwk  b  b",
    "kwwwwwwk  b  b",
    "kwwwwwwk  b  b",
    "kkkkkwwk b  b ",
    "     kwk   b  ",
    "      kk      "
  ]

  @speaker_muted [
    "      kk      ",
    "     kwk      ",
    "kkkkkwwk r  r ",
    "kwwwwwwk  rr  ",
    "kwwwwwwk  rr  ",
    "kwwwwwwk r  r ",
    "kkkkkwwk      ",
    "     kwk      ",
    "      kk      "
  ]

  defp speaker(c, x, y, muted?),
    do: Canvas.art(c, x, y + 3, if(muted?, do: @speaker_muted, else: @speaker), %{"k" => pal(:text), "w" => @white, "b" => @navy, "r" => "#c00000"})

  # -- Wi-Fi networks (click the signal bars) ----------------------------------------------------------

  @wifi_w 300
  @max_rows 10

  @lock ["  kkk  ", " k   k ", " k   k ", "kkkkkkk", "kkk kkk", "kkk kkk", "kkkkkkk"]
  @max_vpns 5

  defp lock_art, do: @lock

  @doc false
  # The network list's layout, in screen coordinates: `%{rect, rows:
  # [{network, rect}], list, status_y, vpn_y, vpns: [{name, rect}],
  # vpn_list, add_vpn, refresh}`: the networks, then the saved VPNs.
  def wifi_layout(s) do
    wifi = Lepton.Wifi.summary()
    vpn = Lepton.VPN.summary()
    nets = Enum.take(wifi.networks, @max_rows)
    list_h = max(length(nets), 1) * @row_h + 4
    status_y = 26 + list_h + 8
    vpn_y = status_y + 26
    names = Enum.take(vpn.saved, @max_vpns)
    vpn_h = max(length(names), 1) * @row_h + 4
    buttons_y = vpn_y + 20 + vpn_h + 8
    h = buttons_y + 22 + 8
    x = min((tray(s).wifi || s.bar_w) - 120, s.bar_w - @wifi_w - 2)
    y = s.h - @taskbar - h
    rows = for {n, i} <- Enum.with_index(nets), do: {n, {x + 8, y + 28 + i * @row_h, @wifi_w - 16, @row_h}}
    vpns = for {n, i} <- Enum.with_index(names), do: {n, {x + 8, y + vpn_y + 22 + i * @row_h, @wifi_w - 16, @row_h}}

    %{rect: {x, y, @wifi_w, h}, rows: rows, list: {6, 26, @wifi_w - 12, list_h}, status_y: status_y, vpn_y: vpn_y, vpns: vpns, vpn_list: {6, vpn_y + 20, @wifi_w - 12, vpn_h},
      add_vpn: {x + 8, y + buttons_y, 96, 22}, refresh: {x + @wifi_w - 80, y + buttons_y, 72, 22}, wifi: wifi, vpn: vpn}
  end

  defp wifi_popup(s) do
    %{rect: {x, y, w, h}, rows: rows, list: {lx, ly, lw, lh}, status_y: sy, refresh: {rx, ry, rw, rh}, wifi: wifi} = layout = wifi_layout(s)
    face = Render.rgb(pal(:face))
    dark = Render.rgb(pal(:text))
    white = Render.rgb(pal(:sel))
    field = Render.rgb(pal(:field))
    navy = Render.rgb(pal(:navy))

    c =
      Canvas.new(w, h, face)
      |> Canvas.bevel(0, 0, w, h, :raised)
      |> Canvas.text(8, 6, "Wireless Networks", dark, face, bold: true)
      |> Canvas.bevel(lx, ly, lw, lh, :sunken, pal(:field))

    c =
      if rows == [] do
        Canvas.text(c, lx + 8, ly + 4, if(wifi.scanning, do: "Looking for networks...", else: "No networks found"), Render.rgb(pal(:dim)), field)
      else
        Enum.reduce(rows, c, fn {n, {_, ny, _, _}}, c ->
          here? = n.ssid == wifi.ssid
          {fg, bg} = if here?, do: {white, navy}, else: {dark, field}
          ry0 = ny - y

          c
          |> Canvas.fill(lx + 2, ry0, lw - 4, @row_h, bg)
          |> wifi_icon(lx + 6, ry0 + 4, Lepton.Wifi.bars(n.signal), if(here?, do: @white, else: pal(:text)))
          |> Canvas.text(lx + 26, ry0 + 2, n.ssid, fg, bg, bold: here?, max_w: lw - 56)
          |> then(&if(n.security != "open", do: Canvas.art(&1, lx + lw - 16, ry0 + 6, @lock, %{"k" => if(here?, do: @white, else: pal(:text))}), else: &1))
        end)
      end

    status =
      cond do
        wifi.ssid && wifi.ip -> "Connected to #{wifi.ssid} (#{wifi.ip})"
        wifi.ssid -> "Connected to #{wifi.ssid} (no address yet)"
        wifi.state in ["ASSOCIATING", "ASSOCIATED", "AUTHENTICATING", "4WAY_HANDSHAKE", "GROUP_HANDSHAKE"] -> "Connecting..."
        wifi.iface == nil -> "No Wi-Fi hardware."
        true -> "Not connected: click a network."
      end

    %{vpn_y: vy, vpns: vpns, vpn_list: {vx, vly, vw, vh}, add_vpn: {ax, ay, aw, ah}, vpn: vpn} = layout

    c =
      c
      |> Canvas.text(8, sy, status, dark, face, max_w: w - 16)
      |> Canvas.text(8, vy, "VPN", dark, face, bold: true)
      |> Canvas.bevel(vx, vly, vw, vh, :sunken, pal(:field))

    # (the VPNs: the connected one highlighted, with a padlock; click one
    # to connect it, the connected one to disconnect)
    c =
      if vpns == [] do
        Canvas.text(c, vx + 8, vly + 4, "None saved: Add VPN... takes your provider's file", Render.rgb(pal(:dim)), field, max_w: vw - 16)
      else
        Enum.reduce(vpns, c, fn {name, {_, ny, _, _}}, c ->
          on? = name == vpn.connected
          {fg, bg} = if on?, do: {white, navy}, else: {dark, field}
          ry0 = ny - y
          label = if !on? and name == vpn.active, do: name <> " (connecting...)", else: name

          c
          |> Canvas.fill(vx + 2, ry0, vw - 4, @row_h, bg)
          |> then(&if(on?, do: Canvas.art(&1, vx + 8, ry0 + 6, @lock, %{"k" => @white}), else: &1))
          |> Canvas.text(vx + 26, ry0 + 2, label, fg, bg, bold: on?, max_w: vw - 70)
          |> then(&if(on?, do: Canvas.text(&1, vx + vw - 8 - Canvas.text_width("on"), ry0 + 2, "on", fg, bg), else: &1))
        end)
      end

    c
    |> Canvas.bevel(ax - x, ay - y, aw, ah, :raised)
    |> Canvas.text(ax - x + div(aw - Canvas.text_width("Add VPN..."), 2), ay - y + 3, "Add VPN...", dark, face)
    |> Canvas.bevel(rx - x, ry - y, rw, rh, :raised)
    |> Canvas.text(rx - x + div(rw - Canvas.text_width("Refresh"), 2), ry - y + 3, "Refresh", dark, face)
    |> layer(x, y)
  end

  # A click in the network list: a network to join (in a terminal, which
  # asks for its passphrase), Refresh, or outside it.
  # A VPN: connected (or disconnected, the one that is), or one added
  # from a file, in a terminal (they're root's: sudo asks).
  defp wifi_click(s, {px, py}) do
    %{rect: rect, rows: rows, refresh: refresh, wifi: wifi, vpns: vpns, add_vpn: add_vpn, vpn: vpn} = wifi_layout(s)
    inside? = fn {x, y, w, h} -> px >= x and px < x + w and py >= y and py < y + h end

    cond do
      not inside?.(rect) ->
        :outside

      inside?.(refresh) ->
        Lepton.Wifi.scan_async()

      inside?.(add_vpn) ->
        {:join, [vpn: ["add", "--up"], title: "Add a VPN"]}

      row = Enum.find(vpns, fn {_, r} -> inside?.(r) end) ->
        {name, _} = row
        if name == vpn.connected or name == vpn.active, do: {:join, [vpn: ["down"], title: "VPN: #{name}"]}, else: {:join, [vpn: ["up", name], title: "VPN: #{name}"]}

      row = Enum.find(rows, fn {_, r} -> inside?.(r) end) ->
        {n, _} = row
        if n.ssid == wifi.ssid, do: :ok, else: {:join, [wifi: n.ssid, open: n.security == "open", title: "Wi-Fi: #{n.ssid}"]}

      true ->
        :ok
    end
  end

  # -- Bluetooth devices (click the rune) ------------------------------------------------------------------

  @bt_w 340

  @doc false
  # The device list's layout, in screen coordinates: `%{rect, rows:
  # [{device, rect}], list, status_y, button, bt}`.
  def bt_layout(s) do
    bt = Lepton.Bluetooth.summary()
    devices = Enum.take(bt.devices, @max_rows)
    list_h = max(length(devices), 1) * @row_h + 4
    status_y = 26 + list_h + 8
    h = status_y + 20 + 22 + 8
    x = min((tray(s).bluetooth || s.bar_w) - 140, s.bar_w - @bt_w - 2)
    y = s.h - @taskbar - h
    rows = for {d, i} <- Enum.with_index(devices), do: {d, {x + 8, y + 28 + i * @row_h, @bt_w - 16, @row_h}}
    %{rect: {x, y, @bt_w, h}, rows: rows, list: {6, 26, @bt_w - 12, list_h}, status_y: status_y, button: {x + @bt_w - 100, y + status_y + 20, 92, 22}, bt: bt}
  end

  defp bt_popup(s) do
    %{rect: {x, y, w, h}, rows: rows, list: {lx, ly, lw, lh}, status_y: sy, button: {bx, by, bw, bh}, bt: bt} = bt_layout(s)
    face = Render.rgb(pal(:face))
    dark = Render.rgb(pal(:text))
    white = Render.rgb(pal(:sel))
    field = Render.rgb(pal(:field))
    grey = Render.rgb(pal(:dim))

    c =
      Canvas.new(w, h, face)
      |> Canvas.bevel(0, 0, w, h, :raised)
      |> Canvas.text(8, 6, "Bluetooth Devices", dark, face, bold: true)
      |> Canvas.bevel(lx, ly, lw, lh, :sunken, pal(:field))

    c =
      if rows == [] do
        Canvas.text(c, lx + 8, ly + 4, bt_empty(bt), grey, field, max_w: lw - 16)
      else
        Enum.reduce(rows, c, fn {d, {_, ry, _, _}}, c ->
          {fg, bg} = if d.connected, do: {white, Render.rgb(pal(:navy))}, else: {dark, field}
          state = cond do
            d.connected -> "connected"
            d.paired -> "paired"
            true -> "new"
          end

          r = ry - y

          c
          |> Canvas.fill(lx + 2, r, lw - 4, @row_h, bg)
          # name | kind | state, right-aligned
          |> Canvas.text(lx + 6, r + 2, d.name, fg, bg, bold: d.connected, max_w: lw - 172)
          |> Canvas.text(lx + lw - 162, r + 2, "#{d.kind}", if(d.connected, do: white, else: grey), bg, max_w: 80)
          |> then(&Canvas.text(&1, lx + lw - Canvas.text_width(state) - 8, r + 2, state, fg, bg))
        end)
      end

    status =
      cond do
        not bt.installed -> "Bluetooth isn't installed yet."
        bt.adapter == nil -> "Starting Bluetooth..."
        not bt.adapter.powered -> "Bluetooth is off."
        bt.adapter.discovering -> "Looking for devices nearby..."
        true -> "Click a device to pair, connect or disconnect it."
      end

    label = bt_button(bt)

    c
    |> Canvas.text(8, sy, status, dark, face, max_w: w - 16)
    |> Canvas.bevel(bx - x, by - y, bw, bh, :raised)
    |> Canvas.text(bx - x + div(bw - Canvas.text_width(label), 2), by - y + 3, label, dark, face)
    |> layer(x, y)
  end

  defp bt_empty(%{installed: false}), do: "Install Bluetooth to use it."
  defp bt_empty(%{adapter: %{powered: false}}), do: "Turn Bluetooth on to find devices."
  defp bt_empty(_), do: "No devices yet: put yours in pairing mode."

  defp bt_button(%{installed: false}), do: "Install"
  defp bt_button(%{adapter: %{powered: false}}), do: "Turn on"
  defp bt_button(_), do: "Turn off"

  # A click in the device list: a device (pair, connect or disconnect it,
  # in a terminal), the button, or outside it.
  defp bt_click(s, {px, py}) do
    %{rect: rect, rows: rows, button: button, bt: bt} = bt_layout(s)
    inside? = fn {x, y, w, h} -> px >= x and px < x + w and py >= y and py < y + h end

    cond do
      not inside?.(rect) ->
        :outside

      inside?.(button) ->
        args = case bt_button(bt) do
          "Install" -> ["install"]
          "Turn on" -> ["on"]
          _ -> ["off"]
        end

        {:run, [bluetooth: args, title: "Bluetooth"]}

      row = Enum.find(rows, fn {_, r} -> inside?.(r) end) ->
        {d, _} = row
        action = cond do
          d.connected -> "disconnect"
          d.paired -> "connect"
          true -> "pair"
        end

        {:run, [bluetooth: [action, d.address], title: "Bluetooth: #{d.name}"]}

      true ->
        :ok
    end
  end

  # -- the volume control (click the speaker) ------------------------------------------------------------

  @vol_w 64
  @vol_h 196
  @track_top 34
  @track_h 100

  defp volume_rect(s) do
    x = min(tray(s).speaker - div(@vol_w, 2) + 8, s.bar_w - @vol_w - 2)
    {x, s.h - @taskbar - @vol_h, @vol_w, @vol_h}
  end

  defp volume_popup(s) do
    {x, y, w, h} = volume_rect(s)
    %{volume: volume, muted: muted} = sound()
    face = Render.rgb(pal(:face))
    dark = Render.rgb(pal(:text))
    cx = div(w, 2)
    thumb_y = @track_top + @track_h - round(volume * @track_h / 100)

    c =
      Canvas.new(w, h, face)
      |> Canvas.bevel(0, 0, w, h, :raised)
      |> Canvas.text(div(w - Canvas.text_width("Volume"), 2), 8, "Volume", dark, face, bold: true)
      |> Canvas.bevel(cx - 2, @track_top - 2, 4, @track_h + 4, :sunken)

    c =
      Enum.reduce(0..10, c, fn i, c -> Canvas.fill(c, cx + 10, @track_top + div(i * @track_h, 10), if(rem(i, 5) == 0, do: 6, else: 3), 1, dark) end)
      |> Canvas.bevel(cx - 11, thumb_y - 5, 22, 10, :raised)
      |> Canvas.text(div(w - Canvas.text_width("#{volume}%"), 2), @track_top + @track_h + 8, "#{volume}%", dark, face)

    # The Mute box.
    by = h - 26

    c =
      c
      |> Canvas.bevel(8, by, 13, 13, :sunken, pal(:field))
      |> Canvas.text(26, by - 2, "Mute", dark, face)

    c = if muted, do: Canvas.art(c, 10, by + 3, ["      k", "     kk", "k   kk ", "kk kk  ", " kkk   ", "  k    "], %{"k" => pal(:text)}), else: c
    layer(c, x, y)
  end

  # A click in the volume control: on the slider sets the volume, on the box mutes.
  defp volume_click(s, {px, py}) do
    {x, y, w, h} = volume_rect(s)
    {rx, ry} = {px - x, py - y}

    cond do
      rx < 0 or ry < 0 or rx >= w or ry >= h -> :outside
      ry >= @track_top - 6 and ry <= @track_top + @track_h + 6 -> Lepton.Sound.set_volume((@track_top + @track_h - ry) * 100 / @track_h)
      ry >= h - 28 -> Lepton.Sound.mute(:toggle)
      true -> :ok
    end
  end

  # -- emoji (click the smiley) -------------------------------------------------------------------------


  # Single code points with emoji presentation (no variation selectors or
  # joiners, so every program takes them as typed), drawn with Unifont's
  # glyphs (Lepton.Wayland.Font): {category, emoji}.
  @emoji (
           cps = fn ranges -> Enum.flat_map(ranges, fn %Range{} = r -> Enum.to_list(r); cp -> [cp] end) end

           [
             {"Smileys", cps.([0x1F600..0x1F637, 0x1F641..0x1F644])},
             {"People", cps.([0x1F44A..0x1F450, 0x1F446..0x1F449, 0x1F64B..0x1F64F, 0x1F466..0x1F478, 0x1F47B..0x1F480, 0x1F4AA, 0x1F440, 0x1F442..0x1F445, 0x1F919..0x1F91F])},
             {"Nature", cps.([0x1F40C..0x1F43C, 0x1F331..0x1F335, 0x1F337..0x1F33C])},
             {"Food", cps.([0x1F345..0x1F37C, 0x1F950..0x1F953])},
             {"Activities", cps.([0x1F380..0x1F393, 0x1F3A0..0x1F3C7])},
             {"Travel", cps.([0x1F680..0x1F68E, 0x1F690..0x1F6A4, 0x1F3E0..0x1F3F0, 0x1F30D..0x1F30F, 0x1F319, 0x1F31F, 0x1F308, 0x1F30B])},
             {"Objects", cps.([0x1F4BB..0x1F4F6])},
             {"Symbols", cps.([0x1F493..0x1F4AF, 0x1F534..0x1F53D, 0x1F7E0..0x1F7EA, 0x1F191..0x1F19A])}
           ]
           |> Enum.map(fn {name, list} -> {name, Enum.map(list, &<<&1::utf8>>)} end)
         )

  @doc false
  def emoji, do: @emoji

  # each category's tab shows one of its own
  @tab_icons ["😀", "👋", "🐶", "🍕", "🎉", "🚀", "💡", "💯"]

  @emoji_cols 10
  @emoji_rows 6
  @cell 24
  @tab_w 28
  @emoji_w 2 * 8 + @emoji_cols * @cell
  @grid_top 54
  @emoji_h @grid_top + @emoji_rows * @cell + 4 + 6 + 20 + 6

  @doc false
  def emoji_rect(s) do
    x = min(tray(s).emoji - div(@emoji_w, 2) + 8, s.bar_w - @emoji_w - 2)
    {x, s.h - @taskbar - @emoji_h, @emoji_w, @emoji_h}
  end

  @doc false
  # What a point of the picker is: `{:tab, i}`, `{:cell, i, emoji}`,
  # `:inside` or `:outside` (screen coordinates).
  def emoji_hit(s, {px, py}) do
    {x, y, w, h} = emoji_rect(s)
    {rx, ry} = {trunc(px - x), trunc(py - y)}
    {_, list} = Enum.at(@emoji, s.emoji.tab)

    cond do
      rx < 0 or ry < 0 or rx >= w or ry >= h ->
        :outside

      ry >= 26 and ry < 50 and rx >= 8 and rx < 8 + length(@emoji) * @tab_w ->
        {:tab, div(rx - 8, @tab_w)}

      ry >= @grid_top + 2 and ry < @grid_top + 2 + @emoji_rows * @cell and rx >= 8 and rx < 8 + @emoji_cols * @cell ->
        i = div(ry - @grid_top - 2, @cell) * @emoji_cols + div(rx - 8, @cell)
        if e = Enum.at(list, i), do: {:cell, i, e}, else: :inside

      true ->
        :inside
    end
  end

  # A click in the picker: a tab shows its category, an emoji is typed.
  defp emoji_click(s, pos) do
    case emoji_hit(s, pos) do
      {:cell, _, e} -> {:type, e}
      other -> other
    end
  end

  defp emoji_popup(s) do
    {x, y, w, h} = emoji_rect(s)
    %{tab: tab, hover: hover, status: status} = s.emoji
    {name, list} = Enum.at(@emoji, tab)
    face = Render.rgb(pal(:face))
    dark = Render.rgb(pal(:text))
    white = Render.rgb(pal(:sel))
    field = Render.rgb(pal(:field))
    navy = Render.rgb(pal(:navy))

    c =
      Canvas.new(w, h, face)
      |> Canvas.bevel(0, 0, w, h, :raised)
      |> Canvas.text(8, 6, "Emoji: #{name}", dark, face, bold: true)

    c =
      @tab_icons
      |> Enum.with_index()
      |> Enum.reduce(c, fn {icon, i}, c ->
        tx = 8 + i * @tab_w

        c
        |> Canvas.bevel(tx, 26, @tab_w - 2, 24, if(i == tab, do: :pressed, else: :raised))
        |> Canvas.text(tx + 5, 30, icon, dark, face)
      end)
      |> Canvas.bevel(6, @grid_top, w - 12, @emoji_rows * @cell + 4, :sunken, pal(:field))

    c =
      list
      |> Enum.take(@emoji_cols * @emoji_rows)
      |> Enum.with_index()
      |> Enum.reduce(c, fn {e, i}, c ->
        {cx, cy} = {8 + rem(i, @emoji_cols) * @cell, @grid_top + 2 + div(i, @emoji_cols) * @cell}
        {fg, bg} = if i == hover, do: {white, navy}, else: {dark, field}

        c
        |> Canvas.fill(cx, cy, @cell, @cell, bg)
        |> Canvas.text(cx + 4, cy + 4, e, fg, bg)
      end)

    line =
      cond do
        e = hover && Enum.at(list, hover) -> "#{e}  U+#{e |> String.to_charlist() |> hd() |> Integer.to_string(16)}"
        status -> status
        true -> "Click one to type it."
      end

    c
    |> Canvas.text(8, @grid_top + @emoji_rows * @cell + 4 + 6, line, dark, face, max_w: w - 16)
    |> layer(x, y)
  end

  @smiley [
    "    kkkkkk    ",
    "  kkyyyyyykk  ",
    " kyyyyyyyyyyk ",
    " kyyyyyyyyyyk ",
    "kyyykyyyykyyyk",
    "kyyykyyyykyyyk",
    "kyyyyyyyyyyyyk",
    "kyykyyyyyykyyk",
    "kyyykyyyykyyyk",
    " kyyykkkkyyyk ",
    " kyyyyyyyyyyk ",
    "  kkyyyyyykk  ",
    "    kkkkkk    "
  ]

  # The picker's smiley: yellow, sunk in while the picker is open.
  # Dictation's microphone: grey when off, red while listening, with a
  # bright ring while it hears speech, and amber while it works out what was said.
  @mic [
    "    kkkk    ",
    "   kmmmmk   ",
    "   kmmmmk   ",
    "   kmmmmk   ",
    " k kmmmmk k ",
    " k kmmmmk k ",
    "  k kkkk k  ",
    "   kk  kk   ",
    "     kk     ",
    "   kkkkkk   "
  ]

  defp mic(c, x, y, status) do
    body = case status do :off -> "#a0a0a0"; :listening -> "#d01010"; :hearing -> "#ff4040"; :working -> "#e8a000" end
    c = if status == :hearing, do: Canvas.bevel(c, x - 2, y - 1, 18, 18, :thin_sunken), else: c
    Canvas.art(c, x + 2, y + 2, @mic, %{"k" => pal(:text), "m" => body})
  end

  defp smiley(c, x, y, open?) do
    c = if open?, do: Canvas.bevel(c, x - 2, y - 1, 18, 18, :thin_sunken), else: c
    Canvas.art(c, x, y + 1, @smiley, %{"k" => pal(:text), "y" => "#ffd800"})
  end

  # Task buttons: `{window, x, width}`.
  defp task_buttons([], _w), do: []

  defp task_buttons(info, w) do
    start = @start_w + 6
    avail = w - start - 100
    bw = min(160, div(avail, length(info)) - 4)
    for {win, i} <- Enum.with_index(info), do: {win, start + i * (bw + 4), bw}
  end

  defp clock do
    {_, {h, m, _}} = Lepton.Time.erl()
    {h12, ampm} = if h >= 12, do: {h - 12, "PM"}, else: {h, "AM"}
    "#{if h12 == 0, do: 12, else: h12}:#{String.pad_leading(to_string(m), 2, "0")} #{ampm}"
  end

  # -- the Start menu ------------------------------------------------------------------------------

  # Items 24 pixels high, or as high as lets the menu fit on a shorter
  # screen (20, 18, at least 16: an icon's height).
  defp item_h(s), do: Enum.find([@item_h, 20, 18], 16, &(menu_height(&1) <= s.h - @taskbar))
  defp menu_height(item_h), do: Enum.reduce(@menu, 6, fn :separator, h -> h + @separator_h; _, h -> h + item_h end)
  defp menu_rect(s), do: {2, s.h - @taskbar - menu_height(item_h(s)) + 2, @menu_w, menu_height(item_h(s))}

  # Items with their y offsets within the menu.
  defp menu_items(s) do
    ih = item_h(s)
    {items, _} = Enum.map_reduce(@menu, 3, fn :separator, y -> {{:separator, y}, y + @separator_h}; item, y -> {{item, y}, y + ih} end)
    items
  end

  defp menu(s) do
    {x, y, w, h} = menu_rect(s)
    face = Render.rgb(pal(:face))
    navy = Render.rgb(pal(:navy))

    c =
      Canvas.new(w, h, face)
      |> Canvas.bevel(0, 0, w, h, :raised)
      |> Canvas.fill(3, 3, @banner, h - 6, Render.rgb(@shadow))

    banner = Canvas.vertical_text("Lepton", Render.rgb(@white), Render.rgb(@shadow))
    c = Canvas.blit(c, 3 + div(@banner - 16, 2), h - 3 - length(banner) - 4, banner)

    ih = item_h(s)
    pad = div(ih - 16, 2)

    menu_items(s)
    |> Enum.with_index()
    |> Enum.reduce(c, fn
      {{:separator, iy}, _}, c ->
        c |> Canvas.fill(@banner + 5, iy + 3, w - @banner - 9, 1, Render.rgb(pal(:shadow))) |> Canvas.fill(@banner + 5, iy + 4, w - @banner - 9, 1, Render.rgb(pal(:hi)))

      {{{label, kind, _}, iy}, i}, c ->
        hover? = s.hover == i
        bg = if hover?, do: navy, else: face
        fg = Render.rgb(if hover?, do: @white, else: pal(:text))

        c
        |> Canvas.fill(@banner + 3, iy, w - @banner - 6, ih, bg)
        |> icon(@banner + 8, iy + pad, kind, 16)
        |> Canvas.text(@banner + 32, iy + pad, label, fg, bg)
    end)
    |> layer(x, y)
  end

  defp menu_hit(s, {px, py}) do
    {x, y, w, h} = menu_rect(s)

    if px >= x and px < x + w and py >= y and py < y + h do
      menu_items(s)
      |> Enum.with_index()
      |> Enum.find_value(:none, fn {{item, iy}, i} ->
        size = if item == :separator, do: @separator_h, else: item_h(s)
        if py >= y + iy and py < y + iy + size and item != :separator, do: {i, item}
      end)
    end
  end

  # -- input -----------------------------------------------------------------------------------------

  @impl true
  def click(s, info, {px, py} = pos, _button, double?) do
    on_bar? = py >= s.h - @taskbar and px < s.bar_w
    tray = tray(s)
    on_speaker? = on_bar? and px >= tray.speaker - 2 and px < tray.speaker + 18
    on_wifi? = on_bar? and tray.wifi != nil and px >= tray.wifi - 2 and px < tray.wifi + 18
    on_bt? = on_bar? and tray.bluetooth != nil and px >= tray.bluetooth - 2 and px < tray.bluetooth + 18
    on_keyboard? = on_bar? and px >= tray.keyboard - 2 and px < tray.keyboard + tray.keyboard_w - 2
    on_emoji? = on_bar? and px >= tray.emoji - 2 and px < tray.emoji + 18
    on_mic? = on_bar? and px >= tray.mic - 2 and px < tray.mic + 18

    cond do
      # A right-click menu: an item does its thing; a click elsewhere closes it, and goes on.
      s.context ->
        case context_hit(s, pos) do
          :outside -> click(%{s | context: nil}, info, pos, 0, double?)
          {:item, _, action} -> {:handled, %{s | context: nil}, [action]}
          :inside -> {:handled, s, []}
        end

      # The search: a click on a result opens it; anywhere else closes it, and the click goes on.
      s.spot ->
        case spot_hit(s, info, pos) do
          :outside -> click(%{s | spot: nil}, info, pos, 0, double?)
          {:item, item, _} -> {:handled, %{s | spot: nil}, [item.action]}
          _ -> {:handled, s, []}
        end

      # The keyboard: its menu of input sources.
      on_keyboard? ->
        {:handled, %{s | keyboard: not s.keyboard, volume: false, wifi: false, bluetooth: false, emoji: nil, menu: false, hover: nil}, []}

      # A source picked: used (Photon hears of it and tells the programs).
      s.keyboard ->
        case keyboard_click(s, pos) do
          :outside -> click(%{s | keyboard: false}, info, pos, 0, double?)
          {:pick, id} -> {:handled, %{s | keyboard: false}, [{:keyboard, id}]}
          _ -> {:handled, s, []}
        end

      # The microphone: dictation on or off (Photon's Super+H does the same).
      on_mic? ->
        {:handled, %{s | volume: false, wifi: false, bluetooth: false, keyboard: false, emoji: nil, menu: false, hover: nil}, [:dictation]}

      on_speaker? ->
        {:handled, %{s | volume: not s.volume, wifi: false, bluetooth: false, keyboard: false, emoji: nil, menu: false, hover: nil}, []}

      on_emoji? ->
        emoji = if s.emoji, do: nil, else: %{tab: 0, hover: nil, status: nil}
        {:handled, %{s | emoji: emoji, volume: false, wifi: false, bluetooth: false, keyboard: false, menu: false, hover: nil}, []}

      s.emoji ->
        case emoji_click(s, pos) do
          :outside -> click(%{s | emoji: nil}, info, pos, 0, double?)
          {:tab, i} -> {:handled, %{s | emoji: %{s.emoji | tab: i, hover: nil, status: nil}}, []}
          {:type, e} -> {:handled, s, [{:type, e}]}
          _ -> {:handled, s, []}
        end

      on_bt? ->
        # Opening the list looks for devices nearby.
        # (from a process of its own: the desktop never waits for Bluetooth)
        if not s.bluetooth, do: spawn(fn -> Lepton.Bluetooth.discover(30) end)
        {:handled, %{s | bluetooth: not s.bluetooth, keyboard: false, wifi: false, volume: false, emoji: nil, menu: false, hover: nil}, []}

      s.bluetooth ->
        case bt_click(s, pos) do
          :outside -> click(%{s | bluetooth: false}, info, pos, 0, double?)
          {:run, opts} -> {:handled, %{s | bluetooth: false}, [{:spawn, opts}]}
          _ -> {:handled, s, []}
        end

      on_wifi? ->
        # Opening the list looks for networks again.
        if not s.wifi, do: Lepton.Wifi.scan_async()
        {:handled, %{s | wifi: not s.wifi, bluetooth: false, keyboard: false, volume: false, emoji: nil, menu: false, hover: nil}, []}

      s.wifi ->
        case wifi_click(s, pos) do
          :outside -> click(%{s | wifi: false}, info, pos, 0, double?)
          {:join, opts} -> {:handled, %{s | wifi: false}, [{:spawn, opts}]}
          _ -> {:handled, s, []}
        end

      s.volume and volume_click(s, pos) != :outside ->
        {:handled, s, []}

      s.volume ->
        # Clicking elsewhere closes it, and the click goes on.
        click(%{s | volume: false}, info, pos, 0, double?)

      s.menu and menu_hit(s, pos) not in [nil, :none] ->
        {_, {_, _, action}} = menu_hit(s, pos)
        {:handled, %{s | menu: false, hover: nil}, [action_for(action)]}

      s.menu and menu_hit(s, pos) == :none ->
        {:handled, s, []}

      on_bar? and px >= 2 and px < 2 + @start_w ->
        {:handled, %{s | menu: not s.menu, hover: nil}, []}

      s.menu ->
        # Clicking anywhere else closes the menu, and the click goes on.
        click(%{s | menu: false, hover: nil}, info, pos, 0, double?)

      on_bar? ->
        case Enum.find(task_buttons(info, s.bar_w), fn {_, x, bw} -> px >= x and px < x + bw end) do
          {win, _, _} when win.focused and not win.minimized -> {:handled, s, [{:minimize, win.key}]}
          {win, _, _} -> {:handled, s, [{:focus, win.key}]}
          nil -> {:handled, s, []}
        end

      true ->
        {:pass, %{s | selected: nil}, []}
    end
  end

  defp action_for(:quit), do: :quit
  defp action_for(opts), do: {:spawn, launch_opts(opts)}

  @impl true
  def desktop_click(s, _info, pos, double?) do
    case icon_at(s, pos) do
      {{_, _, opts}, i} when double? -> {%{s | selected: i}, [{:spawn, launch_opts(opts)}]}
      {_, i} -> {%{s | selected: i}, []}
      nil -> {%{s | selected: nil}, []}
    end
  end

  # -- right-click menus on the desktop ---------------------------------------------------------------

  @ctx_w 200
  @ctx_row 20

  @impl true
  # On an icon: Open (and Eject, for a drive); elsewhere: the wallpapers
  # (the built-in ones, then the newest pictures in ~/Pictures), Dark mode
  # and Settings.
  def desktop_menu(s, _info, pos) do
    case icon_at(s, pos) do
      {{_, kind, opts}, i} ->
        eject = if kind == :drive, do: [{:item, "Eject", {:eject, opts[:cwd]}, []}], else: []
        {%{s | selected: i, context: context_at(s, pos, [{:item, "Open", {:spawn, launch_opts(opts)}, []} | eject])}, []}

      nil ->
        {%{s | selected: nil, context: context_at(s, pos, desktop_items())}, []}
    end
  end

  @doc false
  # The desktop's menu: `[{:title, text} | :separator | {:item, label, action, opts}]`.
  def desktop_items do
    look = Lepton.Look.state()

    walls =
      for {id, name, _} <- Lepton.Look.wallpapers(),
          do: {:item, name, {:wallpaper, id}, swatch: Lepton.Look.swatch(id), check: look.wallpaper == id}

    dir = Process.get(:lepton_pictures)
    pictures = if dir && Lepton.FFmpeg.installed?(), do: Lepton.Look.pictures(dir, 6), else: []
    pictures = for p <- pictures, do: {:item, Path.basename(p), {:wallpaper, p}, check: look.wallpaper == p}

    [{:title, "Wallpaper"} | walls] ++
      if(pictures == [], do: [], else: [:separator | pictures]) ++
      [
        :separator,
        {:item, "Dark mode", {:theme, if(look.theme == :dark, do: :light, else: :dark)}, check: look.theme == :dark},
        {:item, "Settings...", {:spawn, launch_opts(command: "settings", title: "Settings")}, []}
      ]
  end

  defp icon_at(s, {px, py}) do
    Enum.find(Enum.with_index(icons()), fn {_, i} ->
      {x, y, w, h} = icon_rect(i, s.h)
      px >= x and px < x + w and py >= y and py < y + h
    end)
  end

  defp row_h(:separator), do: @separator_h
  defp row_h(_), do: @ctx_row

  # Opened at the pointer, moved left or up to stay on its display (above the taskbar).
  defp context_at(s, {px, py}, items) do
    h = Enum.reduce(items, 6, &(&2 + row_h(&1)))
    {px, py} = {trunc(px), trunc(py)}
    display = Enum.find(s.displays, hd(s.displays), fn {x, y, w, h} -> px >= x and px < x + w and py >= y and py < y + h end)
    {dx, dy, dw, dh} = work_area(s, display)
    x = if px + @ctx_w > dx + dw, do: max(px - @ctx_w, dx), else: px
    bottom = dy + dh
    y = if py + h > bottom, do: max(min(py, bottom) - h, dy), else: py
    %{x: x, y: y, w: @ctx_w, h: h, items: items, hover: nil}
  end

  # The item under the pointer: {:item, i, action}, :inside (a title, a line) or :outside.
  defp context_hit(%{context: m}, {px, py}) do
    if px >= m.x and px < m.x + m.w and py >= m.y and py < m.y + m.h do
      {_, hit} =
        Enum.reduce(Enum.with_index(m.items), {m.y + 3, :inside}, fn {item, i}, {y, hit} ->
          h = row_h(item)
          hit = if hit == :inside and py >= y and py < y + h, do: (case item do {:item, _, action, _} -> {:item, i, action}; _ -> :inside end), else: hit
          {y + h, hit}
        end)

      hit
    else
      :outside
    end
  end

  defp context_layer(%{context: m}) do
    face = Render.rgb(pal(:face))

    c = Canvas.new(m.w, m.h, face) |> Canvas.bevel(0, 0, m.w, m.h, :raised)

    {c, _} =
      Enum.reduce(Enum.with_index(m.items), {c, 3}, fn {item, i}, {c, y} ->
        c =
          case item do
            :separator ->
              c |> Canvas.fill(5, y + 3, m.w - 10, 1, Render.rgb(pal(:shadow))) |> Canvas.fill(5, y + 4, m.w - 10, 1, Render.rgb(pal(:hi)))

            {:title, text} ->
              Canvas.text(c, 8, y + 2, text, Render.rgb(pal(:text)), face, bold: true)

            {:item, label, _, opts} ->
              hover? = m.hover == i
              bg = if hover?, do: Render.rgb(pal(:navy)), else: face
              fg = Render.rgb(if hover?, do: pal(:sel), else: pal(:text))
              c = Canvas.fill(c, 3, y, m.w - 6, @ctx_row, bg)
              c = if opts[:check], do: check_mark(c, 8, y + 5, if(hover?, do: pal(:sel), else: pal(:text))), else: c
              c = if sw = opts[:swatch], do: swatch(c, 22, y + 4, sw), else: c
              Canvas.text(c, if(opts[:swatch], do: 40, else: 22), y + 2, label, fg, bg, max_w: m.w - 46)
          end

        {c, y + row_h(item)}
      end)

    layer(c, m.x, m.y)
  end

  defp check_mark(c, x, y, color), do: Canvas.art(c, x, y, ["      k", "     kk", "k   kk ", "kk kk  ", " kkk   ", "  k    "], %{"k" => color})

  # A wallpaper's colour (a gradient's two, top and bottom) in a bordered square.
  defp swatch(c, x, y, colors) do
    c = Canvas.fill(c, x, y, 12, 12, Render.rgb(pal(:text)))

    case colors do
      [one] -> Canvas.fill(c, x + 1, y + 1, 10, 10, Render.rgb(one))
      [top, bottom] -> c |> Canvas.fill(x + 1, y + 1, 10, 5, Render.rgb(top)) |> Canvas.fill(x + 1, y + 6, 10, 5, Render.rgb(bottom))
    end
  end

  @impl true
  def motion(%{spot: %{} = sp} = s, info, pos) do
    case spot_hit(s, info, pos) do
      {:item, _, i} when i != sp.sel -> %{s | spot: %{sp | sel: i}}
      _ -> s
    end
  end

  def motion(%{context: %{} = m} = s, _info, pos) do
    hover = case context_hit(s, pos) do {:item, i, _} -> i; _ -> nil end
    if hover == m.hover, do: s, else: %{s | context: %{m | hover: hover}}
  end

  def motion(%{menu: true} = s, _info, pos) do
    case menu_hit(s, pos) do
      {i, _} -> %{s | hover: i}
      _ -> %{s | hover: nil}
    end
  end

  def motion(%{emoji: %{} = e} = s, _info, pos) do
    hover = case emoji_hit(s, pos) do {:cell, i, _} -> i; _ -> nil end
    if hover == e.hover, do: s, else: %{s | emoji: %{e | hover: hover}}
  end

  def motion(s, _info, _pos), do: s

  @impl true
  # What became of an emoji clicked in the picker (Photon tells).
  def typed(%{emoji: %{} = e} = s, how, text) do
    status = if how == :typed, do: "Typed #{text}", else: "Copied #{text}: paste it."
    %{s | emoji: %{e | status: status}}
  end

  def typed(s, _how, _text), do: s

  @impl true
  def menu(s, _info), do: %{s | menu: not s.menu, hover: if(s.menu, do: nil, else: 0)}

  # -- the search (Ctrl+Alt+Space) -------------------------------------------------------------------

  @spot_rows 8
  @spot_row_h 22

  @impl true
  # Ctrl+Alt+Space opens it (closing the other menus), and closes it again.
  def search(%{spot: nil} = s, _info), do: %{s | spot: %{query: "", sel: 0, top: 0}, menu: false, hover: nil, volume: false, wifi: false, bluetooth: false, keyboard: false, emoji: nil}
  def search(s, _info), do: %{s | spot: nil}

  @impl true
  # While the search is open it takes every key: typing narrows the list,
  # Up/Down (C-p/C-n, Tab) choose, Return opens, Esc (C-g) closes.
  def key(%{spot: nil} = s, _info, _key), do: {:pass, s, []}

  def key(%{spot: sp} = s, info, key) do
    items = spot_items(info, sp.query)
    last = max(length(items) - 1, 0)
    query = fn q -> {:handled, %{s | spot: %{sp | query: q, sel: 0, top: 0}}, []} end

    case key do
      k when k in ["ESC", "C-g"] ->
        {:handled, %{s | spot: nil}, []}

      "RET" ->
        case Enum.at(items, sp.sel) do
          nil -> {:handled, s, []}
          item -> {:handled, %{s | spot: nil}, [item.action]}
        end

      k when k in ["<down>", "C-n", "C-j", "TAB"] ->
        {:handled, %{s | spot: spot_select(sp, min(sp.sel + 1, last))}, []}

      k when k in ["<up>", "C-p", "C-k"] ->
        {:handled, %{s | spot: spot_select(sp, max(sp.sel - 1, 0))}, []}

      "DEL" ->
        query.(sp.query |> String.graphemes() |> Enum.drop(-1) |> Enum.join())

      "C-u" ->
        query.("")

      "SPC" ->
        query.(sp.query <> " ")

      k ->
        if String.length(k) == 1, do: query.(sp.query <> k), else: {:handled, s, []}
    end
  end

  @doc false
  # The apps (the Start menu's and the desktop's) and the open windows,
  # those matching `query` first-best. An app with a window open is that
  # window: choosing it focuses the window rather than opening another.
  def spot_items(info, query) do
    apps =
      (Enum.filter(@menu, &match?({_, _, [_ | _]}, &1)) ++ [{"Terminal", :terminal, []}] ++ icons())
      |> Enum.uniq_by(&elem(&1, 0))
      |> Enum.map(fn {label, kind, opts} -> {label, kind, launch_opts(opts)} end)

    windows =
      for win <- info do
        case Enum.find(apps, fn {_, _, opts} -> opts[:app_id] == win.app_id end) do
          {label, kind, _} -> %{label: label, detail: win.title, kind: kind, action: {:focus, win.key}}
          nil -> %{label: win.title, detail: nil, kind: :terminal, action: {:focus, win.key}}
        end
      end

    open = MapSet.new(info, & &1.app_id)
    rest = for {label, kind, opts} <- apps, not MapSet.member?(open, opts[:app_id]), do: %{label: label, detail: nil, kind: kind, action: {:spawn, opts}}

    q = query |> String.trim() |> String.downcase()

    (windows ++ rest)
    |> Enum.with_index()
    |> Enum.flat_map(fn {item, i} ->
      case spot_score(item, q) do
        nil -> []
        score -> [{score, i, item}]
      end
    end)
    |> Enum.sort()
    |> Enum.map(&elem(&1, 2))
  end

  # How well an item matches: its name starting with the query, then
  # containing it, then the window's title containing it, then the
  # query's letters in order (as fzf matches); nil: not at all.
  defp spot_score(_item, ""), do: 0

  defp spot_score(item, q) do
    label = String.downcase(item.label)
    all = label <> " " <> String.downcase(item.detail || "")

    cond do
      String.starts_with?(label, q) -> 0
      String.contains?(label, q) -> 1
      String.contains?(all, q) -> 2
      in_order?(String.graphemes(q), String.graphemes(all)) -> 3
      true -> nil
    end
  end

  defp in_order?([], _), do: true
  defp in_order?(_, []), do: false
  defp in_order?([c | q], [c | t]), do: in_order?(q, t)
  defp in_order?(q, [_ | t]), do: in_order?(q, t)

  @doc false
  # What the desktop opens an app with: its windows' app id too, so the
  # search knows them (Firefox's own; Lepton's apps: lepton.<title>).
  def launch_opts(opts), do: Keyword.put_new(opts, :app_id, app_id(opts))

  @doc """
  How to open a window of app `app_id` again (after a restart): the
  launch options of the menu item or desktop icon that opens it, or nil.
  """
  def relaunch(app_id) do
    (Enum.filter(@menu, &match?({_, _, [_ | _]}, &1)) ++ [{"Terminal", :terminal, []}] ++ icons())
    |> Enum.map(fn {_, _, opts} -> launch_opts(opts) end)
    |> Enum.find(&(&1[:app_id] == app_id))
  end

  defp app_id(opts) do
    cond do
      opts[:app] -> opts[:app]
      opts[:tor_firefox] -> "firefox-tor"
      opts[:vault] -> "lepton.vault"
      t = opts[:title] -> "lepton." <> (t |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "-"))
      true -> "lepton.term"
    end
  end

  # In the middle of the primary display, a fifth of the way down.
  defp spot_rect(s, n) do
    w = min(480, s.bar_w - 24)
    h = 6 + 26 + 4 + max(min(n, @spot_rows), 1) * @spot_row_h + 6
    {div(s.bar_w - w, 2), div(s.h - @taskbar, 5), w, h}
  end

  # Choosing a result scrolls the list (`top`: the first shown) to keep it in sight.
  defp spot_select(sp, sel), do: %{sp | sel: sel, top: sp.top |> min(sel) |> max(sel - @spot_rows + 1)}

  defp spot_layer(s, info) do
    sp = s.spot
    items = spot_items(info, sp.query)
    {x, y, w, h} = spot_rect(s, length(items))
    face = Render.rgb(pal(:face))
    white = Render.rgb(pal(:sel))
    field = Render.rgb(pal(:field))
    navy = Render.rgb(pal(:navy))
    dark = Render.rgb(pal(:text))

    c =
      Canvas.new(w, h, face)
      |> Canvas.bevel(0, 0, w, h, :raised)
      |> Canvas.bevel(6, 6, w - 12, 26, :sunken, pal(:field))

    shown = if sp.query == "", do: {"Search apps and windows", Render.rgb(pal(:dim))}, else: {sp.query, dark}
    {text, fg} = shown
    c = Canvas.text(c, 12, 11, text, fg, field, max_w: w - 28)
    caret = 12 + if(sp.query == "", do: 0, else: min(Canvas.text_width(sp.query), w - 30))
    c = Canvas.fill(c, caret, 10, 1, 18, dark)

    first = sp.top

    c =
      if items == [] do
        Canvas.text(c, 12, 36 + 3, "Nothing matches.", Render.rgb(pal(:dim)), face)
      else
        items
        |> Enum.with_index()
        |> Enum.slice(first, @spot_rows)
        |> Enum.reduce(c, fn {item, i}, c ->
          ry = 36 + (i - first) * @spot_row_h
          sel? = i == sp.sel
          bg = if sel?, do: navy, else: face
          fg = if sel?, do: white, else: dark
          dim = if sel?, do: white, else: Render.rgb(pal(:dim))
          c = c |> Canvas.fill(4, ry, w - 8, @spot_row_h, bg) |> icon(10, ry + 3, item.kind, 16)
          tag = if match?({:focus, _}, item.action), do: "open", else: ""
          tw = Canvas.text_width(tag)
          lw = Canvas.text_width(item.label)
          c = Canvas.text(c, 34, ry + 3, item.label, fg, bg, max_w: w - 34 - tw - 20)

          c =
            if item.detail && item.detail != item.label && 34 + lw + 16 < w - tw - 20,
              do: Canvas.text(c, 34 + lw + 12, ry + 3, item.detail, dim, bg, max_w: w - tw - 20 - (34 + lw + 12)),
              else: c

          Canvas.text(c, w - 10 - tw, ry + 3, tag, dim, bg)
        end)
      end

    layer(c, x, y)
  end

  # What a point is: a result (`{:item, item, index}`), elsewhere on the box, or :outside.
  defp spot_hit(s, info, {px, py}) do
    items = spot_items(info, s.spot.query)
    {x, y, w, h} = spot_rect(s, length(items))

    cond do
      px < x or px >= x + w or py < y or py >= y + h ->
        :outside

      py >= y + 36 and py < y + 36 + @spot_rows * @spot_row_h ->
        i = s.spot.top + div(trunc(py) - y - 36, @spot_row_h)
        case Enum.at(items, i) do
          nil -> :box
          item -> {:item, item, i}
        end

      true ->
        :box
    end
  end

  # -- pixel art ---------------------------------------------------------------------------------------

  @glyphs %{
    close: {4, 3, ["kk    kk", " kk  kk ", "  kkkk  ", "   kk   ", "  kkkk  ", " kk  kk ", "kk    kk"]},
    maximize: {3, 2, ["kkkkkkkkk", "kkkkkkkkk", "k       k", "k       k", "k       k", "k       k", "k       k", "k       k", "kkkkkkkkk"]},
    minimize: {4, 9, ["kkkkkk", "kkkkkk"]},
    restore: {3, 2, ["  kkkkkk", "  kkkkkk", "  k    k", "kkkkkk k", "kkkkkk k", "k    kkk", "k    k  ", "k    k  ", "kkkkkk  "]}
  }

  defp button_glyph(c, x, y, glyph) do
    {dx, dy, art} = @glyphs[glyph]
    Canvas.art(c, x + dx, y + dy, art, %{"k" => @dark})
  end

  # Lepton's mark: a particle in its orbit.
  @logo [
    "    bbbbbb    ",
    "  bb      bb  ",
    " b          b ",
    "b     rr     b",
    "b    rrrr    b",
    "b    rrrr    b",
    "b     rr     b",
    " b          b ",
    "  bb      bb  ",
    "    bbbbbb    "
  ]

  defp logo(c, x, y), do: Canvas.art(c, x, y, @logo, %{"b" => @navy, "r" => "#c00000"})

  # Icons, drawn at 32 or 16 pixels.
  defp icon(c, x, y, :terminal, size) do
    s = div(size, 16)

    c
    |> Canvas.bevel(x, y, 16 * s, 12 * s, :raised)
    |> Canvas.fill(x + 2 * s, y + 2 * s, 12 * s, 8 * s, Render.rgb(@dark))
    |> then(fn c -> if size >= 32, do: Canvas.text(c, x + 6, y + 4, ">_", Render.rgb("#00ff00"), Render.rgb(@dark)), else: Canvas.fill(c, x + 3, y + 4, 4, 1, Render.rgb("#00ff00")) end)
    |> Canvas.fill(x + 5 * s, y + 12 * s, 6 * s, 2 * s, Render.rgb(@shadow))
    |> Canvas.fill(x + 3 * s, y + 14 * s, 10 * s, 2 * s, Render.rgb(@face))
  end

  defp icon(c, x, y, :editor, size) do
    s = div(size, 16)
    white = Render.rgb(@white)
    dark = Render.rgb(@dark)

    c =
      c
      |> Canvas.fill(x + 2 * s, y, 12 * s, 16 * s, dark)
      |> Canvas.fill(x + 2 * s + 1, y + 1, 12 * s - 2, 16 * s - 2, white)

    Enum.reduce(1..5, c, fn i, c -> Canvas.fill(c, x + 4 * s, y + (2 + 2 * i) * s, 8 * s, max(s - 1, 1), Render.rgb(@navy)) end)
  end

  # A printer: grey body, paper coming out of the top and the tray.
  defp icon(c, x, y, :printer, size) do
    s = div(size, 16)

    c
    |> Canvas.fill(x + 4 * s, y + 1 * s, 8 * s, 5 * s, Render.rgb(@white))
    |> Canvas.bevel(x, y + 5 * s, 16 * s, 7 * s, :raised)
    |> Canvas.fill(x + 12 * s, y + 7 * s, 2 * s, 1 * s, Render.rgb("#008000"))
    |> Canvas.fill(x + 3 * s, y + 11 * s, 10 * s, 4 * s, Render.rgb(@white))
    |> Canvas.fill(x + 5 * s, y + 12 * s, 6 * s, 1 * s, Render.rgb(@shadow))
  end

  # A play button on a film frame (the media player).
  defp icon(c, x, y, :media, size) do
    s = div(size, 16)
    dark = Render.rgb(@dark)

    c =
      c
      |> Canvas.fill(x, y + 2 * s, 16 * s, 12 * s, dark)
      |> Canvas.fill(x + 2 * s, y + 4 * s, 12 * s, 8 * s, Render.rgb("#1f4e9c"))

    # the triangle, a column at a time
    Enum.reduce(0..4, c, fn i, c -> Canvas.fill(c, x + (6 + i) * s, y + (5 + div(i, 2)) * s, s, (6 - 2 * div(i, 2)) * s, Render.rgb(@white)) end)
  end

  # A camera: its body, the bump on top, the lens, a red light.
  defp icon(c, x, y, :camera, size) do
    s = div(size, 16)
    dark = Render.rgb(@dark)

    c
    |> Canvas.fill(x + 5 * s, y + 2 * s, 6 * s, 2 * s, dark)
    |> Canvas.fill(x, y + 4 * s, 16 * s, 10 * s, dark)
    |> Canvas.fill(x + 1 * s, y + 5 * s, 14 * s, 8 * s, Render.rgb("#7a7a7a"))
    |> Canvas.fill(x + 5 * s, y + 6 * s, 6 * s, 6 * s, dark)
    |> Canvas.fill(x + 6 * s, y + 7 * s, 4 * s, 4 * s, Render.rgb("#1f4e9c"))
    |> Canvas.fill(x + 7 * s, y + 8 * s, 1 * s, 1 * s, Render.rgb(@white))
    |> Canvas.fill(x + 12 * s, y + 6 * s, 2 * s, 1 * s, Render.rgb("#d02020"))
  end

  # A picture (Photo): hills under a sun, in a white border.
  defp icon(c, x, y, :photo, size) do
    s = div(size, 16)
    green = Render.rgb("#2e8b40")

    c =
      c
      |> Canvas.fill(x, y + 1 * s, 16 * s, 14 * s, Render.rgb(@dark))
      |> Canvas.fill(x + 1 * s, y + 2 * s, 14 * s, 12 * s, Render.rgb(@white))
      |> Canvas.fill(x + 2 * s, y + 3 * s, 12 * s, 10 * s, Render.rgb("#78b8f0"))
      |> Canvas.fill(x + 10 * s, y + 4 * s, 3 * s, 3 * s, Render.rgb("#f8d020"))

    Enum.reduce([{6, 5, 2}, {7, 4, 4}, {8, 3, 6}, {9, 2, 8}, {10, 2, 12}, {11, 2, 12}, {12, 2, 12}], c, fn {dy, dx, w}, c -> Canvas.fill(c, x + dx * s, y + dy * s, w * s, s, green) end)
  end

  # A painter's palette, its paints and a brush (GIMP).
  defp icon(c, x, y, :gimp, size) do
    s = div(size, 16)
    dot = fn c, dx, dy, w, h, color -> Canvas.fill(c, x + dx * s, y + dy * s, w * s, h * s, Render.rgb(color)) end
    wood = "#d8a860"

    c =
      Enum.reduce([{5, 3, 9}, {6, 2, 11}, {7, 1, 13}, {8, 1, 13}, {9, 1, 13}, {10, 1, 12}, {11, 1, 10}, {12, 2, 8}, {13, 4, 5}], c, fn {dy, dx, w}, c ->
        c |> dot.(dx - 1, dy, 1, 1, "#7a4a1a") |> dot.(dx, dy, w, 1, wood) |> dot.(dx + w, dy, 1, 1, "#7a4a1a")
      end)
      |> dot.(3, 14, 4, 1, "#7a4a1a")
      # the hole for the thumb, and the paints
      |> dot.(4, 10, 2, 2, @dark)
      |> dot.(2, 7, 2, 2, "#d02020")
      |> dot.(5, 6, 2, 2, "#f8d020")
      |> dot.(11, 7, 2, 2, "#2e8b40")
      |> dot.(9, 9, 2, 2, "#1f4e9c")
      |> dot.(6, 12, 2, 2, @white)

    # the brush, from the top right: its handle, the ferrule, the tip
    Enum.reduce(0..5, c, fn i, c -> dot.(c, 15 - i, i, 1, 2, "#5a3010") end)
    |> dot.(9, 6, 1, 2, "#a0a0a0")
    |> dot.(8, 7, 1, 2, "#a0a0a0")
    |> dot.(7, 8, 1, 2, @dark)
  end

  # A radio: a box, its speaker and dial, an aerial.
  defp icon(c, x, y, :radio, size) do
    s = div(size, 16)
    dark = Render.rgb(@dark)

    c
    |> Canvas.fill(x + 10 * s, y, s, 5 * s, dark)
    |> Canvas.fill(x, y + 5 * s, 16 * s, 10 * s, dark)
    |> Canvas.fill(x + 1 * s, y + 6 * s, 14 * s, 8 * s, Render.rgb("#b5651d"))
    |> Canvas.fill(x + 2 * s, y + 7 * s, 6 * s, 6 * s, dark)
    |> Canvas.fill(x + 3 * s, y + 8 * s, 4 * s, 4 * s, Render.rgb("#555555"))
    |> Canvas.fill(x + 10 * s, y + 8 * s, 4 * s, 2 * s, Render.rgb("#f2e394"))
    |> Canvas.fill(x + 11 * s, y + 11 * s, 2 * s, 2 * s, dark)
  end

  # A game pad: a grey body, a D-pad, four coloured buttons (the SNES emulator).
  defp icon(c, x, y, :snes, size) do
    s = div(size, 16)
    dark = Render.rgb(@dark)
    grey = Render.rgb("#555555")

    c
    |> Canvas.fill(x + 1 * s, y + 4 * s, 14 * s, 8 * s, dark)
    |> Canvas.fill(x, y + 5 * s, 16 * s, 6 * s, dark)
    |> Canvas.fill(x + 1 * s, y + 5 * s, 14 * s, 6 * s, Render.rgb("#c0c0c8"))
    |> Canvas.fill(x + 3 * s, y + 6 * s, 1 * s, 3 * s, dark)
    |> Canvas.fill(x + 2 * s, y + 7 * s, 3 * s, 1 * s, dark)
    |> Canvas.fill(x + 6 * s, y + 8 * s, 1 * s, 1 * s, grey)
    |> Canvas.fill(x + 8 * s, y + 8 * s, 1 * s, 1 * s, grey)
    |> Canvas.fill(x + 12 * s, y + 6 * s, 1 * s, 1 * s, Render.rgb("#2a50c8"))
    |> Canvas.fill(x + 13 * s, y + 7 * s, 1 * s, 1 * s, Render.rgb("#d02020"))
    |> Canvas.fill(x + 11 * s, y + 7 * s, 1 * s, 1 * s, Render.rgb("#20a040"))
    |> Canvas.fill(x + 12 * s, y + 8 * s, 1 * s, 1 * s, Render.rgb("#e0c020"))
  end

  # Firefox's globe with a small onion at its corner (Firefox through Tor).
  defp icon(c, x, y, :tor_web, size) do
    s = div(size, 16)
    c = icon(c, x, y, :web, size)

    c
    |> Canvas.fill(x + 9 * s, y + 9 * s, 7 * s, 7 * s, Render.rgb(@dark))
    |> Canvas.fill(x + 10 * s, y + 10 * s, 5 * s, 5 * s, Render.rgb("#7d4698"))
    |> Canvas.fill(x + 11 * s, y + 11 * s, 3 * s, 3 * s, Render.rgb("#a374bd"))
    |> Canvas.fill(x + 12 * s, y + 8 * s, s, 2 * s, Render.rgb("#2e8b2e"))
  end

  # An onion (Tor): purple layers, a green sprout.
  defp icon(c, x, y, :tor, size) do
    s = div(size, 16)
    dark = Render.rgb(@dark)

    c
    |> Canvas.fill(x + 7 * s, y, 2 * s, 3 * s, Render.rgb("#2e8b2e"))
    |> Canvas.fill(x + 5 * s, y + 3 * s, 6 * s, s, dark)
    |> Canvas.fill(x + 3 * s, y + 4 * s, 10 * s, 2 * s, dark)
    |> Canvas.fill(x + 2 * s, y + 6 * s, 12 * s, 7 * s, dark)
    |> Canvas.fill(x + 3 * s, y + 13 * s, 10 * s, 2 * s, dark)
    |> Canvas.fill(x + 4 * s, y + 5 * s, 8 * s, 9 * s, Render.rgb("#7d4698"))
    |> Canvas.fill(x + 3 * s, y + 7 * s, 10 * s, 5 * s, Render.rgb("#7d4698"))
    |> Canvas.fill(x + 6 * s, y + 6 * s, 4 * s, 7 * s, Render.rgb("#a374bd"))
    |> Canvas.fill(x + 7 * s, y + 7 * s, 2 * s, 5 * s, Render.rgb("#d4b8e3"))
  end

  # A disc going onto a USB stick (Burn ISO).
  defp icon(c, x, y, :burn, size) do
    s = div(size, 16)
    dark = Render.rgb(@dark)
    silver = Render.rgb("#d8d8e0")

    c
    # the stick: its connector, then its body
    |> Canvas.fill(x + 9 * s, y, 6 * s, 4 * s, dark)
    |> Canvas.fill(x + 10 * s, y + 1 * s, 4 * s, 3 * s, Render.rgb(@face))
    |> Canvas.fill(x + 11 * s, y + 1 * s, 1 * s, 1 * s, dark)
    |> Canvas.fill(x + 13 * s, y + 1 * s, 1 * s, 1 * s, dark)
    |> Canvas.fill(x + 8 * s, y + 4 * s, 8 * s, 12 * s, dark)
    |> Canvas.fill(x + 9 * s, y + 5 * s, 6 * s, 10 * s, Render.rgb("#2a7fd4"))
    |> Canvas.fill(x + 10 * s, y + 6 * s, 2 * s, 3 * s, Render.rgb("#7fb8ea"))
    # the disc in front: a ring, a shine, and the hole
    |> Canvas.fill(x + 2 * s, y + 6 * s, 6 * s, 10 * s, dark)
    |> Canvas.fill(x, y + 8 * s, 10 * s, 6 * s, dark)
    |> Canvas.fill(x + 1 * s, y + 8 * s, 8 * s, 6 * s, silver)
    |> Canvas.fill(x + 3 * s, y + 7 * s, 4 * s, 8 * s, silver)
    |> Canvas.fill(x + 2 * s, y + 9 * s, 2 * s, 1 * s, Render.rgb("#f4c06a"))
    |> Canvas.fill(x + 6 * s, y + 13 * s, 2 * s, 1 * s, Render.rgb("#8fd0c8"))
    |> Canvas.fill(x + 4 * s, y + 10 * s, 2 * s, 2 * s, dark)
  end

  # Two speech bubbles (IRC).
  defp icon(c, x, y, :irc, size) do
    s = div(size, 16)
    dark = Render.rgb(@dark)

    c
    |> Canvas.fill(x, y + 1 * s, 10 * s, 7 * s, dark)
    |> Canvas.fill(x + 1 * s, y + 2 * s, 8 * s, 5 * s, Render.rgb(@white))
    |> Canvas.fill(x + 2 * s, y + 8 * s, 2 * s, 2 * s, dark)
    |> Canvas.fill(x + 6 * s, y + 6 * s, 10 * s, 7 * s, dark)
    |> Canvas.fill(x + 7 * s, y + 7 * s, 8 * s, 5 * s, Render.rgb("#2a7fd4"))
    |> Canvas.fill(x + 12 * s, y + 13 * s, 2 * s, 2 * s, dark)
    |> Canvas.fill(x + 9 * s, y + 9 * s, 4 * s, s, Render.rgb(@white))
    |> Canvas.fill(x + 2 * s, y + 4 * s, 4 * s, s, Render.rgb("#555555"))
  end

  # An arrow down to a tray (downloads, torrents).
  defp icon(c, x, y, :torrent, size) do
    s = div(size, 16)
    green = Render.rgb("#008000")
    dark = Render.rgb(@dark)

    c =
      c
      |> Canvas.fill(x + 6 * s, y, 4 * s, 7 * s, green)
      |> Canvas.fill(x, y + 12 * s, 16 * s, 4 * s, dark)
      |> Canvas.fill(x + 1 * s, y + 13 * s, 14 * s, 2 * s, Render.rgb("#888888"))

    Enum.reduce(0..3, c, fn i, c -> Canvas.fill(c, x + (2 + i) * s, y + (7 + i) * s, (12 - 2 * i) * s, s, green) end)
  end

  # A page with a big T and lines of text (the Typst editor).
  defp icon(c, x, y, :typst, size) do
    s = div(size, 16)
    teal = Render.rgb("#239dad")

    c
    |> Canvas.fill(x + 2 * s, y, 12 * s, 16 * s, Render.rgb(@dark))
    |> Canvas.fill(x + 3 * s, y + 1 * s, 10 * s, 14 * s, Render.rgb(@white))
    |> Canvas.fill(x + 5 * s, y + 3 * s, 6 * s, 2 * s, teal)
    |> Canvas.fill(x + 7 * s, y + 5 * s, 2 * s, 5 * s, teal)
    |> Canvas.fill(x + 5 * s, y + 11 * s, 6 * s, 1 * s, Render.rgb("#888888"))
    |> Canvas.fill(x + 5 * s, y + 13 * s, 4 * s, 1 * s, Render.rgb("#888888"))
  end

  # A padlock (the password manager).
  defp icon(c, x, y, :vault, size) do
    s = div(size, 16)
    dark = Render.rgb(@dark)

    c
    |> Canvas.fill(x + 4 * s, y, 8 * s, 2 * s, dark)
    |> Canvas.fill(x + 3 * s, y + 1 * s, 2 * s, 6 * s, dark)
    |> Canvas.fill(x + 11 * s, y + 1 * s, 2 * s, 6 * s, dark)
    |> Canvas.fill(x + 1 * s, y + 6 * s, 14 * s, 10 * s, dark)
    |> Canvas.fill(x + 2 * s, y + 7 * s, 12 * s, 8 * s, Render.rgb("#d4a017"))
    |> Canvas.fill(x + 7 * s, y + 9 * s, 2 * s, 4 * s, dark)
  end

  # An open book (the Reader): two pages of text on a blue cover.
  defp icon(c, x, y, :reader, size) do
    s = div(size, 16)
    white = Render.rgb(@white)
    grey = Render.rgb(@shadow)

    c =
      c
      |> Canvas.fill(x, y + 3 * s, 16 * s, 11 * s, Render.rgb(@navy))
      |> Canvas.fill(x + 1 * s, y + 2 * s, 7 * s, 11 * s, white)
      |> Canvas.fill(x + 8 * s, y + 2 * s, 7 * s, 11 * s, white)
      |> Canvas.fill(x + 8 * s, y + 2 * s, 1, 11 * s, grey)

    Enum.reduce(0..3, c, fn i, c ->
      c
      |> Canvas.fill(x + 2 * s, y + (4 + 2 * i) * s, 5 * s, max(s - 1, 1), grey)
      |> Canvas.fill(x + 9 * s + 1, y + (4 + 2 * i) * s, 5 * s - 1, max(s - 1, 1), grey)
    end)
  end

  # A page of an encyclopedia: a W, with its serifs.
  defp icon(c, x, y, :wikipedia, size) do
    s = div(size, 16)
    ink = Render.rgb("#000000")

    c = c |> Canvas.fill(x + s, y, 14 * s, 15 * s, Render.rgb(@shadow)) |> Canvas.fill(x + 2 * s, y + s, 12 * s, 13 * s, Render.rgb(@white))
    strokes = [{3, 4, 3}, {7, 4, 3}, {11, 4, 2}, {4, 5, 1}, {8, 5, 1}, {11, 5, 1}, {4, 6, 2}, {7, 6, 2}, {11, 6, 1}, {5, 7, 1}, {7, 7, 1}, {9, 7, 2}, {5, 8, 2}, {9, 8, 2}, {6, 9, 1}, {9, 9, 1}]
    Enum.reduce(strokes, c, fn {dx, dy, w}, c -> Canvas.fill(c, x + dx * s, y + dy * s, w * s, s, ink) end)
  end

  defp icon(c, x, y, :monero, size), do: Lepton.Monero.UI.logo(c, x, y, max(div(size, 16), 1))

  defp icon(c, x, y, :monitor, size) do
    s = div(size, 16)

    c
    |> Canvas.bevel(x, y, 16 * s, 14 * s, :sunken, @white)
    |> Canvas.fill(x + 3 * s, y + 8 * s, 2 * s, 4 * s, Render.rgb("#c00000"))
    |> Canvas.fill(x + 6 * s, y + 4 * s, 2 * s, 8 * s, Render.rgb("#008000"))
    |> Canvas.fill(x + 9 * s, y + 6 * s, 2 * s, 6 * s, Render.rgb(@navy))
    |> Canvas.fill(x + 12 * s, y + 3 * s, 2 * s, 9 * s, Render.rgb("#808000"))
  end

  # A globe (for the web browser).
  @globe [
    "     bbbbbb     ",
    "   bbggbbbbbb   ",
    "  bggggbbbbggb  ",
    " bbggggbbbgggbb ",
    " bbbgggbbbbggbb ",
    "bbbbggbbbbbbbbbb",
    "bbbbbgbbbbggbbbb",
    "bbbbbbbbbggggbbb",
    "bbbbbbbbbbgggbbb",
    "bbggbbbbbbbggbbb",
    " bgggbbbbbbbgbb ",
    " bbgggbbbbbbbbb ",
    "  bbggbbbbbbbb  ",
    "   bbbbbbbbbb   ",
    "     bbbbbb     "
  ]

  defp icon(c, x, y, :web, size) do
    s = div(size, 16)
    art = for row <- @globe, line = Enum.map_join(String.graphemes(row), &String.duplicate(&1, s)), _ <- 1..s, do: line
    Canvas.art(c, x, y, art, %{"b" => "#2060c0", "g" => "#30a030"})
  end

  # A drive: a grey box with a slot and a green light.
  defp icon(c, x, y, :drive, size) do
    s = div(size, 16)

    c
    |> Canvas.bevel(x, y + 4 * s, 16 * s, 9 * s, :raised)
    |> Canvas.fill(x + 2 * s, y + 7 * s, 9 * s, max(s, 1), Render.rgb(@dark))
    |> Canvas.fill(x + 12 * s, y + 9 * s, 2 * s, 2 * s, Render.rgb("#00c000"))
  end

  # A database: a stack of disks (a cylinder).
  defp icon(c, x, y, :database, size) do
    s = div(size, 16)
    body = Render.rgb("#336791")
    top = Render.rgb("#6f9bc4")
    rim = Render.rgb(@dark)

    c =
      c
      |> Canvas.fill(x + 2 * s, y + 2 * s, 12 * s, 12 * s, body)
      |> Canvas.fill(x + 3 * s, y + 1 * s, 10 * s, 1 * s, top)
      |> Canvas.fill(x + 2 * s, y + 2 * s, 12 * s, 2 * s, top)
      |> Canvas.fill(x + 3 * s, y + 14 * s, 10 * s, 1 * s, body)

    # The disks' edges, and the outline.
    Enum.reduce([4, 8, 12], c, fn dy, c -> Canvas.fill(c, x + 2 * s, y + dy * s, 12 * s, max(div(s, 2), 1), rim) end)
    |> Canvas.fill(x + 2 * s - 1, y + 2 * s, 1, 12 * s, rim)
    |> Canvas.fill(x + 14 * s, y + 2 * s, 1, 12 * s, rim)
    |> Canvas.fill(x + 3 * s, y + 15 * s, 10 * s, 1, rim)
    |> Canvas.fill(x + 3 * s, y + 1 * s - 1, 10 * s, 1, rim)
  end

  # Settings: a control panel, three sliders with their knobs.
  defp icon(c, x, y, :settings, size) do
    s = div(size, 16)
    c = Canvas.bevel(c, x, y + 1 * s, 16 * s, 14 * s, :raised)

    Enum.reduce([{4, 9}, {8, 4}, {12, 7}], c, fn {dy, knob}, c ->
      c
      |> Canvas.fill(x + 3 * s, y + dy * s, 10 * s, max(div(s, 2), 1), Render.rgb(@dark))
      |> Canvas.fill(x + knob * s - s, y + (dy - 1) * s, 2 * s, 2 * s + max(div(s, 2), 1), Render.rgb(@navy))
    end)
  end

  defp icon(c, x, y, :help, size) do
    s = div(size, 16)

    c
    |> Canvas.fill(x + 2 * s, y + 1 * s, 12 * s, 14 * s, Render.rgb(@navy))
    |> Canvas.text(x + 4 * s, y, "?", Render.rgb(@white), Render.rgb(@navy), bold: true)
  end

  defp icon(c, x, y, :exit, size) do
    s = div(size, 16)

    c
    |> Canvas.bevel(x + 2 * s, y + 1 * s, 12 * s, 14 * s, :raised)
    |> Canvas.fill(x + 6 * s, y + 4 * s, 4 * s, 8 * s, Render.rgb(@dark))
  end
end
