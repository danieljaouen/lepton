defmodule Lepton.Mux.CopyMode do
  @moduledoc """
  tmux copy mode over a pane's scrollback + screen, driven by the
  `copy-mode-vi` key table (the user sets `mode-keys vi` and binds `v`
  begin-selection, `y` copy-selection, `Y` copy-pipe-and-cancel).

  Motions are vi's: `w`, `b`, `e` by words (letters, digits and `_`, or
  runs of other characters), `W`, `B`, `E` by blank-separated WORDS,
  across lines; `f`, `F`, `t`, `T` to a character on the line (`;` and
  `,` again); `%` to the matching bracket; a count first repeats a
  motion (`3w`).
  """

  alias Lepton.{Clipboard, Screen}
  alias Lepton.Mux.Client

  def enter(st, page_up?, opts \\ []) do
    snap = st.snapshot
    %{rect: {_x, _y, w, h}, screen: scr} = snap.panes[snap.active_pane]
    sb = st.server |> Lepton.Mux.Server.scrollback(snap.active_pane) |> Enum.reverse()
    rows = for y <- 0..(scr.rows - 1), do: Screen.row_text(scr, y)
    lines = sb ++ rows
    top = length(sb)
    c = %{lines: lines, top: top, cy: top + scr.y, cx: scr.x, height: h, width: w, sel: nil, search: nil, count: nil, jump: nil, exit_at_bottom: opts[:exit_at_bottom] == true}
    c = if page_up?, do: move(c, :page_up), else: c
    %{st | mode: {:copy, c}}
  end

  def key(st, c, key) do
    table = st.cfg.tables["copy-mode-vi"] || %{}
    c = Map.merge(%{count: nil, jump: nil}, c)

    cond do
      # A count: 1-9, then digits (0 alone is start-of-line).
      key in ~w(1 2 3 4 5 6 7 8 9) or (key == "0" and c.count != nil) ->
        %{st | mode: {:copy, %{c | count: (c.count || 0) * 10 + String.to_integer(key)}}}

      true ->
        n = min(c.count || 1, 10_000)
        c = %{c | count: nil}

        case table[key] do
          nil ->
            %{st | mode: {:copy, c}}

          %{cmd: cmd} ->
            # (a motion is repeated; anything else runs once)
            times = if Regex.match?(~r/^send(-keys)? -X /, cmd), do: n, else: 1

            Enum.reduce_while(1..times, %{st | mode: {:copy, c}}, fn _, st ->
              st = Client.exec_string(st, cmd)
              if match?({:copy, _}, st.mode), do: {:cont, st}, else: {:halt, st}
            end)
        end
    end
  end

  # Lines the wheel scrolls per step, as tmux.
  @wheel_lines 5

  @doc """
  The wheel in copy mode: the view up (`dir` -1) or down. Entered by the
  wheel (`copy-mode -e`), copy mode ends when scrolled back to the bottom.
  """
  def wheel(st, c, dir) do
    c = Enum.reduce(1..@wheel_lines, c, fn _, c -> scroll(c, dir) end)
    bottom? = c.top >= max(length(c.lines) - c.height, 0)

    if dir > 0 and bottom? and Map.get(c, :exit_at_bottom) == true and c.sel == nil,
      do: %{st | mode: :normal},
      else: %{st | mode: {:copy, c}}
  end

  @doc """
  The left button in copy mode, at (col, row) of the pane: a press puts
  the cursor there; a drag selects from where it was pressed; letting go
  after a drag copies the selection and leaves copy mode.
  """
  def mouse(st, c, :press, col, row) do
    c = at_cell(c, col, row)
    %{st | mode: {:copy, c |> Map.put(:sel, nil) |> Map.put(:drag_from, {c.cy, c.cx})}}
  end

  def mouse(st, c, :drag, col, row) do
    case Map.get(c, :drag_from) do
      nil ->
        %{st | mode: {:copy, c}}

      from ->
        c = at_cell(c, col, row)
        %{st | mode: {:copy, %{c | sel: c.sel || {:char, from}}}}
    end
  end

  def mouse(st, c, :release, _col, _row) do
    c = Map.put(c, :drag_from, nil)

    if c.sel do
      copy(c)
      %{st | mode: :normal}
    else
      %{st | mode: {:copy, c}}
    end
  end

  def mouse(st, c, _action, _col, _row), do: %{st | mode: {:copy, c}}

  defp at_cell(c, col, row) do
    cy = (c.top + row) |> max(0) |> min(length(c.lines) - 1)
    len = String.length(Enum.at(c.lines, cy) || "")
    %{c | cy: cy, cx: col |> min(max(len - 1, 0)) |> max(0)}
  end

  @doc "Handle `send-keys -X ACTION [ARG]` while in copy mode."
  def x(st, c, [action | args]) do
    case action do
      "cancel" -> %{st | mode: :normal}
      "begin-selection" -> %{st | mode: {:copy, %{c | sel: {:char, {c.cy, c.cx}}}}}
      "select-line" -> %{st | mode: {:copy, %{c | sel: {:line, c.cy}}}}
      "clear-selection" -> %{st | mode: {:copy, %{c | sel: nil}}}
      "rectangle-toggle" -> st
      "copy-selection" -> copy(c); %{st | mode: {:copy, %{c | sel: nil}}}
      "copy-selection-and-cancel" -> copy(c); %{st | mode: :normal}
      "copy-pipe" -> pipe(st, c, args); %{st | mode: {:copy, %{c | sel: nil}}}
      "copy-pipe-and-cancel" -> pipe(st, c, args); %{st | mode: :normal}
      "search-forward" -> search(st, %{c | search: {List.first(args) || "", 1}}, 1)
      "search-backward" -> search(st, %{c | search: {List.first(args) || "", -1}}, -1)
      "search-again" -> search(st, c, 1)
      "search-reverse" -> search(st, c, -1)
      j when j in ["jump-forward", "jump-backward", "jump-to-forward", "jump-to-backward"] ->
        case args do
          [<<_::utf8, _::binary>> = ch | _] ->
            jump = {String.to_atom(String.replace(j, "-", "_")), String.first(ch)}
            %{st | mode: {:copy, jump(Map.put(c, :jump, jump), jump)}}

          _ ->
            st
        end

      "jump-again" -> %{st | mode: {:copy, if(c[:jump], do: jump(c, c.jump), else: c)}}
      "jump-reverse" -> %{st | mode: {:copy, if(c[:jump], do: jump(c, reverse(c.jump)), else: c)}}
      "other-end" -> %{st | mode: {:copy, other_end(c)}}
      "copy-end-of-line" -> copy_end_of_line(st, c)
      "copy-end-of-line-and-cancel" -> copy_end_of_line(st, c)
      "scroll-down" -> %{st | mode: {:copy, scroll(c, 1)}}
      "scroll-up" -> %{st | mode: {:copy, scroll(c, -1)}}
      other -> %{st | mode: {:copy, move(c, String.to_atom(String.replace(other, "-", "_")))}}
    end
  end

  def x(st, _c, []), do: st

  defp move(c, action) do
    last = length(c.lines) - 1
    line = Enum.at(c.lines, c.cy) || ""
    len = String.length(line)

    c =
      case action do
        :cursor_left -> %{c | cx: max(c.cx - 1, 0)}
        :cursor_right -> %{c | cx: min(c.cx + 1, max(len - 1, 0))}
        :cursor_up -> %{c | cy: max(c.cy - 1, 0)}
        :cursor_down -> %{c | cy: min(c.cy + 1, last)}
        :start_of_line -> %{c | cx: 0}
        :end_of_line -> %{c | cx: max(len - 1, 0)}
        :back_to_indentation -> %{c | cx: len - String.length(String.trim_leading(line))}
        :history_top -> %{c | cy: 0, cx: 0}
        :history_bottom -> %{c | cy: last}
        :top_line -> %{c | cy: c.top}
        :middle_line -> %{c | cy: min(c.top + div(c.height, 2), last)}
        :bottom_line -> %{c | cy: min(c.top + c.height - 1, last)}
        :halfpage_up -> %{c | cy: max(c.cy - div(c.height, 2), 0), top: max(c.top - div(c.height, 2), 0)}
        :halfpage_down -> %{c | cy: min(c.cy + div(c.height, 2), last), top: c.top + div(c.height, 2)}
        :page_up -> %{c | cy: max(c.cy - c.height, 0), top: max(c.top - c.height, 0)}
        :page_down -> %{c | cy: min(c.cy + c.height, last), top: c.top + c.height}
        :next_word -> next_word(c, &word_class/1)
        :previous_word -> previous_word(c, &word_class/1)
        :next_word_end -> word_end(c, &word_class/1)
        :next_space -> next_word(c, &space_class/1)
        :previous_space -> previous_word(c, &space_class/1)
        :next_space_end -> word_end(c, &space_class/1)
        :next_matching_bracket -> matching_bracket(c)
        :next_paragraph -> paragraph(c, 1)
        :previous_paragraph -> paragraph(c, -1)
        _ -> c
      end

    clamp(c)
  end

  # -- vi's motions --------------------------------------------------------------------------

  # What a character is, for w/b/e: 0 blank, 1 a word's (letters, digits,
  # _), 2 other; for W/B/E: blank or not. A line's end is a blank.
  defp word_class(g) do
    cond do
      g in [nil, "\n"] or String.trim(g) == "" -> 0
      String.match?(g, ~r/^[\p{L}\p{N}_]+$/u) -> 1
      true -> 2
    end
  end

  defp space_class(g), do: if(word_class(g) == 0, do: 0, else: 1)

  # The character at a position: a line's own, "\n" at its end.
  defp char_at(c, {l, i}) do
    gs = graphemes(c, l)
    if i < length(gs), do: Enum.at(gs, i), else: "\n"
  end

  defp graphemes(c, l), do: String.graphemes(Enum.at(c.lines, l) || "")

  defp next_pos(c, {l, i}) do
    cond do
      i < length(graphemes(c, l)) -> {l, i + 1}
      l + 1 < length(c.lines) -> {l + 1, 0}
      true -> nil
    end
  end

  defp prev_pos(c, {l, i}) do
    cond do
      i > 0 -> {l, i - 1}
      l > 0 -> {l - 1, length(graphemes(c, l - 1))}
      true -> nil
    end
  end

  defp empty_line?(c, {l, 0}), do: graphemes(c, l) == []
  defp empty_line?(_c, _), do: false

  defp at(c, nil), do: c
  defp at(c, {l, i}), do: %{c | cy: l, cx: min(i, max(length(graphemes(c, l)) - 1, 0))}

  # w: past this word (its class), then past blanks, to the next word's
  # start (an empty line is a word, as in vi).
  defp next_word(c, class) do
    start = {c.cy, c.cx}
    k = class.(char_at(c, start))
    p = if k == 0, do: start, else: skip(c, start, &next_pos/2, &(class.(char_at(c, &1)) == k))
    p = p && skip(c, p, &next_pos/2, &(class.(char_at(c, &1)) == 0 and not (&1 != start and empty_line?(c, &1))))
    at(c, p || last_pos(c))
  end

  # e: one on, past blanks, then to the last character of that word.
  defp word_end(c, class) do
    with p when p != nil <- next_pos(c, {c.cy, c.cx}),
         p when p != nil <- skip(c, p, &next_pos/2, &(class.(char_at(c, &1)) == 0)) do
      k = class.(char_at(c, p))
      at(c, last_of(c, p, &next_pos/2, k, class))
    else
      _ -> c
    end
  end

  # b: one back, past blanks, then to the first character of that word.
  defp previous_word(c, class) do
    with p when p != nil <- prev_pos(c, {c.cy, c.cx}),
         p when p != nil <- skip(c, p, &prev_pos/2, &(class.(char_at(c, &1)) == 0 and not empty_line?(c, &1))) do
      k = class.(char_at(c, p))
      at(c, last_of(c, p, &prev_pos/2, k, class))
    else
      _ -> c
    end
  end

  # From p, the first position (stepping) where `while?` stops holding; nil past the end.
  defp skip(c, p, step, while?) do
    cond do
      p == nil -> nil
      while?.(p) -> skip(c, step.(c, p), step, while?)
      true -> p
    end
  end

  # From p (of class k), the last position stepping that is still of class k.
  defp last_of(c, p, step, k, class) do
    case step.(c, p) do
      nil -> p
      q -> if class.(char_at(c, q)) == k and k != 0, do: last_of(c, q, step, k, class), else: p
    end
  end

  defp last_pos(c) do
    l = length(c.lines) - 1
    {l, max(length(graphemes(c, l)) - 1, 0)}
  end

  # f, F, t, T: to the character on this line (t and T: next to it).
  defp jump(c, {kind, ch}) do
    gs = graphemes(c, c.cy)
    idx = Enum.with_index(gs)

    found =
      case kind do
        k when k in [:jump_forward, :jump_to_forward] ->
          from = if k == :jump_to_forward, do: c.cx + 2, else: c.cx + 1
          Enum.find_value(idx, fn {g, i} -> if i >= from and g == ch, do: if(k == :jump_to_forward, do: i - 1, else: i) end)

        k ->
          from = if k == :jump_to_backward, do: c.cx - 2, else: c.cx - 1
          idx |> Enum.reverse() |> Enum.find_value(fn {g, i} -> if i <= from and g == ch, do: if(k == :jump_to_backward, do: i + 1, else: i) end)
      end

    if found, do: %{c | cx: found}, else: c
  end

  defp reverse({:jump_forward, ch}), do: {:jump_backward, ch}
  defp reverse({:jump_backward, ch}), do: {:jump_forward, ch}
  defp reverse({:jump_to_forward, ch}), do: {:jump_to_backward, ch}
  defp reverse({:jump_to_backward, ch}), do: {:jump_to_forward, ch}

  @brackets %{"(" => {")", 1}, "[" => {"]", 1}, "{" => {"}", 1}, ")" => {"(", -1}, "]" => {"[", -1}, "}" => {"{", -1}}

  # %: the bracket under the cursor or the next on the line, to its match.
  defp matching_bracket(c) do
    gs = graphemes(c, c.cy)

    case gs |> Enum.with_index() |> Enum.find(fn {g, i} -> i >= c.cx and Map.has_key?(@brackets, g) end) do
      nil ->
        c

      {open, i} ->
        {close, dir} = @brackets[open]
        step = if dir > 0, do: &next_pos/2, else: &prev_pos/2
        at(c, match(c, step.(c, {c.cy, i}), step, open, close, 0) || {c.cy, c.cx})
    end
  end

  defp match(_c, nil, _step, _open, _close, _depth), do: nil

  defp match(c, p, step, open, close, depth) do
    case char_at(c, p) do
      ^close when depth == 0 -> p
      ^close -> match(c, step.(c, p), step, open, close, depth - 1)
      ^open -> match(c, step.(c, p), step, open, close, depth + 1)
      _ -> match(c, step.(c, p), step, open, close, depth)
    end
  end

  # o: the cursor to the selection's other end.
  defp other_end(%{sel: {:char, {l, i}}} = c), do: %{c | sel: {:char, {c.cy, c.cx}}, cy: l, cx: i} |> clamp()
  defp other_end(%{sel: {:line, l}} = c), do: %{c | sel: {:line, c.cy}, cy: l} |> clamp()
  defp other_end(c), do: c

  # D: from the cursor to the line's end, copied; copy mode ends.
  defp copy_end_of_line(st, c) do
    text = (Enum.at(c.lines, c.cy) || "") |> String.slice(c.cx..-1//1) |> String.trim_trailing()
    Clipboard.put(text)
    %{st | mode: :normal}
  end

  # C-e, C-y: the view a line down or up; the cursor stays, kept in view.
  defp scroll(c, dir) do
    max_top = max(length(c.lines) - c.height, 0)
    top = (c.top + dir) |> max(0) |> min(max_top)
    %{c | top: top, cy: c.cy |> max(top) |> min(top + c.height - 1) |> min(length(c.lines) - 1)}
  end

  # } and {, as vi: to the next blank line in that direction (or the first
  # or last line), at its start; from a blank line, past the blank lines
  # first, to the one after the next paragraph.
  defp paragraph(c, dir) do
    blank? = fn y -> String.trim(Enum.at(c.lines, y) || "") == "" end
    last = length(c.lines) - 1
    step = fn y -> y + dir end
    in_range = fn y -> y >= 0 and y <= last end

    y = step.(c.cy)
    y = if blank?.(c.cy), do: Stream.iterate(y, step) |> Enum.find(fn y -> not in_range.(y) or not blank?.(y) end), else: y
    y = Stream.iterate(y, step) |> Enum.find(fn y -> not in_range.(y) or blank?.(y) end)
    %{c | cy: y |> max(0) |> min(last), cx: 0}
  end

  defp clamp(c) do
    last = length(c.lines) - 1
    max_top = max(length(c.lines) - c.height, 0)
    top = c.top |> min(max_top) |> max(0)

    top =
      cond do
        c.cy < top -> c.cy
        c.cy >= top + c.height -> c.cy - c.height + 1
        true -> top
      end

    %{c | top: top, cy: c.cy |> max(0) |> min(last)}
  end

  defp selection_text(%{sel: nil}), do: nil

  defp selection_text(%{sel: {:line, l}} = c) do
    {a, b} = Enum.min_max([l, c.cy])
    c.lines |> Enum.slice(a..b) |> Enum.join("\n")
  end

  defp selection_text(%{sel: {:char, start}} = c) do
    {{l1, c1}, {l2, c2}} = Enum.min_max([start, {c.cy, c.cx}])

    if l1 == l2 do
      String.slice(Enum.at(c.lines, l1), c1..c2)
    else
      first = String.slice(Enum.at(c.lines, l1), c1..-1//1)
      mid = Enum.slice(c.lines, (l1 + 1)..(l2 - 1)//1)
      last = String.slice(Enum.at(c.lines, l2), 0..c2)
      Enum.join([first | mid] ++ [last], "\n")
    end
  end

  defp copy(c) do
    if text = selection_text(c), do: Clipboard.put(text)
  end

  # copy-pipe-and-cancel "xclip -sel clip -i" (tmux.linux.conf) / "pbcopy"
  defp pipe(st, c, args) do
    text = selection_text(c) || ""
    Clipboard.put(text)

    case args do
      [cmd | _] ->
        {:ok, input} = Lepton.Pipe.open()
        IO.binwrite(input, text)
        Lepton.Pipe.close_write(input)
        {:ok, sink} = StringIO.open("")
        Lepton.Shell.run_string(cmd, stdin: input, stdout: sink, stderr: sink, cwd: st.ctx.cwd, env: st.ctx.env, tty: st.tty, user: st.ctx.user)

      [] ->
        :ok
    end
  end

  defp search(st, %{search: nil} = c, _dir), do: %{st | mode: {:copy, c}}

  defp search(st, %{search: {pattern, base}} = c, dir) do
    dir = base * dir

    case Regex.compile(Regex.escape(pattern)) do
      {:ok, re} ->
        order =
          if dir > 0,
            do: Enum.to_list((c.cy + 1)..(length(c.lines) - 1)//1) ++ Enum.to_list(0..c.cy),
            else: Enum.to_list((c.cy - 1)..0//-1) ++ Enum.to_list((length(c.lines) - 1)..c.cy//-1)

        case Enum.find(order, &Regex.match?(re, Enum.at(c.lines, &1))) do
          nil -> %{st | mode: {:copy, c}, message: {"Search failed: #{pattern}", System.monotonic_time(:millisecond) + 1500}}
          l ->
            [{s, _} | _] = Regex.run(re, Enum.at(c.lines, l), return: :index)
            %{st | mode: {:copy, clamp(%{c | cy: l, cx: String.length(binary_part(Enum.at(c.lines, l), 0, s))})}}
        end

      _ ->
        %{st | mode: {:copy, c}}
    end
  end

  # -- drawing ---------------------------------------------------------------------------------

  def render_row(c, _scr, y, w) do
    li = c.top + y
    text = (Enum.at(c.lines, li) || "") |> String.slice(0, w) |> String.pad_trailing(w)
    text = highlight(c, li, text)

    if y == 0 do
      indicator = "[#{max(length(c.lines) - c.height - c.top, 0)}/#{max(length(c.lines) - c.height, 0)}]"
      visible = String.slice(Lepton.Style.strip(text), 0, max(w - String.length(indicator), 0))
      String.pad_trailing(visible, w - String.length(indicator)) <> "\e[48;5;220;38;5;232m" <> indicator <> "\e[0m"
    else
      text
    end
  end

  defp highlight(%{sel: nil}, _li, text), do: text

  defp highlight(c, li, text) do
    range =
      case c.sel do
        {:line, l} ->
          {a, b} = Enum.min_max([l, c.cy])
          if li >= a and li <= b, do: {0, String.length(text)}

        {:char, start} ->
          {{l1, c1}, {l2, c2}} = Enum.min_max([start, {c.cy, c.cx}])

          cond do
            li < l1 or li > l2 -> nil
            l1 == l2 -> {c1, c2 + 1}
            li == l1 -> {c1, String.length(text)}
            li == l2 -> {0, c2 + 1}
            true -> {0, String.length(text)}
          end
      end

    case range do
      nil -> text
      {a, b} ->
        {pre, rest} = String.split_at(text, a)
        {mid, post} = String.split_at(rest, max(b - a, 0))
        pre <> "\e[7m" <> mid <> "\e[27m" <> post
    end
  end

  def cursor(c, x, y), do: {y + c.cy - c.top, x + c.cx}
end
