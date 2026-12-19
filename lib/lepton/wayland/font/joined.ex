defmodule Lepton.Wayland.Font.Joined do
  @moduledoc """
  The joined forms of the letters Pashto adds to Arabic's.

  Unicode has the joined forms of Arabic's, Persian's and Urdu's letters
  as characters of their own (the Presentation Forms, which Unifont draws
  and `Lepton.Visual` uses), but not Pashto's: ټ ځ څ ډ ړ ږ ښ ګ ڼ ۍ have
  only their own, unjoined, glyph. Here each is made from Unifont's
  joined form of the letter it has its shape from, with its own ring,
  dots, hamza or tail, where Unifont puts them on the letter alone.

  They are drawn from private characters (`first/0` on, in plane 16, which
  icon fonts leave alone), laid out as the Presentation Forms are:
  isolated, final, then initial and medial for a letter that joins on both
  sides. Nothing but drawing ever sees them.
  """

  @first 0x10FE00

  # {letter, the letters it joins, its forms}. A form is the glyph it starts
  # from and the rows (0 to 15, from the top) that differ.
  @letters [
    # ټ: teh, a ring under it
    {0x067C, :dual,
     [
       {0x067C, %{}},
       {0xFE96, %{11 => "····#···", 12 => "···#·#··", 13 => "····#···"}},
       {0xFE97, %{11 => "··#·····", 12 => "·#·#····", 13 => "··#·····"}},
       {0xFE98, %{11 => "···#····", 12 => "··#·#···", 13 => "···#····"}}
     ]},
    # ځ: hah, a hamza over it
    {0x0681, :dual,
     [
       {0x0681, %{}},
       {0xFEA2, %{3 => "···##···", 4 => "··#·····", 5 => "···##···", 6 => "··#·····"}},
       {0xFEA3, %{3 => "···##···", 4 => "··#·····", 5 => "···##···", 6 => "··#·····"}},
       {0xFEA4, %{3 => "···##···", 4 => "··#·····", 5 => "···##···", 6 => "··#·····"}}
     ]},
    # څ: hah, three dots over it
    {0x0685, :dual,
     [
       {0x0685, %{}},
       {0xFEA2, %{3 => "···#····", 5 => "··#··#··"}},
       {0xFEA3, %{3 => "···#····", 5 => "··#·#···"}},
       {0xFEA4, %{3 => "···#····", 5 => "··#·#···"}}
     ]},
    # ډ: dal, a ring under it
    {0x0689, :right, [{0x0689, %{}}, {0xFEAA, %{11 => "····#···", 12 => "···#·#··", 13 => "····#···"}}]},
    # ړ: reh with a ring, and ږ: reh with a dot over it and one under
    {0x0693, :right, [{0x0693, %{}}, {0x0693, %{10 => "······##"}}]},
    {0x0696, :right, [{0x0696, %{}}, {0x0696, %{10 => "······##"}}]},
    # ښ: seen, a dot over it and one under
    {0x069A, :dual,
     [
       {0x069A, %{}},
       {0xFEB2, %{4 => "·····#··", 12 => "·#··#·#·"}},
       {0xFEB3, %{4 => "····#···", 12 => "····#···"}},
       {0xFEB4, %{4 => "····#···", 12 => "····#···"}}
     ]},
    # ګ: keheh, a ring on its stroke
    {0x06AB, :dual,
     [
       {0x06AB, %{}},
       {0xFB8F, %{4 => "····##··", 5 => "···##·#·", 6 => "··#··#··"}},
       {0xFB90, %{4 => "····##··", 5 => "···##·#·", 6 => "··#··#··"}},
       {0xFB91, %{4 => "····##··", 5 => "···##·#·", 6 => "··#··#··"}}
     ]},
    # ڼ: noon, a ring under it
    {0x06BC, :dual,
     [
       {0x06BC, %{}},
       {0x06BC, %{10 => "·#····##"}},
       {0xFEE7, %{11 => "··#·····", 12 => "·#·#····", 13 => "··#·····"}},
       {0xFEE8, %{11 => "···#····", 12 => "··#·#···", 13 => "···#····"}}
     ]},
    # ۍ: yeh, with a tail
    {0x06CD, :right, [{0x06CD, %{}}, {0xFBFD, %{9 => "··#·····", 10 => "·##···##", 11 => "#·#··#··", 12 => "··#···#·", 13 => "··#···#·", 14 => "···###··"}}]}
  ]

  @doc "The first of the private characters, and `last/0`, the last they can be."
  def first, do: @first
  def last, do: @first + 0xFF

  @doc "`%{letter => {its isolated form, :dual | :right}}`, as `Lepton.Visual` has the other letters."
  def letters, do: for({{cp, kind, _}, i} <- Enum.with_index(@letters), into: %{}, do: {cp, {@first + i * 4, kind}})

  @doc "The forms' glyphs, `%{character => {8, rows}}`, from Unifont's (`%{character => {8, rows}}`)."
  def glyphs(unifont) do
    for {{_, _, forms}, i} <- Enum.with_index(@letters), {{base, rows}, j} <- Enum.with_index(forms), into: %{} do
      {8, bits} = Map.fetch!(unifont, base)
      {@first + i * 4 + j, {8, for({b, y} <- Enum.with_index(:binary.bin_to_list(bits)), into: <<>>, do: <<row(rows[y], b)>>)}}
    end
  end

  defp row(nil, b), do: b
  defp row(art, _), do: for(c <- String.graphemes(art), reduce: 0, do: (n -> n * 2 + if(c == "#", do: 1, else: 0)))
end
