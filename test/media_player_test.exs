defmodule Lepton.MediaPlayerTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.{FFmpeg, Player, Radio}
  alias Lepton.Player.{CLI, Window}
  alias Lepton.Radio.ICY

  test "play's times; the status line; the keys" do
    assert Lepton.Commands.Media.time("90") == 90.0
    assert Lepton.Commands.Media.time("1:30") == 90.0
    assert Lepton.Commands.Media.time("1:02:03.5") == 3723.5
    assert Lepton.Commands.Media.time("x") == nil
    assert Player.clock(nil) == "--:--" and Player.clock(65.9) == "1:05" and Player.clock(3725) == "1:02:05"

    s = %{state: :playing, title: "Song", now_playing: nil, position: 30.0, duration: 120.0, live: false, error: nil}
    line = CLI.line(s, 1, 3, 100)
    assert line =~ "▶ [2/3] Song" and line =~ "0:30 / 2:00 [=====---------------]"
    live = CLI.line(%{s | live: true, duration: nil, title: "Radio X", now_playing: "Artist - Track", state: :paused}, 0, 1, 80)
    assert live =~ "⏸ Radio X - Artist - Track" and live =~ "live"
    # Too long for the width: cut, with an ellipsis.
    assert String.length(CLI.line(%{s | title: String.duplicate("x", 300)}, 0, 1, 80)) <= 80

    assert Window.action("SPC") == {:player, :toggle, []}
    assert Window.action("<right>") == {:player, :seek, [5]} and Window.action("<down>") == {:player, :seek, [-60]}
    assert Window.action("f") == :fullscreen and Window.action("q") == :close and Window.action("0") == {:volume, 5}
    assert Window.initial_size(%{w: 1920, h: 1080}) == {960, 540 + 30}
    assert Window.initial_size(%{w: 320, h: 240}) == {320, 240 + 30}
    assert Window.initial_size(nil) == {640, 390}
  end

  test "repeat: off, the list, one file; r changes it, in the terminal and the window" do
    assert Enum.map([:off, :all, :one], &Player.next_repeat/1) == [:all, :one, :off]
    {:ok, p} = Player.start("/nonexistent.wav", paused: true, repeat: :all)
    assert Player.status(p).repeat == :all
    assert CLI.key(p, "r") == :continue
    assert eventually(fn -> Player.status(p).repeat == :one end)
    Player.set_repeat(p, :off)
    assert eventually(fn -> Player.status(p).repeat == :off end)
    Player.stop(p)
    assert Window.action("r") == {:player, :cycle_repeat, []}

    # The list: after the last, the first again (and before the first, the last); without, the end.
    assert {CLI.after_(2, 3, :all), CLI.after_(2, 3, :off), CLI.after_(2, 3, :one), CLI.after_(0, 3, :all)} == {0, 3, 3, 1}
    assert {CLI.before(0, 3, :all), CLI.before(0, 3, :off), CLI.before(2, 3, :all)} == {2, 0, 1}

    s = %{state: :playing, title: "Song", now_playing: nil, position: 30.0, duration: 120.0, live: false, error: nil}
    assert CLI.line(Map.put(s, :repeat, :all), 1, 3, 100) =~ "▶ [2/3] [repeat] Song"
    assert CLI.line(Map.put(s, :repeat, :one), 0, 1, 100) =~ "▶ [repeat one] Song"
    refute CLI.line(Map.put(s, :repeat, :off), 0, 1, 100) =~ "repeat"
    assert {_, 2} = sh("play --repeat-one --nope x 2>&1")
  end

  test "the window: a click pauses, a double click fills the screen; a first click is never a double one" do
    now = System.monotonic_time(:millisecond)
    # (the clock starts far below 0: a first click measured from 0 looked like a double one)
    refute Window.double?(nil, now)
    refute Window.double?(nil, -576_460_752_303)
    assert Window.double?(now - 200, now)
    refute Window.double?(now - 600, now)
  end

  test "the window's bar: a row of pixels for each line, the window's width" do
    st = %{w: 480, status: %{state: :playing, position: 10.0, duration: 100.0, title: "Film", now_playing: nil, error: nil, live: false}}
    rows = Window.bar(st)
    assert length(rows) == 30 and Enum.all?(rows, &(byte_size(&1) == 480 * 4))
    live = Window.bar(%{st | status: %{st.status | live: true, duration: nil}})
    assert length(live) == 30
  end

  test "ffprobe's answers; ffmpeg's arguments (a file at its own pace, a stream as it comes)" do
    json = %{
      "format" => %{"duration" => "212.5", "tags" => %{"TITLE" => "Song", "ARTIST" => "Band"}},
      "streams" => [%{"codec_type" => "audio"}, %{"codec_type" => "video", "width" => 500, "height" => 500, "disposition" => %{"attached_pic" => 1}}]
    }

    assert %{duration: 212.5, title: "Song", artist: "Band", audio: true, video: nil} = FFmpeg.parse_probe(json)
    film = FFmpeg.parse_probe(%{"format" => %{"duration" => "N/A"}, "streams" => [%{"codec_type" => "video", "width" => 1280, "height" => 720, "avg_frame_rate" => "30000/1001"}]})
    assert film.duration == nil and film.audio == false and film.video.w == 1280
    assert_in_delta film.video.fps, 29.97, 0.01

    args = FFmpeg.audio_args("/m/a.mp3", start: 12.5)
    assert "-re" in args and ["-ss", "12.500"] == Enum.slice(args, Enum.find_index(args, &(&1 == "-ss")), 2)
    assert Enum.take(args, -9) == ["-vn", "-sn", "-f", "s16le", "-ar", "48000", "-ac", "2", "pipe:1"]
    refute "-re" in FFmpeg.audio_args("https://radio.example/s", live: true)
    refute "-nostdin" in FFmpeg.audio_args("pipe:0", live: true)
    v = FFmpeg.video_args("/m/f.mkv", 640, 360)
    assert Enum.any?(v, &(&1 =~ "scale=640:360:force_original_aspect_ratio=decrease,pad=640:360")) and "rawvideo" in v
  end


  test "the playlist without a file: the one playing (the next takes its place), one before it, one after" do
    pl = %{i: 1, items: ~w(a b c), titles: [], url: "b", opts: [], radio: false}
    assert {:playing, %{i: 1, items: ~w(a c)}} = CLI.remove(pl, 1)
    assert {:other, %{i: 0, items: ~w(b c)}} = CLI.remove(pl, 0)
    assert {:other, %{i: 1, items: ~w(a b)}} = CLI.remove(pl, 2)
    assert {:playing, %{titles: ["A", "C"]}} = CLI.remove(%{pl | titles: ~w(A B C)}, 1)
  end

  test "playlists: .m3u/.m3u8 (comments, relative paths, file:// and addresses) and .pls read; HLS isn't one; saving" do
    alias Lepton.Player.Playlist
    dir = tmp_dir("playlists")
    File.mkdir_p!(Path.join(dir, "Music"))
    File.write!(Path.join(dir, "Music/list.m3u"), "﻿#EXTM3U\r\n#EXTINF:123,Artist - A\r\na.mp3\r\n\r\n../b.flac\nfile:///srv/c%20d.ogg\nhttps://example.com/s.mp3\n")
    File.write!(Path.join(dir, "radio.pls"), "[playlist]\nFile2=two.mp3\nFile1=/one.mp3\nTitle1=One\nNumberOfEntries=2\n")
    File.write!(Path.join(dir, "hls.m3u8"), "#EXTM3U\n#EXT-X-TARGETDURATION:10\nseg1.ts\n")

    assert {:ok, [a, b, "/srv/c d.ogg", "https://example.com/s.mp3"]} = Playlist.read(Path.join(dir, "Music/list.m3u"))
    assert a == Path.join(dir, "Music/a.mp3") and b == Path.join(dir, "b.flac")
    assert Playlist.read(Path.join(dir, "radio.pls")) == {:ok, ["/one.mp3", Path.join(dir, "two.mp3")]}
    assert Playlist.file?(Path.join(dir, "radio.pls")) and not Playlist.file?(Path.join(dir, "hls.m3u8"))
    assert not Playlist.file?("https://example.com/list.m3u") and not Playlist.file?(Path.join(dir, "none.m3u"))
    # expand: playlists here become what they list; anything else stays.
    assert Playlist.expand(["/x.mp3", Path.join(dir, "radio.pls"), Path.join(dir, "hls.m3u8")]) == ["/x.mp3", "/one.mp3", Path.join(dir, "two.mp3"), Path.join(dir, "hls.m3u8")]

    ctx = %Lepton.Ctx{cwd: dir, env: %{"HOME" => dir}}
    assert {:ok, path} = Playlist.save(ctx, " Road trip ", ["/a.mp3", "https://example.com/s.mp3"])
    assert path == Path.join(dir, "Playlists/Road trip.m3u8")
    assert File.read!(path) == "#EXTM3U\n/a.mp3\nhttps://example.com/s.mp3\n"
    assert Playlist.read(path) == {:ok, ["/a.mp3", "https://example.com/s.mp3"]}
    assert {:ok, _} = Playlist.save(ctx, "old.m3u", ["/b.mp3"])
    assert Playlist.saved(ctx) == ["old.m3u", "Road trip.m3u8"]
    assert {:error, _} = Playlist.save(ctx, "", [])
    assert {:error, _} = Playlist.save(ctx, "a/b", [])
    assert {:error, _} = Playlist.save(ctx, ".hidden", [])
  end

  test "the folder view lists folders, then media files (no hidden ones)" do
    dir = tmp_dir("media")
    for f <- ["b.mp4", "A.mp3", "notes.txt", ".hidden.mp3", "c.FLAC"], do: File.write!(Path.join(dir, f), "x")
    File.mkdir_p!(Path.join(dir, "Album"))
    assert CLI.entries(dir) == [{:dir, "Album"}, {:file, "A.mp3"}, {:file, "b.mp4"}, {:file, "c.FLAC"}]
    assert CLI.media?("x.webm") and not CLI.media?("x.txt")
  end

  test "without FFmpeg: play and radio say how to install it" do
    unless FFmpeg.installed?() do
      dir = tmp_dir("media")
      File.write!(Path.join(dir, "a.mp3"), "x")
      {:ok, err} = StringIO.open("")
      assert {_, 1} = sh("play a.mp3", cwd: dir, stderr: err)
      assert elem(StringIO.contents(err), 1) =~ "sudo app install ffmpeg"
      # WAV files: Lepton's own player, no FFmpeg (here, without a sound card, it says so).
      File.write!(Path.join(dir, "a.wav"), "RIFF")
      {:ok, err} = StringIO.open("")
      assert {_, 1} = sh("play a.wav", cwd: dir, stderr: err)
      refute elem(StringIO.contents(err), 1) =~ "ffmpeg"
      assert {:ok, p} = Player.start(Path.join(dir, "a.mp3"))
      assert %{state: :error, error: "FFmpeg isn't installed" <> _} = Player.status(p)
      Player.stop(p)
    end
  end

  test "radio: your stations (the defaults until you have some), add, rm, find" do
    home = tmp_dir("radiohome")
    {out, 0} = sh("radio list", home: home)
    assert out =~ "SomaFM Groove Salad\thttps://ice2.somafm.com/groovesalad-128-mp3"
    {_, 0} = sh("radio add 'My Station' https://radio.example/live", home: home)
    {out, 0} = sh("radio list", home: home)
    assert out =~ "My Station\thttps://radio.example/live"
    assert File.read!(Path.join(home, ".config/lepton/radio")) =~ "My Station\thttps://radio.example/live\n"
    ctx = %Lepton.Ctx{env: %{"HOME" => home}}
    assert {:ok, {"My Station", _}} = Radio.find(ctx, "my st")
    assert {:ok, {"SomaFM Drone Zone", _}} = Radio.find(ctx, "drone")
    assert {:ok, {"https://x.example/a", "https://x.example/a"}} = Radio.find(ctx, "https://x.example/a")
    assert {:error, _} = Radio.find(ctx, "nothing like it")
    {_, 0} = sh("radio rm 'My Station'", home: home)
    refute elem(sh("radio list", home: home), 0) =~ "My Station"
    assert {_, 1} = sh("radio rm 'My Station'", home: home)
    assert {_, 2} = sh("radio add Bad ftp://x", home: home)
    assert {_, 2} = sh("radio add", home: home)
  end

  test "Radio Browser's answers, and the full-screen radio drawn" do
    body = JSON.encode!([%{"name" => " Jazz FM ", "url_resolved" => "https://j.example/s", "countrycode" => "GB", "codec" => "MP3", "bitrate" => 128, "tags" => "jazz"}, %{"name" => "Broken", "url" => ""}])
    assert [%{name: "Jazz FM", url: "https://j.example/s", country: "GB", codec: "MP3", bitrate: 128}] = Radio.results(body)

    st = %{view: :found, mine: Radio.defaults(), found: Radio.results(body), sel: 0, top: 0, player: nil, playing: nil, status: nil, message: nil, search: nil}
    screen = Radio.screen(st, {24, 80})
    assert length(screen) <= 24 and Enum.any?(screen, &(&1 =~ "Jazz FM")) and Enum.any?(screen, &(&1 =~ "GB MP3 128k"))
    assert Enum.join(Radio.screen(%{st | search: "lof"}, {24, 80})) =~ "Search: "

    # A Chinese name (two columns a character): its details end in the
    # same column as an English one's (the selected row has a space more).
    zh = %{name: "中国国际广播电台 古典音乐", url: "https://c.example/s", country: "CN", codec: "AAC", bitrate: 64}
    rows = Radio.screen(%{st | found: [zh | st.found], sel: 1}, {24, 80})
    [row] = Enum.filter(rows, &(&1 =~ "CN AAC 64k"))
    assert Lepton.Width.string(row) == 78 and String.ends_with?(row, "CN AAC 64k")
    [jazz] = Enum.filter(rows, &(&1 =~ "Jazz FM"))
    assert Lepton.Style.width(jazz) == 79 and Lepton.Style.strip(jazz) |> String.ends_with?("GB MP3 128k ")
    # A name too long for the row is cut by columns.
    long = %{zh | name: String.duplicate("古典", 40)}
    [row] = Enum.filter(Radio.screen(%{st | found: [long]}, {24, 80}), &(&1 =~ "CN AAC 64k"))
    assert Lepton.Style.width(row) <= 80
    ctx = %Lepton.Ctx{env: %{"HOME" => tmp_dir("radiohome")}}
    st = Radio.ui_key(ctx, %{st | search: ""}, "j")
    assert st.search == "j"
    assert Radio.ui_key(ctx, %{st | search: nil}, "TAB").view == :mine

    # The mouse: a click on a station selects it (the list starts on row 2), the wheel
    # moves, a click on a tab shows it.
    mine = %{st | view: :mine, search: nil, sel: 0} |> Map.put(:size, {24, 80})
    assert Radio.ui_key(ctx, mine, {:mouse, :press, :left, 5, 3, ""}).sel == 1
    assert Radio.ui_key(ctx, mine, {:mouse, :press, :wheel_down, 5, 3, ""}).sel == 3
    assert Radio.ui_key(ctx, mine, {:mouse, :press, :left, 26, 0, ""}).view == :found
    assert Radio.ui_key(ctx, %{mine | view: :found}, {:mouse, :press, :left, 10, 0, ""}).view == :mine

    # a adds the station; the message goes after a few seconds, and the keys come back.
    st = Radio.ui_key(ctx, %{st | search: nil}, "a") |> Radio.expire(0)
    assert st.message =~ "Added Jazz FM to your stations"
    assert Radio.expire(st, 3000).message =~ "Added Jazz FM"
    st = Radio.expire(st, 4000)
    assert st.message == nil and List.last(Radio.screen(st, {24, 80})) =~ "Enter: play"
    # Adding again shows it afresh.
    st = Radio.ui_key(ctx, Radio.ui_key(ctx, st, "a") |> Radio.expire(5000), "a") |> Radio.expire(8000)
    assert Radio.expire(st, 11000).message =~ "Added"
  end

  test "radio streams: playlists" do
    assert ICY.playlist("[playlist]\nNumberOfEntries=1\nFile1=http://s.example:8000/live\n", "http://p.example/x.pls") == {:stream, "http://s.example:8000/live"}
    assert ICY.playlist("#EXTM3U\n#EXTINF:-1,X\nhttps://s.example/a.mp3\n", "http://p.example/x.m3u") == {:stream, "https://s.example/a.mp3"}
    assert ICY.playlist("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nlo.m3u8\n", "https://h.example/x.m3u8") == {:hls, "https://h.example/x.m3u8"}
    assert ICY.playlist("\n", "http://p.example/x.m3u") == :none
    assert ICY.title("StreamTitle='Band - Song';StreamUrl='';" <> <<0, 0>>) == "Band - Song"
    assert ICY.title("StreamTitle='';") == nil
    assert ICY.title(<<"StreamTitle='Caf", 0xE9, "';">>) == "Café"

    # iHeartRadio's titles (Z100's, as it sends them): the artist and the song, not its fields.
    iheart = ~S{StreamTitle='Tate Mcrae - text="Housewife" song_spot="M" MediaBaseId="3269359" itunesTrackId="0" amgTrackId="-1" amgArtistId="0" TAID="0" TPID="440475016" cartcutId="0448801001" amgArtworkURL="https://i.iheart.com/v3/catalog/track/440475016?ops=fit(200,200),format(%22jpeg%22)" length="00:03:28" unsID="-1" spotInstanceId="-1"';}
    assert ICY.title(iheart) == "Tate Mcrae - Housewife"
    assert ICY.title(~S(StreamTitle='Adela - text="Ain't In Love" song_spot="M" length="00:03:29"';)) == "Adela - Ain't In Love"
    assert ICY.title(~S(StreamTitle='text="Z100" song_spot="T"';)) == "Z100"
    # (its other form, its url's quotes left open, as Z100 sends it)
    other = ~S{StreamTitle='title="Replay",artist="IYAZ",url="song_spot="F" MediaBaseId="0" TPID="329189675" length="00:03:00" spotInstanceId="48448bc6-e015-4ea1-99ca-5d8a487ce6c1""';}
    assert ICY.title(other) == "IYAZ - Replay"
    assert ICY.title(~S(StreamTitle='title="Station ID",artist="",url=""';)) == "Station ID"
    assert ICY.title(~S(StreamTitle=' - text="" song_spot="T"';)) == nil
    # (a title that only has "text=" in it stays as it is)
    assert ICY.title("StreamTitle='The text=\"x\" Band - Song (live)';") == ~S{The text="x" Band - Song (live)}

    # The format ffmpeg is told: AAC (which it can take for MP3: static), Ogg, FLAC; MP3 and the rest it tells itself.
    assert ICY.format("audio/aac") == "aac" and ICY.format("audio/aacp") == "aac"
    assert ICY.format("application/ogg") == "ogg" and ICY.format("audio/flac") == "flac"
    assert ICY.format("audio/mpeg") == nil and ICY.format("") == nil
    args = FFmpeg.audio_args("pipe:0", live: true, format: "aac")
    assert Enum.drop_while(args, &(&1 != "-f")) |> Enum.take(4) == ["-f", "aac", "-i", "pipe:0"]
    refute "-f" in Enum.take_while(FFmpeg.audio_args("pipe:0", live: true), &(&1 != "-i"))
  end

  test "sound: whole frames only, what's left of one kept for the next piece" do
    assert Lepton.Sound.whole(<<1, 2, 3, 4, 5, 6, 7>>, 4) == {<<1, 2, 3, 4>>, <<5, 6, 7>>}
    assert Lepton.Sound.whole(<<1, 2, 3, 4>>, 4) == {<<1, 2, 3, 4>>, ""}
    assert Lepton.Sound.whole(<<1>>, 4) == {"", <<1>>}
  end

  # A station on this machine: SHOUTcast's "ICY 200 OK", a metadata block
  # every 16 bytes of sound; a redirect and a playlist in front of it.
  defp station do
    {:ok, l} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(l)

    serve = fn serve ->
      # (the test over, its socket closed: done)
      {:ok, c} = with {:error, _} <- :gen_tcp.accept(l), do: exit(:normal)
      {:ok, req} = :gen_tcp.recv(c, 0, 5000)

      reply =
        cond do
          req =~ "GET /old" -> "HTTP/1.0 302 Found\r\nLocation: /list.pls\r\n\r\n"
          req =~ "GET /list.pls" -> "HTTP/1.0 200 OK\r\nContent-Type: audio/x-scpls\r\n\r\n[playlist]\nFile1=http://127.0.0.1:#{port}/live\n"
          req =~ "GET /page" -> "HTTP/1.0 200 OK\r\nContent-Type: text/html\r\n\r\n<html></html>"
          req =~ "Icy-MetaData: 1" ->
            meta = fn t -> m = "StreamTitle='#{t}';"; pad = 16 - rem(byte_size(m), 16); <<div(byte_size(m) + pad, 16)>> <> m <> :binary.copy(<<0>>, pad) end
            "ICY 200 OK\r\nicy-name: Test FM\r\nicy-metaint: 16\r\nContent-Type: audio/mpeg\r\n\r\n" <>
              "0123456789abcdef" <> meta.("One - First") <> "ghijklmnopqrstuv" <> <<0>> <> "wxyzWXYZ01234567" <> meta.("Two - Second") <> "tail"
        end

      :gen_tcp.send(c, reply)
      :gen_tcp.close(c)
      serve.(serve)
    end

    spawn(fn -> serve.(serve) end)
    port
  end

  test "radio streams: the sound without the titles, each title as it comes; redirects and playlists followed" do
    port = station()
    me = self()
    result = ICY.run("http://127.0.0.1:#{port}/old", &send(me, {:sound, &1}), &send(me, {:note, &1}))
    assert result == :done
    sound = collect(:sound, "")
    assert sound == "0123456789abcdefghijklmnopqrstuvwxyzWXYZ01234567tail"
    assert notes([]) == [{:format, nil}, {:name, "Test FM"}, {:title, "One - First"}, {:title, "Two - Second"}]
    assert {:error, "that address is a web page" <> _} = ICY.run("http://127.0.0.1:#{port}/page", fn _ -> :ok end, fn _ -> :ok end)
  end

  # What the Media Player does with a station: the feeder reads it (the
  # format first, ffmpeg started with it), then hands the sound to ffmpeg.
  # (What's written to ffmpeg's port is recorded rather than written: the
  # port given is the one written to, every piece.)
  test "radio streams reach ffmpeg: the format first, then the sound, without the titles" do
    port = station()
    me = self()
    write = fn p, data -> send(me, {:wrote, p, data}) end
    assert {:ok, feeder, nil} = Lepton.Player.feed(self(), "http://127.0.0.1:#{port}/live", %{}, write)
    ffmpeg = make_ref()
    send(feeder, {:port, ffmpeg})
    assert_receive {:feed_done}, 5000
    assert sink(ffmpeg, "") == "0123456789abcdefghijklmnopqrstuvwxyzWXYZ01234567tail"
    assert_receive {:icy, {:title, "One - First"}}
    # A web page, not a stream: no ffmpeg at all.
    assert {:error, "that address is a web page" <> _} = Lepton.Player.feed(self(), "http://127.0.0.1:#{port}/page", %{})
  end

  defp sink(port, acc) do
    receive do
      {:wrote, ^port, d} -> sink(port, acc <> d)
      {:wrote, other, _} -> flunk("written to #{inspect(other)}, not ffmpeg's port")
    after
      0 -> acc
    end
  end

  defp collect(tag, acc) do
    receive do
      {^tag, d} -> collect(tag, acc <> d)
    after
      0 -> acc
    end
  end

  defp notes(acc) do
    receive do
      {:note, n} -> notes(acc ++ [n])
    after
      0 -> acc
    end
  end

  # A full-screen program on a terminal a Screen draws: keys typed in, what shows.
  defp on_screen(fun, ctx_env, cwd) do
    {:ok, tty} = Lepton.TTY.start(backend: {Lepton.TTY.Capture, nil})
    ctx = %Lepton.Ctx{cwd: cwd, env: Map.merge(%{"TERM" => "xterm-256color", "NO_COLOR" => "1"}, ctx_env), tty: tty, stdin: tty, stdout: tty, stderr: tty}
    task = Task.async(fn -> fun.(ctx) end)
    Process.sleep(200)
    {task, tty}
  end

  defp type(tty, keys), do: for(k <- keys, do: (Lepton.TTY.input(tty, k); Process.sleep(120)))

  defp shown(tty) do
    {_, agent} = :sys.get_state(tty).backend
    out = Lepton.TTY.Capture.output(agent)
    # (what the last full redraw drew)
    last = out |> String.split("\e[H\e[2J") |> List.last()
    s = Lepton.Screen.new(24, 80) |> Lepton.Screen.feed("\e[H\e[2J" <> last)
    Lepton.Screen.text(s)
  end

  test "the full-screen radio: stations, a search box, Tab, quit" do
    home = tmp_dir("radiohome")
    {task, tty} = on_screen(&Radio.ui/1, %{"HOME" => home}, home)
    text = shown(tty)
    assert text =~ "Radio" and text =~ "SomaFM Groove Salad" and text =~ "Nothing playing"
    type(tty, ["j", "/", "a", "b"])
    assert shown(tty) =~ "Search: ab"
    type(tty, ["\e"])
    Process.sleep(1200)
    type(tty, ["\t"])
    assert shown(tty) =~ "/ searches Radio Browser"
    type(tty, ["q"])
    assert Task.await(task, 5000) == 0
  end

  test "the desktop's Radio without FFmpeg: it asks to install it; n declines, and says how later" do
    unless FFmpeg.installed?() do
      home = tmp_dir("radiohome")
      {task, tty} = on_screen(fn ctx -> Lepton.Shell.Exec.exec("radio", [], %Lepton.Shell{ctx: ctx}) end, %{"HOME" => home}, home)
      {_, agent} = :sys.get_state(tty).backend
      out = Lepton.TTY.Capture.output(agent)
      assert out =~ "The radio plays stations with FFmpeg, and FFmpeg isn't installed yet" and out =~ "Install it now? (y/n)"
      type(tty, ["n"])
      assert Task.await(task, 5000) == 1
      assert Lepton.TTY.Capture.output(agent) =~ "Not installed. (Later: sudo app install ffmpeg)"
    end
  end

  test "play's folder view: folders and media, into a folder and back, quit" do
    dir = tmp_dir("media")
    File.mkdir_p!(Path.join(dir, "Album"))
    File.write!(Path.join(dir, "Album/track.mp3"), "x")
    File.write!(Path.join(dir, "film.mp4"), "x")
    {task, tty} = on_screen(&CLI.choose(&1, dir), %{"HOME" => dir}, dir)
    text = shown(tty)
    assert text =~ "Media Player" and text =~ "Album/" and text =~ "film.mp4" and text =~ "../"
    type(tty, ["j", "\r"])
    assert shown(tty) =~ "track.mp3"
    type(tty, ["\d"])
    assert shown(tty) =~ "film.mp4"
    type(tty, ["q"])
    assert Task.await(task, 5000) == 0
  end

  @tag timeout: 120_000
  test "the window's picture: all of the video area, or (in a VM without KMS) at most 768x672 in the middle" do
    assert Window.box(1280, 770, nil) == {0, 0, 1280, 770}
    assert Window.box(1280, 770, {768, 672}) == {256, 49, 768, 672}
    assert Window.box(640, 360, {768, 672}) == {0, 0, 640, 360}
    # A wide video: just its shape (the black above and below isn't redrawn).
    assert Window.box(1280, 770, {768, 672}, {1280, 720}) == {256, 169, 768, 432}
    assert Window.box(1280, 770, {768, 672}, {640, 480}) == {256, 97, 768, 576}
  end

  @tag timeout: 120_000
  test "the window shows frames at the video's rate, however unevenly they come (ffmpeg gives them in bursts)" do
    run = "/tmp/lmp-#{System.unique_integer([:positive])}"
    File.mkdir_p!(run)
    on_exit(fn -> File.rm_rf(run) end)
    out = Lepton.Photon.Output.file(Path.join(run, "fb"), 640, 480)
    {:ok, ph} = Lepton.Photon.start(output: out, socket: Path.join(run, "wayland-0"))
    on_exit(fn -> if Process.alive?(ph), do: Lepton.Photon.stop(ph) end)
    env = %{"XDG_RUNTIME_DIR" => run, "WAYLAND_DISPLAY" => "wayland-0", "HOME" => run}
    {:ok, win} = Window.start(env: env, title: "paced", video: %{w: 320, h: 180, fps: 30.0})
    assert eventually(fn -> match?([%{title: "paced"}], Lepton.Photon.info(ph).windows) end)
    Process.sleep(300)

    # A stand-in for ffmpeg: frames of the window's picture size, three at once, then a pause.
    port = Port.open({:spawn, "cat"}, [:binary])
    on_exit(fn -> try do Port.close(port) rescue _ -> :ok end end)
    :sys.replace_state(win, &%{&1 | port: port})
    {_, _, w, h} = :sys.get_state(win) |> then(&Window.box(&1.w, &1.h - 30, nil))
    frame = fn i -> :binary.copy(<<i, i, i, 255>>, w * h) end
    :erlang.trace(win, true, [:call, :monotonic_timestamp])
    :erlang.trace_pattern({Window, :paint, 1}, true, [:local])

    for burst <- 0..3 do
      for i <- 0..2, do: send(win, {port, {:data, frame.(burst * 3 + i)}})
      Process.sleep(100)
    end

    Process.sleep(200)
    :erlang.trace(win, false, [:call])
    paints = Stream.repeatedly(fn -> receive do {:trace_ts, _, :call, _, ts} -> ts after 0 -> nil end end) |> Enum.take_while(& &1) |> Enum.map(&System.convert_time_unit(&1, :native, :millisecond))
    gaps = paints |> Enum.chunk_every(2, 1, :discard) |> Enum.map(fn [a, b] -> b - a end)
    # 12 frames, a paint each (the first may come with the bar's), never two at once.
    assert length(paints) >= 12
    assert Enum.all?(Enum.take(gaps, -10), &(&1 >= 20)), "frames shown in bursts: #{inspect(gaps)}"
    GenServer.stop(win)
  end

  @tag timeout: 120_000
  test "with FFmpeg: a video in the window, full screen, the picture capped in the middle and only it redrawn" do
    if FFmpeg.installed?() do
      dir = tmp_dir("media-win")
      file = Path.join(dir, "red.mp4")
      {_, 0} = System.cmd(FFmpeg.program("ffmpeg"), ~w(-hide_banner -loglevel error -f lavfi -i color=c=red:s=320x240:d=20 -pix_fmt yuv420p #{file}), env: Enum.to_list(FFmpeg.env()))
      run = "/tmp/lmw-#{System.unique_integer([:positive])}"
      File.mkdir_p!(run)
      on_exit(fn -> File.rm_rf(run) end)
      out = Lepton.Photon.Output.file(Path.join(run, "fb"), 1280, 800)
      {:ok, ph} = Lepton.Photon.start(output: out, socket: Path.join(run, "wayland-0"))
      on_exit(fn -> if Process.alive?(ph), do: Lepton.Photon.stop(ph) end)
      env = %{"XDG_RUNTIME_DIR" => run, "WAYLAND_DISPLAY" => "wayland-0", "HOME" => dir}
      {:ok, win} = Window.start(env: env, title: "red", max_picture: {768, 672})
      assert eventually(fn -> match?([%{title: "red"}], Lepton.Photon.info(ph).windows) end)
      Lepton.Photon.input(ph, {:key, 33, true})
      Lepton.Photon.input(ph, {:key, 33, false})
      assert eventually(fn -> match?([%{fullscreen: true}], Lepton.Photon.info(ph).windows) end)
      send(win, {:start_video, file, 0.0, false})
      rgb = fn x, y -> binary_part(Lepton.Photon.Output.read(out, x, y, 1, 1), 0, 3) end
      # (B, G, R: red. Not in the middle: the pointer is there.)
      assert eventually(fn -> match?(<<b, g, r>> when r > 200 and g < 60 and b < 60, rgb.(500, 300)) end)
      # Black around the picture (x 256..1023, y 49..720), the bar under it.
      assert rgb.(100, 300) == <<0, 0, 0>> and rgb.(1200, 300) == <<0, 0, 0>> and rgb.(500, 20) == <<0, 0, 0>>
      assert rgb.(1200, 790) != <<0, 0, 0>>
      GenServer.stop(win)
    end
  end

  defp eventually(fun, tries \\ 100) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(100); eventually(fun, tries - 1)
    end
  end

  @tag timeout: 120_000
  test "with FFmpeg: the folder view plays the marked file; a adds another to the playlist as it plays" do
    if FFmpeg.installed?() do
      dir = tmp_dir("media")

      for {name, secs} <- [{"one.wav", 30}, {"two.wav", 30}] do
        file = Path.join(dir, name)
        {_, 0} = System.cmd(FFmpeg.program("ffmpeg"), ~w(-hide_banner -loglevel error -f lavfi -i sine=duration=#{secs} #{file}), env: Enum.to_list(FFmpeg.env()))
      end

      {task, tty} = on_screen(&CLI.choose(&1, dir), %{"HOME" => dir}, dir)
      # Mark one.wav (Space), then Enter on two.wav: just one.wav plays.
      type(tty, ["j", " "])
      assert shown(tty) =~ "1 marked: Enter plays them"
      type(tty, ["\r"])
      assert Enum.any?(1..50, fn _ -> Process.sleep(100); shown(tty) =~ "▶ one" end)
      refute shown(tty) =~ "[1/"
      # a: the folder view, to add two.wav; one.wav plays on, now 1 of 2.
      type(tty, ["a"])
      assert shown(tty) =~ "add to the playlist"
      type(tty, ["j", "j", "\r"])
      assert Enum.any?(1..30, fn _ -> Process.sleep(100); shown(tty) =~ "▶ [1/2] one" end)
      assert shown(tty) =~ "Added to the playlist: two.wav"
      # e: the playlist, the one playing marked; Enter on two.wav plays it.
      type(tty, ["e"])
      assert shown(tty) =~ "the playlist  2 files" and shown(tty) =~ "▶ 1. one.wav"
      type(tty, ["j", "\r"])
      assert Enum.any?(1..50, fn _ -> Process.sleep(100); shown(tty) =~ "[2/2] two" end)
      # s saves it, by a name typed, in ~/Playlists.
      type(tty, ["e", "s", "m", "i", "x", "\r"])
      assert shown(tty) =~ "Saved as ~/Playlists/mix.m3u8" and shown(tty) =~ ~s(the playlist "mix")
      saved = Path.join(dir, "Playlists/mix.m3u8")
      assert File.read!(saved) == "#EXTM3U\n#{Path.join(dir, "one.wav")}\n#{Path.join(dir, "two.wav")}\n"
      type(tty, ["q"])
      # d removes one.wav; then two.wav, the one playing: the list is done, back to the folder.
      type(tty, ["e", "k", "d"])
      assert shown(tty) =~ "1 file" and shown(tty) =~ "▶ 1. two.wav"
      refute shown(tty) =~ "one.wav"
      type(tty, ["d"])
      assert Enum.any?(1..30, fn _ -> Process.sleep(100); shown(tty) =~ "Space: mark several" end)
      # p: the saved playlists; Enter on one plays what it lists, by its name.
      type(tty, ["p"])
      assert shown(tty) =~ "mix.m3u8"
      type(tty, ["j", "\r"])
      assert Enum.any?(1..50, fn _ -> Process.sleep(100); shown(tty) =~ "▶ [1/2] one" end)
      type(tty, ["e"])
      assert shown(tty) =~ ~s(the playlist "mix")
      # o: a saved one in place of this one (here, the same), from its first file.
      type(tty, ["j", "\r"])
      assert Enum.any?(1..50, fn _ -> Process.sleep(100); shown(tty) =~ "▶ [2/2] two" end)
      type(tty, ["e", "o"])
      assert shown(tty) =~ "open a playlist" and shown(tty) =~ "mix.m3u8"
      type(tty, ["j", "\r"])
      assert Enum.any?(1..50, fn _ -> Process.sleep(100); shown(tty) =~ "▶ [1/2] one" end)
      type(tty, ["q"])
      assert Enum.any?(1..30, fn _ -> Process.sleep(100); shown(tty) =~ "Space: mark several" end)
      type(tty, ["q"])
      assert Task.await(task, 5000) == 0
    end
  end

  @tag timeout: 120_000
  test "with FFmpeg: repeat goes on from file to file (r, then the other file removed: the one left plays again and again)" do
    if FFmpeg.installed?() do
      dir = tmp_dir("media")

      for name <- ~w(one.wav two.wav) do
        {_, 0} = System.cmd(FFmpeg.program("ffmpeg"), ~w(-hide_banner -loglevel error -f lavfi -i sine=duration=2 #{Path.join(dir, name)}), env: Enum.to_list(FFmpeg.env()))
      end

      # Each player starts in the mode it's given (`play --repeat`, and the next file after `r`).
      {:ok, p} = CLI.open(%Lepton.Ctx{cwd: dir, env: %{"HOME" => dir}}, Path.join(dir, "one.wav"), nil, nil, repeat: :all, video: false)
      assert Player.status(p).repeat == :all
      Player.stop(p)

      {task, tty} = on_screen(&CLI.choose(&1, dir), %{"HOME" => dir}, dir)
      type(tty, ["j", "\r"])
      assert Enum.any?(1..50, fn _ -> Process.sleep(100); shown(tty) =~ "▶ [1/2] one" end)
      type(tty, ["r", "e", "j", "d", "q"])
      # Three times its length: it's played again (twice), still repeating, not back at the folder.
      Process.sleep(6000)
      assert shown(tty) =~ "[repeat] one"
      refute shown(tty) =~ "Space: mark several"
      type(tty, ["q"])
      assert Enum.any?(1..30, fn _ -> Process.sleep(100); shown(tty) =~ "Space: mark several" end)
      type(tty, ["q"])
      assert Task.await(task, 5000) == 0
    end
  end

  test "with FFmpeg: a generated file played to its end; seeking; pausing keeps the place" do
    if FFmpeg.installed?() do
      dir = tmp_dir("media")
      file = Path.join(dir, "tone.wav")
      {_, 0} = System.cmd(FFmpeg.program("ffmpeg"), ~w(-hide_banner -loglevel error -f lavfi -i sine=duration=3 #{file}), env: Enum.to_list(FFmpeg.env()))
      {:ok, info} = FFmpeg.probe(file)
      assert_in_delta info.duration, 3.0, 0.1
      {:ok, p} = Player.start(file, info: info, env: %{"HOME" => dir})
      assert_receive {:player, ^p, %{state: :ended, position: pos}}, 15_000
      assert_in_delta pos, 3.0, 0.2
      Player.seek(p, {:to, 1.0})
      Process.sleep(500)
      Player.pause(p)
      Process.sleep(200)
      at = Player.status(p).position
      Process.sleep(500)
      assert Player.status(p).position == at and at >= 1.0
      Player.stop(p)

      # Repeating it: from the start again at its end, never :ended.
      {:ok, p} = Player.start(file, info: info, env: %{"HOME" => dir}, start: 2.0, repeat: :one)
      assert_receive {:player, ^p, %{state: :playing, position: pos}} when pos < 1.0, 15_000
      refute_received {:player, ^p, %{state: :ended}}
      Player.stop(p)
    end
  end
end
