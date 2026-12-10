defmodule Lepton.Japanese.Dict do
  @moduledoc """
  The dictionary Japanese conversion looks words up in: SKK-JISYO.L, the
  SKK project's large dictionary (GPL 2 or later, github.com/skk-dev/dict),
  downloaded when Japanese is added (`install/1`) and kept, packed, in
  the state directory (`japanese/SKK-JISYO.L.bin`).

  It has two tables: words by their reading (`かんじ` → 漢字 幹事 ...), and
  inflected words by their stem and the consonant of their ending (`かk`
  → 書 掛 ...: 書く, 書き). The choices you make are remembered
  (`learn/2`, `japanese/learned`) and offered first next time.
  """

  @url "https://raw.githubusercontent.com/skk-dev/dict/master/json/SKK-JISYO.L.json"

  def url, do: @url

  defp dir, do: Lepton.Persist.state_path("japanese")
  defp path, do: Path.join(dir(), "SKK-JISYO.L.bin")
  defp learned_path, do: Path.join(dir(), "learned")

  @doc "Is the dictionary downloaded?"
  def installed?, do: :persistent_term.get({__MODULE__, :dict}, nil) != nil or File.regular?(path())

  @doc """
  Download the dictionary and keep it: `:ok` or `{:error, reason}`.
  (About 10 MB to download, 3 MB kept.)
  """
  def install(url \\ @url) do
    with {:ok, json} <- Lepton.Alpine.get(url),
         {:ok, data} <- decode(json) do
      packed = pack(data)
      File.mkdir_p!(dir())
      tmp = path() <> ".tmp"
      File.write!(tmp, :erlang.term_to_binary(packed, [:compressed]))
      File.rename!(tmp, path())
      :persistent_term.put({__MODULE__, :dict}, packed)
      :ok
    end
  end

  # (a page that isn't the dictionary: an error, not a crash)
  defp decode(json) do
    case JSON.decode(json) do
      {:ok, %{"okuri_nasi" => _, "okuri_ari" => _} = d} -> {:ok, d}
      _ -> {:error, "not an SKK dictionary"}
    end
  end

  @doc false
  # SKK's JSON as the tables kept: reading => "word/word/..." (the
  # candidates that are Lisp code, `(concat ...)`, left out).
  def pack(%{"okuri_nasi" => nasi, "okuri_ari" => ari}), do: {pack(nasi), pack(ari)}

  def pack(table) when is_map(table) do
    Map.new(table, fn {k, words} -> {k, words |> Enum.reject(&String.starts_with?(&1, "(concat")) |> Enum.join("/")} end)
  end

  @doc false
  # Use these tables (tests): `%{reading => [word]}` twice.
  def put(nasi, ari), do: :persistent_term.put({__MODULE__, :dict}, pack(%{"okuri_nasi" => nasi, "okuri_ari" => ari}))

  @doc false
  def forget do
    :persistent_term.erase({__MODULE__, :dict})
    :persistent_term.erase({__MODULE__, :learned})
    :ok
  end

  # The tables, read once; nil without a dictionary.
  defp tables do
    case :persistent_term.get({__MODULE__, :dict}, nil) do
      nil ->
        with {:ok, bin} <- File.read(path()),
             {%{}, %{}} = t <- safe_binary_to_term(bin) do
          :persistent_term.put({__MODULE__, :dict}, t)
          t
        else
          _ -> nil
        end

      t ->
        t
    end
  end

  defp safe_binary_to_term(bin) do
    :erlang.binary_to_term(bin)
  rescue
    _ -> nil
  end

  @doc "Load the dictionary now (so the first conversion doesn't wait)."
  def preload, do: (tables(); :ok)

  @doc "The words read `reading` (`\"かんじ\"` → 漢字 幹事 ...)."
  def words(reading) do
    case tables() do
      {nasi, _} -> split(nasi[reading])
      nil -> []
    end
  end

  @doc "The stems of inflected words: `okuri(\"かk\")` → 書 掛 ..."
  def okuri(key) do
    case tables() do
      {_, ari} -> split(ari[key])
      nil -> []
    end
  end

  defp split(nil), do: []
  defp split(s), do: String.split(s, "/", trim: true)

  @doc "The word chosen for `reading` before, or nil."
  def learned(reading), do: learned_map()[reading]

  @doc "Remember that `word` was chosen for `reading`."
  def learn(reading, word) do
    map = learned_map()

    if map[reading] != word do
      map = Map.put(map, reading, word)
      :persistent_term.put({__MODULE__, :learned}, map)
      File.mkdir_p(dir())
      File.write(learned_path(), Enum.map(map, fn {r, w} -> [r, "\t", w, "\n"] end))
    end

    :ok
  end

  defp learned_map do
    case :persistent_term.get({__MODULE__, :learned}, nil) do
      nil ->
        map =
          case File.read(learned_path()) do
            {:ok, text} -> for line <- String.split(text, "\n", trim: true), [r, w] <- [String.split(line, "\t")], into: %{}, do: {r, w}
            _ -> %{}
          end

        :persistent_term.put({__MODULE__, :learned}, map)
        map

      map ->
        map
    end
  end
end
