defmodule Lepton.PhotoTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.{Photo, TestQR}
  alias Lepton.Photo.UI

  @url "https://trylepton.app/docs/photo.html"

  defp event(st, e), do: UI.handle(st, e)
  defp on(st, e), do: st |> event(e) |> elem(0)
  defp key(st, k), do: on(st, {:key, k, 0})

  defp image(path, {w, h}, n \\ 1), do: %{path: path, kind: "png", w: w, h: h, ow: w, oh: h, frames: List.to_tuple(List.duplicate(:binary.copy(<<10, 20, 30, 255>>, w * h), n)), delays: List.to_tuple(List.duplicate(100, n))}

  # A window's state with a picture open, its folder listed.
  defp open(pictures, at, size, codes \\ []) do
    path = Enum.at(pictures, at)
    {st, [{:list, dir}, {:load, ^path, 0}]} = UI.new(w: 800, h: 600, home: "/home/me", open: [path])
    st = st |> on({:listed, dir, {:ok, [], pictures}}) |> on({:loaded, path, {:ok, image(path, size)}}) |> on({:codes, path, 0, codes})
    {_, st} = UI.frame(st)
    st
  end

  # The middle of where `action` can be clicked.
  defp spot(st, action) do
    {_, st} = UI.frame(st)
    {x, y, w, h, _} = Enum.find(st.regions, &(elem(&1, 4) == action)) || flunk("nowhere to click #{inspect(action)}")
    {div(x * 2 + w, 2), div(y * 2 + h, 2)}
  end

  defp click(st, {x, y}) do
    {_, st} = UI.frame(st)
    {st, fx} = event(st, {:press, x, y})
    {st, more} = event(st, {:release, x, y})
    {st, fx ++ more}
  end

  defp ppm(path, {w, h}, pixels), do: File.write!(path, ["P6\n#{w} #{h}\n255\n", for(<<b, g, r, _ <- pixels>>, into: <<>>, do: <<r, g, b>>)])

  test "what's a picture: by its first bytes, whatever its name; SVG and PPM by their names too" do
    assert Photo.kind("x", <<0x89, "PNG\r\n", 0x1A, "\n">>) == "png"
    assert Photo.kind("a.png", <<0xFF, 0xD8, 0xFF, 0xE0>>) == "jpeg"
    assert Photo.kind("x", "GIF89a...") == "gif"
    assert Photo.kind("x", "RIFF....WEBPVP8 ") == "webp"
    assert Photo.kind("x", <<0::32, "ftypheic">>) == "heic"
    assert Photo.kind("x", <<0::32, "ftypavif">>) == "avif"
    assert Photo.kind("a.svg", ~s(<?xml version="1.0"?><svg width="1">)) == "svg"
    assert Photo.kind("a.ppm", "P6\n1 1\n255\n") == "pnm"
    # (nothing that ImageMagick would run: its own scripts, PostScript, a video)
    for {name, head} <- [{"a.png", "push graphic-context"}, {"a.jpg", "%!PS"}, {"a.mvg", "viewbox 0 0 1 1"}, {"a.png", ""}, {"movie", <<0::32, "ftypisom">>}, {"notes.svg", "hello"}, {"BMW", "BMW drivers"}], do: assert(Photo.kind(name, head) == nil)
  end

  test "a folder: its folders, then its pictures, numbers in order; not what's hidden or something else" do
    dir = tmp_dir("photolist")
    for f <- ~w(IMG_10.jpg IMG_9.JPG notes.txt .hidden.png b.heic), do: File.write!(Path.join(dir, f), "")
    for d <- ~w(Trip .cache album.png), do: File.mkdir_p!(Path.join(dir, d))
    assert {:ok, folders, pictures} = Photo.list(dir, "root")
    assert Enum.map(folders, &Path.basename/1) == ~w(album.png Trip)
    assert Enum.map(pictures, &Path.basename/1) == ~w(b.heic IMG_9.JPG IMG_10.jpg)
    assert {:error, "there's no such folder"} = Photo.list(Path.join(dir, "none"), "root")
  end

  test "what ImageMagick is asked for: the format by name, limits, upright; all of a moving picture's frames" do
    args = Photo.args("jpeg", [{4000, 3000, 0}], [])
    assert "jpeg:-[0]" in args and "-auto-orient" in args and "-limit" in args and List.last(args) == "BGRA:-"
    assert "jpeg:size=296x224" in Photo.args("jpeg", [{4000, 3000, 0}], thumb: {148, 112})
    gif = Photo.args("gif", List.duplicate({100, 100, 5}, 12), [])
    assert "gif:-[0-11]" in gif and "-coalesce" in gif
    assert "gif:-[0]" in Photo.args("gif", List.duplicate({100, 100, 5}, 12), thumb: {10, 10})
    # (an icon's biggest; a drawing drawn big; turned)
    assert "ico:-[1]" in Photo.args("ico", [{16, 16, 0}, {48, 48, 0}], [])
    assert "4800" in Photo.args("svg", [{24, 24, 0}], [])
    assert "270" in Photo.args("png", [{24, 24, 0}], turn: -1)
  end

  test "the part shown: pixel for pixel, smaller (the mean), bigger (squares)" do
    px = for y <- 0..3, x <- 0..3, into: <<>>, do: <<x * 10, y * 10, 100, 255>>
    assert Photo.view(px, {4, 4}, 1, {1, 2}, {2, 2}) == {<<10, 20, 100, 255, 20, 20, 100, 255>>, <<10, 30, 100, 255, 20, 30, 100, 255>>}
    assert Photo.view(px, {4, 4}, 0.5, {0, 0}, {2, 2}) == {<<5, 5, 100, 255, 25, 5, 100, 255>>, <<5, 25, 100, 255, 25, 25, 100, 255>>}
    rows = Photo.view(px, {4, 4}, 2.0, {0, 0}, {8, 8})
    assert tuple_size(rows) == 8 and elem(rows, 0) == elem(rows, 1)
    assert binary_part(elem(rows, 2), 0, 16) == <<0, 10, 100, 255, 0, 10, 100, 255, 10, 10, 100, 255, 10, 10, 100, 255>>
    big = Photo.view(:binary.copy(<<1, 2, 3, 255>>, 900 * 700), {900, 700}, 0.31, {0, 0}, {279, 217})
    assert tuple_size(big) == 217 and Enum.all?(Tuple.to_list(big), &(&1 == :binary.copy(<<1, 2, 3, 255>>, 279)))
  end

  test "what a code is for: links only to web addresses, and where they go; Wi-Fi; anything else is text" do
    assert %{kind: :link, url: @url, host: "trylepton.app", copy: @url} = Photo.describe(@url)
    assert %{kind: :link, url: "HTTP://EXAMPLE.COM/A", host: "example.com"} = Photo.describe("HTTP://EXAMPLE.COM/A\n")
    assert %{kind: :link, url: "https://www.example.com/menu"} = Photo.describe("www.example.com/menu")
    assert %{kind: :link, url: "https://a.example/x;y"} = Photo.describe("MEBKM:TITLE:A;URL:https\\://a.example/x\\;y;;")
    # (what it goes to, not what it's made to look like)
    assert %{kind: :link, host: "evil.example"} = Photo.describe("https://google.com@evil.example/login")
    assert %{kind: :link, host: "пример.example"} = Photo.describe("https://пример.example/")

    for t <- ["javascript:alert(1)", "file:///etc/passwd", "data:text/html,x", "hello there", "tel:+1555", "mailto:a@b.example", "https://", "https://a.example/ b", "https://a.example/\u202Efdp.exe", "--profile=/tmp/x.y", ""], do: assert(%{kind: :text, copy: ^t} = Photo.describe(t))

    assert %{kind: :wifi, network: "Cafe; Lepton", password: "a\\b:c", copy: "a\\b:c"} = Photo.describe("WIFI:T:WPA;S:Cafe\\; Lepton;P:a\\\\b:c;;")
    assert %{kind: :wifi, network: "Open", password: nil, copy: "Open"} = Photo.describe("WIFI:T:nopass;S:Open;P:;;")
    assert Photo.visible("a\tb\u202Ec\0") == "a b·c·"
  end

  test "pictures: the next and previous of the folder; only those given, when there are several" do
    pics = ~w(/p/a.png /p/b.png /p/c.png)
    st = open(pics, 1, {400, 300})
    assert st.screen == :picture and st.index == 1
    assert {st2, [{:load, "/p/c.png", 0}]} = event(st, {:key, "<right>", 0})
    # (one that comes late, of the picture left, isn't shown)
    assert on(st2, {:loaded, "/p/b.png", {:ok, image("/p/b.png", {9, 9})}}).image.w == 400
    st2 = on(st2, {:loaded, "/p/c.png", {:error, "it's damaged"}})
    assert st2.error == "it's damaged" and st2.image == nil
    assert {_, []} = event(st2, {:key, "<right>", 0})
    assert {_, [{:load, "/p/a.png", 0}]} = event(st2, {:key, "<home>", 0})
    assert {_, [{:load, "/p/b.png", 1}]} = event(st, {:key, "r", 0})
    # Esc: the folder, on this picture.
    assert {%{screen: :folder, sel: 1}, [{:list, "/p"}]} = event(st, {:key, "ESC", 0})

    {st, [{:load, "/q/z.png", 0}]} = UI.new(home: "/h", open: ["/q/z.png", "/p/a.png"])
    assert st.list == ["/q/z.png", "/p/a.png"]
    assert {_, [{:load, "/p/a.png", 0}]} = event(st, {:key, "SPC", 0})
  end

  test "a folder's screen: arrows and Return, into folders and up again, where you were" do
    {st, [{:list, "/h"}]} = UI.new(w: 800, h: 600, home: "/h")
    st = on(st, {:listed, "/h", {:ok, ["/h/a", "/h/b"], ["/h/1.png", "/h/2.png"]}})
    {st, [{:list, "/h/b"}]} = st |> key("<right>") |> event({:key, "RET", 0})
    assert UI.in_sight(st) == []
    st = on(st, {:listed, "/h/b", {:error, "you can't look into it"}})
    assert st.message =~ "can't look into it"
    {st, [{:list, "/h"}]} = event(st, {:key, "DEL", 0})
    st = on(st, {:listed, "/h", {:ok, ["/h/a", "/h/b"], ["/h/1.png", "/h/2.png"]}})
    assert st.sel == 1
    assert UI.in_sight(st) == ["/h/1.png", "/h/2.png"]
    assert {%{screen: :picture, index: 1}, [{:load, "/h/2.png", 0}]} = click(st, spot(st, {:open, 3}))
  end

  test "zoom: fits first (never bigger than it is); about the pointer; a drag moves it; arrows too" do
    st = open(["/p/a.png"], 0, {1600, 1128})
    assert_in_delta UI.scale(st), 0.5, 0.001
    assert %{from: {0, 0}, size: {800, 564}} = UI.wanted(st)
    assert UI.scale(open(["/p/a.png"], 0, {100, 50})) == 1.0

    st = key(st, "1")
    assert_in_delta UI.scale(st), 1.0, 0.001
    assert %{from: {400, 282}, size: {800, 564}} = UI.wanted(st)
    # Dragged to the left: further right in the picture; past the edge, it stops there.
    st = st |> on({:press, 400, 300}) |> on({:motion, 300, 300})
    assert %{from: {500, 282}} = UI.wanted(st)
    st = st |> on({:motion, -900, 300}) |> on({:release, -900, 300})
    assert %{from: {800, 282}} = UI.wanted(st)
    st = key(st, "<left>")
    assert %{from: {720, 282}} = UI.wanted(st)

    # The wheel: what's under the pointer stays there.
    st = on(open(["/p/a.png"], 0, {1600, 1128}), {:wheel, -1, 200, 36 + 141})
    s = UI.scale(st)
    assert s > 0.5
    %{from: {x, y}} = UI.wanted(st)
    assert_in_delta (x + 200) / s, 400, 2
    assert_in_delta (y + 141) / s, 282, 2
    # (out again: it fits, and no smaller)
    assert Enum.reduce(1..4, st, fn _, st -> on(st, {:wheel, 1, 200, 200}) end).zoom == :fit
  end

  test "a QR code's link: shown under the picture, opened by a click on it, its button, the code itself, or Return" do
    codes = [Photo.describe(@url) |> Map.put(:corners, [{100, 100}, {200, 100}, {200, 200}, {100, 200}])]
    st = open(["/p/a.png"], 0, {400, 300}, codes)
    # (there's less room for the picture)
    assert elem(UI.area(st), 3) < 600 - 36

    # The address itself, underlined; and the button.
    links = for {x, y, w, h, {:code, 0}} <- st.regions, do: {x, y, w, h}
    assert length(links) == 2

    for {x, y, w, h} <- links do
      assert {st, [{:url, @url}]} = click(st, {x + div(w, 2), y + div(h, 2)})
      assert st.message =~ "Opening trylepton.app"
    end

    # The code in the picture: pressed and let go of there (a drag isn't a click).
    {px, py} = UI.drawn_at(st)
    assert {_, [{:url, @url}]} = click(st, {px + 150, py + 150})
    assert {_, []} = click(st, {px + 300, py + 250})
    {dragged, []} = st |> on({:press, px + 150, py + 150}) |> on({:motion, px + 190, py + 150}) |> event({:release, px + 190, py + 150})
    assert dragged.drag == nil

    assert {_, [{:url, @url}]} = event(st, {:key, "RET", 0})
    assert {st2, [{:copy, @url}]} = event(st, {:key, "c", 0})
    assert st2.message == "The address is copied."
    # Nothing opens by itself, nor while there's no code.
    assert {_, []} = event(open(["/p/a.png"], 0, {400, 300}), {:key, "RET", 0})
  end

  test "several codes: each told, Tab goes through them; text and Wi-Fi are copied, not opened" do
    at = fn i -> for({x, y} <- [{0, 0}, {50, 0}, {50, 50}, {0, 50}], do: {x + i * 70, y}) end
    texts = [@url, "WIFI:T:WPA;S:Net;P:secret;;", "just words", "https://four.example/" <> String.duplicate("a", 900)]
    codes = for {t, i} <- Enum.with_index(texts), do: t |> Photo.describe() |> Map.put(:corners, at.(i))
    st = open(["/p/a.png"], 0, {400, 300}, codes)
    {x, y} = spot(st, {:copy, 1})
    assert {_, [{:copy, "secret"}]} = click(st, {x, y})
    assert {_, [{:copy, "just words"}]} = st |> key("TAB") |> key("TAB") |> event({:key, "RET", 0})
    fourth = st |> key("TAB") |> key("TAB") |> key("TAB")
    url = List.last(texts)
    assert {_, [{:url, ^url}]} = event(fourth, {:key, "RET", 0})
    assert key(fourth, "TAB").code == 0
    {rows, _} = UI.frame(fourth)
    assert IO.iodata_length(rows) == 800 * 600 * 4

    # A long one in lines, with how much more there is.
    assert UI.lines("abcdef", 24) == ["abc", "def"]
    assert [a, b, c, more] = UI.lines(String.duplicate("x", 500), 80)
    assert a <> b <> c == String.duplicate("x", 30) and more =~ "470 more"
  end

  test "the command: usage, a file that isn't there, and without the desktop" do
    dir = tmp_dir("photocmd")
    File.write!(Path.join(dir, "a.png"), "x")

    for {line, status, said} <- [{"photo --big", 2, "usage: photo"}, {"photo nope.png", 1, "nope.png: no such file"}, {"photo a.png .", 2, "usage: photo"}] do
      {:ok, err} = StringIO.open("")
      assert {_, ^status} = sh(line, cwd: dir, stderr: err)
      assert elem(StringIO.contents(err), 1) =~ said
    end
  end

  test "with ImageMagick: pictures decoded, upright; one that moves; a damaged one" do
    if Photo.installed?() do
      dir = tmp_dir("photoload")
      p = &Path.join(dir, &1)
      ppm(p.("a.ppm"), {3, 2}, <<1, 2, 3, 255, 4, 5, 6, 255, 7, 8, 9, 255, 10, 11, 12, 255, 13, 14, 15, 255, 16, 17, 18, 255>>)
      assert {:ok, %{w: 3, h: 2, ow: 3, oh: 2, frames: {px}}} = Photo.load(p.("a.ppm"), user: "root")
      assert binary_part(px, 0, 8) == <<1, 2, 3, 255, 4, 5, 6, 255>>
      # (turned to the right: the first is now at the top right)
      assert {:ok, %{w: 2, h: 3, frames: {px}}} = Photo.load(p.("a.ppm"), user: "root", turn: 1)
      assert binary_part(px, 4, 4) == <<1, 2, 3, 255>>
      # A name a shell, or ImageMagick, would make something else of.
      odd = p.("x [0] 'y' $(z) %d.png")
      File.cp!(p.("a.ppm"), odd <> ".ppm")
      assert {:ok, %{w: 3}} = Photo.load(odd <> ".ppm", user: "root")
      File.write!(p.("logo.svg"), ~s(<svg xmlns="http://www.w3.org/2000/svg" width="24" height="12"><rect width="24" height="12" fill="#f00"/></svg>))
      assert {:ok, %{w: 1600, h: 800, frames: {<<0, 0, 255, 255, _::binary>>}}} = Photo.load(p.("logo.svg"), user: "root")
      # Two frames, red and green, a quarter of a second each.
      frame = fn i -> <<0x21, 0xF9, 4, 0, 25::little-16, 0, 0, 0x2C, 0::32, 1::little-16, 1::little-16, 0, 2, 2, if(i == 0, do: 0x44, else: 0x4C), 1, 0>> end
      File.write!(p.("moving.gif"), ["GIF89a", <<1::little-16, 1::little-16, 0x80, 0, 0, 255, 0, 0, 0, 255, 0>>, frame.(0), frame.(1), 0x3B])
      assert {:ok, %{frames: {<<0, 0, 255, 255>>, <<0, 255, 0, 255>>}, delays: {250, 250}}} = Photo.load(p.("moving.gif"), user: "root")
      assert {:ok, %{w: 1, frames: {_}}} = Photo.load(p.("moving.gif"), user: "root", thumb: {100, 100})

      File.write!(p.("broken.png"), <<0x89, "PNG\r\n", 0x1A, "\n", 1, 2, 3>>)
      assert {:error, "it's damaged" <> _} = Photo.load(p.("broken.png"), user: "root")
    end

    assert {:error, "it's no longer there"} = Photo.load("/nowhere/a.png", user: "root")
    assert {:error, "it isn't a picture" <> _} = Photo.load(__ENV__.file |> File.exists?() |> then(fn _ -> t = Path.join(tmp_dir("photono"), "a.png"); File.write!(t, "words"); t end), user: "root")
  end

  test "the window: a folder's pictures, one opened with its QR code read, and copied (with ImageMagick)" do
    alias Lepton.Photon
    dir = "/tmp/lpp-#{System.unique_integer([:positive])}"
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf(dir) end)
    out = Photon.Output.file(Path.join(dir, "fb"), 900, 700)
    {:ok, ph} = Photon.start(output: out, socket: Path.join(dir, "wayland-0"), wm: "classic")
    on_exit(fn -> if Process.alive?(ph), do: Photon.stop(ph) end)
    home = tmp_dir("photowin")
    File.mkdir_p!(Path.join(home, "Pictures"))
    path = Path.join(home, "Pictures/code.ppm")
    ppm(path, {600, 500}, TestQR.picture(TestQR.code(@url), {600, 500}, [{150, 80}, {430, 110}, {420, 400}, {130, 380}], noise: 8))

    env = %{"XDG_RUNTIME_DIR" => dir, "WAYLAND_DISPLAY" => "wayland-0", "HOME" => home}
    {:ok, win} = Photo.Window.start(env: env, user: "root", size: {800, 600})
    ui = fn -> Photo.Window.ui(win) end
    assert eventually(fn -> match?([%{app_id: "lepton.photo", title: "Photo"}], Photon.info(ph).windows) end)
    assert eventually(fn -> ui.().pictures == [path] end)

    press = fn code -> for(down <- [true, false], do: Photon.input(ph, {:key, code, down})) end
    press.(28)
    assert eventually(fn -> match?([%{title: "code.ppm - Photo"}], Photon.info(ph).windows) end)

    if Photo.installed?() do
      assert eventually(fn -> match?([%{kind: :link, url: @url}], ui.().codes) end)
      # (drawn again for the room left above the link)
      assert eventually(fn -> ui.().view && ui.().view.key == UI.wanted(ui.()).key end)
      press.(46)
      assert eventually(fn -> ui.().message == "The address is copied." end)
      if Process.whereis(Lepton.Clipboard), do: assert(Lepton.Clipboard.get() == @url)
    else
      assert eventually(fn -> (ui.().error || "") =~ "ImageMagick isn't installed" end)
    end

    GenServer.stop(win)
  end

  defp eventually(fun, tries \\ 100) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(100); eventually(fun, tries - 1)
    end
  end
end
