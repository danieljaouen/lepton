defmodule Lepton.Kmod do
  @moduledoc """
  Kernel module management (`modprobe`, `lsmod`, `rmmod`).

  Dependency resolution reads `modules.dep` the same way kmod does; the final
  `finit_module(2)` goes through `Lepton.Sys.insmod/2`.

  There is no udev: `load_for_hardware/0` matches the `modalias` of every
  USB, SDIO, PCI, platform, I2C, SPI, HID, virtio, MIPI DSI and SPMI device against
  `modules.alias` and loads the drivers, which is how Wi-Fi adapters
  (including ones plugged in later), SD card slots, card readers, sound
  cards, keyboards and mice that need their own HID driver (Apple,
  Logitech receivers, touchpads) and laptops' built-in I2C touchpads get
  theirs. A driver can bring more devices (an I2C controller's driver
  finds the touchpad on its bus, whose HID device then wants
  hid-multitouch), so it looks again until nothing new loads.
  """

  def modules_dir do
    Path.join("/lib/modules", Lepton.Sys.kernel_release())
  end

  def deps do
    case File.read(Path.join(modules_dir(), "modules.dep")) do
      {:ok, text} ->
        for line <- String.split(text, "\n", trim: true), into: %{} do
          [mod, rest] = String.split(line, ":", parts: 2)
          {mod, String.split(rest)}
        end

      _ ->
        %{}
    end
  end

  def normalize(name), do: name |> Path.basename() |> String.replace(~r/\.ko.*$/, "") |> String.replace("-", "_")

  def loaded do
    case File.read("/proc/modules") do
      {:ok, text} ->
        for line <- String.split(text, "\n", trim: true) do
          [name, size, refs, users | _] = String.split(line) ++ ["", "", ""]
          %{name: name, size: String.to_integer(size), refs: refs, used_by: String.trim(users, ",") |> String.replace("-", "")}
        end

      _ ->
        []
    end
  end

  def loaded?(name), do: Enum.any?(loaded(), &(&1.name == normalize(name)))

  def builtin?(name) do
    case File.read(Path.join(modules_dir(), "modules.builtin")) do
      {:ok, text} -> text |> String.split("\n") |> Enum.any?(&(normalize(&1) == normalize(name)))
      _ -> false
    end
  end

  @doc "Load a module and its dependencies. Returns :ok or {:error, reason}."
  def modprobe(name, params \\ []) do
    deps = deps()
    by_name = Map.new(Map.keys(deps), &{normalize(&1), &1})
    target = normalize(name)

    cond do
      loaded?(target) or builtin?(target) ->
        :ok

      path = by_name[target] ->
        # modules.dep lists dependencies so that the last one must load first.
        order = Enum.reverse(deps[path]) ++ [path]

        Enum.reduce_while(order, :ok, fn mod, :ok ->
          if loaded?(mod) do
            {:cont, :ok}
          else
            args = if mod == path, do: params, else: []
            announce(normalize(mod))

            case Lepton.Sys.insmod(Path.join(modules_dir(), mod), args) do
              :ok -> {:cont, :ok}
              {:error, msg} -> if msg =~ "exists", do: {:cont, :ok}, else: {:halt, {:error, "#{mod}: #{msg}"}}
            end
          end
        end)

      true ->
        {:error, "module #{name} not found in #{modules_dir()}"}
    end
  end

  def rmmod(name) do
    case Lepton.Sys.shim("rmmod", [normalize(name)]) do
      {_, 0} -> :ok
      {out, _} -> {:error, String.trim(out)}
    end
  end

  # (mipi-dsi: panels behind a display controller's DSI link, as a
  # MacBook Pro's Touch Bar is)
  # spmi: a Mac's PMIC, whose nvmem cells (apple_nvmem_spmi) the SMC's
  # reboot driver waits for: without it, reboot and poweroff had no Mac
  # handler, and the Wi-Fi sometimes didn't come back after a reboot.
  # auxiliary: devices drivers make for parts of themselves, as gpiolib
  # does (Linux 7.x) for a GPIO several devices share: a MacBook Pro's
  # four speaker amplifiers share their shutdown line, and wait for
  # gpio-shared-proxy, without which there is no speakers' sound card.
  @hotplug_buses ~w(usb sdio pci platform i2c spi hid virtio mipi-dsi spmi auxiliary)
  # Platform, I2C and SPI devices' aliases are by name, by device tree
  # compatible string (of:) or by ACPI ID (acpi:, as laptops describe
  # their I2C controllers and HID-over-I2C touchpads: PNP0C50).
  @alias_prefixes ~w(usb sdio pci platform i2c spi of acpi hid virtio auxiliary)

  @doc """
  Load the drivers for USB, SDIO, PCI, platform, I2C, SPI, HID, virtio, MIPI DSI and SPMI
  devices present now, again for the devices those drivers bring (up to
  `rounds` times). Returns the modules loaded.
  """
  def load_for_hardware(rounds \\ 4) do
    table = alias_table()
    load_rounds(table, rounds, [], MapSet.new())
  end

  defp load_rounds(_table, 0, loaded, _tried), do: loaded

  defp load_rounds(table, rounds, loaded, tried) do
    wanted =
      device_aliases()
      |> Enum.flat_map(&modules_for(&1, table))
      |> Enum.uniq()
      |> Enum.reject(&(MapSet.member?(tried, &1) or loaded?(&1) or held_back?(&1)))

    case Enum.filter(wanted, &(modprobe(&1) == :ok)) do
      [] ->
        loaded

      new ->
        # Devices a driver finds appear as it probes; give them a moment.
        Process.sleep(200)
        load_rounds(table, rounds - 1, loaded ++ new, MapSet.union(tried, MapSet.new(wanted)))
    end
  end

  # UAS in QEMU: drives use usb-storage there (Lepton.USB.Storage). On a
  # Mac, the drivers Lepton.Asahi keeps out of these rounds. Anywhere, the
  # ones the kernel command line turns away (module_blacklist=a,b, as the
  # kernel itself does, or modprobe.blacklist=a,b).
  defp held_back?(mod) do
    (mod == "uas" and Lepton.Sys.qemu?()) or mod in blacklist(Lepton.Sys.cmdline()) or
      (mod in Lepton.Asahi.held_back() and Lepton.Asahi.mac?())
  end

  @doc "The modules a kernel command line blacklists (`module_blacklist=a,b`, `modprobe.blacklist=a,b`), normalized."
  def blacklist(cmdline) do
    for word <- String.split(cmdline),
        [key, list] <- [String.split(word, "=", parts: 2)],
        key in ["module_blacklist", "modprobe.blacklist"],
        mod <- String.split(list, ",", trim: true),
        uniq: true,
        do: normalize(mod)
  end

  @doc """
  Have `fun` told each module's name just before it loads (nil: no one).
  A verbose boot shows them, so a driver that hangs the machine is the
  last name on the screen.
  """
  def announce_with(nil), do: :persistent_term.erase({__MODULE__, :announce})
  def announce_with(fun) when is_function(fun, 1), do: :persistent_term.put({__MODULE__, :announce}, fun)

  defp announce(mod) do
    case :persistent_term.get({__MODULE__, :announce}, nil) do
      nil -> :ok
      fun -> fun.(mod)
    end
  end

  @doc """
  The `modalias` of every device on the buses above (`/sys/bus`). A bus
  whose devices have no `modalias` file (mipi-dsi: a MacBook Pro's Touch
  Bar panel) has it in their `uevent` (`MODALIAS=`).
  """
  def device_aliases(sys \\ "/sys/bus") do
    for bus <- @hotplug_buses,
        dir <- Path.wildcard(Path.join([sys, bus, "devices", "*"])),
        alias = modalias(dir),
        alias != nil,
        uniq: true,
        do: alias
  end

  defp modalias(dir) do
    case File.read(Path.join(dir, "modalias")) do
      {:ok, text} ->
        if String.trim(text) != "", do: String.trim(text)

      _ ->
        with {:ok, text} <- File.read(Path.join(dir, "uevent")),
             [_, alias] <- Regex.run(~r/^MODALIAS=(.+)$/m, text) do
          String.trim(alias)
        else
          _ -> nil
        end
    end
  end

  @doc "Modules whose aliases match a device's `modalias`."
  def modules_for(modalias, table) do
    for {re, mod} <- table, Regex.match?(re, modalias), uniq: true, do: mod
  end

  @doc "`modules.alias` as `[{regex, module}]` (cached per kernel)."
  def alias_table do
    key = {__MODULE__, :aliases, modules_dir()}

    case :persistent_term.get(key, nil) do
      nil ->
        table =
          case File.read(Path.join(modules_dir(), "modules.alias")) do
            {:ok, text} -> parse_aliases(text)
            _ -> []
          end

        :persistent_term.put(key, table)
        table

      table ->
        table
    end
  end

  def parse_aliases(text) do
    for line <- String.split(text, "\n"),
        ["alias", pattern, mod] <- [String.split(line)],
        # (ACPI's are written acpi*:ID:*)
        (pattern |> String.split(":", parts: 2) |> hd() |> String.trim_trailing("*")) in @alias_prefixes,
        do: {glob_regex(pattern), normalize(mod)}
  end

  # fnmatch(3) patterns as used in modules.alias: `*`, `?` and `[...]`.
  defp glob_regex(pattern) do
    body =
      Regex.split(~r/(\*|\?|\[[^\]]*\])/, pattern, include_captures: true, trim: true)
      |> Enum.map_join(fn
        "*" -> ".*"
        "?" -> "."
        "[" <> _ = set -> set
        text -> Regex.escape(text)
      end)

    Regex.compile!("\\A" <> body <> "\\z")
  end
end
