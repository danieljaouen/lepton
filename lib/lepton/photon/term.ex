defmodule Lepton.Photon.Term do
  @moduledoc """
  A terminal window: a Wayland client that runs `lsh` (or a command) on a
  Lepton TTY, interprets its output with `Lepton.Screen` (the
  multiplexer's VT100/xterm emulator) and draws the cells with the
  Terminus bitmap font into a `wl_shm` buffer.

  Only rows that changed are redrawn and damaged. Keys arrive as Linux key
  codes and are turned into terminal input through the US keymap
  (`Lepton.Wayland.Keymap`), with key repeat done here as the protocol
  expects. Text the desktop types (the emoji picker; Korean and Japanese
  composed) comes as text-input v3's commit_string, without a text field
  turned on; what is being composed (the preedit) is drawn at the
  cursor, on a lighter background, the word being converted reversed,
  and the cursor's place is told (set_cursor_rectangle) so the Japanese
  candidates open under it. The
  window resizes in whole cells. Closing the window ends the
  shell; the shell exiting closes the window.

  The mouse reaches a program that asks for it (modes 1000, 1002, 1003;
  SGR reports with 1006), as `le` and the multiplexer do: presses,
  releases, drags, motion and the wheel, at the cell under the pointer.

  Dragging with the left button selects text, and letting go copies it
  to Lepton's clipboard (and so the host's, `Lepton.VDAgent`); a
  double-click selects a word. Ctrl+Shift+C copies the selection again.
  When the program has the mouse, Shift+drag selects, as in xterm.

  Hebrew and Arabic are drawn right to left (`Lepton.Bidi`): the screen
  keeps the text in the order it is read, rows are reordered as they are
  drawn, and the pointer's column is turned back into the screen's, so
  selecting, clicks and the cursor are where the text is.

  Ctrl+= (or Ctrl++) and Ctrl+- make the text bigger and smaller, through
  Terminus's sizes (`Font.sizes/0`), and Ctrl+0 goes back to 16 pixels,
  as in Firefox. The window keeps its size and holds more or fewer
  cells; new windows open at the size last chosen.
  """

  use GenServer, restart: :temporary

  import Bitwise

  alias Lepton.{Bidi, Screen, TTY}
  alias Lepton.Wayland.{Client, Font, Keymap}

  # margin around the text, in pixels
  @pad 4

  # Characters the font lacks that prompts and tools like, drawn as the nearest it has.
  @fallback %{0x276F => ?>, 0x276E => ?<, 0x2714 => 0x221A, 0x2713 => 0x221A, 0x2718 => ?x, 0x2717 => ?x, 0x26A1 => ?!, 0x2026 => ?., 0x23F5 => ?>}

  # Monokai
  @palette ~w(272822 f92672 a6e22e f4bf75 66d9ef ae81ff a1efe4 f8f8f2 75715e f92672 a6e22e f4bf75 66d9ef ae81ff a1efe4 f9f8f5)
  @fg "f8f8f2"
  @bg "272822"
  @default {28, 96}
  @text_size 16
  @repeat_delay 400
  @repeat_rate 33
  # wl_pointer button codes (Linux's BTN_LEFT, BTN_RIGHT, BTN_MIDDLE)
  @buttons %{0x110 => :left, 0x111 => :right, 0x112 => :middle}

  defmodule Backend do
    @moduledoc false
    # TTY backend: output goes to the terminal window.
    def open({term, size}, _tty), do: {:ok, {term, size}}
    def size({_term, size}), do: size
    def write({term, _}, data), do: send(term, {:term_output, data})
  end

  @doc """
  Open a terminal window. Options: `:env` (needs `WAYLAND_DISPLAY` and
  `XDG_RUNTIME_DIR`), `:user`, `:cwd`, `:command` (default: an
  interactive shell), `:size` (`{rows, cols}`).
  """
  def start(opts), do: GenServer.start(__MODULE__, opts)

  @impl true
  def init(opts) do
    Lepton.Sys.limit_memory(1024)
    env = Keyword.fetch!(opts, :env)

    case Client.connect(Lepton.Wayland.Conn.socket_path(env)) do
      {:ok, c} -> {:ok, setup(c, opts)}
      {:error, reason} -> {:stop, {:connect, reason}}
    end
  end

  defp setup(c, opts) do
    env = opts[:env]
    {c, globals} = Client.registry(c)
    {c, compositor} = Client.bind(c, "wl_compositor", 4)
    # lepton_shm where Photon offers it: pools by path, no descriptors to leak.
    {c, shm} = if Map.has_key?(globals, "lepton_shm"), do: Client.bind(c, "lepton_shm", 1), else: Client.bind(c, "wl_shm", 1)
    {c, wm} = Client.bind(c, "xdg_wm_base", 1)
    {c, seat} = if Map.has_key?(globals, "wl_seat"), do: Client.bind(c, "wl_seat", 5), else: {c, nil}
    # text-input v3: text from the desktop (emoji), typed as it comes.
    {c, text_input} =
      if seat && Map.has_key?(globals, "zwp_text_input_manager_v3") do
        {c, tim} = Client.bind(c, "zwp_text_input_manager_v3", 1)
        Client.create(c, tim, :get_text_input, "zwp_text_input_v3", [:new, seat])
      else
        {c, nil}
      end

    {c, surface} = Client.create(c, compositor, :create_surface, "wl_surface")
    {c, xdg} = Client.create(c, wm, :get_xdg_surface, "xdg_surface", [:new, surface])
    {c, top} = Client.create(c, xdg, :get_toplevel, "xdg_toplevel")
    title = opts[:title] || "#{opts[:user] || "root"}@#{Lepton.Sys.hostname()}"
    c = c |> Client.request(top, :set_title, [title]) |> Client.request(top, :set_app_id, [opts[:app_id] || "lepton.term"])
    c = Client.request(c, surface, :commit, [])

    size = opts[:text_size] || text_size()
    {cw, ch} = Font.cell(size)
    # A window as big as the default one at 16 pixels, in cells of this size.
    {rows, cols} = opts[:size] || fit_cells(cell_area(@default, Font.cell(@text_size)), {cw, ch})
    {:ok, tty} = TTY.start(backend: {Backend, {self(), {rows, cols}}}, name: "photon term", term: "xterm-256color")

    %{
      c: c,
      env: env,
      opts: opts,
      ids: %{compositor: compositor, shm: shm, wm: wm, seat: seat, surface: surface, xdg: xdg, top: top, keyboard: nil, pointer: nil, text_input: text_input},
      title: title,
      tty: tty,
      shell: nil,
      screen: Screen.new(rows, cols, history_limit: 0),
      rows: rows,
      cols: cols,
      text_size: size,
      cw: cw,
      ch: ch,
      # the window's size in pixels, as last configured
      px: nil,
      # the pointer: where it is (pixels), the buttons held, the cell last reported
      pointer: {0, 0},
      held: [],
      mouse_cell: nil,
      # the selection: %{from: {col, row}, to: {col, row}, active: dragging?}; the last press, for a double-click
      sel: nil,
      last_press: nil,
      pending_size: nil,
      buffer: nil,
      busy: false,
      waiting_frame: false,
      drawn: %{},
      mods: 0,
      group: 0,
      # a layout's dead key waiting for its letter (Greek's ΄: "<dead_acute>" → "e"; Lepton.Accents)
      dead: nil,
      repeat: nil,
      dir: env["XDG_RUNTIME_DIR"] || System.tmp_dir!(),
      # what Korean or Japanese input is composing: {text, from, to} (bytes; from..to converting)
      preedit: nil,
      # whether the compositor was told the keys are commands (no composing)
      commands: false,
      # the cursor's rectangle last told to the compositor
      ime_rect: nil,
      cache: %{}
    }
  end

  # -- events ------------------------------------------------------------------------------

  @impl true
  def handle_info({:wl_data, sock, data, fds}, %{c: %{sock: sock}} = st) do
    {events, c} = Client.handle_data(st.c, data, fds)
    st = Enum.reduce(events, %{st | c: c}, &event/2)
    {:noreply, maybe_draw(st)}
  end

  def handle_info({:wl_closed, _}, st), do: {:stop, :normal, st}

  def handle_info({:term_output, data}, st) do
    # (what the program asked the terminal, answered: TTY input, as typed keys)
    {replies, screen} = st.screen |> Screen.feed(data) |> Screen.take_replies()
    if replies != "", do: TTY.input(st.tty, replies)
    {:noreply, maybe_draw(%{st | screen: screen})}
  end

  def handle_info({:DOWN, _, :process, pid, _}, %{shell: {_, pid}} = st), do: {:stop, :normal, st}

  def handle_info({:repeat, code}, %{repeat: {code, _}} = st) do
    st = type_key(st, code)
    {:noreply, %{st | repeat: {code, Process.send_after(self(), {:repeat, code}, @repeat_rate)}}}
  end

  def handle_info(_msg, st), do: {:noreply, st}

  @impl true
  def terminate(_reason, st) do
    # Closing the window hangs up its terminal: what runs in it (top) stops too.
    Lepton.Proc.hangup(st.tty)
    if st.shell, do: Process.exit(elem(st.shell, 1), :kill)
    Client.close(st.c)
    :ok
  end

  defp event({_, "xdg_toplevel", :configure, [w, h, _states]}, st) do
    if w > 0 and h > 0, do: %{st | pending_size: fit_cells({w, h}, {st.cw, st.ch}), px: {w, h}}, else: %{st | pending_size: nil}
  end

  defp event({_, "xdg_toplevel", :close, []}, st) do
    send(self(), {:wl_closed, st.c.sock})
    st
  end

  defp event({_, "xdg_surface", :configure, [serial]}, st) do
    st = %{st | c: Client.request(st.c, st.ids.xdg, :ack_configure, [serial])}
    st = if st.pending_size && st.pending_size != {st.rows, st.cols}, do: resize(st, st.pending_size), else: st
    st = %{st | pending_size: nil}
    if st.shell == nil, do: start_shell(st), else: st
  end

  defp event({_, "wl_seat", :capabilities, [caps]}, st) do
    st = if band(caps, 2) != 0 and st.ids.keyboard == nil, do: create_input(st, :get_keyboard, "wl_keyboard", :keyboard), else: st
    if band(caps, 1) != 0 and st.ids.pointer == nil, do: create_input(st, :get_pointer, "wl_pointer", :pointer), else: st
  end

  defp event({_, "wl_keyboard", :modifiers, [_serial, depressed, latched, locked, group]}, st), do: %{st | mods: depressed ||| latched ||| locked, group: group}

  defp event({_, "wl_keyboard", :key, [_serial, _time, code, 1]}, st) do
    st = cancel_repeat(st)
    st = type_key(st, code)
    if Keymap.modifier(code) == nil and code != Keymap.capslock() and Keymap.dead_key(code, st.mods, st.group) == nil, do: %{st | repeat: {code, Process.send_after(self(), {:repeat, code}, @repeat_delay)}}, else: st
  end

  defp event({_, "wl_keyboard", :key, [_serial, _time, code, 0]}, st) do
    if match?({^code, _}, st.repeat), do: cancel_repeat(st), else: st
  end

  defp event({_, "wl_keyboard", :leave, _}, st), do: cancel_repeat(st)

  defp event({_, "wl_pointer", :enter, [_serial, _surface, x, y]}, st), do: %{st | pointer: {x, y}}
  defp event({_, "wl_pointer", :leave, _}, st), do: %{st | held: []}

  defp event({_, "wl_pointer", :motion, [_time, x, y]}, %{sel: %{active: true} = sel} = st) do
    st = %{st | pointer: {x, y}}
    %{st | sel: %{sel | to: pointer_cell(st)}}
  end

  defp event({_, "wl_pointer", :motion, [_time, x, y]}, st) do
    st = %{st | pointer: {x, y}}

    case {st.screen.mouse, st.held} do
      {mode, [button | _]} when mode in [:drag, :any] -> report(st, :drag, button, true)
      {:any, []} -> report(st, :move, :none, true)
      _ -> st
    end
  end

  # The left button selects, unless the program has the mouse (then Shift+drag does).
  defp event({_, "wl_pointer", :button, [_serial, _time, 0x110, 1]}, st) when st.screen.mouse == nil or band(st.mods, 1) == 1 do
    cell = pointer_cell(st)
    now = System.monotonic_time(:millisecond)

    case st.last_press do
      {t, ^cell} when now - t < 400 ->
        st = %{st | last_press: nil, sel: word_at(st, cell)}
        copy_selection(st)
        st

      _ ->
        %{st | last_press: {now, cell}, sel: %{from: cell, to: cell, active: true}}
    end
  end

  defp event({_, "wl_pointer", :button, [_serial, _time, 0x110, 0]}, %{sel: %{active: true} = sel} = st) do
    if sel.from == sel.to do
      %{st | sel: nil}
    else
      st = %{st | sel: %{sel | active: false}}
      copy_selection(st)
      st
    end
  end

  defp event({_, "wl_pointer", :button, [_serial, _time, code, state]}, st) do
    case Map.fetch(@buttons, code) do
      {:ok, button} when state == 1 -> report(%{st | held: [button | st.held -- [button]]}, :press, button, false)
      {:ok, button} -> report(%{st | held: st.held -- [button]}, :release, button, false)
      :error -> st
    end
  end

  # Vertical only: down is positive.
  defp event({_, "wl_pointer", :axis, [_time, 0, value]}, st) when value != 0,
    do: report(st, :press, if(value > 0, do: :wheel_down, else: :wheel_up), false)

  defp event({_, "zwp_text_input_v3", :commit_string, [text]}, st) when is_binary(text) do
    TTY.input(st.tty, text)
    st
  end

  defp event({_, "zwp_text_input_v3", :preedit_string, [text, from, to]}, st),
    do: %{st | preedit: if(text in [nil, ""], do: nil, else: {text, from, to})}

  defp event({_, "wl_callback", :done, _}, st), do: %{st | waiting_frame: false}
  defp event({id, "wl_buffer", :release, _}, %{buffer: %{id: id}} = st), do: %{st | busy: false}
  defp event(_event, st), do: st

  defp create_input(st, req, iface, key) do
    {c, id} = Client.create(st.c, st.ids.seat, req, iface)
    %{st | c: c, ids: Map.put(st.ids, key, id)}
  end

  defp cancel_repeat(%{repeat: {_, ref}} = st) do
    Process.cancel_timer(ref)
    %{st | repeat: nil}
  end

  defp cancel_repeat(st), do: st

  @key_v 47
  @key_c 46
  @key_enter 28
  @key_kp_enter 96
  @key_0 11
  @key_minus 12
  @key_equal 13
  @key_kp_minus 74
  @key_kp_plus 78

  # Text size, as in Firefox: Ctrl+= or Ctrl++ (Shift+=), Ctrl+-, Ctrl+0.
  # Ctrl+Shift+- stays C-_ (undo in Emacs).
  defp type_key(st, code) when band(st.mods, 4) == 4 and (code in [@key_equal, @key_kp_plus] or (code in [@key_minus, @key_kp_minus, @key_0] and band(st.mods, 1) == 0)) do
    sizes = Font.sizes()
    i = Enum.find_index(sizes, &(&1 == st.text_size))

    size =
      cond do
        code in [@key_equal, @key_kp_plus] -> Enum.at(sizes, min(i + 1, length(sizes) - 1))
        code in [@key_minus, @key_kp_minus] -> Enum.at(sizes, max(i - 1, 0))
        true -> @text_size
      end

    zoom(st, size)
  end

  # Ctrl+Shift+C copies the selection (again).
  defp type_key(st, @key_c) when band(st.mods, 5) == 5 do
    copy_selection(st)
    st
  end

  # Ctrl+Shift+V pastes the clipboard (what Firefox copied too). A program
  # that asked for bracketed paste (2004: the shell does) gets it marked, its
  # newlines as text; others get them as Return, as a terminal types them.
  defp type_key(st, @key_v) when band(st.mods, 5) == 5 do
    text = Lepton.Clipboard.get()
    TTY.input(st.tty, if(st.screen.bracketed_paste, do: Lepton.Keys.encode({:paste, text}), else: String.replace(text, "\n", "\r")))
    st
  end

  # Shift+Enter: ESC RET, as Alt+Enter (Option+Enter on a Mac) sends it, the
  # usual "new line, don't run it": the shell and Claude Code take it so
  # (Return alone can't say Shift).
  defp type_key(st, code) when code in [@key_enter, @key_kp_enter] and band(st.mods, 13) == 1 do
    TTY.input(st.tty, "\e\r")
    st
  end

  # The Arabic layout's lam alef keys type the two letters, not the ligature.
  @lam_alef %{"\uFEFB" => "\u0644\u0627", "\uFEF7" => "\u0644\u0623", "\uFEF9" => "\u0644\u0625", "\uFEF5" => "\u0644\u0622"}

  defp type_key(st, code) do
    {dead, keys} = typed(st.dead, code, st.mods, st.group, st.screen.commands)
    st = %{st | dead: dead}

    for key <- keys do
      key =
        cond do
          not st.screen.commands -> Map.get(@lam_alef, key, key)
          # (a command, for `le`: the key it is, and Shift where the layout doesn't show it)
          band(st.mods, 13) == 1 -> Lepton.Editor.Langmap.shifted(Lepton.Keyboard.group_layout(st.group), code) || key
          true -> key
        end

      TTY.input(st.tty, Lepton.Keys.encode(key))
    end

    if keys != [] and Keymap.modifier(code) == nil, do: %{st | sel: nil}, else: st
  end

  @doc false
  # Key `code` in the terminal window, through a layout's dead keys (Greek's
  # ΄ ¨, Lepton.Accents): `{dead, keys}`, what waits and the keys to send.
  # Where the keys are commands (`le` outside insert mode) a dead key types
  # its mark alone (´), which `le` takes as the US key there (Greek's ΄ ¨:
  # ; and :); not the US key itself, which the layout may type elsewhere
  # (Greek's ; is on q).
  def typed(dead, code, mods, group, commands?) do
    dk = Keymap.dead_key(code, mods, group)

    cond do
      dk && commands? -> {nil, [Lepton.Accents.layout_accent(dk)]}
      dk -> Lepton.Accents.feed(dead, dk)
      true ->
        case Keymap.key_name(code, mods, group) do
          nil -> {dead, []}
          key when dead != nil -> Lepton.Accents.feed(dead, key)
          key -> {nil, [key]}
        end
    end
  end

  # -- the shell -----------------------------------------------------------------------------

  defp start_shell(st) do
    {rows, cols} = {st.rows, st.cols}

    env =
      st.env
      |> Map.put("TERM", "xterm-256color")
      |> Map.put("COLUMNS", to_string(cols))
      |> Map.put("LINES", to_string(rows))
      |> Map.put("LEPTON_OUTER_TERM", "xterm-256color")

    tty = st.tty
    user = st.opts[:user] || "root"
    cwd = st.opts[:cwd] || env["HOME"] || "/"
    ctx = %Lepton.Ctx{cwd: cwd, env: env, stdin: tty, stdout: tty, stderr: tty, tty: tty, user: user}
    command = st.opts[:command]

    {_lpid, proc, _ref} =
      Lepton.Proc.spawn(command || "lsh", [tty: tty, user: user, monitor: true], fn pid ->
        ctx = %{ctx | pid: pid}

        if command,
          do: Lepton.Shell.run_string(command, cwd: cwd, env: env, stdin: tty, stdout: tty, stderr: tty, tty: tty, rc: true, user: user),
          else: Lepton.Shell.interactive(ctx)
      end)

    %{st | shell: {nil, proc}}
  end

  # -- the mouse -----------------------------------------------------------------------------

  # A mouse report for the program, if it asked for them; drags and motion
  # only when the pointer reaches another cell.
  defp report(%{screen: %{mouse: nil}} = st, _action, _button, _moved?), do: st

  defp report(st, action, button, moved?) do
    cell = pointer_cell(st)

    if moved? and cell == st.mouse_cell do
      st
    else
      {col, row} = cell
      mods = if(band(st.mods, 4) != 0, do: "C-", else: "") <> if(band(st.mods, 8) != 0, do: "M-", else: "") <> if(band(st.mods, 1) != 0, do: "S-", else: "")
      key = {:mouse, action, button, col, row, mods}
      TTY.input(st.tty, Lepton.Keys.mouse_report(key, st.screen.mouse_sgr))
      %{st | mouse_cell: cell}
    end
  end

  defp clamp(v, n), do: v |> max(0) |> min(n - 1)

  # -- selecting -----------------------------------------------------------------------------

  # The screen's cell under the pointer (in a right-to-left run, not the one at that column).
  defp pointer_cell(st) do
    {x, y} = st.pointer
    {x, y} = {clamp(div(trunc(x) - @pad, st.cw), st.cols), clamp(div(trunc(y) - @pad, st.ch), st.rows)}

    case row_visual(st.screen, y) do
      {_, columns} -> {Enum.at(columns, x), y}
      nil -> {x, y}
    end
  end

  # Row `y` in the order it is drawn, or nil when that is the screen's.
  defp row_visual(%{bidi: false}, _y), do: nil
  defp row_visual(screen, y), do: Bidi.visual(for x <- 0..(screen.cols - 1), do: Screen.cell(screen, x, y))

  @doc "The column the screen's cell {x, y} is drawn in."
  def drawn_column(screen, x, y) do
    case row_visual(screen, y) do
      {_, columns} -> Enum.find_index(columns, &(&1 == x)) || x
      nil -> x
    end
  end

  @doc false
  # Is cell {x, y} in the selection (from and to in either order, by rows, as text runs)?
  def selected?(nil, _x, _y), do: false

  def selected?(%{from: a, to: b}, x, y) do
    {{c1, r1}, {c2, r2}} = ordered(a, b)
    (y > r1 or (y == r1 and x >= c1)) and (y < r2 or (y == r2 and x <= c2))
  end

  defp ordered({c1, r1} = a, {c2, r2} = b), do: if({r1, c1} <= {r2, c2}, do: {a, b}, else: {b, a})

  @doc false
  # The selection's text: each row's cells (a wide character once), its
  # trailing blanks dropped, rows joined by newlines.
  def selection_text(screen, %{from: a, to: b}, cols) do
    {{c1, r1}, {c2, r2}} = ordered(a, b)

    for row <- r1..r2 do
      first = if row == r1, do: c1, else: 0
      last = if row == r2, do: c2, else: cols - 1
      for(x <- first..last//1, {g, _} = Screen.cell(screen, x, row), into: "", do: g) |> String.trim_trailing()
    end
    |> Enum.join("\n")
  end

  defp copy_selection(%{sel: nil}), do: :ok

  defp copy_selection(st) do
    case selection_text(st.screen, st.sel, st.cols) do
      "" -> :ok
      text -> Lepton.Clipboard.put(text)
    end
  end

  # A double-click: the word under the pointer (letters, digits and
  # what paths and URLs have), or the one character.
  defp word_at(st, {x, y}) do
    word? = fn x -> {g, _} = Screen.cell(st.screen, x, y); g != "" and String.match?(g, ~r/^[\p{L}\p{N}_\-.\/~:@%+=]+$/u) end

    if word?.(x) do
      from = Enum.find(x..0//-1, 0, fn i -> i == 0 or not word?.(i - 1) end)
      to = Enum.find(x..(st.cols - 1)//1, st.cols - 1, fn i -> i == st.cols - 1 or not word?.(i + 1) end)
      %{from: {from, y}, to: {to, y}, active: false}
    else
      %{from: {x, y}, to: {x, y}, active: false}
    end
  end

  # -- text size -----------------------------------------------------------------------------

  @doc "The text size new terminal windows open at: the one last chosen (16 at first)."
  def text_size, do: :persistent_term.get({__MODULE__, :text_size}, @text_size)

  defp zoom(%{text_size: size} = st, size), do: st

  defp zoom(st, size) do
    :persistent_term.put({__MODULE__, :text_size}, size)
    {cw, ch} = Font.cell(size)
    area = st.px || cell_area({st.rows, st.cols}, {st.cw, st.ch})
    # Kept, so the next zoom fits the same window, not this one's whole cells.
    st = %{st | text_size: size, cw: cw, ch: ch, cache: %{}, px: area}
    resize(st, fit_cells(area, {cw, ch}))
  end

  # A window's pixels for rows x cols cells, and the cells that fit in a window.
  defp cell_area({rows, cols}, {cw, ch}), do: {cols * cw + 2 * @pad, rows * ch + 2 * @pad}
  defp fit_cells({w, h}, {cw, ch}), do: {max(div(h - 2 * @pad, ch), 2), max(div(w - 2 * @pad, cw), 10)}

  # -- drawing -------------------------------------------------------------------------------

  defp resize(st, {rows, cols}) do
    TTY.set_size(st.tty, {rows, cols})
    %{st | rows: rows, cols: cols, screen: Screen.resize(st.screen, rows, cols), buffer: free_buffer(st), busy: false, drawn: %{}}
  end

  defp free_buffer(%{buffer: nil}), do: nil

  defp free_buffer(%{buffer: b} = st) do
    Client.request(st.c, b.id, :destroy, [])
    Client.request(st.c, b.pool, :destroy, [])
    :file.close(b.file)
    nil
  end

  defp maybe_draw(%{shell: nil} = st), do: st
  defp maybe_draw(%{waiting_frame: true} = st), do: st
  defp maybe_draw(%{busy: true} = st), do: st
  defp maybe_draw(st), do: draw(st)

  defp draw(st) do
    st = ensure_buffer(st)
    %{rows: rows, cols: cols, screen: screen} = st
    # (while composing, the preedit stands where the cursor is)
    cursor = if screen.cursor_visible and st.preedit == nil, do: {screen.x, screen.y}
    over = preedit_cells(st.preedit, {screen.x, screen.y}, cols, rows)

    {changed, drawn, cache} =
      Enum.reduce(0..(rows - 1), {[], st.drawn, st.cache}, fn y, {changed, drawn, cache} ->
        cells = for x <- 0..(cols - 1), do: Map.get(over, {x, y}) || mark(cell(screen, x, y, cursor), st.sel, x, y)

        if drawn[y] == cells do
          {changed, drawn, cache}
        else
          visual = if screen.bidi, do: Bidi.visual(cells)
          {pixels, cache} = render_row(if(visual, do: elem(visual, 0), else: cells), cache, st)
          {[{y, pixels} | changed], Map.put(drawn, y, cells), cache}
        end
      end)

    cache = if map_size(cache) > 4096, do: %{}, else: cache
    st = %{st | drawn: drawn, cache: cache} |> tell_cursor() |> tell_commands()
    if changed == [], do: st, else: present(st, changed)
  end

  # The preedit's cells from the cursor on (wrapping at the edge): on a
  # lighter background, the part being converted reversed.
  @preedit_sgr "48;2;73;72;62"

  @doc false
  def preedit_cells(nil, _at, _cols, _rows), do: %{}

  def preedit_cells({text, from, to}, {x0, y0}, cols, rows) do
    {cells, _, _} =
      Enum.reduce(String.graphemes(text), {%{}, {x0, y0}, 0}, fn g, {cells, {x, y}, byte} ->
        w = max(Lepton.Width.grapheme(g), 1)
        {x, y} = if x + w > cols, do: {0, y + 1}, else: {x, y}
        sgr = if from < to and byte >= from and byte < to, do: "7", else: @preedit_sgr
        cells = if y < rows, do: Map.put(cells, {x, y}, {g, sgr}), else: cells
        cells = if w == 2 and y < rows, do: Map.put(cells, {x + 1, y}, {"", sgr}), else: cells
        {cells, {x + w, y}, byte + byte_size(g)}
      end)

    cells
  end

  # Where the text cursor is, for the input method's candidates (text-input v3).
  defp tell_cursor(%{ids: %{text_input: nil}} = st), do: st

  defp tell_cursor(st) do
    rect = [@pad + drawn_column(st.screen, st.screen.x, st.screen.y) * st.cw, @pad + st.screen.y * st.ch, st.cw, st.ch]

    if rect == st.ime_rect do
      st
    else
      c = st.c |> Client.request(st.ids.text_input, :set_cursor_rectangle, rect) |> Client.request(st.ids.text_input, :commit, [])
      %{st | c: c, ime_rect: rect}
    end
  end

  # `le`'s keys outside insert mode are commands: Korean and Japanese
  # shouldn't compose them. The compositor is told as text-input says it
  # (set_content_type: the hint `latin`; the purpose, a terminal).
  @latin 0x100
  @terminal 13

  defp tell_commands(%{ids: %{text_input: nil}} = st), do: st
  defp tell_commands(%{commands: on, screen: %{commands: on}} = st), do: st

  defp tell_commands(st) do
    on = st.screen.commands
    c = st.c |> Client.request(st.ids.text_input, :set_content_type, [if(on, do: @latin, else: 0), @terminal]) |> Client.request(st.ids.text_input, :commit, [])
    %{st | c: c, commands: on}
  end

  # A selected cell is drawn reversed, as the cursor is.
  defp mark(cell, sel, x, y), do: if(selected?(sel, x, y), do: {elem(cell, 0), elem(cell, 1), :cursor}, else: cell)

  defp cell(screen, x, y, cursor) do
    {g, sgr} = Screen.cell(screen, x, y)
    if cursor == {x, y}, do: {g, sgr, :cursor}, else: {g, sgr}
  end

  defp present(st, changed) do
    b = st.buffer
    %{cw: cw, ch: ch} = st
    width = st.cols * cw
    stride = (width + 2 * @pad) * 4

    writes =
      for {y, px} <- changed, r <- 0..(ch - 1),
          do: {(@pad + y * ch + r) * stride + @pad * 4, binary_part(px, r * width * 4, width * 4)}

    :ok = :file.pwrite(b.file, writes)
    c = Enum.reduce(changed, st.c, fn {y, _}, c -> Client.request(c, st.ids.surface, :damage_buffer, [@pad, @pad + y * ch, width, ch]) end)
    c = Client.request(c, st.ids.surface, :attach, [b.id, 0, 0])
    {c, _cb} = Client.create(c, st.ids.surface, :frame, "wl_callback")
    c = Client.request(c, st.ids.surface, :commit, [])
    maybe_retitle(%{st | c: c, busy: true, waiting_frame: true})
  end

  defp maybe_retitle(%{screen: %{title: t}} = st) when is_binary(t) and t != "" and t != st.title do
    %{st | title: t, c: Client.request(st.c, st.ids.top, :set_title, [t])}
  end

  defp maybe_retitle(st), do: st

  defp ensure_buffer(%{buffer: nil} = st) do
    {w, h} = cell_area({st.rows, st.cols}, {st.cw, st.ch})
    size = w * h * 4
    {c, pool, file} = Client.shm_pool(st.c, st.ids.shm, size, st.dir)
    # The margin is the background colour; the text is drawn inside it.
    :ok = :file.pwrite(file, 0, :binary.copy(hex(@bg), w * h))
    {c, id} = Client.create(c, pool, :create_buffer, "wl_buffer", [:new, 0, w, h, w * 4, 1])
    %{st | c: c, buffer: %{id: id, pool: pool, file: file}, drawn: %{}}
  end

  defp ensure_buffer(st), do: st

  # The pixel rows (the text size's height) for a row of cells.
  @doc false
  def render_row(cells, cache, st) do
    {glyphs, cache} =
      Enum.map_reduce(pair(cells, []), cache, fn cell, cache ->
        case cache do
          %{^cell => rows} ->
            {rows, cache}

          _ ->
            rows = glyph(cell, st.text_size)
            {rows, Map.put(cache, cell, rows)}
        end
      end)

    pixels = for r <- 0..(st.ch - 1), do: Enum.map(glyphs, &elem(&1, r))
    {IO.iodata_to_binary(pixels), cache}
  end

  # A wide character (Lepton.Width) and the continuation cell after it
  # draw as one 16-pixel glyph; a half on its own is a space (or ?).
  defp pair([], acc), do: Enum.reverse(acc)

  defp pair([a, b | rest], acc) when elem(b, 0) == "" do
    if Lepton.Width.grapheme(elem(a, 0)) == 2, do: pair(rest, [{:wide, a} | acc]), else: pair([b | rest], [a | acc])
  end

  defp pair([a | rest], acc) do
    cell =
      cond do
        elem(a, 0) == "" -> put_elem(a, 0, " ")
        Lepton.Width.grapheme(elem(a, 0)) == 2 -> put_elem(a, 0, "?")
        true -> a
      end

    pair(rest, [cell | acc])
  end

  defp glyph({:wide, cell}, size), do: glyph(cell, 2, size)
  defp glyph(cell, size), do: glyph(cell, 1, size)

  defp glyph(cell, cells, size) do
    {g, sgr, cursor?} =
      case cell do
        {g, sgr, :cursor} -> {g, sgr, true}
        {g, sgr} -> {g, sgr, false}
      end

    {fg, bg, bold?} = colors(sgr)
    {fg, bg} = if cursor?, do: {bg, fg}, else: {fg, bg}
    cps = visible(g)
    cp = List.first(cps) || ?\s
    # The glyph must fill the cells (one wider than its one cell is drawn narrower).
    fits? = Font.has?(cp) and (cells == 1 or Font.char_width(cp) == 16)

    # A character and its combining marks (Thai vowels, accents) are drawn over each other.
    g =
      cond do
        fits? -> List.to_string(cps)
        true -> <<Map.get(@fallback, cp, if(cells == 2, do: 0xFF1F, else: ??))::utf8>>
      end

    rows = Font.sized_rows(g, fg, bg, bold?, size, cells)

    List.to_tuple(rows)
  end

  # A grapheme's characters that are drawn: not its invisible ones (which
  # way it runs, whether it joins, its emoji style), and of several emoji
  # joined in one (a family), the first.
  defp visible(g) do
    g
    |> String.to_charlist()
    |> Enum.take_while(&(&1 != 0x200D))
    |> Enum.reject(&(&1 in 0x200B..0x200F or &1 in 0x202A..0x202E or &1 in 0x2060..0x2069 or &1 in 0xFE00..0xFE0F or &1 == 0x061C))
  end

  # -- colours (Monokai) -------------------------------------------------------------------------

  defp hex(h), do: h |> Base.decode16!(case: :lower) |> then(fn <<r, g, b>> -> <<b, g, r, 255>> end)

  @doc false
  def colors(sgr) do
    {fg, bg, bold, rev} =
      sgr
      |> String.split(";", trim: true)
      |> Enum.map(&Integer.parse/1)
      |> Enum.flat_map(fn {n, _} -> [n]; :error -> [] end)
      |> sgr_params({nil, nil, false, false})

    fg = fg || hex(@fg)
    bg = bg || hex(@bg)
    {fg, bg} = if rev, do: {bg, fg}, else: {fg, bg}
    {fg, bg, bold}
  end

  defp sgr_params([], acc), do: acc
  defp sgr_params([0 | rest], _), do: sgr_params(rest, {nil, nil, false, false})
  defp sgr_params([1 | rest], {f, b, _, r}), do: sgr_params(rest, {f, b, true, r})
  defp sgr_params([7 | rest], {f, b, bo, _}), do: sgr_params(rest, {f, b, bo, true})
  defp sgr_params([22 | rest], {f, b, _, r}), do: sgr_params(rest, {f, b, false, r})
  defp sgr_params([27 | rest], {f, b, bo, _}), do: sgr_params(rest, {f, b, bo, false})
  defp sgr_params([n | rest], {_, b, bo, r}) when n in 30..37, do: sgr_params(rest, {indexed(n - 30), b, bo, r})
  defp sgr_params([n | rest], {_, b, bo, r}) when n in 90..97, do: sgr_params(rest, {indexed(n - 90 + 8), b, bo, r})
  defp sgr_params([n | rest], {f, _, bo, r}) when n in 40..47, do: sgr_params(rest, {f, indexed(n - 40), bo, r})
  defp sgr_params([n | rest], {f, _, bo, r}) when n in 100..107, do: sgr_params(rest, {f, indexed(n - 100 + 8), bo, r})
  defp sgr_params([39 | rest], {_, b, bo, r}), do: sgr_params(rest, {nil, b, bo, r})
  defp sgr_params([49 | rest], {f, _, bo, r}), do: sgr_params(rest, {f, nil, bo, r})
  defp sgr_params([38, 5, n | rest], {_, b, bo, r}), do: sgr_params(rest, {indexed(n), b, bo, r})
  defp sgr_params([48, 5, n | rest], {f, _, bo, r}), do: sgr_params(rest, {f, indexed(n), bo, r})
  defp sgr_params([38, 2, rr, g, bb | rest], {_, b, bo, r}), do: sgr_params(rest, {<<bb, g, rr, 255>>, b, bo, r})
  defp sgr_params([48, 2, rr, g, bb | rest], {f, _, bo, r}), do: sgr_params(rest, {f, <<bb, g, rr, 255>>, bo, r})
  defp sgr_params([_ | rest], acc), do: sgr_params(rest, acc)

  @doc false
  def indexed(n) when n in 0..15, do: hex(Enum.at(@palette, n))

  def indexed(n) when n in 16..231 do
    i = n - 16
    level = fn v -> if v == 0, do: 0, else: 55 + v * 40 end
    <<level.(rem(i, 6)), level.(rem(div(i, 6), 6)), level.(div(i, 36)), 255>>
  end

  def indexed(n) when n in 232..255 do
    v = 8 + (n - 232) * 10
    <<v, v, v, 255>>
  end

  def indexed(_), do: hex(@fg)
end
