defmodule Lepton.Passkeys do
  @moduledoc """
  Passkeys, kept in the Passwords vault (`Lepton.Vault`), for Firefox.

  Firefox on Linux has no passkey store of its own: it uses security keys
  (FIDO2), which it finds as USB HID devices. So Lepton is one: a virtual
  security key (`Lepton.Passkeys.Device`, through the kernel's `uhid`)
  for each user whose Firefox runs, answering CTAP2, the security keys'
  protocol, here. Its passkeys are items of the user's vault (kind
  `passkey`): the site, the account, and the private key, encrypted with
  the rest. Making or using one asks first, in the Passwords window
  (`Lepton.Vault.UI`): which site, which account, Return to allow and
  Escape not to; with the vault locked, its master password, which is
  the user verification the site may ask for.

  ## CTAP2

  `handle/3` takes a command (its byte, then its CBOR parameters) and
  returns the answer (a status byte, then CBOR):

    * `authenticatorGetInfo` (4): FIDO_2_0, discoverable credentials
      (`rk`), user presence and built-in user verification (`uv`), no PIN.
    * `authenticatorMakeCredential` (1): a P-256 key (ES256), its passkey
      saved in the vault (one per site and account: a new one replaces
      it), and "packed" self attestation (signed with the passkey itself).
    * `authenticatorGetAssertion` (2): the passkeys of the site, those the
      site names (`allowList`) or else the discoverable ones; with
      several, the window asks which. Firefox first asks without user
      presence (`up: false`) which of a site's credentials are here; that
      answers without asking, unless the vault is locked: then it's
      unlocked for it, and the request that follows (the same client
      data) doesn't ask again.

  Firefox's dummy makeCredential (for the site `make.me.blink`), sent only
  to see the key answer, is answered at once: nothing asked, nothing kept.

  The signature counter stays 0, as passkeys' do (they may be copied).
  """

  alias Lepton.{CBOR, Vault}

  import Bitwise

  # Lepton's AAGUID: who made the authenticator (random, fixed).
  @aaguid <<0x6C, 0x65, 0x70, 0x74, 0x6F, 0x6E, 0x40, 0x4B, 0x9A, 0x3E, 0x51, 0x2F, 0xC8, 0x77, 0x0D, 0x61>>

  # Statuses.
  @ok 0x00
  @invalid_command 0x01
  @invalid_cbor 0x12
  @missing_parameter 0x14
  @credential_excluded 0x19
  @unsupported_algorithm 0x26
  @operation_denied 0x27
  @keepalive_cancel 0x2D
  @no_credentials 0x2E
  @user_action_timeout 0x2F
  @not_allowed 0x30

  # authData flags.
  @up 0x01
  @uv 0x04
  @at 0x40

  @es256 -7

  # The site of Firefox's dummy request (authenticator-rs's `MakeCredentials::dummy`).
  @blink "make.me.blink"

  def aaguid, do: @aaguid

  @doc """
  Answer CTAP2 command `cmd` with CBOR parameters `params` for `ctx`:
  `%{user:, path:` (the vault)`, confirm:` (asks the user: see
  `Lepton.Passkeys.Device`)`, granted?:, grant:` (the client data hashes a
  silent request unlocked the vault for)`}`.
  """
  def handle(cmd, params, ctx) do
    case decode(params) do
      {:ok, args} -> run(cmd, args, ctx)
      :error -> <<@invalid_cbor>>
    end
  end

  defp decode(""), do: {:ok, %{}}

  defp decode(bin) do
    case CBOR.decode(bin) do
      {:ok, m, _} when is_map(m) -> {:ok, m}
      _ -> :error
    end
  end

  defp run(0x04, _args, _ctx), do: reply(info())
  defp run(0x01, args, ctx), do: make_credential(args, ctx)
  defp run(0x02, args, ctx), do: get_assertion(args, ctx)
  # Reset would delete every passkey: not from a web page. (The vault does that.)
  defp run(0x07, _args, _ctx), do: <<@not_allowed>>
  defp run(_cmd, _args, _ctx), do: <<@invalid_command>>

  @doc "What authenticatorGetInfo says."
  def info do
    %{
      1 => ["FIDO_2_0"],
      3 => {:bytes, @aaguid},
      4 => %{"rk" => true, "up" => true, "uv" => true, "plat" => false},
      5 => 1200,
      9 => ["usb"],
      10 => [%{"alg" => @es256, "type" => "public-key"}]
    }
  end

  defp reply(map), do: <<@ok>> <> CBOR.encode(map)

  # -- makeCredential ------------------------------------------------------------------------

  # Firefox's "blink" request: no site's, only to see the key answer. It
  # sends it when none of the key's passkeys is the site's (after asking,
  # without a touch, which are): answered at once, with a key made and
  # forgotten, nothing asked, nothing kept. And when it chooses among keys
  # (a security key is plugged in too), straight after getInfo, taking the
  # first to answer: then the window asks whether to use Passwords (a
  # touch of the other key is the other answer: Firefox cancels this).
  defp make_credential(%{2 => %{"id" => @blink}} = args, %{choosing: true} = ctx) do
    case answer(ctx.confirm.(%{kind: :select, rp: @blink})) do
      :allow -> make_credential(args, %{ctx | choosing: false})
      status -> <<status>>
    end
  end

  defp make_credential(%{1 => {:bytes, cdh}, 2 => %{"id" => @blink}}, ctx) do
    # (Lepton 1.90.0 asked, and kept one if allowed: gone now, with the vault open)
    if Vault.unlocked?(ctx.user, ctx.path) do
      Vault.update(ctx.user, ctx.path, fn items ->
        case Enum.split_with(items, &(&1["kind"] == "passkey" and &1["site"] == @blink)) do
          {[], _} -> {:error, :unchanged}
          {_, kept} -> {:ok, kept, nil}
        end
      end)
    end

    {pub, priv} = :crypto.generate_key(:ecdh, :secp256r1)
    auth = auth_data(@blink, @up ||| @at, attested(:crypto.strong_rand_bytes(32), pub))
    sig = :crypto.sign(:ecdsa, :sha256, auth <> cdh, [priv, :secp256r1])
    reply(%{1 => "packed", 2 => {:bytes, auth}, 3 => %{"alg" => @es256, "sig" => {:bytes, sig}}})
  end

  defp make_credential(args, ctx) do
    with {:bytes, cdh} <- args[1] || :missing,
         %{"id" => rp} = rp_entity when is_binary(rp) <- args[2] || :missing,
         %{"id" => {:bytes, user_id}} = user <- args[3] || :missing,
         params when is_list(params) <- args[4] || :missing,
         true <- Enum.any?(params, &match?(%{"alg" => @es256, "type" => "public-key"}, &1)) || :algorithm do
      account = user["name"] || user["displayName"] || "(no name)"
      ask = %{kind: :register, rp: rp, rp_name: rp_entity["name"], account: account}

      with :allow <- answer(ctx.confirm.(ask)),
           {:ok, items} <- Vault.items(ctx.user, ctx.path),
           false <- excluded?(items, rp, args[5]) do
        {pub, priv} = :crypto.generate_key(:ecdh, :secp256r1)
        cred_id = :crypto.strong_rand_bytes(32)
        options = args[7] || %{}

        fields = %{
          "kind" => "passkey",
          "title" => rp_entity["name"] || rp,
          "site" => rp,
          "username" => account,
          "passkey_display" => user["displayName"] || "",
          "passkey_user" => b64(user_id),
          "passkey_id" => b64(cred_id),
          "passkey_key" => b64(priv),
          "passkey_discoverable" => if(options["rk"] == true, do: "yes", else: "no")
        }

        # (one passkey for a site and account: a new one replaces the old)
        save = fn items ->
          kept = Enum.reject(items, &(&1["kind"] == "passkey" and &1["site"] == rp and &1["passkey_user"] == fields["passkey_user"]))
          {:ok, [Vault.new_item(fields) | kept], nil}
        end

        case Vault.update(ctx.user, ctx.path, save) do
          {:ok, _} ->
            auth = auth_data(rp, @up ||| @uv ||| @at, attested(cred_id, pub))
            sig = :crypto.sign(:ecdsa, :sha256, auth <> cdh, [priv, :secp256r1])
            reply(%{1 => "packed", 2 => {:bytes, auth}, 3 => %{"alg" => @es256, "sig" => {:bytes, sig}}})

          {:error, _} ->
            <<@operation_denied>>
        end
      else
        true -> <<@credential_excluded>>
        {:error, _} -> <<@operation_denied>>
        status when is_integer(status) -> <<status>>
      end
    else
      :algorithm -> <<@unsupported_algorithm>>
      _ -> <<@missing_parameter>>
    end
  end

  defp excluded?(items, rp, list) when is_list(list) do
    ids = for %{"id" => {:bytes, id}} <- list, do: b64(id)
    Enum.any?(passkeys(items, rp), &(&1["passkey_id"] in ids))
  end

  defp excluded?(_, _, _), do: false

  # The attested credential data: AAGUID, the credential's id, its public key (COSE).
  defp attested(cred_id, <<4, x::binary-32, y::binary-32>>) do
    cose = CBOR.encode(%{1 => 2, 3 => @es256, -1 => 1, -2 => {:bytes, x}, -3 => {:bytes, y}})
    @aaguid <> <<byte_size(cred_id)::16>> <> cred_id <> cose
  end

  defp auth_data(rp, flags, extra \\ ""), do: :crypto.hash(:sha256, rp) <> <<flags, 0::32>> <> extra

  # -- getAssertion --------------------------------------------------------------------------

  defp get_assertion(args, ctx) do
    with rp when is_binary(rp) <- args[1] || :missing,
         {:bytes, cdh} <- args[2] || :missing do
      allow = for %{"id" => {:bytes, id}} <- List.wrap(args[3]), do: b64(id)
      up? = (args[5] || %{})["up"] != false
      find = fn -> candidates(ctx, rp, allow) end

      cond do
        # Which of these are here? (No one asked; but a locked vault must open.)
        not up? ->
          with :ok <- ensure_unlocked(ctx, rp, cdh) do
            case find.() do
              [item | _] -> assertion(item, rp, cdh, 0, allow == [])
              [] -> <<@no_credentials>>
            end
          end
          |> status()

        # The silent request that came first unlocked the vault for this one.
        ctx.granted?.(cdh) and length(find.()) == 1 ->
          assertion(hd(find.()), rp, cdh, @up ||| @uv, allow == [])

        true ->
          case ctx.confirm.(%{kind: :sign_in, rp: rp, find: find}) do
            {:allow, id} ->
              case Enum.find(find.(), &(&1["id"] == id)) do
                nil -> <<@no_credentials>>
                item -> assertion(item, rp, cdh, @up ||| @uv, allow == [])
              end

            :none -> <<@no_credentials>>
            other -> <<answer(other)>>
          end
      end
    else
      _ -> <<@missing_parameter>>
    end
  end

  defp status(bin) when is_binary(bin), do: bin
  defp status(code) when is_integer(code), do: <<code>>

  defp ensure_unlocked(ctx, rp, cdh) do
    if Vault.unlocked?(ctx.user, ctx.path) do
      :ok
    else
      case answer(ctx.confirm.(%{kind: :unlock, rp: rp})) do
        :allow -> (ctx.grant.(cdh); :ok)
        code -> code
      end
    end
  end

  @doc "The vault's passkeys for site `rp`: those `allow` names (base64url ids), or else the discoverable ones."
  def candidates(ctx, rp, allow) do
    case Vault.items(ctx.user, ctx.path) do
      {:ok, items} ->
        mine = passkeys(items, rp)
        if allow == [], do: Enum.filter(mine, &(&1["passkey_discoverable"] == "yes")), else: Enum.filter(mine, &(&1["passkey_id"] in allow))

      _ ->
        []
    end
  end

  defp passkeys(items, rp), do: Enum.filter(items, &(&1["kind"] == "passkey" and &1["site"] == rp and &1["passkey_key"] != nil))

  defp assertion(item, rp, cdh, flags, discoverable?) do
    auth = auth_data(rp, flags)
    priv = unb64(item["passkey_key"])
    sig = :crypto.sign(:ecdsa, :sha256, auth <> cdh, [priv, :secp256r1])
    base = %{1 => %{"id" => {:bytes, unb64(item["passkey_id"])}, "type" => "public-key"}, 2 => {:bytes, auth}, 3 => {:bytes, sig}}

    user =
      if discoverable?,
        do: %{4 => %{"id" => {:bytes, unb64(item["passkey_user"])}, "name" => item["username"] || "", "displayName" => item["passkey_display"] || item["username"] || ""}},
        else: %{}

    reply(Map.merge(base, user))
  end

  # The user's answer as a status (or :allow).
  defp answer(:allow), do: :allow
  defp answer({:allow, _}), do: :allow
  defp answer(:deny), do: @operation_denied
  defp answer(:timeout), do: @user_action_timeout
  defp answer(:cancel), do: @keepalive_cancel
  defp answer(_), do: @operation_denied

  defp b64(bin), do: Base.url_encode64(bin, padding: false)
  defp unb64(s), do: Base.url_decode64!(s, padding: false)
end
