defmodule Lepton.Persist.Etc do
  @moduledoc """
  `/etc` on an installed system: the release's, with your changes kept.

  `/etc` comes with Lepton's image and is rebuilt every boot, so a new
  release's files (`os-release`, `lshrc`, ssh's settings) take effect.
  Over it, an overlay file system (`overlay`) layers what changes, kept
  on the data partition (`/persist/etc/upper`): a file you edit or add
  (`/etc/nginx/nginx.conf`, a package's settings) is there after a
  restart, a file you delete stays deleted, and the files you never
  touched are the release's, updated with it. The release's own is
  still to be seen, unchanged, under `/run/lepton/etc-image`.

  The files Lepton writes at every boot (`passwd`, `group`,
  `resolv.conf`, `localtime`, `timezone`) are written again then, from
  what it keeps, and `etc diff` leaves them out. `etc reset FILE` puts a
  file back as the release has it.

  On the live ISO, or if the overlay can't be mounted, `/etc` is as it
  was: in memory, the release's at every boot.
  """

  require Logger
  alias Lepton.Sys

  @upper "/persist/etc/upper"
  @work "/persist/etc/work"
  @image "/run/lepton/etc-image"

  # Written by Lepton at every boot (Users, Net, Time): not changes of yours.
  @generated ~w(passwd group resolv.conf localtime timezone mtab)

  def image_dir, do: @image
  def upper_dir, do: @upper

  @doc """
  Layer the data partition's changes over `/etc` (at boot, with the
  data partition mounted on `/persist`). `:ok` or `{:error, why}`, and
  then `/etc` is left as it was.
  """
  def mount do
    Lepton.Kmod.modprobe("overlay")
    File.mkdir_p!(@upper)
    # (the work folder must be empty, and on the same file system)
    File.rm_rf(@work)
    File.mkdir_p!(@work)
    File.mkdir_p!(@image)

    with {_, 0} <- Sys.shim("mount", ["-o", "bind", "/etc", @image]),
         :ok <- Sys.mount("overlay", "overlay", "/etc", "lowerdir=#{@image},upperdir=#{@upper},workdir=#{@work}") do
      Logger.info("persist: /etc layered over the release's (changes kept in #{@upper})")
      :ok
    else
      {out, _status} when is_binary(out) ->
        Logger.warning("persist: /etc not layered (bind: #{String.trim(out)}): it resets at boot")
        {:error, out}

      {:error, why} ->
        Sys.umount(@image)
        Logger.warning("persist: /etc not layered (#{why}): it resets at boot")
        {:error, why}
    end
  end

  @doc "Before power-off: the overlay comes off /etc, so the data partition can be made read-only."
  def unmount do
    if active?() do
      with {:error, _} <- Sys.umount("/etc"), do: Sys.umount("/etc", lazy: true)
    end

    :ok
  end

  @doc "Is /etc layered (an overlay mounted on it)?"
  def active?(mounts \\ Sys.mounts()), do: Enum.any?(mounts, &(&1.dir == "/etc" and &1.type == "overlay"))

  @doc """
  What differs from the release: `[{:changed | :added | :deleted, path}]`
  (paths under /etc, sorted), from the `upper` layer and the release's
  `lower`. A file whose content is the release's again isn't changed;
  the files Lepton writes at boot are left out.
  """
  def changes(lower \\ @image, upper \\ @upper) do
    upper
    |> walk("")
    |> Enum.reject(fn {_, rel} -> rel in @generated end)
    |> Enum.flat_map(fn
      {:whiteout, rel} ->
        [{:deleted, rel}]

      {:file, rel} ->
        here = Path.join(upper, rel)
        there = Path.join(lower, rel)

        cond do
          not exists?(there) -> [{:added, rel}]
          same?(here, there) -> []
          true -> [{:changed, rel}]
        end
    end)
    |> Enum.sort_by(&elem(&1, 1))
  end

  # The upper layer's files ({:file, rel}) and whiteouts ({:whiteout, rel}:
  # overlayfs marks a deletion with a character device, 0/0).
  defp walk(root, rel) do
    case File.ls(Path.join(root, rel)) do
      {:ok, names} ->
        Enum.flat_map(Enum.sort(names), fn name ->
          r = if rel == "", do: name, else: Path.join(rel, name)
          path = Path.join(root, r)

          case File.lstat(path) do
            {:ok, %{type: :directory}} -> walk(root, r)
            # (a device file in the upper layer is overlayfs's mark of a deletion: /etc holds no others)
            {:ok, %{type: :device}} -> [{:whiteout, r}]
            {:ok, _} -> [{:file, r}]
            _ -> []
          end
        end)

      _ ->
        []
    end
  end

  defp exists?(path), do: match?({:ok, _}, File.lstat(path))

  defp same?(a, b) do
    case {File.lstat(a), File.lstat(b)} do
      {{:ok, %{type: :symlink}}, {:ok, %{type: :symlink}}} -> File.read_link(a) == File.read_link(b)
      {{:ok, %{type: :regular}}, {:ok, %{type: :regular}}} -> File.read(a) == File.read(b)
      _ -> false
    end
  end

  @doc """
  Put `rel` (a path under /etc) back as the release has it: its file
  copied over yours, or yours removed when the release has none.
  `:ok` or `{:error, why}`. `lower` and `target` for tests.
  """
  def reset(rel, lower \\ @image, target \\ "/etc") do
    rel = rel |> String.replace_prefix("/etc/", "") |> String.trim_leading("/")
    from = Path.join(lower, rel)
    to = Path.join(target, rel)

    cond do
      rel == "" or String.contains?(rel, "..") ->
        {:error, "#{rel}: not a path in /etc"}

      File.dir?(from) ->
        File.rm_rf(to)
        with {:ok, _} <- File.cp_r(from, to), do: :ok

      exists?(from) ->
        File.mkdir_p!(Path.dirname(to))
        File.rm(to)

        case File.lstat(from) do
          {:ok, %{type: :symlink}} -> File.ln_s(elem(File.read_link(from), 1), to)
          {:ok, %{mode: mode}} -> with :ok <- File.cp(from, to), do: File.chmod(to, Bitwise.band(mode, 0o7777))
        end

      exists?(to) ->
        with {:ok, _} <- File.rm_rf(to), do: :ok

      true ->
        {:error, "#{rel}: neither the release nor you have it"}
    end
  end
end
