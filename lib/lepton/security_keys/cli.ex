defmodule Lepton.SecurityKeys.CLI do
  @moduledoc "The `security-key` command: security keys that log you in (`Lepton.SecurityKeys`)."

  alias Lepton.{FIDO, IO, SecurityKeys, Setup, Users}

  @usage "security-key [list] [-u USER] | add [NAME] | remove [-u USER] NAME | test | info"

  def usage, do: @usage

  def run(args, ctx) do
    {opts, rest} = Lepton.Args.getopt(args, "u:")
    who = opts["u"]

    cond do
      who != nil and ctx.user != "root" and who != ctx.user ->
        Users.denied(ctx, "security-key -u #{who}")

      true ->
        user = who || ctx.user

        case rest do
          r when r in [[], ["list"]] -> list(ctx, user, who)
          ["add" | name] -> add(ctx, user, Enum.join(name, " "))
          [rm | name] when rm in ["remove", "rm"] and name != [] -> remove(ctx, user, Enum.join(name, " "))
          ["test"] -> test(ctx, user)
          ["info"] -> info(ctx)
          _ -> (IO.err(ctx, "usage: " <> @usage); 2)
        end
    end
  end

  defp fail(ctx, why) do
    IO.err(ctx, "security-key: " <> if(is_binary(why), do: why, else: FIDO.describe(why)))
    1
  end

  # -- list --------------------------------------------------------------------------------------

  defp list(ctx, "root", nil) do
    case SecurityKeys.all() do
      [] -> IO.puts(ctx, "No one has a security key. Each user adds their own: security-key add")
      all -> Enum.each(all, &IO.puts(ctx, "#{&1.user}: #{&1.name} (added #{&1.added})"))
    end

    plugged(ctx)
  end

  defp list(ctx, user, _who) do
    case SecurityKeys.list(user) do
      [] ->
        IO.puts(ctx, "#{user} has no security key. Plug one in and type: security-key add")

      keys ->
        IO.puts(ctx, "#{user}'s security keys (a touch logs in, and answers sudo and su):")

        for k <- keys do
          home = if Lepton.Home.encrypted?(user), do: if(Lepton.Home.security_key?(user, k.credential), do: ", opens the encrypted home", else: ", doesn't open the encrypted home"), else: ""
          IO.puts(ctx, "  #{k.name} (added #{k.added}#{home})")
        end
    end

    plugged(ctx)
  end

  defp plugged(ctx) do
    case SecurityKeys.devices() do
      [] -> IO.puts(ctx, "No security key is plugged in.")
      devs -> IO.puts(ctx, "Plugged in: " <> Enum.map_join(devs, ", ", & &1.name))
    end

    0
  end

  # -- add ---------------------------------------------------------------------------------------

  defp add(ctx, "root", _), do: fail(ctx, "root has no password for a key to stand in for (sudo asks for yours: add the key as yourself)")

  defp add(ctx, user, name) do
    with :ok <- if(ctx.tty, do: :ok, else: {:error, "run it on a terminal (it asks for your password, and for touches)"}),
         {:ok, dev} <- one_device(),
         password when is_binary(password) <- Setup.read_secret(ctx, "Password for #{user}: ") || {:error, "cancelled"},
         true <- Users.verify(user, password) || (Process.sleep(1000); {:error, "that isn't #{user}'s password"}),
         mine = SecurityKeys.list(user),
         name = unique(SecurityKeys.clean_name(if(name == "", do: default_name(dev.name), else: name)), mine),
         {:ok, reg} <-
           SecurityKeys.register(dev.path, SecurityKeys.rp(), user,
             exclude: Enum.map(mine, & &1.credential),
             pin: fn -> Setup.read_secret(ctx, "The security key's PIN: ") end,
             say: &say(ctx, &1)
           ),
         {:ok, _} <- SecurityKeys.save(user, name, reg) do
      IO.puts(ctx, "Added #{name}: a touch of it now logs #{user} in, and answers sudo and su (the password still works too).")

      case Lepton.Home.add_security_key(user, reg.id, reg.secret, password) do
        :ok -> IO.puts(ctx, "It opens your encrypted home as well.")
        {:error, why} -> IO.err(ctx, "security-key: your encrypted home still opens only with the password (#{why})")
        :not_encrypted -> :ok
      end

      0
    else
      {:error, :excluded} -> fail(ctx, "that key is one of #{user}'s already (security-key list)")
      {:error, why} -> fail(ctx, why)
    end
  end

  @doc false
  def say(ctx, :touch), do: IO.puts(ctx, "Touch your security key (it blinks)...")
  def say(ctx, :again), do: IO.puts(ctx, "Touch it again, to check it...")

  @doc false
  def one_device do
    case SecurityKeys.devices() do
      [] -> {:error, "plug in your security key first"}
      [dev] -> {:ok, dev}
      _ -> {:error, "more than one security key is plugged in: leave in only the one to add"}
    end
  end

  @doc false
  # "Yubico YubiKey OTP+FIDO+CCID" -> "Yubico YubiKey" (the interfaces left out).
  def default_name(device) do
    case device |> String.split() |> Enum.reject(&String.contains?(&1, "+")) |> Enum.join(" ") do
      "" -> "security key"
      n -> n
    end
  end

  @doc false
  def unique(name, existing) do
    names = MapSet.new(existing, & &1.name)
    if name in names, do: Enum.find(Stream.map(2..99, &"#{name} #{&1}"), &(&1 not in names)), else: name
  end

  # -- remove, test, info -------------------------------------------------------------------------

  defp remove(ctx, user, name) do
    case SecurityKeys.remove(user, name) do
      :ok -> (IO.puts(ctx, "Removed #{name}: it no longer logs #{user} in."); 0)
      {:error, :not_found} -> fail(ctx, "#{user} has no key named #{name} (security-key list)")
    end
  end

  defp test(ctx, user) do
    case SecurityKeys.list(user) do
      [] ->
        fail(ctx, "#{user} has no security key (security-key add)")

      entries ->
        found = fn -> IO.puts(ctx, "Touch your security key (it blinks)...") end

        case SecurityKeys.touch(SecurityKeys.rp(), entries, found: found) do
          {:ok, entry, a} ->
            case SecurityKeys.check(entry, a) do
              :ok -> (IO.puts(ctx, "That is #{entry.name}: it logs #{user} in."); 0)
              {:error, why} -> fail(ctx, "#{entry.name} answered, but didn't check out (#{if why == :counter, do: "its counter went back", else: FIDO.describe(why)})")
            end

          {:error, :none} ->
            fail(ctx, if(SecurityKeys.devices() == [], do: "no security key is plugged in", else: "the key plugged in isn't one of #{user}'s"))

          {:error, why} ->
            fail(ctx, why)
        end
    end
  end

  defp info(ctx) do
    case SecurityKeys.devices() do
      [] ->
        fail(ctx, "no security key is plugged in")

      devs ->
        Enum.each(devs, &info(ctx, &1))
        0
    end
  end

  defp info(ctx, dev) do
    IO.puts(ctx, "#{dev.name} (#{dev.path})")

    with {:ok, h} <- SecurityKeys.open(dev.path) do
      try do
        case FIDO.info(h) do
          {:ok, i} ->
            pin =
              case i.options["clientPin"] do
                true -> "set" <> retries(h, i)
                false -> "not set"
                nil -> "not supported"
              end

            IO.puts(ctx, "  FIDO versions: #{Enum.join(i.versions, ", ")}")
            IO.puts(ctx, "  extensions: #{Enum.join(i.extensions, ", ")}#{if "hmac-secret" in i.extensions, do: "", else: " (no hmac-secret: Lepton can't use it)"}")
            IO.puts(ctx, "  PIN: #{pin}")

          {:error, :invalid} ->
            IO.puts(ctx, "  " <> FIDO.describe(:not_fido2))

          {:error, why} ->
            IO.puts(ctx, "  " <> FIDO.describe(why))
        end
      after
        SecurityKeys.close(h)
      end
    else
      {:error, why} -> IO.puts(ctx, "  can't open it: #{FIDO.describe(why)}")
    end
  end

  defp retries(h, i) do
    case FIDO.pin_retries(h, FIDO.protocol(i)) do
      {:ok, n} -> " (#{n} tries left)"
      _ -> ""
    end
  end
end
