defmodule Lepton.PostQuantum do
  @moduledoc """
  Post-quantum key exchange for every TLS and SSH connection Lepton makes
  or accepts: ML-KEM-768 (FIPS 203) combined with X25519, so a
  connection is as strong as the stronger of the two. Traffic recorded
  today stays private even from a future quantum computer that breaks
  X25519 ("harvest now, decrypt later"), and if ML-KEM were ever broken,
  X25519 still protects it.

  - TLS 1.3: the `X25519MLKEM768` group (Firefox's, Chrome's and
    Cloudflare's), offered first, by the web, git, mail, IRC and
    radio clients (`Lepton.Git.Remote.ssl_opts/1`) and by `httpd`.
  - SSH: `mlkem768x25519-sha256` (OpenSSH 10's default), offered
    first, by `ssh`, `scp`, `sftp`, `rsync`, `sshfs`, git over SSH,
    `sshd` and the unlock server.

  A server without it gets the classical exchange it supports (X25519,
  curve25519-sha256), as before: nothing stops connecting. The Erlang
  runtime already prefers these; they are set here so a change of its
  defaults, or of an option list, can't quietly drop them.
  `ssh -v` names the exchange a connection used.
  """

  @tls_group :x25519mlkem768
  @ssh_kex :"mlkem768x25519-sha256"

  @doc "The TLS group for post-quantum key exchange."
  def tls_group, do: @tls_group

  @doc "The SSH key exchange for post-quantum key exchange."
  def ssh_kex, do: @ssh_kex

  @doc "Options for `:ssl.connect/3` and `:ssl.listen/2`: the hybrid group first, then the runtime's others."
  def tls_opts do
    [supported_groups: [@tls_group | :ssl.groups(:default) -- [@tls_group]]]
  end

  @doc "Options for `:ssh.connect/4` and `:ssh.daemon/2`: the hybrid exchange first, then the runtime's others."
  def ssh_opts do
    [modify_algorithms: [prepend: [kex: [@ssh_kex]]]]
  end

  @doc "Whether a TLS group or SSH key exchange (atom or string) is post-quantum."
  def post_quantum?(name) when is_atom(name), do: post_quantum?(Atom.to_string(name))
  def post_quantum?(name) when is_list(name), do: post_quantum?(List.to_string(name))
  def post_quantum?(name) when is_binary(name), do: String.contains?(String.downcase(name), ["mlkem", "sntrup"])
  def post_quantum?(_), do: false
end
