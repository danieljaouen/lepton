defmodule Lepton.Home do
  @moduledoc """
  Encrypted homes (`home encrypt`): a user's home kept in an encrypted
  disk image, opened with their password when they log in.

  Each encrypted home is two files in the state directory, `homes/`:

    * `USER.img`: a sparse disk image holding an ext2 filesystem
      (`Lepton.Install.Ext2`), encrypted with dm-crypt (AES-256-XTS, the
      kernel's own encryption of block devices) through a loop device;
    * `USER.key`: the image's 512-bit key, never stored as it is: wrapped
      (AES-256-GCM) once with a key derived from the user's password
      (PBKDF2-SHA512) and once with a recovery key shown when the home is
      encrypted. Changing the password wraps it again (`rewrap/3`); the
      image isn't touched.

  **Unlocking** opens the image (a loop device, then a device-mapper
  `crypt` target, both set up with `ioctl`s: no `cryptsetup`) and mounts
  it on the home. A password does it: the console's login, `su`, `sudo`,
  or the prompt an SSH session with a terminal shows (SSH logins are
  keys only, so a key alone never unlocks a home: `Lepton.SSHD`). It
  stays unlocked until `home lock` or the machine stops; locked, the home
  is an empty folder nobody may write to (`locked?/1`, which
  `Lepton.Users.check_write/2` follows), and SSH reads the user's
  `authorized_keys` from a copy kept beside the image.

  The unlocked homes' keys are kept in memory (this Agent), so that root
  can change an unlocked user's password and keep the home openable.
  """
  use Agent
  import Bitwise

  require Logger
  alias Lepton.{FD, Persist, Sys, Users}

  @cipher "aes-xts-plain64"
  @key_bytes 64
  @password_iterations 300_000
  @recovery_iterations 10_000
  @aad "lepton-home-v1"
  @min_size 64 <<< 20

  def start_link(_) do
    # (the homes' room on the disk: a warning when one can't grow any more)
    if Sys.native?(), do: spawn(fn -> watch() end)
    Agent.start_link(fn -> %{} end, name: __MODULE__)
  end

  # -- where things are ----------------------------------------------------------------------------

  def dir, do: Persist.state_path("homes")
  def image_path(name), do: Path.join(dir(), name <> ".img")
  def key_path(name), do: Path.join(dir(), name <> ".key")
  def keys_copy_path(name), do: Path.join(dir(), name <> ".authorized_keys")
  defp mapper_name(name), do: "lepton-home-" <> name

  @doc "Where `user`'s home is mounted: their home (`LEPTON_HOME_ROOT`/NAME instead, for tests)."
  def home_of(user) do
    case System.get_env("LEPTON_HOME_ROOT") do
      nil -> user.home
      root -> Path.join(root, user.name)
    end
  end

  @doc "Is `name`'s home encrypted?"
  def encrypted?(name) when is_binary(name), do: File.exists?(key_path(name))
  def encrypted?(_), do: false

  @doc "Is `name`'s home encrypted and open (mounted)?"
  def unlocked?(name), do: encrypted?(name) and Map.has_key?(opened(), name)

  @doc "Is `name`'s home encrypted and shut (an empty folder)?"
  def locked?(name), do: encrypted?(name) and not Map.has_key?(opened(), name)

  # The homes open now: name => the device mounted on the home.
  defp opened, do: :persistent_term.get({__MODULE__, :opened}, %{})
  defp set_opened(map), do: :persistent_term.put({__MODULE__, :opened}, map)

  # -- the key file: the master key wrapped twice --------------------------------------------------

  # Letters and digits that can't be taken for one another, written down
  # or read back: no B or 8, O or 0, I, L or 1 (29 of them: 32 make 155 bits).
  @recovery_alphabet ~c"ACDEFGHJKMNPQRSTUVWXYZ2345679"

  @doc "The characters recovery keys are made of (none that look like another: no B, 8, O, 0, I, L or 1)."
  def recovery_alphabet, do: List.to_string(@recovery_alphabet)

  @doc "A new recovery key: 32 characters of `recovery_alphabet/0`, in groups of four."
  def new_recovery_key do
    random_chars(32, []) |> Enum.chunk_every(4) |> Enum.map_join("-", &List.to_string/1)
  end

  # Each one equally likely: bytes past the last whole multiple of 29 are drawn again.
  defp random_chars(0, acc), do: acc

  defp random_chars(n, acc) do
    n_chars = length(@recovery_alphabet)
    <<byte>> = :crypto.strong_rand_bytes(1)

    if byte < div(256, n_chars) * n_chars,
      do: random_chars(n - 1, [Enum.at(@recovery_alphabet, rem(byte, n_chars)) | acc]),
      else: random_chars(n, acc)
  end

  @doc """
  A recovery key as typed (any case, dashes and spaces or not), as
  `new_recovery_key/0` makes them. (Every letter and digit is kept, so the
  keys of 1.112 and 1.113, base32 with B and O in them, still open their homes.)
  """
  def normalize_recovery(text), do: text |> String.upcase() |> String.replace(~r/[^A-Z0-9]/, "") |> String.graphemes() |> Enum.chunk_every(4) |> Enum.map_join("-", &Enum.join/1)

  @doc false
  # `master` wrapped with a key from `secret`: "ITERATIONS SALT IV CIPHERTEXT TAG" (base64).
  def wrap(master, secret, iterations, aad \\ @aad) do
    salt = :crypto.strong_rand_bytes(16)
    iv = :crypto.strong_rand_bytes(12)
    kek = :crypto.pbkdf2_hmac(:sha512, secret, salt, iterations, 32)
    {ct, tag} = :crypto.crypto_one_time_aead(:aes_256_gcm, kek, iv, master, aad, true)
    Enum.join([iterations | Enum.map([salt, iv, ct, tag], &Base.encode64(&1, padding: false))], " ")
  end

  @doc false
  def unwrap(line, secret, aad \\ @aad) do
    with [iter | rest] <- String.split(line),
         {iterations, ""} <- Integer.parse(iter),
         [{:ok, salt}, {:ok, iv}, {:ok, ct}, {:ok, tag}] <- Enum.map(rest, &Base.decode64(&1, padding: false)),
         kek = :crypto.pbkdf2_hmac(:sha512, secret, salt, iterations, 32),
         master when is_binary(master) <- :crypto.crypto_one_time_aead(:aes_256_gcm, kek, iv, ct, aad, tag, false) do
      {:ok, master}
    else
      _ -> :error
    end
  end

  @doc false
  # The key file's text: what the image is, and the key wrapped by the password and by the recovery key.
  def key_file(master, password, recovery, size) do
    """
    lepton-home 1
    cipher #{@cipher}
    size #{size}
    password #{wrap(master, password, @password_iterations)}
    recovery #{wrap(master, normalize_recovery(recovery), @recovery_iterations)}
    """
  end

  @doc false
  # The key file, readable by root only.
  def write_key(name, master, password, recovery, size), do: write_private(key_path(name), key_file(master, password, recovery, size))

  @doc false
  def read_key_file(text) do
    for line <- String.split(text, "\n", trim: true), [k, v] = String.split(line, " ", parts: 2), into: %{}, do: {k, v}
  end

  @doc """
  The master key from the key file, with `secret`: the password, the
  recovery key, or `{:security_key, credential, hmac_secret}` (a key line
  `add_security_key/3` wrote). `{:ok, master, :password | :recovery |
  :security_key}` or `:error`.
  """
  def open_key(name, {:security_key, cred, secret}) do
    with {:ok, text} <- File.read(key_path(name)),
         line when is_binary(line) <- read_key_file(text)[key_line(cred)],
         {:ok, master} <- unwrap(line, secret) do
      {:ok, master, :security_key}
    else
      _ -> :error
    end
  end

  def open_key(name, secret) do
    with {:ok, text} <- File.read(key_path(name)) do
      f = read_key_file(text)

      case unwrap(f["password"] || "", secret) do
        {:ok, master} ->
          {:ok, master, :password}

        :error ->
          case f["recovery"] && unwrap(f["recovery"], normalize_recovery(secret)) do
            {:ok, master} -> {:ok, master, :recovery}
            _ -> :error
          end
      end
    else
      _ -> :error
    end
  end

  @doc """
  The password changed: the key is wrapped with the new one. `old` is the
  old password (nil: root reset it; then the home must be unlocked, its
  key in memory). `:ok`, `:not_encrypted` or `{:error, why}`.
  """
  def rewrap(name, old, new) do
    cond do
      not encrypted?(name) ->
        :not_encrypted

      true ->
        master =
          case old && open_key(name, old) do
            {:ok, m, _} -> m
            _ -> Agent.get(__MODULE__, &Map.get(&1, name))
          end

        if master do
          write_password_wrap(name, master, new)
        else
          {:error, "#{name}'s home is encrypted and locked: it still opens with the old password (or the recovery key: home unlock)"}
        end
    end
  end

  defp write_password_wrap(name, master, password) do
    f = File.read!(key_path(name))

    text =
      f
      |> String.split("\n", trim: true)
      |> Enum.map_join("\n", fn
        "password " <> _ -> "password " <> wrap(master, password, @password_iterations)
        line -> line
      end)

    write_private(key_path(name), text <> "\n")
  end

  # A security key's line: its credential ID (base64url) in the name.
  defp key_line(cred), do: "securitykey-" <> Base.url_encode64(cred, padding: false)

  @doc """
  A security key opens `name`'s encrypted home too: the home's key wrapped
  with its hmac-secret (`Lepton.SecurityKeys`), on a line of the key file
  named by its credential. The key comes from `password` (nil: the home
  is unlocked, its key in memory). `:ok`, `:not_encrypted` or `{:error, why}`.
  """
  def add_security_key(name, cred, secret, password) do
    cond do
      not encrypted?(name) ->
        :not_encrypted

      true ->
        master =
          case password && open_key(name, password) do
            {:ok, m, _} -> m
            _ -> Agent.get(__MODULE__, &Map.get(&1, name))
          end

        if master do
          # (a high-entropy secret: one iteration)
          line = key_line(cred) <> " " <> wrap(master, secret, 1)
          lines = File.read!(key_path(name)) |> String.split("\n", trim: true) |> Enum.reject(&String.starts_with?(&1, key_line(cred) <> " "))
          write_private(key_path(name), Enum.join(lines ++ [line], "\n") <> "\n")
        else
          {:error, "#{name}'s home is encrypted and locked, and that isn't its password"}
        end
    end
  end

  @doc "The security key `cred` no longer opens `name`'s home."
  def remove_security_key(name, cred) do
    with true <- encrypted?(name), {:ok, text} <- File.read(key_path(name)) do
      lines = text |> String.split("\n", trim: true) |> Enum.reject(&String.starts_with?(&1, key_line(cred) <> " "))
      write_private(key_path(name), Enum.join(lines, "\n") <> "\n")
    else
      _ -> :ok
    end
  end

  @doc "Does a security key line for `cred` open `name`'s home?"
  def security_key?(name, cred) do
    case File.read(key_path(name)) do
      {:ok, text} -> Map.has_key?(read_key_file(text), key_line(cred))
      _ -> false
    end
  end

  @doc """
  A new recovery key for `name`'s home, opened with `secret` (the password
  or the current recovery key): the key is wrapped with it instead, and
  the old one no longer opens the home. `{:ok, key}` or `{:error, why}`.
  """
  def new_recovery(name, secret) do
    cond do
      not encrypted?(name) ->
        {:error, "#{name}'s home isn't encrypted"}

      true ->
        case open_key(name, secret) do
          {:ok, master, _} ->
            key = new_recovery_key()
            line = "recovery " <> wrap(master, normalize_recovery(key), @recovery_iterations)
            lines = File.read!(key_path(name)) |> String.split("\n", trim: true)
            lines = if Enum.any?(lines, &String.starts_with?(&1, "recovery ")), do: Enum.map(lines, &if(String.starts_with?(&1, "recovery "), do: line, else: &1)), else: lines ++ [line]
            :ok = write_private(key_path(name), Enum.join(lines, "\n") <> "\n")
            Logger.info("home: a new recovery key for #{name}'s home")
            {:ok, key}

          :error ->
            {:error, "wrong password (or recovery key)"}
        end
    end
  end

  defp write_private(path, text) do
    File.mkdir_p!(Path.dirname(path))
    File.chmod(Path.dirname(path), 0o700)
    tmp = path <> ".new"
    File.write!(tmp, text)
    File.chmod!(tmp, 0o600)
    File.rename!(tmp, path)
    :ok
  end

  # -- encrypting, unlocking, locking ---------------------------------------------------------------

  @doc """
  Encrypt `user`'s home: an image of `size` bytes (default: room for what
  the home holds and half the space free), the home copied into it, the
  old copy removed. Returns `{:ok, recovery_key}`. The password must be
  the user's (checked).
  """
  def encrypt(%Users{} = user, password, opts \\ []) do
    home = home_of(user)
    used = du(home)

    with :ok <- check_native(),
         true <- not encrypted?(user.name) || {:error, "#{user.name}'s home is already encrypted"},
         true <- Users.verify(user.name, password) || {:error, "that isn't #{user.name}'s password"},
         {:ok, size} <- choose_size(opts[:size], used),
         recovery = new_recovery_key(),
         master = :crypto.strong_rand_bytes(@key_bytes),
         :ok <- create_image(image_path(user.name), size),
         :ok <- write_key(user.name, master, password, recovery, size) do
      staging = "/run/lepton/home-new-#{user.name}"
      aside = Path.join(Path.dirname(home), ".#{user.name}.unencrypted")

      result =
        with {:ok, dev} <- open_image(user.name, master),
             :ok <- format(dev, user.name),
             :ok <- Sys.mount_ext2(dev, staging),
             :ok <- copy_tree(home, staging),
             _ <- Users.repair_home(user, staging),
             :ok <- File.chmod(staging, 0o750),
             :ok <- File.chown(staging, user.uid),
             :ok <- File.chgrp(staging, user.gid),
             :ok <- Sys.umount(staging),
             _ = File.rmdir(staging),
             :ok <- File.rename(home, aside),
             :ok <- make_mount_point(home),
             :ok <- mount_home(dev, home) do
          remember(user.name, dev, master)
          save_keys_copy(user)
          File.rm_rf(aside)
          Logger.info("home: #{user.name}'s home encrypted (#{div(size, 1 <<< 20)} MiB)")
          {:ok, recovery}
        end

      case result do
        {:ok, _} = ok ->
          ok

        error ->
          # Undone: the home stays as it was.
          Sys.umount(staging)
          File.rmdir(staging)

          if File.dir?(aside) do
            Sys.umount(home)
            File.rmdir(home)
            File.rename(aside, home)
          end

          close_device(user.name)
          File.rm(image_path(user.name))
          File.rm(key_path(user.name))
          error_text(error)
      end
    else
      error -> error_text(error)
    end
  end

  defp error_text({:error, why}) when is_binary(why), do: {:error, why}
  defp error_text({:error, why}), do: {:error, inspect(why)}
  defp error_text(other), do: {:error, inspect(other)}

  @doc """
  Open `name`'s home with `secret` (the password or the recovery key) and
  mount it. `{:ok, :password | :recovery}` (already open:
  `{:ok, :already}`), or `{:error, why}`.
  """
  def unlock(name, secret) do
    cond do
      not encrypted?(name) -> {:error, "#{name}'s home isn't encrypted"}
      unlocked?(name) -> {:ok, :already}
      true -> do_unlock(name, secret)
    end
  end

  defp do_unlock(name, secret) do
    user = Users.get(name)

    with :ok <- check_native(),
         %Users{} <- user || {:error, "no user #{name}"},
         {:ok, master, how} <- open_key(name, secret),
         {:ok, dev} <- open_image(name, master),
         :ok <- make_mount_point(home_of(user)),
         :ok <- mount_home(dev, home_of(user)) do
      # (`backup restore` staged a rollback of its files: swapped in now)
      Lepton.Backup.Rollback.at_unlock(home_of(user))
      remember(name, dev, master)
      save_keys_copy(user)
      # (room freed before discards came along, or while one failed: given back now;
      # a lock waits for it, as fstrim keeps the mount busy)
      :persistent_term.put({__MODULE__, :trim, name}, spawn(fn -> trim(home_of(user)) end))
      Logger.info("home: #{name}'s home unlocked")
      {:ok, how}
    else
      :error ->
        {:error, "wrong password"}

      {:error, _} = e ->
        close_device(name)
        error_text(e)
    end
  end

  @doc """
  A password just checked for `name` (a login, `su`, `sudo`): their home
  is unlocked with it, if it is encrypted and locked. `:ok`, or
  `{:error, why}` (the password the home opens with is another: changed
  while it was locked).
  """
  def unlock_on_login(name, password) do
    if locked?(name) do
      case unlock(name, password) do
        {:ok, _} -> :ok
        {:error, why} -> {:error, why}
      end
    else
      :ok
    end
  end

  @doc "Unmount and close `name`'s home (its key forgotten). `:ok` or `{:error, why}` (in use)."
  def lock(name) do
    user = Users.get(name)

    cond do
      not encrypted?(name) -> {:error, "#{name}'s home isn't encrypted"}
      not unlocked?(name) -> :ok
      true ->
        save_keys_copy(user)
        wait_trim(name)
        # (Wikipedia, served from a file in it)
        Lepton.Wikipedia.release(home_of(user))
        Sys.sync()

        case Sys.umount(home_of(user)) do
          :ok ->
            close_device(name)
            forget(name)
            make_mount_point(home_of(user))
            Logger.info("home: #{name}'s home locked")
            :ok

          {:error, why} ->
            {:error, "#{home_of(user)} is in use (#{why}): close what has files there, and leave it (cd /)"}
        end
    end
  end

  @doc """
  At shutdown: every unlocked home unmounted (perhaps already, as a
  drive: `Lepton.Sys.unmount_drives/2`) and closed, so that the data
  partition holding the images can be made read-only.
  """
  def close_all do
    for {name, _dev} <- opened() do
      user = Users.get(name)

      if user && Sys.umount(home_of(user)) != :ok and File.read!("/proc/mounts") =~ " #{home_of(user)} " do
        Sys.umount(home_of(user), lazy: true)
      end

      close_device(name)
      forget(name)
    end

    :ok
  end

  @doc """
  Decrypt `name`'s home again (it must be unlocked): copied out of the
  image into a plain folder, the image and its key removed.
  """
  def decrypt(name) do
    user = Users.get(name)

    plain = user && Path.join(Path.dirname(home_of(user)), ".#{name}.decrypted")

    # (before copying it all: the home must be free to unmount at the end)
    with true <- unlocked?(name) || {:error, "#{name}'s home must be unlocked first (home unlock)"},
         [] <- programs_using(home_of(user)) do
      # (a copy left by an attempt that stopped half-way: started again)
      File.rm_rf(plain)

      with :ok <- File.mkdir_p(plain),
           :ok <- copy_tree(home_of(user), plain),
           _ <- Users.repair_home(user, plain),
           :ok <- lock(name),
           {:ok, aside} <- swap_in(plain, home_of(user)) do
        {:ok, aside}
      else
        error ->
          # The home stays encrypted, as it was; the half-made copy goes
          # (but when it is locked already: the copy is whole, and kept).
          if unlocked?(name) do
            File.rm_rf(plain)
            error
          else
            with {:error, why} <- error_text(error),
                 do: {:error, "#{why} (the home is locked, its image unchanged; a copy is in #{plain}: home unlock, and run home decrypt again)"}
          end
      end
    else
      programs when is_list(programs) -> {:error, "#{name}'s home is in use by #{Enum.join(programs, ", ")}: close #{if length(programs) == 1, do: "it", else: "them"} first"}
      error -> error
    end
    |> case do
      {:ok, aside} ->
        File.chmod(home_of(user), 0o750)
        File.chown(home_of(user), user.uid)
        File.chgrp(home_of(user), user.gid)
        for p <- [image_path(name), key_path(name), keys_copy_path(name)], do: File.rm(p)
        Logger.info("home: #{name}'s home decrypted#{if aside, do: " (what was written in its folder while locked: #{aside})", else: ""}")
        if aside, do: {:ok, aside}, else: :ok

      error ->
        error_text(error)
    end
  end

  @doc """
  The programs (native ones: Firefox, Claude Code, a shell's commands)
  with a file open, or their working directory, under `path`: their
  names, sorted, without repeats. Lepton's own commands run inside its VM
  and hold nothing there.
  """
  def programs_using(path, proc \\ "/proc") do
    prefix = String.trim_trailing(path, "/") <> "/"
    inside? = fn link -> match?({:ok, _}, link) and (elem(link, 1) == path or String.starts_with?(elem(link, 1), prefix)) end

    pids =
      case File.ls(proc) do
        {:ok, names} -> Enum.filter(names, &(&1 =~ ~r/^\d+$/))
        _ -> []
      end

    for pid <- pids,
        dir = Path.join(proc, pid),
        fds = (case File.ls(Path.join(dir, "fd")) do {:ok, l} -> l; _ -> [] end),
        inside?.(File.read_link(Path.join(dir, "cwd"))) or Enum.any?(fds, &inside?.(File.read_link(Path.join([dir, "fd", &1])))),
        uniq: true do
      case File.read(Path.join(dir, "comm")) do
        {:ok, comm} -> String.trim(comm)
        _ -> "process #{pid}"
      end
    end
    |> Enum.sort()
  end

  # The plain copy in the home's place. The folder the image was mounted
  # on should be empty, but what a program wrote there while the home was
  # locked (hidden while it was open) is kept, moved aside: `{:ok, nil |
  # aside}`. (Not empty, rmdir and rename say :eexist.)
  defp swap_in(plain, home) do
    aside =
      case File.rmdir(home) do
        :ok -> nil
        {:error, :enoent} -> nil
        {:error, _} -> unique_path(Path.join(Path.dirname(home), ".#{Path.basename(home)}.while-locked"))
      end

    with :ok <- (if aside, do: File.rename(home, aside), else: :ok),
         :ok <- File.rename(plain, home) do
      # (readable by its owner: the folder was root's, closed)
      if aside, do: File.chmod(aside, 0o700)
      {:ok, aside}
    end
  end

  defp unique_path(path), do: if(File.exists?(path), do: unique_path(path <> "-" <> Integer.to_string(System.unique_integer([:positive]))), else: path)

  @doc "An encrypted home removed with its user (`userdel -r`): locked, its image and keys deleted."
  def remove(name) do
    if encrypted?(name) do
      lock(name)
      for p <- [image_path(name), key_path(name), keys_copy_path(name)], do: File.rm(p)
    end

    :ok
  end

  @doc "`%{encrypted, unlocked, size, used}` for `name` (size and used in bytes; used when unlocked)."
  def status(name) do
    size =
      case File.read(key_path(name)) do
        {:ok, text} -> String.to_integer(read_key_file(text)["size"] || "0")
        _ -> nil
      end

    used = if unlocked?(name), do: with({:ok, s} <- Sys.statfs(home_of(Users.get(name))), do: s.used, else: (_ -> nil))
    space = if size, do: space(name, size), else: %{on_disk: nil, avail: nil}
    Map.merge(%{encrypted: encrypted?(name), unlocked: unlocked?(name), size: size, used: used}, space)
  end

  # -- room on the disk ----------------------------------------------------------------------------
  #
  # The image is sparse: it takes room on the disk as the home's files
  # are written, up to its size, and nothing keeps that room for it. If
  # the disk fills first (apps, Docker images, updates: what is outside
  # the home), writing in the home fails with I/O errors, not "disk
  # full", and a file being written is lost. `home` shows the figures;
  # `watch/1` warns when the room outside can't hold what the image may
  # still take.

  @doc "`%{on_disk, avail}`: what `name`'s image takes on the disk, and the disk's free room (bytes; nil when unknown)."
  def space(name, _size) do
    on_disk =
      case Sys.shim("stat", ["-c", "%b %B", image_path(name)]) do
        {out, 0} ->
          case out |> String.split() |> Enum.map(&Integer.parse/1) do
            [{blocks, ""}, {bs, ""}] -> blocks * bs
            _ -> nil
          end

        _ ->
          nil
      end

    avail = with({:ok, s} <- Sys.statfs(dir_or_parent(dir())), do: s.avail, else: (_ -> nil))
    %{on_disk: on_disk, avail: avail}
  end

  @doc """
  How much the disk lacks for an image of `size` with `on_disk` of it
  taken, `avail` being free: the bytes short (positive), or nil when the
  image can grow to its size.
  """
  def short(%{size: size, on_disk: on_disk, avail: avail}) when is_integer(size) and is_integer(on_disk) and is_integer(avail) do
    missing = max(size - on_disk, 0) - avail
    if missing > 0, do: missing
  end

  def short(_), do: nil

  @doc "What to say when the disk is `short` for `name`'s home (see `short/1`)."
  def short_text(name, s, missing) do
    "#{name}'s encrypted home can grow by #{mib(max(s.size - s.on_disk, 0))} more, but the disk has only #{mib(s.avail)} free: " <>
      "free #{mib(missing)} outside the home (apps, Docker images), or a file written there when the disk is full is lost"
  end

  @doc """
  Every 10 minutes, check the encrypted homes' room on the disk: a
  notification (and the log) when one can't grow to its size any more;
  once, until there is room again. Started with Lepton on its own kernel.
  """
  def watch(interval \\ 600_000) do
    # (a minute after the start: the desktop is there to show it)
    Process.sleep(60_000)
    watch_loop(interval, MapSet.new())
  end

  defp watch_loop(interval, warned) do
    warned = check_space(warned)
    Process.sleep(interval)
    watch_loop(interval, warned)
  end

  @doc false
  # The homes short of room now, after warning those newly so (`warned`: the ones warned before).
  def check_space(warned) do
    names =
      case File.ls(dir()) do
        {:ok, files} -> for f <- files, String.ends_with?(f, ".key"), do: Path.rootname(f)
        _ -> []
      end

    short =
      for name <- names, s = status(name), missing = short(s), missing != nil, into: MapSet.new() do
        unless MapSet.member?(warned, name), do: warn_space(short_text(name, s, missing))
        name
      end

    short
  end

  defp warn_space(text) do
    Logger.warning("home: " <> text)

    if Process.whereis(Lepton.Photon) do
      try do
        Lepton.Photon.notify(Lepton.Photon, "Disk nearly full", body: text <> ".", app: "Home", urgency: :critical)
      catch
        :exit, _ -> :ok
      end
    end

    :ok
  end

  # The home mounted with discards (a file deleted gives its room back to
  # the disk: the ext4 driver, which mounts ext2 too); without them where
  # the filesystem doesn't take them (the old ext2 driver).
  defp mount_home(dev, path) do
    # Not left cleanly (the machine stopped with it unlocked) or marked with
    # errors: checked and repaired first, as the data partition is at boot
    # (before 1.135.0 a home's errors were never repaired, and piled up).
    case Lepton.Persist.Check.run(dev) do
      {:checked, _, _} -> Logger.info("home: #{path}'s file system checked")
      {:failed, status, _} -> Logger.error("home: e2fsck couldn't repair #{path}'s file system (status #{status}): see the lines above")
      {:error, why} -> Logger.warning("home: #{path}'s file system not checked: #{why}")
      :clean -> :ok
    end

    case Sys.mount_ext2(dev, path, "discard") do
      :ok -> :ok
      {:error, _} -> Sys.mount_ext2(dev, path)
    end
  end

  # The trim begun when `name`'s home was unlocked, finished (at most a
  # minute: then the unmount says the home is busy, as it is).
  defp wait_trim(name, timeout \\ 60_000) do
    with pid when is_pid(pid) <- :persistent_term.get({__MODULE__, :trim, name}, nil) do
      ref = Process.monitor(pid)

      receive do
        {:DOWN, ^ref, :process, ^pid, _} -> :persistent_term.erase({__MODULE__, :trim, name})
      after
        timeout -> Process.demonitor(ref, [:flush])
      end
    end

    :ok
  end

  @doc "Give the room `path`'s filesystem has free back to the disk (`fstrim`). `:ok` or `{:error, why}`."
  def trim(path) do
    case Sys.shim("fstrim", [path]) do
      {_, 0} -> :ok
      {out, _} -> {:error, String.trim(out)}
    end
  end

  defp remember(name, dev, master) do
    set_opened(Map.put(opened(), name, dev))
    if Process.whereis(__MODULE__), do: Agent.update(__MODULE__, &Map.put(&1, name, master))
  end

  defp forget(name) do
    set_opened(Map.delete(opened(), name))
    if Process.whereis(__MODULE__), do: Agent.update(__MODULE__, &Map.delete(&1, name))
  end

  # A locked home's folder: root's, closed to everyone (what is written
  # there would be hidden under the image once it is mounted).
  defp make_mount_point(home) do
    File.mkdir_p(home)
    File.chown(home, 0)
    File.chgrp(home, 0)
    File.chmod(home, 0o000)
  end

  # SSH reads authorized_keys while the home is locked: a copy, beside the key file.
  defp save_keys_copy(%Users{} = user) do
    case File.read(Path.join(home_of(user), ".ssh/authorized_keys")) do
      {:ok, text} -> write_private(keys_copy_path(user.name), text)
      _ -> File.rm(keys_copy_path(user.name))
    end
  end

  defp save_keys_copy(_), do: :ok

  @doc "The `authorized_keys` SSH uses for `name` while their home is locked (nil: none)."
  def keys_copy(name), do: if(locked?(name), do: (case File.read(keys_copy_path(name)) do {:ok, t} -> t; _ -> nil end))

  # -- sizes ---------------------------------------------------------------------------------------

  @doc false
  # The image's size: asked for (bytes), or what the home holds plus half the free space;
  # at least what it holds and 64 MiB more.
  def choose_size(nil, used) do
    avail = with({:ok, s} <- Sys.statfs(dir_or_parent(dir())), do: s.avail, else: (_ -> 0))
    choose_size(round_mib(used + div(avail, 2)), used)
  end

  def choose_size(size, used) when is_integer(size) do
    need = used + @min_size

    cond do
      size < need -> {:error, "#{mib(size)} is too small: the home holds #{mib(used)} (at least #{mib(need)})"}
      true -> {:ok, round_mib(size)}
    end
  end

  @doc "A size as typed: `8G`, `500M`, `1024` (MiB)."
  def parse_size(text) do
    case Integer.parse(String.trim(text)) do
      {n, ""} -> {:ok, n <<< 20}
      {n, u} when u in ["M", "m", "MB", "MiB"] -> {:ok, n <<< 20}
      {n, u} when u in ["G", "g", "GB", "GiB"] -> {:ok, n <<< 30}
      {n, u} when u in ["T", "t", "TB", "TiB"] -> {:ok, n <<< 40}
      _ -> :error
    end
  end

  defp round_mib(bytes), do: div(bytes, 1 <<< 20) * (1 <<< 20)
  def mib(bytes) when bytes >= 1 <<< 30, do: "#{Float.round(bytes / (1 <<< 30), 1)} GiB"
  def mib(bytes), do: "#{div(bytes, 1 <<< 20)} MiB"

  defp dir_or_parent(path), do: if(File.dir?(path), do: path, else: dir_or_parent(Path.dirname(path)))

  # What a folder holds, in bytes (its files' sizes).
  defp du(path) do
    case File.lstat(path) do
      {:ok, %{type: :directory}} ->
        case File.ls(path) do
          {:ok, names} -> Enum.reduce(names, 0, &(&2 + du(Path.join(path, &1))))
          _ -> 0
        end

      {:ok, %{type: :regular, size: size}} -> size
      _ -> 0
    end
  end

  # -- the image and the kernel --------------------------------------------------------------------

  defp check_native do
    if Sys.native?(), do: :ok, else: {:error, "encrypted homes need Lepton running on its own kernel"}
  end

  # A sparse file: only what is written takes room.
  defp create_image(path, size) do
    File.mkdir_p!(Path.dirname(path))
    File.chmod(Path.dirname(path), 0o700)

    with {:ok, f} <- :file.open(path, [:write, :raw, :binary]),
         {:ok, _} <- :file.position(f, size),
         :ok <- :file.truncate(f),
         :ok <- :file.close(f) do
      File.chmod(path, 0o600)
    end
  end

  defp format(dev, name) do
    with {:ok, fd} <- Lepton.Install.Disk.open(dev) do
      size = with({:ok, s} <- :file.position(fd, :eof), do: s)
      Lepton.Install.Ext2.format(fd, 0, size, "home-" <> name)
      :file.close(fd)
      :ok
    end
  end

  # The image through a loop device and a dm-crypt mapping: `{:ok, "/dev/dm-N"}`.
  @doc false
  def open_image(name, master) do
    load_modules()
    close_device(name)

    with {:ok, loop, loop_fd} <- loop_attach(image_path(name)) do
      size = File.stat!(image_path(name)).size
      result = dm_open(mapper_name(name), loop, div(size, 512), master)
      # (the mapping holds the loop device now; closing ours lets it go when the mapping does)
      :file.close(loop_fd)
      result
    end
  end

  @doc false
  # dm-crypt and AES (built into the Asahi kernel; modules of the lts one).
  def load_modules, do: Enum.each(~w(loop dm-mod dm-crypt ecb xts aes_generic aes-ce-blk aes-neon-blk), &Lepton.Kmod.modprobe/1)

  @doc false
  def close_device(name) do
    case dm_remove(mapper_name(name)) do
      :ok -> :ok
      _ -> :ok
    end
  end

  # -- loop devices: LOOP_CTL_GET_FREE, LOOP_CONFIGURE --------------------------------------------

  @loop_ctl_get_free 0x4C82
  @loop_configure 0x4C0A
  @lo_flags_autoclear 4

  @doc false
  # struct loop_config: the backing file's descriptor, the block size (0:
  # the default), struct loop_info64 (lo_flags at 52, the file name at
  # 56), and 64 reserved bytes.
  def loop_config(file_fd, path) do
    name = path |> binary_part(0, min(byte_size(path), 63)) |> pad(64)
    info = <<0::size(52 * 8), @lo_flags_autoclear::native-32, name::binary, 0::size(64 * 8), 0::size(32 * 8), 0::size(16 * 8)>>
    232 = byte_size(info)
    <<file_fd::native-32, 0::native-32, info::binary, 0::size(64 * 8)>>
  end

  @doc false
  # `{:ok, "/dev/loopN", fd}`: the file through a free loop device (let go when fd closes, after its last user).
  def loop_attach(image) do
    with {:ok, ctl} <- :file.open(~c"/dev/loop-control", [:read, :write, :raw, :binary]),
         {:ok, n, _} <- FD.ioctl(ctl, @loop_ctl_get_free, <<>>) |> tap(fn _ -> :file.close(ctl) end),
         dev = "/dev/loop#{n}",
         {:ok, loop} <- open_retry(dev, 50),
         {:ok, img} <- :file.open(String.to_charlist(image), [:read, :write, :raw, :binary]),
         <<img_fd::native-32>> = :prim_file.get_handle(img),
         result = FD.ioctl(loop, @loop_configure, loop_config(img_fd, image)),
         :file.close(img),
         {:ok, _, _} <- result do
      {:ok, dev, loop}
    else
      {:error, why} -> {:error, "loop device: #{inspect(why)}"}
      other -> {:error, "loop device: #{inspect(other)}"}
    end
  end

  defp open_retry(path, 0), do: :file.open(String.to_charlist(path), [:read, :write, :raw, :binary])

  defp open_retry(path, n) do
    case :file.open(String.to_charlist(path), [:read, :write, :raw, :binary]) do
      {:ok, f} -> {:ok, f}
      _ -> (Process.sleep(20); open_retry(path, n - 1))
    end
  end

  # -- device-mapper: DM_DEV_CREATE, DM_TABLE_LOAD, DM_DEV_SUSPEND (resume), DM_DEV_REMOVE ---------

  @dm_size 312
  @dm_dev_create 3
  @dm_dev_remove 4
  @dm_dev_suspend 6
  @dm_table_load 9

  # _IOWR(0xfd, nr, struct dm_ioctl): 312 bytes, read and written.
  defp dm_request(nr), do: 0xC0000000 ||| @dm_size <<< 16 ||| 0xFD <<< 8 ||| nr

  @doc false
  # struct dm_ioctl (version 4.0.0) for `name`, `extra` (target specs) after it.
  def dm_ioctl_struct(name, extra \\ <<>>, target_count \\ 0, flags \\ 0) do
    <<4::native-32, 0::native-32, 0::native-32, @dm_size + byte_size(extra)::native-32, @dm_size::native-32,
      target_count::native-32, 0::native-32, flags::native-32, 0::native-32, 0::native-32, 0::native-64,
      pad(name, 128)::binary, 0::size(129 * 8), 0::size(7 * 8), extra::binary>>
  end

  @doc false
  # struct dm_target_spec and its parameters (NUL-ended, padded to 8 bytes).
  def dm_target(type, sectors, params) do
    params = params <> <<0>>
    params = params <> :binary.copy(<<0>>, rem(8 - rem(byte_size(params), 8), 8))
    <<0::native-64, sectors::native-64, 0::native-32, 40 + byte_size(params)::native-32, pad(type, 16)::binary, params::binary>>
  end

  @doc false
  # (allow_discards: a file deleted in the home gives its room back to the
  # disk, through the loop device, as a hole in the sparse image. It
  # shows which parts of the image are free, which the image's holes
  # showed already.)
  # `offset`: where the encrypted data starts on `device`, in 512-byte sectors.
  def crypt_params(master, device, offset \\ 0), do: "#{@cipher} #{Base.encode16(master, case: :lower)} 0 #{device} #{offset} 1 allow_discards"

  @doc false
  # A dm-crypt mapping `name` of `sectors`, over `device` from sector `offset`: `{:ok, "/dev/dm-N"}`.
  def dm_open(name, device, sectors, master, offset \\ 0) do
    with {:ok, ctl} <- :file.open(~c"/dev/mapper/control", [:read, :write, :raw, :binary]) do
      try do
        with {:ok, _, out} <- FD.ioctl(ctl, dm_request(@dm_dev_create), dm_ioctl_struct(name)),
             <<_::binary-40, dev::native-64, _::binary>> = out,
             {:ok, _, _} <- FD.ioctl(ctl, dm_request(@dm_table_load), dm_ioctl_struct(name, dm_target("crypt", sectors, crypt_params(master, device, offset)), 1)),
             {:ok, _, _} <- FD.ioctl(ctl, dm_request(@dm_dev_suspend), dm_ioctl_struct(name)) do
          # (the device's minor number, from the kernel's huge encoding: dm-MINOR)
          minor = band(dev, 0xFF) ||| band(dev >>> 12, 0xFFF00)
          node = "/dev/dm-#{minor}"
          wait_for(node, 100)
          {:ok, node}
        else
          {:error, why} ->
            FD.ioctl(ctl, dm_request(@dm_dev_remove), dm_ioctl_struct(name))
            {:error, "device-mapper: #{inspect(why)}"}
        end
      after
        :file.close(ctl)
      end
    else
      {:error, why} -> {:error, "device-mapper: #{inspect(why)} (no /dev/mapper/control)"}
    end
  end

  @doc false
  def dm_remove(name) do
    with {:ok, ctl} <- :file.open(~c"/dev/mapper/control", [:read, :write, :raw, :binary]) do
      result = FD.ioctl(ctl, dm_request(@dm_dev_remove), dm_ioctl_struct(name))
      :file.close(ctl)
      if match?({:ok, _, _}, result), do: :ok, else: result
    end
  end

  defp wait_for(_path, 0), do: :ok
  defp wait_for(path, n), do: if(File.exists?(path), do: :ok, else: (Process.sleep(20); wait_for(path, n - 1)))

  defp pad(bin, n), do: binary_part(bin, 0, min(byte_size(bin), n - 1)) <> :binary.copy(<<0>>, n - min(byte_size(bin), n - 1))

  # -- copying a home ------------------------------------------------------------------------------

  # Everything under `from` into `to` (an empty folder): files, folders and symlinks, modes kept.
  defp copy_tree(from, to) do
    case File.ls(from) do
      {:ok, names} ->
        Enum.reduce_while(names, :ok, fn n, :ok ->
          case copy_entry(Path.join(from, n), Path.join(to, n)) do
            :ok -> {:cont, :ok}
            error -> {:halt, error}
          end
        end)

      {:error, why} ->
        {:error, "#{from}: #{inspect(why)}"}
    end
  end

  defp copy_entry(src, dst) do
    case File.lstat(src) do
      {:ok, %{type: :directory, mode: mode}} ->
        with :ok <- File.mkdir_p(dst), :ok <- copy_tree(src, dst), do: File.chmod(dst, band(mode, 0o7777))

      {:ok, %{type: :symlink}} ->
        with {:ok, target} <- File.read_link(src), do: File.ln_s(target, dst)

      {:ok, %{type: :regular, mode: mode}} ->
        with {:ok, _} <- File.copy(src, dst), do: File.chmod(dst, band(mode, 0o7777))

      # (sockets, FIFOs: nothing to keep)
      {:ok, _} ->
        :ok

      {:error, why} ->
        {:error, "#{src}: #{inspect(why)}"}
    end
  end
end
