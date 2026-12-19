defmodule Lepton.Dictation do
  @moduledoc """
  Dictation: speak, and what you say is typed into the focused window, or
  done ("New tab", "Go back", "Search for ...", "Next window", "Read
  page"), on the desktop, in any language Lepton has an input source for.

  **Hearing**: the microphone (`Lepton.Camera.mic/0`: one plugged in, a
  Bluetooth headset's, a Mac's own) through ffmpeg (the `ffmpeg` app), as
  16 kHz samples, cut into utterances where the speaker pauses
  (`Lepton.Dictation.VAD`). While Lepton itself speaks, the microphone
  is ignored: it would hear the speakers.

  **Understanding**: Whisper (whisper.cpp: the `dictation` app), offline,
  on the CPU, with a model downloaded once (`dictate setup`: `base`, 142
  MB, by default; `small` is better at Korean, Japanese, Thai and the
  other languages, and slower). The language is the input source's in
  use (Super+Space changes both), or one set (`dictate language`), or
  Whisper's guess (`auto`).

  **Acting**: `Lepton.Dictation.Commands` says whether an utterance is a
  command; Photon presses keys and types (`Lepton.Photon.voice/2`), and
  `Lepton.Speech` says what was done when spoken answers are on (`dictate
  speak`, the default): with them, and the keyboard, the desktop and
  Firefox can be used without seeing the screen.

  Settings (the model, the language, spoken answers) are kept in the
  state directory, `dictation/settings`; the models beside them.
  """

  use GenServer
  require Logger

  alias Lepton.{Apps, Camera, FFmpeg, Speech}
  alias Lepton.Dictation.{Commands, VAD}

  @app "dictation"
  @url "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-"

  # Whisper's models (multilingual): {MiB, SHA-1}, as whisper.cpp lists them.
  @models %{
    "tiny" => {75, "bd577a113a864445d4c299885e0cb97d4ba92b5f"},
    "base" => {142, "465707469ff3a37a2b9b8d8f89f2f99de7299dac"},
    "small" => {466, "55356645c2b361a969dfd0ef2c5a50d530afd8d5"},
    "medium" => {1536, "fd9727b6e1217c2f614f9b698455c4ffd82463b4"},
    "large-v3-turbo" => {1536, "4af2b29d7ec73d781377bfd1758ca957a807e941"}
  }
  @default_model "base"

  # Languages written without spaces between words: no space between two utterances.
  @unspaced ~w(ja th lo km my zh)

  # What Whisper "hears" in silence or noise (it was trained on subtitles).
  @noise [
    "thank you for watching",
    "thanks for watching",
    "please subscribe",
    "subtitles by the amara.org community",
    "you"
  ]

  # -- settings and models --------------------------------------------------------------------------

  def models, do: @models
  def default_model, do: @default_model

  def dir, do: Lepton.Persist.state_path("dictation")
  def model_path(name), do: Path.join(dir(), "ggml-#{name}.bin")
  defp settings_path, do: Path.join(dir(), "settings")

  @doc "`%{model, language, speak}`: `language` is `keyboard`, `auto` or a code."
  def settings do
    lines =
      case File.read(settings_path()) do
        {:ok, text} -> String.split(text, "\n", trim: true)
        _ -> []
      end

    get = fn key ->
      Enum.find_value(lines, fn l ->
        case String.split(l, " ", parts: 2) do
          [^key, v] -> String.trim(v)
          _ -> nil
        end
      end)
    end

    model = get.("model")

    model =
      if model in Map.keys(@models) and File.exists?(model_path(model)),
        do: model,
        else: installed_models() |> List.first() || model || @default_model

    %{model: model, language: get.("language") || "keyboard", speak: get.("speak") != "off"}
  end

  @doc "Change a setting: `:model`, `:language`, `:speak` (true or false)."
  def put(key, value) do
    s = Map.put(settings(), key, value)
    File.mkdir_p!(dir())

    File.write!(
      settings_path(),
      "model #{s.model}\nlanguage #{s.language}\nspeak #{if s.speak, do: "on", else: "off"}\n"
    )

    :persistent_term.put({__MODULE__, :speak}, s.speak)
    :ok
  end

  @doc "The models downloaded, smallest first."
  def installed_models,
    do:
      for(
        {name, _} <- Enum.sort_by(@models, fn {_, {mb, _}} -> mb end),
        File.exists?(model_path(name)),
        do: name
      )

  @doc "The language Whisper is told: the input source's, the one set, or `auto`."
  def language(setting \\ settings().language) do
    case setting do
      "keyboard" -> Speech.keyboard_language()
      lang -> lang
    end
  end

  # -- the app --------------------------------------------------------------------------------------

  def prefix, do: Application.get_env(:lepton, :dictation_prefix) || Apps.dir(@app)
  def installed?, do: File.exists?(Path.join(prefix(), "usr/bin/whisper-cli"))

  @doc "What dictation still needs, or nil: the apps, a model."
  def missing do
    cond do
      not installed?() or not FFmpeg.installed?() -> "dictation isn't set up: sudo dictate setup"
      installed_models() == [] -> "no speech model has been downloaded: sudo dictate setup"
      true -> nil
    end
  end

  @doc """
  Download model `name` (`progress` hears the bytes so far, and the
  whole), checked against its SHA-1: `:ok` or `{:error, why}`.
  """
  def download_model(name, progress \\ fn _, _ -> :ok end) do
    case @models[name] do
      nil ->
        {:error, "no model called #{name} (#{Enum.join(Map.keys(@models) |> Enum.sort(), ", ")})"}

      {mb, sha} ->
        File.mkdir_p!(dir())
        path = model_path(name)
        part = path <> ".part"
        total = mb * 1024 * 1024

        with :ok <- Lepton.Alpine.download(@url <> name <> ".bin", part, &progress.(&1, total)),
             ^sha <- sha1(part) do
          File.rename!(part, path)
          :ok
        else
          {:error, why} ->
            File.rm(part)
            {:error, "download failed: #{inspect(why)}"}

          _ ->
            File.rm(part)
            {:error, "the download was damaged (its checksum is wrong): try again"}
        end
    end
  end

  defp sha1(path) do
    File.stream!(path, 1024 * 1024)
    |> Enum.reduce(:crypto.hash_init(:sha), &:crypto.hash_update(&2, &1))
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
  end

  # -- understanding ---------------------------------------------------------------------------------

  @doc """
  What is said in `wav` (16 kHz, one channel): `{:ok, text}` or
  `{:error, why}`. `lang` a code or `auto`.
  """
  def transcribe(wav, lang, model \\ settings().model) do
    exe = Path.join(prefix(), "usr/bin/whisper-cli")
    threads = to_string(threads(capacities(), System.schedulers_online()))
    args = ["-m", model_path(model), "-l", lang, "-nt", "-np", "-t", threads, "-f", wav] ++ window(seconds(wav))
    libs = Enum.map_join(["usr/lib", "lib", "usr/lib/whisper.cpp"], ":", &Path.join(prefix(), &1))

    # (from its libraries' folder: ggml finds its CPU code, libggml-cpu-*.so, there)
    # (its messages, and ggml's, on standard error: not on Lepton's console)
    sh = if File.exists?("/bin/sh"), do: "/bin/sh", else: System.find_executable("sh")

    case System.cmd(sh, ["-c", ~S'exec "$0" "$@" 2>/dev/null', exe | args],
           cd: Path.join(prefix(), "usr/lib"),
           env: [{"LD_LIBRARY_PATH", libs}]
         ) do
      {out, 0} -> {:ok, clean(out)}
      {_, n} -> {:error, "whisper failed (#{n})"}
    end
  rescue
    e -> {:error, Exception.message(e)}
  end

  @doc false
  # How many threads: one for each fast CPU. Where some are slower (Apple
  # silicon's efficiency cores: `cpu_capacity` about half) whisper's
  # threads wait for the slowest, so more of them take longer.
  def threads(capacities, online) do
    top = Enum.max(capacities, fn -> 0 end)
    fast = Enum.count(capacities, &(&1 * 4 >= top * 3))
    if(fast > 1, do: min(fast, online), else: online) |> min(8) |> max(1)
  end

  defp capacities do
    for path <- Path.wildcard("/sys/devices/system/cpu/cpu[0-9]*/cpu_capacity"),
        {:ok, text} <- [File.read(path)],
        {n, _} <- [Integer.parse(text)],
        do: n
  end

  @doc false
  # Whisper looks at 30 seconds (1500 steps of 20 ms) however little is
  # said. Up to 10 seconds it's shown 15: the same words, in half the time.
  def window(seconds) when seconds > 0 and seconds <= 10, do: ["-ac", "768"]
  def window(_), do: []

  # How long `wav` is; 0 if it can't be told.
  defp seconds(wav) do
    with {:ok, %{size: size}} <- File.stat(wav),
         {:ok, <<"RIFF", _::32, "WAVEfmt ", 16::little-32, 1::little-16, _channels::16, _rate::32, bytes::little-32, _::binary>>} when bytes > 0 <-
           File.open(wav, [:read, :binary], &IO.binread(&1, 44)) do
      (size - 44) / bytes
    else
      _ -> 0
    end
  end

  @doc false
  # Whisper's text: one line, without what it marks as no speech ([BLANK_AUDIO], (music)).
  def clean(out) do
    text =
      out
      |> String.replace(~r/\[[^\]]*\]|\([^)]*\)|\*[^*]*\*|♪+/u, " ")
      |> String.replace(~r/\s+/u, " ")
      |> String.trim()

    if Commands.normalize(text) in @noise, do: "", else: text
  end

  # -- the server -----------------------------------------------------------------------------------

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "`:off`, `:listening`, `:hearing` (someone is speaking) or `:working`."
  def status, do: :persistent_term.get({__MODULE__, :status}, :off)

  def on?, do: status() != :off

  @doc "Is dictation listening, answering aloud (`dictate speak on`), with a voice?"
  def answers_aloud?,
    do: on?() and :persistent_term.get({__MODULE__, :speak}, true) and Speech.installed?()

  @doc "Start listening (`user`: the desktop's, for their phrases): `:ok` or `{:error, why}`."
  def start(user \\ nil), do: call({:on, user, nil})

  @doc false
  # Listening to a sound file as if it were the microphone (the self-tests:
  # a virtual machine's sound card may record nothing).
  def start_with_file(path, user \\ nil), do: call({:on, user, {:file, path}})
  def stop, do: call(:off)

  @doc "On if off, off if on."
  def toggle(user \\ nil), do: if(on?(), do: stop(), else: start(user))

  defp call(msg) do
    if Process.whereis(__MODULE__),
      do: GenServer.call(__MODULE__, msg, 15_000),
      else: {:error, "dictation isn't running"}
  end

  @impl true
  def init(_) do
    set_status(:off)
    {:ok, idle()}
  end

  defp idle,
    do: %{
      port: nil,
      os_pid: nil,
      file: false,
      # (any sound from the microphone yet; where it is)
      sound: false,
      where: nil,
      vad: VAD.new(),
      queue: :queue.new(),
      worker: nil,
      typed: false,
      user: nil,
      home: nil,
      n: 0
    }

  @impl true
  def handle_call({:on, _user, _}, _from, %{port: port} = st) when port != nil,
    do: {:reply, :ok, st}

  def handle_call({:on, user, source}, _from, st) do
    with nil <- missing(),
         {:ok, mic} <-
           (case source || Camera.mic() do
              nil -> {:error, "there's no microphone"}
              m -> {:ok, m}
            end),
         {:ok, port} <- listen(mic) do
      os_pid = with {:os_pid, p} <- Port.info(port, :os_pid), do: p, else: (_ -> nil)

      home =
        with u when u != nil <- user,
             %{home: h} <- Lepton.Users.lookup(u),
             do: h,
             else: (_ -> nil)

      st = %{
        idle()
        | port: port,
          os_pid: os_pid,
          user: user,
          home: home,
          file: match?({:file, _}, mic),
          where: where(mic)
      }

      :persistent_term.put({__MODULE__, :speak}, settings().speak)
      set_status(:listening)
      Logger.info("dictation: on (#{where(mic)}, #{language()}, model #{settings().model})")
      answer("Dictation on", 1)
      Process.send_after(self(), {:silence?, port}, Application.get_env(:lepton, :dictation_silence_ms, 4_000))
      {:reply, :ok, st}
    else
      why when is_binary(why) -> {:reply, {:error, why}, st}
      {:error, why} -> {:reply, {:error, why}, st}
    end
  end

  def handle_call(:off, _from, st), do: {:reply, :ok, off(st, "Dictation off")}

  @impl true
  def handle_cast(:off, st), do: {:noreply, off(st, "Dictation off")}

  @impl true
  def handle_info({port, {:data, pcm}}, %{port: port} = st) do
    st = if st.sound or silent?(pcm), do: st, else: %{st | sound: true}

    # (Lepton speaking: the microphone hears the speakers, not you)
    if Speech.speaking?(400) do
      {:noreply, %{st | vad: VAD.reset(st.vad)}}
    else
      {vad, utterances} = VAD.feed(st.vad, pcm)

      st =
        Enum.reduce(utterances, %{st | vad: vad}, fn u, st ->
          %{st | queue: :queue.in(u, st.queue)}
        end)

      st = next(st)
      if st.worker == nil, do: set_status(if(VAD.hearing?(vad), do: :hearing, else: :listening))
      {:noreply, st}
    end
  end

  # The microphone gone (or a file's end): what was heard is still done.
  def handle_info({port, {:exit_status, n}}, %{port: port} = st) do
    unless st.file do
      why = first_error(mic_log())
      Logger.warning("dictation: the microphone's ffmpeg stopped (#{n})#{if why, do: ": " <> why}")
      notify(if st.sound or why == nil, do: "Dictation stopped: the microphone went away.", else: "Dictation stopped: the microphone can't be read (#{why}).")
      answer("Dictation off", 1)
    end

    st = %{st | port: nil, os_pid: nil}
    set_status(if st.worker == nil and :queue.is_empty(st.queue), do: :off, else: :working)
    {:noreply, st}
  end

  # An utterance understood and done: the next.
  def handle_info({:worked, pid, typed}, %{worker: {pid, ref}} = st) do
    Process.demonitor(ref, [:flush])
    st = %{st | worker: nil, typed: typed}
    st = next(st)
    if st.worker == nil, do: set_status(if(st.port, do: :listening, else: :off))
    {:noreply, st}
  end

  def handle_info({:DOWN, ref, :process, _, reason}, %{worker: {_, ref}} = st) do
    Logger.warning("dictation: #{inspect(reason)}")
    {:noreply, next(%{st | worker: nil})}
  end

  # Nothing at all from the microphone a few seconds on: a microphone that
  # isn't there, muted, or one the kernel can't read (a Mac's built-in
  # ones, on some): say so, rather than listen to nothing.
  def handle_info({:silence?, port}, %{port: port, sound: false} = st) do
    said = "The microphone gives only silence (#{st.where}): dictation can't hear you. Is it muted, or is it the wrong one? camera mic tests it."
    Logger.warning("dictation: " <> said)
    notify(said)
    if settings().speak and Speech.installed?(), do: Speech.speak("The microphone gives only silence. Dictation can't hear you.", language: "en")
    {:noreply, st}
  end

  def handle_info(_, st), do: {:noreply, st}

  @doc false
  # Silence as a microphone that gives nothing gives it: (nearly) zeros,
  # well under any room's noise (about -80 dB).
  def silent?(pcm), do: VAD.rms(pcm) < 3

  defp next(%{worker: nil} = st) do
    case :queue.out(st.queue) do
      {{:value, pcm}, q} ->
        set_status(:working)
        n = st.n + 1
        ctx = %{typed: st.typed, home: st.home, user: st.user, n: n}
        me = self()
        worker = spawn_monitor(fn -> send(me, {:worked, self(), work(pcm, ctx)}) end)
        %{st | queue: q, worker: worker, n: n}

      {:empty, _} ->
        st
    end
  end

  defp next(st), do: st

  defp off(%{port: nil} = st, _said),
    do:
      (
        set_status(:off)
        st
      )

  defp off(st, said) do
    # (ffmpeg waiting on the microphone may not see SIGTERM: SIGKILL a second later)
    if pid = st.os_pid do
      Lepton.Sys.shim("kill", ["-TERM", to_string(pid)])

      spawn(fn ->
        Enum.find(1..10, fn _ ->
          not Lepton.Sys.os_alive?(pid) || (Process.sleep(100) && false)
        end) ||
          Lepton.Sys.shim("kill", ["-KILL", to_string(pid)])
      end)
    end

    try do
      Port.close(st.port)
    catch
      _, _ -> :ok
    end

    with {pid, _} <- st.worker, do: Process.exit(pid, :kill)
    set_status(:off)
    Logger.info("dictation: off")
    answer(said, 1)
    idle()
  end

  defp where({:file, path}), do: path
  defp where(mic), do: Camera.mic_where(mic)

  # ffmpeg reading the microphone: 16 kHz, one channel, 16-bit, on its standard output.
  # (a file: at its own speed, as if spoken, then a second of silence)
  defp listen({:file, path}) do
    args =
      ~w(-nostdin -hide_banner -loglevel error -re -i) ++
        [path] ++ ["-af", "apad=pad_dur=2", "-ac", "1", "-ar", "16000", "-f", "s16le", "pipe:1"]

    {:ok, FFmpeg.open("ffmpeg", args)}
  end

  defp listen(mic) do
    {input, filter} = Camera.mic_input(mic)

    args =
      ~w(-nostdin -hide_banner -loglevel error) ++
        input ++ ["-af", filter, "-ac", "1", "-ar", "16000", "-f", "s16le", "pipe:1"]

    File.rm(mic_log())
    {:ok, FFmpeg.open("ffmpeg", args, env: Camera.mic_env(mic), log: mic_log())}
  rescue
    e -> {:error, "the microphone can't be read: " <> Exception.message(e)}
  end

  # What ffmpeg said of the microphone, for when it stops.
  defp mic_log, do: Path.join(work_dir(), "microphone.log")

  @doc false
  # The first thing a program complained of in `log` (those after it follow from it), or nil.
  def first_error(log) do
    with {:ok, text} <- File.read(log),
         [line | _] <- text |> String.split("\n", trim: true) |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == "")) do
      line |> String.replace(~r/^(\[[^\]]*\]\s*)+/, "") |> String.slice(0, 200)
    else
      _ -> nil
    end
  end

  defp set_status(s) do
    if :persistent_term.get({__MODULE__, :status}, nil) != s do
      :persistent_term.put({__MODULE__, :status}, s)
      # (the taskbar's microphone shows it)
      if pid = Process.whereis(Lepton.Photon), do: send(pid, :wm_changed)
    end
  end

  # -- understanding and doing (in a process of its own) -------------------------------------------

  defp work(pcm, ctx) do
    wav = Path.join(work_dir(), "utterance-#{rem(ctx.n, 4)}.wav")
    File.write!(wav, Speech.wav(pcm, 16_000))
    understand(wav, ctx)
  end

  @doc false
  # An utterance (a WAV file) understood and done, as the microphone's are:
  # `ctx` has `typed` (text was typed last) and `home` (the user's phrases).
  # Returns whether text was typed.
  def understand(wav, ctx) do
    lang = language()

    case transcribe(wav, lang) do
      {:ok, ""} ->
        ctx.typed

      {:ok, text} ->
        Logger.info("dictation: heard #{inspect(text)}")
        act(Commands.parse(text, Commands.custom(ctx.home)), lang, ctx)

      {:error, why} ->
        Logger.warning("dictation: " <> why)
        notify("Dictation: " <> why)
        ctx.typed
    end
  end

  # (/run/lepton, else the temporary directory where that can't be written)
  defp work_dir do
    # (made, and writable: root's may be there already, for tests run as a user)
    Enum.find(["/run/lepton/dictation", Path.join(System.tmp_dir!(), "lepton-dictation")], fn d ->
      probe = Path.join(d, ".probe-#{System.unique_integer([:positive])}")
      File.mkdir_p(d) == :ok and File.write(probe, "") == :ok and File.rm(probe) == :ok
    end) ||
      raise File.Error, reason: :eacces, action: "make", path: "lepton-dictation"
  end

  @doc false
  # Do what was heard; returns whether text was typed last (the next gets a space before it).
  def act({:type, text}, lang, ctx) do
    text =
      if ctx.typed and lang not in @unspaced and not String.match?(text, ~r/^[\p{P}]/u),
        do: " " <> text,
        else: text

    case voice({:type, text}) do
      :copied ->
        answer("No text field here: copied", 1)
        false

      _ ->
        true
    end
  end

  def act({:command, action, said}, _lang, ctx) do
    run(action, ctx)
    if said, do: answer(said, 1)
    false
  end

  defp run({:keys, keys}, _ctx), do: voice({:keys, keys})

  defp run(:where, _ctx) do
    case Enum.find(windows(), & &1.focused) do
      nil -> answer("No window has the focus", 2)
      w -> answer(w.title, 2)
    end
  end

  defp run(:windows, _ctx) do
    case windows() do
      [] ->
        answer("No windows are open", 2)

      ws ->
        answer(
          "#{length(ws)} #{if length(ws) == 1, do: "window", else: "windows"}: " <>
            Enum.map_join(ws, ". ", & &1.title),
          2
        )
    end
  end

  defp run(:time, _ctx) do
    {_, {h, m, _}} = Lepton.Time.erl()
    {h12, ampm} = if h >= 12, do: {h - 12, "PM"}, else: {h, "AM"}

    answer(
      "It's #{if h12 == 0, do: 12, else: h12}:#{String.pad_leading(to_string(m), 2, "0")} #{ampm}",
      2
    )
  end

  defp run(:off, _ctx), do: GenServer.cast(__MODULE__, :off)
  defp run(:silence, _ctx), do: Speech.stop()

  defp run(:help, _ctx) do
    answer(
      "Say what to type, or: new tab, go back, search for, then words. Go to, then an address. Click, then a link's words. " <>
        "Next link, scroll down, read page, reader view. Next window, open, then an app. Where am I. Stop listening.",
      2
    )
  end

  defp run(:read_clipboard, _ctx), do: read(Lepton.Clipboard.get())

  defp run(:read_selection, _ctx) do
    before = Lepton.Clipboard.get()
    voice({:keys, ["ctrl+c"]})
    read(copied(before))
  end

  defp run(:read_page, _ctx) do
    before = Lepton.Clipboard.get()
    voice({:keys, ["ctrl+a", "ctrl+c"]})
    text = copied(before)
    # (the page no longer all selected)
    voice({:keys, ["escape", "ctrl+home"]})
    read(text)
  end

  defp run({:search, words}, _ctx),
    do:
      (
        field(["ctrl+l"], words)
        answer("Searching for " <> words, 1)
      )

  defp run({:go, words}, _ctx),
    do:
      (
        field(["ctrl+l"], address(words))
        answer("Going to " <> words, 1)
      )

  defp run({:find, words}, _ctx),
    do:
      (
        field(["ctrl+f"], words)
        answer("Finding " <> words, 1)
      )

  # Firefox's quick find, links only ('): the link with these words, then Enter follows it.
  defp run({:click, words}, _ctx),
    do:
      (
        field(["apostrophe"], words)
        answer("Clicking " <> words, 1)
      )

  defp run({:switch, words}, _ctx) do
    w = String.downcase(words)

    case Enum.find(windows(), &String.contains?(String.downcase(&1.title), w)) do
      nil ->
        answer("No window called " <> words, 2)

      win ->
        voice({:focus, win.key})
        answer(win.title, 1)
    end
  end

  # The app (or its window) those words name, however it was said; else a
  # website ("open example dot com"); else nothing.
  defp run({:open, words}, ctx) do
    found = Enum.find_value(Commands.app_queries(words), fn q -> with {:ok, label} <- voice({:open, q}), do: label, else: (_ -> nil) end)
    site = address(words)

    cond do
      found -> answer("Opening " <> found, 1)
      site != words -> run({:go, words}, ctx)
      true -> answer("No app called " <> words, 2)
    end
  end

  defp run({:type, words}, ctx), do: act({:type, words}, language(), %{ctx | typed: false})

  # A field opened by keys (the address bar, the find bar), the words, Enter.
  defp field(keys, words) do
    voice({:keys, keys})
    Process.sleep(250)
    voice({:type, words})
    Process.sleep(150)
    voice({:keys, ["enter"]})
  end

  @doc false
  # "example dot com" is example.com; anything else is searched for as it is.
  def address(words) do
    w = words |> String.replace(~r/\s+dot\s+/iu, ".") |> String.trim()
    if w =~ ~r/^[\w-]+(\.[\w-]+)+(\/\S*)?$/u, do: String.downcase(w), else: words
  end

  # What a copy put on the clipboard (Photon reads it from the program a moment later).
  defp copied(before) do
    Enum.find_value(1..15, "", fn _ ->
      Process.sleep(100)
      text = Lepton.Clipboard.get()
      if text != before and text != "", do: text
    end)
  end

  defp read(""), do: answer("Nothing to read", 2)
  defp read(text), do: Speech.speak(text)

  defp windows do
    case voice(:windows) do
      list when is_list(list) -> list
      _ -> []
    end
  end

  defp voice(op) do
    case Process.whereis(Lepton.Photon) do
      nil -> {:error, "the desktop isn't running"}
      pid -> Lepton.Photon.voice(pid, op)
    end
  catch
    :exit, _ -> {:error, "the desktop didn't answer"}
  end

  # Said aloud with spoken answers on; else a beep for importance 1 (on,
  # off) and a notice for 2 (answers to questions).
  defp answer(text, importance) do
    cond do
      # (Latin letters in English: the answers are; a window's title in its own script)
      settings().speak and Speech.installed?() ->
        Speech.speak(text, language: Speech.detect(text, "en"))

      importance == 2 ->
        notify(text)

      importance == 1 and text in ["Dictation on", "Dictation off"] ->
        spawn(fn -> Lepton.Sound.beep(if text == "Dictation on", do: 880, else: 440) end)

      true ->
        :ok
    end

    :ok
  end

  defp notify(text) do
    if pid = Process.whereis(Lepton.Photon),
      do: send(pid, {:notify, text, [app: "Dictation"], nil})
  end
end
