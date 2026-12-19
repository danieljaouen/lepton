defmodule Lepton.MuxTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.{Keys, Screen}
  alias Lepton.Mux.{Config, Layout}

  defp eventually(fun, tries \\ 50) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(100); eventually(fun, tries - 1)
    end
  end

  describe "layout" do
    test "splits and rectangles" do
      tree = {:pane, 0} |> Layout.split(0, :h, 1) |> Layout.split(1, :v, 2)
      rects = Layout.rects(tree, {0, 0, 81, 24})
      assert rects[0] == {0, 0, 40, 24}
      assert {41, 0, 40, _} = rects[1]
      assert {41, _, 40, _} = rects[2]
    end

    test "split -p 25 gives the new pane a quarter" do
      tree = Layout.split({:pane, 0}, 0, :v, 1, 25)
      %{1 => {_, _, _, h}} = Layout.rects(tree, {0, 0, 80, 41})
      assert h == 10
    end

    test "neighbors, tiled layout, swap and remove" do
      tree = Layout.tiled([0, 1, 2, 3])
      area = {0, 0, 80, 24}
      assert Layout.neighbor(tree, area, 0, :right) == 1
      assert Layout.neighbor(tree, area, 0, :down) == 2
      assert Layout.neighbor(tree, area, 0, :left) == 1
      assert Layout.panes(Layout.swap(tree, 0, 3)) == [3, 1, 2, 0]
      assert Layout.panes(Layout.remove(tree, 1)) == [0, 2, 3]
    end

    test "resize moves the shared border" do
      tree = Layout.split({:pane, 0}, 0, :h, 1)
      area = {0, 0, 81, 24}
      grown = Layout.resize(tree, area, 0, :right, 5)
      assert {0, 0, 45, 24} = Layout.rects(grown, area)[0]
      shrunk = Layout.resize(tree, area, 0, :left, 5)
      assert {0, 0, 35, 24} = Layout.rects(shrunk, area)[0]
    end
  end

  describe "screen emulator" do
    test "text, cursor movement and erase" do
      s = Screen.new(5, 20) |> Screen.feed("hello\r\nworld\e[1;1HJ\e[2;3H\e[K")
      assert Screen.row_text(s, 0) == "Jello"
      assert Screen.row_text(s, 1) == "wo"
    end

    test "binary output (cat of a binary file in a pane): shown as U+FFFD, never a crash" do
      # An emoji then invalid bytes: String.next_grapheme/1 raised on it, and the pane took tmux down.
      s = Screen.new(2, 10) |> Screen.feed(<<"⚠", 253, 39, "ok">>)
      assert Screen.row_text(s, 0) == "⚠�'ok"
      # A character cut between two writes waits for its other bytes.
      s = Screen.new(2, 10) |> Screen.feed(<<"a", 0xE2, 0x9C>>) |> Screen.feed(<<0x93, "b">>)
      assert Screen.row_text(s, 0) == "a✓b"
      # Random bytes, in writes of any size: no crash, and what's drawn is UTF-8.
      :rand.seed(:exsss, {1, 2, 3})
      s = Enum.reduce(1..200, Screen.new(24, 80), fn _, s -> Screen.feed(s, :rand.bytes(:rand.uniform(4096))) end)
      assert String.valid?(IO.iodata_to_binary(for y <- 0..23, do: Screen.render_row(s, y)))
    end

    test "SGR attributes and rendering" do
      s = Screen.new(2, 10) |> Screen.feed("\e[1;31mred\e[0m ok")
      assert {"r", "1;31"} = Screen.cell(s, 0, 0)
      assert Screen.cell(s, 4, 0) == {"o", ""}
      assert Screen.render_row(s, 0) =~ "\e[0;1;31mred"
    end

    test "scrolling keeps scrollback; alternate screen restores" do
      s = Screen.new(2, 10) |> Screen.feed("a\r\nb\r\nc")
      assert Screen.row_text(s, 0) == "b"
      assert length(s.scrollback) == 1
      # Kept as text: a few dozen bytes a line, not a structure per column
      # (100,000 lines of history made gigabytes, and every redraw copied them).
      big = Enum.reduce(1..2000, Screen.new(24, 160, history_limit: 100_000), fn i, s -> Screen.feed(s, "line #{i} of the output\r\n") end)
      assert hd(big.scrollback) == "line 1977 of the output"
      assert :erts_debug.size(big.scrollback) * 8 < 200_000
      s = s |> Screen.feed("\e[?1049hFULL") |> Screen.feed("\e[?1049l")
      assert Screen.row_text(s, 1) == "c"
    end

    test "wide input is split across feeds" do
      s = Screen.new(2, 10) |> Screen.feed("\e[3") |> Screen.feed("1mX")
      assert {"X", "31"} = Screen.cell(s, 0, 0)
    end

    # What Claude Code writes: kitty keyboard flags pushed and popped,
    # modifyOtherKeys, queries, and tmux passthrough (it sees TMUX).
    test "private, intermediate and string sequences draw nothing and move nothing" do
      seqs = ["\e[>1u", "\e[<u", "\e[?u", "\e[=1;1u", "\e[>4;2m", "\e[?2026$p", "\eP>|xterm\e\\", "\e_Gi=1;OK\e\\", "\e[1;2\x01"]

      for q <- seqs do
        s = Screen.new(2, 20) |> Screen.feed("ab\e[s" <> q <> "X")
        assert {Screen.text(s) |> String.trim(), s.x, s.sgr, s.pending} == {"abX", 3, "", ""}, inspect(q)
      end

      # Split across writes, a string waits for its end.
      s = Screen.new(2, 20) |> Screen.feed("\eP>|xt") |> Screen.feed("erm\e\\Y")
      assert Screen.text(s) |> String.trim() == "Y"

      # tmux's passthrough: what it wraps takes effect.
      s = Screen.new(2, 20) |> Screen.feed("\ePtmux;\e\e]2;hello\e\e\\\e\\Z")
      assert s.title == "hello" and Screen.text(s) |> String.trim() == "Z"
    end

    # As xterm: a colour change keeps a wrap pending at the last column (the
    # line editor's grey suggestion ends there, then a space to wrap);
    # moving the cursor cancels it.
    test "a wrap pending at the last column survives a colour change, not a cursor move" do
      s = Screen.new(4, 5) |> Screen.feed("abcde\e[0m \r")
      assert {s.x, s.y, Screen.text(s)} == {0, 1, "abcde"}
      s = Screen.new(4, 5) |> Screen.feed("abcde\e[1m\e[38;5;242mX")
      assert {s.x, s.y, Screen.text(s)} == {1, 1, "abcde\nX"}
      s = Screen.new(4, 5) |> Screen.feed("abcde\e[2DX")
      assert {s.x, s.y, Screen.text(s)} == {3, 0, "abXde"}
    end

    test "queries answered as a terminal answers them: attributes, version, cursor, colours" do
      answer = fn bytes -> Screen.new(5, 20) |> Screen.feed(bytes) |> Screen.take_replies() |> elem(0) end
      assert answer.("\e[c") == "\e[?62;22c"
      assert answer.("\e[0c") == "\e[?62;22c"
      assert answer.("\e[>c") == "\e[>1;10;0c"
      assert answer.("\e[>0q") == "\eP>|Lepton\e\\"
      assert answer.("\e[5n") == "\e[0n"
      assert answer.("ab\r\n\e[3C\e[6n") == "\e[2;4R"
      assert answer.("\e[3;5H\e[?6n") == "\e[?3;5R"
      # (colours: in the question's own ending, BEL or ST)
      assert answer.("\e]11;?\a") == "\e]11;rgb:2727/2828/2222\a"
      assert answer.("\e]10;?\e\\") == "\e]10;rgb:f8f8/f8f8/f2f2\e\\"
      assert answer.("\e]4;1;?;196;?\a") == "\e]4;1;rgb:f9f9/2626/7272\a\e]4;196;rgb:ffff/0000/0000\a"
      # (several in a row, in order: as Claude Code asks; the kitty keyboard query has no answer)
      assert answer.("\e]11;?\a\e[c\e[>0q\e[?u") == "\e]11;rgb:2727/2828/2222\a\e[?62;22c\eP>|Lepton\e\\"
      assert answer.("plain text\e[1m") == ""
      s = Screen.new(2, 10, colors: %{fg: "000000", bg: "ffffff", palette: List.duplicate("000000", 16)}) |> Screen.feed("\e]11;?\a")
      assert {"\e]11;rgb:ffff/ffff/ffff\a", %{replies: []}} = Screen.take_replies(s)
    end
  end

  describe "copy mode" do
    # The copy mode state over these lines, the cursor at `cy`.
    defp copy_at(lines, cy), do: %{lines: lines, top: 0, cy: cy, cx: 2, height: 10, width: 40, sel: nil, search: nil}
    defp x(c, action), do: (%{mode: nil} |> Lepton.Mux.CopyMode.x(c, [action])).mode |> elem(1)

    test "} and { go by paragraphs, as vi: to the blank line after or before, past blank lines first from one" do
      lines = ["one", "two", "", "", "three", "four", "", "five"]
      # } from text: the blank line after it, at its start; from that blank line: past the blanks, to the next.
      c = x(copy_at(lines, 0), "next-paragraph")
      assert {c.cy, c.cx} == {2, 0}
      assert x(c, "next-paragraph").cy == 6
      # No blank line left: the last line.
      assert x(copy_at(lines, 7), "next-paragraph").cy == 7
      assert x(copy_at(lines, 6), "next-paragraph").cy == 7
      # { from text: the blank line before; from a blank line: past them, to the one before that paragraph (or the first line).
      assert x(copy_at(lines, 7), "previous-paragraph").cy == 6
      assert x(copy_at(lines, 6), "previous-paragraph").cy == 3
      assert x(copy_at(lines, 3), "previous-paragraph").cy == 0
      # The keys, by default.
      vi = Config.defaults().tables["copy-mode-vi"]
      assert vi["}"].cmd == "send-keys -X next-paragraph" and vi["{"].cmd == "send-keys -X previous-paragraph"
    end

    defp pos(c), do: {c.cy, c.cx}
    defp at(lines, cy, cx), do: %{copy_at(lines, cy) | cx: cx}
    defp xs(c, action, n), do: Enum.reduce(1..n, c, fn _, c -> x(c, action) end)

    test "w, e, b by vi's words (letters/digits/_ or other runs), across lines; W, E, B by blank-separated WORDS" do
      lines = ["foo.bar(baz) qux", "", "  last_one end"]
      c = at(lines, 0, 0)
      # e: foo . bar ( baz ) qux, then over the empty line, last_one, end.
      assert Enum.map(1..8, &pos(xs(c, "next-word-end", &1))) == [{0, 2}, {0, 3}, {0, 6}, {0, 7}, {0, 10}, {0, 11}, {0, 15}, {2, 9}]
      assert pos(xs(c, "next-word-end", 9)) == {2, 13}
      # w: each word's start; the empty line is one.
      assert Enum.map(1..7, &pos(xs(c, "next-word", &1))) == [{0, 3}, {0, 4}, {0, 7}, {0, 8}, {0, 11}, {0, 13}, {1, 0}]
      assert pos(xs(c, "next-word", 8)) == {2, 2}
      # b: back again.
      assert pos(x(at(lines, 2, 2), "previous-word")) == {1, 0}
      assert pos(x(at(lines, 1, 0), "previous-word")) == {0, 13}
      assert pos(x(at(lines, 0, 10), "previous-word")) == {0, 8}
      assert pos(x(at(lines, 0, 8), "previous-word")) == {0, 7}
      # E, W, B: blank-separated.
      assert pos(x(c, "next-space-end")) == {0, 11}
      assert pos(x(c, "next-space")) == {0, 13}
      assert pos(x(at(lines, 0, 15), "previous-space")) == {0, 13}
      assert pos(x(at(lines, 0, 13), "previous-space")) == {0, 0}
    end

    test "f, F, t, T jump on the line, ; and , again; % to the matching bracket; o the other end; C-e and C-y scroll" do
      jump = fn c, action, ch -> (%{mode: nil} |> Lepton.Mux.CopyMode.x(c, [action, ch])).mode |> elem(1) end
      c = at(["a(b, c(d), e) f, g"], 0, 0)
      assert pos(jump.(c, "jump-forward", ",")) == {0, 3}
      assert pos(jump.(c, "jump-to-forward", ",")) == {0, 2}
      c2 = jump.(c, "jump-forward", ",")
      assert pos(x(c2, "jump-again")) == {0, 9}
      assert pos(x(x(c2, "jump-again"), "jump-reverse")) == {0, 3}
      assert pos(jump.(at(["a(b, c(d), e) f, g"], 0, 17), "jump-backward", "(")) == {0, 6}
      assert pos(jump.(at(["a(b, c(d), e) f, g"], 0, 17), "jump-to-backward", "(")) == {0, 7}
      # (no such character: the cursor stays)
      assert pos(jump.(c, "jump-forward", "z")) == {0, 0}

      assert pos(x(c, "next-matching-bracket")) == {0, 12}
      assert pos(x(at(["a(b, c(d), e) f, g"], 0, 12), "next-matching-bracket")) == {0, 1}
      assert pos(x(at(["x {", "  y", "}"], 0, 0), "next-matching-bracket")) == {2, 0}

      sel = %{at(["one two three"], 0, 8) | sel: {:char, {0, 4}}}
      assert %{sel: {:char, {0, 8}}, cx: 4} = x(sel, "other-end")

      lines = Enum.map(1..30, &"line #{&1}")
      c = %{at(lines, 5, 0) | height: 10}
      assert %{top: 1, cy: 5} = x(c, "scroll-down")
      assert %{top: 1, cy: 1} = x(%{c | cy: 0}, "scroll-down")
      assert %{top: 0} = x(c, "scroll-up")
    end

    test "copy mode keys: a count repeats a motion (3w); f takes the next key; D copies to the line's end" do
      alias Lepton.Mux.CopyMode
      cfg = Config.defaults()
      lines = ["one two three four five"]
      st = %{cfg: cfg, mode: {:copy, at(lines, 0, 0)}, message: nil, result: nil}
      press = fn st, key -> CopyMode.key(st, elem(st.mode, 1), key) end
      st = st |> press.("3") |> press.("w")
      assert pos(elem(st.mode, 1)) == {0, 14}
      st = st |> press.("1") |> press.("0") |> press.("b")
      assert pos(elem(st.mode, 1)) == {0, 0}
      # 0 alone: the line's start.
      assert pos(elem(press.(%{st | mode: {:copy, at(lines, 0, 9)}}, "0").mode, 1)) == {0, 0}
      assert vi = cfg.tables["copy-mode-vi"]
      assert vi["e"].cmd == "send-keys -X next-word-end" and vi["E"].cmd == "send-keys -X next-space-end"
      assert vi["f"].cmd =~ "command-prompt -1"

      # Selecting: begin, e twice (to the end of "two"), copy: as vi's visual mode, the
      # character under the cursor is in.
      st = %{st | mode: {:copy, at(lines, 0, 0)}}
      st = Enum.reduce(["SPC", "e", "e", "RET"], st, &press.(&2, &1))
      assert st.mode == :normal
      assert Lepton.Clipboard.get() == "one two"
    end
  end

  describe "status line formats" do
    alias Lepton.Mux.Status

    @vars %{"session_name" => "work", "window_name" => "le", "window_index" => "2", "pane_index" => "0", "host" => "lepton.local", "host_short" => "lepton", "window_flags" => "*", "client_prefix" => "0", "pane_title" => "notes.txt"}

    test ~S"#S #W #I #F #h, #{name}, #{?cond,yes,no}, #{=N:name}, ## and strftime" do
      {text, w, []} = Status.render("[#S] #I:#W#F ##", @vars)
      assert text == "[work] 2:le* #" and w == 14
      assert {"lepton@work", _, []} = Status.render(~S"#{host_short}@#{session_name}", @vars)
      assert {"no prefix", _, []} = Status.render(~S"#{?client_prefix,PREFIX,no prefix}", @vars)
      assert {"PREFIX", _, []} = Status.render(~S"#{?client_prefix,PREFIX,no prefix}", %{@vars | "client_prefix" => "1"})
      assert {"notes", _, []} = Status.render(~S"#{=5:pane_title}", @vars)
      assert {".txt", _, []} = Status.render(~S"#{=-4:pane_title}", @vars)
      {text, _, []} = Status.render("%H:%M 100%%", @vars, %{}, "", Lepton.Time.local())
      assert text =~ ~r/^\d\d:\d\d 100%$/
    end

    test "#[styles]: colour names, colourN, #rrggbb, attributes; default is the status line's" do
      assert Status.sgr("fg=red,bg=colour235,bold") == "\e[31m\e[48;5;235m\e[1m"
      assert Status.sgr("fg=#ff8000 reverse") == "\e[38;2;255;128;0m\e[7m"
      assert Status.sgr("fg=brightblue") == "\e[94m"
      base = Status.sgr("bg=green,fg=black")
      assert Status.sgr("bg=default", base) == "\e[49m\e[42m"
      {text, 4, []} = Status.render("#[fg=red]up#[default]!!", @vars, %{}, base)
      assert text == "\e[31mup\e[0m" <> base <> "!!"
    end

    test "#(command): its output once run (missing until then), and the commands a format has" do
      assert {"", 0, ["uptime -p"]} = Status.render("#(uptime -p)", @vars)
      assert {"up 3 hours | 2", _, []} = Status.render("#(uptime -p) | #I", @vars, %{"uptime -p" => "up 3 hours"})
      # (a command's output can't style the line or be taken for strftime)
      assert {"50%", _, []} = Status.render("#(battery -s)", @vars, %{"battery -s" => "50%\e[31m"}, "", Lepton.Time.local())
      assert Status.commands("#(a) x #(b (c)) #(a)") == ["a", "b (c)"]
    end

    test "widths leave escape sequences out; truncating keeps them" do
      text = "\e[31mhello\e[0m world"
      assert Status.width(text) == 11
      assert Status.truncate(text, 3) == "\e[31mhel\e[0m"
      assert Status.truncate(text, 20) == text
    end

    test "the command, run by lsh as the user: its first line" do
      ctx = %Lepton.Ctx{cwd: tmp_dir("statuscmd"), env: %{"HOME" => tmp_dir("statushome")}, user: "root"}
      assert Status.run("echo one; echo two", ctx) == "one"
      assert Status.run("echo oops >&2", ctx) == ""
    end
  end

  describe "keys" do
    test "decode escape sequences into kbd names" do
      assert {["C-t", "a", "<up>", "M-x", "RET", "DEL"], ""} = Keys.decode(<<20, ?a, 27, ?[, ?A, 27, ?x, 13, 127>>)
      assert {[], <<27>>} = Keys.decode(<<27>>)
      assert Keys.flush(<<27>>) == ["ESC"]
    end

    # Claude Code asks the terminal's background colour (OSC 11) at start:
    # its answer was typed into its prompt, "11;rgb:2727/2828/2222C-S-<unknown>".
    test "a terminal's answer (OSC, DCS, APC) is one {:report, bytes} key, waited for across reads; Lepton's own programs skip it" do
      bel = "\e]11;rgb:2727/2828/2222\a"
      st = "\e]11;rgb:2727/2828/2222\e\\"
      assert {["a", {:report, ^bel}, "b"], ""} = Keys.decode("a" <> bel <> "b")
      assert {[{:report, ^st}, "<up>"], ""} = Keys.decode(st <> "\e[A")
      assert {[{:report, "\eP>|xterm(390)\e\\"}], ""} = Keys.decode("\eP>|xterm(390)\e\\")
      assert {[{:report, "\e_Gi=1;OK\e\\"}], ""} = Keys.decode("\e_Gi=1;OK\e\\")
      assert {[], "\e]11;rgb:27"} = Keys.decode("\e]11;rgb:27")
      assert {[{:report, ^bel}], ""} = Keys.decode("\e]11;rgb:27" <> "27/2828/2222\a")
      assert Keys.encode({:report, bel}) == bel
      # Never ended: dropped, not typed. M-] typed alone is still M-].
      assert Keys.flush("\e]11;rgb:27") == []
      assert {["M-]", "x"], ""} = Keys.decode("\e]x")
      assert Keys.flush("\e]") == ["ESC", "]"]

      {:ok, tty} = Lepton.TTY.start(backend: {Lepton.TTY.Capture, nil})
      Lepton.TTY.set_mode(tty, :raw)
      Lepton.TTY.input(tty, bel <> "q")
      assert Lepton.TTY.read_key(tty, 1000) == "q"
      Lepton.TTY.input(tty, bel <> "q")
      assert Lepton.TTY.read_input(tty, 1000) == {:report, bel}
      assert Lepton.TTY.read_input(tty, 1000) == "q"
    end

    # The rest of Claude Code's start: "C-S-<unknown>" was DA1's answer.
    test "CSI answers (DA1, DA2, DECRQM, kitty keyboard, DSR, window size) are reports; keys and positions stay keys" do
      for answer <- ["\e[?62;22c", "\e[>1;10;0c", "\e[?2026;2$y", "\e[?1u", "\e[0n", "\e[8;24;80t", "\e[?5;10R"] do
        assert {[{:report, ^answer}, "a"], ""} = Keys.decode(answer <> "a")
      end

      assert {["<up>", "C-<right>", "S-<f5>", {:cpr, 5, 10}], ""} = Keys.decode("\e[A\e[1;5C\e[15;2~\e[5;10R")
      assert {[], "\e[?2026;2$"} = Keys.decode("\e[?2026;2$")
      # Through a terminal: Lepton's own programs don't see it; a native one gets it as it came.
      {:ok, tty} = Lepton.TTY.start(backend: {Lepton.TTY.Capture, nil})
      Lepton.TTY.set_mode(tty, :raw)
      Lepton.TTY.input(tty, "\e[?62;22cq")
      assert Lepton.TTY.read_key(tty, 1000) == "q"
      assert Keys.encode({:report, "\e[?62;22c"}) == "\e[?62;22c"
    end

    test "bracketed paste: one key, newlines and all, waited for across reads; a paste that never ends is what came" do
      assert {["a", {:paste, "ls\necho hi\n"}, "b"], ""} = Keys.decode("a\e[200~ls\necho hi\n\e[201~b")
      assert {[], "\e[200~ls\nec"} = Keys.decode("\e[200~ls\nec")
      assert Keys.flush("\e[200~ls\nec") == [{:paste, "ls\nec"}]
      assert Keys.decode(Keys.encode({:paste, "x\e[201~y"})) == {[{:paste, "xy"}], ""}

      # Through a terminal: split in two, it still arrives as one paste.
      me = self()
      {:ok, tty} = Lepton.TTY.start(backend: {Lepton.MuxTest.TestTerm, {me, {24, 80}}}, name: "paste test")
      Lepton.TTY.set_mode(tty, :raw)
      Lepton.TTY.input(tty, "\e[200~one\ntw")
      Process.sleep(100)
      Lepton.TTY.input(tty, "o\n\e[201~")
      assert Lepton.TTY.read_key(tty, 2000) == {:paste, "one\ntwo\n"}
    end

    test "encode/normalize round trip" do
      for k <- ["C-t", "a", "<up>", "RET", "C-<left>", "M-x"], do: assert(Keys.decode(Keys.encode(k)) == {[k], ""})
      assert Keys.normalize("^W") == "C-w"
      assert Keys.normalize("^x") == "C-x"
    end
  end

  describe "tmux.conf" do
    test "tokenizer handles quotes and \; chains" do
      assert Config.commands(~s|split-window -p 25 'vim .' \; swap-pane -D|) == [["split-window", "-p", "25", "vim ."], ["swap-pane", "-D"]]
    end

    @tag :dotfiles
    test "the user's tmux.conf: prefix, bindings, repeat and copy mode" do
      cfg = Config.load(dotfiles_home())
      assert cfg.options["prefix"] == "C-t"
      assert cfg.options["mode-keys"] == "vi"
      assert cfg.options["history-limit"] == "100000"
      p = cfg.tables["prefix"]
      assert p["v"].cmd == "split-window -h"
      assert p["s"].cmd == "split-window -v"
      assert p["h"].cmd == "select-pane -L"
      assert p["C-t"].cmd == "send-prefix"
      assert p["H"] == %{cmd: "resize-pane -L 5", repeat: true}
      assert p["C-l"] == %{cmd: "select-window -t :+", repeat: true}
      # K is bound twice in the user's file; like tmux, the later
      # `bind-key -r K resize-pane -U 5` wins over `bind K confirm-before ...`.
      assert p["K"] == %{cmd: "resize-pane -U 5", repeat: true}
      assert p["C-x"].cmd == "kill-pane"
      assert p["="].cmd == "select-layout tiled"
      assert p["C-w"].cmd =~ "split-window -p 25 'vim .'"
      refute Map.has_key?(p, "C-b")
      vi = cfg.tables["copy-mode-vi"]
      assert vi["v"].cmd == "send-keys -X begin-selection"
      assert vi["y"].cmd == "send-keys -X copy-selection"
      # if-shell "uname | grep -q Linux" sources tmux.linux.conf on Lepton
      assert vi["Y"].cmd =~ "xclip"
      assert cfg.options["@themepack"] == "powerline/default/cyan"
    end
  end

  describe "sessions" do
    # tmux-resurrect and -continuum, built in: a session cut off (by a reboot)
    # comes back with the next tmux command, its windows, layout, folders,
    # what its panes showed and the programs worth running again.
    test "a session a reboot ends comes back: windows, folders, contents, programs" do
      alias Lepton.Mux.{Resurrect, Server}
      home = tmp_dir("resurrect-home")
      File.write!(Path.join(home, ".tmux.conf"), "set -g @resurrect-processes 'sleep'\n")
      cwd = tmp_dir("resurrect-cwd")
      sub = Path.join(cwd, "sub")
      File.mkdir_p!(sub)
      env = %{"HOME" => home, "NO_COLOR" => "1", "PATH" => "/bin"}
      name = "rs#{System.unique_integer([:positive])}"
      {:ok, pid} = DynamicSupervisor.start_child(Lepton.SessionSupervisor, {Server, name: name, ctx: %Lepton.Ctx{cwd: cwd, env: env}, size: {24, 80}})
      assert :ok = Server.exec(pid, ["new-window", "-n", "second"])
      assert :ok = Server.exec(pid, ["split-window", "-h"])
      saved = fn -> Server.save(pid); Resurrect.saved(home) |> Enum.find(&(&1["name"] == name)) end
      shows = fn text -> snap = Server.snapshot(pid); Screen.text(snap.panes[snap.active_pane].screen) =~ text end
      assert eventually(fn -> shows.("❯") end)
      Server.input(pid, "cd sub\r")
      shell = fn -> st = :sys.get_state(pid); Lepton.Proc.lookup(st.panes[st.windows[st.active].active].lepton_pid) end
      assert eventually(fn -> shell.().cwd == sub end)
      Server.input(pid, "echo marker-$((40+2))\r")
      assert eventually(fn -> shows.("\nmarker-42") end)
      Server.input(pid, "sleep 600\r")
      assert eventually(fn -> d = saved.(); d && Enum.any?(Map.values(d["panes"]), &(&1["run"] == "sleep 600")) end)
      d = saved.()
      assert [%{"name" => "lsh", "active" => false}, %{"name" => "second", "active" => true, "layout" => %{"split" => "h"}}] = d["windows"]
      pane = Enum.find(Map.values(d["panes"]), &(&1["run"] == "sleep 600"))
      assert pane["cwd"] == sub and "marker-42" in pane["contents"]

      # cut off (as by a reboot): its panes' programs too
      %{panes: panes} = :sys.get_state(pid)
      Process.exit(pid, :kill)
      for {_, p} <- panes, do: (Lepton.Proc.hangup(p.tty); Process.exit(p.proc, :kill))
      refute Lepton.Mux.find(name)
      sleeping = fn -> Enum.filter(Lepton.Proc.list(), &(&1.cmd == "sleep 600" and Process.alive?(&1.beam))) end
      assert eventually(fn -> sleeping.() == [] end)

      assert {out, 0} = sh("tmux resurrect ls", home: home)
      assert out =~ "#{name}: 2 windows, 3 panes (saved)"
      # tmux, on a terminal: brought back, and attached to
      {:ok, tty} = Lepton.TTY.start(backend: {Lepton.MuxTest.TestTerm, {self(), {24, 80}}}, name: "resurrect test")
      client = spawn(fn -> Lepton.Mux.cli([], %Lepton.Ctx{cwd: cwd, env: env, tty: tty, stdin: tty, stdout: tty, stderr: tty}) end)
      assert eventually(fn -> (p = Lepton.Mux.find(name)) && Server.info(p).attached == 1 end)
      new = Lepton.Mux.find(name)
      snap = Server.snapshot(new)
      assert [%{name: "lsh", active: false}, %{name: "second", active: true}] = snap.windows
      assert map_size(snap.panes) == 2
      shown = snap.panes |> Map.values() |> Enum.map_join("\n", &Screen.text(&1.screen))
      assert shown =~ "marker-42"
      # the program, run again, in the folder its shell was in
      assert eventually(fn -> sleeping.() != [] end)
      [s] = sleeping.()
      assert Lepton.Proc.lookup(s.ppid).cwd == sub
      # running again: not restored twice
      assert {"nothing to restore\n", 0} = sh("tmux resurrect restore", home: home)

      Process.exit(client, :kill)
      # ended on purpose: forgotten
      assert {_, 0} = sh("tmux kill-session -t #{name}", home: home)
      assert eventually(fn -> Resurrect.saved(home) == [] end)
      assert eventually(fn -> sleeping.() == [] end)
    end

    test "resurrect: the programs run again, and @resurrect-processes" do
      alias Lepton.Mux.Resurrect
      keep = Resurrect.processes(nil)
      assert Resurrect.restorable?("le notes.org", keep) and Resurrect.restorable?("/bin/man tmux", keep)
      refute Resurrect.restorable?("rm -rf x", keep) or Resurrect.restorable?(nil, keep)
      assert Resurrect.restorable?("ssh host", Resurrect.processes("'ssh' \"~mix\""))
      assert Resurrect.processes("false") == [] and Resurrect.processes(":all:") == :all
      refute Resurrect.auto?(%Config{options: %{"@continuum-restore" => "off"}})
      assert Resurrect.auto?(Config.defaults())
    end

    test "inside tmux a new session is refused, unless $TMUX is unset or empty (TMUX= tmux)" do
      inside = %{"TMUX" => "/tmp/tmux-0/default,1,x"}
      nested = "sessions should be nested with care"
      {out, _} = sh("tmux new true 2>&1", env: inside)
      assert out =~ nested
      # (Without a terminal these then fail to attach, but not for nesting.)
      {out, _} = sh("TMUX= tmux new true 2>&1", env: inside)
      refute out =~ nested
      {out, _} = sh("unset TMUX; tmux new true 2>&1", env: inside)
      refute out =~ nested
    end

    test "a session runs a shell in a pane and survives detach" do
      ctx = %Lepton.Ctx{cwd: tmp_dir("mux"), env: %{"HOME" => dotfiles_home(), "NO_COLOR" => "1"}}
      {:ok, pid} = DynamicSupervisor.start_child(Lepton.SessionSupervisor, {Lepton.Mux.Server, name: "t#{System.unique_integer([:positive])}", ctx: ctx, size: {24, 80}, command: "echo pane-ok; read"})
      Process.sleep(300)
      snap = Lepton.Mux.Server.snapshot(pid)
      [pane] = Map.values(snap.panes)
      assert Screen.text(pane.screen) =~ "pane-ok"
      assert :ok = Lepton.Mux.Server.exec(pid, ["split-window", "-h"])
      assert map_size(Lepton.Mux.Server.snapshot(pid).panes) == 2
      assert :ok = Lepton.Mux.Server.exec(pid, ["new-window", "-n", "second"])
      assert length(Lepton.Mux.Server.snapshot(pid).windows) == 2
      Lepton.Mux.Server.stop(pid)
    end

    # Every redraw copies the snapshot between processes: with a pane's whole
    # history in it, a long output (find ~) ran the machine out of memory.
    test "the snapshot leaves the scrollback out; copy mode asks for it" do
      ctx = %Lepton.Ctx{cwd: tmp_dir("muxsb"), env: %{"HOME" => dotfiles_home(), "NO_COLOR" => "1"}}
      {:ok, pid} = DynamicSupervisor.start_child(Lepton.SessionSupervisor, {Lepton.Mux.Server, name: "s#{System.unique_integer([:positive])}", ctx: ctx, size: {24, 80}, command: "seq 300; read"})
      pane = fn -> snap = Lepton.Mux.Server.snapshot(pid); {snap.active_pane, snap.panes[snap.active_pane].screen} end
      assert eventually(fn -> {_, scr} = pane.(); Lepton.Screen.text(scr) =~ "300" end)
      {id, scr} = pane.()
      assert scr.scrollback == []
      sb = Lepton.Mux.Server.scrollback(pid, id)
      assert length(sb) > 200 and "1" in sb and Enum.all?(sb, &is_binary/1)
      Lepton.Mux.Server.stop(pid)
    end

    test "kill-pane stops what the pane's shell started too" do
      ctx = %Lepton.Ctx{cwd: tmp_dir("mux"), env: %{"HOME" => dotfiles_home(), "NO_COLOR" => "1"}}
      {:ok, pid} = DynamicSupervisor.start_child(Lepton.SessionSupervisor, {Lepton.Mux.Server, name: "t#{System.unique_integer([:positive])}", ctx: ctx, size: {24, 80}, command: "sleep 601"})
      Process.sleep(300)
      sleeping = fn -> Enum.filter(Lepton.Proc.list(), &(&1.cmd =~ "sleep 601" and &1.tty != nil)) end
      assert [_ | _] = procs = sleeping.()
      assert :ok = Lepton.Mux.Server.exec(pid, ["split-window", "-h"])
      assert :ok = Lepton.Mux.Server.exec(pid, ["select-pane", "-L"])
      assert :ok = Lepton.Mux.Server.exec(pid, ["kill-pane"])
      Process.sleep(200)
      refute Enum.any?(procs, &Process.alive?(&1.beam))
      assert sleeping.() == []
      Lepton.Mux.Server.stop(pid)
    end

    # A client on a terminal of our own (its output comes here) with
    # `mouse on`; le in one of two panes.
    defmodule TestTerm do
      @moduledoc false
      def open({pid, size}, _tty), do: {:ok, {pid, size}}
      def size({_, size}), do: size
      def write({pid, _}, data), do: send(pid, {:client_out, data})
    end

    # What the client's terminal shows: its output so far, through a Screen.
    defp client_screen(acc) do
      receive do
        {:client_out, data} -> client_screen(acc <> data)
      after
        200 -> Lepton.Screen.new(24, 80) |> Lepton.Screen.feed(acc)
      end
    end

    test "le in a pane: that its keys are commands, and which lines run right to left, go on to the terminal" do
      dir = tmp_dir("muxle")
      File.write!(Path.join(dir, "a.txt"), "שלום\n")
      ctx = %Lepton.Ctx{cwd: dir, env: %{"HOME" => dir, "NO_COLOR" => "1"}}
      {:ok, pid} = DynamicSupervisor.start_child(Lepton.SessionSupervisor, {Lepton.Mux.Server, name: "r#{System.unique_integer([:positive])}", ctx: ctx, size: {24, 80}, command: "le a.txt"})
      {:ok, tty} = Lepton.TTY.start(backend: {TestTerm, {self(), {24, 80}}}, name: "mux le test")
      client = spawn(fn -> Lepton.Mux.Client.run(%{ctx | tty: tty, stdout: tty}, pid, Config.defaults()) end)
      assert eventually(fn -> match?([%{screen: %{commands: true}}], Map.values(Lepton.Mux.Server.snapshot(pid).panes)) end)
      Process.sleep(300)
      s = client_screen("")
      assert s.commands
      assert {"ש", sgr} = Lepton.Screen.cell(s, 4, 0)
      assert sgr =~ Lepton.Bidi.tag()
      assert Lepton.Photon.Term.drawn_column(s, 4, 0) == 79

      # ן is i: what is typed next is text.
      Lepton.TTY.input(tty, "ן")
      assert eventually(fn -> match?([%{screen: %{commands: false}}], Map.values(Lepton.Mux.Server.snapshot(pid).panes)) end)
      Process.sleep(300)
      assert_received {:client_out, "\e[?8501l" <> _}
      Process.exit(client, :kill)
      Lepton.Mux.Server.stop(pid)
    end

    test "mouse on: a click on a window's name in the status line selects it; the wheel there cycles" do
      ctx = %Lepton.Ctx{cwd: tmp_dir("muxtabs"), env: %{"HOME" => tmp_dir("tabshome"), "NO_COLOR" => "1"}}
      {:ok, pid} = DynamicSupervisor.start_child(Lepton.SessionSupervisor, {Lepton.Mux.Server, name: "t#{System.unique_integer([:positive])}", ctx: ctx, size: {24, 80}, command: "read"})
      {:ok, tty} = Lepton.TTY.start(backend: {TestTerm, {self(), {24, 80}}}, name: "mux tabs test")
      cfg = %{Config.defaults() | options: Map.put(Config.defaults().options, "mouse", "on")}
      client = spawn(fn -> Lepton.Mux.Client.run(%{ctx | tty: tty, stdout: tty}, pid, cfg) end)
      assert_receive {:client_out, "\e[?1002h\e[?1006h"}, 5000
      active = fn -> Enum.find(Lepton.Mux.Server.snapshot(pid).windows, & &1.active) end

      # prefix c: a new window; prefix , and a name: renamed.
      prefix = Lepton.Keys.encode(Config.defaults().options["prefix"] |> Lepton.Keys.normalize())
      Lepton.TTY.input(tty, prefix <> "c")
      assert eventually(fn -> length(Lepton.Mux.Server.snapshot(pid).windows) == 2 end)
      Lepton.TTY.input(tty, prefix <> ",")
      Process.sleep(100)
      Lepton.TTY.input(tty, "\x15notes\r")
      assert eventually(fn -> active.().name == "notes" end)

      # The status line (the last row) shows both; a click on window 0's name selects it.
      Process.sleep(300)
      status = Lepton.Screen.row_text(client_screen(""), 23)
      assert status =~ "notes*"
      # (a column in characters: the separator before the names takes several bytes)
      {at, _} = :binary.match(status, " 0:")
      col = String.length(binary_part(status, 0, at))
      Lepton.TTY.input(tty, "\e[<0;#{col + 3};24M\e[<0;#{col + 3};24m")
      assert eventually(fn -> active.().index == 0 end)

      # The wheel over it: the next window, and back.
      Lepton.TTY.input(tty, "\e[<65;10;24M")
      assert eventually(fn -> active.().name == "notes" end)
      Lepton.TTY.input(tty, "\e[<64;10;24M")
      assert eventually(fn -> active.().index == 0 end)
      # A click past the names (on the clock) does nothing.
      Lepton.TTY.input(tty, "\e[<0;79;24M\e[<0;79;24m")
      Process.sleep(200)
      assert active.().index == 0

      Process.exit(client, :kill)
      Lepton.Mux.Server.stop(pid)
    end

    test "mouse on: the wheel over a shell scrolls back through its history in copy mode, which ends at the bottom" do
      ctx = %Lepton.Ctx{cwd: tmp_dir("muxwheel"), env: %{"HOME" => tmp_dir("wheelhome"), "NO_COLOR" => "1"}}
      {:ok, pid} = DynamicSupervisor.start_child(Lepton.SessionSupervisor, {Lepton.Mux.Server, name: "w#{System.unique_integer([:positive])}", ctx: ctx, size: {24, 80}, command: "for i in $(seq 1 60); do echo line $i; done; read"})
      {:ok, tty} = Lepton.TTY.start(backend: {TestTerm, {self(), {24, 80}}}, name: "mux wheel test")
      cfg = %{Config.defaults() | options: Map.put(Config.defaults().options, "mouse", "on")}
      client = spawn(fn -> Lepton.Mux.Client.run(%{ctx | tty: tty, stdout: tty}, pid, cfg) end)
      assert_receive {:client_out, "\e[?1002h\e[?1006h"}, 5000
      assert eventually(fn -> Enum.any?(Lepton.Mux.Server.snapshot(pid).panes, fn {_, p} -> Lepton.Screen.row_text(p.screen, 21) =~ "line 60" end) end)
      Process.sleep(300)
      client_screen("")

      # Wheel up over the pane: copy mode, 5 lines back (its position shown top right).
      Lepton.TTY.input(tty, "\e[<64;10;5M")
      Process.sleep(300)
      scr = client_screen("")
      assert Lepton.Screen.row_text(scr, 0) =~ ~r/\[5\/\d+\]/
      assert Lepton.Screen.row_text(scr, 0) =~ "line 34"
      # Up once more, then down twice: back at the bottom, copy mode ends.
      Lepton.TTY.input(tty, "\e[<64;10;5M")
      Process.sleep(200)
      assert Lepton.Screen.row_text(client_screen(""), 0) =~ "[10/"
      Lepton.TTY.input(tty, "\e[<65;10;5M\e[<65;10;5M")
      Process.sleep(300)
      scr = client_screen("")
      refute Lepton.Screen.row_text(scr, 0) =~ ~r/\[\d+\/\d+\]/
      assert Lepton.Screen.row_text(scr, 0) =~ "line 39"

      # A click: copy mode, the cursor where it was; a drag selects, letting go copies and leaves.
      row = Lepton.Screen.row_text(scr, 2)
      assert row =~ ~r/^line \d+/
      Lepton.TTY.input(tty, "\e[<0;1;3M")
      Process.sleep(200)
      assert Lepton.Screen.row_text(client_screen(""), 0) =~ ~r/\[0\/\d+\]/
      Lepton.TTY.input(tty, "\e[<32;3;3M\e[<32;4;3M\e[<0;4;3m")
      assert eventually(fn -> Lepton.Clipboard.get() == "line" end)
      Process.sleep(200)
      refute Lepton.Screen.row_text(client_screen(""), 0) =~ ~r/\[\d+\/\d+\]/

      Process.exit(client, :kill)
      Lepton.Mux.Server.stop(pid)
    end

    test "the status line as ~/.tmux.conf sets it (styles, #(command), window formats), and the battery" do
      supply = tmp_dir("muxbattery")
      File.mkdir_p!(Path.join(supply, "BAT0"))
      for {k, v} <- %{"type" => "Battery", "capacity" => "72", "status" => "Discharging"}, do: File.write!(Path.join([supply, "BAT0", k]), v <> "\n")
      old = Application.get_env(:lepton, :power_supply)
      Application.put_env(:lepton, :power_supply, supply)

      try do
        ctx = %Lepton.Ctx{cwd: tmp_dir("muxstatus"), env: %{"HOME" => tmp_dir("statushome2"), "NO_COLOR" => "1"}, user: "root"}
        # (a short name: "<st123> " fits status-left-length's 10 columns, which cut a longer one)
        {:ok, pid} = DynamicSupervisor.start_child(Lepton.SessionSupervisor, {Lepton.Mux.Server, name: "st#{rem(System.unique_integer([:positive]), 1000)}", ctx: ctx, size: {24, 80}, command: "read"})

        # The themepack look (nothing set): the battery's charge on the right.
        {:ok, tty} = Lepton.TTY.start(backend: {TestTerm, {self(), {24, 80}}}, name: "mux status test")
        client = spawn(fn -> Lepton.Mux.Client.run(%{ctx | tty: tty, stdout: tty}, pid, Config.defaults()) end)
        Process.sleep(500)
        assert Lepton.Screen.row_text(client_screen(""), 23) =~ " 72% "
        Process.exit(client, :kill)

        # The user's formats.
        opts =
          Config.defaults().options
          |> Map.merge(%{
            "mouse" => "on",
            "status-style" => "bg=colour235,fg=colour250",
            "status-left" => "#[fg=red,bold]<#S>#[default] ",
            "status-right" => ~S"#(echo from-a-command) #{battery_percentage} %H:%M",
            "window-status-current-format" => "[#I #W]",
            "window-status-format" => "(#I #W)"
          })

        {:ok, tty} = Lepton.TTY.start(backend: {TestTerm, {self(), {24, 80}}}, name: "mux status test 2")
        client = spawn(fn -> Lepton.Mux.Client.run(%{ctx | tty: tty, stdout: tty}, pid, %{Config.defaults() | options: opts}) end)
        assert_receive {:client_out, "\e[?1002h\e[?1006h"}, 5000
        prefix = Lepton.Keys.encode(Config.defaults().options["prefix"] |> Lepton.Keys.normalize())
        Lepton.TTY.input(tty, prefix <> "c")
        assert eventually(fn -> length(Lepton.Mux.Server.snapshot(pid).windows) == 2 end)
        # (the command runs in the background, then the line is drawn again)
        Process.sleep(1500)
        screen = client_screen("")
        status = Lepton.Screen.row_text(screen, 23)
        assert status =~ ~r/^<st\d+> \(0 read\) \[1 [^\]]+\]/
        assert status =~ ~r/from-a-command 72% \d\d:\d\d$/

        # A click on (0 ...) selects window 0, where the user's format put it.
        {at, _} = :binary.match(status, "(0 ")
        col = String.length(binary_part(status, 0, at))
        Lepton.TTY.input(tty, "\e[<0;#{col + 2};24M\e[<0;#{col + 2};24m")
        assert eventually(fn -> Enum.find(Lepton.Mux.Server.snapshot(pid).windows, & &1.active).index == 0 end)

        Process.exit(client, :kill)
        Lepton.Mux.Server.stop(pid)
      after
        if old, do: Application.put_env(:lepton, :power_supply, old), else: Application.delete_env(:lepton, :power_supply)
      end
    end

    test "mouse on: a click selects the pane under it, and reaches le there, at the pane's cells" do
      dir = tmp_dir("muxmouse")
      File.write!(Path.join(dir, "f.txt"), Enum.map_join(1..30, "\n", &"line #{&1} of text") <> "\n")
      ctx = %Lepton.Ctx{cwd: dir, env: %{"HOME" => dotfiles_home(), "NO_COLOR" => "1"}}
      {:ok, pid} = DynamicSupervisor.start_child(Lepton.SessionSupervisor, {Lepton.Mux.Server, name: "m#{System.unique_integer([:positive])}", ctx: ctx, size: {24, 80}, command: "le f.txt"})
      :ok = Lepton.Mux.Server.exec(pid, ["split-window", "-h", "read"])
      {:ok, tty} = Lepton.TTY.start(backend: {TestTerm, {self(), {24, 80}}}, name: "mux test")
      cfg = %{Config.defaults() | options: Map.put(Config.defaults().options, "mouse", "on")}
      me = self()
      client = spawn(fn -> Lepton.Mux.Client.run(%{ctx | tty: tty, stdout: tty}, pid, cfg); send(me, :client_done) end)
      # The client turns the terminal's mouse reports on.
      assert_receive {:client_out, "\e[?1002h\e[?1006h"}, 5000

      snap = fn -> Lepton.Mux.Server.snapshot(pid) end
      [{le_id, _}] = Enum.filter(snap.().panes, fn {_, p} -> elem(p.rect, 0) == 0 end)
      assert snap.().active_pane != le_id
      assert eventually(fn -> le_pane = snap.().panes[le_id]; le_pane.screen.mouse == :drag and Lepton.Screen.text(le_pane.screen) =~ "line 3 of text" end)
      # (le draws line numbers in 4 columns: "line 3" starts at column 4.)
      click = fn x, y -> Lepton.TTY.input(tty, "\e[<0;#{x + 1};#{y + 1}M\e[<0;#{x + 1};#{y + 1}m") end

      # The first click selects le's pane; it gets that click too: its cursor is there.
      click.(4 + 5, 2)
      assert eventually(fn -> snap.().active_pane == le_id end)
      assert eventually(fn -> s = snap.().panes[le_id].screen; {s.x, s.y} == {9, 2} end)
      click.(4 + 2, 6)
      assert eventually(fn -> s = snap.().panes[le_id].screen; {s.x, s.y} == {6, 6} end)

      # A click in the other pane selects it; `read` didn't ask for the mouse, so it gets nothing.
      {px, _, _, _} = elem(Enum.find(snap.().panes, fn {id, _} -> id != le_id end), 1).rect
      click.(px + 3, 3)
      assert eventually(fn -> snap.().active_pane != le_id end)

      Process.exit(client, :kill)
      Lepton.Mux.Server.stop(pid)
    end

    test "a paste goes to the active pane: bracketed for the shell (its lines wait for Return), as Return for others" do
      ctx = %Lepton.Ctx{cwd: tmp_dir("muxpaste"), env: %{"HOME" => tmp_dir("pastehome"), "NO_COLOR" => "1"}}
      {:ok, pid} = DynamicSupervisor.start_child(Lepton.SessionSupervisor, {Lepton.Mux.Server, name: "p#{System.unique_integer([:positive])}", ctx: ctx, size: {24, 80}})
      {:ok, tty} = Lepton.TTY.start(backend: {TestTerm, {self(), {24, 80}}}, name: "mux paste test")
      me = self()
      client = spawn(fn -> Lepton.Mux.Client.run(%{ctx | tty: tty, stdout: tty}, pid, Config.defaults()); send(me, :client_done) end)
      assert_receive {:client_out, "\e[?2004h"}, 5000

      pane = fn -> snap = Lepton.Mux.Server.snapshot(pid); snap.panes[snap.active_pane].screen end
      assert eventually(fn -> pane.().bracketed_paste end)
      Lepton.TTY.input(tty, Lepton.Keys.encode({:paste, "echo one-$((0+1))\necho two-$((1+1))\n"}))
      assert eventually(fn -> Lepton.Screen.text(pane.()) =~ "echo two-$((1+1))" end)
      Process.sleep(300)
      refute Lepton.Screen.text(pane.()) =~ "one-1"
      Lepton.TTY.input(tty, "\r")
      assert eventually(fn -> Lepton.Screen.text(pane.()) =~ ~r/\none-1\n+two-2\n/ end)

      # `cat` didn't ask: the lines come as Return, each one read as it ends.
      Lepton.TTY.input(tty, "cat\r")
      assert eventually(fn -> not pane.().bracketed_paste end)
      Lepton.TTY.input(tty, Lepton.Keys.encode({:paste, "alpha\nbeta\n"}))
      # (each line twice: as typed, and as cat writes it back)
      count = fn word -> length(Regex.scan(~r/^#{word}$/m, Lepton.Screen.text(pane.()))) end
      assert eventually(fn -> count.("alpha") == 2 and count.("beta") == 2 end)

      Process.exit(client, :kill)
      Lepton.Mux.Server.stop(pid)
    end

    @tag :dotfiles
    test "the user's zoom bindings (prefix + / prefix -) work as written" do
      cfg = Config.load(dotfiles_home())
      ctx = %Lepton.Ctx{cwd: tmp_dir("zoom"), env: %{"HOME" => dotfiles_home(), "NO_COLOR" => "1"}}
      {:ok, pid} = DynamicSupervisor.start_child(Lepton.SessionSupervisor, {Lepton.Mux.Server, name: "z#{System.unique_integer([:positive])}", ctx: ctx, size: {24, 80}, command: "read"})
      :ok = Lepton.Mux.Server.exec(pid, ["split-window", "-h", "read"])
      before = Lepton.Mux.Server.snapshot(pid)
      zoomed_pane = before.active_pane

      run = fn key ->
        for cmd <- Config.commands(cfg.tables["prefix"][key].cmd), do: :ok = Lepton.Mux.Server.exec(pid, cmd)
      end

      run.("+")
      snap = Lepton.Mux.Server.snapshot(pid)
      assert Enum.find(snap.windows, & &1.active).name == "tmux-zoom"
      # the pane is now alone in the zoom window, at full width
      assert %{^zoomed_pane => %{rect: {0, 0, 80, _}}} = snap.panes

      run.("-")
      snap = Lepton.Mux.Server.snapshot(pid)
      assert length(snap.windows) == 1
      assert Map.has_key?(snap.panes, zoomed_pane)
      assert map_size(snap.panes) == 2
      Lepton.Mux.Server.stop(pid)
    end
  end
end
