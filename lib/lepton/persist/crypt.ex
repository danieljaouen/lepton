defmodule Lepton.Persist.Crypt do
  @moduledoc """
  An encrypted data partition (`lepton-install --encrypt`): everything on
  `LEPTON-DATA` (homes, accounts, Wi-Fi passwords, apps, logs) encrypted
  with dm-crypt (AES-256-XTS), opened with a password at every start.

  The partition's first MiB is a header, written as text:

      LEPTON-CRYPT 1
      cipher aes-xts-plain64
      offset 2048
      password alice ITERATIONS SALT IV CIPHERTEXT TAG
      recovery ITERATIONS SALT IV CIPHERTEXT TAG

  A random 512-bit key encrypts the rest of the partition (from sector
  2048 on: an ext2 file system, as on a plain install). It is stored
  only wrapped (AES-256-GCM, `Lepton.Home.wrap/4`): once for each account
  that may open the disk, with a key derived from that account's
  password (PBKDF2-SHA512), and once with a recovery key the installer
  shows. `passwd` wraps it again for the new password (`rewrap/2`); the
  data isn't rewritten.

  At boot (`Lepton.Persist.mount/0`) every console asks for the disk's
  password (`ask/1`), before anything on the partition is read; the
  first right answer opens it (a device-mapper `crypt` target, set up
  with `ioctl`s, `Lepton.Home.dm_open/5`). The same password opens that
  account's encrypted home, if it has one (`Lepton.Home`).
  """

  import Bitwise
  alias Lepton.Home

  @magic "LEPTON-CRYPT 1\n"
  @cipher "aes-xts-plain64"
  @header_bytes 1 <<< 20
  @header_sectors div(@header_bytes, 512)
  # The header's text: at most this much (zeros after it).
  @text_bytes 16_384
  @password_iterations 300_000
  @recovery_iterations 10_000
  @aad "lepton-data-v1"
  @mapper "lepton-data"

  @doc "The header's size in bytes: the encrypted data starts after it."
  def header_bytes, do: @header_bytes

  @doc "The name of the data partition's device-mapper device once it is open."
  def mapper, do: @mapper

  @doc "A new key for a disk: 64 random bytes (AES-256-XTS takes two 256-bit keys)."
  def new_master, do: :crypto.strong_rand_bytes(64)

  @doc """
  The header's text for `master`, opened by `users` (`[{name, password}]`)
  and by `recovery` (a recovery key, `Lepton.Home.new_recovery_key/0`).
  """
  def header(master, users, recovery, iterations \\ @password_iterations) do
    slots = for {name, password} <- users, do: "password #{name} #{Home.wrap(master, password, iterations, @aad)}\n"

    @magic <> "cipher #{@cipher}\noffset #{@header_sectors}\n" <> Enum.join(slots) <>
      "recovery #{Home.wrap(master, Home.normalize_recovery(recovery), min(iterations, @recovery_iterations), @aad)}\n"
  end

  @doc "Parse a header's text: `{:ok, %{cipher, offset, users: %{name => wrapped}, recovery}}` or `:error`."
  def parse(@magic <> rest) do
    fields =
      for line <- String.split(rest, "\n", trim: true), reduce: %{users: %{}} do
        acc ->
          case String.split(line, " ", parts: 2) do
            ["password", v] ->
              [name, wrapped] = String.split(v, " ", parts: 2)
              %{acc | users: Map.put(acc.users, name, wrapped)}

            ["offset", v] -> Map.put(acc, :offset, String.to_integer(v))
            ["cipher", v] -> Map.put(acc, :cipher, v)
            ["recovery", v] -> Map.put(acc, :recovery, v)
            _ -> acc
          end
      end

    if fields[:offset] && fields[:cipher] == @cipher, do: {:ok, fields}, else: :error
  rescue
    _ -> :error
  end

  def parse(_), do: :error

  @doc """
  The disk's key from a parsed header, with `secret`: an account's
  password, or the recovery key. `{:ok, master, name | :recovery}` or
  `:error`.
  """
  def open_key(%{users: users} = h, secret) do
    Enum.find_value(users, fn {name, wrapped} ->
      case Home.unwrap(wrapped, secret, @aad) do
        {:ok, master} -> {:ok, master, name}
        :error -> nil
      end
    end) ||
      case h[:recovery] && Home.unwrap(h.recovery, Home.normalize_recovery(secret), @aad) do
        {:ok, master} -> {:ok, master, :recovery}
        _ -> :error
      end
  end

  # -- on the disk ------------------------------------------------------------------------------------

  @doc "Write header `text` at byte `offset` of the open disk `fd` (the partition's start), zeros after it."
  def write_header(fd, offset, text) when byte_size(text) <= @text_bytes do
    :ok = :file.pwrite(fd, offset, text <> :binary.copy(<<0>>, @text_bytes - byte_size(text)))
  end

  @doc "The header at byte `offset` of `device` (the partition's start): `{:ok, parsed}`, or `:error` (no header: not encrypted)."
  def read_header(device, offset \\ 0) do
    with {:ok, f} <- :file.open(String.to_charlist(device), [:read, :raw, :binary]) do
      data =
        try do
          case :file.pread(f, offset, @text_bytes) do
            {:ok, d} -> d
            _ -> ""
          end
        after
          :file.close(f)
        end

      data |> String.split(<<0>>, parts: 2) |> hd() |> parse()
    else
      _ -> :error
    end
  end

  @doc "Is there a Lepton disk header at the start of `device`?"
  def encrypted?(device) do
    case :file.open(String.to_charlist(device), [:read, :raw, :binary]) do
      {:ok, f} ->
        try do
          :file.pread(f, 0, byte_size(@magic)) == {:ok, @magic}
        after
          :file.close(f)
        end

      _ ->
        false
    end
  end

  @doc """
  Open the encrypted data on `device`: the partition that starts at
  sector `start` of it (0: `device` is the partition), `sectors` long,
  its header's `offset` sectors in. `{:ok, "/dev/dm-N"}`.
  """
  def open(device, master, start, sectors, name \\ @mapper, offset \\ @header_sectors) do
    Home.load_modules()
    Home.dm_remove(name)
    Home.dm_open(name, device, sectors - offset, master, start + offset)
  end

  @doc "Close mapping `name` (its file system unmounted first)."
  def close(name \\ @mapper), do: Home.dm_remove(name)

  @doc "A block device's size in 512-byte sectors (from sysfs)."
  def sectors(device) do
    case File.read("/sys/class/block/#{Path.basename(device)}/size") do
      {:ok, text} -> String.to_integer(String.trim(text))
      _ -> nil
    end
  end

  # -- the running system ----------------------------------------------------------------------------

  @doc "The data partition's device when it is encrypted and open (nil otherwise)."
  def device, do: :persistent_term.get({__MODULE__, :device}, nil)

  @doc "Is the data partition encrypted (and open, as it is once Lepton runs from it)?"
  def active?, do: device() != nil

  @doc false
  # Kept while Lepton runs: the key, to wrap it for a new password (`rewrap/2`).
  # (the kernel holds it too, in the mapping's table: root could read it there)
  def remember(device, master), do: :persistent_term.put({__MODULE__, :device}, device) && :persistent_term.put({__MODULE__, :master}, master)

  @doc "May `name`'s password open the disk?"
  def slot?(name) do
    with dev when is_binary(dev) <- device(),
         {:ok, h} <- read_header(dev) do
      Map.has_key?(h.users, name)
    else
      _ -> false
    end
  end

  @doc """
  `name`'s password changed: the disk's key is wrapped with the new one.
  `:ok`, `:none` (the disk isn't encrypted, or `name` can't open it) or
  `{:error, why}`.
  """
  def rewrap(name, password), do: update_slots(name, fn users -> if Map.has_key?(users, name), do: Map.put(users, name, {:new, password}) end)

  @doc """
  `name` removed (`userdel`): their password no longer opens the disk.
  Not the last account that opens it: the disk would then open with the
  recovery key only.
  """
  def remove(name), do: update_slots(name, fn users -> if Map.has_key?(users, name) and map_size(users) > 1, do: Map.delete(users, name) end)

  defp update_slots(_name, change) do
    with dev when is_binary(dev) <- device(),
         master when is_binary(master) <- :persistent_term.get({__MODULE__, :master}, nil),
         {:ok, h} <- read_header(dev),
         users when is_map(users) <- change.(h.users) do
      lines =
        for {n, v} <- Enum.sort(users) do
          wrapped = case v do
            {:new, password} -> Home.wrap(master, password, @password_iterations, @aad)
            w -> w
          end

          "password #{n} #{wrapped}\n"
        end

      text = @magic <> "cipher #{h.cipher}\noffset #{h.offset}\n" <> Enum.join(lines) <> "recovery #{h.recovery}\n"

      case :file.open(String.to_charlist(dev), [:read, :write, :raw, :binary]) do
        {:ok, f} ->
          try do
            write_header(f, 0, text)
            :file.sync(f)
            :ok
          after
            :file.close(f)
          end

        {:error, why} ->
          {:error, "can't write the disk's header: #{inspect(why)}"}
      end
    else
      _ -> :none
    end
  end

  # -- asking at boot ----------------------------------------------------------------------------------

  @doc """
  Ask every console for the disk's password until one gives a password
  (or the recovery key) that opens `header`. Returns `{master, who,
  secret}`. The consoles' terminals are kept for their logins
  (`Lepton.Session.open_tty/1`).
  """
  def ask(header) do
    consoles = Lepton.Init.consoles()
    consoles = if consoles == [], do: ["/dev/console"], else: consoles
    parent = self()

    for dev <- consoles do
      tty = Lepton.Session.open_tty(dev)
      spawn(fn -> prompt(tty, dev, header, parent) end)
    end

    receive do
      {:unlocked, master, who, secret} ->
        # (the other consoles stop asking within a second: Lepton.Setup)
        Lepton.Setup.answered(:disk_password)
        {master, who, secret}
    end
  end

  defp prompt(tty, dev, header, parent) do
    ctx = Lepton.Session.login_ctx(tty, dev)
    Lepton.IO.write(ctx, "\r\nLepton OS #{Lepton.Init.version()}: the data on this disk is encrypted.\r\n")
    prompt_loop(ctx, header, parent)
  end

  defp prompt_loop(ctx, header, parent) do
    case Lepton.Setup.read_secret(ctx, "Disk password: ", :disk_password) do
      nil ->
        if not Lepton.Setup.answered?(:disk_password), do: prompt_loop(ctx, header, parent)

      "" ->
        prompt_loop(ctx, header, parent)

      secret ->
        case open_key(header, secret) do
          {:ok, master, who} ->
            send(parent, {:unlocked, master, who, secret})

          :error ->
            if not Lepton.Setup.answered?(:disk_password) do
              Process.sleep(1500)
              Lepton.IO.write(ctx, "Sorry, that doesn't open it (your password, or the recovery key).\r\n")
              prompt_loop(ctx, header, parent)
            end
        end
    end
  end
end
