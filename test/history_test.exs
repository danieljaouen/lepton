defmodule Lepton.Shell.HistoryTest do
  use ExUnit.Case, async: true

  alias Lepton.Shell.History

  # newest first, as the shell keeps it
  @history [
    "cp /home/me/notes.txt /tmp/backup/notes.old.txt",
    "grep -n foo src/main.ex | less",
    "echo 'it''s' \"two words\" three",
    "git commit -m 'first try'",
    "ls -la /etc"
  ]

  defp x(line, history \\ @history, last \\ nil) do
    case History.expand(line, history, last) do
      {:ok, out, _} -> out
      {:error, msg} -> {:error, msg}
    end
  end

  test "events: !!, !N, !-N, !STR, !?STR?, !#" do
    assert x("!!") == "cp /home/me/notes.txt /tmp/backup/notes.old.txt"
    assert x("sudo !!") == "sudo cp /home/me/notes.txt /tmp/backup/notes.old.txt"
    # !N counts from the oldest, as history numbers them
    assert x("!1") == "ls -la /etc"
    assert x("!-2") == "grep -n foo src/main.ex | less"
    assert x("!git") == "git commit -m 'first try'"
    assert x("!?foo?") == "grep -n foo src/main.ex | less"
    assert x("echo a !#") == "echo a echo a "
    assert x("!nope") == {:error, "!nope: event not found"}
    assert x("!99") == {:error, "!99: event not found"}
    assert x("!!", []) == {:error, "!!: event not found"}
  end

  test "words: $ ^ * 0 N X-Y X* X- %, and quoted words stay whole" do
    assert x("vi !$") == "vi /tmp/backup/notes.old.txt"
    assert x("vi !^") == "vi /home/me/notes.txt"
    assert x("echo !*") == "echo /home/me/notes.txt /tmp/backup/notes.old.txt"
    assert x("!!:0") == "cp"
    assert x("echo !-2:2") == "echo foo"
    assert x("echo !-2:1-2") == "echo -n foo"
    assert x("echo !-2:2*") == "echo foo src/main.ex | less"
    assert x("echo !-2:-1") == "echo grep -n"
    assert x("echo !-2:1-") == "echo -n foo src/main.ex |"
    assert x("echo !-3:2") == "echo \"two words\""
    assert x("echo !git:3") == "echo 'first try'"
    assert x("echo !?main?:%") == "echo src/main.ex"
    assert x("echo !!:9") == {:error, ":9-9: bad word specifier"}
    assert History.words("a 'b c' d|e && f>g") == ["a", "'b c'", "d", "|", "e", "&&", "f", ">", "g"]
  end

  test "modifiers: h t r e u l q x, and several in a row" do
    assert x("cd !$:h") == "cd /tmp/backup"
    assert x("echo !$:t") == "echo notes.old.txt"
    assert x("echo !$:r") == "echo /tmp/backup/notes.old"
    assert x("echo !$:e") == "echo txt"
    assert x("echo !$:t:r:r") == "echo notes"
    assert x("echo !-5:0:u") == "echo LS"
    assert x("echo !git:0:u:l") == "echo git"
    assert x("echo !-2:2:q") == "echo 'foo'"
    assert x("echo !-5:*:x") == "echo '-la' '/etc'"
  end

  test ":s and :gs (any delimiter, & is the old text), :& and g&, :p prints instead" do
    assert x("!!:s/notes/todo/") == "cp /home/me/todo.txt /tmp/backup/notes.old.txt"
    assert x("!!:gs/notes/todo/") == "cp /home/me/todo.txt /tmp/backup/todo.old.txt"
    assert x("!!:as/notes/todo/") == "cp /home/me/todo.txt /tmp/backup/todo.old.txt"
    assert x("!!:s|/tmp|/var|") == "cp /home/me/notes.txt /var/backup/notes.old.txt"
    assert x("!!:s/notes/&-v2/") == "cp /home/me/notes-v2.txt /tmp/backup/notes.old.txt"
    # (the last delimiter may be left out at the end)
    assert x("!!:s/home/house") == "cp /house/me/notes.txt /tmp/backup/notes.old.txt"
    assert {:ok, "cp /home/me/todo.txt /tmp/backup/todo.old.txt", %{print: true}} = History.expand("!!:gs/notes/todo/:p", @history)
    assert x("!!:s/zzz/y/") == {:error, ":szzzy: substitution failed"}
    # :& and g& reuse the last replacement, from an earlier line too
    {:ok, _, %{last: last}} = History.expand("!!:s/notes/todo/", @history)
    assert x("!!:&", @history, last) == "cp /home/me/todo.txt /tmp/backup/notes.old.txt"
    assert x("!!:g&", @history, last) == "cp /home/me/todo.txt /tmp/backup/todo.old.txt"
    assert x("!!:s//memo/", @history, last) == "cp /home/me/memo.txt /tmp/backup/notes.old.txt"
    assert x("!!:&") == {:error, ":&: no previous substitution"}
    # on a word
    assert x("vi !$:s/old/new/") == "vi /tmp/backup/notes.new.txt"
  end

  test "^old^new^: quick substitution of the last command (the rest kept, modifiers too)" do
    assert x("^notes^todo^") == "cp /home/me/todo.txt /tmp/backup/notes.old.txt"
    assert x("^notes^todo") == "cp /home/me/todo.txt /tmp/backup/notes.old.txt"
    assert x("^backup^archive^ -v") == "cp /home/me/notes.txt /tmp/archive/notes.old.txt -v"
    assert {:ok, _, %{print: true}} = History.expand("^notes^todo^:p", @history)
    assert x("^zzz^y^") == {:error, ":szzzy: substitution failed"}
    # (a ^ alone isn't one)
    assert x("^") == "^"
  end

  test "left alone: single quotes, a backslash, ! before a space, = or (, and at the end" do
    assert {:ok, "echo '!!'", %{changed: false}} = History.expand("echo '!!'", @history)
    assert x("echo \\!!") == "echo \\!!"
    assert x("echo hi !") == "echo hi !"
    assert x("[ ! -e x ]") == "[ ! -e x ]"
    assert x("a!=b") == "a!=b"
    assert x("echo \"!!\"") == "echo \"cp /home/me/notes.txt /tmp/backup/notes.old.txt\""
    assert {:ok, "ls", %{changed: false}} = History.expand("ls", @history)
  end
end
