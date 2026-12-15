defmodule Lepton.UndoFileTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Editor
  alias Lepton.Editor.{Buffer, Lines, UndoFile}

  defp editor(path, state, home \\ dotfiles_home()) do
    ctx = %Lepton.Ctx{cwd: Path.dirname(path), env: %{"XDG_STATE_HOME" => state, "HOME" => home}, tty: nil}
    Editor.init([path], ctx)
  end

  defp keys(st, list), do: Enum.reduce(list, st, &Editor.handle_key(&2, &1))
  defp text(st), do: Buffer.text(Editor.buf(st))
  defp save(st), do: keys(st, ["ESC", "SPC", "f", "s"])

  test "undo after the file was closed and opened again: u back through the edits, C-r forward" do
    dir = tmp_dir("undofile")
    state = tmp_dir("undostate")
    path = Path.join(dir, "notes.txt")
    File.write!(path, "one\ntwo\nthree\n")

    st = editor(path, state)
    st = keys(st, ["d", "d"]) |> keys(["G", "o", "f", "o", "u", "r", "ESC"]) |> keys(["g", "g", "x"])
    st = save(st)
    assert File.read!(path) == "wo\nthree\nfour\n"
    assert text(st) == "wo\nthree\nfour\n"

    # Closed; opened again (another session): the same three steps back.
    st = editor(path, state)
    refute Editor.buf(st).modified
    st = keys(st, ["u"])
    assert text(st) == "two\nthree\nfour\n" and Editor.buf(st).modified
    st = keys(st, ["u", "u"])
    assert text(st) == "one\ntwo\nthree\n"
    assert keys(st, ["u"]) |> text() == "one\ntwo\nthree\n"
    st = keys(st, ["C-r", "C-r"])
    assert text(st) == "two\nthree\nfour\n"

    # Saved part way back: the steps on either side are kept, redo too.
    save(st)
    st = editor(path, state)
    assert keys(st, ["C-r"]) |> text() == "wo\nthree\nfour\n"
    assert keys(st, ["u", "u"]) |> text() == "one\ntwo\nthree\n"

    # The history is the user's alone: it holds text that was deleted.
    [file] = Path.wildcard(Path.join(UndoFile.dir(%Lepton.Ctx{env: %{"XDG_STATE_HOME" => state}}), "notes.txt.*"))
    assert Bitwise.band(File.stat!(file).mode, 0o077) == 0
  end

  test "a file changed since (another program, a checkout) opens without it; another file keeps its own" do
    dir = tmp_dir("undochanged")
    state = tmp_dir("undostate2")
    a = Path.join(dir, "a.txt")
    b = Path.join(Path.join(dir, "sub"), "a.txt")
    File.mkdir_p!(Path.dirname(b))
    File.write!(a, "alpha\n")
    File.write!(b, "beta\n")

    editor(a, state) |> keys(["A", "!", "ESC"]) |> save()
    editor(b, state) |> keys(["A", "?", "ESC"]) |> save()
    # (the same name in another folder: its own history)
    assert editor(b, state) |> keys(["u"]) |> text() == "beta\n"

    File.write!(a, "alpha!\nchanged elsewhere\n")
    st = editor(a, state) |> keys(["u"])
    assert text(st) == "alpha!\nchanged elsewhere\n"

    # Changed back to what le saved: its history fits again.
    File.write!(a, "alpha!\n")
    assert editor(a, state) |> keys(["u"]) |> text() == "alpha\n"

    # A damaged history (steps that aren't steps) is ignored: the file opens as it is.
    file = UndoFile.file(Path.join(state, "le/undo"), a)
    data = file |> File.read!() |> :erlang.binary_to_term()
    File.write!(file, :erlang.term_to_binary(%{data | undo: [:garbage, {1, 2}]}))
    st = editor(a, state)
    assert text(st) == "alpha!\n" and Editor.buf(st).undo == []
    File.write!(file, "not a term")
    assert editor(a, state) |> text() == "alpha!\n"
  end

  test "(setq undo-tree-auto-save-history nil) keeps none" do
    dir = tmp_dir("undooff")
    state = tmp_dir("undostate3")
    home = tmp_dir("undohome")
    File.mkdir_p!(Path.join(home, ".emacs.d"))
    File.write!(Path.join(home, ".spacemacs"), "(defun dotspacemacs/user-config ()\n  (setq undo-tree-auto-save-history nil))\n")
    path = Path.join(dir, "x.txt")
    File.write!(path, "x\n")

    st = editor(path, state, home)
    assert st.undo_dir == nil
    st |> keys(["A", "y", "ESC"]) |> save()
    assert editor(path, state, home) |> keys(["u"]) |> text() == "xy\n"
    assert Path.wildcard(Path.join(state, "le/undo/*")) == []
  end

  test "a big file: 200 steps kept as what each changed, quickly; every step comes back as it was" do
    lines = for i <- 1..100_000, do: "line #{i} of a big file"
    b = Buffer.new("big.txt", Enum.join(lines, "\n") <> "\n", path: "/x/big.txt")

    b =
      Enum.reduce(1..200, b, fn i, b ->
        b = Buffer.snapshot(b, {i, 0})
        %{b | lines: Lines.replace(b.lines, i * 400, i * 400, ["edited #{i}"])}
      end)

    {us, encoded} = :timer.tc(fn -> UndoFile.encode(b.lines, b.undo) end)
    assert us < 2_000_000
    assert byte_size(:erlang.term_to_binary(encoded, [:compressed])) < 50_000

    decoded = UndoFile.decode(b.lines, encoded)
    assert length(decoded) == 200
    for {{l1, c1, _}, {l2, c2, true}} <- Enum.zip(b.undo, decoded), do: assert(Lines.to_list(l1) == Lines.to_list(l2) and c1 == c2)
  end
end
