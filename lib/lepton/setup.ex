defmodule Lepton.Setup do
  @moduledoc """
  First-run setup shown on the consoles before the login shell:

    1. **Wi-Fi** - the networks around, to pick from (`wifi_prompt/3`),
       when the machine has Wi-Fi hardware and no network is saved: at every startup of the live ISO, and on an installed system
       until answered (Enter skips; it is skipped automatically after 30
       seconds so headless boots are not blocked). `wifi setup` re-runs it.
    2. **Tutorial** - offered once, on the first boot after installation.

  Each prompt is answered once per boot: when two consoles are attached
  (display and serial), answering on either dismisses it on both.
  """

  alias Lepton.{Persist, TTY, Wifi}

  @timeout_s 30

  def run(ctx) do
    if Lepton.Sys.native?() and ctx.tty do
      # Virtual machines have no Wi-Fi hardware: no prompt there.
      if Wifi.wireless_interfaces() != [], do: wifi(ctx)
      tutorial(ctx)
    end

    :ok
  catch
    :exit, _ -> :ok
  end

  defp done?(key), do: :persistent_term.get({__MODULE__, key}, false)
  defp done!(key), do: :persistent_term.put({__MODULE__, key}, true)

  @doc false
  # A question every console asks at once (the disk's password) has been answered on one.
  def answered(key), do: done!(key)
  @doc false
  def answered?(key), do: done?(key)

  defp wifi(ctx) do
    unless done?(:wifi) or (Persist.installed?() and Wifi.configured?()) do
      # Give DHCP a moment so the summary can show the wired address.
      Process.sleep(1500)
      out(ctx, "\r\n\e[1mNetwork setup\e[0m\r\n" <> Enum.map_join(Wifi.status_lines(), "", &"  #{&1}\r\n"))
      wifi_prompt(ctx)
    end
  end

  @doc """
  Interactive Wi-Fi setup (also used by `wifi setup`): the networks
  around, from a scan, to pick from with the arrow keys (or "Other
  network..." to type a name); typing the name when the scan finds none.
  Then the passphrase, unless the network is open. `opts[:scan]` (a
  function giving `{:ok, networks}`, as `Wifi.scan/2`) is for tests.
  """
  def wifi_prompt(ctx, timeout? \\ true, opts \\ []) do
    scan = opts[:scan] || (&scan/0)

    choice =
      case networks(ctx, scan) do
        [] -> typed_ssid(ctx, "Wi-Fi network name (SSID), or Enter to skip#{if timeout?, do: " [auto-skips in #{@timeout_s}s]", else: ""}: ", timeout?)
        nets -> pick_network(ctx, nets, scan, timeout?)
      end

    case choice do
      nil ->
        if Persist.installed?(), do: Persist.set_flag("wifi-skipped")
        done!(:wifi)
        out(ctx, "Skipped. Run `wifi setup` any time.\r\n\r\n")
        :skipped

      {ssid, security} ->
        pass =
          if security == "open",
            do: "",
            else: read(ctx, "Passphrase for #{ssid}#{if security, do: "", else: " (Enter for an open network)"}: ", :wifi_pass, false, true) || ""
        Wifi.save(ssid, pass)
        done!(:wifi)

        out(ctx, """
        Saved "#{ssid}" to #{Wifi.conf_path()} (stored as a WPA PSK).\r
        #{if Wifi.wireless_interfaces() == [], do: "No Wi-Fi hardware yet: Lepton connects as soon as an adapter appears.", else: "Connecting in the background; `wifi` shows the status."}\r
        \r
        """)

        :saved
    end
  end

  # The networks around: a fresh scan, else what wpa_supplicant last saw.
  defp scan do
    case Wifi.wireless_interfaces() do
      [iface | _] ->
        case Wifi.scan(iface, 10_000) do
          {:ok, [_ | _] = nets} -> {:ok, nets}
          _ -> Wifi.known_networks(iface)
        end

      [] ->
        {:ok, []}
    end
  end

  defp networks(ctx, scan) do
    out(ctx, "Looking for Wi-Fi networks...\r\n")

    case scan.() do
      {:ok, nets} -> nets
      _ -> []
    end
  end

  # A name typed in: {ssid, nil} (security unknown), or nil to skip.
  defp typed_ssid(ctx, prompt, timeout?) do
    case read(ctx, prompt, :wifi, timeout?, false) do
      ssid when ssid in [nil, ""] -> nil
      ssid -> {ssid, nil}
    end
  end

  @rows 10

  # The networks as a list to move through: {ssid, security}, or nil
  # (Skip, Esc, the time running out, or another console answering).
  defp pick_network(ctx, nets, scan, timeout?) do
    tty = ctx.tty
    TTY.set_mode(tty, :raw)
    deadline = if timeout?, do: System.monotonic_time(:millisecond) + @timeout_s * 1000

    try do
      pick_loop(ctx, %{items: menu_items(nets), sel: 0, top: 0, drawn: 0, deadline: deadline, scan: scan})
    after
      TTY.set_mode(tty, :cooked)
    end
  end

  @doc false
  # The list's entries: each network, then typing a name, then skipping.
  def menu_items(nets), do: Enum.map(nets, &{:net, &1}) ++ [:other, :skip]

  defp pick_loop(ctx, st) do
    st = draw(ctx, st)

    cond do
      done?(:wifi) ->
        nil

      st.deadline && System.monotonic_time(:millisecond) > st.deadline ->
        nil

      true ->
        n = length(st.items)
        # (any key stops the auto-skip timer)
        moved = fn sel -> %{st | sel: sel |> max(0) |> min(n - 1), deadline: nil} end

        case TTY.read_key(ctx.tty, 1000) do
          :timeout -> pick_loop(ctx, st)
          k when k in ["<up>", "C-p", "k"] -> pick_loop(ctx, moved.(st.sel - 1))
          k when k in ["<down>", "C-n", "j", "TAB"] -> pick_loop(ctx, moved.(st.sel + 1))
          k when k in ["<prior>", "M-v"] -> pick_loop(ctx, moved.(st.sel - @rows))
          k when k in ["<next>", "C-v"] -> pick_loop(ctx, moved.(st.sel + @rows))
          k when k in ["<home>", "M-<"] -> pick_loop(ctx, moved.(0))
          k when k in ["<end>", "M->"] -> pick_loop(ctx, moved.(n - 1))
          k when k in ["RET", "C-j"] -> chosen(ctx, Enum.at(st.items, st.sel))
          k when k in ["ESC", "C-c", "C-g", "q"] -> nil
          "r" ->
            # (the old list erased, and the "Looking..." line after the scan)
            if st.drawn > 0, do: out(ctx, "\e[#{st.drawn}A\r\e[J")
            nets = networks(ctx, st.scan)
            out(ctx, "\e[1A\r\e[J")
            st = %{st | drawn: 0, deadline: nil}
            if nets == [], do: pick_loop(ctx, st), else: pick_loop(ctx, %{st | items: menu_items(nets), sel: 0, top: 0})

          <<d>> when d in ?1..?9 and d - ?1 < n ->
            chosen(ctx, Enum.at(st.items, d - ?1))

          _ ->
            pick_loop(ctx, st)
        end
    end
  end

  defp chosen(ctx, {:net, net}) do
    out(ctx, "Network: #{net.ssid}\r\n")
    {net.ssid, net.security}
  end

  defp chosen(ctx, :other), do: typed_ssid(ctx, "Wi-Fi network name (SSID): ", false)
  defp chosen(_ctx, :skip), do: nil

  # The list, drawn over the last drawing.
  defp draw(ctx, st) do
    n = length(st.items)
    top = st.top |> min(st.sel) |> max(st.sel - @rows + 1)
    shown = st.items |> Enum.with_index() |> Enum.slice(top, @rows)
    more = if n > @rows, do: " (#{st.sel + 1}/#{n})", else: ""
    timer = if st.deadline, do: " [auto-skips in #{@timeout_s}s]", else: ""

    lines =
      ["Choose your Wi-Fi network#{more}: ↑/↓ and Enter, r scans again, Esc skips#{timer}"] ++
        for({item, i} <- shown, do: menu_line(item, i, i == st.sel))

    up = if st.drawn > 0, do: "\e[#{st.drawn}A\r\e[J", else: ""
    out(ctx, up <> Enum.map_join(lines, "", &(&1 <> "\r\n")))
    %{st | top: top, drawn: length(lines)}
  end

  @doc false
  def menu_line(item, i, selected?) do
    key = if i < 9, do: "#{i + 1}", else: " "

    text =
      case item do
        {:net, net} ->
          name = net.ssid |> String.slice(0, 32) |> String.pad_trailing(32)
          bars = Wifi.bars(net.signal)
          "#{name} #{String.slice("▂▄▆█", 0, bars) |> String.pad_trailing(4)}  #{net.security}"

        :other ->
          "Other network (type its name)..."

        :skip ->
          "Skip (wifi setup later)"
      end

    if selected?, do: "\e[7m> #{key} #{text}\e[0m", else: "  #{key} #{text}"
  end

  defp tutorial(ctx) do
    if Persist.installed?() and not Persist.flag?("tutorial-offered") and not done?(:tutorial) do
      done!(:tutorial)
      Persist.set_flag("tutorial-offered")

      case read(ctx, "Welcome to your new Lepton install! Take the tutorial now? [Y/n] ", :tutorial_answer, true, false) do
        answer when answer in [nil, "", "y", "Y", "yes"] -> Lepton.Tutorial.run(ctx)
        _ -> out(ctx, "OK - run `lepton-tutorial` whenever you like.\r\n")
      end
    end
  end

  @doc "Read a line without echoing it (`*` per character); nil if cancelled."
  def read_secret(ctx, prompt), do: read(ctx, prompt, :secret, false, true)

  @doc false
  # A secret every console asks for at once: nil once another has answered `key` (`answered/1`).
  def read_secret(ctx, prompt, key), do: read(ctx, prompt, key, false, true)

  @doc """
  `read_secret/2` while something else may answer instead (a security
  key's touch: `Lepton.SecurityKeys`). `poll` is called between keys,
  five times a second: nil goes on reading, `{:done, value}` stops it and
  returns `{:done, value}`, `{:say, text}` shows `text` on a line of its
  own and asks again (what was typed is kept). Otherwise as
  `read_secret/2`: the line, or nil.
  """
  def read_secret_or(ctx, prompt, poll) do
    tty = ctx.tty
    TTY.set_mode(tty, :raw)
    out(ctx, prompt)

    try do
      or_loop(ctx, prompt, "", poll)
    after
      TTY.set_mode(tty, :cooked)
      out(ctx, "\r\n")
    end
  end

  defp or_loop(ctx, prompt, acc, poll) do
    case poll.() do
      {:done, _} = done ->
        done

      {:say, text} ->
        out(ctx, "\r\e[2K" <> text <> "\r\n" <> prompt <> String.duplicate("*", String.length(acc)))
        or_loop(ctx, prompt, acc, poll)

      nil ->
        case TTY.read_key(ctx.tty, 200) do
          :timeout -> or_loop(ctx, prompt, acc, poll)
          k when k in ["RET", "C-j"] -> acc
          k when k in ["C-c", "C-g", "ESC"] -> nil
          k when k in ["DEL", "C-h"] ->
            if acc != "", do: TTY.write(ctx.tty, "\b \b")
            or_loop(ctx, prompt, String.slice(acc, 0..-2//1), poll)

          k ->
            case Lepton.Keys.text(k) do
              nil -> or_loop(ctx, prompt, acc, poll)
              t -> (TTY.write(ctx.tty, "*"); or_loop(ctx, prompt, acc <> t, poll))
            end
        end
    end
  end

  # Line input with an optional timeout; aborts when another console has
  # already answered `key`.
  defp read(ctx, prompt, key, timeout?, secret) do
    tty = ctx.tty
    TTY.set_mode(tty, :raw)
    out(ctx, prompt)
    deadline = System.monotonic_time(:millisecond) + @timeout_s * 1000

    try do
      read_loop(tty, "", key, if(timeout?, do: deadline), secret)
    after
      TTY.set_mode(tty, :cooked)
      out(ctx, "\r\n")
    end
  end

  defp read_loop(tty, acc, key, deadline, secret) do
    cond do
      done?(key) and key in [:wifi, :tutorial_answer, :disk_password] -> nil
      deadline && System.monotonic_time(:millisecond) > deadline -> nil
      true ->
        case TTY.read_key(tty, 1000) do
          :timeout -> read_loop(tty, acc, key, deadline, secret)
          k when k in ["RET", "C-j"] -> acc
          k when k in ["C-c", "C-g", "ESC"] -> nil
          k when k in ["DEL", "C-h"] ->
            if acc != "", do: TTY.write(tty, "\b \b")
            read_loop(tty, String.slice(acc, 0..-2//1), key, nil, secret)

          k ->
            case Lepton.Keys.text(k) do
              nil -> read_loop(tty, acc, key, deadline, secret)
              t ->
                TTY.write(tty, if(secret, do: "*", else: t))
                # Typing cancels the auto-skip timer.
                read_loop(tty, acc <> t, key, nil, secret)
            end
        end
    end
  end

  defp out(ctx, text), do: TTY.write(ctx.tty, text)
end
