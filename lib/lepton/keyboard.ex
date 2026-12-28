defmodule Lepton.Keyboard do
  @moduledoc """
  The desktop's input sources: the keyboard layouts (and Korean and
  Japanese) you type with in Photon, and which one is in use.

  A source is `"us"` (English), an input method that types through the
  US keys (`"ko"`, Korean: composed into Hangul by `Lepton.Hangul`;
  `"ja"`, Japanese: romaji to kana and kanji by `Lepton.Japanese`), or a
  layout of `Lepton.Wayland.Layouts` (Thai, Hindi, Arabic, Hebrew, ...).
  Super+Space (and the classic taskbar's keyboard menu) moves to another
  one. In Korean and Japanese, `native` says whether they type their
  own script or English: the Hangul key (Kana on a Japanese keyboard),
  Shift+Space or a tap of Right Alt switch.

  The mouse's scrolling is set here too (`scroll`): `:natural` (the
  default, as on a Mac or an iPad, where UTM passes the wheel on as it
  turns: the content follows your fingers) or `:traditional` (the wheel
  moves the view, as on Linux and Windows), and the pointer's speed
  (`speed`, 1 to 10; 5 the default: `Lepton.Photon.Input.speed_factor/2`).

  The setting is the system's, kept in the state directory (`keyboard`)
  across reboots. Photon watches it (`watch/1`, `{:keyboard, state}`) and
  sends programs a keymap with US English as the first XKB group and each
  other layout as the next (at most four groups, as XKB allows).
  """
  use Agent

  alias Lepton.Wayland.Layouts

  @max_layouts 3
  @public [:sources, :current, :native, :accents, :caps, :swap_alt, :scroll, :speed]

  defstruct sources: ["us"], current: "us", native: true, accents: true, caps: :lock, swap_alt: false, scroll: :natural, speed: 5, watchers: []

  # The input methods: sources typed through the US keys.
  @imes %{"ko" => Lepton.Hangul, "ja" => Lepton.Japanese}

  # Each source's name in its own language (the taskbar's keyboard menu).
  @native_names %{
    "us" => "English", "ko" => "한국어", "ja" => "日本語", "th" => "ไทย", "hi" => "हिंदी", "bn" => "বাংলা", "ta" => "தமிழ்",
    "km" => "ខ្មែរ", "lo" => "ລາວ", "my" => "မြန်မာ", "ar" => "العربية", "ps" => "پښتو", "he" => "עברית", "vi" => "Tiếng Việt",
    "ru" => "Русский", "uk" => "Українська", "el" => "Ελληνικά"
  }

  def start_link(_), do: Agent.start_link(fn -> load() |> console() end, name: __MODULE__)

  @doc """
  Read the settings again (at boot, once the data partition, where they
  are kept, is mounted), and tell the watchers.
  """
  def reload do
    if Process.whereis(__MODULE__), do: change(fn old -> %{load() | watchers: old.watchers} |> console() end)
    :ok
  end

  # The console starts with the kernel's keymap, where Caps Lock is a lock
  # and the Super keys type nothing.
  defp console(st) do
    if st.caps == :ctrl, do: Lepton.Keyboard.Console.set_caps(:ctrl)
    if st.swap_alt, do: Lepton.Keyboard.Console.set_super_alt(true)
    st
  end

  @doc "Every source there is: `[{id, name}]`."
  def known do
    [{"us", "English (US)"}, {"ko", "Korean (Hangul, 2-set)"}, {"ja", "Japanese (romaji to kana and kanji)"}] ++
      Enum.map(Layouts.ids(), &{&1, elem(Layouts.get(&1), 0)})
  end

  def name(id), do: with({_, n} <- List.keyfind(known(), id, 0), do: n)

  @doc "A source's name in its own language (`\"ja\"` → 日本語), for menus."
  def native_name(id), do: @native_names[id] || name(id)

  @doc "The input method a source types with (`Lepton.Hangul`, `Lepton.Japanese`), or nil."
  def ime(id), do: @imes[id]

  @doc """
  The taskbar's label for the source in use: `EN`, `TH`, ...; Korean and
  Japanese show what they type: 한 or あ, or `A` when they type English.
  """
  def label(%{current: "ko", native: true}), do: "한"
  def label(%{current: "ja", native: true}), do: "あ"
  def label(%{current: id}) when is_map_key(@imes, id), do: "A"
  def label(%{current: id}), do: label(id)
  def label("us"), do: "EN"
  def label(id), do: String.upcase(id)

  @doc """
  The state: `%{sources: [id], current: id, native: bool, accents: bool,
  caps: :lock | :ctrl, swap_alt: bool, scroll: ...}` (`native`: Korean
  or Japanese types its own script, not English; `accents`: the Alt keys type accents,
  `Lepton.Accents`; `caps`: what Caps Lock is, on the desktop and the
  text console; `swap_alt`: Alt and Super (Cmd on a Mac) trade places;
  `speed`: the mouse's and touchpad's speed, 1 to 10).
  """
  def state do
    st = if Process.whereis(__MODULE__), do: Agent.get(__MODULE__, & &1), else: load()
    Map.take(st, @public)
  end

  @doc """
  The XKB groups for `sources`: US English, then each layout (Korean and
  Japanese type through the US keys).
  """
  def groups(sources), do: ["us" | sources |> Enum.map(&layout/1) |> Enum.reject(&(&1 == "us")) |> Enum.uniq()]

  @doc "The layout (XKB group) a source types with."
  def layout(id) when id == "us" or is_map_key(@imes, id), do: "us"
  def layout(id), do: id

  @doc "The group number of the current source (0: US)."
  def group(%{sources: s, current: c}), do: Enum.find_index(groups(s), &(&1 == layout(c))) || 0

  @doc "The layout of group `n` now (for Lepton's own windows, which get no keymap)."
  def group_layout(0), do: "us"
  def group_layout(n), do: Enum.at(groups(state().sources), n, "us")

  @doc "Use these sources (the first is used now unless the current one is among them)."
  def set_sources(ids) do
    ids = Enum.uniq(ids)
    unknown = Enum.reject(ids, &name/1)

    cond do
      ids == [] -> {:error, "no input sources"}
      unknown != [] -> {:error, "unknown input source: #{Enum.join(unknown, ", ")} (see `keyboard list`)"}
      length(groups(ids)) > @max_layouts + 1 -> {:error, "at most #{@max_layouts} layouts besides English (Korean and Japanese don't count)"}
      true -> change(fn st -> %{st | sources: ids, current: if(st.current in ids, do: st.current, else: hd(ids)), native: true} end)
    end
  end

  @doc "Switch to source `id` (one of the sources)."
  def use(id) do
    if id in state().sources,
      do: change(&%{&1 | current: id, native: true}),
      else: {:error, "#{id} is not one of the input sources (`keyboard add #{id}`)"}
  end

  @doc """
  Switch to source `id`, adding it to the sources first when it isn't
  one (the taskbar's keyboard menu).
  """
  def pick(id) do
    sources = state().sources

    cond do
      id in sources -> __MODULE__.use(id)
      name(id) == nil -> {:error, "unknown input source: #{id}"}
      true -> with({:ok, _} <- set_sources(sources ++ [id]), do: __MODULE__.use(id))
    end
  end

  @doc "Switch to the next source (after the last, the first)."
  def next do
    change(fn st ->
      i = Enum.find_index(st.sources, &(&1 == st.current)) || 0
      %{st | current: Enum.at(st.sources, rem(i + 1, length(st.sources))), native: true}
    end)
  end

  @doc "Do the Alt keys type accents (`Lepton.Accents`)? On unless turned off."
  def accents?, do: state().accents

  @doc "Turn the accent keys on or off."
  def set_accents(on?) when is_boolean(on?), do: change(&%{&1 | accents: on?})

  @doc "What Caps Lock is: `:lock` (Caps Lock), or `:ctrl` (another Ctrl)."
  def caps, do: state().caps

  @doc """
  Make Caps Lock `:ctrl` or `:lock`, on the desktop (Photon) and the text
  console (the kernel's keymap, `Lepton.Keyboard.Console`).
  """
  def set_caps(caps) when caps in [:ctrl, :lock] do
    result = change(&%{&1 | caps: caps})
    Lepton.Keyboard.Console.set_caps(caps)
    result
  end

  @doc "Are Alt and Super (a Mac's Option and Cmd) swapped?"
  def swap_alt?, do: state().swap_alt

  @doc """
  Swap Alt and Super, or put them back: on the desktop (Photon) the Alt
  keys act as Super and the Super keys as Alt, so a Mac's Cmd, beside
  the space bar where a PC has Alt, is Alt. The text console has no use
  for Super: there the Super keys become Alt too (`Lepton.Keyboard.Console`).
  """
  def set_swap_alt(on?) when is_boolean(on?) do
    result = change(&%{&1 | swap_alt: on?})
    Lepton.Keyboard.Console.set_super_alt(on?)
    result
  end

  @doc "Which way the mouse scrolls: `:natural` or `:traditional`."
  def scroll, do: state().scroll

  @doc "Make scrolling `:natural` (content follows the fingers) or `:traditional`."
  def set_scroll(how) when how in [:natural, :traditional], do: change(&%{&1 | scroll: how})

  @doc "How fast the pointer moves, from 1 (slowest) to 10 (fastest); 5 the default."
  def speed, do: state().speed

  @doc "Set the pointer's speed (1 to 10)."
  def set_speed(n) when n in 1..10, do: change(&%{&1 | speed: n})

  defp speed(lines) do
    Enum.find_value(lines, 5, fn
      "speed " <> n -> with({v, ""} when v in 1..10 <- Integer.parse(String.trim(n)), do: v, else: (_ -> nil))
      _ -> nil
    end)
  end

  @doc "In Korean or Japanese: switch between its own script and English."
  def toggle_native, do: change(&%{&1 | native: not &1.native})

  @doc "In Korean or Japanese: type its own script (true) or English (false)."
  def set_native(on?) when is_boolean(on?), do: change(&%{&1 | native: on?})

  @doc "Send `pid` `{:keyboard, state}` whenever the state changes."
  def watch(pid) do
    if Process.whereis(__MODULE__), do: Agent.update(__MODULE__, &%{&1 | watchers: Enum.uniq([pid | &1.watchers])})
    :ok
  end

  defp change(fun) do
    if Process.whereis(__MODULE__) do
      {st, watchers} =
        Agent.get_and_update(__MODULE__, fn old ->
          new = fun.(old)
          ws = Enum.filter(new.watchers, &Process.alive?/1)
          {{new, ws}, %{new | watchers: ws}}
        end)

      save(st)
      public = Map.take(st, @public)
      for w <- watchers, do: send(w, {:keyboard, public})
      {:ok, public}
    else
      st = fun.(load())
      save(st)
      {:ok, Map.take(st, @public)}
    end
  end

  # -- the file: "sources us ko th", "current ko" (and "accents off", "caps ctrl", "swap-alt on", "scroll traditional", "speed 7") ---

  defp path, do: Lepton.Persist.state_path("keyboard")

  defp load do
    case File.read(path()) do
      {:ok, text} ->
        lines = String.split(text, "\n", trim: true)
        sources = for("sources " <> s <- lines, id <- String.split(s), name(id), do: id) |> Enum.uniq()
        sources = if sources == [], do: ["us"], else: sources
        current = Enum.find_value(lines, fn "current " <> c -> String.trim(c); _ -> nil end)
        %__MODULE__{sources: sources, current: if(current in sources, do: current, else: hd(sources)), accents: "accents off" not in lines, caps: if("caps ctrl" in lines, do: :ctrl, else: :lock),
          swap_alt: "swap-alt on" in lines, scroll: if("scroll traditional" in lines, do: :traditional, else: :natural), speed: speed(lines)}

      _ ->
        %__MODULE__{}
    end
  end

  defp save(st) do
    File.mkdir_p(Path.dirname(path()))
    accents = if st.accents, do: "", else: "accents off\n"
    caps = if st.caps == :ctrl, do: "caps ctrl\n", else: ""
    swap = if st.swap_alt, do: "swap-alt on\n", else: ""
    scroll = if st.scroll == :traditional, do: "scroll traditional\n", else: ""
    speed = if st.speed == 5, do: "", else: "speed #{st.speed}\n"
    File.write(path(), "sources #{Enum.join(st.sources, " ")}\ncurrent #{st.current}\n" <> accents <> caps <> swap <> scroll <> speed)
  end
end
