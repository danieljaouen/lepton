defmodule Lepton.Camera.CLI do
  @moduledoc """
  The `camera` command: the Camera window (`Lepton.Camera.Window`), or,
  from a terminal, the cameras and the microphone (`list`), a photo, a
  video of a set length, and a test of the microphone (`mic`: a few
  seconds recorded, and how loud they were).
  """

  alias Lepton.{Camera, FFmpeg, IO, Sound}

  def run(args, ctx) do
    case args do
      a when a in [[], ["gui"]] -> gui(ctx)
      ["list"] -> list(ctx)
      ["photo" | file] when length(file) <= 1 -> with_camera(ctx, &photo(ctx, &1, &2, List.first(file)))
      ["record", secs | file] when length(file) <= 1 -> with_seconds(ctx, secs, fn s -> with_camera(ctx, &record(ctx, &1, &2, s, List.first(file))) end)
      ["mic"] -> mic(ctx, 5)
      ["mic", secs] -> with_seconds(ctx, secs, &mic(ctx, &1))
      _ -> usage(ctx)
    end
  end

  defp usage(ctx) do
    IO.err(ctx, "usage: camera [gui] | list | photo [FILE] | record SECONDS [FILE] | mic [SECONDS]")
    2
  end

  defp fail(ctx, msg) do
    IO.err(ctx, "camera: " <> msg)
    1
  end

  defp gui(ctx) do
    if ctx.env["WAYLAND_DISPLAY"] do
      case Camera.Window.start(env: ctx.env, user: ctx.user) do
        {:ok, _} -> 0
        {:error, reason} -> fail(ctx, "can't open the window: #{inspect(reason)}")
      end
    else
      fail(ctx, "the Camera window needs the desktop (or: camera photo, camera record SECONDS)")
    end
  end

  defp list(ctx) do
    Camera.share()

    case Camera.devices() do
      [] -> IO.puts(ctx, "cameras: none")
      cams -> for c <- cams, do: IO.puts(ctx, "camera: #{c.node}\t#{c.name}")
    end

    case Camera.mic() do
      nil -> IO.puts(ctx, "microphone: none")
      m -> IO.puts(ctx, "microphone: hw:#{m.card},#{m.device}\t#{m.name}")
    end

    0
  end

  defp with_seconds(ctx, text, fun) do
    case Integer.parse(text) do
      {n, ""} when n > 0 -> fun.(n)
      _ -> usage(ctx)
    end
  end

  defp with_camera(ctx, fun) do
    Camera.share()

    with nil <- Camera.problem(),
         %{node: node} <- Camera.default(),
         mode when mode != nil <- Camera.formats(node, ctx.user) do
      fun.(node, mode)
    else
      why when is_binary(why) -> fail(ctx, why)
      _ -> fail(ctx, "the camera didn't say what pictures it gives")
    end
  end

  defp home(ctx), do: ctx.env["HOME"] || "/root"

  defp target(ctx, nil, kind, name, ext) do
    dir = Camera.folder(home(ctx), kind)
    Lepton.Users.own_new_in_home(dir, fn -> File.mkdir_p(dir) end)
    Camera.new_file(dir, name, ext)
  end

  defp target(ctx, file, _kind, _name, _ext), do: Path.expand(file, ctx.cwd)

  defp photo(ctx, node, mode, file) do
    file = target(ctx, file, :photo, "Photo", ".jpg")
    ffmpeg(ctx, Camera.photo_args(node, mode, file), %{}, file)
  end

  defp record(ctx, node, mode, secs, file) do
    file = target(ctx, file, :video, "Video", ".mp4")
    mic = Camera.mic()
    env = if mic, do: Camera.mic_env(mic), else: %{}
    IO.puts(ctx, "recording #{secs} s " <> if(mic, do: "with sound from the #{mic.name}", else: "without sound (no microphone)"))
    ffmpeg(ctx, ["-nostdin" | Camera.record_args(node, mode, mic, file, seconds: secs)], env, file)
  end

  defp mic(ctx, secs) do
    case Camera.mic() do
      nil ->
        fail(ctx, "no microphone")

      m ->
        Sound.share("/dev/snd/*")
        file = Path.join(home(ctx), "mic-test.wav")
        IO.puts(ctx, "recording #{secs} s from the #{m.name} (hw:#{m.card},#{m.device}): make some noise")

        case run_ffmpeg(ctx, Camera.mic_args(m, secs, file), Camera.mic_env(m)) do
          {out, 0} ->
            {mean, max} = Camera.loudness(out)
            IO.puts(ctx, "saved #{file}: loudness #{mean} dB on average, #{max} dB at most")
            if Camera.silent?(max), do: IO.puts(ctx, "that's silence: the microphone gave nothing (see docs: camera)")
            0

          {out, _} ->
            fail(ctx, last_line(out))
        end
    end
  end

  defp ffmpeg(ctx, args, env, file) do
    case run_ffmpeg(ctx, args, env) do
      {_, 0} ->
        IO.puts(ctx, "saved " <> file)
        0

      {out, _} ->
        fail(ctx, last_line(out))
    end
  end

  defp run_ffmpeg(ctx, args, env) do
    {exe, argv} =
      case Lepton.Users.get(ctx.user) do
        nil -> {FFmpeg.program("ffmpeg"), args}
        user -> Lepton.RunAs.command(user, FFmpeg.program("ffmpeg"), args)
      end

    System.cmd(exe, argv, env: Enum.to_list(Map.merge(FFmpeg.env(), env)), stderr_to_stdout: true, cd: home(ctx))
  rescue
    e -> {Exception.message(e), 1}
  end

  defp last_line(out) do
    case out |> String.split("\n", trim: true) |> List.last() do
      nil -> "ffmpeg failed"
      line -> line
    end
  end

end
