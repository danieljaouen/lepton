defmodule Lepton.IRC.Cert do
  @moduledoc """
  Logging in to IRC with a key instead of a password (CertFP and SASL
  EXTERNAL): `irc` presents a client certificate in its TLS connection,
  and the network's services (NickServ), told its fingerprint once, log
  you in by it.

  `irc cert NETWORK` makes one (a P-256 key and a self-signed
  certificate, valid ten years) in `~/.config/lepton/irc-certs/NETWORK.pem`
  (readable only by you), puts `cert NETWORK FILE` in the settings, and
  shows its fingerprints. A certificate made elsewhere (`openssl req
  ...`) works too: a PEM file with the certificate and its unencrypted key.
  """

  alias Lepton.Certs

  @doc "Where `irc cert` keeps `net`'s."
  def default_path(ctx, net), do: Path.join([Lepton.Ctx.home(ctx), ".config/lepton/irc-certs", net <> ".pem"])

  @doc "Make a key and certificate for `nick` in `path` (yours, 0600)."
  def create(ctx, path, nick) do
    key = Certs.generate_key()
    der = Certs.certificate(key, nick, [], nil, client: true, days: 3650)

    Lepton.Users.own_new(ctx, path, fn ->
      File.mkdir_p!(Path.dirname(path))
      File.chmod(Path.dirname(path), 0o700)
      File.write!(path, Certs.cert_pem(der) <> Certs.key_pem(key))
    end)

    File.chmod(path, 0o600)
    Lepton.Users.own(ctx, path)
    {:ok, der}
  end

  @doc """
  The certificate and key in a PEM file, as `:ssl` takes them:
  `{:ok, [cert: der, key: {type, der}]}` or `{:error, why}`.
  """
  def ssl_opts(path) do
    with {:ok, pem} <- File.read(path),
         entries = :public_key.pem_decode(pem),
         {:cert, [{:Certificate, der, _} | _]} <- {:cert, Enum.filter(entries, &match?({:Certificate, _, _}, &1))},
         {:key, {type, kder, :not_encrypted}} <- {:key, Enum.find(entries, &(elem(&1, 0) in [:ECPrivateKey, :RSAPrivateKey, :PrivateKeyInfo, :DSAPrivateKey]))} do
      {:ok, [cert: der, key: {type, kder}]}
    else
      {:error, why} -> {:error, "#{path}: #{:file.format_error(why)}"}
      {:cert, _} -> {:error, "#{path}: no certificate in it"}
      {:key, nil} -> {:error, "#{path}: no private key in it (the certificate's key goes in the same file)"}
      {:key, _} -> {:error, "#{path}: its key is encrypted (irc needs it unencrypted, in a file only you can read)"}
    end
  end

  @doc "The certificate's fingerprints, as networks show them: `%{sha512:, sha256:, sha1:}` (lower-case hex)."
  def fingerprints(der) do
    for {name, alg} <- [sha512: :sha512, sha256: :sha256, sha1: :sha], into: %{}, do: {name, :crypto.hash(alg, der) |> Base.encode16(case: :lower)}
  end
end
