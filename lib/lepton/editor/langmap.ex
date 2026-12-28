defmodule Lepton.Editor.Langmap do
  @moduledoc """
  `le`'s commands from any keyboard layout: the US key a typed character is
  on. With the Hebrew layout the `i` key types ן, and in normal mode ן is
  `i`; so for every layout Lepton has (`Lepton.Wayland.Layouts`), and for
  Korean, whose jamo are typed with the US keys (ㅑ is `i`).

  The letters tell their layout, but some characters are in several places:
  Hebrew has `/` where US has `q`, and `.` where US has `/`. Those go by the
  layout in use, as the desktop says it or as the letters typed last do
  (`Lepton.Editor` keeps it).
  """

  alias Lepton.Wayland.{Keymap, Layouts}

  # %{layout => %{character => US key}}: a plain character before a shifted
  # one, when a layout has the same one twice. A dead key (Greek's ΄ ¨) is
  # its mark alone, as a terminal window sends it where keys are commands
  # (Lepton.Photon.Term).
  @layouts (for id <- Layouts.ids(), into: %{} do
              {_, table} = Layouts.get(id)

              typed = fn
                {:dead, keysym} -> with(<<cp::utf8>> <- Lepton.Accents.layout_accent("<#{keysym}>"), do: cp)
                cp -> cp
              end

              map =
                for shift <- [0, Keymap.shift()], {code, pair} <- Enum.sort(table), reduce: %{} do
                  acc ->
                    with cp when is_integer(cp) <- typed.(elem(pair, if(shift == 0, do: 0, else: 1))),
                         us when us != nil <- Keymap.text(code, shift) do
                      Map.put_new(acc, cp, us)
                    else
                      _ -> acc
                    end
                end

              {id, map}
            end)

  # The characters only other layouts have, whichever it is: %{character => {layout, US key}}.
  @foreign (for id <- Enum.reverse(Layouts.ids()), {cp, us} <- @layouts[id], cp > 127, into: %{}, do: {cp, {id, us}})

  @doc """
  The US keys of a typed key (named as `Lepton.Keys` does) with `layout` in
  use (`"us"`, `"he"`, ...): usually one; several for a Korean syllable
  that came composed, or letters read together with their marks.
  """
  def keys(<<c>> = key, layout) when c > 32 and c < 127 do
    [with(%{} = map <- @layouts[layout], us when us != nil <- map[c], do: us) || key]
  end

  def keys(<<c, _::binary>> = key, _layout) when c < 128, do: [key]

  def keys(key, layout) do
    us = key |> String.to_charlist() |> Enum.flat_map(&foreign(&1, layout))
    if us == [] or nil in us, do: [key], else: us
  end

  defp foreign(cp, layout) do
    cond do
      us = @layouts[layout][cp] -> [us]
      f = @foreign[cp] -> [elem(f, 1)]
      keys = Lepton.Hangul.keys(<<cp::utf8>>) -> keys
      true -> [nil]
    end
  end

  @doc """
  The US key for key `code` with Shift, where `layout` types the same
  character with and without it (Lao's ອ is both v and V); nil elsewhere.
  Only the terminal window, which sees Shift, can tell: it sends `le` this.
  """
  def shifted(layout, code) do
    with {_, %{^code => {cp, cp}}} <- Layouts.get(layout),
         us when us != nil <- Keymap.text(code, Keymap.shift()),
         [^us] <- keys(us, layout) do
      us
    else
      _ -> nil
    end
  end

  @doc """
  The layout a typed key shows to be in use (a small Latin letter: US), or
  nil when it could be any. A letter that several layouts have (Arabic's and
  Pashto's) is of the one `current`, when that has it.
  """
  def layout(key, current \\ "us")
  def layout(<<c>>, _current) when c in ?a..?z, do: "us"

  def layout(<<cp::utf8, _::binary>>, current) when cp > 127 do
    case @foreign do
      %{^cp => _} when is_map_key(:erlang.map_get(current, @layouts), cp) -> current
      %{^cp => {id, _}} -> id
      _ -> if Lepton.Hangul.keys(<<cp::utf8>>), do: "us"
    end
  end

  def layout(_, _current), do: nil
end
