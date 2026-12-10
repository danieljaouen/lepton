defmodule Lepton.Dictation.VAD do
  @moduledoc """
  Where speech starts and stops, in the microphone's sound (16-bit, 16
  kHz, one channel): each 20 ms frame's loudness against the room's
  noise (the quietest moment of the last three seconds). Speech begins after three
  loud frames (with the 300 ms before it, so the first sound isn't cut)
  and ends after 800 ms of quiet; an utterance is cut at 25 seconds.
  What is too short to be a word (a click, a cough under a quarter of a
  second) is dropped.
  """

  import Bitwise

  @rate 16_000
  @frame div(@rate * 20, 1000) * 2
  @pre_frames 15
  @start_frames 3
  @end_frames 40
  @min_loud 12
  @max_frames 25 * 50

  # (levels: the last few seconds' frames' loudness, newest first: the
  # quietest is the room's noise; at first, a quiet room is assumed)
  @window 150
  @assumed 100
  defstruct levels: List.duplicate(@assumed, @window),
            rest: "",
            pre: [],
            speech: nil,
            loud: 0,
            quiet: 0,
            run: 0

  def new, do: %__MODULE__{}

  @doc "The frame size in bytes (20 ms)."
  def frame_bytes, do: @frame

  @doc """
  Take more sound: `{vad, utterances}`, each a binary of the samples
  from just before the speech began to its end.
  """
  def feed(%__MODULE__{} = v, pcm) do
    frames(v.rest <> pcm, v, [])
  end

  @doc "Forget what was being heard (while Lepton itself speaks)."
  def reset(%__MODULE__{} = v),
    do: %{v | rest: "", pre: [], speech: nil, loud: 0, quiet: 0, run: 0}

  @doc "Is speech being heard now?"
  def hearing?(%__MODULE__{speech: s}), do: s != nil

  defp frames(<<f::binary-size(@frame), rest::binary>>, v, out) do
    {v, out} = frame(v, f, out)
    frames(rest, v, out)
  end

  defp frames(rest, v, out), do: {%{v | rest: rest}, Enum.reverse(out)}

  defp frame(v, f, out) do
    level = rms(f)
    levels = [level | Enum.take(v.levels, @window - 1)]
    loud? = level > threshold(noise(v))
    v = %{v | levels: levels}

    case v.speech do
      nil ->
        run = if loud?, do: v.run + 1, else: 0
        pre = Enum.take([f | v.pre], @pre_frames)

        if run >= @start_frames do
          # (newest first, as `pre` is: the frames before the speech and its start)
          {%{v | speech: pre, pre: [], loud: run, quiet: 0, run: 0}, out}
        else
          {%{v | pre: pre, run: run}, out}
        end

      speech ->
        speech = [f | speech]
        loud = if loud?, do: v.loud + 1, else: v.loud
        quiet = if loud?, do: 0, else: v.quiet + 1

        cond do
          quiet >= @end_frames or length(speech) >= @max_frames ->
            utterance = speech |> Enum.reverse() |> IO.iodata_to_binary()
            v = %{v | speech: nil, loud: 0, quiet: 0, run: 0}
            if loud >= @min_loud, do: {v, [utterance | out]}, else: {v, out}

          true ->
            {%{v | speech: speech, loud: loud, quiet: quiet}, out}
        end
    end
  end

  @doc """
  The room's noise: the quietest frame of the last three seconds (between
  words, between sentences), so that a steady fan is the room, not speech.
  """
  def noise(%__MODULE__{levels: levels}), do: Enum.min(levels)

  # Loud: well above the room (three times its level), and above a floor
  # (a silent microphone's hiss is no one speaking).
  defp threshold(noise), do: max(noise * 3, 300)

  @doc false
  def rms(f) do
    {sum, n} =
      for <<s::little-signed-16 <- f>>, reduce: {0, 0}, do: ({sum, n} -> {sum + s * s, n + 1})

    if n == 0, do: 0, else: :math.sqrt(sum / n)
  end

  @doc false
  # Test sound: `ms` of a tone at `amp` (0 for silence), 16 kHz.
  def tone(ms, amp, hz \\ 220) do
    n = div(@rate * ms, 1000)

    for i <- 0..(n - 1)//1,
        into: <<>>,
        do: <<round(amp * :math.sin(2 * :math.pi() * hz * i / @rate)) &&& 0xFFFF::little-16>>
  end
end
