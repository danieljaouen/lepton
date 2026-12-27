defmodule Lepton.Dictation.Commands do
  @moduledoc """
  What a dictated utterance means: a command when the whole of it is one
  ("New tab.", "Go back", "Search for the weather in Paris"), else text
  to type. "Type ..." types what follows even when it is a command.

  The commands are English. `~/.config/lepton/dictation`, the desktop
  user's, adds phrases in any language, one a line, `PHRASE = COMMAND`:

      새 탭 = new tab
      뒤로 = go back
      검색 = search for

  A phrase for a command that takes words (`search for`, `go to`,
  `find`, `click`, `open`, `switch to`, `type`, `press`) takes the words
  after it too ("검색 날씨" searches for 날씨). `#` starts a comment.
  """

  # {phrases, action, what is said back}
  @fixed [
    # the desktop
    {["next window", "switch window", "other window"], {:keys, ["alt+tab"]}, nil},
    {["close window"], {:keys, ["alt+f4"]}, "Closed"},
    {["maximize", "maximize window"], {:keys, ["ctrl+alt+f"]}, "Maximized"},
    {["start menu", "open start menu", "open the start menu"], {:keys, ["ctrl+escape"]},
     "Start menu"},
    {["where am i", "what window", "which window", "what window is this"], :where, nil},
    {["list windows", "what windows are open", "which windows are open"], :windows, nil},
    {["what time is it", "what's the time", "what is the time"], :time, nil},
    {["stop listening", "stop dictation", "dictation off", "turn off dictation"], :off, nil},
    {["stop", "stop reading", "stop talking", "quiet", "be quiet", "silence", "shut up"],
     :silence, nil},
    {["what can i say", "help", "dictation help"], :help, nil},
    {["read clipboard", "read the clipboard"], :read_clipboard, nil},
    {["read selection", "read the selection", "read this"], :read_selection, nil},
    {["read page", "read the page", "read this page"], :read_page, nil},
    # Firefox (most work in other programs too)
    {["new tab", "open new tab", "open a new tab"], {:keys, ["ctrl+t"]}, "New tab"},
    {["close tab", "close this tab", "close the tab"], {:keys, ["ctrl+w"]}, "Tab closed"},
    {["next tab"], {:keys, ["ctrl+tab"]}, "Next tab"},
    {["previous tab", "last tab"], {:keys, ["ctrl+shift+tab"]}, "Previous tab"},
    {["go back", "back", "back page", "previous page"], {:keys, ["alt+left"]}, "Back"},
    {["go forward", "forward", "next page"], {:keys, ["alt+right"]}, "Forward"},
    {["reload", "refresh", "reload page", "reload the page", "refresh page"], {:keys, ["f5"]},
     "Reloading"},
    {["scroll down", "page down"], {:keys, ["pagedown"]}, nil},
    {["scroll up", "page up"], {:keys, ["pageup"]}, nil},
    {["top", "go to top", "top of page", "top of the page", "go to the top"],
     {:keys, ["ctrl+home"]}, "Top"},
    {["bottom", "go to bottom", "bottom of page", "bottom of the page", "go to the bottom"],
     {:keys, ["ctrl+end"]}, "Bottom"},
    {["next link", "next", "next item"], {:keys, ["tab"]}, nil},
    {["previous link", "previous", "previous item"], {:keys, ["shift+tab"]}, nil},
    {["click", "click it", "click that", "open link", "follow link", "open it", "activate"],
     {:keys, ["enter"]}, nil},
    {["address bar", "go to address bar", "location bar"], {:keys, ["ctrl+l"]}, "Address bar"},
    {["reader view", "reader mode", "toggle reader view"], {:keys, ["ctrl+alt+r"]},
     "Reader view"},
    {["zoom in", "bigger", "larger"], {:keys, ["ctrl+equal"]}, "Zoom in"},
    {["zoom out", "smaller"], {:keys, ["ctrl+minus"]}, "Zoom out"},
    {["reset zoom", "normal size", "actual size"], {:keys, ["ctrl+0"]}, "Normal size"},
    # editing
    {["new line", "next line", "line break"], {:keys, ["enter"]}, nil},
    {["new paragraph"], {:keys, ["enter", "enter"]}, nil},
    {["backspace", "delete that character"], {:keys, ["backspace"]}, nil},
    {["undo", "undo that", "scratch that"], {:keys, ["ctrl+z"]}, "Undone"},
    {["redo", "redo that"], {:keys, ["ctrl+shift+z"]}, "Redone"},
    {["select all"], {:keys, ["ctrl+a"]}, "All selected"},
    {["copy", "copy that"], {:keys, ["ctrl+c"]}, "Copied"},
    {["cut", "cut that"], {:keys, ["ctrl+x"]}, "Cut"},
    {["paste", "paste that"], {:keys, ["ctrl+v"]}, nil}
  ]

  # Commands that take the words after them: {prefixes, action}.
  @with_words [
    {["search for", "search the web for", "look up"], :search},
    {["go to window", "switch to"], :switch},
    {["go to", "open website", "open page"], :go},
    {["find on page", "find on this page", "find"], :find},
    {["click on", "click"], :click},
    {["open", "launch"], :open},
    {["type"], :type},
    {["press"], :press}
  ]

  @key_names %{
    "enter" => "enter",
    "return" => "enter",
    "tab" => "tab",
    "escape" => "escape",
    "space" => "space",
    "backspace" => "backspace",
    "delete" => "delete",
    "up" => "up",
    "down" => "down",
    "left" => "left",
    "right" => "right",
    "home" => "home",
    "end" => "end",
    "page up" => "pageup",
    "page down" => "pagedown",
    "up arrow" => "up",
    "down arrow" => "down",
    "left arrow" => "left",
    "right arrow" => "right",
    "f five" => "f5",
    "f5" => "f5",
    "f eleven" => "f11",
    "f11" => "f11",
    "f seven" => "f7",
    "f7" => "f7"
  }

  # What people call the desktop's apps, said: the name the desktop knows.
  @app_aliases %{
    "browser" => "Firefox",
    "web browser" => "Firefox",
    "the web" => "Firefox",
    "internet" => "Firefox",
    "the internet" => "Firefox",
    "web" => "Firefox",
    "fire fox" => "Firefox",
    "tor browser" => "Firefox (Tor)",
    "firefox tor" => "Firefox (Tor)",
    "private browser" => "Firefox (Tor)",
    "shell" => "Terminal",
    "console" => "Terminal",
    "command line" => "Terminal",
    "term" => "Terminal",
    "editor" => "Text Editor",
    "text edit" => "Text Editor",
    "notes" => "Text Editor",
    "task manager" => "System Monitor",
    "activity monitor" => "System Monitor",
    "top" => "System Monitor",
    "music" => "Media Player",
    "music player" => "Media Player",
    "video player" => "Media Player",
    "videos" => "Media Player",
    "player" => "Media Player",
    "password manager" => "Passwords",
    "vault" => "Passwords",
    "keychain" => "Passwords",
    "preferences" => "Settings",
    "system settings" => "Settings",
    "system preferences" => "Settings",
    "chat" => "IRC",
    "i r c" => "IRC",
    "super nintendo" => "SNES",
    "s n e s" => "SNES",
    "snez" => "SNES",
    "nes" => "SNES",
    "printer" => "Printers",
    "printing" => "Printers",
    "torrent" => "Torrents",
    "bittorrent" => "Torrents",
    "database" => "PostgreSQL",
    "postgres" => "PostgreSQL",
    "webcam" => "Camera",
    "photos" => "Photo",
    "photo viewer" => "Photo",
    "picture viewer" => "Photo",
    "image viewer" => "Photo",
    "pictures" => "Photo",
    "photo album" => "Photo",
    "q r code reader" => "Photo",
    "qr code reader" => "Photo",
    "image editor" => "GIMP",
    "photo editor" => "GIMP",
    "picture editor" => "GIMP",
    "paint program" => "GIMP",
    "photoshop" => "GIMP",
    "g i m p" => "GIMP",
    "book reader" => "Reader",
    "ebook reader" => "Reader",
    "e book reader" => "Reader",
    "books" => "Reader",
    "pdf reader" => "Reader",
    "p d f reader" => "Reader",
    "pdf viewer" => "Reader",
    "kindle" => "Reader",
    "offline wikipedia" => "Wikipedia",
    "encyclopedia" => "Wikipedia",
    "kiwix" => "Wikipedia",
    "monero wallet" => "Monero",
    "x m r" => "Monero",
    "xmr" => "Monero"
  }

  @doc """
  What to look for when "open WORDS" is said, best first: the app those
  words name, as people say it ("the web browser", "Fire fox", "the
  terminal app": Firefox, Firefox, terminal), then without the spaces
  Whisper puts in names, then the words as they were.
  """
  def app_queries(words) do
    said = normalize(words) |> String.replace(~r/[\p{P}\p{S}]+/u, " ") |> String.replace(~r/\s+/u, " ") |> String.trim()

    bare =
      said
      |> String.replace(~r/^(the|a|an|my|up|up the)\s+/u, "")
      |> String.replace(~r/\s+(app|application|program|window|please|for me|now)$/u, "")
      |> String.replace(~r/\s+(app|application|program|window)$/u, "")
      |> String.trim()

    [@app_aliases[bare], bare, String.replace(bare, " ", ""), String.trim(words)]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.uniq()
  end

  @doc "Every phrase there is, for help: `[{phrase, said}]`."
  def phrases do
    Enum.map(@fixed, fn {[p | _], _, _} -> p end) ++
      Enum.map(@with_words, fn {[p | _], _} -> p <> " ..." end)
  end

  @doc "The phrases the user added (`~/.config/lepton/dictation`): `[{phrase, command}]`, lower case."
  def custom(home) do
    case home && File.read(Path.join(home, ".config/lepton/dictation")) do
      {:ok, text} ->
        for line <- String.split(text, "\n"),
            line = line |> String.replace(~r/#.*/, "") |> String.trim(),
            [from, to] <- [String.split(line, "=", parts: 2)],
            from = normalize(from),
            to = normalize(to),
            from != "" and to != "",
            do: {from, to}

      _ ->
        []
    end
  end

  @doc """
  What `text` (as Whisper heard it) is: `{:command, action, said}` or
  `{:type, text}`. `custom` as `custom/1` gives.
  """
  def parse(text, custom \\ []) do
    text = String.trim(text)
    norm = normalize(text)
    # (a phrase of the user's: the command it stands for, and the words after it)
    {norm, words} = translate(norm, text, custom)

    case fixed(norm) do
      {action, said} ->
        {:command, action, said}

      nil ->
        case with_words(norm, words) do
          {:press, arg} -> press(arg, text)
          {kind, arg} when arg != "" -> {:command, {kind, arg}, nil}
          _ -> {:type, text}
        end
    end
  end

  defp translate(norm, text, custom) do
    Enum.find_value(custom, {norm, text}, fn {from, to} ->
      cond do
        norm == from ->
          {to, to}

        String.starts_with?(norm, from <> " ") ->
          {to <> " " <> String.trim_leading(norm, from <> " "),
           to <> " " <> drop_words(text, from)}

        true ->
          nil
      end
    end)
  end

  # `text` less its first words, as many as `phrase` has.
  defp drop_words(text, phrase) do
    n = length(String.split(phrase))
    text |> String.split(~r/\s+/u, parts: n + 1) |> Enum.drop(n) |> Enum.join(" ")
  end

  defp fixed(norm) do
    Enum.find_value(@fixed, fn {phrases, action, said} ->
      if norm in phrases, do: {action, said}
    end)
  end

  defp with_words(norm, text) do
    Enum.find_value(@with_words, fn {prefixes, kind} ->
      Enum.find_value(prefixes, fn p ->
        if String.starts_with?(norm, p <> " "), do: {kind, text |> drop_words(p) |> strip_end()}
      end)
    end)
  end

  # "Press enter": a key; "Press the button twice" is text.
  defp press(arg, text) do
    case @key_names[normalize(arg)] do
      nil -> {:type, text}
      key -> {:command, {:keys, [key]}, nil}
    end
  end

  @doc "Lower case, without the punctuation around it, spaces single."
  def normalize(text) do
    text
    |> String.downcase()
    |> String.replace(~r/[\p{P}\p{S}]+$/u, "")
    |> String.replace(~r/^[\p{P}\p{S}]+/u, "")
    |> String.replace(~r/[,、，]/u, "")
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
  end

  defp strip_end(text),
    do: text |> String.trim() |> String.replace(~r/[.!?。！？]+$/u, "") |> String.trim()
end
