defmodule Lepton.Media.Repair do
  @moduledoc """
  Repairing a drive before it's mounted (`Lepton.Media`), when it needs it.

  Every file system notes whether it was put away cleanly: ext2/3/4 in
  its superblock's state, exFAT in its *VolumeDirty* flag, FAT in the
  dirty bit Linux and Windows set while it's mounted. A drive pulled out
  without ejecting, or a computer that lost power, leaves it set. A clean
  drive is mounted at once; a dirty one is checked and repaired first,
  with the tool for its file system, which the image carries
  (`/usr/libexec/lepton`):

    * ext2/3/4: `e2fsck -p`, then `e2fsck -fy` if that leaves errors;
    * exFAT: `fsck.exfat -p`, then `fsck.exfat -y` (exfatprogs);
    * FAT: `fsck.fat -a -w` (dosfstools);
    * NTFS: its dirty flag isn't in a fixed place, so `ntfsfix -d`
      (ntfs-3g) runs when the kernel won't mount it for writing, and the
      mount is tried again. ntfsfix leaves a volume Windows hibernated
      (Fast Startup) alone: that one is mounted read-only.

  The checks run in the order "automatic, safe repairs" then "answer yes
  to everything", as at boot (`Lepton.Persist.Check`): nobody is there to
  answer questions. What the tools say goes to the log.
  """

  require Logger

  @dir "/usr/libexec/lepton"
  @tools %{"ext4" => "e2fsck", "exfat" => "fsck.exfat", "vfat" => "fsck.fat", "ntfs3" => "ntfsfix"}

  @doc "The program that repairs `type`'s file systems (nil: none)."
  def tool(type) do
    case @tools[type] do
      nil -> nil
      name -> Path.join(Application.get_env(:lepton, :repair_tools, @dir), name)
    end
  end

  @doc "Whether there's a program to repair `type` here."
  def available?(type), do: (t = tool(type)) != nil and File.exists?(t)

  @doc """
  Whether the file system on `dev` (of `type`, as `Lepton.Media.FS`
  names it) was left unclean: `true`, `false`, or `:unknown` (NTFS, or
  it couldn't be read).
  """
  def dirty?(type, dev) do
    case type do
      "ext4" ->
        case Lepton.Persist.Check.state(dev) do
          :clean -> false
          s when s in [:unclean, :errors] -> true
          _ -> :unknown
        end

      t when t in ["exfat", "vfat"] ->
        case read(dev, 0, 512) do
          {:ok, boot} -> boot_dirty?(t, boot)
          _ -> :unknown
        end

      _ ->
        :unknown
    end
  end

  @doc false
  # exFAT: VolumeFlags (offset 106), bit 1. FAT32 (no 16-bit FAT size at
  # offset 22): the byte at 65, bit 0; FAT12/16: the byte at 37.
  def boot_dirty?("exfat", <<_::binary-size(106), flags::little-16, _::binary>>), do: Bitwise.band(flags, 2) != 0
  def boot_dirty?("vfat", <<_::binary-size(22), 0::little-16, _::binary-size(41), state, _::binary>>), do: Bitwise.band(state, 1) != 0
  def boot_dirty?("vfat", <<_::binary-size(37), state, _::binary>>), do: Bitwise.band(state, 1) != 0
  def boot_dirty?(_, _), do: :unknown

  defp read(dev, off, len) do
    with {:ok, f} <- :file.open(String.to_charlist(dev), [:read, :raw, :binary]) do
      result = :file.pread(f, off, len)
      :file.close(f)

      case result do
        {:ok, data} when byte_size(data) == len -> {:ok, data}
        _ -> :error
      end
    end
  end

  @doc """
  Repair `dev`: `{:repaired, output}` (something was fixed, or a dirty
  flag cleared), `{:clean, output}` (nothing was wrong), `{:failed,
  output}` (errors left, or the tool couldn't run), or `:no_tool`.
  """
  def repair(type, dev) do
    if available?(type) do
      Logger.info("media: repairing #{dev} (#{type}) with #{Path.basename(tool(type))}")
      result = run(type, dev)
      Logger.info("media: #{dev}: #{elem(result, 0)}: " <> (elem(result, 1) |> String.trim() |> String.replace("\n", " / ")))
      result
    else
      :no_tool
    end
  end

  defp run("ext4", dev), do: two_passes(dev, "e2fsck", ["-p"], ["-f", "-y"])
  defp run("exfat", dev), do: two_passes(dev, "exfat", ["-p"], ["-y"])

  defp run("vfat", dev) do
    # 0: nothing wrong; 1: repaired; 2 and up: couldn't
    case exec("vfat", ["-a", "-w", dev]) do
      {0, out} -> {:clean, out}
      {1, out} -> {:repaired, out}
      {_, out} -> {:failed, out}
    end
  end

  defp run("ntfs3", dev) do
    case exec("ntfs3", ["-d", dev]) do
      {0, out} -> {:repaired, out}
      {_, out} -> {:failed, out}
    end
  end

  # e2fsck's exit status (fsck.exfat's too): 0 nothing wrong, 1 or 2
  # repaired, 4 errors left; then the second pass, which fixes them all.
  defp two_passes(dev, type_key, first, second) do
    type = if type_key == "e2fsck", do: "ext4", else: type_key
    {s, out} = exec(type, first ++ [dev])

    {s, out} =
      if Bitwise.band(s, 4) != 0 or s >= 8 do
        {s2, out2} = exec(type, second ++ [dev])
        {s2, out <> out2}
      else
        {s, out}
      end

    cond do
      s == 0 -> {:clean, out}
      Bitwise.band(s, 4) == 0 and s < 8 -> {:repaired, out}
      true -> {:failed, out}
    end
  end

  defp exec(type, args) do
    port = Port.open({:spawn_executable, tool(type)}, [:binary, :exit_status, :stderr_to_stdout, args: args])
    collect(port, [])
  end

  defp collect(port, acc) do
    receive do
      {^port, {:data, d}} -> collect(port, [acc, d])
      {^port, {:exit_status, s}} -> {s, IO.iodata_to_binary(acc)}
    after
      # (a big, damaged drive takes a while; this is a last resort)
      30 * 60_000 ->
        Port.close(port)
        {255, IO.iodata_to_binary(acc) <> "\n(gave up after 30 minutes)"}
    end
  end
end
