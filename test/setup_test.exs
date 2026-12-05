defmodule Lepton.SetupTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.{Setup, TTY, Wifi}

  @nets [
    %{ssid: "Home", signal: -48, security: "WPA2", frequency: 5180},
    %{ssid: "Cafe", signal: -70, security: "open", frequency: 2412},
    %{ssid: "Neighbour", signal: -82, security: "WPA3", frequency: 2437}
  ]

  setup do
    System.put_env("LEPTON_STATE_DIR", tmp_dir("setupstate"))
    on_exit(fn -> System.delete_env("LEPTON_STATE_DIR") end)
    # (each prompt is answered once per boot: forget this one's answer)
    :persistent_term.erase({Setup, :wifi})
    :ok
  end

  defp terminal do
    {:ok, tty} = TTY.start(backend: {TTY.Capture, nil})
    {%Lepton.Ctx{cwd: "/", env: %{"TERM" => "xterm-256color"}, tty: tty, stdin: tty, stdout: tty, stderr: tty}, tty}
  end

  defp type(tty, keys), do: for(k <- keys, do: (TTY.input(tty, k); Process.sleep(80)))

  defp screen(tty) do
    {_, agent} = :sys.get_state(tty).backend
    Lepton.Screen.new(24, 100) |> Lepton.Screen.feed(TTY.Capture.output(agent)) |> Lepton.Screen.text()
  end

  defp prompt(ctx, scan, timeout? \\ false) do
    :persistent_term.erase({Setup, :wifi})
    Task.async(fn -> Setup.wifi_prompt(ctx, timeout?, scan: scan) end)
  end

  test "the networks around, to pick with the arrow keys; then the passphrase (none for an open one)" do
    {ctx, tty} = terminal()
    task = prompt(ctx, fn -> {:ok, @nets} end)
    Process.sleep(200)
    text = screen(tty)
    assert text =~ "Choose your Wi-Fi network"
    assert text =~ ~r/> 1 Home\s+\x{2582}\x{2584}\x{2586}\x{2588}\s+WPA2/u
    assert text =~ ~r/2 Cafe\s+\S+\s+open/u
    assert text =~ "Other network (type its name)..." and text =~ "Skip (wifi setup later)"

    # down to Neighbour, then a passphrase
    type(tty, ["\e[B", "\e[B", "\r"])
    assert screen(tty) =~ "Passphrase for Neighbour:"
    type(tty, String.graphemes("secret12") ++ ["\r"])
    assert Task.await(task) == :saved
    assert Wifi.networks() == ["Neighbour"]
    # (the list drawn over itself, not once per key)
    assert length(Regex.scan(~r/Choose your Wi-Fi network/, screen(tty))) == 1

    # An open network: no passphrase. A number picks at once.
    task = prompt(ctx, fn -> {:ok, @nets} end)
    Process.sleep(200)
    type(tty, ["2"])
    assert Task.await(task) == :saved
    assert "Cafe" in Wifi.networks()
  end

  test "Other network: its name typed; Skip and Esc skip; no networks found: the name typed, as before" do
    {ctx, tty} = terminal()
    task = prompt(ctx, fn -> {:ok, @nets} end)
    Process.sleep(200)
    type(tty, ["4", "H", "i", "d", "d", "e", "n", "\r"])
    assert screen(tty) =~ "Passphrase for Hidden (Enter for an open network):"
    type(tty, ["\r"])
    assert Task.await(task) == :saved
    assert Wifi.networks() == ["Hidden"]

    task = prompt(ctx, fn -> {:ok, @nets} end)
    Process.sleep(200)
    type(tty, ["\e"])
    Process.sleep(100)
    assert Task.await(task) == :skipped

    task = prompt(ctx, fn -> {:ok, @nets} end)
    Process.sleep(200)
    type(tty, ["\e[F", "\r"])
    assert Task.await(task) == :skipped

    task = prompt(ctx, fn -> {:error, :no_wpa_supplicant} end)
    Process.sleep(200)
    assert screen(tty) =~ "Wi-Fi network name (SSID), or Enter to skip:"
    type(tty, ["\r"])
    assert Task.await(task) == :skipped
  end

  test "r scans again; a key stops the auto-skip timer; long lists scroll" do
    {ctx, tty} = terminal()
    many = for i <- 1..25, do: %{ssid: "net#{i}", signal: -60 - i, security: "WPA2", frequency: 2412}
    {:ok, scans} = Agent.start_link(fn -> [@nets, many] end)
    scan = fn -> {:ok, Agent.get_and_update(scans, fn [h | t] -> {h, t ++ [h]} end)} end
    task = prompt(ctx, scan, true)
    Process.sleep(200)
    assert screen(tty) =~ "[auto-skips in 30s]"
    type(tty, ["r"])
    Process.sleep(100)
    text = screen(tty)
    assert text =~ "(1/27)" and text =~ "net10" and not (text =~ "net11") and not (text =~ "Home")
    assert length(Regex.scan(~r/Looking for Wi-Fi/, text)) == 1
    refute text =~ "auto-skips"
    type(tty, ["\e[6~"])
    assert screen(tty) =~ "(11/27)"
    type(tty, ["\r", "pw-for-11", "\r"])
    assert Task.await(task) == :saved
    assert Wifi.networks() == ["net11"]
  end

  test "a list line: the key, the name (32 columns), signal bars, security; the chosen one reversed" do
    assert Setup.menu_line({:net, %{ssid: "Home", signal: -80, security: "WPA2"}}, 0, false) ==
             "  1 " <> String.pad_trailing("Home", 32) <> " ▂     WPA2"
    assert Setup.menu_line(:skip, 11, true) == "\e[7m>   Skip (wifi setup later)\e[0m"
    assert Setup.menu_items([%{ssid: "a"}]) == [{:net, %{ssid: "a"}}, :other, :skip]
  end
end
