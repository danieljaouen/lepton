defmodule Lepton.KeyboardTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.{Accents, Hangul, Keyboard, TTY}
  alias Lepton.Wayland.{Keymap, Layouts}

  setup do
    System.put_env("LEPTON_STATE_DIR", tmp_dir("kbstate"))
    # From the defaults (the machine's own `caps ctrl` or `swap-alt on`
    # made the tests fail), and back to them after.
    :ok = Keyboard.reload()

    on_exit(fn ->
      System.delete_env("LEPTON_STATE_DIR")
      default_keyboard()
    end)
  end

  test "Hangul: 2-set keys compose syllables, a vowel takes the final consonant along, Backspace takes back a jamo" do
    for {keys, text} <- [
          {"dkssudgktpdy", "안녕하세요"},
          {"gksrnrdj", "한국어"},
          {"ekfrrk", "닭가"},
          {"ekfrk", "달가"},
          {"dhks", "완"},
          {"Rkcl", "까치"},
          {"dmlwk", "의자"},
          {"qnpfr", "뷁"},
          {"dlTek", "있다"},
          {"rr", "ㄱㄱ"},
          {"dkssud gktpdy", "안녕 하세요"}
        ],
        do: assert(Hangul.compose(keys) == text, keys)

    {s, "", "ㅎ"} = Hangul.type(Hangul.new(), "ㅎ")
    {s, "", "하"} = Hangul.type(s, "ㅏ")
    {s, "", "한"} = Hangul.type(s, "ㄴ")
    # 한 + ㅏ: the ㄴ starts the next syllable.
    assert {["ㄴ", "ㅏ"], "하", "나"} = Hangul.type(s, "ㅏ")
    assert Hangul.backspace(s) == {["ㅎ", "ㅏ"], "하"}
    assert Hangul.backspace([]) == nil
    assert Hangul.jamo("r") == "ㄱ" and Hangul.jamo("R") == "ㄲ" and Hangul.jamo("K") == "ㅏ" and Hangul.jamo("1") == nil
  end

  test "Pashto: every letter of its alphabet is on a key, in Lepton's windows and for other programs" do
    assert Keyboard.name("ps") == "Pashto" and Keyboard.native_name("ps") == "پښتو" and Keyboard.label(%{current: "ps"}) == "PS"
    {_, table} = Layouts.get("ps")
    typed = for {_, {a, b}} <- table, cp <- [a, b], do: cp
    alphabet = "ا آ ب پ ت ټ ث ج چ ح خ څ ځ د ډ ذ ر ړ ز ژ ږ س ش ښ ص ض ط ظ ع غ ف ق ک ګ ل م ن ڼ و ه ی ې ي ۍ ئ ء ؤ أ ۰ ۱ ۲ ۳ ۴ ۵ ۶ ۷ ۸ ۹ ، ؛ ؟ ؋"
    for <<cp::utf8>> <- String.split(alphabet), do: assert(cp in typed, <<cp::utf8>>)
    # the non-joiner too (Shift+b)
    assert 0x200C in typed
    assert Keymap.xkb(["us", "ps"]) =~ "symbols[Group2] = [ U0634, U069A ]"
  end

  test "Russian and Ukrainian: their whole alphabets, small and capital; Caps Lock types capitals" do
    for {id, name, native, letters} <- [
          {"ru", "Russian", "Русский", "абвгдеёжзийклмнопрстуфхцчшщъыьэюя"},
          {"uk", "Ukrainian", "Українська", "абвгґдеєжзиіїйклмнопрстуфхцчшщьюя'"}
        ] do
      assert Keyboard.name(id) == name and Keyboard.native_name(id) == native
      {_, table} = Layouts.get(id)
      typed = for {_, {a, b}} <- table, cp <- [a, b], into: "", do: <<cp::utf8>>
      for l <- String.graphemes(letters <> String.upcase(letters)), do: assert(typed =~ l, "#{id} #{l}")
    end

    {:ok, _} = Keyboard.set_sources(["us", "ru", "th"])
    # q is й; 2 stays 2 with Caps Lock, and Thai has no capitals
    assert Keymap.text(16, 0, 1) == "й" and Keymap.text(16, Keymap.shift(), 1) == "Й"
    assert Keymap.text(16, Keymap.caps(), 1) == "Й" and Keymap.text(16, Keymap.caps() + Keymap.shift(), 1) == "й"
    assert Keymap.text(3, Keymap.caps(), 1) == "2" and Keymap.text(16, Keymap.caps(), 2) == "ๆ"
    xkb = Keymap.xkb(["us", "ru", "th"])
    assert xkb =~ ~s(key <K16> { type[Group1] = "ALPHABETIC", type[Group2] = "ALPHABETIC", type[Group3] = "TWO_LEVEL", symbols[Group1] = [ q, Q ], symbols[Group2] = [ U0439, U0419 ])
    assert xkb =~ ~s(key <K3> { type[Group1] = "TWO_LEVEL", type[Group2] = "TWO_LEVEL")
  end

  test "Greek: its alphabet, small and capital; the tonos key composes ά ϊ ΐ, and is ; and : for le's commands" do
    assert Keyboard.name("el") == "Greek" and Keyboard.native_name("el") == "Ελληνικά" and Keyboard.label(%{current: "el"}) == "EL"
    {_, table} = Layouts.get("el")
    typed = for {_, {a, b}} <- table, cp <- [a, b], is_integer(cp), into: "", do: <<cp::utf8>>
    letters = "αβγδεζηθικλμνξοπρστυφχψως"
    for l <- String.graphemes(letters <> String.upcase(letters)), do: assert(typed =~ l, l)

    {:ok, _} = Keyboard.set_sources(["us", "el"])
    on_exit(fn -> Keyboard.set_sources(["us"]) end)
    sh = Keymap.shift()
    # a is α, w is ς (Σ with Caps Lock), q is the Greek question mark ;
    assert Keymap.text(30, 0, 1) == "α" and Keymap.text(17, Keymap.caps(), 1) == "Σ" and Keymap.text(16, 0, 1) == ";"
    # The key right of l is the tonos, with Shift the dialytika: dead keys.
    assert Keymap.dead_key(39, 0, 1) == "<dead_acute>" and Keymap.dead_key(39, sh, 1) == "<dead_diaeresis>"
    assert Keymap.text(39, 0, 1) == nil and Keymap.key_name(39, 0, 1) == nil
    assert Keymap.dead_key(39, 0, 0) == nil and Keymap.dead_key(39, Keymap.ctrl(), 1) == nil and Keymap.dead_key(30, 0, 1) == nil
    assert Keymap.xkb(["us", "el"]) =~ "symbols[Group2] = [ dead_acute, dead_diaeresis ]"

    # A terminal window composes them (Shift alone keeps the accent waiting).
    term = fn keys, commands? ->
      {dead, out} = Enum.reduce(keys, {nil, []}, fn {code, mods}, {d, acc} -> {d, ks} = Lepton.Photon.Term.typed(d, code, mods, 1, commands?); {d, acc ++ ks} end)
      {dead, out}
    end

    assert term.([{39, 0}, {30, 0}, {39, 0}, {42, sh}, {30, sh}, {39, sh}, {23, 0}], false) == {nil, ["ά", "Ά", "ϊ"]}
    # both marks, either order: ΐ ΰ; the key twice, or Space: the mark alone
    assert term.([{39, 0}, {39, sh}, {23, 0}, {39, sh}, {39, 0}, {21, 0}, {39, 0}, {39, 0}, {39, 0}, {57, 0}], false) == {nil, ["ΐ", "ΰ", "´", "´"]}
    assert term.([{39, 0}], false) == {"e", []}
    # Where le takes commands: the marks alone, which le reads as ; and :,
    # and q's ; as q.
    assert term.([{39, 0}, {39, sh}, {16, 0}, {16, sh}], true) == {nil, ["´", "¨", ";", ":"]}
    assert Lepton.Editor.Langmap.keys("´", "el") == [";"] and Lepton.Editor.Langmap.keys("¨", "el") == [":"]
    assert Lepton.Editor.Langmap.keys(";", "el") == ["q"] and Lepton.Editor.Langmap.keys(":", "el") == ["Q"]
    assert Lepton.Editor.Langmap.layout("´") == "el"
  end

  # (a keysym the generator didn't know left a key that typed nothing: Pashto's ه)
  test "no layout has a key that types nothing" do
    for id <- Layouts.ids(), {_, table} = Layouts.get(id), {code, {a, b}} <- table, do: assert(a != nil and b != nil, "#{id} #{code}")
  end

  test "input sources: set, use, next, kept in the state directory; layouts become XKB groups" do
    assert {:ok, %{sources: ["us", "ko", "th"], current: "us"}} = Keyboard.set_sources(["us", "ko", "th"])
    assert {:ok, %{current: "ko", native: true}} = Keyboard.next()
    assert {:ok, %{native: false}} = Keyboard.toggle_native()
    assert {:ok, %{current: "th", native: true}} = Keyboard.next()
    assert {:ok, %{current: "us"}} = Keyboard.next()
    assert {:ok, %{current: "th"}} = Keyboard.use("th")
    assert {:error, _} = Keyboard.use("hi")
    assert {:error, "unknown input source: xx" <> _} = Keyboard.set_sources(["us", "xx"])
    assert {:error, "at most 3 layouts" <> _} = Keyboard.set_sources(~w(us th hi ar he))
    assert File.read!(Path.join(System.get_env("LEPTON_STATE_DIR"), "keyboard")) == "sources us ko th\ncurrent th\n"

    # Korean types with the US keys: groups are US, then Thai.
    assert Keyboard.groups(["us", "ko", "th"]) == ["us", "th"]
    assert Keyboard.group(%{sources: ["us", "ko", "th"], current: "th"}) == 1
    assert Keyboard.group(%{sources: ["us", "ko", "th"], current: "ko"}) == 0
    assert Keyboard.group_layout(1) == "th"
    assert length(Keyboard.known()) == 3 + length(Layouts.ids())

    # Lepton's own windows: the group's character, but Ctrl+key is still the US one.
    assert Keymap.key_name(16, 0, 1) == "ๆ"
    assert Keymap.key_name(16, Keymap.shift(), 1) == "๐"
    assert Keymap.key_name(16, Keymap.ctrl(), 1) == "C-q"
    assert Keymap.key_name(28, 0, 1) == "RET"

    xkb = Keymap.xkb(Keyboard.groups(["us", "ko", "th", "ar"]))
    assert xkb =~ ~s(name[Group2] = "Thai";)
    assert xkb =~ ~s(name[Group3] = "Arabic";)
    assert xkb =~ ~s(key <K16> { type[Group1] = "ALPHABETIC", type[Group2] = "TWO_LEVEL", type[Group3] = "TWO_LEVEL", symbols[Group1] = [ q, Q ], symbols[Group2] = [ U0E46, U0E50 ], symbols[Group3] = [ U0636, U064E ] };)
    # Keys only US has (Escape, the modifiers) are the same in every group.
    assert xkb =~ ~s(key <K1> { type = "ONE_LEVEL", [ Escape ] };)
  end

  test "the classic taskbar: a keyboard and the source in use; its menu, each source in its own language, picks one (adding it)" do
    alias Lepton.Photon.WM.Classic
    Keyboard.set_sources(["us"])
    s = Classic.init(1024, 768, [{0, 0, 1024, 768}])
    # Always there (to add a source), with what it types.
    x = Classic.tray(s).keyboard
    assert is_integer(x) and Keyboard.label(Keyboard.state()) == "EN"

    Keyboard.set_sources(["us", "ko"])
    assert {:handled, s, []} = Classic.click(s, [], {x + 4, 768 - 10}, 0x110, false)
    assert s.keyboard
    assert Enum.any?(Classic.layers(s, []) |> Tuple.to_list() |> List.flatten(), &(&1.w == 220))

    # The sources in use first, then the others; by their own names.
    %{rows: rows, added: ["us", "ko"]} = Classic.keyboard_layout(s)
    assert Enum.map(rows, &elem(&1, 0)) == ["us", "ko" | Enum.map(Keyboard.known(), &elem(&1, 0)) -- ["us", "ko"]]
    assert Enum.map(~w(us ko ja he ar th), &Keyboard.native_name/1) == ["English", "한국어", "日本語", "עברית", "العربية", "ไทย"]

    # Hebrew, not one of them yet: Photon gets {:keyboard, "he"} (Keyboard.pick/1 adds and uses it).
    {_, {rx, ry, _, _}} = List.keyfind(rows, "he", 0)
    assert {:handled, s, [{:keyboard, "he"}]} = Classic.click(s, [], {rx + 5, ry + 5}, 0x110, false)
    refute s.keyboard
    assert {:ok, %{current: "he", sources: ["us", "ko", "he"]}} = Keyboard.pick("he")
    assert Keyboard.label(Keyboard.state()) == "HE"
    assert {:ok, %{current: "ko"}} = Keyboard.pick("ko")
    assert Keyboard.label(Keyboard.state()) == "한"
    assert {:ok, %{native: false}} = Keyboard.toggle_native()
    assert Keyboard.label(Keyboard.state()) == "A"
    assert {:error, _} = Keyboard.pick("xx")

    # A click outside the menu closes it, and goes on.
    {:handled, s, []} = Classic.click(s, [], {x + 4, 768 - 10}, 0x110, false)
    assert {:pass, %{keyboard: false}, []} = Classic.click(s, [], {300, 200}, 0x110, false)
  end

  test "keyboard: lists, adds, switches and removes input sources" do
    Keyboard.set_sources(["us"])
    assert {out, 0} = sh("keyboard")
    assert out =~ "* us  English (US)"
    assert {out, 0} = sh("keyboard list")
    assert out =~ ~r"  ko  한국어 +Korean \(Hangul, 2-set\)"u and out =~ ~r"  th  ไทย +Thai"u and out =~ ~r"  he  עברית +Hebrew"u and out =~ ~r"\+ us  English +English \(US\)"
    assert {out, 0} = sh("keyboard add ko hi")
    assert out =~ "  ko  Korean" and out =~ "  hi  Hindi (InScript)" and out =~ "Super+Space"
    assert {out, 0} = sh("keyboard use ko")
    assert out =~ "* ko  Korean (Hangul, 2-set) (typing Hangul)" and out =~ "Right Alt"
    assert {_, 1} = sh("keyboard use th")
    assert {out, 0} = sh("keyboard remove ko")
    assert out =~ "* us" and not (out =~ "ko ")
    assert {_, 1} = sh("keyboard remove us hi")
    assert {_, 2} = sh("keyboard frobnicate")
  end

  test "accents: Alt dead keys compose letters (umlauts, háček, cedilla, ...), and one-key characters" do
    type = fn keys ->
      {pending, out} = Enum.reduce(keys, {nil, []}, fn k, {p, acc} -> {p, ks} = Accents.feed(p, k); {p, acc ++ ks} end)
      assert pending == nil
      Enum.join(out)
    end

    assert type.(~w(J o s M-e e)) == "José"
    assert type.(~w(M-u u b e r M-u A)) == "überÄ"
    assert type.(~w(M-` e M-i o M-n n M-n N M-e E)) == "èôñÑÉ"
    assert type.(["M-h", "c", "M-h", "S", "M-,", "c", "M-,", "a", "M-k", "u", "M-m", "e", "M-g", "a", "M-z", "z", "M-=", "o"]) == "čŠçąůēăżő"
    assert type.(~w(M-s M-c M-l M-$ M-[ M-{ M-_)) == "ßçł€“”—"
    # Space or the dead key again: the accent alone; a letter without one follows it.
    assert type.(~w(M-u SPC M-e M-e M-e q)) == "¨´´q"
    # Two dead keys: both marks where Unicode has the letter (ḯ), else the first alone and the second waits.
    assert type.(~w(M-u M-e i M-e M-u U)) == "ḯǗ"
    assert type.(~w(M-e M-n n)) == "´ñ"
    # Keys that aren't text end it; other Alt keys stay themselves.
    assert Accents.feed("e", "C-c") == {nil, ["C-c"]}
    assert Accents.feed("e", {:resize, 1, 2}) == {"e", [{:resize, 1, 2}]}
    assert Accents.feed(nil, "M-x") == {nil, ["M-x"]} and Accents.feed(nil, "M-.") == {nil, ["M-."]}
    assert Accents.feed(nil, "M-1") == {nil, ["M-1"]} and Accents.feed(nil, "M-b") == {nil, ["M-b"]}
  end

  test "accents in every terminal (Lepton.TTY): typed lines and full-screen programs, and keyboard accents off" do
    {:ok, tty} = TTY.start(backend: {TTY.Capture, nil})
    # Alt+e as a terminal sends it: ESC e.
    TTY.input(tty, "Jos\ee")
    TTY.input(tty, "e \euu\ehc\n")
    assert IO.gets(tty, "") == "José üč\n"

    :ok = TTY.set_mode(tty, :raw)
    TTY.input(tty, "\eua\ec")
    assert TTY.read_key(tty, 500) == "ä"
    assert TTY.read_key(tty, 500) == "ç"

    {:ok, _} = Keyboard.set_accents(false)
    TTY.input(tty, "\ee")
    assert TTY.read_key(tty, 500) == "M-e"
    {:ok, _} = Keyboard.set_accents(true)

    assert {out, 0} = sh("keyboard accents")
    assert out =~ "Accents are on" and out =~ "Alt+u  umlaut        ä ë ï ö ü" and out =~ "Alt+$ €"
    assert {out, 0} = sh("keyboard accents off")
    assert out =~ "Accents off" and Keyboard.accents?() == false
    # Kept across restarts (the state file).
    assert File.read!(Path.join(System.get_env("LEPTON_STATE_DIR"), "keyboard")) =~ "accents off"
    assert {_, 0} = sh("keyboard accents on")
    assert Keyboard.accents?()
  end

  test "keyboard caps ctrl: Caps Lock as another Ctrl, kept in the state file and read again at boot" do
    assert {out, 0} = sh("keyboard caps")
    assert out =~ "Caps Lock is Caps Lock"
    assert {out, 0} = sh("keyboard caps ctrl")
    assert out =~ "another Ctrl" and Keyboard.caps() == :ctrl
    assert File.read!(Path.join(System.get_env("LEPTON_STATE_DIR"), "keyboard")) =~ "caps ctrl"
    # At boot the settings are read again from the data partition.
    :ok = Keyboard.reload()
    assert Keyboard.caps() == :ctrl and Keyboard.state().caps == :ctrl
    assert {out, 0} = sh("keyboard caps")
    assert out =~ "Caps Lock is another Ctrl"
    assert {_, 0} = sh("keyboard caps lock")
    assert Keyboard.caps() == :lock
    refute File.read!(Path.join(System.get_env("LEPTON_STATE_DIR"), "keyboard")) =~ "caps"
    assert {_, 2} = sh("keyboard caps escape")
  end

  @tag :native
  test "keyboard caps ctrl: the console's keymap has Control on Caps Lock in every table, and Caps Lock again after" do
    assert Lepton.Keyboard.Console.caps() == :lock
    {:ok, _} = Keyboard.set_caps(:ctrl)
    assert Lepton.Keyboard.Console.caps() == :ctrl
    {:ok, _} = Keyboard.set_caps(:lock)
    assert Lepton.Keyboard.Console.caps() == :lock
  end
  test "keyboard swap-alt on: Alt and Super (Cmd) swapped, kept in the state file and read again at boot" do
    on_exit(fn -> Keyboard.set_swap_alt(false) end)
    assert {out, 0} = sh("keyboard swap-alt")
    assert out =~ "as they are"
    assert {out, 0} = sh("keyboard swap-alt on")
    assert out =~ "swapped" and Keyboard.swap_alt?()
    assert File.read!(Path.join(System.get_env("LEPTON_STATE_DIR"), "keyboard")) =~ "swap-alt on"
    :ok = Keyboard.reload()
    assert Keyboard.swap_alt?() and Keyboard.state().swap_alt
    assert {out, 0} = sh("keyboard swap-alt")
    assert out =~ "are swapped"
    # independent of Caps Lock
    assert {_, 0} = sh("keyboard caps ctrl")
    assert Keyboard.swap_alt?() and Keyboard.caps() == :ctrl
    assert {_, 0} = sh("keyboard swap-alt off")
    refute Keyboard.swap_alt?()
    refute File.read!(Path.join(System.get_env("LEPTON_STATE_DIR"), "keyboard")) =~ "swap-alt"
    assert {_, 2} = sh("keyboard swap-alt maybe")
  end

  @tag :native
  test "keyboard swap-alt on: on the console the Super keys type what Alt does, and nothing again after" do
    on_exit(fn -> Keyboard.set_swap_alt(false) end)
    refute Lepton.Keyboard.Console.super_alt?()
    {:ok, _} = Keyboard.set_swap_alt(true)
    assert Lepton.Keyboard.Console.super_alt?()
    {:ok, _} = Keyboard.set_swap_alt(false)
    refute Lepton.Keyboard.Console.super_alt?()
  end
end
