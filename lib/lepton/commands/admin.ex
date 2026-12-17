defmodule Lepton.Commands.Admin do
  @moduledoc "Installation, setup, packages and credits."

  use Lepton.Command

  defcmd "chroot", "run a program with another folder as its / (a Linux root file system; --alpine makes one)",
    usage: "chroot [-m] [--alpine] NEWROOT [COMMAND [ARG...]]", root: true do
    {mount, alpine, rest} =
      Enum.reduce_while(args, {false, false, args}, fn
        a, {_m, al, [_ | tail]} when a in ["-m", "--mount"] -> {:cont, {true, al, tail}}
        "--alpine", {m, _al, [_ | tail]} -> {:cont, {m, true, tail}}
        _, acc -> {:halt, acc}
      end)

    case rest do
      [] ->
        IO.err(ctx, "usage: chroot [-m] [--alpine] NEWROOT [COMMAND [ARG...]]")
        125

      [root | argv] ->
        root = Lepton.Ctx.path(ctx, root)

        made =
          if alpine,
            do: Lepton.Chroot.make_alpine(root, &IO.puts(ctx, &1)),
            else: :ok

        case made do
          :ok ->
            if alpine, do: IO.puts(ctx, "Made #{root} (Alpine #{Lepton.Alpine.branch()}). apk add PACKAGE installs more, inside.")
            # (--alpine alone: made, then its shell; with -m to have the network and devices)
            Lepton.Chroot.run(root, argv, ctx, mount)

          {:error, msg} ->
            IO.err(ctx, "chroot: " <> msg)
            125
        end
    end
  end

  defcmd "lepton-install", "install Lepton from the ISO onto a disk, or upgrade it there (keeping your files)", usage: "lepton-install [-y] [--upgrade | --erase] [--iso FILE] [-u NAME --password-stdin] [--encrypt] [/dev/DISK | /dev/PARTITION]", root: true do
    Lepton.Installer.run(args, ctx)
  end

  defcmd "backup", "back up the data partition and the installed release to a drive, and roll either back",
    usage: Lepton.Backup.CLI.usage(), root: true do
    Lepton.Backup.CLI.run(args, ctx)
  end

  defcmd "lepton-tutorial", "an interactive tour of Lepton", usage: "lepton-tutorial", aliases: ["tutorial"] do
    Lepton.Tutorial.run(ctx)
  end

  defcmd "lpm", "Lepton package manager (packages from hex.pm)", usage: "lpm search|info|install|list|remove|update|official|upgrade|revert ..." do
    Lepton.Pkg.cli(args, ctx)
  end

  defcmd "wifi", "Wi-Fi: status, scan, connect and saved networks",
    usage: "wifi [status] | scan [IFACE] | connect SSID [PASSPHRASE] | forget [SSID] | setup" do
    wifi(args, ctx)
  end

  defp wifi(["scan" | rest], ctx) do
    case List.first(rest) || List.first(Lepton.Wifi.wireless_interfaces()) do
      nil ->
        IO.err(ctx, "wifi: no Wi-Fi hardware (UTM/QEMU have none; pass a USB Wi-Fi adapter through to the VM)")
        1

      iface ->
        IO.puts(ctx, "Scanning on #{iface}...")

        case Lepton.Wifi.scan(iface) do
          {:ok, []} ->
            IO.puts(ctx, "No networks found.")
            0

          {:ok, nets} ->
            IO.puts(ctx, String.pad_trailing("SSID", 32) <> " SIGNAL    SECURITY   BAND")

            for n <- nets do
              band = if n.frequency >= 5000, do: "5 GHz", else: "2.4 GHz"
              IO.puts(ctx, "#{String.pad_trailing(n.ssid, 32)} #{String.pad_trailing("#{n.signal} dBm", 9)} #{String.pad_trailing(n.security, 10)} #{band}")
            end

            0

          {:error, e} ->
            IO.err(ctx, "wifi: scan failed on #{iface}: #{inspect(e)}")
            1
        end
    end
  end

  # Saved networks are system settings: changing them is for root.
  defp wifi([cmd | _], ctx) when cmd in ~w(connect forget setup) and ctx.user != "root", do: Lepton.Users.denied(ctx, "wifi #{cmd}")

  defp wifi(["connect", ssid | rest], ctx) do
    # A saved network needs no passphrase again.
    pass =
      cond do
        rest != [] -> hd(rest)
        ssid in Lepton.Wifi.networks() -> :saved
        ctx.tty -> Lepton.Setup.read_secret(ctx, "Passphrase for #{ssid} (Enter for an open network): ")
        true -> ""
      end

    if pass == nil do
      IO.err(ctx, "wifi: cancelled")
      1
    else
      if pass != :saved, do: Lepton.Wifi.save(ssid, pass)
      Lepton.Wifi.select(ssid)

      case Lepton.Wifi.wireless_interfaces() do
        [] ->
          IO.puts(ctx, "Saved \"#{ssid}\". No Wi-Fi hardware yet: Lepton connects as soon as an adapter appears.")
          0

        [iface | _] ->
          IO.puts(ctx, if(pass == :saved, do: "Connecting to \"#{ssid}\" on #{iface}...", else: "Saved \"#{ssid}\". Connecting on #{iface}..."))

          with {:ok, st} <- Lepton.Wifi.await_associated(iface, 30_000),
               _ = IO.puts(ctx, "Associated with #{st["ssid"]}; asking for an address (DHCP)..."),
               {:ok, l} <- Lepton.Wifi.await_lease(iface, 20_000) do
            IO.puts(ctx, "Connected: #{iface} #{Lepton.Net.format_ip(l.ip)}/#{l.prefix}")
            0
          else
            {:error, :timeout} ->
              IO.err(ctx, "wifi: associated, but no DHCP address yet. Lepton keeps trying; `wifi` shows the status.")
              1

            {:error, state} ->
              IO.err(ctx, "wifi: not connected yet (#{state}). Lepton keeps trying; `wifi` shows the status.")
              1
          end
      end
    end
  end

  defp wifi(["forget" | rest], ctx) do
    case Lepton.Wifi.forget(List.first(rest)) do
      :ok ->
        IO.puts(ctx, if(rest == [], do: "Forgot all saved Wi-Fi networks.", else: "Forgot \"#{hd(rest)}\"."))
        0

      {:error, :not_found} ->
        IO.err(ctx, "wifi: \"#{hd(rest)}\" is not a saved network")
        1
    end
  end

  defp wifi(["setup" | _], ctx) do
    if ctx.tty, do: Lepton.Setup.wifi_prompt(ctx, false)
    0
  end

  defp wifi(args, ctx) when args in [[], ["status"]] do
    for line <- Lepton.Wifi.status_lines(), do: IO.puts(ctx, line)
    0
  end

  defp wifi(_, ctx) do
    IO.err(ctx, "usage: wifi [status] | scan [IFACE] | connect SSID [PASSPHRASE] | forget [SSID] | setup")
    2
  end

  defcmd "bluetooth", "Bluetooth: keyboards, mice and headphones: scan, pair, connect",
    usage: "bluetooth [status] | on | off | scan [SECONDS] | devices | pair DEVICE | connect DEVICE | disconnect DEVICE | forget DEVICE" do
    bluetooth(args, ctx)
  end

  @bt_usage "usage: bluetooth [status] | on | off | scan [SECONDS] | devices | pair DEVICE | connect DEVICE | disconnect DEVICE | forget DEVICE"
  @bt_changes ~w(on off pair connect disconnect forget)

  defp bluetooth([cmd | _], ctx) when cmd in @bt_changes and ctx.user != "root", do: Lepton.Users.denied(ctx, "bluetooth #{cmd}")

  defp bluetooth([cmd | _] = args, ctx) when cmd in @bt_changes do
    # Bluetooth comes as an app: install it the first time.
    with :ok <- bt_installed(ctx), :ok <- bt_ready(ctx) do
      bluetooth_change(args, ctx)
    else
      {:error, reason} -> bt_error(ctx, reason)
    end
  end

  defp bluetooth(args, ctx) when args in [[], ["status"]] do
    s = Lepton.Bluetooth.summary()

    cond do
      not Lepton.Apps.installed?("bluetooth") ->
        IO.puts(ctx, "Bluetooth isn't installed. Install it with: sudo app install bluetooth")

      s.adapter == nil ->
        IO.puts(ctx, if(s.running, do: "No Bluetooth adapter. Plug in a USB Bluetooth adapter (in UTM, pass it to the VM).", else: "Bluetooth is starting..."))

      true ->
        a = s.adapter
        IO.puts(ctx, "Bluetooth is #{if a.powered, do: "on", else: "off"}: #{a.name} (#{a.address})#{if a.discovering, do: ", looking for devices", else: ""}")

        mics = MapSet.new(Map.get(s, :mics, []), & &1.address)

        for d <- Enum.filter(s.devices, & &1.paired) do
          IO.puts(ctx, "  #{bt_line(d)}#{if MapSet.member?(mics, d.address), do: ", microphone", else: ""}")
        end

        if not Enum.any?(s.devices, & &1.paired), do: IO.puts(ctx, "No paired devices. Find one with: bluetooth scan")
    end

    0
  end

  defp bluetooth(["devices"], ctx) do
    case Lepton.Bluetooth.summary().devices do
      [] -> IO.puts(ctx, "No devices yet. Find some with: bluetooth scan")
      devices -> for d <- devices, do: IO.puts(ctx, bt_line(d))
    end

    0
  end

  defp bluetooth(["scan" | rest], ctx) do
    seconds = case rest do
      [n] -> case Integer.parse(n) do
          {s, ""} when s in 1..120 -> s
          _ -> nil
        end

      [] -> 10
      _ -> nil
    end

    cond do
      seconds == nil ->
        bt_error(ctx, @bt_usage)

      (result = Lepton.Bluetooth.discover(seconds)) != :ok ->
        bt_error(ctx, elem(result, 1))

      true ->
        IO.puts(ctx, "Looking for devices for #{seconds} seconds (put yours in pairing mode)...")
        bt_scan(ctx, System.monotonic_time(:millisecond) + seconds * 1000, MapSet.new())
    end
  end

  defp bluetooth(_, ctx) do
    IO.err(ctx, @bt_usage)
    2
  end

  # Devices as they are found.
  defp bt_scan(ctx, deadline, shown) do
    new = Enum.reject(Lepton.Bluetooth.summary().devices, &MapSet.member?(shown, &1.address))
    for d <- new, do: IO.puts(ctx, bt_line(d))
    shown = Enum.reduce(new, shown, &MapSet.put(&2, &1.address))

    if System.monotonic_time(:millisecond) < deadline do
      receive do
        {:signal, sig} when sig in [:int, :term] -> 130
      after
        1000 -> bt_scan(ctx, deadline, shown)
      end
    else
      if shown == MapSet.new(), do: IO.puts(ctx, "No devices found.")
      0
    end
  end

  defp bt_line(d) do
    state = cond do
      d.connected -> "connected"
      d.paired -> "paired"
      true -> "#{d.rssi || "?"} dBm"
    end

    battery = if d.battery, do: ", battery #{d.battery}%", else: ""
    "#{d.address}  #{String.pad_trailing(d.name, 28)} #{String.pad_trailing(to_string(d.kind), 11)} #{state}#{battery}"
  end

  defp bluetooth_change(["on"], ctx), do: bt_result(ctx, Lepton.Bluetooth.power(true), "Bluetooth is on.")
  defp bluetooth_change(["off"], ctx), do: bt_result(ctx, Lepton.Bluetooth.power(false), "Bluetooth is off.")

  defp bluetooth_change(["pair", what], ctx) do
    with {:ok, d} <- bt_device(ctx, what, true) do
      IO.puts(ctx, "Pairing with #{d.name} (#{d.address})...")
      me = self()
      pid = spawn(fn -> send(me, {:paired, self(), Lepton.Bluetooth.pair(d, me)}) end)

      case bt_pairing(ctx, pid) do
        :ok ->
          now = Enum.find(Lepton.Bluetooth.summary().devices, &(&1.address == d.address)) || d
          IO.puts(ctx, "Paired with #{d.name}#{if now.connected, do: ", and connected", else: " (connect it with: bluetooth connect #{d.address})"}.")
          0

        {:error, reason} ->
          bt_error(ctx, reason)
      end
    else
      {:error, reason} -> bt_error(ctx, reason)
    end
  end

  defp bluetooth_change([action, what], ctx) when action in ~w(connect disconnect forget) do
    with {:ok, d} <- bt_device(ctx, what, action == "connect") do
      {result, done} =
        case action do
          "connect" -> {Lepton.Bluetooth.connect(d), "Connected #{d.name}."}
          "disconnect" -> {Lepton.Bluetooth.disconnect(d), "Disconnected #{d.name}."}
          "forget" -> {Lepton.Bluetooth.forget(d), "Forgot #{d.name}: pair it again to use it."}
        end

      bt_result(ctx, result, done)
    else
      {:error, reason} -> bt_error(ctx, reason)
    end
  end

  defp bluetooth_change(_, ctx), do: bluetooth(:usage, ctx)

  # A device by address or name; one that isn't known yet is looked for (pairing, connecting).
  defp bt_device(ctx, what, look?) do
    case Lepton.Bluetooth.find(Lepton.Bluetooth.summary().devices, what) do
      {:ok, d} ->
        {:ok, d}

      {:error, _} when look? ->
        IO.puts(ctx, "Looking for #{what}...")

        with :ok <- Lepton.Bluetooth.discover(20) do
          Enum.find_value(1..20, {:error, "#{what} wasn't found (is it on, and in pairing mode?)"}, fn _ ->
            Process.sleep(1000)
            with {:ok, d} <- Lepton.Bluetooth.find(Lepton.Bluetooth.summary().devices, what), do: {:ok, d}, else: (_ -> nil)
          end)
        end

      error ->
        error
    end
  end

  # While pairing: the agent's questions, answered here.
  defp bt_pairing(ctx, pid) do
    receive do
      {:paired, ^pid, result} ->
        result

      {:bt_agent, from, ref, {member, name, args}} ->
        send(from, {:bt_answer, ref, bt_answer(ctx, member, name, args)})
        bt_pairing(ctx, pid)

      {:signal, sig} when sig in [:int, :term] ->
        Process.exit(pid, :kill)
        {:error, "cancelled"}
    end
  end

  defp bt_answer(ctx, "RequestPinCode", name, _args) do
    keyboard? = Enum.any?(Lepton.Bluetooth.summary().devices, &(&1.name == name and &1.kind == :keyboard))

    if keyboard? do
      # A keyboard proves itself by typing a PIN we make up.
      pin = :rand.uniform(999_999) |> Integer.to_string() |> String.pad_leading(6, "0")
      IO.puts(ctx, "On #{name}, type #{pin} and press Enter.")
      {:pin, pin}
    else
      {:pin, bt_ask(ctx, "PIN code for #{name} (0000 is common): ")}
    end
  end

  defp bt_answer(ctx, "DisplayPinCode", name, [pin]) do
    IO.puts(ctx, "On #{name}, type #{pin} and press Enter.")
    :ok
  end

  defp bt_answer(ctx, "DisplayPasskey", name, [passkey, entered]) do
    if entered == 0, do: IO.puts(ctx, "On #{name}, type #{bt_six(passkey)} and press Enter.")
    :ok
  end

  defp bt_answer(ctx, "RequestPasskey", name, _args) do
    case Integer.parse(bt_ask(ctx, "Passkey shown on #{name}: ")) do
      {n, ""} -> {:passkey, n}
      _ -> :no
    end
  end

  defp bt_answer(ctx, "RequestConfirmation", name, [passkey]), do: bt_yes(ctx, "Does #{name} show #{bt_six(passkey)}? [Y/n] ")
  defp bt_answer(ctx, "RequestAuthorization", name, _args), do: bt_yes(ctx, "Pair with #{name}? [Y/n] ")

  defp bt_answer(ctx, "Cancel", _name, _args) do
    IO.puts(ctx, "The device cancelled pairing.")
    :ok
  end

  defp bt_answer(_ctx, _member, _name, _args), do: :no

  defp bt_six(n), do: n |> Integer.to_string() |> String.pad_leading(6, "0")

  defp bt_ask(ctx, prompt) do
    IO.write(ctx, prompt)

    case IO.read_line(ctx) do
      line when is_binary(line) -> String.trim(line)
      _ -> ""
    end
  end

  defp bt_yes(ctx, prompt), do: if(String.downcase(bt_ask(ctx, prompt)) in ["", "y", "yes"], do: :yes, else: :no)

  defp bt_installed(ctx) do
    if Lepton.Apps.installed?("bluetooth") do
      :ok
    else
      IO.puts(ctx, "Installing Bluetooth support (BlueZ: about 8 MB to download)...")

      case Lepton.Apps.install("bluetooth", &IO.puts(ctx, &1)) do
        :ok -> :ok
        {:error, reason} -> {:error, "couldn't install Bluetooth: #{reason}"}
      end
    end
  end

  # The service starts the daemons within a few seconds of the install.
  defp bt_ready(ctx) do
    if Lepton.Bluetooth.summary().adapter do
      :ok
    else
      Enum.find_value(1..20, fn i ->
        if i == 3, do: IO.puts(ctx, "Waiting for Bluetooth to start...")
        Process.sleep(500)
        if Lepton.Bluetooth.summary().adapter, do: :ok
      end) || {:error, if(Lepton.Bluetooth.summary().running, do: "no Bluetooth adapter (plug in a USB Bluetooth adapter; in UTM, pass it to the VM)", else: "Bluetooth didn't start (see /var/log/messages)")}
    end
  end

  defp bt_result(ctx, :ok, message) do
    IO.puts(ctx, message)
    0
  end

  defp bt_result(ctx, {:error, reason}, _), do: bt_error(ctx, reason)

  defp bt_error(ctx, reason) do
    IO.err(ctx, if(String.starts_with?(reason, "usage:"), do: reason, else: "bluetooth: #{reason}"))
    1
  end

  # -- users and sudo ------------------------------------------------------------------------

  defcmd "sudo", "run a command as root, after asking for your password",
    usage: "sudo [-S] [-u USER] COMMAND [ARG...] | sudo [-S] [-u USER] -i | -s | sudo -k | -v | -l" do
    sudo(args, ctx, %{})
  end

  defp sudo(["-S" | rest], ctx, o), do: sudo(rest, ctx, Map.put(o, :stdin, true))
  defp sudo(["-n" | rest], ctx, o), do: sudo(rest, ctx, Map.put(o, :noninteractive, true))
  defp sudo(["--" | rest], ctx, o), do: sudo_run(rest, ctx, o)
  defp sudo(["-u", name | rest], ctx, o), do: sudo(rest, ctx, Map.put(o, :user, name))
  defp sudo(["-u" <> name | rest], ctx, o) when name != "", do: sudo(rest, ctx, Map.put(o, :user, name))

  defp sudo(["-k" | _], ctx, _o) do
    Lepton.Users.sudo_reset(ctx.user)
    0
  end

  defp sudo(["-l" | _], ctx, _o) do
    if Lepton.Users.sudoer?(ctx.user),
      do: (IO.puts(ctx, "User #{ctx.user} may run any command as root (password asked every 5 minutes per terminal)."); 0),
      else: (IO.err(ctx, "User #{ctx.user} may not run sudo on #{Lepton.Sys.hostname()}."); 1)
  end

  defp sudo([flag | _], ctx, o) when flag in ["-v", "-i", "-s"] do
    with {:ok, root} <- sudo_auth(ctx, o),
         {:ok, target, as} <- sudo_target(root, o) do
      case flag do
        "-v" -> 0
        "-i" -> Lepton.Proc.as_user(ctx.pid, target.name, fn -> Lepton.Shell.interactive(Lepton.Users.as(root, target, login: true)) end)
        "-s" -> Lepton.Proc.as_user(ctx.pid, as.user, fn -> Lepton.Shell.interactive(as) end)
      end
    end
  end

  defp sudo(["-" <> _ = flag | _], ctx, _o) when flag != "-" do
    IO.err(ctx, "sudo: unknown option #{flag}\nusage: sudo [-S] [-u USER] COMMAND [ARG...] | sudo -i | -s | -k | -v | -l")
    1
  end

  defp sudo(cmd, ctx, o), do: sudo_run(cmd, ctx, o)

  defp sudo_run([], ctx, _o) do
    IO.err(ctx, "usage: sudo [-S] [-u USER] COMMAND [ARG...] | sudo -i | -s | -k | -v | -l")
    1
  end

  defp sudo_run([name | rest], ctx, o) do
    with {:ok, root} <- sudo_auth(ctx, o),
         {:ok, _target, as} <- sudo_target(root, o) do
      Lepton.Proc.as_user(ctx.pid, as.user, fn -> Lepton.Shell.Exec.exec(name, rest, %Lepton.Shell{ctx: as}) end)
    end
  end

  # Who the command runs as: root, or -u USER's account (a system account,
  # such as www-data, too: its home is made the first time).
  defp sudo_target(root, o) do
    case o[:user] do
      nil ->
        {:ok, Lepton.Users.get("root"), root}

      name ->
        case Lepton.Users.lookup(name) do
          nil ->
            IO.err(root, "sudo: unknown user #{name}")
            1

          target ->
            if target.name != "root", do: Lepton.Users.account_home(target)
            {:ok, target, Lepton.Users.as(root, target)}
        end
    end
  end

  # {:ok, root context} once the user's password checks out (or is fresh),
  # or the exit status to return.
  defp sudo_auth(ctx, o) do
    user = ctx.user
    terminal = ctx.tty || ctx.stdin
    root = Lepton.Users.as(ctx, Lepton.Users.get("root"))
    root = %{root | env: Map.merge(root.env, %{"SUDO_USER" => user, "SUDO_UID" => to_string((Lepton.Users.get(user) || %{uid: 0}).uid)})}

    cond do
      user == "root" ->
        {:ok, root}

      not Lepton.Users.sudoer?(user) ->
        IO.err(ctx, "sudo: #{user} is not allowed to run sudo (not in the sudo group).")
        1

      Lepton.Users.sudo_fresh?(user, terminal) ->
        {:ok, root}

      o[:noninteractive] ->
        IO.err(ctx, "sudo: a password is required")
        1

      true ->
        sudo_ask(ctx, o, user, terminal, root, 1)
    end
  end

  defp sudo_ask(ctx, _o, _user, _terminal, _root, 4) do
    IO.err(ctx, "sudo: 3 incorrect password attempts")
    1
  end

  defp sudo_ask(ctx, o, user, terminal, root, attempt) do
    prompt = "[sudo] password for #{user}: "

    answer =
      cond do
        o[:stdin] ->
          Elixir.IO.write(ctx.stderr, prompt)

          case IO.read_line(ctx.stdin) do
            line when is_binary(line) -> {:password, String.trim_trailing(line, "\n")}
            _ -> nil
          end

        # (or a touch of their security key: Lepton.SecurityKeys)
        ctx.tty ->
          Lepton.SecurityKeys.ask(ctx, user, prompt, "[sudo] password for #{user} (or touch your security key): ")

        true ->
          IO.err(ctx, "sudo: a terminal is required to read the password; use the -S option to read it from standard input")
          :no_terminal
      end

    cond do
      answer == :no_terminal -> 1
      answer == nil -> 1
      Lepton.SecurityKeys.verified?(user, answer) ->
        Lepton.Users.sudo_touch(user, terminal)
        Lepton.SecurityKeys.unlock_home(user, answer)
        {:ok, root}

      true ->
        Process.sleep(1000)
        IO.err(ctx, "Sorry, try again.")
        sudo_ask(ctx, o, user, terminal, root, attempt + 1)
    end
  end

  defcmd "su", "become another user (default root) in a new shell; exit or C-d returns",
    usage: "su [-|-l] [USER] [-c COMMAND]" do
    {login?, rest} =
      case args do
        [flag | rest] when flag in ["-", "-l", "--login"] -> {true, rest}
        rest -> {false, rest}
      end

    {command, rest} =
      case Enum.split_while(rest, &(&1 != "-c")) do
        {before, ["-c", cmd | _]} -> {cmd, before}
        {before, _} -> {nil, before}
      end

    name = List.first(rest) || "root"

    with %Lepton.Users{} = target <- Lepton.Users.lookup(name) || {:error, "su: user #{name} does not exist"},
         :ok <- su_auth(ctx, target) do
      if target.name != "root", do: Lepton.Users.account_home(target)
      new_ctx = Lepton.Users.as(ctx, target, login: login?)

      cond do
        command ->
          Lepton.Shell.run_string(command, cwd: new_ctx.cwd, env: new_ctx.env, stdin: ctx.stdin, stdout: ctx.stdout, stderr: ctx.stderr, tty: ctx.tty, user: target.name)

        ctx.tty == nil ->
          IO.err(ctx, "su: a terminal is required for a shell (use -c COMMAND)")
          1

        true ->
          # A new shell; when it exits (exit, C-d) we are back where we were.
          Lepton.Shell.interactive(new_ctx)
      end
    else
      {:error, msg} -> IO.err(ctx, msg); 1
    end
  end

  # Root may become anyone; others need the target's password (root has
  # none: use sudo su -).
  defp su_auth(%{user: "root"}, _target), do: :ok

  defp su_auth(_ctx, %{name: "root"}), do: {:error, "su: Authentication failure (root has no password; use: sudo su -)"}

  defp su_auth(_ctx, %{name: name} = target) when target.uid < 1000,
    do: {:error, "su: #{name} is a system account, with no password: sudo -u #{name} COMMAND (or sudo su - #{name})"}

  defp su_auth(ctx, target) do
    answer = if ctx.tty, do: Lepton.SecurityKeys.ask(ctx, target.name, "Password: ", "Password (or touch #{target.name}'s security key): "), else: nil

    if answer && Lepton.SecurityKeys.verified?(target.name, answer) do
      case Lepton.SecurityKeys.unlock_home(target.name, answer) do
        :ok -> :ok
        {:error, why} -> IO.err(ctx, "su: #{target.name}'s home is encrypted and still locked (#{why}): home unlock")
      end

      :ok
    else
      Process.sleep(1000)
      {:error, "su: Authentication failure"}
    end
  end

  defcmd "passwd", "change your password (root: anyone's)", usage: "passwd [--stdin] [USER]" do
    {opts, rest} = getopt(args, "")
    target = List.first(rest) || ctx.user
    stdin? = opts["stdin"] == true

    cond do
      target != ctx.user and ctx.user != "root" ->
        Lepton.Users.denied(ctx, "passwd #{target}")

      Lepton.Users.get(target) == nil or target == "root" ->
        IO.err(ctx, "passwd: user '#{target}' does not exist#{if target == "root", do: " (root has no password; use sudo)", else: ""}")
        1

      stdin? and ctx.user == "root" ->
        set_new_password(ctx, target, read_stdin_line(ctx), nil)

      ctx.tty == nil ->
        IO.err(ctx, "passwd: run it on a terminal (root may use --stdin)")
        1

      true ->
        current = if ctx.user == "root", do: nil, else: Lepton.Setup.read_secret(ctx, "Current password: ") || ""
        current_ok = ctx.user == "root" or Lepton.Users.verify(target, current)

        if current_ok do
          new = Lepton.Setup.read_secret(ctx, "New password: ")
          again = Lepton.Setup.read_secret(ctx, "Retype new password: ")
          if new == again, do: set_new_password(ctx, target, new, current), else: (IO.err(ctx, "passwd: the passwords don't match"); 1)
        else
          Process.sleep(1000)
          IO.err(ctx, "passwd: authentication failure")
          1
        end
    end
  end

  defcmd "security-key", "security keys (YubiKeys...) that log you in, and answer sudo and su, with a touch", usage: Lepton.SecurityKeys.CLI.usage() do
    Lepton.SecurityKeys.CLI.run(args, ctx)
  end

  defp read_stdin_line(ctx) do
    case IO.read_line(ctx.stdin) do
      line when is_binary(line) -> String.trim_trailing(line, "\n")
      _ -> nil
    end
  end

  # (an encrypted home's key is wrapped with the new password too: Lepton.Home)
  defp set_new_password(ctx, name, password, old) when is_binary(password) and byte_size(password) >= 4 do
    disk = Lepton.Users.set_password(name, password)
    IO.puts(ctx, "passwd: password updated for #{name}")

    case Lepton.Home.rewrap(name, old, password) do
      {:error, why} -> IO.err(ctx, "passwd: " <> why)
      _ -> :ok
    end

    case disk do
      {:error, why} -> (IO.err(ctx, "passwd: " <> why); 1)
      :ok -> 0
    end
  end

  defp set_new_password(ctx, _name, _password, _old) do
    IO.err(ctx, "passwd: use a password of at least 4 characters")
    1
  end

  defcmd "data", "the data partition: encrypt it where it is, who opens it, unlocking it over SSH at boot",
    usage: "data [status] | encrypt [--password-stdin] [USER] | cancel | add [--password-stdin] USER | remove USER | recovery | ssh on [--port PORT] | ssh off" do
    # (--port PORT as well as --port=PORT)
    args = Enum.chunk_while(args, nil, fn
      "--port", nil -> {:cont, :port}
      v, :port -> {:cont, "--port=" <> v, nil}
      a, nil -> {:cont, a, nil}
    end, fn nil -> {:cont, nil}; :port -> {:cont, "--port", nil} end)
    {opts, rest} = getopt(args, "")

    case rest do
      r when r in [[], ["status"]] -> data_status(ctx)
      [sub | _] when ctx.user != "root" -> Lepton.Users.denied(ctx, "data #{sub}")
      ["encrypt"] -> data_encrypt(ctx, ctx.env["SUDO_USER"], opts)
      ["encrypt", name] -> data_encrypt(ctx, name, opts)
      ["cancel"] -> data_result(ctx, Lepton.Persist.Convert.cancel(), "The data partition won't be encrypted at the next start.")
      ["add", name] -> data_add(ctx, name, opts)
      ["remove", name] -> data_remove(ctx, name)
      ["recovery"] -> data_recovery(ctx)
      ["ssh", "on"] -> data_ssh_on(ctx, opts)
      ["ssh", "off"] -> data_encrypted(ctx, fn -> data_result(ctx, Lepton.Persist.Crypt.ssh_off(), "Unlocking over SSH is off: only the consoles ask for the disk password.") end)
      _ -> (IO.err(ctx, "usage: data [status] | encrypt [USER] | cancel | add USER | remove USER | recovery | ssh on [--port PORT] | ssh off"); 2)
    end
  end

  defp data_status(ctx) do
    alias Lepton.Persist.{Convert, Crypt, UnlockSSH}
    dev = Crypt.device() || Lepton.Persist.data_partition()

    cond do
      not Lepton.Persist.installed?() ->
        IO.puts(ctx, "Lepton runs live (from the ISO): there is no data partition. lepton-install --encrypt installs one encrypted.")

      Crypt.active?() ->
        {:ok, h} = Crypt.current()
        IO.puts(ctx, "The data partition (#{dev}) is encrypted (AES-256-XTS).")
        IO.puts(ctx, "It opens with the password of: #{Enum.join(Enum.sort(Map.keys(h.users)), ", ")} (or the recovery key).")

        if UnlockSSH.enabled?(h) do
          {:ok, key} = UnlockSSH.host_key(h)
          IO.puts(ctx, "Unlocking over SSH at boot: on, port #{UnlockSSH.port(h)}, #{length(h.ssh_keys)} key#{if length(h.ssh_keys) == 1, do: "", else: "s"} (host key #{Lepton.SSH.fingerprint(Lepton.SSH.public(key))}).")
        else
          IO.puts(ctx, "Unlocking over SSH at boot: off (sudo data ssh on).")
        end

      Convert.scheduled?() ->
        IO.puts(ctx, "The data partition (#{dev}) isn't encrypted yet: it will be at the next start (sudo reboot), after the disk password. sudo data cancel: not after all.")

      true ->
        IO.puts(ctx, "The data partition (#{dev}) isn't encrypted. sudo data encrypt encrypts it where it is, at the next start.")
    end

    0
  end

  defp data_result(ctx, :ok, message), do: (IO.puts(ctx, message); 0)
  defp data_result(ctx, :none, _message), do: (IO.err(ctx, "data: the data partition isn't encrypted"); 1)
  defp data_result(ctx, {:error, why}, _message), do: (IO.err(ctx, "data: " <> why); 1)

  defp data_encrypted(ctx, fun) do
    if Lepton.Persist.Crypt.active?(), do: fun.(), else: (IO.err(ctx, "data: the data partition isn't encrypted (sudo data encrypt)"); 1)
  end

  # An account's password, asked and checked.
  defp data_password(ctx, name, opts) do
    case home_secret(ctx, opts, "#{name}'s password: ") do
      nil -> {:error, "a password is needed (on a terminal, or --password-stdin)"}
      pw -> if Lepton.Users.verify(name, pw), do: {:ok, pw}, else: (Process.sleep(1000); {:error, "that isn't #{name}'s password"})
    end
  end

  defp data_encrypt(ctx, nil, _opts), do: (IO.err(ctx, "data: name the account whose password will open the disk: sudo data encrypt USER"); 2)

  defp data_encrypt(ctx, name, opts) do
    alias Lepton.Persist.Convert

    with %Lepton.Users{} <- Lepton.Users.get(name) || {:error, "no user #{name}"},
         :ok <- if(Convert.scheduled?(), do: {:error, "it is scheduled already (sudo data cancel, to not)"}, else: Convert.check()),
         _ <- IO.puts(ctx, "Encrypting the data partition where it is: your files, accounts, apps and settings stay. It happens\nat the next start: Lepton asks for the disk password (#{name}'s), then rewrites the whole partition."),
         {:ok, password} <- data_password(ctx, name, opts),
         recovery = Lepton.Home.new_recovery_key(),
         :ok <- Convert.schedule(name, password, recovery) do
      IO.puts(ctx, "")
      IO.puts(ctx, Lepton.Installer.recovery_text(recovery, name, "The data partition will be encrypted at the next start."))

      IO.puts(ctx, """
      Restart to encrypt it (sudo reboot). It reads and writes the whole partition, a few
      minutes for every 10 GB: keep the power on (if it stops, the next start carries on).
      Copy what you can't lose somewhere else first. sudo data cancel: not after all.
      """)

      0
    else
      {:error, why} -> (IO.err(ctx, "data: " <> why); 1)
    end
  end

  defp data_add(ctx, name, opts) do
    data_encrypted(ctx, fn ->
      with %Lepton.Users{} <- Lepton.Users.get(name) || {:error, "no user #{name}"},
           {:ok, password} <- data_password(ctx, name, opts),
           :ok <- Lepton.Persist.Crypt.add(name, password) do
        Lepton.Persist.Crypt.refresh_ssh()
        IO.puts(ctx, "#{name}'s password opens the disk too.")
        0
      else
        {:error, why} -> (IO.err(ctx, "data: " <> why); 1)
        :none -> (IO.err(ctx, "data: the data partition isn't encrypted"); 1)
      end
    end)
  end

  defp data_remove(ctx, name) do
    data_encrypted(ctx, fn ->
      case Lepton.Persist.Crypt.remove(name) do
        :ok -> (IO.puts(ctx, "#{name}'s password no longer opens the disk."); 0)
        :none -> (IO.err(ctx, "data: #{name} doesn't open the disk, or is the last account that does (it would open with the recovery key only)"); 1)
        {:error, why} -> (IO.err(ctx, "data: " <> why); 1)
      end
    end)
  end

  defp data_recovery(ctx) do
    data_encrypted(ctx, fn ->
      recovery = Lepton.Home.new_recovery_key()

      data_result(ctx, Lepton.Persist.Crypt.new_recovery(recovery), """
      A new recovery key opens the disk (the old one no longer does):

          \e[1m#{recovery}\e[0m

      Write it down now and keep it apart from the computer: it isn't shown again.
      """)
    end)
  end

  defp data_ssh_on(ctx, opts) do
    alias Lepton.Persist.{Crypt, UnlockSSH}

    data_encrypted(ctx, fn ->
      {:ok, h} = Crypt.current()
      keys = Crypt.account_keys(Map.keys(h.users))

      port =
        case opts["port"] && Integer.parse(opts["port"]) do
          {p, ""} when p > 0 and p < 65_536 and p != 22 -> {:ok, p}
          nil -> {:ok, nil}
          _ -> {:error, "--port: a port number other than 22 (sshd's)"}
        end

      with {:ok, port} <- port,
           true <- keys != [] || {:error, "no SSH keys: put your public key in ~/.ssh/authorized_keys first (the accounts that open the disk: #{Enum.join(Map.keys(h.users), ", ")})"},
           :ok <- Crypt.set_ssh(keys, port),
           {:ok, h} <- Crypt.current(),
           {:ok, key} <- UnlockSSH.host_key(h) do
        IO.puts(ctx, """
        Unlocking over SSH is on. At the next starts, while Lepton waits for the disk password:

            ssh -p #{UnlockSSH.port(h)} #{hd(Enum.sort(Map.keys(h.users)))}@#{Lepton.Sys.hostname()}

        logs in with a key (#{length(keys)} of them, from ~/.ssh/authorized_keys: copied again at every
        start) and asks for it. Wired networks only. Its host key is its own, kept unencrypted:
            #{Lepton.SSH.fingerprint(Lepton.SSH.public(key))}
        """)

        0
      else
        {:error, why} -> (IO.err(ctx, "data: " <> why); 1)
        _ -> (IO.err(ctx, "data: the data partition isn't encrypted"); 1)
      end
    end)
  end

  defcmd "home", "encrypted homes: encrypt yours (it opens with your password when you log in), unlock, lock, decrypt",
    usage: "home [status] [USER] | encrypt [--size SIZE] [--password-stdin] [USER] | unlock [--password-stdin] [USER] | lock [USER] | decrypt [USER] | recovery [--password-stdin] [USER]" do
    # (--size SIZE as well as --size=SIZE)
    args = Enum.chunk_while(args, nil, fn
      "--size", nil -> {:cont, :size}
      v, :size -> {:cont, "--size=" <> v, nil}
      a, nil -> {:cont, a, nil}
    end, fn nil -> {:cont, nil}; :size -> {:cont, "--size", nil} end)
    {opts, rest} = getopt(args, "")

    case rest do
      [] -> home_status(ctx, ctx.user)
      ["status"] -> home_status(ctx, ctx.user)
      ["status", name] -> home_status(ctx, name)
      [sub | names] when sub in ~w(encrypt unlock lock decrypt recovery) and length(names) <= 1 -> home_do(ctx, sub, List.first(names) || ctx.user, opts)
      [name] -> home_status(ctx, name)
      _ -> (IO.err(ctx, "usage: home [status] [USER] | encrypt [--size SIZE] [USER] | unlock [USER] | lock [USER] | decrypt [USER] | recovery [USER]"); 2)
    end
  end

  defp home_status(ctx, name) do
    case Lepton.Users.get(name) do
      nil ->
        IO.err(ctx, "home: no user #{name}#{if name == "root", do: " (root's home isn't encrypted: it holds what Lepton needs at boot)", else: ""}")
        1

      _ ->
        s = Lepton.Home.status(name)

        cond do
          not s.encrypted ->
            IO.puts(ctx, "#{name}: not encrypted (home encrypt#{if name != ctx.user, do: " " <> name, else: ""}: kept encrypted, opened with the password)")

          s.unlocked ->
            IO.puts(ctx, "#{name}: encrypted, unlocked (#{Lepton.Home.mib(s.size)} image#{if s.used, do: ", #{Lepton.Home.mib(s.used)} used", else: ""})")

          true ->
            IO.puts(ctx, "#{name}: encrypted, locked (#{Lepton.Home.mib(s.size)} image; a login with the password unlocks it)")
        end

        # The image's room on the disk: what it takes, what it may still take, what is free.
        if s.encrypted && s.on_disk && s.avail do
          IO.puts(ctx, "  on the disk: #{Lepton.Home.mib(s.on_disk)} of #{Lepton.Home.mib(s.size)}; #{Lepton.Home.mib(s.avail)} free outside it")
        end

        if missing = s.encrypted && Lepton.Home.short(s) do
          IO.err(ctx, "home: warning: " <> Lepton.Home.short_text(name, s, missing))
        end

        0
    end
  end

  defp home_do(ctx, sub, name, opts) do
    user = Lepton.Users.get(name)

    cond do
      name != ctx.user and ctx.user != "root" -> Lepton.Users.denied(ctx, "home #{sub} #{name}")
      user == nil -> (IO.err(ctx, "home: no user #{name}"); 1)
      true -> home_run(ctx, sub, user, opts)
    end
  end

  defp home_secret(ctx, opts, prompt) do
    cond do
      opts["password-stdin"] -> read_stdin_line(ctx)
      ctx.tty -> Lepton.Setup.read_secret(ctx, prompt)
      true -> nil
    end
  end

  defp home_run(ctx, "encrypt", user, opts) do
    size = if opts["size"], do: Lepton.Home.parse_size(opts["size"]), else: {:ok, nil}

    with {:ok, size} <- (if size == :error, do: {:error, "--size: a size such as 8G or 500M"}, else: size),
         _ <- IO.puts(ctx, "Encrypting #{user.name}'s home: it is copied into an encrypted image, which opens with the password at each login.\nClose Firefox and the other programs using it first."),
         password when is_binary(password) <- home_secret(ctx, opts, "Password for #{user.name}: ") || {:error, "a password is needed (on a terminal, or --password-stdin)"},
         {:ok, recovery} <- Lepton.Home.encrypt(user, password, size: size) do
      say_recovery(ctx, user, recovery)
      0
    else
      {:error, why} -> (IO.err(ctx, "home: " <> why); 1)
    end
  end

  defp home_run(ctx, "unlock", user, opts) do
    if not Lepton.Home.encrypted?(user.name) do
      IO.err(ctx, "home: #{user.name}'s home isn't encrypted")
      1
    else
      secret = if Lepton.Home.unlocked?(user.name), do: "", else: home_secret(ctx, opts, "Password (or recovery key) for #{user.name}'s home: ")

      case secret && Lepton.Home.unlock(user.name, secret) do
        {:ok, :already} -> (IO.puts(ctx, "#{user.name}'s home is unlocked."); 0)
        {:ok, :password} -> (IO.puts(ctx, "#{user.name}'s home is unlocked."); 0)
        {:ok, :recovery} -> home_after_recovery(ctx, user, opts)
        {:error, why} -> (Process.sleep(1000); IO.err(ctx, "home: " <> why); 1)
        _ -> (IO.err(ctx, "home: a password is needed (on a terminal, or --password-stdin)"); 1)
      end
    end
  end

  defp home_run(ctx, "lock", user, _opts) do
    case Lepton.Home.lock(user.name) do
      :ok -> (IO.puts(ctx, "#{user.name}'s home is locked."); 0)
      {:error, why} -> (IO.err(ctx, "home: " <> why); 1)
    end
  end

  # A new recovery key (the old one stops opening the home): after the password, or the current key.
  defp home_run(ctx, "recovery", user, opts) do
    if not Lepton.Home.encrypted?(user.name) do
      IO.err(ctx, "home: #{user.name}'s home isn't encrypted")
      1
    else
      case home_secret(ctx, opts, "Password (or current recovery key) for #{user.name}'s home: ") do
        nil ->
          IO.err(ctx, "home: a password is needed (on a terminal, or --password-stdin)")
          1

        secret ->
          case Lepton.Home.new_recovery(user.name, secret) do
            {:ok, key} ->
              IO.puts(ctx, """

              New recovery key for #{user.name}'s home (write it down, keep it apart from this computer):

                  #{key}

              The old one no longer opens it.
              """)
              0

            {:error, why} ->
              Process.sleep(1000)
              IO.err(ctx, "home: " <> why)
              1
          end
      end
    end
  end

  defp home_run(ctx, "decrypt", user, _opts) do
    case Lepton.Home.decrypt(user.name) do
      :ok -> (IO.puts(ctx, "#{user.name}'s home isn't encrypted any more."); 0)

      {:ok, aside} ->
        IO.puts(ctx, "#{user.name}'s home isn't encrypted any more.")
        IO.puts(ctx, "Files written in its folder while it was locked (hidden while it was open) are in #{aside}.")
        0
      {:error, why} -> (IO.err(ctx, "home: " <> why); 1)
    end
  end

  defp say_recovery(ctx, user, recovery) do
    IO.puts(ctx, """

    Done: #{user.home} is encrypted, and unlocked now.

    Recovery key (write it down, keep it apart from this computer):

        #{recovery}

    It opens the home if the password is forgotten (home unlock). Without
    the password or this key, nothing in it can be read: not even root
    can reset it.
    """)
  end

  # Opened with the recovery key: from now on it opens with the account's password.
  defp home_after_recovery(ctx, user, opts) do
    IO.puts(ctx, "#{user.name}'s home is unlocked with the recovery key.")
    password = home_secret(ctx, opts, "#{user.name}'s account password, to open it with from now on: ")

    if password && Lepton.Users.verify(user.name, password) do
      Lepton.Home.rewrap(user.name, nil, password)
      IO.puts(ctx, "It opens with that password again.")
    else
      IO.err(ctx, "home: not the account's password: it still opens with the old one (or the recovery key)")
    end

    0
  end

  defcmd "useradd", "create a user account (and its home)", usage: "useradd [--sudo] [--encrypt] [-c FULL_NAME] [--password-stdin] NAME",
    aliases: ["adduser"], root: true do
    {opts, rest} = getopt(args, "c:")

    with [name] <- rest,
         password when is_binary(password) <-
           (if opts["password-stdin"], do: read_stdin_line(ctx), else: ctx.tty && Lepton.Setup.read_secret(ctx, "Password for #{name}: ")),
         {:ok, user} <- Lepton.Users.create(name, password, gecos: opts["c"] || name, sudo: opts["sudo"] == true) do
      Lepton.Users.sync_etc()
      Lepton.Bridge.ensure(user)
      IO.puts(ctx, "Created #{user.name} (uid #{user.uid}, home #{user.home})#{if opts["sudo"], do: ", allowed to use sudo", else: ""}.")

      # (--encrypt: its home kept encrypted, opened with the password: Lepton.Home)
      if opts["encrypt"] do
        case Lepton.Home.encrypt(user, password) do
          {:ok, recovery} -> (say_recovery(ctx, user, recovery); 0)
          {:error, why} -> (IO.err(ctx, "useradd: the home isn't encrypted: " <> why); 1)
        end
      else
        0
      end
    else
      {:error, msg} -> IO.err(ctx, "useradd: " <> msg); 1
      _ -> IO.err(ctx, "usage: useradd [--sudo] [--encrypt] [-c FULL_NAME] [--password-stdin] NAME (asks for the password on a terminal)"); 2
    end
  end

  defcmd "userdel", "delete a user account", usage: "userdel [-r] NAME", aliases: ["deluser"], root: true do
    {opts, rest} = getopt(args, "r")

    case rest do
      [name] ->
        case Lepton.Users.delete(name, remove_home: opts["r"] == true) do
          :ok ->
            Lepton.Users.sync_etc()
            IO.puts(ctx, "Deleted #{name}#{if opts["r"], do: " and its home", else: ""}.")
            # (the last account that opens an encrypted disk: kept, or only the recovery key would)
            if Lepton.Persist.Crypt.slot?(name), do: IO.err(ctx, "userdel: #{name}'s password still opens the disk: sudo data add USER (another account), then sudo data remove #{name}")
            0

          {:error, msg} -> IO.err(ctx, "userdel: " <> msg); 1
        end

      _ ->
        IO.err(ctx, "usage: userdel [-r] NAME")
        2
    end
  end

  defcmd "credits", "who made Lepton", usage: "credits" do
    IO.puts(ctx, Lepton.credits())
    0
  end
end
