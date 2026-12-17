defmodule Lepton.FIDO do
  @moduledoc """
  A CTAP2 client: what Lepton asks of a FIDO2 security key plugged in
  (a YubiKey...), over `Lepton.FIDO.HID`. `Lepton.SecurityKeys` (logging
  in, sudo) and the vault (`Lepton.Vault`) use it.

  Credentials are made with `make_credential/4` (not discoverable: the
  key keeps nothing, the credential ID carries it) with the
  **hmac-secret** extension, and used with `get_assertion/4`: a signature
  that proves the key is there and was touched, and, given a salt, the
  hmac-secret, 32 bytes only that key with that credential makes from
  that salt. The secret opens what was wrapped with it (a vault's key, an
  encrypted home's), so the key unlocks them rather than only vouching.

  The extension's salt and output travel encrypted, with a key agreed
  with the key (ECDH on P-256): the PIN/UV auth protocol, one or two
  (`shared/3`). The same protocol carries a PIN to the key, when making a
  credential on a key that has one asks for it (`pin_token/3`).
  Assertions are made without the PIN (a touch), so the secret is always
  the one "without user verification".

  `dev` is a device from `Lepton.FIDO.HID.open/1`, or, for tests, a
  function given each request (`fn command, cbor -> {:ok, reply} end`).
  """

  import Bitwise
  alias Lepton.CBOR
  alias Lepton.FIDO.HID

  @make_credential 0x01
  @get_assertion 0x02
  @get_info 0x04
  @client_pin 0x06

  @errors %{
    0x14 => :missing_parameter,
    0x19 => :excluded,
    0x27 => :denied,
    0x2C => :unsupported_option,
    0x2D => :cancelled,
    0x2E => :no_credentials,
    0x2F => :timeout,
    0x31 => :pin_invalid,
    0x32 => :pin_blocked,
    0x33 => :pin_auth_invalid,
    0x34 => :pin_auth_blocked,
    0x35 => :pin_not_set,
    0x36 => :pin_required,
    0x37 => :pin_policy,
    0x3A => :uv_blocked,
    0x3C => :uv_invalid
  }

  # -- requests ----------------------------------------------------------------------------------

  @doc false
  # A CTAP2 command: `{:ok, map}` or `{:error, why}`.
  def request(dev, cmd, params, opts \\ []) do
    payload = if params, do: CBOR.encode(params), else: ""

    reply =
      case dev do
        f when is_function(f, 2) -> f.(cmd, payload)
        %HID{} -> HID.cbor(dev, <<cmd>> <> payload, opts)
      end

    case reply do
      {:ok, <<0>>} -> {:ok, %{}}
      {:ok, <<0, body::binary>>} -> with({:ok, map, _} when is_map(map) <- CBOR.decode(body), do: {:ok, map}, else: (_ -> {:error, :invalid}))
      {:ok, <<status, _::binary>>} -> {:error, Map.get(@errors, status, {:ctap, status})}
      {:ok, ""} -> {:error, :invalid}
      {:error, _} = e -> e
    end
  end

  @doc "What a reason means, for people."
  def describe(:timeout), do: "it wasn't touched in time"
  def describe(:cancelled), do: "cancelled"
  def describe(:no_credentials), do: "that key isn't the one registered"
  def describe(:denied), do: "the key refused"
  def describe(:pin_invalid), do: "wrong PIN"
  def describe(:pin_blocked), do: "the key's PIN is blocked (too many wrong PINs): it must be reset"
  def describe(:pin_auth_blocked), do: "too many wrong PINs: unplug the key and plug it in again"
  def describe(:pin_required), do: "the key wants its PIN"
  def describe(:pin_policy), do: "the key doesn't accept that PIN"
  def describe(:no_hmac_secret), do: "this key doesn't support FIDO2's hmac-secret"
  def describe(:not_fido2), do: "this key speaks only U2F (FIDO 1), not FIDO2"
  def describe(:gone), do: "the key was unplugged"
  def describe(:no_device), do: "no security key is plugged in"
  def describe(:bad_signature), do: "the key's signature didn't check out"
  def describe(:invalid), do: "the key's answer made no sense"
  def describe({:hid, code}), do: "the key's USB link failed (CTAPHID error #{code})"
  def describe({:ctap, code}), do: "the key said no (CTAP2 error 0x#{Integer.to_string(code, 16)})"
  def describe(other), do: inspect(other)

  # -- getInfo -------------------------------------------------------------------------------------

  @doc """
  What the key is and can do: `{:ok, %{versions, extensions, options,
  protocols, aaguid}}`. `options` holds `"clientPin"` (true: a PIN is
  set, false: none yet; absent: no PIN support), `"makeCredUvNotRqd"`...
  """
  def info(dev) do
    with {:ok, m} <- request(dev, @get_info, nil) do
      {:ok,
       %{
         versions: m[1] || [],
         extensions: m[2] || [],
         aaguid: bytes(m[3]),
         options: m[4] || %{},
         protocols: m[6] || [1]
       }}
    end
  end

  @doc "The PIN/UV auth protocol to use with a key: 2 if it has it, else 1."
  def protocol(%{protocols: ps}), do: if(2 in ps, do: 2, else: 1)

  @doc "Does making a credential on this key need its PIN?"
  def pin_needed?(%{options: o}), do: o["clientPin"] == true and o["makeCredUvNotRqd"] != true

  # -- the PIN/UV auth protocols -------------------------------------------------------------------

  @doc false
  # A key agreed with the key: `{:ok, platform_cose_key, shared}`.
  def key_agreement(dev, protocol) do
    with {:ok, %{1 => peer}} <- request(dev, @client_pin, %{1 => protocol, 2 => 2}),
         {:ok, peer_point} <- cose_point(peer) do
      {pub, priv} = :crypto.generate_key(:ecdh, :secp256r1)
      z = :crypto.compute_key(:ecdh, peer_point, priv, :secp256r1)
      {:ok, cose_key(pub, -25), shared(protocol, z)}
    else
      {:ok, _} -> {:error, :invalid}
      e -> e
    end
  end

  @doc false
  # From the ECDH's x coordinate: `{protocol, hmac_key, aes_key}`.
  def shared(1, z), do: (k = :crypto.hash(:sha256, z); {1, k, k})
  def shared(2, z), do: {2, hkdf(z, "CTAP2 HMAC key"), hkdf(z, "CTAP2 AES key")}

  defp hkdf(ikm, info) do
    prk = :crypto.mac(:hmac, :sha256, <<0::256>>, ikm)
    :crypto.mac(:hmac, :sha256, prk, info <> <<1>>)
  end

  @doc false
  def encrypt({1, _, k}, data), do: :crypto.crypto_one_time(:aes_256_cbc, k, <<0::128>>, data, true)

  def encrypt({2, _, k}, data) do
    iv = :crypto.strong_rand_bytes(16)
    iv <> :crypto.crypto_one_time(:aes_256_cbc, k, iv, data, true)
  end

  @doc false
  def decrypt({1, _, k}, data) when rem(byte_size(data), 16) == 0, do: {:ok, :crypto.crypto_one_time(:aes_256_cbc, k, <<0::128>>, data, false)}
  def decrypt({2, _, k}, <<iv::binary-16, data::binary>>) when rem(byte_size(data), 16) == 0, do: {:ok, :crypto.crypto_one_time(:aes_256_cbc, k, iv, data, false)}
  def decrypt(_, _), do: {:error, :invalid}

  @doc false
  # A MAC with the shared secret, or with a PIN token (`{protocol, token}`).
  def authenticate({1, k, _}, msg), do: binary_part(:crypto.mac(:hmac, :sha256, k, msg), 0, 16)
  def authenticate({2, k, _}, msg), do: :crypto.mac(:hmac, :sha256, k, msg)
  def authenticate({1, token}, msg), do: binary_part(:crypto.mac(:hmac, :sha256, token, msg), 0, 16)
  def authenticate({2, token}, msg), do: :crypto.mac(:hmac, :sha256, token, msg)

  @doc "A PIN token from the key's PIN: `{:ok, {protocol, token}}` or `{:error, :pin_invalid | ...}`."
  def pin_token(dev, pin, protocol) do
    with {:ok, platform, shared} <- key_agreement(dev, protocol) do
      pin_hash = binary_part(:crypto.hash(:sha256, pin), 0, 16)

      case request(dev, @client_pin, %{1 => protocol, 2 => 5, 3 => platform, 6 => {:bytes, encrypt(shared, pin_hash)}}) do
        {:ok, %{2 => {:bytes, enc}}} -> with({:ok, token} <- decrypt(shared, enc), do: {:ok, {protocol, token}})
        {:ok, _} -> {:error, :invalid}
        e -> e
      end
    end
  end

  @doc "How many more wrong PINs the key takes: `{:ok, n}`."
  def pin_retries(dev, protocol) do
    case request(dev, @client_pin, %{1 => protocol, 2 => 1}) do
      {:ok, %{3 => n}} -> {:ok, n}
      {:ok, _} -> {:error, :invalid}
      e -> e
    end
  end

  # -- credentials ---------------------------------------------------------------------------------

  @doc """
  A new credential for `rp` (`"lepton:login"`...), for the user `name`,
  with hmac-secret: `{:ok, %{id: credential_id, public_key: <<4, x, y>>}}`
  once the key is touched. `pin_token:` (from `pin_token/3`) when the key
  wants its PIN; `keepalive:` as `Lepton.FIDO.HID.cbor/3`.
  """
  def make_credential(dev, rp, name, opts \\ []) do
    cdh = :crypto.hash(:sha256, :crypto.strong_rand_bytes(32))

    params =
      %{
        1 => {:bytes, cdh},
        2 => %{"id" => rp, "name" => "Lepton"},
        3 => %{"id" => {:bytes, name}, "name" => name, "displayName" => name},
        4 => [%{"alg" => -7, "type" => "public-key"}],
        6 => %{"hmac-secret" => true}
      }
      |> then(fn p ->
        case opts[:pin_token] do
          {protocol, _} = token -> Map.merge(p, %{8 => {:bytes, authenticate(token, cdh)}, 9 => protocol})
          nil -> p
        end
      end)

    with {:ok, %{2 => {:bytes, auth_data}}} <- request(dev, @make_credential, params, opts),
         {:ok, %{credential: id, public_key: key, extensions: ext}} <- parse_auth_data(auth_data) do
      if ext["hmac-secret"] == true, do: {:ok, %{id: id, public_key: key}}, else: {:error, :no_hmac_secret}
    else
      {:ok, %{}} -> {:error, :invalid}
      {:ok, _} -> {:error, :invalid}
      e -> e
    end
  end

  @doc """
  An assertion by one of `credentials` (IDs) for `rp`: `{:ok, %{credential,
  auth_data, signature, client_data_hash, counter, secret}}`. Options:

    * `salt:` 32 bytes: `secret` is the hmac-secret for it (else nil);
    * `up: false`: no touch, only "is one of these credentials on this
      key?" (no signature checked, no secret);
    * `keepalive:`, as `Lepton.FIDO.HID.cbor/3`.

  `{:error, :no_credentials}` when none of them is this key's.
  """
  def get_assertion(dev, rp, credentials, opts \\ []) do
    cdh = :crypto.hash(:sha256, :crypto.strong_rand_bytes(32))
    salt = if opts[:up] == false, do: nil, else: opts[:salt]

    with {:ok, ext, shared} <- hmac_extension(dev, salt, opts[:protocol] || 1) do
      params =
        %{
          1 => rp,
          2 => {:bytes, cdh},
          3 => Enum.map(credentials, &%{"id" => {:bytes, &1}, "type" => "public-key"})
        }
        |> then(&if(ext, do: Map.put(&1, 4, ext), else: &1))
        |> then(&if(opts[:up] == false, do: Map.put(&1, 5, %{"up" => false}), else: &1))

      with {:ok, %{2 => {:bytes, auth_data}} = m} <- request(dev, @get_assertion, params, opts),
           {:ok, parsed} <- parse_auth_data(auth_data),
           {:ok, secret} <- hmac_output(parsed.extensions, shared) do
        id = with(%{"id" => {:bytes, id}} <- m[1], do: id, else: (_ -> List.first(credentials)))
        {:ok, %{credential: id, auth_data: auth_data, signature: bytes(m[3]), client_data_hash: cdh, counter: parsed.counter, flags: parsed.flags, secret: secret}}
      else
        {:ok, _} -> {:error, :invalid}
        e -> e
      end
    end
  end

  defp hmac_extension(_dev, nil, _protocol), do: {:ok, nil, nil}

  defp hmac_extension(dev, salt, protocol) when byte_size(salt) == 32 do
    with {:ok, platform, shared} <- key_agreement(dev, protocol) do
      enc = encrypt(shared, salt)
      ext = %{1 => platform, 2 => {:bytes, enc}, 3 => {:bytes, authenticate(shared, enc)}}
      {:ok, %{"hmac-secret" => if(protocol == 2, do: Map.put(ext, 4, 2), else: ext)}, shared}
    end
  end

  defp hmac_output(_ext, nil), do: {:ok, nil}

  defp hmac_output(ext, shared) do
    case ext["hmac-secret"] do
      {:bytes, enc} -> with({:ok, <<secret::binary-32, _::binary>>} <- decrypt(shared, enc), do: {:ok, secret}, else: (_ -> {:error, :invalid}))
      _ -> {:error, :no_hmac_secret}
    end
  end

  @doc """
  Is `assertion` (from `get_assertion/4`) signed by `public_key`, for
  `rp`, with the key touched? (ECDSA P-256 over the authenticator data
  and the hash of the challenge.)
  """
  def verify(%{auth_data: <<rp_hash::binary-32, flags, _::binary>> = auth_data} = a, public_key, rp) do
    rp_hash == :crypto.hash(:sha256, rp) and (flags &&& 1) == 1 and
      :crypto.verify(:ecdsa, :sha256, auth_data <> a.client_data_hash, a.signature || "", [public_key, :secp256r1])
  rescue
    _ -> false
  end

  def verify(_, _, _), do: false

  # -- data ----------------------------------------------------------------------------------------

  @doc false
  # The authenticator data: flags, counter, the new credential (when made), the extensions' outputs.
  def parse_auth_data(<<_rp::binary-32, flags, counter::32, rest::binary>>) do
    with {:ok, cred, rest} <- attested(flags, rest),
         {:ok, ext} <- extensions(flags, rest) do
      {:ok, Map.merge(cred, %{flags: flags, counter: counter, extensions: ext})}
    end
  end

  def parse_auth_data(_), do: {:error, :invalid}

  defp attested(flags, <<_aaguid::binary-16, len::16, id::binary-size(len), rest::binary>>) when (flags &&& 0x40) != 0 do
    with {:ok, cose, rest} <- CBOR.decode(rest), {:ok, point} <- cose_point(cose), do: {:ok, %{credential: id, public_key: point}, rest}
  end

  defp attested(flags, _) when (flags &&& 0x40) != 0, do: {:error, :invalid}
  defp attested(_flags, rest), do: {:ok, %{}, rest}

  defp extensions(flags, rest) when (flags &&& 0x80) != 0 do
    case CBOR.decode(rest) do
      {:ok, m, _} when is_map(m) -> {:ok, m}
      _ -> {:error, :invalid}
    end
  end

  defp extensions(_, _), do: {:ok, %{}}

  # A COSE EC2 P-256 key as an uncompressed point, and back.
  defp cose_point(%{1 => 2, -1 => 1, -2 => {:bytes, <<x::binary-32>>}, -3 => {:bytes, <<y::binary-32>>}}), do: {:ok, <<4>> <> x <> y}
  defp cose_point(_), do: {:error, :invalid}

  @doc false
  def cose_key(<<4, x::binary-32, y::binary-32>>, alg), do: %{1 => 2, 3 => alg, -1 => 1, -2 => {:bytes, x}, -3 => {:bytes, y}}

  defp bytes({:bytes, b}), do: b
  defp bytes(_), do: nil
end
