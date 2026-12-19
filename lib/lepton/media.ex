defmodule Lepton.Media do
  @moduledoc """
  Plug-and-play storage: USB drives and sticks, SD cards (in a slot or a
  USB card reader), mounted when they appear and unmounted when they go.

  This GenServer (started at boot) looks at `/sys/class/block` every
  second. A partition on a USB or MMC (SD) device, or such a device with
  no partition table, is probed (`Lepton.Media.FS`: FAT, exFAT, NTFS,
  ext2/3/4, ISO 9660) and mounted at `/media/LABEL` (its label, else its
  device name). FAT, exFAT and NTFS have no owners or permissions, so
  everyone may write to them.

    * **Removed** without ejecting: the mount is detached and its
      directory removed. Writes not yet on the device are lost, so...
    * **Eject** first (`eject/1`, the `eject` command): it syncs and
      unmounts, so it is safe to unplug, and it isn't mounted again
      until it is plugged in again. A USB disk is also detached from
      the system (`detachable?/1`), but not a card reader's or a
      stick's (removable media): detaching would take the reader away,
      and the next card put in it would never appear. A card taken out
      and put back (it leaves the reader empty, its device's size 0)
      is mounted again, as is a drive unmounted by hand once it is
      plugged in again.

  Card readers keep their device when the card comes out, so the kernel
  is asked to check them for a card every two seconds.

  Lepton's own disk (the one holding `LEPTON-DATA`) is never touched.

  A virtual machine's **shared folders** (UTM's "Shared Directory" in
  VirtFS mode, QEMU's `-virtfs`: 9p over virtio) are mounted the same
  way, at `/media/TAG` (UTM's tag is `share`), and unmounted when they
  go; `eject` unmounts one until the machine starts again. A Mac's drive
  that its USB passthrough can't hand to the VM can be shared this way.
  """

  use GenServer
  require Logger

  alias Lepton.Media.{FS, Repair}
  alias Lepton.Sys

  @root "/media"
  @tick 1_000

  @options %{
    # (utf8: FAT's own UTF-8 names, without the nls_utf8 module, which the
    # Asahi kernel lacks; exFAT and NTFS take iocharset=utf8 without it)
    "vfat" => "utf8,umask=000,flush",
    "exfat" => "iocharset=utf8,umask=000",
    "ntfs3" => "iocharset=utf8,umask=000",
    "iso9660" => "ro"
  }

  @modules %{
    "vfat" => ~w(nls_cp437 nls_utf8 nls_ascii vfat),
    "exfat" => ~w(nls_utf8 exfat),
    "ntfs3" => ~w(nls_utf8 ntfs3),
    "ext4" => ~w(ext4),
    "iso9660" => ~w(isofs)
  }

  # -- block devices ----------------------------------------------------------------------------

  @doc """
  Every block device: `%{name, disk, partition?, bus, size, disk_size, seq, removable}`,
  disks before their partitions. `bus` is `:usb`, `:mmc` or `nil`.
  """
  def block_devices(sys \\ "/sys/class/block") do
    case File.ls(sys) do
      {:ok, names} ->
        names
        |> Enum.reject(&(&1 =~ ~r/^(loop|ram|zram|dm-)|boot\d+$|rpmb$/))
        |> Enum.map(&block_device(sys, &1))
        |> Enum.sort_by(&{&1.disk, &1.partition?, natural(&1.name)})

      _ ->
        []
    end
  end

  defp block_device(sys, name) do
    dir = Path.join(sys, name)
    link = case File.read_link(dir) do
      {:ok, l} -> l
      _ -> ""
    end

    partition? = File.exists?(Path.join(dir, "partition"))
    disk = if partition?, do: link |> Path.dirname() |> Path.basename(), else: name

    %{
      name: name,
      disk: disk,
      partition?: partition?,
      bus: cond do
        link =~ "/usb" -> :usb
        link =~ "/mmc" -> :mmc
        true -> nil
      end,
      size: read_int(Path.join(dir, "size")) * 512,
      # (a card reader's disk is size 0 while it is empty; its diskseq goes
      # up each time the kernel sees the card change)
      disk_size: read_int(Path.join([sys, disk, "size"])) * 512,
      seq: read_int(Path.join([sys, disk, "diskseq"])),
      removable: read_int(Path.join([sys, disk, "removable"])) == 1
    }
  end

  defp natural(name), do: Regex.split(~r/(\d+)/, name, include_captures: true) |> Enum.map(&(Integer.parse(&1) |> then(fn {n, ""} -> n; _ -> &1 end)))

  defp read_int(path) do
    with {:ok, text} <- File.read(path), {n, _} <- Integer.parse(String.trim(text)), do: n, else: (_ -> 0)
  end

  @doc """
  The devices to mount: filesystems on USB and SD devices (partitions, or
  the whole device when it has none), not on Lepton's own disk.
  """
  def candidates(devices, own_disk) do
    with_parts = MapSet.new(for d <- devices, d.partition?, do: d.disk)

    Enum.filter(devices, fn d ->
      d.bus in [:usb, :mmc] and d.size > 0 and Map.get(d, :disk_size, d.size) > 0 and d.disk != own_disk and (d.partition? or not MapSet.member?(with_parts, d.name))
    end)
  end

  @doc "Where a filesystem is mounted: `/media/LABEL`, or `/media/NAME`; `taken` are directories in use."
  def mount_point(label, name, taken) do
    base =
      # (no hidden directories: leading dots go too)
      case label && label |> String.replace(~r/[^A-Za-z0-9._-]+/, "_") |> String.replace(~r/^[._]+|_+$/, "") do
        x when x in [nil, ""] -> name
        safe -> safe
      end

    Stream.iterate(1, &(&1 + 1))
    |> Stream.map(&if(&1 == 1, do: Path.join(@root, base), else: Path.join(@root, "#{base}-#{&1}")))
    |> Enum.find(&(&1 not in taken))
  end

  @doc "What is mounted now: `[%{device, dir, type, label}]` (also read by the classic desktop)."
  def mounted, do: :persistent_term.get({__MODULE__, :mounted}, [])

  @doc "Unmount (and for a USB drive, detach) a device, a disk's partitions, or a mount point."
  def eject(target), do: GenServer.call(__MODULE__, {:eject, target}, 60_000)

  @doc """
  Hold disk `disk` (`sdb`) while it's written (`Lepton.Burn`): its
  filesystems unmounted (it stays attached) and not mounted again until
  `release/1`. `:ok` or `{:error, message}`.
  """
  def hold(disk), do: call({:hold, disk})

  @doc "Mount a held disk's filesystems again, as when it was plugged in."
  def release(disk), do: call({:release, disk})

  @doc "Unmount what's mounted from `disk` and detach it: safe to unplug. `:ok` or `{:error, message}`."
  def detach(disk), do: call({:detach, disk})

  # (no media manager, as in tests: nothing is mounted, so nothing to do)
  defp call(msg), do: if(Process.whereis(__MODULE__), do: GenServer.call(__MODULE__, msg, 60_000), else: :ok)

  @doc "The disk Lepton runs from (`sda`), or nil."
  def own_disk, do: own_disk(block_devices())

  # -- the manager ----------------------------------------------------------------------------------

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    if Sys.native?() do
      # Card readers: look for a card every two seconds.
      File.write("/sys/module/block/parameters/events_dfl_poll_msecs", "2000")
      send(self(), :tick)
    end

    {:ok, %{mounts: %{}, skip: MapSet.new(), repairing: %{}, held: MapSet.new(), shares: %{}, share_skip: MapSet.new()}}
  end

  @impl true
  def handle_info(:tick, st) do
    Process.send_after(self(), :tick, @tick)
    {:noreply, scan(st)}
  end

  # A drive's repair (`Lepton.Media.Repair`) is done: now it's mounted.
  def handle_info({:repaired, name, type, label, result}, st) do
    st = %{st | repairing: Map.delete(st.repairing, name)}

    note =
      case result do
        {:repaired, _} -> "repaired"
        {:clean, _} -> "checked: nothing wrong"
        {:failed, _} -> "couldn't be fully repaired"
        _ -> nil
      end

    if note do
      body = if match?({:failed, _}, result), do: "What the repair said is in /var/log/messages.", else: "Mounting it now."
      notice("#{label || name}: #{note}", body)
    end
    {:noreply, st |> mount_now(name, type, label, note) |> publish()}
  end

  # (the repair's process ended; its result came first, unless it crashed: then mounted as it is)
  def handle_info({:DOWN, _ref, :process, pid, reason}, st) when reason != :normal do
    case Enum.find(st.repairing, fn {_, p} -> p == pid end) do
      {name, _} -> handle_info({:repaired, name, elem(FS.probe("/dev/" <> name), 0), elem(FS.probe("/dev/" <> name), 1), {:failed, inspect(reason)}}, st)
      nil -> {:noreply, st}
    end
  end

  def handle_info(_msg, st), do: {:noreply, st}

  @impl true
  def handle_call({:eject, target}, _from, st) do
    target = String.replace_prefix(target, "/dev/", "")

    hits =
      Enum.filter(st.mounts, fn {dev, m} ->
        dev == target or m.dir == target or String.starts_with?(target, m.dir <> "/") or disk_of(dev) == target
      end)

    share = Enum.find(Map.get(st, :shares, %{}), fn {tag, dir} -> target in [tag, dir] or String.starts_with?(target, dir <> "/") end)

    cond do
      share != nil -> eject_share(st, share)
      hits == [] -> {:reply, {:error, "#{target}: not a mounted drive (see lsblk)"}, st}
      true -> eject_drives(st, hits)
    end
  end

  def handle_call({:hold, disk}, _from, st) do
    case unmount_disk(st, disk) do
      {:ok, st} -> {:reply, :ok, publish(%{st | held: MapSet.put(held(st), disk)})}
      {:error, msg, st} -> {:reply, {:error, msg}, publish(st)}
    end
  end

  # (what was skipped on it, unmounted by hand or by the hold, is looked at afresh)
  def handle_call({:release, disk}, _from, st) do
    skip = MapSet.reject(st.skip, fn {name, _} -> disk_of(name) == disk or String.starts_with?(name, disk) end)
    {:reply, :ok, %{st | held: MapSet.delete(held(st), disk), skip: skip}}
  end

  def handle_call({:detach, disk}, _from, st) do
    Sys.shim("sync", [])

    case unmount_disk(st, disk) do
      {:ok, st} ->
        detach_disk(disk)
        Logger.info("media: detached #{disk}")
        {:reply, :ok, publish(%{st | held: MapSet.delete(held(st), disk)})}

      {:error, msg, st} ->
        {:reply, {:error, msg}, publish(st)}
    end
  end

  defp eject_drives(st, hits) do
    Sys.shim("sync", [])

    Enum.reduce_while(hits, {:ok, st}, fn {dev, m}, {:ok, st} ->
      # (Wikipedia is read from it: let go of)
      Lepton.Wikipedia.release(m.dir)

      case Sys.umount(m.dir) do
        :ok ->
          File.rmdir(m.dir)
          Logger.info("media: ejected #{dev} (#{m.dir})")
          {:cont, {:ok, %{st | mounts: Map.delete(st.mounts, dev), skip: MapSet.put(st.skip, skip_key(dev))}}}

        {:error, reason} ->
          {:halt, {:error, "#{m.dir}: #{reason} (is a program using it? cd out of it)", st}}
      end
    end)
    |> case do
      {:ok, st} ->
        disks = hits |> Enum.map(&disk_of(elem(&1, 0))) |> Enum.uniq()
        for disk <- disks, do: detach_disk(disk)
        {:reply, {:ok, Enum.map(hits, &elem(&1, 1).dir)}, publish(st)}

      {:error, msg, st} ->
        {:reply, {:error, msg}, publish(st)}
    end
  end

  defp held(st), do: Map.get(st, :held, MapSet.new())

  # A USB disk is detached from the system (safe to unplug: written out,
  # its device gone, spun down), unless its media are removable.
  defp detach_disk(disk) do
    delete = "/sys/block/#{disk}/device/delete"
    if detachable?(disk) and File.exists?(delete), do: File.write(delete, "1")
  end

  @doc """
  May `disk` be detached when it is ejected? Not when its media are
  removable (`/sys/block/DISK/removable`): a card reader (an SD slot that
  is a USB reader inside, as on a Mac's dongle or hub) would go with it,
  and the next card put in would never appear until the reader itself
  was plugged in again. USB sticks say the same and are left too: they
  are written out and unmounted, safe to pull out all the same.
  """
  def detachable?(disk, sys \\ "/sys/block"), do: read_int(Path.join([sys, disk, "removable"])) != 1

  # Unmount every filesystem mounted from `disk` (its partitions, or it).
  defp unmount_disk(st, disk) do
    st.mounts
    |> Enum.filter(fn {dev, _} -> dev == disk or disk_of(dev) == disk end)
    |> Enum.reduce_while({:ok, st}, fn {dev, m}, {:ok, st} ->
      # (Wikipedia is read from it: let go of)
      Lepton.Wikipedia.release(m.dir)

      case Sys.umount(m.dir) do
        :ok ->
          File.rmdir(m.dir)
          {:cont, {:ok, %{st | mounts: Map.delete(st.mounts, dev), skip: MapSet.put(st.skip, skip_key(dev))}}}

        {:error, reason} ->
          {:halt, {:error, "#{m.dir}: #{reason} (is a program using it? cd out of it)", st}}
      end
    end)
  end

  defp disk_of(dev) do
    case Enum.find(block_devices(), &(&1.name == dev)) do
      %{disk: disk} -> disk
      nil -> dev
    end
  end

  @doc """
  The devices of `devices` that hold something, as `{name, seq}` (`seq`:
  its disk's diskseq): a card reader keeps its device when the card comes
  out, empty (size 0), and the kernel counts each change of card. An
  ejected (skipped) card that goes, or is swapped for another, may be
  mounted when it is back.
  """
  def present(devices), do: MapSet.new(for d <- devices, d.size > 0 and Map.get(d, :disk_size, d.size) > 0, do: {d.name, d.seq})

  @doc """
  Has device `name` gone from `present` (`present/1`): pulled out, or a
  reader's card taken out? Whatever its disk's sequence number.
  """
  def gone?(present, name), do: not Enum.any?(present, &(elem(&1, 0) == name))

  # What is skipped (ejected, unmounted by hand, not mountable): the device
  # with its disk's sequence number, so another card in the reader isn't.
  defp skip_key(name) do
    case Enum.find(block_devices(), &(&1.name == name)) do
      %{seq: seq} -> {name, seq}
      nil -> {name, 0}
    end
  end

  # The kernel sees a card come out of a reader, or go in, only when its
  # disk is opened (other systems' udisks opens it every two seconds):
  # each removable USB or SD disk with nothing mounted is opened and
  # closed (without a card the open fails, and that is enough).
  defp poke_readers(devices, st) do
    busy = MapSet.new(Map.keys(st.mounts), &disk_of/1) |> MapSet.union(held(st))

    poked =
      for d <- devices, not d.partition?, d.removable, d.bus in [:usb, :mmc], not MapSet.member?(busy, d.name) do
        with {:ok, f} <- :file.open(~c"/dev/" ++ String.to_charlist(d.name), [:read, :raw, :binary]), do: :file.close(f)
      end

    if poked == [], do: devices, else: block_devices()
  end

  defp scan(st) do
    devices = block_devices()
    devices = if Sys.native?(), do: poke_readers(devices, st), else: devices
    present = present(devices)
    mounts = Sys.mounts()
    mounted_devs = MapSet.new(mounts, &String.replace_prefix(&1.device, "/dev/", ""))
    mounted_dirs = MapSet.new(mounts, & &1.dir)

    # Pulled out: detach what was mounted. Unmounted by hand: leave it.
    st =
      Enum.reduce(st.mounts, st, fn {dev, m}, st ->
        cond do
          gone?(present, dev) ->
            Sys.umount(m.dir, lazy: true)
            File.rmdir(m.dir)
            Logger.warning("media: #{dev} was removed without ejecting (#{m.dir})")
            %{st | mounts: Map.delete(st.mounts, dev)}

          not MapSet.member?(mounted_dirs, m.dir) ->
            File.rmdir(m.dir)
            %{st | mounts: Map.delete(st.mounts, dev), skip: MapSet.put(st.skip, skip_key(dev))}

          true ->
            st
        end
      end)

    st = %{st | skip: MapSet.intersection(st.skip, present)}
    own = own_disk(devices)

    devices
    |> candidates(own)
    # (a held disk is being written: not mounted)
    |> Enum.reject(&MapSet.member?(Map.get(st, :held, MapSet.new()), &1.disk))
    |> Enum.reject(&(Map.has_key?(st.mounts, &1.name) or Map.has_key?(st.repairing, &1.name) or MapSet.member?(st.skip, {&1.name, &1.seq}) or MapSet.member?(mounted_devs, &1.name)))
    |> Enum.reduce(st, &automount(&2, &1))
    |> scan_shares(mounted_dirs)
    |> publish()
  end

  @doc "Of `devices` (`block_devices/0`), the disk Lepton runs from (its data partition's), or nil."
  def own_disk(devices) do
    case Lepton.Persist.data_partition() do
      "/dev/" <> part -> Enum.find_value(devices, &(&1.name == part && &1.disk))
      _ -> nil
    end
  end

  defp automount(st, dev) do
    path = "/dev/" <> dev.name

    case FS.probe(path) do
      {nil, _} ->
        # Nothing we can mount (or the device node isn't there yet: try again).
        if File.exists?(path) do
          not_mounted(dev.name, nil)
          %{st | skip: MapSet.put(st.skip, {dev.name, dev.seq})}
        else
          st
        end

      {type, _} when not is_map_key(@modules, type) ->
        # A filesystem Lepton knows but doesn't mount (APFS, LUKS, ...).
        not_mounted(dev.name, type)
        %{st | skip: MapSet.put(st.skip, {dev.name, dev.seq})}

      {type, label} ->
        # Left unclean (pulled out without ejecting, a power cut): repaired
        # first, in the background, then mounted (handle_info/2).
        if Repair.dirty?(type, path) == true and Repair.available?(type) do
          me = self()
          notice("#{label || dev.name} wasn't ejected safely", "Checking and repairing it before it's mounted.")
          {pid, _} = spawn_monitor(fn -> send(me, {:repaired, dev.name, type, label, Repair.repair(type, path)}) end)
          %{st | repairing: Map.put(st.repairing, dev.name, pid)}
        else
          mount_now(st, dev.name, type, label, nil)
        end
    end
  end

  defp mount_now(st, name, type, label, repaired) do
    path = "/dev/" <> name
    Enum.each(@modules[type], &Lepton.Kmod.modprobe/1)
    dir = mount_point(label, name, Enum.map(st.mounts, &elem(&1, 1).dir))
    File.mkdir_p!(dir)
    ro = Enum.join(Enum.reject([@options[type], "ro"], &is_nil/1), ",")

    # A filesystem the kernel won't write: NTFS that wasn't put away
    # cleanly is repaired (ntfsfix) and tried again; one it still won't
    # (Windows left it hibernated, say) is mounted read-only.
    {result, repaired} =
      case Sys.mount(type, path, dir, @options[type]) do
        :ok ->
          {:ok, repaired}

        {:error, _} when type == "ntfs3" ->
          fixed = Repair.available?(type) && match?({:repaired, _}, Repair.repair(type, path))

          case fixed && Sys.mount(type, path, dir, @options[type]) do
            :ok -> {:ok, "repaired"}
            _ -> {Sys.mount(type, path, dir, ro), repaired}
          end

        {:error, _} ->
          {Sys.mount(type, path, dir, ro), repaired}
      end

    case result do
      :ok ->
        Logger.info("media: #{name} (#{type}#{if label, do: " \"#{label}\""}) mounted at #{dir}#{if repaired, do: " (#{repaired})"}")
        put_in(st.mounts[name], %{dir: dir, type: type, label: label, repaired: repaired})

      {:error, reason} ->
        File.rmdir(dir)
        Logger.warning("media: cannot mount #{name} (#{type}): #{reason}")
        %{st | skip: MapSet.put(st.skip, skip_key(name))}
    end
  end

  # A desktop notification from "Drives" (sent, not called: Photon may be busy).
  defp notice(title, body \\ "") do
    if pid = Process.whereis(Lepton.Photon), do: send(pid, {:notify, title, [app: "Drives", body: body], nil})
  end

  # Why a drive isn't mounted, said once when it appears: in the log, and
  # as a notice on the desktop if it is running.
  defp not_mounted(name, type) do
    text = not_mounted_message(name, type)
    Logger.warning("media: " <> text)
    notice(text)
  end

  @doc false
  def not_mounted_message(name, type) do
    case type do
      t when t in ["apfs", "hfsplus"] ->
        what = if t == "apfs", do: "APFS", else: "HFS+ (Mac OS Extended)"
        "#{name} isn't mounted: it's #{what}, a Mac's format Lepton can't read. Format it as exFAT to use it with both your Mac and Lepton."

      "bitlocker" ->
        "#{name} isn't mounted: it's encrypted with BitLocker (Windows), which Lepton can't open."

      "crypto_LUKS" ->
        "#{name} isn't mounted: it's encrypted (LUKS), which Lepton can't open."

      "lepton_crypt" ->
        "#{name} isn't mounted: it's another Lepton's encrypted data partition, which opens only when that Lepton starts from it."

      nil ->
        "#{name} isn't mounted: Lepton doesn't recognise its filesystem (it may be blank). FAT, exFAT, NTFS and ext4 drives are mounted."

      t ->
        "#{name} isn't mounted: Lepton can't mount #{t} filesystems."
    end
  end

  # -- shared folders (VirtFS: 9p over virtio) ---------------------------------------------------

  @doc """
  The virtual machine's shared folders: their mount tags (UTM's `share`).
  `sys` is `/sys/bus/virtio/devices`; a device of type 9 is a 9p
  transport, whose `mount_tag` its driver (9pnet_virtio) gives.
  """
  def share_tags(sys \\ "/sys/bus/virtio/devices") do
    for dev <- Path.wildcard(Path.join(sys, "*")),
        String.trim(read_text(Path.join(dev, "device"))) == "0x0009",
        tag = read_text(Path.join(dev, "mount_tag")) |> String.trim_trailing(<<0>>) |> String.trim(),
        tag != "",
        do: tag
  end

  @doc "Are there 9p devices (shared folders), named or not yet (their driver not loaded)?"
  def shares?(sys \\ "/sys/bus/virtio/devices"), do: Enum.any?(Path.wildcard(Path.join(sys, "*/device")), &(String.trim(read_text(&1)) == "0x0009"))

  defp read_text(path), do: (case File.read(path) do {:ok, t} -> t; _ -> "" end)

  defp scan_shares(st, mounted_dirs) do
    if Sys.native?() and shares?() do
      # (their driver, the first time: then the tags appear)
      unless Map.get(st, :p9), do: Enum.each(~w(9pnet_virtio 9p), &Lepton.Kmod.modprobe/1)
      st = Map.put(st, :p9, true)
      tags = share_tags()
      # (gone: the machine's sharing turned off; unmounted by hand: left so)
      shares = for {tag, dir} <- st.shares, tag in tags, MapSet.member?(mounted_dirs, dir), into: %{}, do: {tag, dir}
      gone = Map.drop(st.shares, Map.keys(shares))
      for {_, dir} <- gone, do: (Sys.umount(dir, lazy: true); File.rmdir(dir))
      st = %{st | shares: shares, share_skip: MapSet.intersection(st.share_skip, MapSet.new(tags)) |> MapSet.union(MapSet.new(Map.keys(gone)))}
      Enum.reduce(tags, st, fn tag, st -> if Map.has_key?(st.shares, tag) or MapSet.member?(st.share_skip, tag), do: st, else: mount_share(st, tag) end)
    else
      st
    end
  end

  @share_options "trans=virtio,version=9p2000.L,msize=524288"

  defp mount_share(st, tag) do
    dir = mount_point(tag, tag, Enum.map(st.mounts, &elem(&1, 1).dir) ++ Map.values(st.shares))
    File.mkdir_p!(dir)

    case Sys.mount("9p", tag, dir, @share_options) do
      :ok ->
        Logger.info("media: shared folder \"#{tag}\" mounted at #{dir}")
        notice("Shared folder #{tag}", "It is in #{dir}.")
        put_in(st.shares[tag], dir)

      {:error, reason} ->
        File.rmdir(dir)
        Logger.warning("media: cannot mount the shared folder \"#{tag}\": #{reason}")
        %{st | share_skip: MapSet.put(st.share_skip, tag)}
    end
  end

  defp eject_share(st, {tag, dir}) do
    case Sys.umount(dir) do
      :ok ->
        File.rmdir(dir)
        Logger.info("media: unmounted the shared folder \"#{tag}\" (#{dir})")
        st = %{st | shares: Map.delete(st.shares, tag), share_skip: MapSet.put(st.share_skip, tag)}
        {:reply, {:ok, [dir]}, publish(st)}

      {:error, reason} ->
        {:reply, {:error, "#{dir}: #{reason} (is a program using it? cd out of it)"}, st}
    end
  end

  defp publish(st) do
    shares = for {tag, dir} <- Enum.sort(Map.get(st, :shares, %{})), do: %{device: tag, dir: dir, type: "9p", label: tag, repaired: nil}
    list = for({dev, m} <- Enum.sort(st.mounts), do: %{device: "/dev/" <> dev, dir: m.dir, type: m.type, label: m.label, repaired: Map.get(m, :repaired)}) ++ shares
    if list != mounted(), do: :persistent_term.put({__MODULE__, :mounted}, list)
    st
  end
end
