defmodule Lepton.ShellTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Shell.Parser

  describe "parser" do
    test "words, quotes and escapes" do
      assert {:ok, {:list, [{{:pipeline, false, [{:simple, [], words, []}]}, :fg}]}} = Parser.parse(~s(echo 'a b' "c $X" d\\ e))
      assert length(words) == 4
    end

    test "pipelines, lists and redirections" do
      {:ok, {:list, items}} = Parser.parse("a | b && c || d; e > out 2>&1 &")
      assert length(items) == 2
      assert [{{:and_or, {:pipeline, false, [_, _]}, [{:and, _}, {:or, _}]}, :fg}, {{:pipeline, false, [{:simple, [], _, redirs}]}, :bg}] = items
      assert [{:out, 1, _}, {:dup, 2, 1}] = redirs
    end

    test "incomplete input is reported" do
      assert {:error, :incomplete} = Parser.parse("echo 'unterminated")
      assert {:error, :incomplete} = Parser.parse("if true; then")
      assert {:error, :incomplete} = Parser.parse("ls |")
    end

    test "alias expansion of the command word" do
      {:ok, {:list, [{{:pipeline, false, [{:simple, [], words, []}]}, :fg}]}} = Parser.parse("l /tmp", %{"l" => "ls -lah"})
      assert Enum.map(words, &Parser.literal/1) == ["ls", "-lah", "/tmp"]
    end
  end

  describe "execution" do
    test "echo, pipes and exit status" do
      assert {"hello world\n", 0} = sh("echo hello world")
      assert {"3\n", 0} = sh("printf 'a\\nb\\nc\\n' | wc -l | tr -d ' '")
      assert {_, 1} = sh("false")
      assert {"yes\n", 0} = sh("false || echo yes")
      assert {"", 1} = sh("false && echo no")
      assert {"1\n", 0} = sh("false; echo $?")
    end

    test "variables and expansions" do
      assert {"bar baz\n", 0} = sh("FOO=bar; echo $FOO baz")
      assert {"default\n", 0} = sh("echo ${UNSET:-default}")
      assert {"3\n", 0} = sh("X=abc; echo ${#X}")
      assert {"inner\n", 0} = sh("echo $(echo inner)")
      # unset: gone from the shell and what it runs; `unset $X` (a value, not a name) is an error.
      assert {"[]\n", _} = sh("unset TMUX; echo \"[$TMUX]\"; env | grep TMUX", env: %{"TMUX" => "x"})
      t = %{"TMUX" => "/tmp/tmux-0/default,1,main"}
      assert {"1 [/tmp/tmux-0/default,1,main]\n", 0} = sh("unset $TMUX 2>/dev/null; echo \"$? [$TMUX]\"", env: t)
      assert {"lsh: unset: `/tmp/tmux-0/default,1,main': not a valid identifier\n", _} = sh("unset $TMUX 2>&1", env: t)
      assert {"a b c\n", 0} = sh("for i in a b c; do printf \"$i \"; done; echo | tr -d '\\n'; echo") |> then(fn {o, s} -> {String.trim_leading(o) |> String.replace(" \n", "\n"), s} end)
    end

    test "control flow" do
      assert {"yes\n", 0} = sh("if test 1 -eq 1; then echo yes; else echo no; fi")
      assert {"no\n", 0} = sh("if [ a = b ]; then echo yes; else echo no; fi")
      assert {"0\n1\n2\n", 0} = sh("i=0; while [ $i -lt 3 ]; do echo $i; i=$(expr $i + 1); done")
    end

    test "redirections to files and here-strings" do
      dir = tmp_dir()
      assert {"", 0} = sh("echo one > f.txt; echo two >> f.txt", cwd: dir)
      assert File.read!(Path.join(dir, "f.txt")) == "one\ntwo\n"
      assert {"two\n", 0} = sh("grep tw < f.txt", cwd: dir)
      assert {"HELLO\n", 0} = sh("tr a-z A-Z <<< hello", cwd: dir)
      assert {"", 0} = sh("ls nonexistent 2> err.txt; true", cwd: dir)
      assert File.read!(Path.join(dir, "err.txt")) =~ "cannot access"
    end

    test "globbing and tilde" do
      dir = tmp_dir()
      for f <- ~w(a.ex b.ex c.txt), do: File.write!(Path.join(dir, f), "")
      assert {"a.ex b.ex\n", 0} = sh("echo *.ex", cwd: dir)
      {out, 0} = sh("echo ~", cwd: dir, home: "/home/x")
      assert out == "/home/x\n"
      # (only at a word's start, or after = or :; git's HEAD~1 is itself)
      assert {"/home/x/a HEAD~1 a~b X=/home/x/y /p:~/z\n", 0} = sh("echo ~/a HEAD~1 a~b X=~/y /p:~/z", cwd: dir, home: "/home/x")
      # As bash: after = and : only in an assignment (NAME=...); host:~ is the other machine's (rsync, scp).
      assert {"neo:~/x user@host:~ P=a:/home/x/b --prefix=~/z ~/e:~/f /home/x/e:~/f a=x=~/j 1a=~/h\n", 0} =
               sh("echo neo:~/x user@host:~ P=a:~/b --prefix=~/z '~/e:~/f' ~/e:~/f a=x=~/j 1a=~/h", cwd: dir, home: "/home/x")
      assert {"a:/home/x/i /home/x/k\n", 0} = sh("A=a:~/i; B=~/k; echo $A $B", cwd: dir, home: "/home/x")
    end

    test "globbing: classes, dot files, paths kept as written, quoted characters literal, **" do
      dir = tmp_dir()
      File.mkdir_p!(Path.join(dir, "sub/deep"))
      File.mkdir_p!(Path.join(dir, "other"))
      for f <- ["a.txt", "b.txt", "c.md", ".hidden", "._mac.jpg", "sp ace.txt", "*.txt", "[x].txt", "sub/d.txt", "sub/deep/e.txt", "other/f.md"],
          do: File.write!(Path.join(dir, f), "")

      g = fn cmd -> elem(sh(cmd, cwd: Path.join(dir, "sub")), 0) end
      e = fn cmd -> elem(sh(cmd, cwd: dir), 0) end
      assert e.("echo *.txt") == "*.txt [x].txt a.txt b.txt sp ace.txt\n"
      assert e.("echo ./*.md") == "./c.md\n"
      assert g.("echo ../*.md ../other/*") == "../c.md ../other/f.md\n"
      assert e.("echo [ab].txt; echo [!ab]?txt; echo [^a-b]*.txt") == "a.txt b.txt\n*.txt\n*.txt [x].txt sp ace.txt\n"
      assert e.("echo [[:lower:]].txt") == "a.txt b.txt\n"
      # dot files only for a pattern that starts with a dot
      assert e.("echo .*") == "._mac.jpg .hidden\n"
      assert e.("echo ._*") == "._mac.jpg\n"
      refute e.("echo *") =~ "hidden"
      # quoted characters are themselves
      assert e.(~S(echo "*".txt '[x]'.txt \*.txt)) == "*.txt [x].txt *.txt\n"
      assert e.(~S(echo "sp "*)) == "sp ace.txt\n"
      # nothing matching: the word as written
      assert e.("echo *.none") == "*.none\n"
      assert e.("echo */") == "other/ sub/\n"
      assert e.("echo */*.txt") == "sub/d.txt\n"
      assert e.("echo **/*.txt") == "*.txt [x].txt a.txt b.txt sp ace.txt sub/d.txt sub/deep/e.txt\n"
      assert e.("echo #{dir}/sub/*.txt") == "#{dir}/sub/d.txt\n"
      # a pattern in a variable stays as it is (zsh's way; bash would glob it)
      assert e.("p='*.md'; echo $p \"$p\"") == "*.md *.md\n"
      # each match one argument, spaces and all
      assert e.("for f in sp*; do echo \"[$f]\"; done") == "[sp ace.txt]\n"
    end

    test "brace expansion: lists, sequences, nesting; quoted braces and {} left alone" do
      assert {"a b c\n", 0} = sh("echo {a,b,c}")
      assert {"x1y x2y\n", 0} = sh("echo x{1,2}y")
      assert {"a1 a2 b1 b2\n", 0} = sh("echo {a,b}{1,2}")
      assert {"a b1 b2\n", 0} = sh("echo {a,b{1,2}}")
      assert {"1 2 3 4 5\n", 0} = sh("echo {1..5}")
      assert {"5 3 1\n", 0} = sh("echo {5..1..2}")
      assert {"08 09 10\n", 0} = sh("echo {08..10}")
      assert {"a b c\n", 0} = sh("echo {a..c}")
      assert {"{a,b} {} {x} {1..}\n", 0} = sh(~S(echo "{a,b}" {} {x} {1..}))
      assert {"file.bak file.txt\n", 0} = sh("echo file.{bak,txt}")
      dir = tmp_dir()
      assert {"", 0} = sh("mkdir -p p/{one,two}", cwd: dir)
      assert File.dir?(Path.join(dir, "p/one")) and File.dir?(Path.join(dir, "p/two"))
      # braces, then globbing
      assert {"p/one p/two\n", 0} = sh("echo p/{o,t}*", cwd: dir)
    end

    test "builtins change shell state" do
      dir = tmp_dir()
      File.mkdir_p!(Path.join(dir, "sub"))
      assert {out, 0} = sh("cd sub && pwd", cwd: dir)
      assert String.ends_with?(String.trim(out), "/sub")
      assert {"hi\n", 0} = sh("alias hi='echo hi'; eval hi")
      assert {"bar\n", 0} = sh("export FOO=bar; printenv FOO")
    end

    test "background jobs and wait" do
      assert {out, 0} = sh("sleep 0.1 & wait; echo done")
      assert out =~ "done"
    end

    test "a closed pipe stops the writer (SIGPIPE)" do
      assert {"y\ny\n", 0} = sh("yes | head -n 2")
    end

    test "command not found" do
      assert {_, 127} = sh("definitely-not-a-command")
    end
  end

  describe "zshrc import" do
    @tag :dotfiles
    test "aliases from the user's zshrc, Linux branch only" do
      entries = Lepton.Shell.Zshrc.parse(File.read!(Path.join(dotfiles_home(), ".zshrc")))
      aliases = for {:alias, k, v} <- entries, into: %{}, do: {k, v}
      assert aliases["l"] == "ls -lah"
      assert aliases["gc"] == "git commit -m"
      # Linux branch of the OS conditional, not the macOS one
      assert aliases["open"] == "xdg-open"
      # EDITOR=vim becomes an alias to Lepton's editor
      assert aliases["vim"] == "le"
      assert {:setopt, "interactive_comments", true} in entries
    end

    test "conditional blocks" do
      text = """
      if [[ "x$OS" == "xOSX" ]]
      then
          alias mac=yes
      else
          alias linux=yes
      fi
      alias always=yes
      """

      aliases = for {:alias, k, _} <- Lepton.Shell.Zshrc.parse(text), do: k
      assert "linux" in aliases and "always" in aliases
      refute "mac" in aliases
    end
  end

  describe "prompt" do
    test "starship format language" do
      out = Lepton.Shell.Prompt.render_format("[$user]($style) on [x](bold blue) ($missing)", fn
        "user" -> "root"
        "style" -> "green"
        _ -> ""
      end, false)

      assert out == "root on x "
    end

    # A suggestion that ends the line at the last column: each edit (Ctrl-K
    # after the first word, typing) used to erase one more line above the
    # prompt, in tmux and Photon's terminal (their screen dropped the wrap
    # pending at the suggestion's colour reset).
    test "a line (with its suggestion) filling the row: edits keep the lines above" do
      {:ok, tty} = Lepton.TTY.start(backend: {Lepton.TTY.Capture, nil})
      ctx = %Lepton.Ctx{cwd: "/", env: %{"TERM" => "xterm"}, tty: tty, stdin: tty, stdout: tty, stderr: tty}
      shell = Lepton.Shell.new(ctx)
      long = "echo " <> String.duplicate("a", 73)
      line = Task.async(fn -> Lepton.Shell.LineEditor.read(%{shell | history: [long]}, "\nabove the prompt\n❯ ") end)
      Process.sleep(100)
      for k <- ["echo a", "\e[D", "\v", "\x7f", "b", "\x7f", "c"], do: (Lepton.TTY.input(tty, k); Process.sleep(60))

      {_, agent} = :sys.get_state(tty).backend
      scr = Lepton.Screen.new(24, 80) |> Lepton.Screen.feed("top line\r\n" <> Lepton.TTY.Capture.output(agent))
      assert ["top line", "", "above the prompt", "❯ echoc"] = scr |> Lepton.Screen.text() |> String.split("\n")
      assert {scr.x, scr.y} == {7, 3}
      Lepton.TTY.input(tty, "\x03")
      Task.await(line)
    end

    test "Ctrl-L clears the screen and draws the whole prompt again, its line above the input's too" do
      {:ok, tty} = Lepton.TTY.start(backend: {Lepton.TTY.Capture, nil})
      ctx = %Lepton.Ctx{cwd: "/", env: %{"TERM" => "xterm", "NO_COLOR" => "1"}, tty: tty, stdin: tty, stdout: tty, stderr: tty}
      shell = Lepton.Shell.new(ctx)
      line = Task.async(fn -> Lepton.Shell.LineEditor.read(shell, "\nroot on lepton in ~\n> ") end)
      Process.sleep(100)
      for k <- ["echo old", "\f", "x", "\r"], do: (Lepton.TTY.input(tty, k); Process.sleep(80))
      assert Task.await(line) == {:ok, "echo oldx"}

      {_, agent} = :sys.get_state(tty).backend
      out = Lepton.TTY.Capture.output(agent)
      after_clear = out |> String.split("\e[H\e[2J") |> List.last()
      # as `clear` leaves it: the blank line, the host line, the input
      assert ["", "root on lepton in ~", "> echo oldx" | _] = Lepton.Screen.new(24, 80) |> Lepton.Screen.feed("\e[H\e[2J" <> after_clear) |> Lepton.Screen.text() |> String.split("\n")
    end
  end

  describe "arithmetic and loop control" do
    test "$((...)) integer arithmetic" do
      assert {"14 20 3 1 -3 1 1\n", 0} = sh("echo $((2 + 3 * 4)) $(( (2+3)*4 )) $((7 / 2)) $((7 % 3)) $((-5 + 2)) $((3 > 2 && 1)) $((!0))")
      assert {"x*2=12 7\n", 0} = sh(~s|x=6; echo "x*2=$((x * 2))" $(($x+1))|)
      assert {"0 1 2\n", 0} = sh("i=0; s=; while [ $i -lt 3 ]; do s=\"$s $i\"; i=$((i+1)); done; echo $s")
    end

    test "$((...)) expands command substitutions and nested arithmetic first" do
      assert {"3\n", 0} = sh("echo $(( $(echo 1) + $(echo 2) ))")
      assert {"3 10 -4\n", 0} = sh(~s|echo "$(( `echo 1` + 2 ))" $(( $(( 2 + 3 )) * 2 )) $(( $(echo 2) * $(echo -2) ))|)
      assert {"2 7\n", 0} = sh(~s|set -- a b; x=5; echo $(( $# )) $(( ${x} + $(echo 2) ))|)
      assert {"6\n", 0} = sh("n=3; echo $(( $(echo $n) * 2 ))")
    end

    test "break and continue, including nested levels" do
      assert {"once\nafter\n", 0} = sh("while true; do echo once; break; done; echo after")
      assert {"1\n3\n", 0} = sh("for i in 1 2 3; do if [ $i = 2 ]; then continue; fi; echo $i; done")
      assert {"a1\nb1\n", 0} = sh("for i in a b; do for j in 1 2 3; do if [ $j = 2 ]; then continue 2; fi; echo $i$j; done; done")
      assert {"a1\ndone\n", 0} = sh("for i in a b; do for j in 1 2; do echo $i$j; break 2; done; done; echo done")
      assert {"still\n", 0} = sh("break; echo still")
    end
  end

  describe "highlighting" do
    test "every command word is checked, also after pipes and lists" do
      shell = Lepton.Shell.new(%Lepton.Ctx{cwd: "/", env: %{"PATH" => "/nonexistent"}})
      hl = &Lepton.Shell.LineEditor.highlight(&1, shell, true)
      green = &("\e[32m" <> &1 <> "\e[0m")
      red = &("\e[31m" <> &1 <> "\e[0m")

      assert hl.("echo hi | nosuchcmd") =~ red.("nosuchcmd")
      assert hl.("echo hi | grep h") =~ green.("grep")
      assert hl.("echo hi|nosuchcmd") =~ red.("nosuchcmd")
      assert hl.("true && nosuch1 || echo; nosuch2") |> then(&(&1 =~ red.("nosuch1") and &1 =~ green.("echo") and &1 =~ red.("nosuch2")))
      assert hl.("nosuchcmd | echo") =~ red.("nosuchcmd")
      assert hl.("echo 'a | b'") =~ "\e[33m'a | b'\e[0m"
    end
  end

  describe "commands of several lines" do
    # The line editor on a terminal whose output a Screen interprets: what it returns, and what shows.
    defp edit(history, inputs) do
      {:ok, tty} = Lepton.TTY.start(backend: {Lepton.TTY.Capture, nil})
      shell = Lepton.Shell.new(%Lepton.Ctx{cwd: "/", env: %{"PATH" => "/nonexistent", "TERM" => "xterm-256color"}, tty: tty, stdin: tty, stdout: tty, stderr: tty})
      line = Task.async(fn -> Lepton.Shell.LineEditor.read(%{shell | history: history}, "$ ") end)
      Process.sleep(100)
      for input <- inputs, do: (Lepton.TTY.input(tty, input); Process.sleep(80))
      {line, screen_of(tty), tty}
    end

    defp screen_of(tty) do
      {_, agent} = :sys.get_state(tty).backend
      Lepton.Screen.new(24, 80) |> Lepton.Screen.feed(Lepton.TTY.Capture.output(agent))
    end

    test "Shift+Enter (ESC RET) and pastes put lines in the command; Return runs them together" do
      {line, _, _} = edit([], ["ls", "\e\r", "j", "\r"])
      assert Task.await(line, 5000) == {:ok, "ls\nj"}
      {line, screen, _} = edit([], [Lepton.Keys.encode({:paste, "echo a\r\necho b"}), "\r"])
      assert Task.await(line, 5000) == {:ok, "echo a\necho b"}
      assert Lepton.Screen.row_text(screen, 0) =~ "$ echo a" and Lepton.Screen.row_text(screen, 1) == "echo b"
    end

    # A mark (or a non-joiner) goes on the letter before it, so the cursor
    # moves no further: the next letters went one place too far right.
    test "marks typed in the middle of the line" do
      {line, _, _} = edit([], ["XY", "\e[D", "ی", "\u200C", "خ", "ब", "ा", "त", "\r"])
      assert Task.await(line, 5000) == {:ok, "Xی\u200CخबातY"}
    end

    # Such a command in history used to be suggested across lines, and the
    # cursor and every redraw after it landed a line too low.
    test "one in history is suggested on the line being typed, by its first line; → takes all of it" do
      {line, screen, tty} = edit(["ls\nj"], ["l"])
      assert Lepton.Screen.row_text(screen, 0) == "$ ls…" and Lepton.Screen.row_text(screen, 1) == ""
      assert {screen.x, screen.y} == {3, 0}
      # Typing on redraws in place: still one line, the cursor after what's typed.
      Lepton.TTY.input(tty, "s")
      Process.sleep(80)
      screen = screen_of(tty)
      assert Lepton.Screen.row_text(screen, 0) == "$ ls…" and Lepton.Screen.row_text(screen, 1) == ""
      assert {screen.x, screen.y} == {4, 0}
      # → takes the whole command.
      Lepton.TTY.input(tty, "\e[C\r")
      assert Task.await(line, 5000) == {:ok, "ls\nj"}
    end
  end

  describe "completion" do
    # TAB in the line editor; the line it returns.
    defp complete(typed, cwd) do
      {:ok, tty} = Lepton.TTY.start(backend: {Lepton.TTY.Capture, nil})
      shell = Lepton.Shell.new(%Lepton.Ctx{cwd: cwd, env: %{"PATH" => "/nonexistent", "TERM" => "xterm", "NO_COLOR" => "1"}, tty: tty, stdin: tty, stdout: tty, stderr: tty})
      line = Task.async(fn -> Lepton.Shell.LineEditor.read(shell, "$ ") end)
      Process.sleep(100)
      Lepton.TTY.input(tty, typed <> "\t")
      Process.sleep(100)
      Lepton.TTY.input(tty, "\r")
      Task.await(line, 5000)
    end

    test "paths: in /, in a directory, and relative (a directory gets its slash, a file a space)" do
      dir = tmp_dir("complete")
      File.mkdir_p!(Path.join(dir, "sub/inner"))
      File.write!(Path.join(dir, "sub/notes.txt"), "")

      # The directory part is "/": "/us" was "/ussr/" (one letter too many).
      assert complete("l /us", "/") == {:ok, "l /usr/"}
      assert complete("l #{dir}/su", "/") == {:ok, "l #{dir}/sub/"}
      assert complete("l sub/i", dir) == {:ok, "l sub/inner/"}
      assert complete("l sub/no", dir) == {:ok, "l sub/notes.txt "}
      assert complete("l ./su", dir) == {:ok, "l ./sub/"}
    end

    test "nothing starting with it: names containing it, in any case, the word replaced" do
      dir = tmp_dir("complete-fuzzy")
      File.mkdir_p!(Path.join(dir, "proj/lib/word_quiz_web"))
      File.mkdir_p!(Path.join(dir, "proj/lib/word_quiz"))
      File.write!(Path.join(dir, "proj/lib/word_quiz.ex"), "")
      File.write!(Path.join(dir, "proj/README.md"), "")
      File.write!(Path.join(dir, "proj/My Notes.txt"), "")
      File.write!(Path.join(dir, "proj/.secret_web"), "")

      # the example: ../word-quiz/lib/web, Tab
      assert complete("l ../proj/lib/web", Path.join(dir, "proj")) == {:ok, "l ../proj/lib/word_quiz_web/"}
      assert complete("l proj/lib/web", dir) == {:ok, "l proj/lib/word_quiz_web/"}
      # any case; a file gets its space; quoted afresh
      assert complete("cat proj/readme", dir) == {:ok, "cat proj/README.md "}
      assert complete("cat proj/notes", dir) == {:ok, ~S"cat proj/My\ Notes.txt "}
      assert complete(~S|cat "proj/notes|, dir) == {:ok, ~S"cat proj/My\ Notes.txt "}
      # several: what they share, when it still holds the part typed (quiz)
      assert complete("l proj/lib/quiz", dir) == {:ok, "l proj/lib/word_quiz"}
      # a name starting with it still wins: nothing else is offered
      assert complete("l proj/lib/word_quiz_", dir) == {:ok, "l proj/lib/word_quiz_web/"}
      # hidden names only when the part starts with a dot; nothing: the word stays
      assert complete("l proj/zzz", dir) == {:ok, "l proj/zzz"}
      assert complete("l proj/secret", dir) == {:ok, "l proj/secret"}
      # commands too: no command starts with "hoami"
      assert complete("hoami", dir) == {:ok, "whoami "}
      assert Lepton.Shell.LineEditor.contains?("word_quiz_web", "WEB")
    end

    test "names with spaces and quotes: escaped as typed, or inside the open quote" do
      dir = tmp_dir("complete-spaces")
      File.mkdir_p!(Path.join(dir, "My Documents"))
      File.write!(Path.join(dir, "My Documents/a b's.txt"), "")
      File.write!(Path.join(dir, "only one.txt"), "")

      assert complete("cat on", dir) == {:ok, ~S"cat only\ one.txt "}
      assert complete("cat My", dir) == {:ok, ~S"cat My\ Documents/"}
      assert complete(~S"cat My\ Documents/a", dir) == {:ok, ~S"cat My\ Documents/a\ b\'s.txt "}
      assert complete(~S|cat "My Doc|, dir) == {:ok, ~S|cat "My Documents/|}
      assert complete(~S|cat "My Documents/a|, dir) == {:ok, ~S|cat "My Documents/a b's.txt" |}
      assert complete("cat 'on", dir) == {:ok, "cat 'only one.txt' "}
      assert complete("cat 'My Documents/a", dir) == {:ok, ~S"cat 'My Documents/a b'\''s.txt' "}
      # What lsh reads back is the file's name.
      assert {:ok, {:list, [{{:pipeline, false, [{:simple, [], [_, word], []}]}, :fg}]}} = Lepton.Shell.Parser.parse(~S"cat My\ Documents/a\ b\'s.txt")
      assert word == [lit: "My", sq: " ", lit: "Documents/a", sq: " ", lit: "b", sq: "'", lit: "s.txt"]
      assert Lepton.Shell.LineEditor.last_word(~S"ls x | cat a\ b") == {"ls x | cat ", "a b", nil}
    end

    test "names with glob characters, braces and a leading ~ come back escaped, and lsh reads them back as the name" do
      dir = tmp_dir("complete-glob")
      for f <- ["[draft] *notes*.txt", "what?.md", "{a,b}.txt", "~tilde", "x#y!z.txt"], do: File.write!(Path.join(dir, f), "hi")
      # (an unclosed [ is no pattern: the name completes)
      assert {:ok, line} = complete("cat [d", dir)
      assert line == ~S"cat [draft\]\ \*notes\*.txt "
      assert {"hi", 0} = sh(line, cwd: dir)
      assert complete(~S"cat \[d", dir) == {:ok, ~S"cat \[draft\]\ \*notes\*.txt "}
      assert complete("cat wh", dir) == {:ok, ~S"cat what\?.md "}
      assert complete(~S"cat \{", dir) == {:ok, ~S"cat \{a,b\}.txt "}
      assert complete("cat x", dir) == {:ok, ~S"cat x\#y\!z.txt "}
      assert complete(~S|cat "[d|, dir) == {:ok, ~S|cat "[draft] *notes*.txt" |}
      assert complete("cat '{", dir) == {:ok, "cat '{a,b}.txt' "}
      # and each reads back as the file
      for {:ok, line} <- [complete(~S"cat \[d", dir), complete("cat wh", dir), complete(~S"cat \{", dir), complete("cat x", dir), complete(~S|cat "[d|, dir)] do
        assert {"hi", 0} = sh(line, cwd: dir)
      end
      # a ~ that starts a name is escaped (unescaped, it's the home folder)
      File.mkdir_p!(Path.join(dir, "only"))
      File.write!(Path.join(dir, "only/~tilde"), "hi")
      assert complete("cat only/", dir) == {:ok, "cat only/~tilde "}
      assert complete("cat ", Path.join(dir, "only")) == {:ok, ~S"cat \~tilde "}
      assert {"hi", 0} = sh(~S"cat \~tilde", cwd: Path.join(dir, "only"))
    end

    test "Tab on a pattern puts the names it matches in its place, quoted" do
      dir = tmp_dir("complete-pattern")
      File.mkdir_p!(Path.join(dir, "sub"))
      for f <- ["a.txt", "b c.txt", "c.md", ".hidden.txt", "sub/d.txt"], do: File.write!(Path.join(dir, f), "")
      assert complete("rm *.txt", dir) == {:ok, ~S"rm a.txt b\ c.txt "}
      assert complete("rm ./*.md", dir) == {:ok, "rm ./c.md "}
      assert complete("rm .*.txt", dir) == {:ok, "rm .hidden.txt "}
      assert complete("rm s*/?.txt", dir) == {:ok, "rm sub/d.txt "}
      # quoted, the characters are the name's: nothing to expand, completed as names
      assert complete(~S"rm \*", dir) == {:ok, ~S"rm \*"}
      # nothing matching: the pattern stays
      assert complete("rm *.none", dir) == {:ok, "rm *.none"}
      home = tmp_dir("complete-home")
      File.write!(Path.join(home, "notes one.txt"), "")
      {:ok, tty} = Lepton.TTY.start(backend: {Lepton.TTY.Capture, nil})
      shell = Lepton.Shell.new(%Lepton.Ctx{cwd: dir, env: %{"HOME" => home, "PATH" => "/nonexistent", "TERM" => "xterm", "NO_COLOR" => "1"}, tty: tty, stdin: tty, stdout: tty, stderr: tty})
      line = Task.async(fn -> Lepton.Shell.LineEditor.read(shell, "$ ") end)
      Process.sleep(100)
      Lepton.TTY.input(tty, "cat ~/no*\t")
      Process.sleep(100)
      Lepton.TTY.input(tty, "\r")
      assert Task.await(line, 5000) == {:ok, ~S"cat ~/notes\ one.txt "}
    end
  end

  describe "history expansion, typed" do
    test "the expanded command is shown and run; :p shows it and keeps it without running it; an error runs nothing" do
      alias Lepton.TTY
      {:ok, tty} = TTY.start(backend: {Lepton.TTY.Capture, nil})
      dir = tmp_dir("histx")
      home = tmp_dir("histhome")
      env = %{"HOME" => home, "TERM" => "dumb", "NO_COLOR" => "1", "PATH" => "/bin", "XDG_STATE_HOME" => Path.join(home, ".state")}
      ctx = %Lepton.Ctx{cwd: dir, env: env, stdin: tty, stdout: tty, stderr: tty, tty: tty}
      shell = Task.async(fn -> Lepton.Shell.interactive(ctx) end)
      type = fn text -> Process.sleep(250); TTY.input(tty, text) end
      shown = fn -> {_, agent} = :sys.get_state(tty).backend; Lepton.TTY.Capture.output(agent) end

      type.("echo one two > a.txt\r")
      type.("^a.txt^b.txt^\r")
      type.("!!:gs/o/0/:p\r")
      type.("cat !$\r")
      type.("!nosuch\r")
      type.("touch c.txt\r")
      type.("exit\r")
      Task.await(shell, 10_000)

      assert File.read!(Path.join(dir, "a.txt")) == "one two\n"
      assert File.read!(Path.join(dir, "b.txt")) == "one two\n"
      out = shown.()
      # each expansion shown before it runs (the line editor's echo aside)
      assert out =~ "echo one two > b.txt\r\n"
      # :p: shown, not run (no file "b.txt" with 0s), but it's the last command now
      assert out =~ "ech0 0ne tw0 > b.txt\r\n"
      assert out =~ "cat b.txt"
      assert out =~ "lsh: !nosuch: event not found"
      assert File.exists?(Path.join(dir, "c.txt"))
    end
  end

  describe "set options" do
    # {stdout, stderr, status}
    defp sh3(src, opts \\ []) do
      {:ok, io} = StringIO.open("")
      {out, status} = sh(src, Keyword.put(opts, :stderr, io))
      {_, err} = StringIO.contents(io)
      {out, err, status}
    end

    test "set -e: a failure ends it, except in conditions, before && / ||, and after !" do
      assert {"a\n", 1} = sh("set -e; echo a; false; echo b")
      assert {"in\nafter\n", 0} = sh("set -e; if false; then echo no; fi; echo in; false || true; false && true; ! true; echo after")
      assert {"x\n", 0} = sh("set -e; while false; do :; done; echo x")
      # the last of a list counts
      assert {"", 1} = sh("set -e; true && false; echo no")
      # inside a group; set +e turns it off
      assert {"", 1} = sh("set -e; { false; echo no; }; echo no")
      assert {"y\n", 0} = sh("set -e; set +e; false; echo y")
      # a subshell's
      assert {"", 1} = sh("set -e; (false; echo no); echo no")
      assert {"e\n", 0} = sh("set -e; echo $-")
    end

    test "set -x: each command, expanded, after PS4, on standard error" do
      {out, err, 0} = sh3("set -x; X=world; echo \"hello $X\" 'a b' | cat; set +x; echo quiet")
      assert out == "hello world a b\nquiet\n"
      assert err =~ "+ X=world\n"
      assert err =~ "+ echo 'hello world' 'a b'\n"
      assert err =~ "+ cat\n"
      assert err =~ "+ set +x\n"
      refute err =~ "+ echo quiet"
      assert {_, ">> true\n" <> _, 0} = sh3("PS4='>> '; set -x; true")
    end

    test "set -u, set -o pipefail, set -f, set -C and >|, set -n, set -v" do
      {out, err, 1} = sh3("set -u; echo ${NOPE:-fine}; echo $NOPE; echo after")
      assert out == "fine\n" and err =~ "lsh: NOPE: unbound variable"
      assert {"0\n", 0} = sh("false | true; echo $?")
      assert {"1\n", 0} = sh("set -o pipefail; false | true; echo $?")
      assert {"3\n", 0} = sh("set -o pipefail; true | (exit 3) | true; echo $?")
      dir = tmp_dir("setopts")
      File.write!(Path.join(dir, "a.txt"), "")
      assert {"*.txt\n", 0} = sh("set -f; echo *.txt", cwd: dir)
      assert {"a.txt\n", 0} = sh("set -f; set +f; echo *.txt", cwd: dir)
      {_, err, _} = sh3("set -C; echo new > a.txt", cwd: dir)
      assert err =~ "cannot overwrite existing file" and File.read!(Path.join(dir, "a.txt")) == ""
      assert {"", 0} = sh("set -C; echo forced >| a.txt", cwd: dir)
      assert File.read!(Path.join(dir, "a.txt")) == "forced\n"
      assert {"", 0} = sh("set -C; echo b > b.txt", cwd: dir)
      assert {"", 0} = sh("lsh -n -c 'echo not run'")
      assert {"hi\n", err, 0} = sh3("lsh -v -c 'echo hi'")
      assert err =~ "echo hi\n"
    end

    test "set -euo pipefail together, set -o and +o listings, set -- and set ARGS, set alone, lsh's own flags" do
      assert {out, 0} = sh("set -euo pipefail; set -o")
      assert out =~ ~r/errexit\s+on\n/ and out =~ ~r/nounset\s+on\n/ and out =~ ~r/pipefail\s+on\n/ and out =~ ~r/xtrace\s+off\n/
      assert {out, 0} = sh("set -e; set +o")
      assert out =~ "set -o errexit\n" and out =~ "set +o xtrace\n"
      assert {"b a\n", 0} = sh("set -- b a; echo $1 $2")
      assert {"x y 2\n", 0} = sh("set -e x y; echo $1 $2 $#")
      assert {"0\n", 0} = sh("set -- a; set --; echo $#")
      assert {out, 0} = sh("FOO='a b'; set")
      assert out =~ "FOO='a b'\n"
      assert {_, err, 2} = sh3("set -k")
      assert err =~ "set: -k: invalid option"
      assert {_, 2} = sh("set -o bogus")
      assert {"a\n", 1} = sh("lsh -e -c 'echo a; false; echo b'")
      assert {"hi\n", "+ echo hi\n", 0} = sh3("lsh -x -c 'echo hi'")
      assert {"", 1} = sh("lsh -euo pipefail -c 'false | true; echo no'")
      assert {_, _, 2} = sh3("lsh -o nope -c true")
    end
  end

  describe "functions and trap" do
    defp sh3f(src, opts \\ []) do
      {:ok, io} = StringIO.open("")
      {out, status} = sh(src, Keyword.put(opts, :stderr, io))
      {_, err} = StringIO.contents(io)
      {out, err, status}
    end

    test "functions: both forms, their own arguments, return, local, recursion, in pipelines, type, unset -f" do
      assert {"hello world 2\n", 0} = sh("greet() { echo hello $1 $#; }; greet world x")
      assert {"hi\n", 0} = sh("function g { echo hi; }; g")
      assert {"hi\n", 0} = sh("function g() {\n  echo hi\n}\ng")
      # $1 back as it was after the call; $0 the shell's
      assert {"outer\n", 0} = sh("set -- outer; f() { :; }; f inner; echo $1")
      # return N, and the status of the last command otherwise
      assert {"3 no\n", 0} = sh("f() { return 3; echo after; }; f; echo $? no")
      assert {"1\n", 0} = sh("f() { false; }; f; echo $?")
      assert {"yes\n", 0} = sh("is_big() { [ $1 -gt 10 ]; }; if is_big 20; then echo yes; fi")
      assert {"even\n", 0} = sh("f() { for i in 1 2 3; do if [ $i = 2 ]; then return 0; fi; done; return 1; }; f && echo even")
      # local: back to its value after; a plain assignment stays
      assert {"in set\nglobal set\n", 0} = sh("X=global; f() { local X=in; Y=set; echo $X $Y; }; f; echo $X $Y")
      assert {"in\nglobal\n", 0} = sh("X=global; f() { local X=in; echo $X; }; f; echo $X")
      assert {"\n", 0} = sh("f() { local Z=1; }; f; echo $Z")
      # recursion
      assert {"120\n", 0} = sh("fact() { if [ $1 -le 1 ]; then echo 1; else local r=$(fact $(( $1 - 1 ))); echo $(( $1 * r )); fi; }; fact 5")
      # in a pipeline, with redirections
      assert {"HI\n", 0} = sh("up() { tr a-z A-Z; }; echo hi | up")
      dir = tmp_dir("funcs")
      assert {"", 0} = sh("f() { echo saved; }; f > out.txt", cwd: dir)
      assert File.read!(Path.join(dir, "out.txt")) == "saved\n"
      # a function before a command of the same name
      assert {"mine\n", 0} = sh("ls() { echo mine; }; ls")
      assert {"f is a shell function\n", 0} = sh("f() { :; }; type f")
      assert {_, err, 127} = sh3f("f() { :; }; unset -f f; f")
      assert err =~ "f"
      # return outside a function
      assert {_, err, 1} = sh3f("return 2")
      assert err =~ "can only `return' from a function"
      # return ends a sourced file
      File.write!(Path.join(dir, "lib.sh"), "echo one\nreturn 4\necho two\n")
      assert {"one\n4\n", 0} = sh(". ./lib.sh; echo $?", cwd: dir)
    end

    test "~/.zshrc's functions are defined (those lsh can read); macOS-only ones skipped" do
      home = tmp_dir("zshfuncs")
      File.write!(Path.join(home, ".zshrc"), """
      alias ll='ls -l'
      function bug {
          echo "gem $1"
      }
      mkcd() { mkdir -p "$1" && cd "$1"; }
      zshonly() {
        print -P "%F{red}${(U)1}%f"
      }
      if [[ "$OS" == "OSX" ]]; then
        macfn() { echo mac; }
      fi
      """)

      shell = Lepton.Shell.Zshrc.import(Lepton.Shell.new(%Lepton.Ctx{cwd: home, env: %{"HOME" => home}}), Path.join(home, ".zshrc"))
      assert Map.has_key?(shell.functions, "bug") and Map.has_key?(shell.functions, "mkcd")
      refute Map.has_key?(shell.functions, "macfn")
      assert shell.aliases["ll"] == "ls -l"
      assert {"gem rails\n", 0} = Lepton.Shell.capture("bug rails", shell)
    end

    test "trap: EXIT at the end (and on exit, set -e, in a subshell), ERR, - and '', -p and -l" do
      assert {"hi\nbye\n", 0} = sh("trap 'echo bye' EXIT; echo hi")
      assert {"bye\n", 3} = sh("trap 'echo bye' EXIT; exit 3; echo no")
      assert {"cleanup\n", 1} = sh("set -e; trap 'echo cleanup' EXIT; false; echo no")
      # the status is kept, unless the trap exits
      assert {"", 5} = sh("trap 'exit 5' EXIT; true")
      # a subshell: its own, not its parent's
      assert {"inner\nouter\n", 0} = sh("trap 'echo outer' EXIT; (trap 'echo inner' EXIT; true)")
      assert {"x\n", 0} = sh("trap 'echo no' EXIT; echo $(echo x); trap - EXIT")
      # ERR: after a failure, not in conditions
      assert {"failed 1\nfailed 1\n", 0} = sh("trap 'echo failed $?' ERR; false; if false; then :; fi; false || true; ! true; (exit 1); true")
      assert {"", 0} = sh("trap 'echo bye' EXIT; trap - EXIT")
      assert {out, 0} = sh("trap 'rm -f /tmp/x' EXIT INT; trap '' TERM; trap -p")
      assert out == "trap -- 'rm -f /tmp/x' EXIT\ntrap -- 'rm -f /tmp/x' INT\ntrap -- '' TERM\n"
      assert {out, 0} = sh("trap 'echo a' SIGINT 2; trap -p INT")
      assert out == "trap -- 'echo a' INT\n"
      assert {out, 0} = sh("trap -l")
      assert out =~ " 2) INT\n" and out =~ "15) TERM\n" and out =~ "ERR"
      assert {_, err, 1} = sh3f("trap 'x' BOGUS")
      assert err =~ "BOGUS: invalid signal specification"
    end

    test "trap TERM: kill doesn't end the shell, the trap runs; trap '' INT ignores C-c" do
      {:ok, tty} = Lepton.TTY.start(backend: {Lepton.TTY.Capture, nil})
      dir = tmp_dir("trapterm")
      ctx = %Lepton.Ctx{cwd: dir, env: %{"HOME" => dir, "PATH" => "/bin", "NO_COLOR" => "1"}, stdin: tty, stdout: tty, stderr: tty, tty: tty}
      me = self()

      task =
        Task.async(fn ->
          {pid, _beam, _ref} =
            Lepton.Proc.spawn("lsh-test", [tty: tty, monitor: true], fn pid ->
              send(me, {:shell_pid, pid})
              Lepton.Shell.run_string("trap 'echo caught > got-term' TERM; sleep 1; echo done > finished", cwd: dir, env: ctx.env, stdout: tty, stderr: tty)
            end)

          pid
        end)

      Task.await(task)
      assert_receive {:shell_pid, pid}, 2000
      Process.sleep(300)
      Lepton.Proc.signal(pid, :term)
      assert Enum.find_value(1..60, fn _ -> File.exists?(Path.join(dir, "finished")) || (Process.sleep(100) && nil) end)
      assert File.read!(Path.join(dir, "got-term")) == "caught\n"
    end
  end
end
