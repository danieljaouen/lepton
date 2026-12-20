defmodule Lepton.Photon.WM do
  @moduledoc """
  Window managers for Photon. The compositor keeps the protocol, the
  windows and their stacking; a window manager decides how they look and
  what the desktop around them is:

    * decorations: `frame_size/2`, `content_offset/0`, `frame_part/4`
      (what a point of a frame is: `:title`, `:close`, `:maximize`,
      `:minimize`, `:corner`, `:border` or `:content`), `decorations/4`
      (the frame's rows above the content) and `frame_layer/7`
    * the desktop: `init/3` (the desktop's size, and each display's part
      of it, the primary's first), `background/1` and `work_area/2` (the
      part of a display windows go and maximize to)
    * its own surfaces: `layers/2` returns `{below_windows, above_windows}`
      (desktop icons; a taskbar and menus), redrawn whenever `signature/2`
      changes
    * input: `click/5` and `motion/3` see the pointer before the windows
      do, `desktop_click/4` gets clicks that reach the desktop (the optional
      `desktop_menu/3` right-clicks there: a menu), and
      `menu/2` answers the menu key (Ctrl+Esc); the optional `search/2`
      answers Ctrl+Alt+Space, and `key/3` sees keys (named as
      `Lepton.Wayland.Keymap.key_name/3` does) before the focused window:
      `{:handled, state, actions}` keeps one from it

  Window managers return actions for Photon to carry out: `{:focus, key}`
  (also restores a minimized window), `{:minimize, key}`,
  `{:spawn, opts}` (open a terminal; `opts[:command]`), `{:type, text}`
  (type text into the focused window, or copy it when the window can't
  take it; the optional `typed/3` then hears `:typed` or `:copied`),
  `{:keyboard, id}` (use input source `id`, added when it isn't one; see
  `Lepton.Keyboard.pick/1`), `{:wallpaper, id_or_path}` and
  `{:theme, :light | :dark}` (`Lepton.Look`), `{:eject, dir}` (a drive,
  `Lepton.Media.eject/1`; a notice says how it went), `:dictation`
  (dictation on or off, as Super+H) and `:quit`.

  `info` is the toplevel windows in the order they opened:
  `%{key, title, focused, minimized}`.
  """

  # (`part`, optional: `n` pixels of row `r` from `x`, as iodata, without making the whole row)
  @type layer :: %{required(:x) => integer, required(:y) => integer, required(:w) => integer, required(:h) => integer, required(:row) => (integer -> binary), optional(:part) => (integer, integer, integer -> iodata)}

  @type rect :: {integer, integer, integer, integer}

  @callback init(width :: integer, height :: integer, displays :: [rect]) :: term
  @callback frame_size(integer, integer) :: {integer, integer}
  @callback content_offset() :: {integer, integer}
  @callback frame_part(integer, integer, integer, integer) :: atom
  @callback decorations(String.t(), integer, boolean, boolean) :: [binary]
  @callback frame_layer(integer, integer, integer, integer, [binary], boolean, (integer -> binary)) :: layer
  @callback background(term) :: (integer -> binary)
  @callback work_area(term, rect) :: rect
  @callback layers(term, list) :: {[layer], [layer]}
  @callback signature(term, list) :: term
  @callback click(term, list, {number, number}, integer, boolean) :: {:handled | :pass, term, list}
  @callback desktop_click(term, list, {number, number}, boolean) :: {term, list}
  @callback desktop_menu(term, list, {number, number}) :: {term, list}
  @callback motion(term, list, {number, number}) :: term
  @callback menu(term, list) :: term
  @callback typed(term, :typed | :copied, String.t()) :: term
  @callback search(term, list) :: term
  @callback key(term, list, String.t()) :: {:handled, term, list} | {:pass, term, list}
  @optional_callbacks typed: 3, search: 2, key: 3, desktop_menu: 3

  @doc "The window manager called `name` (`\"photon\"`, `\"classic\"`)."
  def get("classic"), do: Lepton.Photon.WM.Classic
  def get(_), do: Lepton.Photon.WM.Default
end

defmodule Lepton.Photon.WM.Default do
  @moduledoc "Photon's own look: thin borders, a title bar with a close button, Monokai colours."

  @behaviour Lepton.Photon.WM

  alias Lepton.Photon.Render

  @help "Photon   Alt+Return: terminal   Alt+Tab: next window   Alt+F4: close   Ctrl+Alt+Backspace: quit"

  @impl true
  def init(w, _h, [{_, _, _, ph} | _]), do: %{w: w, h: ph}

  @impl true
  def frame_size(w, h), do: Render.frame_size(w, h)

  @impl true
  def content_offset, do: Render.content_origin(0, 0)

  @impl true
  def frame_part(fw, fh, px, py), do: Render.frame_part(fw, fh, px, py)

  @impl true
  def decorations(title, fw, focused?, _maximized?), do: Render.title_rows(title, fw, focused?)

  @impl true
  def frame_layer(x, y, cw, ch, rows, focused?, content_row), do: Render.frame_layer(x, y, cw, ch, rows, focused?, content_row)

  @impl true
  def background(s), do: Render.background(s.w, s.h, @help)

  @impl true
  def work_area(_s, display), do: display

  @impl true
  def layers(_s, _info), do: {[], []}

  @impl true
  def signature(_s, _info), do: nil

  @impl true
  def click(s, _info, _pos, _button, _double?), do: {:pass, s, []}

  @impl true
  def desktop_click(s, _info, _pos, _double?), do: {s, []}

  @impl true
  def motion(s, _info, _pos), do: s

  @impl true
  def menu(s, _info), do: s
end
