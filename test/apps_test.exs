defmodule Lepton.AppsTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.{Alpine, Apps}

  @index """
  C:Q1abc=
  P:firefox
  V:160.0-r0
  S:1000
  I:5000
  D:so:libgtk-3.so.0 so:libc.musl-aarch64.so.1 mesa-egl !firefox-esr

  P:gtk+3.0
  V:3.24.49-r0
  S:200
  I:900
  D:so:libc.musl-aarch64.so.1 cmd:glib-compile-schemas
  p:so:libgtk-3.so.0=0 so:libgdk-3.so.0=0

  P:musl
  V:1.2.5-r10
  S:10
  I:20
  p:so:libc.musl-aarch64.so.1=1

  P:glib
  V:2.84.4-r0
  S:300
  I:800
  D:so:libc.musl-aarch64.so.1
  p:cmd:glib-compile-schemas=2.84.4-r0

  P:mesa-egl
  V:25.1.9-r0
  S:9000
  I:90000
  D:llvm22-libs
  """

  defp index do
    pkgs = Alpine.parse_index(@index, "main")
    Enum.reduce(pkgs, %{packages: %{}, provides: %{}}, fn p, acc ->
      %{acc | packages: Map.put(acc.packages, p.name, p), provides: Enum.reduce(p.provides, acc.provides, &Map.put(&2, &1, p.name))}
    end)
  end

  test "the package index: fields, provides, dependencies, exclusions" do
    [ff | _] = Alpine.parse_index(@index, "community")
    assert %Alpine.Pkg{name: "firefox", version: "160.0-r0", repo: "community", size: 1000, installed_size: 5000} = ff
    assert "mesa-egl" in ff.deps

    assert {:ok, pkgs} = Alpine.resolve(index(), ["firefox"], ~r/^mesa.*$/)
    assert Enum.map(pkgs, & &1.name) |> Enum.sort() == ["firefox", "glib", "gtk+3.0", "musl"]
    # Without the exclusion, mesa-egl's missing dependency is reported.
    assert {:error, {:unresolved, "llvm22-libs"}} = Alpine.resolve(index(), ["firefox"])
  end

  test "unpacking packages: gzip members back to back, PAX names, links, metadata left out" do
    src = tmp_dir("apksrc")
    long = String.duplicate("d", 120)
    File.mkdir_p!(Path.join([src, "usr/lib", long]))
    File.write!(Path.join([src, "usr/lib", long, "libx.so.1"]), "ELF!")
    File.write!(Path.join(src, ".PKGINFO"), "pkgname = x\n")
    File.mkdir_p!(Path.join(src, "usr/bin"))
    File.write!(Path.join(src, "usr/bin/tool"), "#!/bin/sh\n")
    File.chmod!(Path.join(src, "usr/bin/tool"), 0o755)
    File.ln_s!("libx.so.1", Path.join([src, "usr/lib", long, "libx.so"]))

    tar = fn name, files ->
      path = Path.join(tmp_dir("tar"), name)
      File.cd!(src, fn -> :ok = :erl_tar.create(String.to_charlist(path), Enum.map(files, &String.to_charlist/1), [:compressed]) end)
      File.read!(path)
    end

    # An apk is a signature archive, a metadata archive and the files, each gzipped.
    apk = Path.join(tmp_dir("apk"), "x.apk")
    File.write!(apk, tar.("ctl.tgz", [".PKGINFO"]) <> tar.("data.tgz", ["usr"]))
    dest = tmp_dir("apkdest")
    assert :ok = Alpine.extract(apk, dest)
    assert File.read!(Path.join([dest, "usr/lib", long, "libx.so.1"])) == "ELF!"
    assert {:ok, "libx.so.1"} = File.read_link(Path.join([dest, "usr/lib", long, "libx.so"]))
    assert Bitwise.band(File.stat!(Path.join(dest, "usr/bin/tool")).mode, 0o777) == 0o755
    refute File.exists?(Path.join(dest, ".PKGINFO"))
  end

  test "apps: the environment Firefox runs in" do
    env = Apps.env("/apps/firefox", %{"WAYLAND_DISPLAY" => "wayland-0", "HOME" => "/home/alice"})
    assert env["LD_LIBRARY_PATH"] == "/apps/firefox/usr/lib/firefox:/apps/firefox/usr/lib:/apps/firefox/lib:/apps/firefox/usr/lib/pulseaudio"
    assert env["MOZ_ENABLE_WAYLAND"] == "1" and env["GDK_BACKEND"] == "wayland"
    assert env["WAYLAND_DISPLAY"] == "wayland-0" and env["HOME"] == "/home/alice"
    assert env["FONTCONFIG_FILE"] == "/apps/firefox/etc/fonts/lepton.conf"
    # The system's certificate authorities (yt-dlp's Python trusted none
    # without), unless the environment names others.
    if File.exists?("/etc/ssl/certs/ca-certificates.crt") do
      assert env["SSL_CERT_FILE"] == "/etc/ssl/certs/ca-certificates.crt"
    end

    assert Apps.env("/apps/x", %{"SSL_CERT_FILE" => "/mine.pem"})["SSL_CERT_FILE"] == "/mine.pem"
    refute Map.has_key?(env, "QT_PLUGIN_PATH")
  end

  # Wireshark: libproxy's backend in a folder of its own; Qt's plugins in
  # the app's folder, Wayland, and Photon's title bar rather than Qt's.
  test "apps: babl's, GEGL's and GIMP's folders, where the app has them" do
    prefix = tmp_dir("gimpenv")
    for d <- ~w(usr/lib/babl-0.1 usr/lib/gegl-0.4 usr/lib/gimp/3.0 usr/share/gimp/3.0 etc/gimp/3.0 usr/lib/girepository-1.0), do: File.mkdir_p!(Path.join(prefix, d))
    env = Apps.env(prefix, %{})
    assert env["BABL_PATH"] == Path.join(prefix, "usr/lib/babl-0.1")
    assert env["GEGL_PATH"] == Path.join(prefix, "usr/lib/gegl-0.4")
    assert env["GIMP3_PLUGINDIR"] == Path.join(prefix, "usr/lib/gimp/3.0")
    assert env["GIMP3_DATADIR"] == Path.join(prefix, "usr/share/gimp/3.0")
    assert env["GIMP3_SYSCONFDIR"] == Path.join(prefix, "etc/gimp/3.0")
    assert env["GI_TYPELIB_PATH"] == Path.join(prefix, "usr/lib/girepository-1.0")
    # (no locale folder: not set)
    refute Map.has_key?(env, "GIMP3_LOCALEDIR")
    refute Map.has_key?(Apps.env("/apps/firefox", %{}), "BABL_PATH")
  end

  test "downloads: a package cut short is caught (it would unpack nothing, without an error)" do
    dir = tmp_dir("dlcheck")
    path = Path.join(dir, "p.apk")
    File.write!(path, :binary.copy("x", 1000))
    assert Alpine.complete(path, 1000) == :ok
    assert Alpine.complete(path, 4000) == {:error, {:short, 1000, 4000}}
    # (an index without sizes: nothing to check)
    assert Alpine.complete(path, 0) == :ok
    assert {:error, :enoent} = Alpine.complete(Path.join(dir, "none"), 10)

    # Why: an apk whose files' part never came unpacks to nothing, and says :ok.
    src = tmp_dir("dlsrc")
    File.write!(Path.join(src, ".PKGINFO"), "pkgname = x\n")
    tgz = Path.join(dir, "ctl.tgz")
    File.cd!(src, fn -> :ok = :erl_tar.create(String.to_charlist(tgz), [~c".PKGINFO"], [:compressed]) end)
    File.write!(path, File.read!(tgz))
    dest = tmp_dir("dldest")
    assert :ok = Alpine.extract(path, dest)
    assert File.ls!(dest) == []
  end

  test "apps: libraries in folders of their own, and Qt's environment" do
    app = tmp_dir("qtapp")
    for d <- ["usr/lib/libproxy", "usr/lib/qt6/plugins/platforms"], do: File.mkdir_p!(Path.join(app, d))
    File.write!(Path.join(app, "usr/lib/libproxy/libpxbackend-1.0.so"), "")
    File.write!(Path.join(app, "usr/lib/qt6/plugins/platforms/libqwayland.so"), "")
    env = Apps.env(app, %{"WAYLAND_DISPLAY" => "wayland-0"})
    assert String.ends_with?(env["LD_LIBRARY_PATH"], ":#{app}/usr/lib/pulseaudio:#{app}/usr/lib/libproxy")
    assert env["QT_PLUGIN_PATH"] == Path.join(app, "usr/lib/qt6/plugins")
    assert env["QT_QPA_PLATFORM"] == "wayland" and env["QT_WAYLAND_DISABLE_WINDOWDECORATION"] == "1"
    # (not on a console, and not over the user's choice)
    refute Map.has_key?(Apps.env(app, %{}), "QT_QPA_PLATFORM")
    assert Apps.env(app, %{"WAYLAND_DISPLAY" => "w", "QT_QPA_PLATFORM" => "offscreen"})["QT_QPA_PLATFORM"] == "offscreen"
  end

  # Sharing the screen in calls: Firefox reads it from PipeWire, whose
  # plugins are in its folder; libwebrtc tries PipeWire only on Wayland.
  test "apps: Firefox comes with PipeWire, and finds its plugins" do
    firefox = Apps.get("firefox")
    for p <- ~w(pipewire pipewire-tools gstreamer-tools gst-plugins-base gst-plugin-pipewire), do: assert(p in firefox.packages)
    # (no session manager, camera library or Lua: Lepton links the stream)
    for p <- ~w(wireplumber wireplumber-libs libcamera lua5.4-libs mesa-gl), do: assert(Regex.match?(firefox.exclude, p))
    refute Regex.match?(firefox.exclude, "pipewire-libs")

    app = tmp_dir("pwapp")
    refute Map.has_key?(Apps.env(app, %{}), "SPA_PLUGIN_DIR")
    File.mkdir_p!(Path.join(app, "usr/lib/spa-0.2"))
    env = Apps.env(app, %{})
    assert env["SPA_PLUGIN_DIR"] == Path.join(app, "usr/lib/spa-0.2")
    assert env["PIPEWIRE_MODULE_DIR"] == Path.join(app, "usr/lib/pipewire-0.3")
    assert env["PIPEWIRE_CONFIG_DIR"] == Path.join(app, "usr/share/pipewire")
    assert env["XDG_SESSION_TYPE"] == "wayland"
  end

  # Alpine's OpenSSL looks for its certificates in /etc/ssl/cert.pem.
  @tag :native
  test "the image: /etc/ssl/cert.pem is the system's certificate bundle" do
    assert File.read!("/etc/ssl/cert.pem") == File.read!("/etc/ssl/certs/ca-certificates.crt")
  end

  test "Firefox's session bus: started with it, shared by later starts (new tabs), none without dbus-daemon" do
    System.put_env("LEPTON_STATE_DIR", tmp_dir("busstate"))
    on_exit(fn -> System.delete_env("LEPTON_STATE_DIR") end)
    # Unix socket paths are short: the runtime directory in /tmp.
    run = "/tmp/lpb-#{System.unique_integer([:positive])}"
    File.mkdir_p!(run)
    on_exit(fn -> File.rm_rf(run) end)
    user = %Lepton.Users{name: "alice", uid: 1000, gid: 1000}
    env = %{"XDG_RUNTIME_DIR" => run}

    assert Apps.get("firefox")[:bus] and "dbus" in Apps.get("firefox").packages
    # Installed before dbus came with it (and no Bluetooth): no bus.
    assert Apps.session_bus("firefox", user, env) == nil

    exe = Path.join(Apps.dir("firefox"), "usr/bin/dbus-daemon")
    File.mkdir_p!(Path.dirname(exe))
    File.write!(exe, "")
    assert %{path: path, start: true, exe: ^exe, env: %{"LD_LIBRARY_PATH" => _}} = Apps.session_bus("firefox", user, env)
    assert path == Path.join(run, "bus")

    # One listening: later starts use it.
    {:ok, sock} = :socket.open(:local, :stream, :default)
    :ok = :socket.bind(sock, %{family: :local, path: path})
    :ok = :socket.listen(sock)
    assert Apps.bus_listening?(path)
    assert %{path: ^path, start: false} = Apps.session_bus("firefox", user, env)
    :socket.close(sock)
    refute Apps.bus_listening?(path)
  end

  @extras ~w(gcompat xz libudev-zero pipewire pipewire-tools gstreamer-tools gst-plugins-base gst-plugin-pipewire pulseaudio pulseaudio-alsa pulseaudio-utils)

  defp app_index(firefox_version) do
    text = """
    P:firefox
    V:#{firefox_version}
    S:100
    I:200

    P:font-dejavu
    V:2.37-r6
    S:10
    I:20

    P:icu-data-en
    V:78.1-r0
    S:10
    I:20

    P:dbus
    V:1.16.2-r0
    S:10
    I:20

    """

    fonts = Enum.map_join(Apps.asian_fonts() ++ @extras, "\n", &"P:#{&1}\nV:1-r0\nS:10\nI:20\n")
    pkgs = Alpine.parse_index(text <> fonts, "community")
    %{packages: Map.new(pkgs, &{&1.name, &1}), provides: %{}}
  end

  # The Asian fonts, gcompat and xz (for Widevine), libudev-zero (security
  # keys), PipeWire and GStreamer (sharing the screen), PulseAudio (sound).
  defp fonts, do: Enum.map(Apps.asian_fonts() ++ @extras, &{&1, "1-r0"})

  defp record(dir, versions) do
    File.mkdir_p!(dir)
    File.write!(Path.join(dir, ".lepton-app"), Base.encode64(:erlang.term_to_binary(%{packages: versions, size: 1, branch: Lepton.Alpine.branch()})))
  end

  test "fonts: the app's own, with Droid's CJK fallbacks left to Noto CJK" do
    prefix = tmp_dir("fontsconf")
    assert :ok = Apps.fonts_conf(prefix)
    conf = File.read!(Path.join(prefix, "etc/fonts/lepton.conf"))
    assert conf =~ "<dir>#{prefix}/usr/share/fonts</dir>"
    assert conf =~ "<glob>*/DroidSansFallback*</glob>"
    # Pashto pages: a font with all its letters
    assert conf =~ ~r"<string>ps</string></test>\s*<edit name=.family. mode=.prepend. binding=.strong.><string>Droid Arabic Naskh<"
  end

  test "apps' libraries go on musl's search path, after the system's, once" do
    file = Path.join(tmp_dir("muslpath"), "ld-musl-aarch64.path")
    File.write!(file, "/usr/lib/musl\n")
    # (an app of its own: the machine's Firefox may have PulseAudio, or not)
    ff = tmp_dir("muslpathapp")
    Apps.musl_path(ff, file)
    Apps.musl_path(ff, file)
    assert File.read!(file) == "/usr/lib/musl\n#{ff}/usr/lib\n#{ff}/lib\n"
    # With PulseAudio: its own folder too (libpulse's common part), once
    File.mkdir_p!(Path.join(ff, "usr/lib/pulseaudio"))
    Apps.musl_path(ff, file)
    Apps.musl_path(ff, file)
    assert File.read!(file) == "/usr/lib/musl\n#{ff}/usr/lib\n#{ff}/lib\n#{ff}/usr/lib/pulseaudio\n"
  end

  test "Firefox's policies: Photon's title bar, and no OpenH264 (a glibc build), tabs unloaded when memory is short" do
    prefix = tmp_dir("policies")
    assert Apps.firefox_policies(prefix) == :ok
    refute File.exists?(Path.join(prefix, "usr/lib/firefox/distribution/policies.json"))
    File.mkdir_p!(Path.join(prefix, "usr/lib/firefox/distribution"))
    assert Apps.firefox_policies(prefix) == :ok
    prefs = JSON.decode!(File.read!(Path.join(prefix, "usr/lib/firefox/distribution/policies.json")))["policies"]["Preferences"]
    assert prefs["media.gmp-gmpopenh264.enabled"] == %{"Value" => false, "Status" => "locked"}
    assert prefs["media.gmp-gmpopenh264.autoupdate"]["Value"] == false
    # A microphone opened with ALSA's "10000 channels" was silence in calls.
    assert prefs["media.getusermedia.audio.max_channels"]["Value"] == 2
    assert prefs["browser.tabs.inTitlebar"]["Value"] == 0
    assert prefs["browser.tabs.unloadOnLowMemory"]["Value"] == true
    # No Speech Dispatcher: no "speech synthesis ... library is missing" bar.
    assert prefs["media.webspeech.synth.enabled"] == %{"Value" => false, "Status" => "locked"}
    # The last session's windows and tabs come back (a setting you can change).
    assert prefs["browser.startup.page"] == %{"Value" => 3, "Status" => "default"}
    assert prefs["browser.sessionstore.resume_from_crash"]["Value"] == true
    # Power-off ends Firefox like a crash: restore anyway, without asking.
    assert prefs["browser.sessionstore.max_resumed_crashes"]["Value"] == -1
    assert prefs["browser.sessionstore.interval"]["Value"] == 5000
  end

  test "power-off stops Firefox's main program, not its helpers" do
    # Firefox (1146, started by Lepton's 742), its helpers and theirs.
    assert Apps.main_programs(%{1146 => 742, 1225 => 1146, 1237 => 1146, 1242 => 1237}) == [1146]
    assert Apps.main_programs(%{}) == []
    # Nothing open: nothing to wait for.
    if Apps.processes("firefox", :any) == [], do: assert(Apps.quit_all(1000) == 0)
  end

  test "updates: checks every 10 days, stages a newer build, applies it (or rolls back)" do
    System.put_env("LEPTON_STATE_DIR", tmp_dir("updstate"))
    on_exit(fn -> System.delete_env("LEPTON_STATE_DIR") end)
    installed = [{"firefox", "160.0-r0"}, {"font-dejavu", "2.37-r6"}, {"icu-data-en", "78.1-r0"}, {"dbus", "1.16.2-r0"}]
    record(Apps.dir("firefox"), installed ++ fonts())
    File.write!(Path.join(Apps.dir("firefox"), "old"), "")

    assert Apps.changes(installed, [{"firefox", "161.0-r0"}, {"font-dejavu", "2.37-r6"}, {"nss", "3.1"}]) ==
             [{"dbus", "1.16.2-r0", nil}, {"firefox", "160.0-r0", "161.0-r0"}, {"icu-data-en", "78.1-r0", nil}, {"nss", nil, "3.1"}]

    # Never checked: due. Checking with the same versions: up to date, and not due for 10 days.
    # Installed from another definition of the app (packages Lepton has added since): checked now;
    # the same packages after all: recorded, and not again.
    assert Apps.check_due?("firefox") and Apps.redefined?("firefox")
    # Fonts for Chinese, Japanese, Korean, Thai, Hindi and the other Asian scripts.
    assert ["font-noto-cjk", "font-droid-nonlatin"] -- Apps.get("firefox").packages == []
    now = System.os_time(:second)
    assert {:ok, :current} = Apps.stage("firefox", fn _ -> :ok end, index: app_index("160.0-r0"))
    refute Apps.redefined?("firefox")
    # Installed from an earlier Alpine release (Lepton has moved on since): checked now too.
    rec_file = Path.join(Apps.dir("firefox"), ".lepton-app")
    current = File.read!(rec_file)
    File.write!(rec_file, Base.encode64(:erlang.term_to_binary(Map.put(Apps.info("firefox"), :branch, "v3.0"))))
    assert Apps.redefined?("firefox")
    File.write!(rec_file, current)
    refute Apps.check_due?("firefox", now + 9 * 86_400)
    assert Apps.check_due?("firefox", now + 10 * 86_400 + 60)

    # A newer build, already downloaded (staged): stage reports it without downloading again.
    record(Apps.staged_dir("firefox"), [{"firefox", "161.0-r0"}, {"font-dejavu", "2.37-r6"}, {"icu-data-en", "78.1-r0"}, {"dbus", "1.16.2-r0"}] ++ fonts())
    File.write!(Path.join(Apps.staged_dir("firefox"), "new"), "")
    assert {:ok, {:staged, [{"firefox", "160.0-r0", "161.0-r0"}]}} = Apps.stage("firefox", fn _ -> :ok end, index: app_index("161.0-r0"))
    assert Apps.staged?("firefox")

    # A folder it may not change (an account but root): an error, the app as it was, the
    # update still staged (`magick` crashed when one was waiting). (Root may change it anyway.)
    parent = Path.dirname(Apps.dir("firefox"))
    File.chmod!(parent, 0o555)

    try do
      unless File.touch(Path.join(parent, "probe")) == :ok do
        assert {:error, :eacces} = Apps.apply_staged("firefox", fn _, _ -> flunk("no setup") end)
        assert Apps.version("firefox") == "160.0-r0" and Apps.staged?("firefox")
      end
    after
      File.chmod!(parent, 0o755)
      File.rm(Path.join(parent, "probe"))
    end

    # Setup failing puts the old version back; succeeding swaps the new one in.
    assert {:error, "boom"} = Apps.apply_staged("firefox", fn _, _ -> {:error, "boom"} end)
    assert Apps.version("firefox") == "160.0-r0" and File.exists?(Path.join(Apps.dir("firefox"), "old"))
    record(Apps.staged_dir("firefox"), [{"firefox", "161.0-r0"}, {"font-dejavu", "2.37-r6"}, {"icu-data-en", "78.1-r0"}, {"dbus", "1.16.2-r0"}] ++ fonts())
    assert :ok = Apps.apply_staged("firefox", fn _, prefix -> if File.exists?(Path.join(prefix, ".lepton-app")), do: :ok end)
    assert Apps.version("firefox") == "161.0-r0"
    refute Apps.staged?("firefox") or File.exists?(Path.join(Apps.dir("firefox"), "old"))
    assert :none = Apps.apply_staged("firefox")
  end

  test "app and firefox: listing, and installing needs root" do
    state = tmp_dir("appstate")
    System.put_env("LEPTON_STATE_DIR", state)
    on_exit(fn -> System.delete_env("LEPTON_STATE_DIR") end)
    {:ok, _} = Lepton.Users.create("alice", "wonderland", home_root: tmp_dir("h"))

    assert {out, 0} = sh("app")
    assert out =~ ~r/^firefox\s+the Firefox web browser\s+not installed$/m
    {:ok, err} = StringIO.open("")
    assert {"", 1} = sh("app install firefox", user: "alice", stderr: err)
    assert StringIO.flush(err) =~ "permission denied"
    {:ok, err} = StringIO.open("")
    assert {"", 1} = sh("firefox", user: "alice", stderr: err)
    assert StringIO.flush(err) =~ "sudo app install firefox"
    {:ok, err} = StringIO.open("")
    assert {"", 1} = sh("app update", user: "alice", stderr: err)
    assert StringIO.flush(err) =~ "permission denied"
    {:ok, err} = StringIO.open("")
    assert {"", 1} = sh("app reinstall firefox", user: "alice", stderr: err)
    assert StringIO.flush(err) =~ "permission denied"
    {:ok, err} = StringIO.open("")
    assert {"", 1} = sh("app reinstall nothing", stderr: err)
    assert StringIO.flush(err) =~ "no app called nothing"
    assert {"", 2} = sh("app frobnicate")
  end

  describe "any Alpine package as an app" do
    @search_index """
    P:jq
    V:1.8.2-r0
    S:200000
    I:900000
    T:A lightweight and flexible command-line JSON processor
    U:https://jqlang.github.io/jq/
    L:MIT
    D:so:libonig.so.5
    p:cmd:jq=1.8.2-r0

    P:jq-doc
    V:1.8.2-r0
    S:10
    I:20
    T:A lightweight and flexible command-line JSON processor (documentation)

    P:py3-pyld
    V:3.0.0-r0
    S:10
    I:20
    T:JSON-LD processor written in Python

    P:gojq
    V:0.12-r0
    S:10
    I:20
    T:Pure Go implementation of jq
    p:cmd:gojq=0.12-r0
    """

    test "the index's descriptions, URLs, licenses; search (name first, subpackages left out); commands" do
      [jq | _] = Alpine.parse_index(@search_index, "main")
      assert %{description: "A lightweight and flexible command-line JSON processor", url: "https://jqlang.github.io/jq/", license: "MIT"} = jq
      idx = %{packages: Map.new(Alpine.parse_index(@search_index, "main"), &{&1.name, &1}), provides: %{}}
      assert Alpine.search(idx, ["jq"]) |> Enum.map(& &1.name) == ["jq", "gojq"]
      assert Alpine.search(idx, ["JSON", "processor"]) |> Enum.map(& &1.name) == ["jq", "py3-pyld"]
      assert Alpine.search(idx, ["json"], all: true) |> Enum.map(& &1.name) |> Enum.sort() == ["jq", "jq-doc", "py3-pyld"]
      assert Alpine.search(idx, ["nothing-like-this"]) == []
      assert Alpine.commands(jq) == ["jq"]
      assert Alpine.subpackage?("htop-doc") and Alpine.subpackage?("git-bash-completion") and not Alpine.subpackage?("docker")
    end

    # yt-dlp is a package with no files: its program, and the index's
    # cmd: entries, are yt-dlp-core's, built from the same source.
    test "a package's commands include those of the packages built from the same source" do
      index = """
      P:yt-dlp
      V:2026.11.23-r0
      o:yt-dlp
      D:python3 yt-dlp-core=2026.11.23-r0

      P:yt-dlp-core
      V:2026.11.23-r0
      o:yt-dlp
      D:python3
      p:cmd:youtube-dl=2026.11.23-r0 cmd:yt-dlp=2026.11.23-r0

      P:python3
      V:3.14.10-r0
      o:python3
      p:cmd:python3=3.14.10-r0
      """

      pkgs = Alpine.parse_index(index, "community")
      idx = %{packages: Map.new(pkgs, &{&1.name, &1}), provides: %{}}
      # (not python3's: a dependency's commands stay its own)
      assert Lepton.Apps.Packages.commands_of(idx, idx.packages["yt-dlp"]) == ["youtube-dl", "yt-dlp"]
      assert Lepton.Apps.Packages.commands_of(idx, idx.packages["python3"]) == ["python3"]
      # (install says, before it starts, that not everything works)
      assert Lepton.Apps.Packages.caution() =~ "graphical (GUI) apps"
    end

    # nmap's scripting engine and Wireshark's tshark are packages of their
    # own; a Qt or GTK program brings no fonts.
    test "companions (nmap's scripts, Wireshark's tshark) and fonts for graphical programs come along" do
      index = """
      P:wireshark
      V:4.6.9-r0
      o:wireshark
      D:qt6-qtbase
      p:cmd:wireshark=4.6.9-r0

      P:tshark
      V:4.6.9-r0
      o:wireshark
      p:cmd:tshark=4.6.9-r0

      P:qt6-qtbase
      V:6.11.1-r0
      o:qt6-qtbase

      P:nmap
      V:7.99-r0
      o:nmap
      p:cmd:nmap=7.99-r0

      P:nmap-nselibs
      V:7.99-r0
      o:nmap

      P:nmap-scripts
      V:7.99-r0
      o:nmap
      D:nmap-nselibs
      """

      state = tmp_dir("pkgcompanions")
      prev = System.get_env("LEPTON_STATE_DIR")
      System.put_env("LEPTON_STATE_DIR", state)

      try do
        idx = %{packages: Map.new(Alpine.parse_index(index, "community"), &{&1.name, &1}), provides: %{}}
        assert Lepton.Apps.Packages.commands_of(idx, idx.packages["wireshark"]) == ["tshark", "wireshark"]
        assert Lepton.Apps.Packages.add_docs("wireshark", idx) == false
        defs = Path.join(state, "apps/.packages")
        File.mkdir_p!(defs)

        for name <- ~w(wireshark nmap) do
          File.write!(Path.join(defs, name), :erlang.term_to_binary(%{description: name, commands: [name], url: nil}))
          # (made from the index, as install does)
          assert Lepton.Apps.Packages.add_docs(name, idx)
        end

        ws = Lepton.Apps.Packages.definition("wireshark")
        assert ws.gui and ws.packages == ["wireshark", "tshark", "font-dejavu"]
        nmap = Lepton.Apps.Packages.definition("nmap")
        assert not nmap.gui and nmap.packages == ["nmap", "nmap-nselibs", "nmap-scripts"]

        # One installed before this was looked at: its libraries tell.
        File.write!(Path.join(defs, "old"), :erlang.term_to_binary(%{description: "old", commands: ["old"], url: nil, docs: []}))
        refute Lepton.Apps.Packages.definition("old").gui
        File.mkdir_p!(Path.join(state, "apps/old/usr/lib"))
        File.write!(Path.join(state, "apps/old/usr/lib/libQt6Gui.so.6"), "")
        assert Lepton.Apps.Packages.definition("old").packages == ["old", "font-dejavu"]
      after
        if prev, do: System.put_env("LEPTON_STATE_DIR", prev), else: System.delete_env("LEPTON_STATE_DIR")
      end
    end

    test "a GTK program (GIMP): gdk-pixbuf and librsvg from 3.23, GTK's setup, and a window the desktop opens" do
      index = """
      P:gimp
      V:3.2.4-r2
      o:gimp
      D:gtk+3.0
      p:cmd:gimp=3.2.4-r2

      P:gtk+3.0
      V:3.24.52-r0
      o:gtk+3.0

      P:wireshark
      V:4.6.9-r0
      o:wireshark
      D:qt6-qtbase
      p:cmd:wireshark=4.6.9-r0

      P:tshark
      V:4.6.9-r0
      o:wireshark

      P:qt6-qtbase
      V:6.11.1-r0
      o:qt6-qtbase
      """

      state = tmp_dir("pkggtk")
      prev = System.get_env("LEPTON_STATE_DIR")
      System.put_env("LEPTON_STATE_DIR", state)
      :persistent_term.erase({Lepton.Apps.Packages, :commands})
      :persistent_term.erase({Lepton.Commands, :cache})

      try do
        idx = %{packages: Map.new(Alpine.parse_index(index, "community"), &{&1.name, &1}), provides: %{}}
        defs = Path.join(state, "apps/.packages")
        File.mkdir_p!(defs)

        for name <- ~w(gimp wireshark) do
          File.write!(Path.join(defs, name), :erlang.term_to_binary(%{description: name, commands: [name], url: nil}))
          # (made from the index, as install does)
          assert Lepton.Apps.Packages.add_docs(name, idx)
        end

        gimp = Apps.get("gimp")
        assert gimp.gtk and gimp.gui
        assert gimp.pins == %{"gdk-pixbuf" => "v3.23", "librsvg" => "v3.23"} and gimp.pins == Apps.gtk_pins()
        # (not installed yet: no program to open)
        assert gimp.exe == nil
        # Qt's: none of GTK's
        ws = Apps.get("wireshark")
        assert ws.gui and not ws.gtk and ws.pins == %{}

        # Installed: its program is the window the desktop (and app open) opens.
        app = Path.join(state, "apps/gimp")
        File.mkdir_p!(Path.join(app, "usr/bin"))
        File.write!(Path.join(app, "usr/bin/gimp"), "#!/bin/sh\n")
        File.chmod!(Path.join(app, "usr/bin/gimp"), 0o755)
        File.write!(Path.join(app, ".lepton-app"), Base.encode64(:erlang.term_to_binary(%{packages: [{"gimp", "3.2.4-r2"}], size: 1, branch: Alpine.branch()})))
        assert Apps.get("gimp").exe == "usr/bin/gimp"

        # One installed before this was looked at: its libraries tell.
        File.write!(Path.join(defs, "old"), :erlang.term_to_binary(%{description: "old", commands: ["old"], url: nil, docs: []}))
        refute Apps.get("old").gtk
        File.mkdir_p!(Path.join(state, "apps/old/usr/lib"))
        File.write!(Path.join(state, "apps/old/usr/lib/libgtk-3.so.0"), "")
        assert %{gtk: true, gui: true, pins: %{"gdk-pixbuf" => "v3.23"}} = Apps.get("old")

        # app open: the window, on the desktop only; not for what has none
        err = StringIO.open("") |> elem(1)
        assert {"", 1} = sh("app open gimp", stderr: err)
        assert StringIO.flush(err) =~ "gimp opens on the desktop (photon)"
        assert {"", 1} = sh("app open wireshark", stderr: err)
        assert StringIO.flush(err) =~ "wireshark isn't installed (app install wireshark)"
        hello = Path.join(state, "apps/hello")
        File.mkdir_p!(Path.join(hello, "usr/bin"))
        File.write!(Path.join(hello, ".lepton-app"), Base.encode64(:erlang.term_to_binary(%{packages: [{"hello", "1-r0"}], size: 1, branch: Alpine.branch()})))
        File.write!(Path.join(defs, "hello"), :erlang.term_to_binary(%{description: "hello", commands: ["hello"], url: nil, docs: [], gui: false, gtk: false}))
        assert {"", 1} = sh("app open hello", stderr: err)
        assert StringIO.flush(err) =~ "hello has no window to open: its commands are hello, typed at the prompt"
      after
        if prev, do: System.put_env("LEPTON_STATE_DIR", prev), else: System.delete_env("LEPTON_STATE_DIR")
        :persistent_term.erase({Lepton.Apps.Packages, :commands})
        :persistent_term.erase({Lepton.Commands, :cache})
      end
    end

    test "a package's manual pages: its -doc packages and mandoc come along; overstrikes become bold and underline" do
      index = """
      P:jq
      V:1.8.2-r0
      o:jq
      p:cmd:jq=1.8.2-r0

      P:jq-doc
      V:1.8.2-r0
      o:jq

      P:mandoc
      V:1.14.6-r15
      o:mandoc
      """

      state = tmp_dir("pkgdocs")
      prev = System.get_env("LEPTON_STATE_DIR")
      System.put_env("LEPTON_STATE_DIR", state)

      try do
        idx = %{packages: Map.new(Alpine.parse_index(index, "main"), &{&1.name, &1}), provides: %{}}
        defs = Path.join(state, "apps/.packages")
        File.mkdir_p!(defs)
        # Installed before pages came along: no docs; app update adds them.
        File.write!(Path.join(defs, "jq"), :erlang.term_to_binary(%{description: "JSON", commands: ["jq"], url: nil}))
        assert Lepton.Apps.Packages.definition("jq").packages == ["jq"]
        assert Lepton.Apps.Packages.add_docs("jq", idx)
        assert Lepton.Apps.Packages.definition("jq").packages == ["jq", "jq-doc", "mandoc"]
        refute Lepton.Apps.Packages.add_docs("jq", idx)
      after
        if prev, do: System.put_env("LEPTON_STATE_DIR", prev), else: System.delete_env("LEPTON_STATE_DIR")
      end

      assert Lepton.Apps.Packages.overstrike("N\bNA\bAM\bME\bE _\bf_\bi_\bl_\be ´x´", false) == "NAME file ´x´"
      assert Lepton.Apps.Packages.overstrike("N\bNA\bAM\bME\bE _\bf_\bi_\bl_\be", true) == "\e[1mNAME\e[22m \e[4mfile\e[24m"
    end

    test "an installed package's commands are Lepton commands (not over Lepton's own); app list, app run; removed with it" do
      state = tmp_dir("pkgstate")
      prev = System.get_env("LEPTON_STATE_DIR")
      System.put_env("LEPTON_STATE_DIR", state)
      :persistent_term.erase({Lepton.Apps.Packages, :commands})
      :persistent_term.erase({Lepton.Commands, :cache})

      try do
        # as `app install hello` leaves it (without downloading): its definition, folder and programs
        app = Path.join(state, "apps/hello")
        File.mkdir_p!(Path.join(app, "usr/bin"))
        File.write!(Path.join(app, ".lepton-app"), Base.encode64(:erlang.term_to_binary(%{packages: [{"hello", "2.12-r0"}], size: 1, branch: Lepton.Alpine.branch()})))
        File.write!(Path.join(app, "usr/bin/hello"), "#!/bin/sh\necho \"hello, ${1:-world}\"\n")
        File.write!(Path.join(app, "usr/bin/ls"), "#!/bin/sh\necho not-the-real-ls\n")
        for f <- ["hello", "ls"], do: File.chmod!(Path.join(app, "usr/bin/" <> f), 0o755)
        File.mkdir_p!(Path.join(state, "apps/.packages"))
        File.write!(Path.join(state, "apps/.packages/hello"), :erlang.term_to_binary(%{description: "Says hello", commands: ["hello", "ls"], url: nil}))

        assert Lepton.Apps.Packages.names() == ["hello"]
        assert %{generic: true, packages: ["hello"], summary: "Says hello"} = Apps.get("hello")
        assert {"hello, Lepton\n", 0} = sh("hello Lepton")
        assert {"hello, world\n", 0} = sh("echo x | hello")
        # Lepton's ls stays ls; app run reaches the package's
        refute elem(sh("ls /"), 0) =~ "not-the-real-ls"
        assert {"not-the-real-ls\n", 0} = sh("app run hello ls")
        # A script whose interpreter is in the app (yt-dlp's #!/usr/bin/python3),
        # and one through env: the app's interpreter runs it.
        File.write!(Path.join(app, "usr/bin/hello-lang"), "#!/bin/sh\necho \"hello-lang ran ${1##*/} $2\"\n")
        File.write!(Path.join(app, "usr/bin/greet"), "#!/usr/bin/hello-lang\n")
        File.write!(Path.join(app, "usr/bin/greet2"), "#!/usr/bin/env hello-lang\n")
        for f <- ["hello-lang", "greet", "greet2"], do: File.chmod!(Path.join(app, "usr/bin/" <> f), 0o755)
        assert {"hello-lang ran greet x\n", 0} = sh("app run hello greet x")
        assert {"hello-lang ran greet2 y\n", 0} = sh("app run hello greet2 y")
        assert Lepton.Apps.Packages.interpreted(app, Path.join(app, "usr/bin/hello")) == [Path.join(app, "usr/bin/hello")]
        assert {out, 0} = sh("app list")
        assert out =~ ~r/Packages installed as apps:\nhello\s+2\.12-r0 - commands: hello ls/
        assert {out, 0} = sh("type hello")
        assert out =~ "hello"
        # Its manual page: the package's summary, and its own help.
        assert {out, 0} = sh("man hello")
        assert out =~ "hello, from the hello package" and out =~ "hello --help"
        # With the package's own page (its -doc package) and mandoc: that
        # page, as mandoc formats it (a stand-in here: bold and underline
        # as overstrikes, as mandoc writes them for a terminal).
        File.mkdir_p!(Path.join(app, "usr/share/man/man1"))
        File.write!(Path.join(app, "usr/share/man/man1/hello.1.gz"), :zlib.gzip(".TH HELLO 1\n"))
        File.write!(Path.join(app, "usr/bin/mandoc"), "#!/bin/sh\nprintf 'H\\bHE\\bEL\\bLL\\bLO\\bO(1)\\n   says _\\bh_\\bi, width %s\\n' \"$4\"\n")
        File.chmod!(Path.join(app, "usr/bin/mandoc"), 0o755)
        assert Lepton.Apps.Packages.man_page("hello", "hello") == Path.join(app, "usr/share/man/man1/hello.1.gz")
        assert {"HELLO(1)\n   says hi, width width=80\n", 0} = sh("man hello")
        # (Lepton's own page wins: ls has one)
        refute elem(sh("man ls"), 0) =~ "HELLO"
        # Installed before its commands were looked for in the packages
        # built with it (none recorded): the program named after it.
        File.write!(Path.join(state, "apps/.packages/hello"), :erlang.term_to_binary(%{description: "Says hello", commands: [], url: nil}))
        assert Lepton.Apps.Packages.definition("hello").commands == ["hello"]
        assert :ok = Apps.remove("hello")
        assert {_, 127} = sh("hello")
        refute File.exists?(Path.join(state, "apps/.packages/hello"))
      after
        if prev, do: System.put_env("LEPTON_STATE_DIR", prev), else: System.delete_env("LEPTON_STATE_DIR")
        :persistent_term.erase({Lepton.Apps.Packages, :commands})
        :persistent_term.erase({Lepton.Commands, :cache})
      end
    end
  end
end
