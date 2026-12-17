defmodule Lepton.SecurityKeys do
  @moduledoc """
  Security keys (FIDO2: YubiKeys...) in place of a password: a touch of a
  registered key logs in at the console, and answers `sudo` and `su`
  (`ask/4`); the vault uses the same machinery for its own keys
  (`Lepton.Vault`).

  A registration is a credential made on the key (`Lepton.FIDO`) for the
  relying party `"lepton:login"` (the vault's: `"lepton:vault"`), kept in
  the state directory's `security-keys` (root's alone, mode 600), a line
  each:

      user:name:credential:public key:salt:counter:added

  (base64url; the name has no colons). Logging in checks the key's
  signature with the public key, over a fresh challenge, and that its
  counter went up (a cloned key's falls behind). The salt gets the key's
  hmac-secret, which opens an encrypted home (`Lepton.Home`): a key line
  in its key file wraps the home's key with it.

  A touch (`start/3`) first asks each key plugged in, without a touch,
  whether it holds one of the credentials (so only the right key blinks),
  then waits on those for a touch, asking again whenever one gives up
  waiting (they do after about 30 seconds), until one is touched or it is
  cancelled.
  """

  require Logger
  alias Lepton.{FIDO, Persist, Setup}
  alias Lepton.FIDO.HID

  @rp "lepton:login"

  def rp, do: @rp

  # -- registrations ------------------------------------------------------------------------------

  defp file, do: Persist.state_path("security-keys")

  @doc "Every registration: `[%{user, name, credential, public_key, salt, counter, added}]`."
  def all do
    case File.read(file()) do
      {:ok, text} ->
        for line <- String.split(text, "\n", trim: true),
            [user, name, cred, pub, salt, counter, added] <- [String.split(line, ":")],
            {:ok, cred} <- [Base.url_decode64(cred, padding: false)],
            {:ok, pub} <- [Base.url_decode64(pub, padding: false)],
            {:ok, salt} <- [Base.url_decode64(salt, padding: false)],
            {counter, ""} <- [Integer.parse(counter)] do
          %{user: user, name: name, credential: cred, public_key: pub, salt: salt, counter: counter, added: added}
        end

      _ ->
        []
    end
  end

  @doc "`user`'s keys."
  def list(user), do: Enum.filter(all(), &(&1.user == user))

  defp write(regs) do
    lines =
      for r <- regs do
        Enum.join([r.user, r.name, b64(r.credential), b64(r.public_key), b64(r.salt), r.counter, r.added], ":") <> "\n"
      end

    path = file()
    File.mkdir_p!(Path.dirname(path))
    File.write!(path <> ".new", lines)
    File.chmod!(path <> ".new", 0o600)
    File.rename!(path <> ".new", path)
    :ok
  end

  defp b64(bin), do: Base.url_encode64(bin, padding: false)

  @doc "A key's name as kept: no colons or control characters, 40 characters at most."
  def clean_name(name), do: name |> String.replace(~r/[:\p{Cc}]/u, "") |> String.trim() |> String.slice(0, 40)

  @doc "Keep a registration (`register/4`'s) for `user` as `name`."
  def save(user, name, reg) do
    entry = %{user: user, name: name, credential: reg.id, public_key: reg.public_key, salt: reg.salt, counter: 0, added: Date.utc_today() |> Date.to_iso8601()}
    write(all() ++ [entry])
    Logger.info("security keys: #{user} added the key #{name}")
    {:ok, entry}
  end

  @doc "Forget `user`'s key `name` (and the encrypted home's key line for it): `:ok` or `{:error, :not_found}`."
  def remove(user, name) do
    {gone, kept} = Enum.split_with(all(), &(&1.user == user and &1.name == name))

    if gone == [] do
      {:error, :not_found}
    else
      write(kept)
      Enum.each(gone, &Lepton.Home.remove_security_key(user, &1.credential))
      Logger.info("security keys: #{user} removed the key #{name}")
      :ok
    end
  end

  @doc "Forget all of `user`'s keys (the account is being deleted)."
  def remove_user(user), do: if(list(user) != [], do: write(Enum.reject(all(), &(&1.user == user))), else: :ok)

  # The counter went up (a key that counts nothing says 0 every time).
  defp counted(entry, counter) do
    if counter > entry.counter or (counter == 0 and entry.counter == 0) do
      write(Enum.map(all(), &if(&1.credential == entry.credential and &1.user == entry.user, do: %{&1 | counter: counter}, else: &1)))
      :ok
    else
      Logger.warning("security keys: #{entry.user}'s key #{entry.name} counted #{counter}, after #{entry.counter}: a copy of it?")
      {:error, :counter}
    end
  end

  # -- Firefox ------------------------------------------------------------------------------------------
  #
  # Firefox, running as the user (`Lepton.RunAs`), opens security keys
  # itself, for websites. Lepton has no udev to give the person at the
  # desktop their devices (its "uaccess"), so this does: the keys' nodes
  # are made the user's whose Firefox started last, then and whenever a
  # key is plugged in (`Lepton.USB`). Lepton itself reads them as root
  # either way.

  @doc "The keys plugged in, and those plugged in later, are `user`'s to open (their Firefox started)."
  def share_with(%{uid: uid, name: name}) do
    :persistent_term.put({__MODULE__, :desktop}, {uid, name})
    share()
  end

  @doc "The keys plugged in made the desktop user's (`share_with/1`), if there is one."
  def share do
    case :persistent_term.get({__MODULE__, :desktop}, nil) do
      {uid, name} ->
        for d <- HID.devices(), match?({:ok, %{uid: owner}} when owner != uid, File.stat(d.path)), File.chown(d.path, uid) == :ok do
          File.chmod(d.path, 0o600)
          Logger.info("security keys: #{d.path} (#{d.name}) is #{name}'s, for Firefox")
          d.path
        end

      nil ->
        []
    end
  end

  @doc false
  # Plugged in: its node comes a moment after the USB device does.
  def share_soon do
    if :persistent_term.get({__MODULE__, :desktop}, nil) do
      spawn(fn -> for _ <- 1..5, do: (share(); Process.sleep(400)) end)
    end

    :ok
  end

  # -- making a credential --------------------------------------------------------------------------

  @doc "The keys plugged in (`Lepton.FIDO.HID.devices/0`)."
  def devices do
    case Application.get_env(:lepton, :security_key_devices) do
      # (tests: software keys, `{devices, open}`, `open` giving a `Lepton.FIDO` function device)
      {devices, _open} -> devices
      nil -> HID.devices()
    end
  end

  @doc false
  def open(path) do
    case Application.get_env(:lepton, :security_key_devices) do
      {_devices, open} -> open.(path)
      nil -> HID.open(path)
    end
  end

  @doc false
  def close(%HID{} = dev), do: HID.close(dev)
  def close(_), do: :ok

  @doc """
  A new credential on the key at `path` for `rp`: `{:ok, %{id,
  public_key, salt, secret}}`, after two touches (one makes it, one
  checks it and gets its hmac-secret for the new salt). Options:

    * `exclude:` credential IDs: `{:error, :excluded}` if the key holds
      one (it is registered already);
    * `pin:` a function asked for the key's PIN when it wants one (nil:
      give up);
    * `say:` a function given what to tell the person (`:touch`,
      `:again`).
  """
  def register(path, rp, user, opts \\ []) do
    say = opts[:say] || fn _ -> :ok end

    with {:ok, dev} <- open(path) do
      try do
        with {:ok, info} <- FIDO.info(dev),
             :ok <- usable(info),
             :ok <- not_registered(dev, rp, opts[:exclude] || []),
             {:ok, token} <- token(dev, info, opts[:pin]),
             _ = say.(:touch),
             {:ok, cred} <- FIDO.make_credential(dev, rp, user, pin_token: token),
             salt = :crypto.strong_rand_bytes(32),
             _ = say.(:again),
             {:ok, a} <- FIDO.get_assertion(dev, rp, [cred.id], salt: salt, protocol: FIDO.protocol(info)),
             true <- FIDO.verify(a, cred.public_key, rp) || {:error, :bad_signature} do
          {:ok, Map.merge(cred, %{salt: salt, secret: a.secret})}
        end
      after
        close(dev)
      end
    end
  end

  defp usable(info) do
    cond do
      "FIDO_2_0" not in info.versions and "FIDO_2_1" not in info.versions and "FIDO_2_1_PRE" not in info.versions -> {:error, :not_fido2}
      "hmac-secret" not in info.extensions -> {:error, :no_hmac_secret}
      true -> :ok
    end
  end

  # (asked without a touch, so it says at once, rather than after one as makeCredential's exclude list would)
  defp not_registered(_dev, _rp, []), do: :ok

  defp not_registered(dev, rp, ids) do
    case FIDO.get_assertion(dev, rp, ids, up: false) do
      {:ok, _} -> {:error, :excluded}
      _ -> :ok
    end
  end

  defp token(dev, info, ask) do
    if FIDO.pin_needed?(info) do
      case ask && ask.() do
        pin when is_binary(pin) and pin != "" -> FIDO.pin_token(dev, pin, FIDO.protocol(info))
        _ -> {:error, :pin_required}
      end
    else
      {:ok, nil}
    end
  end

  # -- touches ---------------------------------------------------------------------------------------

  @doc """
  Wait for a touch of a key holding one of `entries` (maps with
  `:credential` and `:salt`) for `rp`, in a new process: its pid, which
  sends the caller `{:security_key, pid, result}` once, `result` being
  `{:ok, entry, assertion}` (the assertion's `secret` the hmac-secret
  for the entry's salt), or `{:error, :none}` when no key plugged in
  holds one, or another error. `found:` is called (in that process) once
  a key holding one is found, before the touch. `cancel/1` stops it.
  """
  def start(rp, entries, opts \\ []) do
    caller = self()

    spawn(fn ->
      Process.flag(:trap_exit, true)
      mon = Process.monitor(caller)
      send(caller, {:security_key, self(), touch(rp, entries, opts[:found], mon)})
    end)
  end

  @doc "Stop a `start/3`: the keys stop waiting (blinking) before it returns."
  def cancel(pid) do
    ref = Process.monitor(pid)
    send(pid, :cancel)

    receive do
      {:DOWN, ^ref, _, _, _} -> :ok
    after
      3000 -> Process.exit(pid, :kill)
    end

    # (its answer, if it came first, isn't left behind)
    receive do
      {:security_key, ^pid, _} -> :ok
    after
      0 -> :ok
    end
  end

  @doc "`start/3`, waited for: `{:ok, entry, assertion}` or `{:error, why}`."
  def touch(rp, entries, opts \\ []) do
    pid = start(rp, entries, opts)

    receive do
      {:security_key, ^pid, result} -> result
    end
  end

  defp touch(_rp, [], _found, _mon), do: {:error, :none}

  defp touch(rp, entries, found, mon) do
    me = self()
    workers = for d <- devices(), do: spawn_link(fn -> worker(me, d.path, rp, entries) end)
    collect(workers, MapSet.new(workers), found, mon, nil)
  end

  # The workers' news, until one is touched, they all give up, or it is cancelled.
  defp collect(workers, live, found, mon, err) do
    if MapSet.size(live) == 0 do
      {:error, err || :none}
    else
      receive do
        {:found, _w} ->
          if found, do: found.()
          collect(workers, live, nil, mon, err)

        {:touched, w, entry, a} ->
          stop(MapSet.delete(live, w))
          {:ok, entry, a}

        {:EXIT, w, reason} ->
          err = if reason in [:normal, :none], do: err, else: (match?({:error, _}, reason) && elem(reason, 1)) || err
          collect(workers, MapSet.delete(live, w), found, mon, err)

        msg when msg == :cancel or (is_tuple(msg) and elem(msg, 0) == :DOWN and elem(msg, 1) == mon) ->
          stop(live)
          {:error, :cancelled}
      end
    end
  end

  defp stop(live) do
    Enum.each(live, &send(&1, :fido_cancel))

    for w <- live do
      receive do
        {:EXIT, ^w, _} -> :ok
      after
        2500 -> Process.exit(w, :kill)
      end
    end
  end

  # One key: does it hold one of the credentials? Then ask for the touch
  # (again each time it stops waiting).
  defp worker(coord, path, rp, entries) do
    case open(path) do
      {:ok, dev} ->
        result =
          try do
            with {:ok, info} <- FIDO.info(dev),
                 {:ok, %{credential: id}} <- FIDO.get_assertion(dev, rp, Enum.map(entries, & &1.credential), up: false),
                 %{} = entry <- Enum.find(entries, &(&1.credential == id)) || {:error, :none} do
              send(coord, {:found, self()})
              wait_touch(coord, dev, rp, entry, FIDO.protocol(info))
            end
          after
            close(dev)
          end

        exit(
          case result do
            :ok -> :normal
            {:error, :no_credentials} -> :none
            {:error, :cancelled} -> :normal
            other -> other
          end
        )

      _ ->
        exit(:normal)
    end
  end

  defp wait_touch(coord, dev, rp, entry, protocol) do
    case FIDO.get_assertion(dev, rp, [entry.credential], salt: entry.salt, protocol: protocol) do
      {:ok, a} -> (send(coord, {:touched, self(), entry, a}); :ok)
      {:error, :timeout} -> wait_touch(coord, dev, rp, entry, protocol)
      {:error, :no_credentials} -> {:error, :none}
      {:error, _} = e -> e
    end
  end

  # -- logging in ---------------------------------------------------------------------------------------

  @doc """
  Is `user`'s key in this touch, signed for a fresh challenge and counted
  on? `:ok` or `{:error, why}`.
  """
  def check(entry, assertion) do
    cond do
      not FIDO.verify(assertion, entry.public_key, @rp) -> {:error, :bad_signature}
      true -> counted(entry, assertion.counter)
    end
  end

  @doc """
  Ask for `user`'s password on the terminal, or a touch of one of their
  keys (if they have any, and one is plugged in): `prompt` is shown when
  only a password will do, `key_prompt` when a touch would too.
  `{:password, password}`, `{:key, entry, secret}` (checked: `check/2`),
  or nil (cancelled).
  """
  def ask(ctx, user, prompt, key_prompt) do
    case prompt(ctx, @rp, list(user), prompt, key_prompt) do
      {:touch, entry, a} -> key_result(ctx, entry, a, prompt)
      other -> other
    end
  end

  @doc """
  Ask on the terminal for a password, or a touch of a key holding one of
  `entries` for `rp` (when one is plugged in): `prompt` is shown when
  only a password will do, `key_prompt` when a touch would too.
  `{:password, password}`, `{:touch, entry, assertion}` (not checked), or
  nil (cancelled).
  """
  def prompt(ctx, rp, entries, prompt, key_prompt) do
    if entries == [] or devices() == [] do
      wrap(Setup.read_secret(ctx, prompt))
    else
      me = self()
      tag = make_ref()
      pid = start(rp, entries, found: fn -> send(me, {:security_key_found, tag}) end)

      # (asking the keys whether they hold one takes a moment: the prompt waits for it)
      receive do
        {:security_key_found, ^tag} ->
          ask_both(ctx, pid, key_prompt)

        {:security_key, ^pid, _} ->
          wrap(Setup.read_secret(ctx, prompt))
      after
        3000 ->
          cancel(pid)
          wrap(Setup.read_secret(ctx, prompt))
      end
    end
  end

  defp ask_both(ctx, pid, key_prompt) do
    poll = fn ->
      receive do
        {:security_key, ^pid, {:ok, entry, a}} -> {:done, {entry, a}}
        {:security_key, ^pid, {:error, :none}} -> nil
        {:security_key, ^pid, {:error, why}} -> {:say, "(the security key: #{FIDO.describe(why)}; type the password)"}
      after
        0 -> nil
      end
    end

    case Setup.read_secret_or(ctx, key_prompt, poll) do
      {:done, {entry, a}} ->
        {:touch, entry, a}

      pw ->
        cancel(pid)
        wrap(pw)
    end
  end

  defp key_result(ctx, entry, a, prompt) do
    case check(entry, a) do
      :ok ->
        {:key, entry, a.secret}

      {:error, why} ->
        Lepton.IO.write(ctx, "That security key didn't check out (#{if why == :counter, do: "its counter went back", else: FIDO.describe(why)}).\r\n")
        wrap(Setup.read_secret(ctx, prompt))
    end
  end

  defp wrap(nil), do: nil
  defp wrap(pw), do: {:password, pw}

  @doc "Is `answer` (from `ask/4`) `user`'s: their password, or a touch of their key?"
  def verified?(user, {:password, pw}), do: Lepton.Users.verify(user, pw)
  def verified?(user, {:key, %{user: user}, _secret}), do: true
  def verified?(_user, _answer), do: false

  @doc """
  `user`'s encrypted home unlocked with `answer` (from `ask/4`), if it is
  locked: `:ok` or `{:error, why}`.
  """
  def unlock_home(user, {:password, pw}), do: Lepton.Home.unlock_on_login(user, pw)

  def unlock_home(user, {:key, entry, secret}) do
    cond do
      not Lepton.Home.locked?(user) -> :ok
      not Lepton.Home.security_key?(user, entry.credential) -> {:error, "the key #{entry.name} doesn't open it: it was added before the home was encrypted"}
      true -> Lepton.Home.unlock_on_login(user, {:security_key, entry.credential, secret})
    end
  end
end
