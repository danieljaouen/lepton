defmodule Lepton.SystemTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  test "elisp reader" do
    {:ok, [form]} = Lepton.Elisp.read_all(~s|(define-key evil-normal-state-map (kbd ";") 'evil-ex) ; comment|)
    assert [{:sym, "define-key"}, {:sym, "evil-normal-state-map"}, [{:sym, "kbd"}, ";"], {:quote, {:sym, "evil-ex"}}] = form
  end

  test "toml reader" do
    cfg = Lepton.TOML.parse(~s|add_newline = true\n[username]\nformat = "[$user]($style) "\nshow_always = true\n|)
    assert cfg["add_newline"] == true
    assert cfg["username"]["format"] == "[$user]($style) "
  end

  test "toml reader: numbers as TOML writes them" do
    cfg = Lepton.TOML.parse("a = 1_000_000\nb = +42\nc = -1_000\nd = 0xdead_beef\ne = 0o755\nf = 0b1010\ng = 3.14 # pi\nh = 6.626e-34\ni = 1e6\nj = 9_224.5\n")
    assert cfg == %{"a" => 1_000_000, "b" => 42, "c" => -1000, "d" => 0xDEADBEEF, "e" => 0o755, "f" => 10, "g" => 3.14, "h" => 6.626e-34, "i" => 1.0e6, "j" => 9224.5}
    # not numbers: they stay as written
    for v <- ~w(1__0 1_ _1 01 0x_ff 1979-05-27 inf), do: assert(Lepton.TOML.parse("x = #{v}\n")["x"] == v)
  end

  test "gitconfig parsing with includes" do
    dir = tmp_dir("cfg")
    File.write!(Path.join(dir, ".gitconfig.local"), "[user]\n  name = Local\n")
    cfg = Lepton.Git.Config.parse("[include]\n path = .gitconfig.local\n[alias]\n st = status\n", dir)
    assert Lepton.Git.Config.get(cfg, "user", "name") == "Local"
    assert Lepton.Git.Config.get(cfg, "alias", "st") == "status"
  end

  test "DHCP packets" do
    mac = <<1, 2, 3, 4, 5, 6>>
    pkt = Lepton.Net.DHCP.packet(1, mac, 42, [])
    assert byte_size(pkt) > 240
    reply = <<2>> <> binary_part(pkt, 1, 15) <> <<10, 0, 2, 15>> <> binary_part(pkt, 20, 216) <> <<99, 130, 83, 99, 53, 1, 2, 1, 4, 255, 255, 255, 0, 3, 4, 10, 0, 2, 2, 6, 4, 10, 0, 2, 3, 255>>
    msg = Lepton.Net.DHCP.parse(reply)
    assert msg.yiaddr == {10, 0, 2, 15}
    assert msg.options[3] == {10, 0, 2, 2}
    assert msg.options[6] == [{10, 0, 2, 3}]
    assert Lepton.Net.mask_to_prefix({255, 255, 255, 0}) == 24
  end

  test "html layout for the text browser" do
    {lines, links} = "<h1>Title</h1><p>Hello <a href='/x'>link</a> &amp; more</p><ul><li>one</li></ul>" |> Lepton.Browser.parse() |> Lepton.Browser.layout(40)
    text = Enum.map_join(lines, "\n", &Lepton.Style.strip/1)
    assert text =~ "Title"
    assert text =~ "Hello link[1] & more"
    assert text =~ "• one"
    assert links == ["/x"]
  end

  @tag :dotfiles
  test "~/.iex.exs helpers (sh, ~x) run commands in lsh" do
    {:ok, out} = StringIO.open("")
    ctx = %Lepton.Ctx{cwd: tmp_dir("iex"), env: %{"HOME" => dotfiles_home(), "NO_COLOR" => "1"}, stdin: elem(StringIO.open("MyIExHelpers.sh(\"echo from-iex\")\n"), 1), stdout: out, stderr: out}
    assert Lepton.IEx.run(ctx) == 0
    {_, text} = StringIO.contents(out)
    assert text =~ "from-iex"
  end

  @tag :dotfiles
  test "keys shows bindings loaded from every dotfile" do
    {out, 0} = sh("keys")
    assert out =~ "evil-normal-state-map"
    assert out =~ "prefix: C-t"
    assert out =~ "git gl"
  end

  @tag :native
  test "virtual filesystems are mounted" do
    mounts = Enum.map(Lepton.Sys.mounts(), & &1.dir)
    for dir <- ["/proc", "/sys", "/dev", "/run"], do: assert(dir in mounts, "#{dir} not mounted")
  end

  @tag :native
  test "we are PID 1 and drivers are loaded" do
    assert Lepton.Sys.pid1?()
    loaded = Enum.map(Lepton.Kmod.loaded(), & &1.name)
    assert "virtio_net" in loaded
    assert "simpledrm" in loaded or "virtio_gpu" in loaded
  end

  test "Lepton is the init process; another VM on it is a program (Mix building Lepton in Lepton)" do
    assert Lepton.Sys.pid1?("1") and Lepton.Sys.pid1?(~c"1")
    refute Lepton.Sys.pid1?("4242")
    # Here: the OS itself in lepton-test, a program on a Mac.
    assert Lepton.Sys.native?() == (Lepton.Sys.pid1?() and File.exists?("/bin/busybox"))
  end

  test "/etc/os-release has Lepton's version" do
    file = Enum.find(["rootfs/etc/os-release", "/etc/os-release"], &File.exists?/1)
    assert File.read!(file) =~ ~s(VERSION_ID="#{Lepton.Init.version()}"\n)
  end

  # The build tasks live in the repository only, like the docs (:docs).
  @tag :docs
  test "a release bumps the build number for fixes, the minor version for features, the major for an overhaul" do
    assert Mix.Tasks.Lepton.Version.bump("1.4.2", :patch) == "1.4.3"
    assert Mix.Tasks.Lepton.Version.bump("1.4.2", :minor) == "1.5.0"
    assert Mix.Tasks.Lepton.Version.bump("1.9.3", :minor) == "1.10.0"
    assert Mix.Tasks.Lepton.Version.bump("1.4.2", :major) == "2.0.0"
  end

  @tag :native
  test "uname, hostname and memory come from the kernel" do
    {out, 0} = sh("uname -a")
    assert out =~ "Linux lepton"
    assert {"lepton\n", 0} = sh("hostname")
    assert Lepton.Sys.meminfo()["MemTotal"] > 0
  end

  @tag :native
  @tag :dotfiles
  test "dotfiles are installed in /root per the locations/ layout" do
    for f <- ~w(.tmux.conf .gitconfig .zshrc .spacemacs .spacemacs.d/keybindings.el .config/starship.toml .iex.exs) do
      assert File.exists?(Path.join("/root", f)), "missing ~/#{f}"
    end
  end

  @tag :network
  test "network is configured by DHCP and DNS resolves" do
    assert Lepton.Net.leases() != %{}
    assert {:ok, _} = :inet.getaddr(~c"github.com", :inet)
  end

  test "/var/log/messages: a line a message, plain and in UTC" do
    {formatter, config} = Lepton.Init.log_formatter()
    time = DateTime.to_unix(~U[2026-12-19 18:03:52.927Z], :microsecond)
    event = %{level: :error, msg: {:string, "kernel: no"}, meta: %{time: time, pid: self(), gl: self()}}
    assert IO.iodata_to_binary(formatter.format(event, config)) == "18:03:52.927 [error] kernel: no\n"
  end

  # The logs of the last five boots stay (one wasn't enough to find what a
  # boot a few restarts back had said).
  test "boot logs: the last five boots' kept, each with its second part; the oldest goes" do
    dir = tmp_dir("bootlogs")
    boot = fn label, big? ->
      File.write!(Path.join(dir, "messages"), label)
      if big?, do: File.write!(Path.join(dir, "messages.0"), label <> "-part0")
      :ok = Lepton.Init.keep_boot_logs(dir)
    end

    # (boot 2 passed 4 MiB: a second part)
    for n <- 1..7, do: boot.("boot#{n}", n == 2)
    files = dir |> File.ls!() |> Enum.sort()
    assert files == ["messages.previous", "messages.previous.2", "messages.previous.3", "messages.previous.4", "messages.previous.5"]
    assert for(f <- files, do: File.read!(Path.join(dir, f))) == ["boot7", "boot6", "boot5", "boot4", "boot3"]

    # boot 2's second part went with it; one now moves along with its boot.
    boot.("boot8", true)
    assert File.read!(Path.join(dir, "messages.previous.0")) == "boot8-part0"
    boot.("boot9", false)
    refute File.exists?(Path.join(dir, "messages.previous.0"))
    assert File.read!(Path.join(dir, "messages.previous.2.0")) == "boot8-part0"
    assert File.read!(Path.join(dir, "messages.previous.2")) == "boot8"
  end
end
