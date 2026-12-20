defmodule Lepton.JapaneseTest do
  use ExUnit.Case, async: false

  alias Lepton.{Japanese, Kana, Visual}
  alias Lepton.Japanese.Dict

  # A small dictionary, as SKK's: words by reading, and inflected words
  # by stem and the ending's consonant.
  @nasi %{
    "わたし" => ["私", "渡し"], "がくせい" => ["学生", "学制"], "きょう" => ["今日", "京", "強"], "きょうは" => ["教派"],
    "てんき" => ["天気", "転機"], "にほんご" => ["日本語"], "かく" => ["各", "核", "格"], "えいが" => ["映画", "栄華"],
    "えい" => ["英", "栄"], "とえい" => ["都営"], "ともだち" => ["友達"], "かんじ" => ["漢字", "幹事", "感じ"], "いい" => ["飯"],
    "は" => ["葉", "歯"]
  }
  @ari %{"かk" => ["書", "掛"], "いk" => ["行", "生"]}

  setup do
    dir = Path.join(System.tmp_dir!(), "ja-#{System.unique_integer([:positive])}")
    System.put_env("LEPTON_STATE_DIR", dir)
    Dict.forget()
    Dict.put(@nasi, @ari)

    on_exit(fn ->
      Dict.forget()
      System.delete_env("LEPTON_STATE_DIR")
      File.rm_rf(dir)
    end)

    :ok
  end

  # Type keys ("a".."z" and punctuation; " " is Space, "\n" Return, "<"
  # Backspace, "!" Esc stays punctuation), as Photon gives them: the text
  # entered and the state.
  defp type(keys, st \\ Japanese.new()) do
    Enum.reduce(keys, {"", st}, fn k, {out, st} ->
      ev = case k do " " -> :space; "\n" -> :enter; "<" -> :backspace; k when is_atom(k) or is_tuple(k) -> k; k -> {:text, k} end

      case Japanese.key(st, ev) do
        {:ok, st, done, _} -> {out <> done, st}
        {:pass, st, done} -> {out <> done <> "|", st}
      end
    end)
  end

  defp keys(s), do: String.graphemes(s)

  test "romaji to kana: syllables, small kana, ん, doubled consonants, punctuation, katakana" do
    for {r, k} <- [{"nihongo", "にほんご"}, {"kanji", "かんじ"}, {"shinbun", "しんぶん"}, {"tsukue", "つくえ"}, {"kyouto", "きょうと"},
                   {"gakkou", "がっこう"}, {"kin'en", "きんえん"}, {"konnnichiha", "こんにちは"}, {"fairu", "ふぁいる"}, {"xtu", "っ"},
                   {"chotto", "ちょっと"}, {"jisho", "じしょ"}, {"n", "ん"}, {"ra-men.", "らーめん。"}, {"[a],", "「あ」、"}, {"q", "q"}] do
      assert Kana.from_romaji(r) == k, "#{r}: #{Kana.from_romaji(r)}, not #{k}"
    end

    # As typed: the kana so far and the romaji pending.
    assert Kana.feed({"", ""}, "k") == {"", "k"}
    assert Kana.feed({"", "k"}, "y") == {"", "ky"}
    assert Kana.feed({"", "ky"}, "a") == {"きゃ", ""}
    assert Kana.feed({"か", "n"}, "j") == {"かん", "j"}
    assert Kana.flush({"か", "n"}) == "かん"
    assert Kana.katakana("こんぴゅーたー") == "コンピューター" and Kana.hiragana("コンピューター") == "こんぴゅーたー"
    assert Enum.map(~w(く っ ん し ち つ ふ じ い を), &Kana.okuri/1) == ~w(k t n s t t h z i w)
  end

  test "typing: the reading as preedit, Return enters it, Backspace takes back, Esc throws away, F7 katakana" do
    {"", st} = type(keys("nihon"))
    assert Japanese.preedit(st) == {"にほn", 7, 7}
    {"", st2} = type(["<"], st)
    assert Japanese.preedit(st2) == {"にほ", 6, 6}
    assert {"にほん", _} = type(["\n"], st)
    assert {"", %{kana: ""}} = type([:esc], st)
    assert {"ニホン", _} = type([{:f, 7}, "\n"], st)
    # Nothing typed: the keys go on to the program.
    assert {"|", _} = type([" "])
    assert {"|", _} = type(["\n"])
    assert {"|", _} = type(["<"])
    # Arrows and the like enter the reading first.
    assert {"にほん|", _} = type([:left], st)
  end

  test "conversion: split into words, particles and endings in kana, verbs inflected" do
    assert Enum.map(Japanese.segment("わたしはがくせいです"), & &1.reading) == ["わたし", "は", "がくせい", "です"]
    assert {"私は学生です", _} = type(keys("watashihagakuseidesu \n"))
    # きょうは: 今日 は, not one word (教派); いい stays kana.
    assert {"今日はいい天気ですね", _} = type(keys("kyouhaiitenkidesune \n"))
    # A particle's kana starting a word costs more: 友達 と 映画 を, not 友達 都営 が を.
    assert {"友達と映画を", _} = type(keys("tomodachitoeigawo \n"))
    # Verbs: 書く last, 行き before ます.
    assert {"日本語を書く", _} = type(keys("nihongowokaku \n"))
    assert {"行きます", _} = type(keys("ikimasu \n"))
    # Not in the dictionary: kana.
    assert {"ふむ", _} = type(keys("fumu \n"))
  end

  test "candidates: Space cycles and opens the list, numbers pick, arrows move between words, Shift+arrows resize" do
    {"", st} = type(keys("kanji "))
    assert Japanese.preedit(st) == {"漢字", 0, 6}
    assert Japanese.candidates(st) == nil
    {"", st} = type([" "], st)
    assert Japanese.preedit(st) == {"幹事", 0, 6}
    assert {["漢字", "幹事", "感じ", "かんじ", "カンジ"], 1, "2/5"} = Japanese.candidates(st)
    {"", st} = type(["3"], st)
    assert Japanese.preedit(st) == {"感じ", 0, 6} and Japanese.candidates(st) == nil
    {"", st} = type([:shift_space], st)
    assert Japanese.preedit(st) == {"幹事", 0, 6}

    # Remembered: next time 幹事 comes first.
    {"幹事", _} = type(["\n"], st)
    assert Dict.learned("かんじ") == "幹事"
    assert {"幹事", _} = type(keys("kanji \n"))
    assert File.read!(Path.join([System.get_env("LEPTON_STATE_DIR"), "japanese", "learned"])) == "かんじ\t幹事\n"

    # Words: Right moves to the next (highlighted), Shift+Left shortens one.
    {"", st} = type(keys("watashihagakusei "))
    assert Japanese.preedit(st) == {"私は学生", 0, 3}
    {"", st} = type([:right, :right], st)
    assert Japanese.preedit(st) == {"私は学生", 6, 12}
    {"", st} = type([:left, :left, :shift_left], st)
    assert Enum.map(st.conv.segs, & &1.reading) |> hd() == "わた"
    {"", st} = type([:shift_right], st)
    assert Enum.map(st.conv.segs, & &1.reading) == ["わたし", "は", "がくせい"]
    # F7: the word in katakana; Backspace back to the reading; a letter enters what there is.
    {"", st} = type([{:f, 7}], st)
    assert Japanese.preedit(st) == {"ワタシは学生", 0, 9}
    {"", st} = type(["<"], st)
    assert Japanese.preedit(st) == {"わたしはがくせい", 24, 24}
    {"ワタシは学生", st} = type(keys(" ") ++ [{:f, 7}, "a"], st)
    assert Japanese.text(st) == "あ"
  end

  test "the dictionary: downloaded and packed, in the state directory; without one, kana" do
    Dict.forget()
    refute Dict.installed?()
    assert Japanese.text(elem(type(keys("kanji ")), 1)) == "かんじ"

    json = JSON.encode!(%{"okuri_nasi" => %{"かんじ" => ["漢字", "(concat \"x\")"]}, "okuri_ari" => %{"かk" => ["書"]}, "license" => "GPL"})
    {port, server} = serve(json)
    assert :ok = Dict.install("http://127.0.0.1:#{port}/SKK-JISYO.L.json")
    assert Dict.installed?() and Dict.words("かんじ") == ["漢字"] and Dict.okuri("かk") == ["書"]
    Process.exit(server, :kill)

    # Read back from the file.
    Dict.forget()
    assert Dict.words("かんじ") == ["漢字"]
    {port, server} = serve("<html>not found</html>")
    assert {:error, _} = Dict.install("http://127.0.0.1:#{port}/x")
    Process.exit(server, :kill)
  end

  test "drawing text: marks on their letters, vowel signs before, Arabic joined, right to left" do
    assert Visual.units("abc") == ["a", "b", "c"]
    assert Visual.units("ét") == ["é", "t"]
    # Hindi ि is drawn before the consonant, ं on it.
    assert Visual.units("हिंदी") == ["ि", "हं", "द", "ी"]
    assert Visual.units("ไทย") == ["ไ", "ท", "ย"]
    # Hebrew runs right to left.
    assert Visual.units("עברית") == ["ת", "י", "ר", "ב", "ע"]
    assert Visual.units("he עברית x") == ["h", "e", " ", "ת", "י", "ר", "ב", "ע", " ", "x"]
    # Arabic: joined forms (عربي: initial ع, final ر, initial ب, final ي), right to left.
    assert Visual.arabic("عربي") == <<0xFECB::utf8, 0xFEAE::utf8, 0xFE91::utf8, 0xFEF2::utf8>>
    assert Visual.units("لا") == [<<0xFEFB::utf8>>]
  end

  test "the candidates list: numbered, the selected one highlighted, kept on the screen" do
    alias Lepton.Photon.Candidates
    l = Candidates.layer({["漢字", "幹事", "感じ"], 1, "2/3"}, {100, 200}, {0, 0, 1024, 768})
    assert %{x: 100, y: 200, w: w, h: h} = l
    assert w > 40 and h == 4 * 2 + 20 * 4
    # The selected row is navy.
    assert :binary.match(l.row.(4 + 20 + 10), Lepton.Photon.Render.rgb("#000080")) != :nomatch
    # Off the bottom right: moved in, above the cursor.
    l = Candidates.layer({["漢字"], 0, "1/1"}, {1020, 760}, {0, 0, 1024, 768})
    assert l.x + l.w <= 1024 and l.y + l.h <= 768
  end

  # One HTTP response to every request; {port, pid}.
  defp serve(body) do
    {:ok, l} = :gen_tcp.listen(0, [:binary, active: false, packet: :raw, reuseaddr: true, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(l)

    pid =
      spawn(fn ->
        Stream.repeatedly(fn ->
          {:ok, s} = :gen_tcp.accept(l)
          {:ok, _} = :gen_tcp.recv(s, 0, 5000)
          :gen_tcp.send(s, "HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: #{byte_size(body)}\r\nconnection: close\r\n\r\n" <> body)
          :gen_tcp.close(s)
        end)
        |> Stream.run()
      end)

    :gen_tcp.controlling_process(l, pid)
    {port, pid}
  end
end
