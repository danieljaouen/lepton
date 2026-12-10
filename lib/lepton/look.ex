defmodule Lepton.Look do
  @moduledoc """
  How the classic desktop looks: its theme (`:light`, the grey of
  Windows 95, or `:dark`) and its wallpaper (one of `wallpapers/0`: a
  colour or a gradient, or a picture file, scaled to cover the screen).

  The setting is the system's, kept in the state directory (`look`:
  "theme dark", "wallpaper dusk" or "wallpaper /home/me/Pictures/a.jpg")
  across reboots. Photon watches it (`watch/1`, `{:look, state}`) and
  draws the desktop and its windows' frames again. The right-click menu
  on the desktop, Settings and the `theme` and `wallpaper` commands
  change it.
  """
  use Agent

  @default_wallpaper "teal"

  # id => {name, {:color, hex} | {:gradient, top, bottom}}
  @wallpapers [
    {"teal", "Teal", {:color, "#008080"}},
    {"navy", "Navy", {:color, "#1d2b53"}},
    {"slate", "Slate", {:color, "#2f3640"}},
    {"black", "Black", {:color, "#000000"}},
    {"forest", "Forest", {:color, "#1e5631"}},
    {"plum", "Plum", {:color, "#5b2c6f"}},
    {"dusk", "Dusk", {:gradient, "#2b1055", "#d53369"}},
    {"ocean", "Ocean", {:gradient, "#0f2027", "#2c7a8c"}},
    {"sunrise", "Sunrise", {:gradient, "#ff7e5f", "#feb47b"}},
    {"night", "Night", {:gradient, "#000000", "#30304a"}}
  ]

  @picture_exts ~w(.jpg .jpeg .png .webp .bmp .gif)

  defstruct theme: :light, wallpaper: @default_wallpaper, watchers: []

  def start_link(_), do: Agent.start_link(&load/0, name: __MODULE__)

  @doc "The built-in wallpapers: `[{id, name, kind}]`."
  def wallpapers, do: @wallpapers

  @doc "`%{theme: :light | :dark, wallpaper: id or path}`."
  def state do
    st = if Process.whereis(__MODULE__), do: Agent.get(__MODULE__, & &1), else: load()
    Map.take(st, [:theme, :wallpaper])
  end

  def dark?, do: state().theme == :dark

  @doc "Read the setting again (at boot, once the data partition is mounted)."
  def reload do
    if Process.whereis(__MODULE__), do: change(fn old -> %{load() | watchers: old.watchers} end)
    :ok
  end

  @doc "Use theme `:light` or `:dark`."
  def set_theme(theme) when theme in [:light, :dark], do: change(&%{&1 | theme: theme})

  @doc """
  Use a wallpaper: a built-in one's id (`"dusk"`), or a picture file
  (JPEG, PNG, ...; shown with ffmpeg, an app installed on demand).
  """
  def set_wallpaper(id_or_path) do
    cond do
      List.keymember?(@wallpapers, id_or_path, 0) ->
        change(&%{&1 | wallpaper: id_or_path})

      picture?(id_or_path) and File.regular?(id_or_path) ->
        if Lepton.FFmpeg.installed?(),
          do: change(&%{&1 | wallpaper: Path.expand(id_or_path)}),
          else: {:error, "pictures are shown with ffmpeg: install it first (app install ffmpeg)"}

      true ->
        {:error, "#{id_or_path}: not a wallpaper (#{Enum.map_join(@wallpapers, ", ", &elem(&1, 0))}) or a picture file"}
    end
  end

  @doc "Is `path` a picture's name (by its extension)?"
  def picture?(path), do: String.downcase(Path.extname(path)) in @picture_exts

  @doc "The pictures in `dir` (`~/Pictures`), newest first, at most `n`."
  def pictures(dir, n \\ 12) do
    case File.ls(dir) do
      {:ok, names} ->
        names
        |> Enum.filter(&picture?/1)
        |> Enum.map(&Path.join(dir, &1))
        |> Enum.filter(&File.regular?/1)
        |> Enum.sort_by(&(File.stat!(&1, time: :posix).mtime), :desc)
        |> Enum.take(n)

      _ ->
        []
    end
  end

  @doc "A wallpaper's name: a built-in one's, or the picture's file name."
  def wallpaper_name(id) do
    case List.keyfind(@wallpapers, id, 0) do
      {_, name, _} -> name
      nil -> Path.basename(id)
    end
  end

  @doc """
  The wallpaper as a function from a row (0 to `h - 1`) to its `w`
  pixels (BGRA, as `Lepton.Photon.Render` draws). With `cached: true` a
  picture not decoded yet is not decoded now (the default colour, until
  it is). A picture that can't be
  shown (gone, no ffmpeg) is the default colour.
  """
  def rows(id, w, h, opts \\ []) do
    case List.keyfind(@wallpapers, id, 0) do
      {_, _, {:color, hex}} ->
        row = :binary.copy(rgb(hex), w)
        fn _ -> row end

      {_, _, {:gradient, top, bottom}} ->
        {r1, g1, b1} = parts(top)
        {r2, g2, b2} = parts(bottom)
        mix = fn a, b, y -> a + div((b - a) * min(max(y, 0), h - 1), max(h - 1, 1)) end
        # (a row made when it is drawn: a whole screen of them is a lot to keep)
        fn y -> :binary.copy(<<mix.(b1, b2, y), mix.(g1, g2, y), mix.(r1, r2, y), 255>>, w) end

      nil ->
        case picture(id, w, h, opts[:cached] == true) do
          {:ok, pixels} -> fn y -> binary_part(pixels, min(max(y, 0), h - 1) * w * 4, w * 4) end
          _ -> rows(@default_wallpaper, w, h)
        end
    end
  end

  @doc "A wallpaper's colour for a swatch (a gradient's middle; nil for a picture)."
  def swatch(id) do
    case List.keyfind(@wallpapers, id, 0) do
      {_, _, {:color, hex}} -> [hex]
      {_, _, {:gradient, top, bottom}} -> [top, bottom]
      nil -> nil
    end
  end

  # A picture scaled to cover w x h and cropped, as BGRA, by ffmpeg (kept
  # for the same file and size, so a new frame doesn't decode it again).
  defp picture(path, w, h, cached?) do
    key = {__MODULE__, :picture}
    stamp = with {:ok, s} <- File.stat(path), do: {path, s.mtime, s.size, w, h}

    case :persistent_term.get(key, nil) do
      {^stamp, pixels} when stamp != nil ->
        {:ok, pixels}

      _ ->
        with {path, _, _, _, _} <- stamp,
             false <- cached?,
             true <- Lepton.FFmpeg.installed?() || {:error, :no_ffmpeg},
             {:ok, pixels} <- decode(path, w, h) do
          :persistent_term.put(key, {stamp, pixels})
          {:ok, pixels}
        else
          _ -> :error
        end
    end
  end

  defp decode(path, w, h) do
    vf = "scale=#{w}:#{h}:force_original_aspect_ratio=increase,crop=#{w}:#{h}"
    port = Lepton.FFmpeg.open("ffmpeg", ["-v", "error", "-i", path, "-frames:v", "1", "-vf", vf, "-f", "rawvideo", "-pix_fmt", "bgra", "pipe:1"])
    collect(port, [], w * h * 4)
  end

  defp collect(port, acc, size) do
    receive do
      {^port, {:data, data}} -> collect(port, [acc | data], size)
      {^port, {:exit_status, 0}} -> (bin = IO.iodata_to_binary(acc); if byte_size(bin) == size, do: {:ok, bin}, else: {:error, :short})
      {^port, {:exit_status, n}} -> {:error, {:ffmpeg, n}}
    after
      20_000 -> (Port.close(port); {:error, :timeout})
    end
  end

  defp rgb(hex), do: (fn {r, g, b} -> <<b, g, r, 255>> end).(parts(hex))
  defp parts("#" <> <<r::binary-2, g::binary-2, b::binary-2>>), do: {String.to_integer(r, 16), String.to_integer(g, 16), String.to_integer(b, 16)}

  @doc "Send `pid` `{:look, state}` whenever the setting changes."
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
      public = Map.take(st, [:theme, :wallpaper])
      for w <- watchers, do: send(w, {:look, public})
      {:ok, public}
    else
      st = fun.(load())
      save(st)
      {:ok, Map.take(st, [:theme, :wallpaper])}
    end
  end

  # -- the file: "theme dark", "wallpaper dusk" ------------------------------------------------

  defp path, do: Lepton.Persist.state_path("look")

  defp load do
    case File.read(path()) do
      {:ok, text} ->
        lines = String.split(text, "\n", trim: true)
        wallpaper = Enum.find_value(lines, @default_wallpaper, fn "wallpaper " <> w -> String.trim(w); _ -> nil end)
        %__MODULE__{theme: if("theme dark" in lines, do: :dark, else: :light), wallpaper: wallpaper}

      _ ->
        %__MODULE__{}
    end
  end

  defp save(st) do
    File.mkdir_p(Path.dirname(path()))
    File.write(path(), "theme #{st.theme}\nwallpaper #{st.wallpaper}\n")
  end
end
