defmodule Lepton.Player.Playlist do
  @moduledoc """
  Playlists the Media Player saves and opens: `.m3u8` files (Extended
  M3U, UTF-8) in `~/Playlists`, a file a line (its full path, or an
  address). Reading takes other players' too: `.m3u`, `.m3u8` and `.pls`,
  paths relative to the playlist's folder, comments skipped. An HLS
  stream's `.m3u8` (`#EXT-X-` lines) isn't one: ffmpeg plays that.
  """

  alias Lepton.Ctx

  @exts ~w(.m3u .m3u8 .pls)

  @doc "Where saved playlists go: `~/Playlists`."
  def dir(ctx), do: Path.join(Ctx.home(ctx), "Playlists")

  @doc "Is `path` a playlist file here (not an address, not an HLS stream)?"
  def file?(path) do
    String.downcase(Path.extname(path)) in @exts and not (path =~ ~r{^[a-z][a-z0-9+.-]*://}i) and
      File.regular?(path) and not hls?(path)
  end

  defp hls?(path) do
    case File.read(path) do
      {:ok, text} -> String.contains?(text, "#EXT-X-")
      _ -> false
    end
  end

  @doc "The files (and addresses) a playlist lists, in order: `{:ok, items}` or `{:error, why}`."
  def read(path) do
    with {:ok, text} <- File.read(path) do
      base = Path.dirname(Path.expand(path))
      lines = text |> String.replace_prefix("﻿", "") |> String.split(~r/\r?\n/) |> Enum.map(&String.trim/1)

      items =
        if String.downcase(Path.extname(path)) == ".pls" do
          for(l <- lines, [_, n, v] <- [Regex.run(~r/^File(\d+)=(.+)$/i, l)], do: {String.to_integer(n), v})
          |> Enum.sort_by(&elem(&1, 0))
          |> Enum.map(&elem(&1, 1))
        else
          Enum.reject(lines, &(&1 == "" or String.starts_with?(&1, "#")))
        end

      {:ok, Enum.map(items, &resolve(&1, base))}
    else
      {:error, reason} -> {:error, "#{Path.basename(path)}: #{:file.format_error(reason)}"}
    end
  end

  defp resolve(item, base) do
    cond do
      item =~ ~r{^file://}i -> URI.decode(URI.parse(item).path || "")
      item =~ ~r{^[a-z][a-z0-9+.-]*://}i -> item
      true -> Path.expand(item, base)
    end
  end

  @doc "`paths` with each playlist file among them replaced by what it lists."
  def expand(paths) do
    Enum.flat_map(paths, fn p ->
      if file?(p) do
        case read(p) do
          {:ok, items} -> items
          _ -> []
        end
      else
        [p]
      end
    end)
  end

  @doc "The playlist's text: `#EXTM3U`, then each item on a line of its own."
  def text(items), do: Enum.map_join(["#EXTM3U" | items], "", &(&1 <> "\n"))

  @doc """
  Save `items` as the playlist `name` in `~/Playlists` (`NAME.m3u8`,
  replacing one of that name): `{:ok, path}` or `{:error, why}`.
  """
  def save(ctx, name, items) do
    name = String.trim(name)

    cond do
      name == "" -> {:error, "a playlist needs a name"}
      String.contains?(name, "/") or name in [".", ".."] or String.starts_with?(name, ".") -> {:error, "a name without / (and not starting with .)"}
      true ->
        name = if String.downcase(Path.extname(name)) in @exts, do: name, else: name <> ".m3u8"
        path = Path.join(dir(ctx), name)

        Lepton.Users.own_new(ctx, path, fn ->
          with :ok <- File.mkdir_p(dir(ctx)), :ok <- File.write(path, text(items)) do
            {:ok, path}
          else
            {:error, reason} -> {:error, "can't save #{name}: #{:file.format_error(reason)}"}
          end
        end)
    end
  end

  @doc "The saved playlists' names, without `.m3u8`, A to Z."
  def saved(ctx) do
    case File.ls(dir(ctx)) do
      {:ok, names} -> names |> Enum.filter(&(String.downcase(Path.extname(&1)) in @exts)) |> Enum.sort_by(&String.downcase/1)
      _ -> []
    end
  end
end
