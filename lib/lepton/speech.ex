defmodule Lepton.Speech do
  @moduledoc """
  Speaking text aloud: `say`, and the desktop's spoken answers (dictation's
  commands, the window that gets the focus, "read page").

  The voice is espeak-ng (the `speech` app, `sudo app install speech`),
  which speaks about a hundred languages, small and fast, clear at speed
  (what screen readers use). It makes the sound (`--stdout`: a WAV, 22050
  Hz, one channel) and Lepton plays it (`Lepton.Sound.play/3`), so the
  volume, the headphones and Bluetooth apply as they do to every other
  sound.

  **The language** is the text's own when its script says so (Hangul is
  Korean, kana Japanese, Thai, Devanagari, Arabic, Hebrew, ...:
  `detect/2`), else the input source in use (`Lepton.Keyboard`: what you
  type is what you'd have read to you), else English. espeak-ng has a
  voice for every input source Lepton has but Khmer, Lao and Pashto.

  **Long text** is spoken a sentence or so at a time (`chunks/1`): the
  first is heard at once, and stopping (`stop/0`, Ctrl, the process that
  plays ending) stops within the sentence.

  **On the desktop** one thing is spoken at a time: `speak/2` stops what
  was being said (as a screen reader does), and `stop/0` (any Ctrl key)
  silences it.
  """

  alias Lepton.Apps

  @app "speech"
  @rate 22_050
  # (espeak-ng's words a minute: its own default)
  @default_wpm 175

  # The input sources' languages (`Lepton.Keyboard`), as espeak-ng names its voices.
  @voices %{
    "en" => "en-us",
    "ko" => "ko",
    "ja" => "ja",
    "th" => "th",
    "hi" => "hi",
    "bn" => "bn",
    "ta" => "ta",
    "my" => "my",
    "ar" => "ar",
    "he" => "he",
    "vi" => "vi",
    "ru" => "ru",
    "uk" => "uk"
  }

  @language_names %{
    "en" => "English",
    "ko" => "Korean",
    "ja" => "Japanese",
    "th" => "Thai",
    "hi" => "Hindi",
    "bn" => "Bengali",
    "ta" => "Tamil",
    "km" => "Khmer",
    "lo" => "Lao",
    "my" => "Burmese",
    "ar" => "Arabic",
    "ps" => "Pashto",
    "he" => "Hebrew",
    "vi" => "Vietnamese",
    "ru" => "Russian",
    "uk" => "Ukrainian"
  }

  # -- the app --------------------------------------------------------------------------------------

  def prefix, do: Application.get_env(:lepton, :speech_prefix) || Apps.dir(@app)
  def installed?, do: File.exists?(program())

  @doc "Why it can't speak, or nil."
  def missing,
    do:
      if(installed?(),
        do: nil,
        else: "the voice (espeak-ng) isn't installed: sudo app install speech"
      )

  defp program, do: Path.join(prefix(), "usr/bin/espeak-ng")
  defp data, do: Path.join(prefix(), "usr/share/espeak-ng-data")

  defp env do
    %{"LD_LIBRARY_PATH" => Enum.map_join(["usr/lib", "lib"], ":", &Path.join(prefix(), &1))}
  end

  # -- languages ------------------------------------------------------------------------------------

  @doc "The languages Lepton has input sources for, and their names: `[{code, name}]`."
  def languages, do: Enum.sort(@language_names)

  def language_name(code), do: @language_names[code] || code

  @doc "The language of the input source in use (`us` is `en`)."
  def keyboard_language do
    case Lepton.Keyboard.state().current do
      "us" -> "en"
      id -> id
    end
  rescue
    _ -> "en"
  end

  @doc """
  espeak-ng's voice for `lang` (a language code, or one of its own voice
  names: `en-gb`, `fr`, `de`...), or nil when it has none (Khmer, Lao,
  Pashto).
  """
  def voice(lang) do
    cond do
      Map.has_key?(@voices, lang) -> @voices[lang]
      lang in ["km", "lo", "ps"] -> nil
      is_binary(lang) and lang =~ ~r/^[a-z]{2,3}(-[a-z0-9-]+)?$/i -> String.downcase(lang)
      true -> nil
    end
  end

  # Scripts that name their language: {first, last code point, language}.
  @scripts [
    {0xAC00, 0xD7A3, "ko"},
    {0x1100, 0x11FF, "ko"},
    {0x3130, 0x318F, "ko"},
    {0x3040, 0x30FF, "ja"},
    {0x0E00, 0x0E7F, "th"},
    {0x0E80, 0x0EFF, "lo"},
    {0x1780, 0x17FF, "km"},
    {0x1000, 0x109F, "my"},
    {0x0900, 0x097F, "hi"},
    {0x0980, 0x09FF, "bn"},
    {0x0B80, 0x0BFF, "ta"},
    {0x0600, 0x06FF, "ar"},
    {0x0750, 0x077F, "ar"},
    {0x0590, 0x05FF, "he"},
    {0x0400, 0x04FF, "ru"}
  ]

  # The letters Pashto adds to Arabic's: ټ ځ څ ډ ړ ږ ښ ګ ڼ ې ۍ.
  @pashto [0x067C, 0x0681, 0x0685, 0x0689, 0x0693, 0x0696, 0x069A, 0x06AB, 0x06BC, 0x06D0, 0x06CD]

  @doc """
  The language `text` is written in, from its script: the one most of its
  letters belong to (kanji with kana are Japanese), else `default`.
  Arabic script is Pashto with one of Pashto's own letters in it, or when
  `default` is Pashto. Cyrillic is Ukrainian by its letters (і ї є ґ, none
  of Russian's own), or when `default` is, else Russian.
  Latin letters say nothing (English, Vietnamese, French...): `default`.
  """
  def detect(text, default) do
    counts =
      text
      |> String.to_charlist()
      |> Enum.reduce(%{}, fn c, acc ->
        case Enum.find(@scripts, fn {a, b, _} -> c >= a and c <= b end) do
          {_, _, lang} -> Map.update(acc, lang, 1, &(&1 + 1))
          nil -> acc
        end
      end)

    case Enum.max_by(counts, &elem(&1, 1), fn -> nil end) do
      nil -> if(text =~ ~r/[\x{4E00}-\x{9FFF}]/u and default == "ja", do: "ja", else: default)
      {"ar", _} -> if(default == "ps" or pashto?(text), do: "ps", else: "ar")
      {"ru", _} -> cyrillic(text, default)
      {lang, _} -> lang
    end
  end

  defp pashto?(text), do: for(<<cp::utf8 <- text>>, reduce: false, do: (found -> found or cp in @pashto))

  defp cyrillic(text, default) do
    cond do
      text =~ ~r/[ыэёъ]/iu -> "ru"
      default == "uk" or text =~ ~r/[іїєґ]/iu -> "uk"
      true -> "ru"
    end
  end

  # -- text into pieces -----------------------------------------------------------------------------

  @max_chunk 400

  @doc """
  `text` in the pieces it is spoken in: sentences (and lines), joined up
  to a few hundred characters, a long one split at its spaces.
  """
  def chunks(text) do
    text
    |> String.replace(~r/\r\n?/, "\n")
    |> String.split(~r/(?<=[.!?。！？])\s+|\n\s*\n|(?<=[:;])\n|\n(?=\s*[-*•]\s)/u, trim: true)
    |> Enum.map(&(&1 |> String.replace(~r/\s+/u, " ") |> String.trim()))
    |> Enum.reject(&(&1 == "" or not String.match?(&1, ~r/[\p{L}\p{N}]/u)))
    |> Enum.flat_map(&split_long/1)
    |> join_short([])
  end

  defp split_long(s) do
    if String.length(s) <= @max_chunk do
      [s]
    else
      {a, b} = String.split_at(s, @max_chunk)

      case Regex.run(~r/^(.*[\s,、，])(\S*)$/su, a) do
        [_, head, tail] when byte_size(head) > 40 -> [String.trim(head) | split_long(tail <> b)]
        _ -> [a | split_long(b)]
      end
    end
  end

  defp join_short([], acc), do: Enum.reverse(acc)

  defp join_short([s | rest], [prev | acc]) when byte_size(prev) + byte_size(s) < 160,
    do: join_short(rest, [prev <> " " <> s | acc])

  defp join_short([s | rest], acc), do: join_short(rest, [s | acc])

  # -- making the sound -----------------------------------------------------------------------------

  @doc """
  The sound of `text`: `{:ok, samples}` (16-bit, 22050 Hz, one channel)
  or `{:error, why}`. `:language` (else from the text and the keyboard),
  `:rate` (words a minute, 80 to 500), `:pitch` (0 to 99).
  """
  def synth(text, opts \\ []) do
    with nil <- missing(),
         {:ok, voice} <- pick_voice(text, opts) do
      args = espeak_args(voice, opts) ++ ["--stdout", text]

      case System.cmd(program(), args, env: Map.to_list(env()), stderr_to_stdout: false) do
        {wav, 0} -> samples(wav)
        {_, n} -> {:error, "espeak-ng failed (#{n})"}
      end
    else
      why when is_binary(why) -> {:error, why}
      {:error, _} = e -> e
    end
  rescue
    e -> {:error, Exception.message(e)}
  end

  @doc false
  def espeak_args(voice, opts) do
    rate = (opts[:rate] || @default_wpm) |> max(80) |> min(500)

    ["--path=" <> Path.dirname(data()), "-v", voice, "-s", to_string(rate)] ++
      if(opts[:pitch], do: ["-p", to_string(opts[:pitch])], else: [])
  end

  defp pick_voice(text, opts) do
    lang = opts[:language] || detect(text, keyboard_language())

    case voice(lang) do
      nil -> {:error, "there's no voice for #{language_name(lang)}"}
      v -> {:ok, v}
    end
  end

  @doc false
  # A WAV's samples: what follows its "data" chunk's header.
  def samples(wav) do
    case :binary.match(wav, "data") do
      {at, 4} when at >= 12 ->
        pcm = binary_part(wav, at + 8, byte_size(wav) - at - 8)
        {:ok, binary_part(pcm, 0, byte_size(pcm) - rem(byte_size(pcm), 2))}

      _ ->
        {:error, "espeak-ng gave no sound"}
    end
  end

  @doc "Write `text` spoken to `path`, a WAV file: `:ok` or `{:error, why}`."
  def to_wav(text, path, opts \\ []) do
    pieces = chunks(text)

    Enum.reduce_while(pieces, {:ok, []}, fn piece, {:ok, acc} ->
      case synth(piece, opts) do
        {:ok, pcm} -> {:cont, {:ok, [acc, pcm, silence(250)]}}
        e -> {:halt, e}
      end
    end)
    |> case do
      {:ok, pcm} -> File.write(path, wav(IO.iodata_to_binary(pcm), @rate))
      e -> e
    end
  end

  @doc false
  def wav(pcm, rate) do
    size = byte_size(pcm)

    <<"RIFF", size + 36::little-32, "WAVE", "fmt ", 16::little-32, 1::little-16, 1::little-16,
      rate::little-32, rate * 2::little-32, 2::little-16, 16::little-16, "data", size::little-32>> <>
      pcm
  end

  defp silence(ms), do: :binary.copy(<<0, 0>>, div(@rate * ms, 1000))

  # -- speaking -------------------------------------------------------------------------------------

  @doc """
  Speak `text` here, in the calling process, a piece at a time; returns
  when it has been said (`:ok`), or `{:error, why}`. Ending the process
  stops it.
  """
  def say(text, opts \\ []) do
    case missing() do
      nil ->
        # (the language: the whole text's, so it doesn't change mid-way)
        opts = Keyword.put_new_lazy(opts, :language, fn -> detect(text, keyboard_language()) end)
        me = self()

        sounds =
          chunks(text)
          |> Stream.map(fn piece ->
            case synth(piece, opts) do
              {:ok, pcm} ->
                pcm <> silence(120)

              {:error, why} ->
                send(me, {:speech_error, why})
                ""
            end
          end)

        result = Lepton.Sound.play(sounds, @rate, 1)

        receive do
          {:speech_error, why} -> {:error, why}
        after
          0 -> if(match?({:error, _}, result), do: result, else: :ok)
        end

      why ->
        {:error, why}
    end
  end

  @speaker Lepton.Speech.Speaker

  @doc """
  Speak `text` on the desktop, in the background: what was being said
  stops first. Nothing without the voice. `opts` as `say/2`.
  """
  def speak(text, opts \\ []) do
    stop()

    if installed?() and String.trim(text) != "" do
      spawn(fn ->
        try do
          Process.register(self(), @speaker)
          :persistent_term.put({__MODULE__, :speaking}, true)
          say(text, opts)
        rescue
          _ -> :ok
        after
          :persistent_term.put({__MODULE__, :speaking}, false)
          :persistent_term.put({__MODULE__, :quiet_since}, System.monotonic_time(:millisecond))
        end
      end)
    end

    :ok
  end

  @doc "Stop what the desktop is saying."
  def stop do
    case Process.whereis(@speaker) do
      nil ->
        :ok

      pid ->
        ref = Process.monitor(pid)
        Process.exit(pid, :kill)

        receive do
          {:DOWN, ^ref, _, _, _} -> :ok
        after
          1000 -> :ok
        end

        :persistent_term.put({__MODULE__, :speaking}, false)
        :persistent_term.put({__MODULE__, :quiet_since}, System.monotonic_time(:millisecond))
        :ok
    end
  end

  @doc "Is the desktop speaking (or did it stop less than `ms` ago)?"
  def speaking?(ms \\ 0) do
    # (the monotonic clock may be negative: no time at all when nothing was said)
    case :persistent_term.get({__MODULE__, :quiet_since}, nil) do
      _ when ms == 0 ->
        :persistent_term.get({__MODULE__, :speaking}, false)

      nil ->
        :persistent_term.get({__MODULE__, :speaking}, false)

      t ->
        :persistent_term.get({__MODULE__, :speaking}, false) or
          System.monotonic_time(:millisecond) - t < ms
    end
  end
end
