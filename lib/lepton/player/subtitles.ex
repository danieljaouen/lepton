defmodule Lepton.Player.Subtitles do
  @moduledoc """
  Subtitles for the media player's videos: text files (`.srt`, and the
  `.ass`, `.ssa` and `.vtt` ffmpeg reads too), drawn into the pictures
  by ffmpeg's `subtitles` filter (libass; `Lepton.FFmpeg.video_args/4`).

  A video's own are found beside it (`find/1`): `movie.srt` for
  `movie.mp4`, else one such as `movie.en.srt`. `play --subtitles FILE`
  names one, and `t` in the player chooses one while it plays.

  ffmpeg reads a copy (`prepare/3`): in UTF-8, as libass wants (a file
  that isn't is taken as Windows-1252, as most older `.srt` files are),
  under a plain name (a filter's options can't take any name as it is).
  """

  alias Lepton.Users

  @exts ~w(.srt .ass .ssa .vtt)

  @doc "The extensions of subtitle files."
  def exts, do: @exts

  @doc "Is `path` a subtitle file (by its extension)?"
  def file?(path), do: String.downcase(Path.extname(path || "")) in @exts

  @doc """
  The subtitles beside a video file: `NAME.srt` (or another of the
  extensions) for `NAME.mp4`, else the first `NAME.*.srt` (`NAME.en.srt`),
  in order of their names. nil for none, and for an address.
  """
  def find(video) do
    if video =~ ~r{^[a-z][a-z0-9+.-]*://}i do
      nil
    else
      dir = Path.dirname(video)
      root = Path.rootname(Path.basename(video))

      case File.ls(dir) do
        {:ok, names} ->
          subs = names |> Enum.filter(&file?/1) |> Enum.sort()
          exact = Enum.find(subs, &(Path.rootname(&1) == root))
          tagged = Enum.find(subs, &String.starts_with?(&1, root <> "."))
          if name = exact || tagged, do: Path.join(dir, name)

        _ ->
          nil
      end
    end
  end

  @doc """
  The copy ffmpeg reads, in `dir` (the user's runtime folder): `{:ok,
  path}`, or `{:error, why}` (not there, or not the user's to read).
  `user` is the name of the account playing (nil: Lepton's own).
  """
  def prepare(path, dir, user) do
    ctx = %Lepton.Ctx{user: user}

    with :ok <- Users.check_read(ctx, path) |> why(path),
         {:ok, data} <- File.read(path) |> why(path) do
      copy = Path.join(dir, "lepton-subtitles-#{:erlang.phash2(path)}" <> String.downcase(Path.extname(path)))
      File.mkdir_p(dir)

      case File.write(copy, utf8(data)) do
        :ok -> File.chmod(copy, 0o644); {:ok, copy}
        {:error, r} -> {:error, "can't write #{copy}: #{:file.format_error(r)}"}
      end
    end
  end

  defp why(:ok, _path), do: :ok
  defp why({:ok, _} = ok, _path), do: ok
  defp why({:error, r}, path), do: {:error, "#{Path.basename(path)}: #{:file.format_error(r)}"}

  @doc false
  # UTF-8 (without a byte order mark): as it is, or from Windows-1252.
  def utf8(<<0xEF, 0xBB, 0xBF, rest::binary>>), do: utf8(rest)

  def utf8(data) do
    if String.valid?(data), do: data, else: cp1252(data)
  end

  # Windows-1252: Latin-1 but for 0x80..0x9F (curly quotes, dashes, €).
  @cp1252 %{
    0x80 => 0x20AC, 0x82 => 0x201A, 0x83 => 0x0192, 0x84 => 0x201E, 0x85 => 0x2026, 0x86 => 0x2020, 0x87 => 0x2021,
    0x88 => 0x02C6, 0x89 => 0x2030, 0x8A => 0x0160, 0x8B => 0x2039, 0x8C => 0x0152, 0x8E => 0x017D, 0x91 => 0x2018,
    0x92 => 0x2019, 0x93 => 0x201C, 0x94 => 0x201D, 0x95 => 0x2022, 0x96 => 0x2013, 0x97 => 0x2014, 0x98 => 0x02DC,
    0x99 => 0x2122, 0x9A => 0x0161, 0x9B => 0x203A, 0x9C => 0x0153, 0x9E => 0x017E, 0x9F => 0x0178
  }

  defp cp1252(data), do: for(<<b <- data>>, into: <<>>, do: <<Map.get(@cp1252, b, b)::utf8>>)
end
