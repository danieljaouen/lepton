defmodule Lepton.Bidi do
  @moduledoc """
  Right-to-left text in a terminal: which screen column each cell of a row
  is drawn in.

  Programs write text in the order it is read, and so it stays in the
  terminal's screen (`Lepton.Screen`), in files and on the clipboard. Only
  drawing puts Hebrew and Arabic right to left: `visual/1` takes a row's
  cells and gives them in the order they are drawn, with the column each
  came from, for the pointer and the cursor. It is the Unicode
  Bidirectional Algorithm (UAX #9) without its invisible controls: numbers
  run left to right inside Hebrew, spaces and punctuation go with the
  words around them, brackets are mirrored; and Arabic letters take their
  joined forms (`Lepton.Visual.joined/1`), one to a cell.

  A row is a left-to-right paragraph, so a prompt stays where it is, and a
  Hebrew word in it is turned around in place. The lines of a frame and
  two or more spaces (a table's columns) part it: each part is reordered
  on its own. A program that knows better marks the cells of a
  right-to-left line with `tag/0`, an SGR number of Lepton's own that
  other terminals ignore: those cells are one right-to-left paragraph,
  which starts at their right edge (`le` does, `Lepton.Editor.Render`).
  """

  alias Lepton.Bidi.Data
  alias Lepton.Visual

  @tag "8502"

  @doc "The SGR parameter that marks cells as a right-to-left line."
  def tag, do: @tag

  # -- characters ----------------------------------------------------------------------------

  @table List.to_tuple(Data.ranges())
  @n tuple_size(@table)

  @doc "The Unicode bidirectional class of `cp`, `:l` for what isn't listed (`:nsm` for marks)."
  def class(cp) when cp in ?a..?z or cp in ?A..?Z, do: :l

  def class(cp) do
    case search(cp, 0, @n - 1) do
      nil -> if Visual.mark?(cp), do: :nsm, else: :l
      c -> c
    end
  end

  defp search(_cp, lo, hi) when lo > hi, do: nil

  defp search(cp, lo, hi) do
    mid = div(lo + hi, 2)
    {a, b, c} = elem(@table, mid)

    cond do
      cp < a -> search(cp, lo, mid - 1)
      cp > b -> search(cp, mid + 1, hi)
      true -> c
    end
  end

  @opening Map.new(Data.brackets())
  @closing Map.new(Data.brackets(), fn {a, b} -> {b, a} end)
  @mirrored Enum.flat_map([{?<, ?>}, {0xAB, 0xBB}, {0x2039, 0x203A}, {0x2264, 0x2265}, {0x226A, 0x226B}], fn {a, b} -> [{a, b}, {b, a}] end)
            |> Map.new()
            |> Map.merge(@opening)
            |> Map.merge(@closing)

  # (the first letter of either block that runs right to left is U+0590)
  @doc "Does `text` have a right-to-left character?"
  def rtl?(<<c, rest::binary>>) when c < 0xD6, do: rtl?(rest)
  # (they are all in these blocks: Chinese needn't be looked up)
  def rtl?(<<cp::utf8, rest::binary>>) when cp in 0x0590..0x08FF or cp in 0xFB1D..0xFEFC or cp in 0x10800..0x10FFF or cp in 0x1E800..0x1EFFF,
    do: class(cp) in [:r, :al] or rtl?(rest)

  def rtl?(<<_::utf8, rest::binary>>), do: rtl?(rest)
  def rtl?(<<_, rest::binary>>), do: rtl?(rest)
  def rtl?(<<>>), do: false

  @doc """
  The direction `text` reads in, by its first letter: `:rtl`, `:ltr`, or nil
  when it has none (digits and punctuation don't count).
  """
  def direction(<<cp::utf8, rest::binary>>) do
    case class(cp) do
      c when c in [:r, :al] -> :rtl
      :l -> :ltr
      _ -> direction(rest)
    end
  end

  def direction(<<_, rest::binary>>), do: direction(rest)
  def direction(<<>>), do: nil

  # -- a row -------------------------------------------------------------------------------------

  @doc """
  A row's cells (`{grapheme, sgr}`, or with a third element; `{"", sgr}`
  after a wide character) as they are drawn: `{cells, columns}`, where
  `columns` are the columns they were in, or nil when they are drawn as
  they are.
  """
  def visual(cells) do
    if Enum.any?(cells, &(rtl?(elem(&1, 0)) or tagged?(&1))) do
      cells |> Enum.with_index() |> units() |> areas() |> Enum.flat_map(&area/1) |> List.flatten() |> Enum.unzip()
    end
  end

  defp tagged?(cell), do: elem(cell, 1) != "" and String.contains?(elem(cell, 1), @tag)

  # A wide character and the cell after it stay together.
  defp units([{a, i}, {b, j} | rest]) when elem(b, 0) == "" and elem(a, 0) != "", do: [[{a, i}, {b, j}] | units(rest)]
  defp units([a | rest]), do: [[a] | units(rest)]
  defp units([]), do: []

  # The row's paragraphs: {direction, units}. The parts between them
  # (frames, columns of spaces) are left as they are.
  defp areas(units) do
    units
    |> Enum.chunk_by(fn [{cell, _} | _] -> tagged?(cell) end)
    |> Enum.flat_map(fn [[{cell, _} | _] | _] = us -> if tagged?(cell), do: [{:rtl, us}], else: parts(us) end)
  end

  defp parts(units) do
    units
    |> Enum.chunk_by(&kind/1)
    |> Enum.map(fn [u | more] = us -> if kind(u) == :frame or (kind(u) == :space and more != []), do: {nil, us}, else: {:ltr, us} end)
    |> Enum.chunk_by(&elem(&1, 0))
    |> Enum.map(fn [{dir, _} | _] = ps -> {dir, Enum.flat_map(ps, &elem(&1, 1))} end)
  end

  defp kind([{cell, _} | _]) do
    case elem(cell, 0) do
      " " -> :space
      # box drawing and blocks
      <<cp::utf8, _::binary>> when cp in 0x2500..0x259F -> :frame
      _ -> :text
    end
  end

  defp area({nil, units}), do: units

  defp area({dir, units}) do
    texts = units |> Enum.map(fn [{cell, _} | _] -> elem(cell, 0) end) |> Visual.joined()
    levels = levels(Enum.map(units, fn [{cell, _} | _] -> first(elem(cell, 0)) end), dir)

    [units, texts, levels]
    |> Enum.zip_with(fn [[{cell, i} | cont], text, level] ->
      {[{put_elem(cell, 0, if(rem(level, 2) == 1, do: mirror(text), else: text)), i} | cont], level}
    end)
    |> reorder()
  end

  defp first(<<cp::utf8, _::binary>>), do: cp
  defp first(_), do: ?\s

  defp mirror(<<cp::utf8, rest::binary>> = g) do
    case @mirrored do
      %{^cp => other} -> <<other::utf8, rest::binary>>
      _ -> g
    end
  end

  defp mirror(g), do: g

  @doc "Put `{item, level}`s in the order they are drawn (rule L2)."
  def reorder(items) do
    highest = items |> Enum.map(&elem(&1, 1)) |> Enum.max(fn -> 0 end)

    highest..1//-1
    |> Enum.reduce(items, fn level, items ->
      items
      |> Enum.chunk_by(&(elem(&1, 1) >= level))
      |> Enum.flat_map(fn [{_, l} | _] = run -> if l >= level, do: Enum.reverse(run), else: run end)
    end)
    |> Enum.map(&elem(&1, 0))
  end

  # -- levels (UAX #9) ---------------------------------------------------------------------------

  @doc """
  The embedding level of each character (code points) of a paragraph of
  direction `dir`: even ones run left to right, odd ones right to left.
  """
  def levels(cps, dir) do
    base = if dir == :rtl, do: 1, else: 0
    e = if dir == :rtl, do: :r, else: :l
    classes = Enum.map(cps, &class/1)

    classes
    |> weak(e)
    |> brackets(cps, e)
    |> neutral(e)
    |> Enum.map(fn
      :r -> 1
      :l -> if base == 1, do: 2, else: 0
      _number -> 2
    end)
    |> trailing(classes, base)
  end

  # W1-W7: numbers, and what belongs to them.
  defp weak(classes, e) do
    classes
    # W1: a mark is as what it is on.
    |> Enum.scan({nil, e}, fn c, {_, prev} -> c = if(c == :nsm, do: prev, else: c); {c, c} end)
    |> Enum.map(&elem(&1, 0))
    # W2, W3: digits after an Arabic letter; Arabic letters are right to left.
    |> Enum.map_reduce(e, fn
      :en, :al -> {:an, :al}
      c, _ when c in [:l, :r, :al] -> {if(c == :al, do: :r, else: c), c}
      c, strong -> {c, strong}
    end)
    |> elem(0)
    |> separators(nil)
    |> terminators()
    # W6, W7
    |> Enum.map_reduce(e, fn
      :en, :l -> {:l, :l}
      c, _ when c in [:l, :r] -> {c, c}
      c, strong when c in [:es, :et, :cs] -> {:on, strong}
      c, strong -> {c, strong}
    end)
    |> elem(0)
  end

  # W4: one separator between two numbers (1,000; 3.14; 12:30).
  defp separators([c, n | rest], n) when n in [:en, :an] and (c == :cs or (c == :es and n == :en)), do: [n | separators([n | rest], n)]
  defp separators([c | rest], _), do: [c | separators(rest, c)]
  defp separators([], _), do: []

  # W5: %, $ and the like next to a number.
  defp terminators(classes) do
    runs = Enum.chunk_by(classes, &(&1 == :et))

    [[nil | runs], runs, Enum.drop(runs, 1) ++ [nil]]
    |> Enum.zip_with(fn
      [before, [:et | _] = ets, next] -> if number_end?(before) or number_start?(next), do: Enum.map(ets, fn _ -> :en end), else: ets
      [_, run, _] -> run
    end)
    |> Enum.concat()
  end

  defp number_end?(run), do: run != nil and List.last(run) == :en
  defp number_start?(run), do: run != nil and hd(run) == :en

  # N0: a pair of brackets goes with the text inside it.
  defp brackets(classes, cps, e) do
    pairs = pairs(Enum.zip(cps, classes))

    if pairs == [] do
      classes
    else
      opposite = if e == :l, do: :r, else: :l
      t = classes |> Enum.with_index() |> Map.new(fn {c, i} -> {i, c} end)

      t =
        Enum.reduce(pairs, t, fn {a, b}, t ->
          inside = for i <- (a + 1)..(b - 1)//1, s = strong(t[i]), uniq: true, do: s

          cond do
            e in inside -> t |> Map.put(a, e) |> Map.put(b, e)
            opposite in inside ->
              before = Enum.find_value((a - 1)..0//-1, e, &strong(t[&1]))
              dir = if before == opposite, do: opposite, else: e
              t |> Map.put(a, dir) |> Map.put(b, dir)
            true -> t
          end
        end)

      for i <- 0..(map_size(t) - 1), do: t[i]
    end
  end

  defp strong(:l), do: :l
  defp strong(c) when c in [:r, :en, :an], do: :r
  defp strong(_), do: nil

  # (U+2329 and U+3008 are the same bracket)
  defp canonical(0x2329), do: 0x3008
  defp canonical(0x232A), do: 0x3009
  defp canonical(cp), do: cp

  # BD16: the bracket pairs, by where they open.
  defp pairs(chars) do
    chars
    |> Enum.with_index()
    |> Enum.reduce_while({[], []}, fn
      {{cp, :on}, i}, {stack, pairs} ->
        cond do
          is_map_key(@opening, cp) and length(stack) == 63 -> {:halt, {[], []}}
          is_map_key(@opening, cp) -> {:cont, {[{canonical(@opening[cp]), i} | stack], pairs}}
          is_map_key(@closing, cp) ->
            case Enum.split_while(stack, &(elem(&1, 0) != canonical(cp))) do
              {_, [{_, a} | stack]} -> {:cont, {stack, [{a, i} | pairs]}}
              _ -> {:cont, {stack, pairs}}
            end
          true -> {:cont, {stack, pairs}}
        end

      _, acc -> {:cont, acc}
    end)
    |> elem(1)
    |> Enum.sort()
  end

  # N1, N2: neutrals between two of one direction take it, others the paragraph's.
  defp neutral(classes, e) do
    runs = Enum.chunk_by(classes, &neutral?/1)

    {out, _} =
      Enum.map_reduce(Enum.zip(runs, tl(runs) ++ [nil]), e, fn {run, next}, before ->
        if neutral?(hd(run)) do
          dir = if next, do: strong(hd(next)), else: e
          {Enum.map(run, fn _ -> if dir == before, do: dir, else: e end), before}
        else
          {run, strong(List.last(run))}
        end
      end)

    List.flatten(out)
  end

  defp neutral?(c), do: c in [:on, :ws, :b, :s]

  # L1: the spaces at the end are the paragraph's own (its other edge).
  defp trailing(levels, classes, base) do
    n = classes |> Enum.reverse() |> Enum.take_while(&(&1 in [:ws, :b, :s])) |> length()
    Enum.take(levels, length(levels) - n) ++ List.duplicate(base, n)
  end
end
