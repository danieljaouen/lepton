defmodule Lepton.DictationTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.{Dictation, Speech}
  alias Lepton.Dictation.{Commands, VAD}

  test "commands: a whole utterance that is one, else text to type" do
    assert Commands.parse("New tab.") == {:command, {:keys, ["ctrl+t"]}, "New tab"}
    assert Commands.parse(" Go back!") == {:command, {:keys, ["alt+left"]}, "Back"}
    assert Commands.parse("Next window") == {:command, {:keys, ["alt+tab"]}, nil}
    assert Commands.parse("Where am I?") == {:command, :where, nil}
    assert Commands.parse("Read the page.") == {:command, :read_page, nil}
    assert Commands.parse("Stop listening.") == {:command, :off, nil}
    # with words: as said (their case), without the full stop
    assert Commands.parse("Search for the weather in Paris.") ==
             {:command, {:search, "the weather in Paris"}, nil}

    assert Commands.parse("Go to example dot com") == {:command, {:go, "example dot com"}, nil}
    assert Commands.parse("Go to the top.") == {:command, {:keys, ["ctrl+home"]}, "Top"}
    assert Commands.parse("Click Sign in.") == {:command, {:click, "Sign in"}, nil}
    assert Commands.parse("Click.") == {:command, {:keys, ["enter"]}, nil}
    assert Commands.parse("Switch to Firefox") == {:command, {:switch, "Firefox"}, nil}
    assert Commands.parse("Open the terminal") == {:command, {:open, "the terminal"}, nil}
    assert Commands.parse("Press enter.") == {:command, {:keys, ["enter"]}, nil}
    assert Commands.parse("Press page down") == {:command, {:keys, ["pagedown"]}, nil}
    # text, and "type" for a command's words
    assert Commands.parse("Press the button twice.") == {:type, "Press the button twice."}
    assert Commands.parse("I'll be back tomorrow.") == {:type, "I'll be back tomorrow."}
    assert Commands.parse("Type new tab.") == {:command, {:type, "new tab"}, nil}
    assert Commands.parse("안녕하세요.") == {:type, "안녕하세요."}
    assert "new tab" in Commands.phrases() and "search for ..." in Commands.phrases()
  end

  test "commands in your own words: ~/.config/lepton/dictation" do
    home = tmp_dir("dicthome")
    File.mkdir_p!(Path.join(home, ".config/lepton"))

    File.write!(
      Path.join(home, ".config/lepton/dictation"),
      "# Korean\n새 탭 = new tab\n뒤로 = Go back\n검색 = search for\nnot a line\n"
    )

    custom = Commands.custom(home)
    assert {"새 탭", "new tab"} in custom and {"뒤로", "go back"} in custom and length(custom) == 3
    assert Commands.parse("새 탭.", custom) == {:command, {:keys, ["ctrl+t"]}, "New tab"}
    assert Commands.parse("뒤로", custom) == {:command, {:keys, ["alt+left"]}, "Back"}
    assert Commands.parse("검색 서울 날씨.", custom) == {:command, {:search, "서울 날씨"}, nil}
    assert Commands.parse("새로운 소식이 있어요.", custom) == {:type, "새로운 소식이 있어요."}
    assert Commands.custom(tmp_dir("dictnone")) == [] and Commands.custom(nil) == []
  end

  test "speech is cut where the speaker pauses; clicks and silence are not" do
    silence = VAD.tone(1000, 0)
    hum = VAD.tone(1000, 60)
    speech = VAD.tone(1200, 6000)
    click = VAD.tone(100, 8000)

    # (fed in pieces, as the microphone gives them)
    feed = fn v, pcm ->
      pcm
      |> chunk(3000)
      |> Enum.reduce({v, []}, fn p, {v, acc} ->
        {v, more} = VAD.feed(v, p)
        {v, acc ++ more}
      end)
    end

    {v, []} = feed.(VAD.new(), silence <> hum)
    {v, []} = feed.(v, click <> hum)
    {v, out} = feed.(v, speech <> silence)
    assert [u] = out
    # the speech, with what came just before it and the pause after
    ms = div(byte_size(u), 32)
    assert ms >= 1200 and ms <= 1200 + 300 + 820, "#{ms} ms"
    refute VAD.hearing?(v)
    # two sentences with a short breath between: one utterance
    {_v, out} = feed.(v, speech <> VAD.tone(300, 0) <> speech <> silence)
    assert [u2] = out
    assert byte_size(u2) > 2 * byte_size(speech)
  end

  test "speech from the first moment is heard; a steady fan is the room, not speech" do
    speech = VAD.tone(1500, 5000)
    {_v, out} = VAD.feed(VAD.new(), speech <> VAD.tone(1000, 0))
    assert [_] = out

    # A fan as loud as quiet speech: heard as speech for a moment at
    # first (the room is assumed quiet), then it's the room.
    fan = VAD.tone(6000, 600, 120)
    {v, _} = VAD.feed(VAD.new(), fan)
    assert VAD.noise(v) > 300
    {v, out} = VAD.feed(v, VAD.tone(4000, 600, 120))
    assert out == [] and not VAD.hearing?(v)
    # and speech over it is heard
    {_v, out} = VAD.feed(v, speech <> VAD.tone(1000, 600, 120))
    assert [_] = out
  end

  defp chunk(bin, n) when byte_size(bin) <= n, do: [bin]

  defp chunk(bin, n),
    do: [binary_part(bin, 0, n) | chunk(binary_part(bin, n, byte_size(bin) - n), n)]

  test "Whisper's text: no-speech marks and subtitle noise dropped; addresses" do
    assert Dictation.clean(" [BLANK_AUDIO]\n") == ""
    assert Dictation.clean(" Thanks for watching!\n") == ""
    assert Dictation.clean("(music) Hello there.\n") == "Hello there."
    assert Dictation.clean(" Open a new\n tab.") == "Open a new tab."
    assert Dictation.address("example dot com") == "example.com"
    assert Dictation.address("Wikipedia dot org/wiki/Seoul") == "wikipedia.org/wiki/seoul"
    assert Dictation.address("the weather in Paris") == "the weather in Paris"
  end

  test "settings: the model, the language, spoken answers; kept" do
    state = tmp_dir("dictstate")
    System.put_env("LEPTON_STATE_DIR", state)
    on_exit(fn -> System.delete_env("LEPTON_STATE_DIR") end)

    assert %{model: "base", language: "keyboard", speak: true} = Dictation.settings()
    assert Dictation.missing() =~ "dictate setup"
    :ok = Dictation.put(:language, "ko")
    :ok = Dictation.put(:speak, false)
    assert %{language: "ko", speak: false} = Dictation.settings()
    assert Dictation.language() == "ko" and Dictation.language("auto") == "auto"
    # a model downloaded is the one used, when the one set isn't there
    File.write!(Dictation.model_path("small"), "")
    assert Dictation.settings().model == "small"
    assert {:error, msg} = Dictation.download_model("huge")
    assert msg =~ "no model called huge"
  end

  test "speech: the text's language from its script, the voices, the pieces" do
    assert Speech.detect("안녕하세요", "en") == "ko"
    assert Speech.detect("こんにちは、世界", "en") == "ja"
    assert Speech.detect("漢字", "ja") == "ja"
    assert Speech.detect("สวัสดี", "en") == "th"
    assert Speech.detect("नमस्ते", "en") == "hi"
    assert Speech.detect("مرحبا", "en") == "ar"
    # Pashto by its own letters, or when that is what you type
    assert Speech.detect("زه ښوونځی ته ځم", "en") == "ps"
    assert Speech.detect("سلام", "ps") == "ps"
    # Ukrainian and Russian likewise
    assert Speech.detect("Привіт, як справи?", "en") == "uk" and Speech.detect("Добрый день", "uk") == "ru"
    assert Speech.detect("Привет", "en") == "ru" and Speech.detect("Добре", "uk") == "uk"
    assert Speech.detect("שלום", "en") == "he"
    assert Speech.detect("Hello, world", "vi") == "vi"

    assert Speech.voice("en") == "en-us" and Speech.voice("ko") == "ko" and
             Speech.voice("fr") == "fr"

    # (nothing said yet: not speaking, even with the monotonic clock below zero)
    :persistent_term.erase({Speech, :quiet_since})
    refute Speech.speaking?() or Speech.speaking?(400)
    assert Speech.voice("km") == nil and Speech.voice("lo") == nil and Speech.voice("ps") == nil and Speech.voice("../x") == nil
    assert Speech.voice("ru") == "ru" and Speech.voice("uk") == "uk"
    assert length(Speech.languages()) == 16

    assert Speech.chunks("One. Two!\n\nThree?") == ["One. Two! Three?"]
    long = String.duplicate("word ", 300)
    pieces = Speech.chunks(long <> ". " <> long)
    assert length(pieces) > 2 and Enum.all?(pieces, &(String.length(&1) <= 400))
    assert Speech.chunks("  \n -- \n") == []

    pcm = <<1, 0, 2, 0, 3, 0>>
    assert Speech.samples(Speech.wav(pcm, 22_050)) == {:ok, pcm}
    assert {:error, _} = Speech.samples("nothing")
    args = Speech.espeak_args("ko", rate: 1000)
    assert Enum.at(args, Enum.find_index(args, &(&1 == "-s")) + 1) == "500"
  end

  test "say and dictate: their options, and what's missing" do
    assert {_, 2} = sh("say -r 5 hello")
    assert {_, 2} = sh("say -v xx-!! hello")
    assert {out, 0} = sh("say --voices")
    assert out =~ "ko  Korean" and out =~ "km  Khmer (no voice)" and out =~ "ps  Pashto (no voice)"
    assert {_, 2} = sh("dictate frobnicate now")
    assert {out, 0} = sh("dictate commands")
    assert out =~ "new tab" and out =~ "~/.config/lepton/dictation"
    assert {_, 2} = sh("dictate language Korean!", user: "root")
  end

  # With the apps (LEPTON_SPEECH_PREFIX, LEPTON_DICTATION_PREFIX and a
  # model, LEPTON_WHISPER_MODEL): spoken, then understood again.
  test "say makes speech; dictation understands it (or both say what they need)" do
    pin_speech_apps()
    state = tmp_dir("dictstate2")
    System.put_env("LEPTON_STATE_DIR", state)
    on_exit(fn -> System.delete_env("LEPTON_STATE_DIR") end)
    dir = tmp_dir("sayout")
    wav = Path.join(dir, "said.wav")

    if Speech.installed?() do
      assert {"", 0} = sh("say -v en -o #{wav} Open a new tab and search for the news.")
      assert {:ok, %{rate: 22_050, channels: 1}} = Lepton.Sound.wav_info(wav)
      assert File.stat!(wav).size > 22_050
      assert {"", 0} = sh("echo 안녕하세요 | say -o #{Path.join(dir, "ko.wav")}")
      assert {_, 2} = sh("say -v km សួស្តី")
      assert {_, 1} = sh("say សួស្តី")
    else
      assert {out, 1} = sh("say hello 2>&1")
      assert out =~ "sudo app install speech"
    end

    model = System.get_env("LEPTON_WHISPER_MODEL")

    if Speech.installed?() and Dictation.installed?() and model do
      File.mkdir_p!(Dictation.dir())
      File.cp!(model, Dictation.model_path("tiny"))
      assert {:ok, text} = Dictation.transcribe(wav, "en", "tiny")
      assert Commands.normalize(text) =~ "open a new tab"
    else
      unless File.exists?(wav), do: File.write!(wav, Speech.wav(<<0, 0>>, 16_000))
      assert {out, 1} = sh("dictate #{wav} 2>&1")
      assert out =~ "dictate setup"
    end
  end

  test "whisper gets the fast CPUs, and a shorter window for what's short" do
    # (a MacBook's four efficiency and four performance cores)
    assert Dictation.threads([493, 493, 493, 493, 1024, 1024, 1024, 1024], 8) == 4
    assert Dictation.threads(List.duplicate(1024, 6), 6) == 6
    assert Dictation.threads(List.duplicate(1024, 16), 16) == 8
    # no capacities (a PC, a virtual machine); one fast core; fewer online
    assert Dictation.threads([], 4) == 4
    assert Dictation.threads([400, 400, 400, 1024], 4) == 4
    assert Dictation.threads([1024, 1024, 1024, 1024], 2) == 2

    assert Dictation.window(2.5) == ["-ac", "768"]
    assert Dictation.window(10) == ["-ac", "768"]
    assert Dictation.window(10.1) == []
    assert Dictation.window(0) == []
  end

  test "what ffmpeg complained of first, for when the microphone can't be read" do
    log = Path.join(tmp_dir("dictlog"), "microphone.log")
    assert Dictation.first_error(log) == nil
    File.write!(log, "\n[in#0 @ 0x7fff96b8f340] Inconsistent channel layout requested!\n[in#0 @ 0x7ff] Error opening input: I/O error\n")
    assert Dictation.first_error(log) == "Inconsistent channel layout requested!"
  end

  test "a microphone that gives only silence is said to: dictation doesn't listen to nothing in silence" do
    assert Dictation.silent?(VAD.tone(200, 0))
    assert Dictation.silent?(VAD.tone(200, 2))
    # (a quiet room through a real microphone isn't)
    refute Dictation.silent?(VAD.tone(200, 40))

    model = System.get_env("LEPTON_WHISPER_MODEL")

    if Speech.installed?() and Dictation.installed?() and model && Lepton.FFmpeg.installed?() do
      pin_speech_apps()
      state = tmp_dir("dictsilence")
      System.put_env("LEPTON_STATE_DIR", state)
      File.mkdir_p!(Dictation.dir())
      File.cp!(model, Dictation.model_path("tiny"))
      :ok = Dictation.put(:speak, false)
      Application.put_env(:lepton, :dictation_silence_ms, 300)

      on_exit(fn ->
        Dictation.stop()
        Application.delete_env(:lepton, :dictation_silence_ms)
        System.delete_env("LEPTON_STATE_DIR")
      end)

      wav = Path.join(state, "silence.wav")
      File.write!(wav, Speech.wav(VAD.tone(3000, 0), 16_000))

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert :ok = Dictation.start_with_file(wav)
          Process.sleep(1_000)
        end)

      assert log =~ "The microphone gives only silence (#{wav})"
      Dictation.stop()

      # and not when it hears something
      File.write!(wav, Speech.wav(VAD.tone(3000, 40), 16_000))

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert :ok = Dictation.start_with_file(wav)
          Process.sleep(1_000)
        end)

      refute log =~ "only silence"
    end
  end

  test "open: the desktop's apps, as people name them aloud" do
    # The first of the queries the desktop's search finds, as dictation tries them.
    opens = fn said ->
      Enum.find_value(Commands.app_queries(said), fn q ->
        case Lepton.Photon.WM.Classic.spot_items([], q) do
          [item | _] -> item.label
          [] -> nil
        end
      end)
    end

    for {said, app} <- [
          {"Firefox", "Firefox"},
          {"Fire fox.", "Firefox"},
          {"the web browser", "Firefox"},
          {"the internet", "Firefox"},
          {"Firefox app", "Firefox"},
          {"the terminal", "Terminal"},
          {"a terminal window", "Terminal"},
          {"the command line", "Terminal"},
          {"text editor", "Text Editor"},
          {"the Typst editor", "Typst Editor"},
          {"the reader", "Reader"},
          {"my book reader", "Reader"},
          {"the PDF viewer", "Reader"},
          {"an e-book reader", "Reader"},
          {"my Monero wallet", "Monero"},
          {"Wikipedia", "Wikipedia"},
          {"the encyclopedia", "Wikipedia"},
          {"task manager", "System Monitor"},
          {"System monitor, please", "System Monitor"},
          {"the music player", "Media Player"},
          {"the radio", "Radio"},
          {"password manager", "Passwords"},
          {"settings", "Settings"},
          {"system preferences", "Settings"},
          {"I.R.C.", "IRC"},
          {"Super Nintendo", "SNES"},
          {"the camera", "Camera"},
          {"the photo app", "Photo"},
          {"the picture viewer", "Photo"},
          {"my photos", "Photo"},
          {"GIMP", "GIMP"},
          {"the image editor", "GIMP"},
          {"a photo editor", "GIMP"},
          {"G.I.M.P.", "GIMP"}
        ] do
      assert opens.(said) == app, "open #{said}: #{inspect(opens.(said))}, not #{app}"
    end

    assert Commands.app_queries("the terminal app") == ["terminal", "the terminal app"]
    assert Commands.app_queries("Fire fox") == ["Firefox", "fire fox", "firefox", "Fire fox"]
    # A website, when no app is called that (Dictation goes there).
    assert Lepton.Dictation.address("example dot com") == "example.com"
  end
end
