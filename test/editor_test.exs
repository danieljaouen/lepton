defmodule Lepton.EditorTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Editor
  alias Lepton.Editor.{Buffer, Keymap, Motion}

  # Drive the editor headlessly: feed keys, inspect state.
  defp editor(text, opts \\ []) do
    dir = tmp_dir("ed")
    path = Path.join(dir, opts[:name] || "file.ex")
    File.write!(path, text)
    ctx = %Lepton.Ctx{cwd: dir, env: %{"XDG_STATE_HOME" => opts[:state] || tmp_dir("lestate"), "HOME" => opts[:home] || dotfiles_home()}, tty: nil}
    {Editor.init([path], ctx), path}
  end

  defp keys(st, seq) when is_binary(seq), do: keys(st, Lepton.Keys.parse(seq))
  defp keys(st, list), do: Enum.reduce(list, st, &Editor.handle_key(&2, &1))
  defp text(st), do: Buffer.text(Editor.buf(st))
  defp cursor(st), do: Editor.win(st).cursor

  test "insert and escape" do
    {st, _} = editor("world\n")
    st = keys(st, "i h e l l o SPC ESC")
    assert text(st) == "hello world\n"
    assert st.mode == :normal
    # Alt+Enter (what a terminal window sends for Shift+Enter) breaks the line as Return does.
    st = keys(st, "A M-RET ! ESC")
    assert text(st) == "hello world\n!\n"
  end

  test "insert state: M-t swaps the words around the cursor, as Emacs does" do
    {st, _} = editor("git commit now\n")
    # (i after the 3rd character: in "git", so as at its end)
    st = keys(st, "l l i M-t")
    assert text(st) == "commit git now\n" and cursor(st) == {0, 10}
    st = keys(st, "M-t")
    assert text(st) == "commit now git\n"
    st = keys(st, "ESC")
    assert st.mode == :normal
  end

  # The terminal reports clicks at cells from 0; the line numbers take 4
  # columns here (relative, in the user's editing.el) and the size is 24x80.
  test "the mouse: a click moves the cursor, a drag selects, the wheel scrolls, a click picks the window" do
    {st, _} = editor(Enum.map_join(1..60, "\n", &"line #{&1}\tx 한글 end") <> "\n")
    gutter = Lepton.Editor.Render.gutter(st, Editor.buf(st))
    click = fn st, x, y, action -> Editor.handle_key(st, {:mouse, action, :left, x, y, ""}) end

    # On line 3, at "n" of "line": column 2 of the text.
    st = click.(st, gutter + 2, 2, :press)
    assert cursor(st) == {2, 2}
    # Past the tab (to column 8), the wide characters take two columns each: "글" is at 12 and 13.
    st = click.(st, gutter + 13, 4, :press)
    assert cursor(st) == {4, 10}
    # Left of the text (the line numbers): column 0; past the end: the last character.
    assert cursor(click.(st, 0, 5, :press)) == {5, 0}
    assert cursor(click.(st, 70, 6, :press)) == {6, 14}

    # A drag selects from the press, as v: d deletes "ne 2\tx", up to the pointer.
    st = click.(st, gutter + 2, 1, :press)
    st = click.(st, gutter + 8, 1, :drag)
    assert st.mode == :visual and cursor(st) == {1, 7}
    st = click.(st, gutter + 8, 1, :release)
    st = keys(st, "d")
    assert Buffer.line(Editor.buf(st), 1) == "li 한글 end"
    # A click leaves visual mode; in insert mode it moves the cursor and stays inserting.
    st = keys(click.(st, gutter, 3, :press) |> click.(gutter + 3, 3, :drag), "ESC")
    st = keys(st, "i") |> click.(gutter + 4, 7, :press)
    assert st.mode == :insert and cursor(st) == {7, 4}
    st = keys(st, "ESC")

    # The wheel scrolls the window under the pointer three lines; the cursor stays on screen.
    st = Editor.handle_key(st, {:mouse, :press, :wheel_down, 10, 10, ""})
    assert Editor.win(st).top == 3
    st = Enum.reduce(1..5, st, fn _, st -> Editor.handle_key(st, {:mouse, :press, :wheel_down, 10, 10, ""}) end)
    assert Editor.win(st).top == 18 and elem(cursor(st), 0) == 18
    st = Editor.handle_key(st, {:mouse, :press, :wheel_up, 10, 10, ""})
    assert Editor.win(st).top == 15
    # A click under the scrolled window's top line is that line.
    assert cursor(click.(st, gutter, 0, :press)) == {15, 0}

    # Two windows side by side: a click in the left one selects it, there.
    st = keys(st, "SPC w /")
    right = st.active
    st = click.(st, gutter + 1, 2, :press)
    assert st.active != right and cursor(st) == {17, 1}
    # Its mode line just selects the window; the bottom line (the echo area) does nothing.
    st = click.(st, 60, 22, :press)
    assert st.active == right
    assert click.(st, 5, 23, :press) == st
  end

  test "visual block (C-v): yank and paste as a block, delete, change, I, A (and $A), r, case, o and O" do
    text = "abcdef\nghijkl\nmn\nopqrst\n"
    {st, _} = editor(text)

    # y: columns 0-2 of every line (the short one gives what it has); p puts them back as a block.
    st = keys(st, "C-v l l j j j y")
    assert st.mode == :normal and cursor(st) == {0, 0} and st.register == {:block, ["abc", "ghi", "mn", "opq"]}
    st = keys(st, "$ p")
    assert text(st) == "abcdefabc\nghijklghi\nmn    mn\nopqrstopq\n"
    st = keys(st, "u")
    assert text(st) == text

    # On an empty line (o, Escape) a block's rows become lines of their own,
    # and the empty line stays after them, apart from the lines below.
    st = keys(st, "g g o ESC p")
    assert text(st) == "abcdef\nabc\nghi\nmn\nopq\n\nghijkl\nmn\nopqrst\n"
    st = keys(st, "u u")
    assert text(st) == text

    # As typed: "ayy in the block (the second y starts a yank that o cancels;
    # o still opens the line), then "ap there: the block, then what was below.
    {st2, _} = editor("abcd\nefgh\nijkl\n")
    st2 = keys(st2, "C-v j l \" a y y o ESC \" a p")
    assert text(st2) == "abcd\nab\nef\n\nefgh\nijkl\n"
    # $ first: whole lines' ends; the same.
    {st2, _} = editor("abcd\nefgh\nijkl\n")
    st2 = keys(st2, "C-v j $ y o ESC p")
    assert text(st2) == "abcd\nabcd\nefgh\n\nefgh\nijkl\n"

    # Across a short line the block keeps its width (the column the cursor was going to).
    st = keys(st, "g g 0 l C-v l l j j y")
    assert st.register == {:block, ["bcd", "hij", "n"]}

    # d: the block goes, the rest of each line closes up; u brings it back.
    st = keys(st, "0 l C-v l j d")
    assert text(st) == "adef\ngjkl\nmn\nopqrst\n" and cursor(st) == {0, 1}
    st = keys(st, "u")
    assert text(st) == text

    # I: typed on the first line, put on every line of the block at Escape.
    st = keys(st, "g g 0 C-v j j I # SPC ESC")
    assert text(st) == "# abcdef\n# ghijkl\n# mn\nopqrst\n"
    st = keys(st, "u")
    # A: after the block; a line too short for it is padded.
    st = keys(st, "g g 0 3 l C-v j j A X ESC")
    assert text(st) == "abcdXef\nghijXkl\nmn  X\nopqrst\n"
    st = keys(st, "u")
    # $A: at the end of each line.
    st = keys(st, "g g C-v j j $ A ; ESC")
    assert text(st) == "abcdef;\nghijkl;\nmn;\nopqrst\n"
    st = keys(st, "u")

    # c: the block replaced on every line by what is typed.
    st = keys(st, "g g 0 l C-v j l c Z Z ESC")
    assert text(st) == "aZZdef\ngZZjkl\nmn\nopqrst\n"
    st = keys(st, "u")
    # r: every character of the block.
    st = keys(st, "g g 0 C-v j l r x")
    assert text(st) == "xxcdef\nxxijkl\nmn\nopqrst\n"
    st = keys(st, "u")
    # U: the case of the block.
    st = keys(st, "g g 0 C-v j U")
    assert text(st) == "Abcdef\nGhijkl\nmn\nopqrst\n"
    st = keys(st, "u")

    # o: the opposite corner; O: the other corner on the same line.
    st = keys(st, "g g 0 C-v l l j o")
    assert cursor(st) == {0, 0} and st.visual_start == {1, 2}
    st = keys(st, "O")
    assert cursor(st) == {0, 2} and st.visual_start == {1, 0}
    # The block is drawn; C-v again (or Escape) leaves it.
    {rows, _} = Lepton.Editor.Render.frame(st)
    assert length(rows) == 24
    st = keys(st, "C-v")
    assert st.mode == :normal and text(st) == text
  end

  test "marks: ma sets one, 'a goes to its line, `a to the very place, as motions too; they move with the text" do
    {st, _} = editor("one\n  two three\nfour\nfive\nsix\n")
    # ma on "three", away, then back: ' to the line's first non-blank, ` exactly.
    st = keys(st, "j w w m a G")
    assert cursor(st) == {4, 0}
    st = keys(st, "' a")
    assert cursor(st) == {1, 2}
    st = keys(st, "G ` a")
    assert cursor(st) == {1, 6}
    # '' goes back to the line the jump left from, and again returns (line-wise: its first non-blank).
    st = keys(st, "' '")
    assert elem(cursor(st), 0) == 4
    st = keys(st, "' '")
    assert cursor(st) == {1, 2}

    # A line added above moves the mark with its text.
    st = keys(st, "g g O z e r o ESC G ' a")
    assert cursor(st) == {2, 2} and Lepton.Editor.Buffer.line(Editor.buf(st), 2) == "  two three"

    # As a motion: d'a deletes from here to the mark's line, line-wise.
    st = keys(st, "G d ' a")
    assert text(st) == "zero\none\n"

    # Not set: says so and stays.
    st = keys(st, "g g ' q")
    assert cursor(st) == {0, 0} and st.message =~ "Mark not set: q"

    # :marks lists them.
    st = keys(st, "m b : m a r k s RET")
    assert st.message =~ "b 1:0"
  end

  test "uppercase marks name the file too: 'A from another buffer goes there" do
    {st, path} = editor("alpha\nbeta\ngamma\n")
    other = Path.join(Path.dirname(path), "other.txt")
    File.write!(other, "x\ny\n")
    st = keys(st, "j j m A")
    st = keys(st, ": e SPC") |> keys(String.graphemes(other) |> Enum.map(&if(&1 == " ", do: "SPC", else: &1))) |> keys("RET")
    assert Editor.buf(st).path == other
    st = keys(st, "' A")
    assert Editor.buf(st).path == path and cursor(st) == {2, 0}
  end

  test "registers: \"ay yanks into a, \"ap pastes it; \"A appends, \"_ forgets, \"0 is the last yank; in visual mode too" do
    {st, _} = editor("one\ntwo\nthree\n")
    # "ayy, then a delete into the unnamed register: "ap still pastes a.
    st = keys(st, "\" a y y j \" b y y j d d")
    assert text(st) == "one\ntwo\n" and st.register == {:line, ["three"]}
    st = keys(st, "g g \" a p")
    assert text(st) == "one\none\ntwo\n"
    st = keys(st, "\" b P")
    assert text(st) == "one\ntwo\none\ntwo\n"

    # "A appends to a; a count goes with it.
    st = keys(st, "G \" A y y \" a p")
    assert text(st) == "one\ntwo\none\ntwo\none\ntwo\n"
    st = keys(st, "u \" a 2 p")
    assert text(st) == "one\ntwo\none\ntwo\none\ntwo\none\ntwo\n"
    st = keys(st, "u")

    # "_ deletes without touching the unnamed register; "0 holds the last yank after a delete.
    st = keys(st, "g g y w")
    assert st.register == {:char, "one"}
    st = keys(st, "\" _ d d")
    assert st.register == {:char, "one"}
    st = keys(st, "d d \" 0 P")
    assert Lepton.Editor.Buffer.line(Editor.buf(st), 0) == "oneone"

    # An empty register says so.
    st = keys(st, "\" q p")
    assert st.message =~ "Register q is empty"

    # Visual: "ay yanks the selection into a; "ap over a selection replaces it with a.
    {st, _} = editor("alpha beta\n")
    st = keys(st, "v e \" a y w v e \" a p")
    assert text(st) == "alpha alpha\n"
    st = keys(st, ": r e g RET")
    assert st.message =~ "\"a alpha"

    # "+ is the clipboard.
    Lepton.Clipboard.put("clip")
    st = keys(st, "0 \" + P")
    assert text(st) == "clipalpha alpha\n"
  end

  test "dw on a line's last word stops at its end (not the newline); d} from a line's start is line-wise; v p at a line's end" do
    for {keys_, expected} <- [{"d w", "\ntwo\n\nfour\n"}, {"l d w", "o\ntwo\n\nfour\n"}, {"y w P", "oneone\ntwo\n\nfour\n"}, {"c w x ESC", "x\ntwo\n\nfour\n"}, {"d }", "\nfour\n"}] do
      {st, _} = editor("one\ntwo\n\nfour\n")
      assert text(keys(st, keys_)) == expected, keys_
    end

    {st, _} = editor("ab cd\n")
    st = keys(st, "y w w v $ p")
    assert text(st) == "ab ab \n"
  end

  test "a paste from the terminal (bracketed) goes in as it is: insert, normal and visual modes, prompts; one undo" do
    paste = fn st, text -> Editor.handle_key(st, {:paste, text}) end
    # Insert mode: newlines and indentation as pasted (no auto-indent added).
    {st, _} = editor("def f do\nend\n")
    st = keys(st, "A RET") |> paste.("  a = 1\r\n    b = 2") |> keys("ESC")
    assert text(st) == "def f do\n  a = 1\n    b = 2\nend\n"

    # Normal mode: before the cursor, staying normal; u takes it all back.
    {st, _} = editor("xy\n")
    st = keys(st, "l") |> paste.("1\n2")
    assert text(st) == "x1\n2y\n" and st.mode == :normal
    st = keys(st, "u")
    assert text(st) == "xy\n"

    # Visual: in place of the selection, even at the line's end.
    {st, _} = editor("one two\n")
    st = keys(st, "w v e") |> paste.("2")
    assert text(st) == "one 2\n" and st.mode == :normal

    # A prompt: on its line.
    {st, _} = editor("alpha\nbeta gamma\n")
    st = keys(st, "/") |> paste.("gam\nma")
    assert st.minibuffer.text == "gam ma"
    st = keys(st, "C-u") |> paste.("gamma") |> keys("RET")
    assert cursor(st) == {1, 5}
  end

  test "helm's candidates: C-j and C-k move down and up, as C-n and C-p do; RET opens the one chosen" do
    dir = tmp_dir("helmkeys")
    File.mkdir_p!(Path.join(dir, ".git"))
    for f <- ~w(a.txt b.txt c.txt), do: File.write!(Path.join(dir, f), f <> "\n")
    ctx = %Lepton.Ctx{cwd: dir, env: %{"XDG_STATE_HOME" => tmp_dir("lestate"), "HOME" => dotfiles_home()}, tty: nil}
    st = keys(Editor.init([Path.join(dir, "a.txt")], ctx), ["SPC", "p", "f"])
    assert length(st.minibuffer.candidates) >= 3 and st.minibuffer.selected == 0
    moves = for k <- ~w(C-j C-j C-k C-n C-p C-p C-k), reduce: {st, []} do
      {st, seen} -> (st = keys(st, [k]); {st, seen ++ [st.minibuffer.selected]})
    end

    # (and never above the first)
    assert elem(moves, 1) == [1, 2, 1, 2, 1, 0, 0]
    {st, _} = moves
    chosen = Enum.at(st.minibuffer.candidates, 1)
    st = keys(st, ["C-j", "RET"])
    assert st.minibuffer == nil and text(st) == File.read!(Path.join(dir, to_string(chosen)))
  end

  describe "project replace" do
    # A project of three files with matches (and one without), le on the first.
    defp project do
      dir = tmp_dir("projreplace")
      File.write!(Path.join(dir, "a.ex"), "foo = 1\nfoo + foo\n")
      File.write!(Path.join(dir, "b.ex"), "no match here\nx = foo\n")
      File.mkdir_p!(Path.join(dir, "sub"))
      File.write!(Path.join(dir, "sub/c.txt"), "the foo_id and bar_id\n")
      File.write!(Path.join(dir, "d.txt"), "nothing\n")
      ctx = %Lepton.Ctx{cwd: dir, env: %{"XDG_STATE_HOME" => tmp_dir("lestate"), "HOME" => dotfiles_home()}, tty: nil}
      {Editor.init([Path.join(dir, "a.ex")], ctx), dir}
    end

    defp typed(text), do: text |> String.graphemes() |> Enum.map(&if(&1 == " ", do: "SPC", else: &1))

    test "SPC p R: each match asks (y, n, then ! for the rest), across files; unsaved until :wa" do
      {st, dir} = project()
      st = keys(st, ["SPC", "p", "R"] ++ typed("foo") ++ ["RET"] ++ typed("baz") ++ ["RET"])
      assert st.query.at == {0, 0, 3} and st.message =~ "Replace with \"baz\"?"
      st = keys(st, "y n")
      assert text(st) == "baz = 1\nfoo + foo\n" and st.query.at == {1, 6, 9}
      st = keys(st, "y")
      # On to b.ex (no match in its first line), then the rest at once.
      assert Editor.buf(st).name == "b.ex" and st.query.at == {1, 4, 7}
      st = keys(st, "!")
      assert st.query == nil and st.message =~ "Replaced 4 occurrences in 3 files" and st.message =~ ":wa"
      assert File.read!(Path.join(dir, "sub/c.txt")) == "the foo_id and bar_id\n"
      st = keys(st, "SPC f S")
      assert st.message =~ "Saved 3 files"
      assert keys(st, "C-x s").message =~ "No changed files"
      assert File.read!(Path.join(dir, "a.ex")) == "baz = 1\nfoo + baz\n"
      assert File.read!(Path.join(dir, "b.ex")) == "no match here\nx = baz\n"
      assert File.read!(Path.join(dir, "sub/c.txt")) == "the baz_id and bar_id\n"
      assert File.read!(Path.join(dir, "d.txt")) == "nothing\n"
      _ = st
    end

    test "in a git repository: what git ignores is left alone (subdirectories' .gitignore too); dotfiles it tracks are in" do
      dir = tmp_dir("projgit")
      Lepton.Git.Repo.init(dir)
      File.write!(Path.join(dir, ".gitignore"), "node_modules/\n*.log\n")
      files = %{"a.ex" => "foo\n", "node_modules/x.js" => "foo\n", "app.log" => "foo\n", "sub/.gitignore" => "secret.txt\n",
                "sub/secret.txt" => "foo\n", "sub/ok.txt" => "foo\n", ".formatter.exs" => "foo\n"}
      for {f, text} <- files, do: (File.mkdir_p!(Path.dirname(Path.join(dir, f))); File.write!(Path.join(dir, f), text))
      ctx = %Lepton.Ctx{cwd: dir, env: %{"XDG_STATE_HOME" => tmp_dir("lestate"), "HOME" => dotfiles_home()}, tty: nil}
      st = Editor.init([Path.join(dir, "a.ex")], ctx)

      st = keys(st, ["SPC", "p", "R"] ++ typed("foo") ++ ["RET"] ++ typed("bar") ++ ["RET", "!", "SPC", "f", "S"])
      assert st.message =~ "Saved 3 files"
      changed = for {f, _} <- files, File.read!(Path.join(dir, f)) == "bar\n", do: f
      assert Enum.sort(changed) == [".formatter.exs", "a.ex", "sub/ok.txt"]
      assert File.read!(Path.join(dir, "node_modules/x.js")) == "foo\n" and File.read!(Path.join(dir, "sub/secret.txt")) == "foo\n"

      # SPC s R: a directory, all of it (what git ignores too; .git never).
      head = File.read!(Path.join(dir, ".git/HEAD"))
      # (it offers the current file's directory: sub/, where the last replace ended)
      st = keys(st, ["SPC", "s", "R"])
      assert st.minibuffer.text == Path.join(dir, "sub") <> "/"
      st = keys(st, ["C-u"] ++ typed(dir) ++ ["RET"] ++ typed("foo") ++ ["RET"] ++ typed("baz") ++ ["RET", "!", "SPC", "f", "S"])
      assert st.message =~ "Saved 3 files"
      assert File.read!(Path.join(dir, "node_modules/x.js")) == "baz\n" and File.read!(Path.join(dir, "app.log")) == "baz\n"
      assert File.read!(Path.join(dir, ".git/HEAD")) == head

      # A subdirectory: only what is under it; SPC s % with a regexp.
      File.write!(Path.join(dir, "sub/new.txt"), "x1 x2\n")
      File.write!(Path.join(dir, "top.txt"), "x1\n")
      st = keys(st, ["SPC", "s", "%", "C-u"] ++ typed(Path.join(dir, "sub")) ++ ["RET"] ++ typed("x(\\d)") ++ ["RET"] ++ typed("y\\1") ++ ["RET", "!", "SPC", "f", "S"])
      assert File.read!(Path.join(dir, "sub/new.txt")) == "y1 y2\n" and File.read!(Path.join(dir, "top.txt")) == "x1\n"

      # Not a directory: says so.
      st = keys(st, ["SPC", "s", "R", "C-u"] ++ typed("/no/such/dir") ++ ["RET"])
      assert st.message =~ "Not a directory"
    end

    test "! replaces the rest of a buffer in one pass, one undo step: thousands of matches, all undone by u" do
      dir = tmp_dir("bigreplace")
      big = Enum.map_join(1..5000, "", fn i -> "foo #{i} foo\nbar #{i}\n" end)
      File.write!(Path.join(dir, "big.ex"), big)
      ctx = %Lepton.Ctx{cwd: dir, env: %{"XDG_STATE_HOME" => tmp_dir("lestate"), "HOME" => dotfiles_home()}, tty: nil}
      st = Editor.init([Path.join(dir, "big.ex")], ctx)

      # The first one asked, the second skipped (n): the cursor partway along line 1; ^ only matches at a line's start.
      st = keys(st, ["SPC", "s", "%", "C-u"] ++ typed(dir) ++ ["RET"] ++ typed("^foo|foo$") ++ ["RET"] ++ typed("X") ++ ["RET", "y", "n", "!"])
      assert st.message =~ "Replaced 9999 occurrences in 1 file"
      assert String.starts_with?(text(st), "X 1 foo\nbar 1\nX 2 X\nbar 2\n")
      assert text(st) =~ "X 5000 X\nbar 5000\n"
      # Every one back, in a few u's (not 200 at most of 9,999).
      st = Enum.reduce(1..5, st, fn _, st -> keys(st, "u") end)
      assert text(st) == big
    end

    test ". replaces this one and stops; q stops; SPC p % takes a regexp and \\1" do
      {st, _dir} = project()
      st = keys(st, ["SPC", "p", "R"] ++ typed("foo") ++ ["RET", "x", "RET", "."])
      assert st.query == nil and text(st) == "x = 1\nfoo + foo\n" and st.message =~ "Replaced 1 occurrence in 1 file"
      st = keys(st, ["SPC", "p", "R"] ++ typed("foo") ++ ["RET", "y", "RET", "q"])
      assert st.query == nil and text(st) == "x = 1\nfoo + foo\n"

      st = keys(st, ["SPC", "p", "%"] ++ typed("(\\w+)_id") ++ ["RET"] ++ typed("\\1Id") ++ ["RET", "!"])
      assert Editor.buf(st).name == "c.txt" and text(st) == "the fooId and barId\n"

      # Nothing to replace: says so.
      st = keys(st, ["SPC", "p", "R"] ++ typed("zzz") ++ ["RET", "a", "RET"])
      assert st.query == nil and st.message =~ "No match"
    end
  end

  test "evil-escape with jk (editing.el)" do
    {st, _} = editor("\n")
    st = keys(st, "i a b c j k")
    assert st.mode == :normal
    assert text(st) == "abc\n"
  end

  test "operators, counts, text objects and undo" do
    {st, _} = editor("one two three\nfour\nfive\n")
    assert text(keys(st, "d w")) == "two three\nfour\nfive\n"
    assert text(keys(st, "2 d d")) == "five\n"
    assert text(keys(st, "w c i w T W O ESC")) == "one TWO three\nfour\nfive\n"
    assert text(keys(st, "d d u")) == "one two three\nfour\nfive\n"
    assert text(keys(st, "y y j p")) == "one two three\nfour\none two three\nfive\n"
    assert text(keys(st, "3 x")) == " two three\nfour\nfive\n"
    assert text(keys(st, "x .")) == "e two three\nfour\nfive\n"
  end

  test "change inside quotes and brackets" do
    {st, _} = editor(~s|call("arg", [1, 2])\n|)
    assert text(keys(st, ~s|f " c i " n e w ESC|)) == ~s|call("new", [1, 2])\n|
    assert text(keys(st, "f [ d i [")) == ~s|call("arg", [])\n|
  end

  test "visual line delete and sort-lines on , q (keybindings.el)" do
    {st, _} = editor("c\nb\na\nz\n")
    assert text(keys(st, "V j d")) == "a\nz\n"
    st2 = keys(st, "V j j , q")
    assert text(st2) == "a\nb\nc\nz\n"
  end

  @tag :dotfiles
  test "; opens the ex prompt and :s substitutes (keybindings.el binds ; to evil-ex)" do
    {st, _} = editor("foo foo\n")
    st = keys(st, "; s / f o o / b a r / g RET")
    assert text(st) == "bar bar\n"
  end

  @tag :dotfiles
  test ", w deletes trailing whitespace (keybindings.el)" do
    {st, _} = editor("a  \nb\t\n")
    assert text(keys(st, ", w")) == "a\nb\n"
  end

  test "saving deletes trailing whitespace (before-save-hook in editing.el)" do
    {st, path} = editor("x   \n")
    _ = keys(st, "SPC f s")
    assert File.read!(path) == "x\n"
  end

  test "align-repeat (editing.el defun)" do
    lines = ["a = 1", "long_name = 2", "b = 33"]
    assert Editor.align_lines(lines, ~r/=/) == ["a         = 1", "long_name = 2", "b         = 33"]
  end

  test "search is case-sensitive (case-fold-search nil)" do
    {st, _} = editor("Foo\nfoo\n")
    st = keys(st, "/ f o o RET n")
    assert cursor(st) == {1, 0}
  end

  test "SPC w / splits and C-l moves to the new window (evil-window-right)" do
    {st, _} = editor("text\n")
    st = keys(st, "SPC w /")
    assert map_size(st.windows) == 2
    right = st.active
    st = keys(st, "C-h")
    refute st.active == right
    st = keys(st, "C-l")
    assert st.active == right
  end

  test "motions" do
    {st, _} = editor("alpha beta.gamma\n")
    b = Editor.buf(st)
    assert Motion.word_forward(b, {0, 0}, :word) == {0, 6}
    assert Motion.word_forward(b, {0, 6}, :word) == {0, 10}
    assert Motion.word_forward(b, {0, 6}, :WORD) == {0, 16} |> then(fn _ -> Motion.word_forward(b, {0, 6}, :WORD) end)
    assert Motion.word_end(b, {0, 0}, :word) == {0, 4}
    assert {{0, 11}, :inclusive} = Motion.apply(b, {0, 0}, {"f", "g"}, 1)
  end

  @tag :dotfiles
  test "user keybindings are loaded from ~/.spacemacs.d/keybindings.el" do
    km = Keymap.build(Lepton.Dotfiles.emacs(dotfiles_home()))
    assert km.normal[[";"]] == :ex
    assert km.normal[["C-h"]] == :window_left
    assert km.normal[["C-j"]] == :window_down
    assert km.normal[[",", "w"]] == :delete_trailing_whitespace
    assert km.visual[[",", "q"]] == :sort_lines
    assert km.visual[[",", "a", "h"]] == :align_repeat
    assert km.insert[["C-h"]] == :backspace
    assert km.insert[["C-w"]] == :delete_backward_word
    assert km.insert[["C-y", ","]] == :tab_command
    refute Map.has_key?(km.insert, ["C-y"])
    assert km.completion[["C-n"]] == :completion_next
    assert km.magit[["Z"]] == :magit_stash
  end

  @tag :dotfiles
  test "editing variables come from editing.el" do
    e = Lepton.Dotfiles.emacs(dotfiles_home())
    assert e.vars["display-fill-column-indicator-column"] == 101
    assert e.vars["fill-column"] == 79
    assert e.vars["evil-escape-key-sequence"] == "jk"
    assert e.vars["display-line-numbers-type"] == "relative"
    assert hd(e.themes) == "monokai"
    assert "git" in e.layers and "tmux" in e.layers
    assert e.aliases["sl"] == "sort-lines"
  end

  test "rendering produces a full frame" do
    {st, _} = editor("defmodule X do\nend\n")
    {rows, cursor} = Lepton.Editor.Render.frame(st)
    assert length(rows) == 24
    assert cursor != nil
    assert Enum.any?(rows, &String.contains?(Lepton.Style.strip(&1), "file.ex"))
  end

  test "keyboard macros: qq records, q stops, @q plays, @@ repeats, counts, qQ appends" do
    {st, _} = editor("one\ntwo\nthree\nfour\nfive\nsix\n")
    # Record: wrap the line in brackets and go down.
    st = keys(st, "q q I [ ESC A ] ESC j q")
    assert st.message == "Recorded @q (7 keys)" and st.macro_rec == nil
    assert text(st) == "[one]\ntwo\nthree\nfour\nfive\nsix\n"
    st = keys(st, "@ q")
    assert text(st) =~ "[two]\nthree"
    st = keys(st, "@ @")
    assert text(st) =~ "[three]\nfour"
    st = keys(st, "2 @ q")
    assert text(st) == "[one]\n[two]\n[three]\n[four]\n[five]\nsix\n"
    assert elem(cursor(st), 0) == 5

    # qW appends to w; q in insert mode is text.
    {st, _} = editor("a\n")
    st = keys(st, "q w A q ESC q")
    assert text(st) == "aq\n"
    st = keys(st, "q W A ! ESC q @ w")
    assert text(st) == "aq!q!\n"

    # A register without a macro, and @@ before any @.
    {st, _} = editor("a\n")
    st = keys(st, "@ @")
    assert st.message =~ "No macro played yet"
    st = keys(st, "@ z")
    assert st.message =~ "Register z has no macro"
    # A macro that calls itself stops.
    st = keys(st, "q r A x ESC @ r q")
    st = keys(st, "@ r")
    assert st.message =~ "too deeply"
  end

  test "a big buffer: search tests blocks of lines whole, and still finds every match (^, wrapping, backwards)" do
    lines = for i <- 0..19_999, do: if(rem(i, 7000) == 6999, do: "needle #{i}", else: "hay #{i} needle-free? no: hay")
    {st, _} = editor(Enum.join(lines, "\n") <> "\n")
    st = keys(st, "/ ^ n e e d l e RET")
    assert cursor(st) == {6999, 0}
    st = keys(st, "n")
    assert cursor(st) == {13999, 0}
    # wraps around the end
    st = keys(st, "n")
    assert cursor(st) == {6999, 0}
    st = keys(st, "N")
    assert cursor(st) == {13999, 0}
    # A match on the cursor's own line, before or after it.
    st = keys(st, "G ? h a y SPC 1 9 9 9 9 RET")
    assert cursor(st) == {19999, 0}
    # Nothing: the cursor stays.
    st = keys(st, "g g / z z z RET")
    assert cursor(st) == {0, 0}

    # Edits deep in it, undone: the text as it was.
    before = text(st)
    st = keys(st, "1 2 3 4 5 G d d 5 0 0 G o n e w ESC u u")
    assert text(st) == before
  end

  test "macros are kept across sessions: saved when recorded, loaded at start, merged between sessions" do
    state = tmp_dir("lestate")
    {st, _} = editor("one\ntwo\n", state: state)
    st = keys(st, "q a I - SPC ESC j q")
    assert st.message == "Recorded @a (5 keys)"
    file = Path.join([state, "le", "macros"])
    assert Lepton.Editor.Macros.load(file) == %{"a" => st.macros["a"]}

    # A new session plays it.
    {st2, _} = editor("x\ny\n", state: state)
    st2 = keys(st2, "@ a")
    assert text(st2) == "- x\ny\n"

    # Another session's macro: both are kept, and a session started before it finds it when played.
    {st3, _} = editor("p\n", state: state)
    st3 = keys(st3, "q b A ! ESC q")
    assert Map.keys(Lepton.Editor.Macros.load(file)) |> Enum.sort() == ["a", "b"]
    st = keys(st, "G @ b")
    assert text(st) =~ "!"
    _ = st3

    # Recording a register again replaces it (here and in the file); qA
    # appends to it as last saved, though this session had an older one.
    _ = keys(st3, "q a A ? ESC q")
    assert Lepton.Editor.Macros.load(file)["a"] == ["A", "?", "ESC"]
    st = keys(st, "q A x q")
    assert st.macros["a"] == ["A", "?", "ESC", "x"]
    assert Lepton.Editor.Macros.load(file)["a"] == ["A", "?", "ESC", "x"]

    # A line that isn't a macro is skipped; nothing in the file runs.
    File.write!(file, File.read!(file) <> "c [System.halt()]\nzz nonsense\nd [\"x\", {:paste, \"hi\"}]\n")
    macros = Lepton.Editor.Macros.load(file)
    assert Map.keys(macros) |> Enum.sort() == ["a", "b", "d"]
    assert macros["d"] == ["x", {:paste, "hi"}]

    # Newlines (a paste of several lines), returns, tabs, escapes and bytes
    # that aren't UTF-8: one line in the file, and back as they were.
    odd = ["i", {:paste, "line one\nline two\r\n\ttabbed \"quoted\" \\ back\n"}, "\e", <<255, 10>>, "ESC"]
    Lepton.Editor.Macros.save(file, "e", odd)
    assert Lepton.Editor.Macros.load(file)["e"] == odd
    assert length(String.split(String.trim_trailing(File.read!(file)), "\n")) == 1 + 4
    {st4, _} = editor("x\n", state: state)
    assert st4.macros["e"] == odd
  end

  test "a macro stops where a motion fails: j past the last line ends it, its count and the macros that called it" do
    # As in Vim: 100@q on a 4-line file wraps each line once, not the last one 97 times.
    {st, _} = editor("one\ntwo\nthree\nfour\n")
    st = keys(st, "q q I [ ESC A ] ESC j q")
    st = keys(st, "1 0 0 @ q")
    assert text(st) == "[one]\n[two]\n[three]\n[four]\n"
    assert st.message =~ "Macro @q stopped" and st.motion_failed == false
    assert elem(cursor(st), 0) == 3

    # The recursive idiom (a macro that ends by calling itself) runs to the last line and stops there.
    {st, _} = editor("a\nb\nc\n")
    st = keys(st, "q r A ! ESC j q")
    st = keys(st, "q R @ r q")
    st = keys(st, "g g @ r")
    # (recording qR played it once already, on b)
    assert text(st) == "a!!\nb!!\nc!\n"

    # r takes its character as the next key: recorded and played by macros, repeated by `.`.
    {st, _} = editor("abcd\nefgh\n")
    st = keys(st, "q m r X l q @ m")
    assert text(st) == "XXcd\nefgh\n"
    st = keys(st, "j 0 r Y l .")
    assert text(st) == "XXcd\nYYgh\n"

    # f without the character fails too; typing j on the last line by hand is just a no-op.
    {st, _} = editor("x,y\nz\n")
    st = keys(st, "q f f , r ; q j 0 @ f")
    assert text(st) == "x;y\nz\n"
    st = keys(st, "j j")
    assert elem(cursor(st), 0) == 1 and st.motion_failed
    st = keys(st, "k @ f")
    assert text(st) == "x;y\nz\n" and st.message =~ "stopped"
  end

  describe "Org folding" do
    @org """
    * One
    body one
    ** One A
    text a
    ** One B
    text b
    * Two
    body two
    """

    defp screen(st) do
      {rows, _} = Lepton.Editor.Render.frame(st)
      Enum.map(rows, &Lepton.Style.strip/1)
    end

    defp shows?(st, text), do: Enum.any?(screen(st), &String.contains?(&1, text))
    defp line(st), do: elem(cursor(st), 0)

    test "TAB cycles a heading: folded, children, subtree" do
      {st, _} = editor(@org, name: "notes.org")
      st = keys(st, "TAB")
      assert st.message == "FOLDED"
      assert shows?(st, "* One ...")
      refute shows?(st, "body one")
      refute shows?(st, "One A")
      assert shows?(st, "body two")

      st = keys(st, "TAB")
      assert st.message == "CHILDREN"
      assert shows?(st, "body one") and shows?(st, "** One A ...") and shows?(st, "** One B ...")
      refute shows?(st, "text a")

      st = keys(st, "TAB")
      assert st.message == "SUBTREE"
      assert shows?(st, "text a") and shows?(st, "text b")

      assert keys(st, "TAB").message == "FOLDED"
      # Not on a heading: nothing happens.
      assert keys(st, "j TAB").buffers == keys(st, "j").buffers
    end

    test "a closed fold is one line to Vd, dd and yy: the heading and everything under it" do
      two = "* Two\nbody two\n"
      {st, _} = editor(@org, name: "notes.org")
      # Vd on the folded first heading: the whole subtree goes, and comes back with u.
      st = keys(st, "TAB V d")
      assert text(st) == two
      assert text(keys(st, "u")) == @org
      # dd too; and yy takes it all (p puts it all back after Two's body).
      {st, _} = editor(@org, name: "notes.org")
      assert text(keys(st, "TAB d d")) == two
      st = keys(st, "TAB y y G p")
      assert text(st) == @org <> String.replace(@org, two, "")
      # A folded child, inside an open parent (TAB twice: children): just that child.
      {st, _} = editor(@org, name: "notes.org")
      st = keys(st, "TAB TAB j j V d")
      assert text(st) == "* One\nbody one\n** One B\ntext b\n" <> two
      # Not folded: only the line.
      {st, _} = editor(@org, name: "notes.org")
      assert text(keys(st, "V d")) == String.replace(@org, "* One\n", "", global: false)
    end

    test "the wheel and C-d scroll past folded subtrees (a heading is one line), the cursor kept on screen" do
      org = Enum.map_join(1..60, "", &"* H#{&1}\nbody #{&1}\nmore #{&1}\n")
      {st, _} = editor(org, name: "notes.org")
      st = keys(st, "z m")
      wheel = fn st, dir, n -> Enum.reduce(1..n, st, fn _, st -> Editor.handle_key(st, {:mouse, :press, dir, 10, 5, ""}) end) end

      # Three headings a notch, well past the cursor (which comes along, on a heading).
      st = wheel.(st, :wheel_down, 10)
      assert Editor.win(st).top == 30 * 3
      assert line(st) == 30 * 3 and shows?(st, "* H31 ...")
      st = wheel.(st, :wheel_up, 4)
      assert Editor.win(st).top == 18 * 3
      assert line(st) <= (18 + 21) * 3 and rem(line(st), 3) == 0
      st = wheel.(st, :wheel_up, 10)
      assert Editor.win(st).top == 0

      # Half a screen: 11 headings, cursor and window together.
      st = keys(st, "g g") |> Editor.do_action(:scroll_half_down, 1)
      assert Editor.win(st).top == 11 * 3 and line(st) == 11 * 3
      st = Editor.do_action(st, :scroll_half_up, 1)
      assert Editor.win(st).top == 0 and line(st) == 0
    end

    test "zm folds every heading, zr reveals everything" do
      {st, _} = editor(@org, name: "notes.org")
      st = keys(st, "z m")
      assert shows?(st, "* One ...") and shows?(st, "* Two ...")
      refute shows?(st, "One A")
      refute shows?(st, "body two")

      st = keys(st, "z r")
      for t <- ["body one", "text a", "text b", "body two"], do: assert(shows?(st, t))
      refute shows?(st, "...")
    end

    test "j and k skip folded subtrees; za, zc and zo work under the cursor" do
      {st, _} = editor(@org, name: "notes.org")
      st = keys(st, "z m")
      assert line(keys(st, "j")) == 6
      assert line(keys(st, "j k")) == 0
      # zo opens One; its children stay folded.
      st = keys(st, "z o")
      assert shows?(st, "body one") and shows?(st, "** One A ...")
      assert line(keys(st, "2 j")) == 2
      # za on a line inside One A's body toggles One A.
      st = keys(st, "2 j z a")
      assert shows?(st, "text a")
      st = keys(st, "j z c")
      assert line(st) == 2
      refute shows?(st, "text a")
    end

    test "S-TAB cycles the buffer: overview, contents, show all" do
      {st, _} = editor(@org, name: "notes.org")
      st = keys(st, "<backtab>")
      assert st.message == "OVERVIEW"
      refute shows?(st, "One A")
      st = keys(st, "<backtab>")
      assert st.message == "CONTENTS"
      assert shows?(st, "One A") and shows?(st, "Two")
      refute shows?(st, "text a")
      st = keys(st, "<backtab>")
      assert st.message == "SHOW ALL"
      assert shows?(st, "text a")
    end

    test "a search opens the fold it lands in; edits keep folds" do
      {st, _} = editor(@org, name: "notes.org")
      st = keys(st, "z m / t e x t SPC b RET")
      assert line(st) == 5 and shows?(st, "text b")
      # A line added above moves the folds down with their headings.
      {st, _} = editor(@org, name: "notes.org")
      st = keys(st, "G z c g g O n e w ESC")
      assert shows?(st, "* Two ...")
      refute shows?(st, "body two")
      assert MapSet.to_list(Editor.buf(st).folds) == [7]
    end

    test "O and o with folds: the new line shows, the folds stay; folding again hides it" do
      org = "* a\nbody a\n* b\nbody b\n"
      {st, _} = editor(org, name: "notes.org")
      # O above * b opens a line at the end of folded * a: it shows, and
      # what is typed goes there (not onto * a).
      st = keys(st, "z m j O x RET y ESC")
      assert text(st) == "* a\nbody a\nx\ny\n* b\nbody b\n"
      assert line(st) == 3 and shows?(st, "x") and shows?(st, "y") and shows?(st, "* a ...")
      refute shows?(st, "body a")
      assert MapSet.member?(Editor.buf(st).folds, 0)
      # o on folded * b opens below its subtree.
      st = keys(st, "j o z ESC")
      assert text(st) == "* a\nbody a\nx\ny\n* b\nbody b\nz\n"
      assert line(st) == 6 and shows?(st, "z") and not shows?(st, "body b")
      # zm folds them away again.
      st = keys(st, "z m")
      refute shows?(st, "x") or shows?(st, "z")
      assert Lepton.Editor.Fold.visible_lines(Editor.buf(st), 0, 10) == [0, 4]
    end

    test "outside Org, zm says there is nothing to fold" do
      {st, _} = editor("a\nb\n")
      st = keys(st, "z m")
      assert st.message =~ "No outline"
    end
  end

  test "SPC s p: RET opens the result's file at its line; motions such as b move in the results" do
    dir = tmp_dir("grepres")
    repo = Lepton.Git.Repo.init(dir)
    File.write!(Path.join(dir, "words.org"), "* one\n* badinage: light banter\n")
    Lepton.Git.add(repo, [dir])
    ctx = %Lepton.Ctx{cwd: dir, env: %{"XDG_STATE_HOME" => tmp_dir("lestate"), "HOME" => dotfiles_home()}, tty: nil}
    st = Editor.init([Path.join(dir, "words.org")], ctx)

    st = keys(st, "SPC s p b a d i n a g e RET")
    assert Editor.buf(st).name == "*grep*"
    assert cursor(st) == {2, 0}
    st = keys(st, "w w w")
    {_, col} = cursor(st)
    assert col > 0
    st = keys(st, "b")
    refute (st.message || "") =~ "not available"
    assert {2, back} = cursor(st)
    assert back < col
    st = keys(st, "G 0 RET")
    assert Editor.buf(st).path == Path.join(dir, "words.org")
    assert cursor(st) == {1, 0}
  end

  test "magit: s saves the file's buffer first and stages it, s on a section heading stages the section; commit with , c / C-c C-c / :wq, cancel with C-c C-k" do
    dir = tmp_dir("magit")
    repo = Lepton.Git.Repo.init(dir)
    File.write!(Path.join(dir, "words.org"), "* one\n")
    File.write!(Path.join(dir, "b.txt"), "b\n")
    Lepton.Git.add(repo, [dir])
    {:ok, _} = Lepton.Git.commit(repo, "one")
    File.write!(Path.join(dir, "new.txt"), "new\n")
    File.write!(Path.join(dir, "b.txt"), "b2\n")
    ctx = %Lepton.Ctx{cwd: dir, env: %{"XDG_STATE_HOME" => tmp_dir("lestate"), "HOME" => dotfiles_home()}, tty: nil}
    st = Editor.init([Path.join(dir, "words.org")], ctx)

    # An edit not saved yet: magit saves it, so it is there to stage.
    st = keys(st, "o * SPC t w o ESC SPC g s")
    assert st.message == "Saved words.org"
    assert File.read!(Path.join(dir, "words.org")) == "* one\n* two\n"
    lines = Buffer.lines(Editor.buf(st))
    at = Enum.find_index(lines, &(&1 =~ ~r/^modified\s+words.org/))
    st = keys(st, String.duplicate("j ", at) <> "s")
    assert {"words.org", :modified} in Lepton.Git.status(repo).staged
    assert {"b.txt", :modified} in Lepton.Git.status(repo).unstaged

    # On "Untracked files": every untracked file. On "Staged changes", u unstages them all.
    lines = Buffer.lines(Editor.buf(st))
    st = keys(st, "g g" <> String.duplicate(" j", Enum.find_index(lines, &String.starts_with?(&1, "Untracked files"))) <> " s")
    assert Enum.any?(Lepton.Git.status(repo).staged, &match?({"new.txt", _}, &1))
    lines = Buffer.lines(Editor.buf(st))
    st = keys(st, "g g" <> String.duplicate(" j", Enum.find_index(lines, &String.starts_with?(&1, "Staged changes"))) <> " u")
    assert Lepton.Git.status(repo).staged == []

    # Nowhere to stage from: it says so.
    st = keys(st, "g g s")
    assert st.message =~ "Nothing to stage here"

    # c c, then C-c C-k: canceled, back to the status, nothing committed.
    st = keys(st, "S c c")
    assert Editor.buf(st).kind == :commit and st.mode == :insert
    st = keys(st, "o o p s C-c C-k")
    assert st.message == "Commit canceled" and Editor.buf(st).kind == :magit and st.mode == :normal
    assert length(Lepton.Git.log(repo, 10)) == 1

    # , c commits (from normal state) and comes back to the status.
    st = keys(st, "c c T w o ESC , c")
    assert st.message =~ ~r/^\[\S+ [0-9a-f]{7}\] Two$/ and Editor.buf(st).kind == :magit
    assert hd(Lepton.Git.log(repo, 10)).subject == "Two" and Lepton.Git.status(repo).staged == []
    refute st.quit

    # C-c C-c from insert state, and :wq, commit too.
    File.write!(Path.join(dir, "b.txt"), "b3\n")
    st = keys(st, "S c c T h r e e C-c C-c")
    assert hd(Lepton.Git.log(repo, 10)).subject == "Three" and Editor.buf(st).kind == :magit
    File.write!(Path.join(dir, "b.txt"), "b4\n")
    st = keys(st, "g r S c c F o u r ESC : w q RET")
    assert hd(Lepton.Git.log(repo, 10)).subject == "Four" and Editor.buf(st).kind == :magit
    refute st.quit
  end

  describe "dired" do
    defp dired(files) do
      dir = tmp_dir("dired")
      for f <- files do
        path = Path.join(dir, f)
        if String.ends_with?(f, "/"), do: File.mkdir_p!(path), else: (File.mkdir_p!(Path.dirname(path)); File.write!(path, "x" <> f))
      end
      ctx = %Lepton.Ctx{cwd: dir, env: %{"XDG_STATE_HOME" => tmp_dir("lestate"), "HOME" => dotfiles_home()}, tty: nil}
      {Editor.init([dir], ctx), dir}
    end

    defp type(st, text), do: Enum.reduce(String.graphemes(text), st, &Editor.handle_key(&2, if(&1 == " ", do: "SPC", else: &1)))
    defp names(st), do: Enum.map(Editor.buf(st).meta.entries, & &1.name)
    defp goto(st, name), do: Editor.api(st, :set_cursor, {Enum.find_index(names(st), &(&1 == name)) + 2, 26})
    defp marks(st), do: Editor.buf(st).meta.marks

    test "a folder opens in dired: sizes, dates, names; RET opens a file, - goes up with the cursor on the folder" do
      {st, dir} = dired(["photos/", "b.txt", "A.txt", "c.log"])
      b = Editor.buf(st)
      assert b.kind == :dired
      assert names(st) == ["photos", "A.txt", "b.txt", "c.log"]
      assert Buffer.line(b, 0) == "  #{dir}: (sorted by name)"
      assert Buffer.line(b, 1) |> String.trim() == "../"
      assert Buffer.line(b, 2) =~ ~r/^  +- \d{4}-\d\d-\d\d \d\d:\d\d photos\/$/
      assert Buffer.line(b, 3) =~ ~r/^  +6 \d{4}-\d\d-\d\d \d\d:\d\d A\.txt$/
      st = st |> goto("b.txt") |> keys("RET")
      assert Editor.buf(st).path == Path.join(dir, "b.txt") and text(st) == "xb.txt"
      # :e on a folder, too
      st = st |> keys(":") |> type("e #{dir}/photos") |> keys("RET")
      assert Editor.buf(st).kind == :dired and Editor.buf(st).meta.dir == Path.join(dir, "photos")
      st = keys(st, "-")
      assert Editor.buf(st).meta.dir == dir and cursor(st) == {2, 26}
    end

    test "d flags, x deletes the flagged after asking; D deletes now; u, U unmark" do
      {st, dir} = dired(["a.txt", "b.txt", "c.txt", "keep.txt", "old/", "old/inner.txt"])
      st = st |> goto("a.txt") |> keys("d d")
      assert marks(st) == %{"a.txt" => "D", "b.txt" => "D"}
      assert Buffer.line(Editor.buf(st), 3) |> String.starts_with?("D ")
      st = st |> goto("b.txt") |> keys("u")
      assert marks(st) == %{"a.txt" => "D"}
      st = st |> goto("old") |> keys("d")
      st = keys(st, "x")
      assert st.minibuffer.prompt =~ "Delete 2 files (1 folder, with everything in it)?"
      st = keys(st, "n")
      assert File.exists?(Path.join(dir, "a.txt")) and st.message =~ "Nothing deleted"
      st = keys(st, "x y")
      refute File.exists?(Path.join(dir, "a.txt")) or File.exists?(Path.join(dir, "old"))
      assert names(st) == ["b.txt", "c.txt", "keep.txt"] and marks(st) == %{} and st.message =~ "Deleted 2 files"
      st = st |> goto("c.txt") |> keys("D")
      assert st.minibuffer.prompt =~ "Delete c.txt?"
      st = keys(st, "y")
      assert names(st) == ["b.txt", "keep.txt"]
      st = st |> goto("b.txt") |> keys("m m U")
      assert marks(st) == %{}
    end

    test "% m marks by regexp, % d flags by regexp; R moves the marked into a folder, C copies" do
      {st, dir} = dired(["IMG_1.jpg", "IMG_2.jpg", "notes.txt", "draft.tmp", "trip/"])
      st = keys(st, "% m") |> type("^IMG_\\d\\.jpg$") |> keys("RET")
      assert marks(st) == %{"IMG_1.jpg" => "*", "IMG_2.jpg" => "*"} and st.message =~ "2 files marked"
      st = keys(st, "% d") |> type("\\.tmp$") |> keys("RET")
      assert marks(st)["draft.tmp"] == "D"
      st = keys(st, "% m") |> type("(") |> keys("RET")
      assert st.message =~ "Invalid regexp"
      st = keys(st, "R")
      assert st.minibuffer.prompt =~ "Move 2 files into:"
      st = st |> keys("C-u") |> type("trip") |> keys("RET")
      assert File.exists?(Path.join(dir, "trip/IMG_1.jpg")) and File.exists?(Path.join(dir, "trip/IMG_2.jpg"))
      assert names(st) == ["trip", "draft.tmp", "notes.txt"] and marks(st) == %{"draft.tmp" => "D"}
      # C: one file, to a new name; then into a folder
      st = st |> goto("notes.txt") |> keys("C")
      assert st.minibuffer.text =~ "notes.txt"
      st = st |> keys("C-u") |> type("notes copy.txt") |> keys("RET")
      assert File.read!(Path.join(dir, "notes copy.txt")) == "xnotes.txt" and File.exists?(Path.join(dir, "notes.txt"))
      st = st |> goto("notes.txt") |> keys("C C-u") |> type("trip/") |> keys("RET")
      assert File.exists?(Path.join(dir, "trip/notes.txt"))
      # copying onto a file that's there: refused
      st = st |> goto("notes.txt") |> keys("C C-u") |> type("notes copy.txt") |> keys("RET")
      assert st.message =~ "already there"
    end

    test "R renames one file (a buffer showing it follows); + makes a folder" do
      {st, dir} = dired(["old.txt", "other.txt"])
      st = st |> goto("old.txt") |> keys("RET")
      file_buf = Editor.buf(st).id
      st = keys(st, "SPC f j")
      assert Editor.buf(st).kind == :dired
      st = st |> goto("old.txt") |> keys("R")
      assert st.minibuffer.prompt =~ "Rename or move old.txt to:"
      st = st |> keys("C-u") |> type("new.txt") |> keys("RET")
      assert names(st) == ["new.txt", "other.txt"] and cursor(st) == {2, 26}
      assert st.buffers[file_buf].path == Path.join(dir, "new.txt") and st.buffers[file_buf].name == "new.txt"
      st = keys(st, "+") |> type("made/deeper") |> keys("RET")
      assert File.dir?(Path.join(dir, "made/deeper"))
      st = keys(st, "+") |> type("top") |> keys("RET")
      assert File.dir?(Path.join(dir, "top")) and cursor(st) == {3, 26}
    end

    test "i edits the names in place (wdired): C-c C-c renames, swaps too; C-c C-k cancels" do
      {st, dir} = dired(["a.txt", "b.txt", "c.txt"])
      st = st |> goto("c.txt") |> keys("i")
      assert Editor.buf(st).kind == :wdired and not Editor.buf(st).read_only
      # c.txt -> z.txt, and swap a and b
      st = keys(st, "r z")
      st = st |> Editor.api(:set_cursor, {2, 26}) |> keys("r b") |> Editor.api(:set_cursor, {3, 26}) |> keys("r a")
      st = keys(st, "C-c C-c")
      assert Editor.buf(st).kind == :dired
      assert File.read!(Path.join(dir, "a.txt")) == "xb.txt" and File.read!(Path.join(dir, "b.txt")) == "xa.txt"
      assert File.read!(Path.join(dir, "z.txt")) == "xc.txt" and st.message =~ "Renamed 3 files"
      # :w renames too; C-c C-k leaves them
      st = st |> goto("z.txt") |> keys("i") |> keys("r y") |> keys(":") |> type("w") |> keys("RET")
      assert File.exists?(Path.join(dir, "y.txt"))
      st = st |> goto("y.txt") |> keys("i r q C-c C-k")
      assert File.exists?(Path.join(dir, "y.txt")) and Editor.buf(st).kind == :dired and names(st) == ["a.txt", "b.txt", "y.txt"]
      # a line taken out: refused
      st = st |> goto("y.txt") |> keys("i d d C-c C-c")
      assert st.message =~ "added or removed"
      st = keys(st, "C-c C-k")
      assert Editor.buf(st).kind == :dired
    end

    test "s sorts by name, size, date; ? lists dired's keys; a double click opens" do
      {st, dir} = dired(["small.txt", "big/", "medium.txt"])
      File.write!(Path.join(dir, "medium.txt"), String.duplicate("m", 3000))
      File.touch!(Path.join(dir, "small.txt"), {{2030, 1, 1}, {0, 0, 0}})
      st = keys(st, "g r")
      assert names(st) == ["big", "medium.txt", "small.txt"]
      st = keys(st, "s")
      assert Editor.buf(st).meta.sort == :size and hd(names(st)) == "medium.txt" and st.message =~ "biggest first"
      assert Buffer.line(Editor.buf(st), 2) =~ " 2.9K "
      st = keys(st, "s")
      assert hd(names(st)) == "small.txt" and Buffer.line(Editor.buf(st), 0) =~ "sorted by date"
      st = keys(st, "s")
      assert Editor.buf(st).meta.sort == :name
      st = keys(st, "?")
      assert Editor.buf(st).name == "*Dired keys*" and text(st) =~ "% m" and text(st) =~ "flag for deletion"
      st = keys(st, "q")
      assert Editor.buf(st).kind == :dired
      # a double click on medium.txt (screen row 3: the window's first row is 0)
      click = {:mouse, :press, :left, 30, 3, []}
      st = st |> Editor.handle_key(click) |> Editor.handle_key(click)
      assert Editor.buf(st).path == Path.join(dir, "medium.txt")
    end
  end

  test "g?: ROT13 over a motion, the line (g?? g?g?), the selection, a block; . repeats it, u undoes it" do
    {st, _} = editor("Hello, World! 123\nsecond line\n")
    st = keys(st, "g ? w")
    assert text(st) == "Uryyb, World! 123\nsecond line\n"
    # twice: back as it was; . repeats
    st = keys(st, ".")
    assert text(st) == "Hello, World! 123\nsecond line\n"
    st = keys(st, "g ? ?")
    assert text(st) == "Uryyb, Jbeyq! 123\nsecond line\n"
    st = keys(st, "u")
    assert text(st) == "Hello, World! 123\nsecond line\n"
    st = keys(st, "2 g ? g ?")
    assert text(st) == "Uryyb, Jbeyq! 123\nfrpbaq yvar\n"
    st = keys(st, "g g g ? G")
    assert text(st) == "Hello, World! 123\nsecond line\n"
    # g?$ from the middle; accents and digits stay
    {st, _} = editor("café Zebra 42\n")
    st = keys(st, "w g ? $")
    assert text(st) == "café Mroen 42\n"
    # visual: v, V and a block
    {st, _} = editor("abc def\nghi jkl\n")
    st = keys(st, "v e g ?")
    assert text(st) == "nop def\nghi jkl\n" and st.mode == :normal
    st = keys(st, "V j g ?")
    assert text(st) == "abc qrs\ntuv wxy\n"
    st = keys(st, "g g C-v j l g ?")
    assert text(st) == "noc qrs\nghv wxy\n"
  end

  describe "the other g commands" do
    test "motions: gj gk (characterwise) g^ gm gM go; gI, gp and gP" do
      {st, _} = editor("  indented line here\nab\nlast line\n")
      st = keys(st, "$ g j")
      assert cursor(st) == {1, 1}
      st = keys(st, "g k g ^")
      assert cursor(st) == {0, 2}
      st = keys(st, "g M")
      assert cursor(st) == {0, 10}
      # go: byte 24 is the second line's "b" (lines end in one newline)
      st = keys(st, "2 4 g o")
      assert cursor(st) == {1, 1}
      # go alone: the first byte; also with the whole file selected (it crashed)
      st = keys(st, "g o")
      assert cursor(st) == {0, 0}
      st = keys(st, "g g V G g o")
      assert st.mode == :visual_line and cursor(st) == {0, 0}
      # C-o, like o: the selection's other end
      {st, _} = editor("one two three\nfour\n")
      st = keys(st, "w v e")
      assert cursor(st) == {0, 6}
      st = keys(st, "C-o")
      assert cursor(st) == {0, 4} and st.mode == :visual
      st = keys(st, "C-o")
      assert cursor(st) == {0, 6}
      st = keys(st, "ESC g g V j C-o")
      assert cursor(st) == {0, 0} and st.mode == :visual_line
      # d with gj is characterwise: from the cursor to the same column below
      {st, _} = editor("abcdef\nghijkl\n")
      st = keys(st, "l l d g j")
      assert text(st) == "abijkl\n"
      # gI: column 0, not the first non-blank
      {st, _} = editor("    code\n")
      st = keys(st, "g I # SPC ESC")
      assert text(st) == "#     code\n"
      # gp: after the pasted text
      {st, _} = editor("one\ntwo\n")
      st = keys(st, "y y g p")
      assert text(st) == "one\none\ntwo\n" and cursor(st) == {2, 0}
      {st, _} = editor("ab\n")
      st = keys(st, "y l g P")
      assert text(st) == "aab\n" and cursor(st) == {0, 1}
    end

    test "gq and gw fill to fill-column (comments keep their leader); gqq, gqap" do
      {st, _} = editor(String.duplicate("word ", 30) <> "\n\n# " <> String.duplicate("comment ", 20) <> "\n")
      st = keys(st, "g q a p")
      [first, second | _] = String.split(text(st), "\n")
      assert String.length(first) <= 79 and String.length(first) > 70 and String.starts_with?(second, "word")
      # a comment: # on every line
      st = keys(st, "G g q q")
      assert Enum.all?(String.split(text(st), "\n"), &(String.length(&1) <= 79))
      comment_lines = text(st) |> String.split("\n") |> Enum.filter(&String.contains?(&1, "comment"))
      assert length(comment_lines) == 3 and Enum.all?(comment_lines, &String.starts_with?(&1, "# comment"))
      assert Lepton.Editor.format_lines(["  a b", "  c", "", "d"], 4) == ["  a", "  b", "  c", "", "d"]
      # gw: the cursor stays
      {st, _} = editor("one two three four five six\n")
      st = %{st | vars: Map.put(st.vars, "fill-column", 10)}
      st = keys(st, "w g w w")
      assert cursor(st) == {0, 4}
      st = keys(st, "g w g w")
      assert text(st) == "one two\nthree four\nfive six\n"
    end

    test "ga, g8, g C-g, g<; g* g#; gn and cgn with ."  do
      {st, _} = editor("aé€ x\n")
      assert keys(st, "g a").message == "<a> 97, Hex 61, Oct 141"
      assert keys(st, "l g 8").message == "c3 a9"
      assert keys(st, "l l g a").message == "<€> 8364, Hex 20ac, Oct 20254"
      assert keys(st, "g C-g").message == "Col 1 of 5; Line 1 of 1; Word 1 of 2; Byte 1 of 9"
      st = keys(st, "g a l")
      assert keys(st, "g <").message =~ "<a> 97"
      # g*: as part of words too (* only whole words)
      {st, _} = editor("cat concat cat\n")
      st = keys(st, "g *")
      assert cursor(st) == {0, 7}
      st = keys(st, "0 *")
      assert cursor(st) == {0, 11}
      # gn selects the next match; cgn changes it, . the next
      {st, _} = editor("foo bar foo baz foo\n")
      st = keys(st, "/ f o o RET 0")
      st = keys(st, "g n")
      assert st.mode == :visual and cursor(st) == {0, 2}
      st = keys(st, "ESC 0 c g n X ESC")
      assert text(st) == "X bar foo baz foo\n"
      st = keys(st, ".")
      assert text(st) == "X bar X baz foo\n"
      st = keys(st, "d g n")
      assert text(st) == "X bar X baz \n"
    end

    test "g; and g, through the changes; g& repeats :s everywhere; g- g+; gf and gF open the file under the cursor" do
      {st, path} = editor("one\ntwo\nthree\nfour\n")
      st = keys(st, "x j j x G")
      st = keys(st, "g ;")
      assert elem(cursor(st), 0) == 2
      st = keys(st, "g ;")
      assert elem(cursor(st), 0) == 0
      assert keys(st, "g ;").message =~ "At start of changelist"
      st = keys(st, "g ,")
      assert elem(cursor(st), 0) == 2
      # g&
      {st, _} = editor("a a\na a\n")
      st = keys(st, ":") |> then(&Enum.reduce(String.graphemes("s/a/b/"), &1, fn k, s -> Editor.handle_key(s, k) end)) |> keys("RET")
      assert text(st) == "b a\na a\n"
      # (its flags too: without g, the first on each line)
      st = keys(st, "g &")
      assert text(st) == "b b\nb a\n"
      st = keys(st, "g -")
      assert text(st) == "b a\na a\n"
      st = keys(st, "g +")
      assert text(st) == "b b\nb a\n"
      # gf / gF
      dir = Path.dirname(Editor.buf(st).path)
      _ = path
      File.write!(Path.join(dir, "other.txt"), "1\n2\n3\n")
      st = keys(st, "o see SPC other.txt:3 SPC here ESC 0 w g F")
      assert Path.basename(Editor.buf(st).path) == "other.txt" and cursor(st) == {2, 0}
      st = keys(st, "C-o")
      st = keys(st, "g f")
      # (where it was left)
      assert Path.basename(Editor.buf(st).path) == "other.txt"
      assert keys(st, "i nowhere.txt ESC b g f").message =~ "Can't find file"
    end
  end
  # -- other keyboards, and right to left --------------------------------------------------------

  # The character each US key types with layout `id`.
  defp on_layout(id, us) do
    {_, table} = Lepton.Wayland.Layouts.get(id)
    alias Lepton.Wayland.Keymap
    Enum.find_value(table, us, fn {code, {plain, shifted}} ->
      cond do
        is_integer(plain) and Keymap.text(code, 0) == us -> <<plain::utf8>>
        # (what a terminal window sends where Shift changes nothing)
        is_integer(shifted) and Keymap.text(code, Keymap.shift()) == us -> Lepton.Editor.Langmap.shifted(id, code) || <<shifted::utf8>>
        true -> nil
      end
    end)
  end

  test "normal, visual and visual block commands by the key's place, in every layout" do
    text = "one two three\nfour five six\nseven eight nine\n"

    for id <- Lepton.Wayland.Layouts.ids() do
      type = fn st, us -> keys(st, Enum.map(us, fn k -> if String.length(k) == 1, do: on_layout(id, k), else: k end)) end
      {st, _} = editor(text)

      # j w d w: the second word of line 2; u takes it back; y y p: the line twice
      st = type.(st, ~w[j w d w])
      assert text(st) == "one two three\nfour six\nseven eight nine\n", id
      st = type.(st, ~w[u])
      assert text(st) == text, id
      st = type.(st, ~w[g g v e d])
      assert {text(st), st.mode} == {" two three\nfour five six\nseven eight nine\n", :normal}, id
      # visual block: two columns of three lines
      st = type.(st, ~w[u g g C-v j j l x])
      assert text(st) == "e two three\nur five six\nven eight nine\n", id
      st = type.(st, ~w[u g g V])
      assert st.mode == :visual_line, id
      st = type.(st, ~w[d])
      assert text(st) == "four five six\nseven eight nine\n", id
      # the leader's sequences, and i: text from there on is as typed
      st = type.(st, ~w[SPC w v])
      assert map_size(st.windows) == 2, id
      st = type.(st, ~w[i d ESC])
      assert text(st) == on_layout(id, "d") <> "four five six\nseven eight nine\n", id
    end
  end

  test "Greek keys: the tonos key is ; and : (it types its mark there), q is q though it types ;" do
    {st, _} = editor("one two one two\nsecond line\n")
    # (as a terminal window sends them in normal mode: Lepton.Photon.Term.typed/5)
    # f o, then the tonos key's ´: what ; does
    st0 = st
    st = keys(st, ["φ", "o", "´"])
    us = keys(st0, ["f", "o", ";"])
    assert {cursor(st), st.mode, st.pending} == {cursor(us), us.mode, us.pending}
    st = keys(st, ["ESC", "g", "g", "0"])
    # : (the tonos key with Shift: ¨) and δ (d): :d deletes the line
    st = keys(st, ["¨", "δ", "RET"])
    assert text(st) == "second line\n"
    # Greek's q key types ; : it records a macro, as q
    st = keys(st, [";", "α", "ξ", ";"])
    assert st.macro_rec == nil and st.macros["a"] == ["j"]
  end

  test "Hebrew keys: counts, text objects, marks, macros, . and the keys that are punctuation there" do
    {st, _} = editor("alpha beta gamma\ndelta (one two) end\nlast /slash\n", name: "a.txt")
    he = fn st, us -> keys(st, Enum.map(us, fn k -> if String.length(k) == 1, do: on_layout("he", k), else: k end)) end
    assert on_layout("he", "i") == "ן" and on_layout("he", "q") == "/" and on_layout("he", "w") == "'"

    # (over SSH, say, the letters typed tell the layout; on the desktop Lepton knows it)
    st = he.(st, ~w[l h 2 w])
    assert cursor(st) == {0, 11}
    # ci( on the line below
    st = he.(st, ~w[j c i \(]) |> keys(["ש", "ESC"])
    assert text(st) =~ "delta (ש) end"
    # a mark and back (' is on Hebrew's , key)
    st = he.(st, ~w[m a g g ' a])
    assert elem(cursor(st), 0) == 1
    # q a ... q records, @ a plays; Hebrew's / is q
    st = he.(st, ~w[g g q a x q])
    assert st.macro_rec == nil and text(st) =~ ~r/^lpha/
    st = he.(st, ~w[@ a .])
    assert text(st) =~ ~r/^ha beta/
    # (recorded as the commands they are: played the same from any layout)
    assert st.macros["a"] == ["x"]
    # / searches (Hebrew's . key), and what it looks for is text
    st = he.(st, ["/"]) |> keys(["ש"])
    assert st.minibuffer.kind == {:search, 1} and st.minibuffer.text == "ש"
    st = keys(st, ["RET"])
    assert cursor(st) == {1, 7}
    # f, t and r take the character typed
    st = keys(st, ["0"]) |> he.(["f"]) |> keys(["ש"])
    assert cursor(st) == {1, 7}
    st = he.(st, ["r"]) |> keys(["ת"])
    assert text(st) =~ "(ת)"
  end

  test "Pashto keys: the commands by their keys, counts too; words typed run from the right" do
    ps = fn st, us -> keys(st, Enum.map(us, fn k -> if String.length(k) == 1, do: on_layout("ps", k), else: k end)) end
    {st, _} = editor("one two three four\n", name: "a.txt")
    assert on_layout("ps", "i") == "ه" and on_layout("ps", "2") == "۲"
    # (x, ې, is Pashto's alone: the letters Arabic has too are Pashto's from there on)
    st = ps.(st, ~w[x u])
    assert cursor(ps.(st, ~w[w b l 2 w])) == {0, 8}
    st = ps.(st, ~w[d d i]) |> keys(String.graphemes("زه ښوونځی\u200Cته") |> Enum.flat_map(&String.codepoints/1) |> Enum.map(&if(&1 == " ", do: "SPC", else: &1)))
    st = keys(st, ["ESC"])
    assert text(st) =~ "زه ښوونځی\u200Cته"
    assert Editor.rtl?(st, Editor.buf(st), 0)
    # (the non-joiner goes with its letter: one step over both)
    assert text(ps.(st, ~w[0 x x x x x x x x x])) =~ ~r/^ته/
  end

  test "a mark typed in the middle of a line goes on its letter, and the cursor stays after it" do
    for marked <- ["ی\u200Cخ", "बात", "בָּא", "กี่ก"] do
      {st, _} = editor("XY\n", name: "a.txt")
      st = keys(st, ["l", "i" | String.codepoints(marked)])
      assert text(st) == "X" <> marked <> "Y\n"
      assert cursor(st) == {0, 1 + String.length(marked)}
    end
  end

  test ": takes a command's name by its keys, and its argument as typed" do
    {st, path} = editor("x\n", name: "a.txt")
    # Hebrew: x i (ס ן), then :w is : and ' ; :wq would be '/
    st = keys(st, ["ן", "א", "ESC", ":", "'"])
    assert st.minibuffer.text == "w"
    st = keys(st, ["RET"])
    assert File.read!(path) == "אx\n"
    st = keys(st, [":", "ד", ".", "א", "/", "ב", "/"])
    assert st.minibuffer.text == "s/א/ב/"
    st = keys(st, ["RET"])
    assert text(st) == "בx\n"
    # A name in M-x; y for a question (Hebrew: ט)
    st = keys(st, ["SPC", "SPC", "ד", "ם", "ר", "א"])
    assert st.minibuffer.text == "sort"
    st = keys(st, ["ESC", "SPC", "/", "/"])
    assert st.minibuffer.kind == :confirm_quit
    assert keys(st, ["ט"]).quit
  end

  test "Korean: jamo and syllables as a command; text? says when composing is wanted" do
    {st, _} = editor("one two three\n", name: "a.txt")
    # ㅈ is w, ㅌ is x; 주 (composed, as over SSH) is w n
    assert cursor(keys(st, ["ㅈ"])) == {0, 4}
    assert text(keys(st, ["ㅌ"])) == "ne two three\n"
    assert Lepton.Hangul.keys("한") == ["g", "k", "s"] and Lepton.Hangul.keys("꽑") == ["R", "h", "k", "f", "r"]
    assert Lepton.Hangul.keys("x") == nil
    refute Editor.text?(st)
    for seq <- [["i"], ["r"], ["f"], ["d", "t"], ["/"], ["R"], [":", "e", "SPC"], ["C-v", "I"]], do: assert(Editor.text?(keys(st, seq)), inspect(seq))
    for seq <- [["v"], ["C-v"], ["V"], ["d"], ["SPC", "f"], ["m"], ["q"], ["\""], [":"], [":", "w"], ["SPC", "SPC"], ["i", "C-x"]], do: refute(Editor.text?(keys(st, seq)), inspect(seq))
  end

  test "right-to-left lines: marked for the terminal, and ← → h l go the way they point" do
    {st, _} = editor("שלום עולם\n\nhello\n12 - אבג\n", name: "a.md")
    b = Editor.buf(st)
    assert Enum.map(0..3, &Editor.rtl?(st, b, &1)) == [true, true, false, true]
    {rows, _} = Lepton.Editor.Render.frame(st)
    tag = "\e[" <> Lepton.Bidi.tag() <> "m"
    assert Enum.map(0..3, &String.contains?(Enum.at(rows, &1), tag)) == [true, true, false, true]

    # Left is on, in Hebrew; w, 0 and x go by the text.
    assert cursor(keys(st, ["h", "h"])) == {0, 2}
    assert cursor(keys(st, ["h", "h", "l"])) == {0, 1}
    assert cursor(keys(st, ["<left>"])) == {0, 1}
    assert cursor(keys(st, ["w"])) == {0, 5}
    assert text(keys(st, ["d", "h"])) =~ ~r/^לום עולם/
    assert text(keys(st, ["v", "h", "d"])) =~ ~r/^ום עולם/
    assert cursor(keys(st, ["i", "<left>", "<left>", "<right>"])) == {0, 1}
    # A left-to-right line as always.
    assert cursor(keys(st, ["2", "j", "l", "l", "h"])) == {2, 1}

    # A program's lines run left to right, whatever they begin with; so does everything on the text console.
    {st, _} = editor("שלום\n", name: "a.ex")
    refute Editor.rtl?(st, Editor.buf(st), 0)
    assert cursor(keys(st, ["l"])) == {0, 1}
    ctx = %Lepton.Ctx{cwd: "/", env: %{"HOME" => tmp_dir("rtlhome"), "TERM" => "linux"}, tty: nil}
    refute Editor.init([], ctx).bidi
  end
end
