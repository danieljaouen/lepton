defmodule Lepton.SubtitlesTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.FFmpeg
  alias Lepton.Player.{Subtitles, Window}

  test "a video's subtitles are beside it: NAME.srt, else NAME.LANG.srt; none for an address" do
    dir = tmp_dir("subsfind")
    for f <- ~w(movie.mp4 movie.en.srt other.srt show.mkv show.srt show.fr.srt notes.txt), do: File.write!(Path.join(dir, f), "")
    assert Subtitles.find(Path.join(dir, "movie.mp4")) == Path.join(dir, "movie.en.srt")
    assert Subtitles.find(Path.join(dir, "show.mkv")) == Path.join(dir, "show.srt")
    assert Subtitles.find(Path.join(dir, "notes.mp4")) == nil
    assert Subtitles.find("https://example.com/movie.mp4") == nil
    assert Subtitles.file?("a.SRT") and Subtitles.file?("b.vtt") and not Subtitles.file?("c.txt")
  end

  test "the copy ffmpeg reads: UTF-8 (Windows-1252 converted, no byte order mark); not one the user can't read" do
    assert Subtitles.utf8("caf\xE9 \x93quoted\x94 \x80") == "café “quoted” €"
    assert Subtitles.utf8(<<0xEF, 0xBB, 0xBF>> <> "déjà") == "déjà"
    assert Subtitles.utf8("déjà") == "déjà"

    dir = tmp_dir("subsprep")
    src = Path.join(dir, "My Movie, part 1 [x].srt")
    File.write!(src, "1\n00:00:01,000 --> 00:00:02,000\nna\xEFve\n")
    assert {:ok, copy} = Subtitles.prepare(src, Path.join(dir, "run"), nil)
    # (a plain name: a filter's options can't take that one)
    assert Path.basename(copy) =~ ~r/^lepton-subtitles-\d+\.srt$/
    assert File.read!(copy) =~ "naïve"
    assert {:error, msg} = Subtitles.prepare(Path.join(dir, "none.srt"), dir, nil)
    assert msg =~ "none.srt"
    assert {:error, _} = Subtitles.prepare(Path.join(Lepton.Persist.state_dir(), "shadow"), dir, "nobody-at-all")
  end

  test "the filter draws them on the fitted picture; from a later start, with the video's own times" do
    args = FFmpeg.video_args("in.mp4", 640, 360, subtitles: "/run/x/s.srt", fps: 25.0)
    vf = Enum.at(args, Enum.find_index(args, &(&1 == "-vf")) + 1)
    assert vf =~ ~r/pad=[^,]+,subtitles=filename=\/run\/x\/s\.srt,format=bgr0$/
    assert ["-fps_mode", "cfr", "-r", "25.000"] -- args == []

    args = FFmpeg.video_args("in.mp4", 640, 360, subtitles: "/run/x/s.srt", start: 12.5)
    vf = Enum.at(args, Enum.find_index(args, &(&1 == "-vf")) + 1)
    assert vf =~ "setpts=PTS+12.500/TB,subtitles=filename=/run/x/s.srt,setpts=PTS-STARTPTS"
    assert "-readrate_initial_burst" in args
    refute FFmpeg.video_args("in.mp4", 640, 360) |> Enum.join(" ") =~ "subtitles"
  end


  test "play --subtitles FILE; t in the player chooses some, v in the window hides them" do
    assert Lepton.Player.CLI.key(self(), "t") == :subtitles
    assert Window.action("v") == :subtitles
    assert {out, 2} = sh("play --subtitles 2>&1")
    assert out =~ "--subtitles takes a file"
  end
  @tag timeout: 120_000
  test "with FFmpeg: the window draws the subtitles, the right ones from a later start, and v hides them" do
    if FFmpeg.installed?() and FFmpeg.font_dirs() != [] do
      dir = tmp_dir("subswin")
      video = Path.join(dir, "black.mp4")
      {_, 0} = System.cmd(FFmpeg.program("ffmpeg"), ~w(-hide_banner -loglevel error -f lavfi -i color=c=black:s=320x180:d=30:r=10 -pix_fmt yuv420p #{video}), env: Enum.to_list(FFmpeg.env()))
      srt = Path.join(dir, "black.srt")
      File.write!(srt, "1\n00:00:00,000 --> 00:00:09,000\nWWWW WWWW WWWW\n\n2\n00:00:20,000 --> 00:00:29,000\nII\n")

      run = "/tmp/lsw-#{System.unique_integer([:positive])}"
      File.mkdir_p!(run)
      on_exit(fn -> File.rm_rf(run) end)
      out = Lepton.Photon.Output.file(Path.join(run, "fb"), 800, 600)
      {:ok, ph} = Lepton.Photon.start(output: out, socket: Path.join(run, "wayland-0"))
      on_exit(fn -> if Process.alive?(ph), do: Lepton.Photon.stop(ph) end)
      env = %{"XDG_RUNTIME_DIR" => run, "WAYLAND_DISPLAY" => "wayland-0", "HOME" => dir}
      {:ok, win} = Window.start(env: env, title: "subs", video: %{w: 320, h: 180, fps: 10.0}, subtitles: srt)
      assert eventually(fn -> match?([%{title: "subs"}], Lepton.Photon.info(ph).windows) end)
      # (f: full screen, the picture from 0,0, the bar its last 30 rows)
      Lepton.Photon.input(ph, {:key, 33, true})
      Lepton.Photon.input(ph, {:key, 33, false})
      assert eventually(fn -> match?([%{fullscreen: true}], Lepton.Photon.info(ph).windows) end)
      Process.sleep(300)

      # Bright pixels low in the picture (the pointer in the middle, the bar under it, left out): the subtitles.
      bright = fn ->
        pixels = Lepton.Photon.Output.read(out, 0, 380, 800, 600 - 40 - 380)
        for <<b, _g, _r, _x <- pixels>>, b > 200, reduce: 0, do: (n -> n + 1)
      end

      send(win, {:start_video, video, 0.0, false})
      assert eventually(fn -> bright.() > 100 end), "no subtitles drawn"
      wide = bright.()

      # From 21 s: the second (narrow) line, not the first.
      send(win, {:start_video, video, 21.0, false})
      Process.sleep(1500)
      assert eventually(fn -> (n = bright.()) > 10 and n < wide / 2 end), "not the line at 21 s"

      # v: hidden (as its key does: shown no more, the pictures again).
      assert Window.action("v") == :subtitles
      :sys.replace_state(win, &%{&1 | subtitles_on: false})
      send(win, {:start_video, video, 21.0, false})
      assert eventually(fn -> bright.() == 0 end), "still drawn"
      GenServer.stop(win)
    end
  end

  defp eventually(fun, tries \\ 80) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(100); eventually(fun, tries - 1)
    end
  end
end
