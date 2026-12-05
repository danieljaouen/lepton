defmodule Lepton.Passkeys.Log do
  @moduledoc """
  What the virtual security key (`Lepton.Passkeys.Device`) was asked, and
  what it answered: one line each, in `passkeys.log` beside the vault
  (`~/.vault/passkeys.log`), the user's alone. It says which site, what
  the site asked for (algorithms, options, extensions, how many
  credentials it named), and the answer's status, never keys, signatures
  or the client data. `vault passkeys` shows it; it keeps the last
  256 KiB or so.
  """

  alias Lepton.CBOR

  @max 256 * 1024

  @doc "The log file of the vault at `vault_path`."
  def path(vault_path), do: Path.join(Path.dirname(vault_path), "passkeys.log")

  @doc "Add `line` to the log of the vault at `vault_path`, owned by `owner` (`{uid, gid}`, or nil)."
  def add(vault_path, line, owner \\ nil) do
    file = path(vault_path)
    new? = not File.exists?(file)
    File.mkdir_p(Path.dirname(file))
    stamp = Calendar.strftime(NaiveDateTime.local_now(), "%Y-%m-%d %H:%M:%S")

    with :ok <- File.write(file, "#{stamp} #{line}\n", [:append]) do
      if new? do
        File.chmod(file, 0o600)

        with {uid, gid} <- owner,
             do:
               (
                 File.chown(file, uid)
                 File.chgrp(file, gid)
               )
      end

      trim(file)
    end
  end

  # Past the limit, keep the newer half (from a line's start).
  defp trim(file) do
    with {:ok, %{size: size}} when size > @max <- File.stat(file),
         {:ok, text} <- File.read(file) do
      tail = binary_part(text, size - div(@max, 2), div(@max, 2))

      tail =
        case :binary.match(tail, "\n") do
          {i, 1} -> binary_part(tail, i + 1, byte_size(tail) - i - 1)
          :nomatch -> tail
        end

      File.write(file, tail)
    end

    :ok
  end

  @doc "The log's lines (the last `n`), or `[]`."
  def lines(vault_path, n \\ :all) do
    case File.read(path(vault_path)) do
      {:ok, text} ->
        lines = String.split(text, "\n", trim: true)
        if n == :all, do: lines, else: Enum.take(lines, -n)

      _ ->
        []
    end
  end

  @doc "Empty the log."
  def clear(vault_path),
    do:
      (
        File.rm(path(vault_path))
        :ok
      )

  # -- describing ------------------------------------------------------------------------------

  @commands %{
    0x01 => "makeCredential",
    0x02 => "getAssertion",
    0x04 => "getInfo",
    0x06 => "clientPIN",
    0x07 => "reset",
    0x08 => "getNextAssertion",
    0x09 => "bioEnrollment",
    0x0A => "credentialManagement",
    0x0B => "selection",
    0x0C => "largeBlobs",
    0x0D => "config",
    0x40 => "bioEnrollment (preview)",
    0x41 => "credentialManagement (preview)"
  }

  @statuses %{
    0x00 => "ok",
    0x01 => "invalid command",
    0x12 => "invalid CBOR",
    0x14 => "missing parameter",
    0x19 => "credential excluded (already here)",
    0x26 => "unsupported algorithm",
    0x27 => "operation denied",
    0x2D => "cancelled",
    0x2E => "no credentials",
    0x2F => "timed out (no answer)",
    0x30 => "not allowed",
    0x7F => "failed (see the system log)"
  }

  @doc "A CTAP2 request (its command byte, then its CBOR), in words: no secrets."
  def request(cmd, params) do
    name = Map.get(@commands, cmd, "command 0x" <> hex(cmd))

    case CBOR.decode(params) do
      {:ok, args, _} when is_map(args) -> Enum.join([name | details(cmd, args)], " ")
      _ when params == "" -> name
      _ -> name <> " (" <> Integer.to_string(byte_size(params)) <> " bytes, not CBOR)"
    end
  end

  defp details(0x01, args) do
    [
      "rp=" <> text(get_in_map(args, [2, "id"])),
      "user=" <> text(get_in_map(args, [3, "name"]) || get_in_map(args, [3, "displayName"])),
      "algs=" <> (args[4] |> List.wrap() |> Enum.map_join(",", &text(is_map(&1) && &1["alg"]))),
      "exclude=" <> count(args[5])
    ] ++
      common(args, 6, 7, 8) ++
      opt("enterpriseAttestation", args[10]) ++ opt("attestationFormats", args[11])
  end

  defp details(0x02, args),
    do: ["rp=" <> text(args[1]), "allow=" <> count(args[3])] ++ common(args, 4, 5, 6)

  defp details(0x06, args), do: ["subcommand=" <> text(args[2])]
  defp details(_, args), do: ["keys=" <> Enum.map_join(Map.keys(args), ",", &text/1)]

  # Extensions, options, and whether a PIN/UV token came along.
  defp common(args, ext, options, token) do
    exts =
      if is_map(args[ext]),
        do: ["ext=" <> Enum.map_join(Map.keys(args[ext]), ",", &text/1)],
        else: []

    opts =
      if is_map(args[options]),
        do: Enum.map(args[options], fn {k, v} -> "#{text(k)}=#{text(v)}" end),
        else: []

    tok = if args[token], do: ["pinUvAuthParam (protocol #{text(args[token + 1])})"], else: []
    exts ++ opts ++ tok
  end

  defp opt(_, nil), do: []
  defp opt(name, v), do: [name <> "=" <> text(v)]

  defp get_in_map(m, [k | rest]) when is_map(m),
    do: if(rest == [], do: m[k], else: get_in_map(m[k], rest))

  defp get_in_map(_, _), do: nil

  defp count(l) when is_list(l), do: Integer.to_string(length(l))
  defp count(_), do: "0"

  defp text(nil), do: "-"
  defp text(false), do: "false"
  defp text(true), do: "true"

  defp text(s) when is_binary(s),
    do: if(String.printable?(s), do: String.slice(s, 0, 80), else: "?")

  defp text({:bytes, b}), do: "(#{byte_size(b)} bytes)"
  defp text(n) when is_integer(n), do: Integer.to_string(n)
  defp text(l) when is_list(l), do: "[" <> Enum.map_join(l, ",", &text/1) <> "]"
  defp text(m) when is_map(m), do: "{" <> Enum.map_join(Map.keys(m), ",", &text/1) <> "}"
  defp text(other), do: inspect(other)

  @doc "An answer (a status byte, then CBOR), in words."
  def answer(<<status, rest::binary>>) do
    words = Map.get(@statuses, status, "status 0x" <> hex(status))
    if status == 0, do: "#{words} (#{byte_size(rest)} bytes)", else: "#{words} (0x#{hex(status)})"
  end

  def answer(_), do: "empty"

  defp hex(n), do: n |> Integer.to_string(16) |> String.pad_leading(2, "0")
end
