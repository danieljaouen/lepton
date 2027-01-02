defmodule Lepton.Coreutils.Sums do
  @moduledoc """
  GNU coreutils' checksums and encodings: the `*sum` commands (md5sum,
  sha1sum, sha224sum, sha256sum, sha384sum, sha512sum, b2sum) with
  `-c` to check, `cksum` (POSIX CRC, or -a ALGORITHM), `sum` (BSD and
  System V), and `base64`, `base32` and `basenc`.
  """

  import Bitwise
  alias Lepton.{Coreutils, Ctx, IO, Users}

  # -- the *sum commands -----------------------------------------------------------------

  @tags %{md5: "MD5", sha: "SHA1", sha224: "SHA224", sha256: "SHA256", sha384: "SHA384", sha512: "SHA512", blake2b: "BLAKE2b"}

  @digest %{"-c" => {:check, true}, "--check" => {:check, true}, "-b" => {:binary, true}, "--binary" => {:binary, true},
            "-t" => {:binary, false}, "--text" => {:binary, false}, "--tag" => {:tag, true}, "--untagged" => {:tag, false},
            "-z" => {:zero, true}, "--zero" => {:zero, true}, "--quiet" => {:quiet, true}, "--status" => {:status, true},
            "--strict" => {:strict, true}, "-w" => {:warn, true}, "--warn" => {:warn, true}, "--ignore-missing" => {:ignore_missing, true},
            "-l" => {:length, :value}, "--length" => {:length, :value}}

  @doc "md5sum, sha256sum... (`name`) with `algo`, the :crypto name (:blake2b for b2sum)."
  def digest(args, ctx, name, algo) do
    defaults = %{check: false, binary: false, tag: false, zero: false, quiet: false, status: false, strict: false, warn: false, ignore_missing: false, length: nil}
    spec = if algo == :blake2b, do: @digest, else: Map.drop(@digest, ["-l", "--length"])

    with {:ok, o, files} <- Coreutils.parse(args, spec, defaults),
         {:ok, bits} <- b2_length(algo, o.length) do
      files = if files == [], do: ["-"], else: files
      algo = if algo == :blake2b and bits != 512, do: {:blake2b, div(bits, 8)}, else: algo

      if o.check do
        check(ctx, name, algo, files, o)
      else
        Enum.reduce(files, 0, fn f, status ->
          case hash_file(ctx, f, algo) do
            {:ok, hash} ->
              hex = Base.encode16(hash, case: :lower)
              end_ = if o.zero, do: <<0>>, else: "\n"

              line =
                if o.tag,
                  do: "#{tag(algo)} (#{f}) = #{hex}",
                  else: hex <> " " <> if(o.binary, do: "*", else: " ") <> f

              IO.write(ctx, [line, end_])
              status

            {:error, r} ->
              Coreutils.fail(ctx, name, "#{f}: #{Coreutils.message(r)}")
          end
        end)
      end
    else
      {:error, msg} -> Coreutils.fail(ctx, name, msg)
    end
  end

  defp b2_length(:blake2b, nil), do: {:ok, 512}

  defp b2_length(:blake2b, v) do
    case Integer.parse(v) do
      {n, ""} when n > 0 and n <= 512 and rem(n, 8) == 0 -> {:ok, n}
      _ -> {:error, "invalid length: '#{v}' (a multiple of 8, at most 512)"}
    end
  end

  defp b2_length(_, _), do: {:ok, nil}

  defp tag({:blake2b, n}), do: "BLAKE2b-#{n * 8}"
  defp tag(algo), do: @tags[algo]

  @doc "A file's digest (`-`: standard input), read a piece at a time: `{:ok, hash}` or `{:error, reason}`."
  def hash_file(ctx, f, algo) do
    with {:ok, pieces} <- pieces(ctx, f) do
      try do
        {:ok, hash_stream(pieces, algo)}
      catch
        {:read_error, r} -> {:error, r}
      end
    end
  end

  defp hash_stream(pieces, {:blake2b, n}), do: Lepton.Coreutils.Blake2b.hash(Enum.into(pieces, <<>>), n)

  defp hash_stream(pieces, algo) do
    pieces |> Enum.reduce(:crypto.hash_init(algo), &:crypto.hash_update(&2, &1)) |> :crypto.hash_final()
  end

  @doc "A file (`-`: standard input) as a stream of binaries, 64 KiB at a time."
  def pieces(ctx, "-") do
    {:ok, Stream.resource(fn -> nil end, fn _ ->
      case ctx.stdin && IO.read_chars(ctx.stdin, 65_536) do
        d when is_binary(d) -> {[d], nil}
        _ -> {:halt, nil}
      end
    end, fn _ -> :ok end)}
  end

  def pieces(ctx, f) do
    path = Ctx.path(ctx, f)

    with :ok <- if(File.dir?(path), do: {:error, :eisdir}, else: Users.check_read(ctx, path)),
         {:ok, fd} <- :file.open(String.to_charlist(path), [:read, :raw, :binary]) do
      {:ok, Stream.resource(fn -> fd end, fn fd ->
        case :file.read(fd, 65_536) do
          {:ok, d} -> {[d], fd}
          :eof -> {:halt, fd}
          {:error, r} -> throw({:read_error, r})
        end
      end, &:file.close/1)}
    end
  end

  # -c: lines "HASH  FILE" (" *FILE": binary) or "TAG (FILE) = HASH"
  defp check(ctx, name, algo, lists, o) do
    results =
      for list <- lists, {line, n} <- check_lines(ctx, name, list) do
        case parse_line(line, algo) do
          {:ok, a, hex, file} ->
            result =
              case hash_file(ctx, file, a) do
                {:ok, hash} -> Base.encode16(hash, case: :lower) == String.downcase(hex)
                {:error, :enoent} when o.ignore_missing -> :skip
                {:error, _} -> :missing
              end

            case result do
              true -> if !o.status and !o.quiet, do: IO.puts(ctx, "#{file}: OK")
              false -> if !o.status, do: IO.puts(ctx, "#{file}: FAILED")
              :missing -> unless o.status, do: (IO.err(ctx, "#{name}: #{file}: No such file or directory"); IO.puts(ctx, "#{file}: FAILED open or read"))
              :skip -> :ok
            end

            result

          :error ->
            if o.warn, do: IO.err(ctx, "#{name}: #{list}: #{n}: improperly formatted #{tag_name(algo)} checksum line")
            :bad
        end
      end

    failed = Enum.count(results, &(&1 == false))
    missing = Enum.count(results, &(&1 == :missing))
    bad = Enum.count(results, &(&1 == :bad))

    unless o.status do
      if bad > 0 and Enum.any?(results, &(&1 != :bad)), do: IO.err(ctx, "#{name}: WARNING: #{bad} line#{s(bad)} #{if bad == 1, do: "is", else: "are"} improperly formatted")
      if missing > 0, do: IO.err(ctx, "#{name}: WARNING: #{missing} listed file#{s(missing)} could not be read")
      if failed > 0, do: IO.err(ctx, "#{name}: WARNING: #{failed} computed checksum#{s(failed)} did NOT match")
    end

    cond do
      results == [] or Enum.all?(results, &(&1 == :bad)) ->
        Coreutils.fail(ctx, name, "#{Enum.join(lists, ", ")}: no properly formatted checksum lines found")

      o.ignore_missing and Enum.all?(results, &(&1 in [:skip, :bad])) ->
        Coreutils.fail(ctx, name, "#{Enum.join(lists, ", ")}: no file was verified")

      failed + missing > 0 or (o.strict and bad > 0) ->
        1

      true ->
        0
    end
  end

  defp s(1), do: ""
  defp s(_), do: "s"

  defp tag_name({:blake2b, _}), do: "BLAKE2b"
  defp tag_name(a), do: @tags[a]

  defp check_lines(ctx, name, list) do
    case Coreutils.read(ctx, list) do
      {:ok, text} -> text |> String.split(~r/\r?\n/) |> Enum.with_index(1) |> Enum.reject(fn {l, _} -> String.trim(l) == "" or String.starts_with?(l, "#") end)
      {:error, msg} -> IO.err(ctx, "#{name}: #{msg}"); []
    end
  end

  defp parse_line(line, algo) do
    want = hex_len(algo)

    cond do
      m = Regex.run(~r/^([A-Za-z0-9]+)(?:-(\d+))? \((.+)\) = ([0-9a-fA-F]+)$/, line, capture: :all_but_first) ->
        [t, bits, file, hex] = m

        a =
          case {t, algo} do
            {"BLAKE2b", {:blake2b, _}} -> if(bits == "", do: :blake2b, else: {:blake2b, div(String.to_integer(bits), 8)})
            {"BLAKE2b", :blake2b} -> if(bits in ["", "512"], do: :blake2b, else: {:blake2b, div(String.to_integer(bits), 8)})
            _ -> if(@tags[algo_of(algo)] == t, do: algo)
          end

        if a && byte_size(hex) == hex_len(a), do: {:ok, a, hex, file}, else: :error

      m = Regex.run(~r/^([0-9a-fA-F]+) [ *]?(.+)$/, line, capture: :all_but_first) ->
        [hex, file] = m
        if byte_size(hex) == want, do: {:ok, algo, hex, file}, else: :error

      true ->
        :error
    end
  end

  defp algo_of({:blake2b, _}), do: :blake2b
  defp algo_of(a), do: a

  defp hex_len({:blake2b, n}), do: n * 2
  defp hex_len(algo), do: %{md5: 32, sha: 40, sha224: 56, sha256: 64, sha384: 96, sha512: 128, blake2b: 128}[algo]

  # -- cksum -----------------------------------------------------------------------------

  @cksum_algos %{"crc" => :crc, "crc32b" => :crc32b, "sysv" => :sysv, "bsd" => :bsd, "md5" => :md5, "sha1" => :sha, "sha224" => :sha224,
                 "sha256" => :sha256, "sha384" => :sha384, "sha512" => :sha512, "blake2b" => :blake2b}

  def cksum(args, ctx) do
    spec = Map.merge(@digest, %{"-a" => {:algo, :value}, "--algorithm" => {:algo, :value}, "--base64" => {:base64, true}, "--raw" => {:raw, true}})
    defaults = %{check: false, binary: false, tag: nil, zero: false, quiet: false, status: false, strict: false, warn: false, ignore_missing: false, length: nil, algo: "crc", base64: false, raw: false}

    with {:ok, o, files} <- Coreutils.parse(args, spec, defaults),
         algo when algo != nil <- @cksum_algos[o.algo] || {:error, "invalid argument '#{o.algo}' for '--algorithm'"} do
      files = if files == [], do: ["-"], else: files

      cond do
        algo in [:crc, :crc32b, :sysv, :bsd] and o.check ->
          Coreutils.fail(ctx, "cksum", "--check is not supported with --algorithm={bsd,sysv,crc,crc32b}")

        algo in [:sysv, :bsd] ->
          sum(if(algo == :sysv, do: ["-s" | files], else: ["-r" | files]), ctx, "cksum")

        algo in [:crc, :crc32b] ->
          Enum.reduce(files, 0, fn f, status ->
            with {:ok, pieces} <- pieces(ctx, f),
                 {:ok, {crc, len}} <- safe(fn -> if algo == :crc, do: crc_posix(pieces), else: crc32b(pieces) end) do
              name = if f == "-" and files == ["-"], do: "", else: " " <> f
              IO.puts(ctx, "#{crc} #{len}#{name}")
              status
            else
              {:error, r} -> Coreutils.fail(ctx, "cksum", "#{f}: #{Coreutils.message(r)}")
            end
          end)

        true ->
          # (a digest: tagged lines by default, as GNU's cksum -a)
          tag = if o.tag == nil, do: true, else: o.tag
          name = "cksum"

          if o.raw or o.base64 do
            Enum.reduce(files, 0, fn f, status ->
              case hash_file(ctx, f, algo) do
                {:ok, h} when o.raw -> IO.write(ctx, h); status
                {:ok, h} -> IO.puts(ctx, if(tag, do: "#{tag(algo)} (#{f}) = #{Base.encode64(h)}", else: "#{Base.encode64(h)}  #{f}")); status
                {:error, r} -> Coreutils.fail(ctx, name, "#{f}: #{Coreutils.message(r)}")
              end
            end)
          else
            rest = Enum.flat_map([check: "-c", binary: "-b", zero: "-z", quiet: "--quiet", status: "--status", strict: "--strict", warn: "-w", ignore_missing: "--ignore-missing"], fn {k, f} -> if Map.get(o, k), do: [f], else: [] end)
            rest = rest ++ if(tag, do: ["--tag"], else: []) ++ if(o.length && algo == :blake2b, do: ["-l", o.length], else: [])
            digest(rest ++ ["--" | files], ctx, name, algo)
          end
      end
    else
      {:error, msg} -> Coreutils.fail(ctx, "cksum", msg)
    end
  end

  defp safe(fun) do
    {:ok, fun.()}
  catch
    {:read_error, r} -> {:error, r}
  end

  # POSIX cksum: CRC-32 (polynomial 0x04C11DB7, high bit first) of the data
  # then of its length, complemented.
  @crc_table (for i <- 0..255 do
                Enum.reduce(1..8, i <<< 24, fn _, c -> if (c &&& 0x80000000) != 0, do: bxor(c <<< 1, 0x04C11DB7) &&& 0xFFFFFFFF, else: c <<< 1 &&& 0xFFFFFFFF end)
              end)
              |> List.to_tuple()

  defp crc_posix(pieces) do
    {crc, len} = Enum.reduce(pieces, {0, 0}, fn d, {crc, len} -> {crc_bytes(d, crc), len + byte_size(d)} end)
    crc = crc_bytes(length_bytes(len, <<>>), crc)
    {bnot(crc) &&& 0xFFFFFFFF, len}
  end

  defp crc_bytes(<<>>, crc), do: crc
  defp crc_bytes(<<b, rest::binary>>, crc), do: crc_bytes(rest, bxor(crc <<< 8 &&& 0xFFFFFFFF, elem(@crc_table, bxor(crc >>> 24, b) &&& 0xFF)))

  defp length_bytes(0, acc), do: acc
  defp length_bytes(n, acc), do: length_bytes(n >>> 8, acc <> <<n &&& 0xFF>>)

  defp crc32b(pieces) do
    Enum.reduce(pieces, {:erlang.crc32(<<>>), 0}, fn d, {crc, len} -> {:erlang.crc32(crc, d), len + byte_size(d)} end)
  end

  # -- sum -------------------------------------------------------------------------------

  def sum(args, ctx, name \\ "sum") do
    with {:ok, o, files} <- Coreutils.parse(args, %{"-r" => {:sysv, false}, "-s" => {:sysv, true}, "--sysv" => {:sysv, true}}, %{sysv: false}) do
      names? = if o.sysv, do: files != [], else: length(files) > 1
      files = if files == [], do: ["-"], else: files

      Enum.reduce(files, 0, fn f, status ->
        with {:ok, pieces} <- pieces(ctx, f),
             {:ok, {sum, len}} <- safe(fn -> if o.sysv, do: sysv_sum(pieces), else: bsd_sum(pieces) end) do
          shown = if names?, do: " " <> f, else: ""

          if o.sysv,
            do: IO.puts(ctx, "#{sum} #{div(len + 511, 512)}#{shown}"),
            else: IO.puts(ctx, String.pad_leading(Integer.to_string(sum), 5, "0") <> " " <> String.pad_leading(Integer.to_string(div(len + 1023, 1024)), 5) <> shown)

          status
        else
          {:error, r} -> Coreutils.fail(ctx, name, "#{f}: #{Coreutils.message(r)}")
        end
      end)
    else
      {:error, msg} -> Coreutils.fail(ctx, name, msg)
    end
  end

  defp bsd_sum(pieces) do
    Enum.reduce(pieces, {0, 0}, fn d, {sum, len} -> {bsd_bytes(d, sum), len + byte_size(d)} end)
  end

  defp bsd_bytes(<<>>, s), do: s
  defp bsd_bytes(<<b, rest::binary>>, s), do: bsd_bytes(rest, ((s >>> 1) + ((s &&& 1) <<< 15) + b) &&& 0xFFFF)

  defp sysv_sum(pieces) do
    {s, len} = Enum.reduce(pieces, {0, 0}, fn d, {s, len} -> {s + byte_total(d, 0), len + byte_size(d)} end)
    s = s &&& 0xFFFFFFFF
    r = (s &&& 0xFFFF) + (s >>> 16)
    {(r &&& 0xFFFF) + (r >>> 16), len}
  end

  defp byte_total(<<>>, acc), do: acc
  defp byte_total(<<b, rest::binary>>, acc), do: byte_total(rest, acc + b)

  # -- base64 / base32 / basenc ----------------------------------------------------------

  @z85 ~c"0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ.-:+=^!/*?&<>()[]{}@%$#"
  @z85_tuple List.to_tuple(@z85)
  @z85_index @z85 |> Enum.with_index() |> Map.new()

  @enc %{"-d" => {:decode, true}, "--decode" => {:decode, true}, "-i" => {:ignore, true}, "--ignore-garbage" => {:ignore, true},
         "-w" => {:wrap, :value}, "--wrap" => {:wrap, :value}}

  @basenc %{"--base64" => {:enc, :base64}, "--base64url" => {:enc, :base64url}, "--base32" => {:enc, :base32}, "--base32hex" => {:enc, :base32hex},
            "--base16" => {:enc, :base16}, "--base2msbf" => {:enc, :base2msbf}, "--base2lsbf" => {:enc, :base2lsbf}, "--z85" => {:enc, :z85}}

  @doc "base64, base32 (`enc` given) and basenc (the encoding from an option)."
  def encode(args, ctx, name, enc) do
    spec = if enc, do: @enc, else: Map.merge(@enc, @basenc)

    with {:ok, o, files} <- Coreutils.parse(args, spec, %{decode: false, ignore: false, wrap: "76", enc: enc}),
         true <- o.enc != nil || {:error, "missing encoding type"},
         {:ok, wrap} <- Coreutils.int(o.wrap, "wrap size"),
         file <- List.first(files) || "-",
         true <- length(files) <= 1 || {:error, "extra operand '#{Enum.at(files, 1)}'"},
         {:ok, data} <- Coreutils.read(ctx, file) do
      if o.decode do
        alphabet = alphabet(o.enc)
        clean = data |> String.replace(~r/[\r\n]/, "")
        clean = if o.ignore, do: for(<<c <- clean>>, c in alphabet or c == ?=, into: "", do: <<c>>), else: clean

        case decode(o.enc, clean) do
          {:ok, bin} -> IO.write(ctx, bin); 0
          :error -> Coreutils.fail(ctx, name, "invalid input")
        end
      else
        case encode_data(o.enc, data) do
          {:ok, text} ->
            lines = if wrap == 0, do: [text], else: chunk(text, wrap)
            out = Enum.join(lines, "\n")
            IO.write(ctx, if(out == "", do: "", else: out <> "\n"))
            0

          {:error, msg} ->
            Coreutils.fail(ctx, name, msg)
        end
      end
    else
      {:error, msg} -> Coreutils.fail(ctx, name, msg)
    end
  end

  defp chunk(<<>>, _), do: []
  defp chunk(text, w) when byte_size(text) <= w, do: [text]
  defp chunk(text, w), do: [binary_part(text, 0, w) | chunk(binary_part(text, w, byte_size(text) - w), w)]

  defp alphabet(:base64), do: ~c"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  defp alphabet(:base64url), do: ~c"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
  defp alphabet(:base32), do: ~c"ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
  defp alphabet(:base32hex), do: ~c"0123456789ABCDEFGHIJKLMNOPQRSTUV"
  defp alphabet(:base16), do: ~c"0123456789ABCDEFabcdef"
  defp alphabet(e) when e in [:base2msbf, :base2lsbf], do: ~c"01"
  defp alphabet(:z85), do: @z85

  defp encode_data(:base64, d), do: {:ok, Base.encode64(d)}
  defp encode_data(:base64url, d), do: {:ok, Base.url_encode64(d)}
  defp encode_data(:base32, d), do: {:ok, Base.encode32(d)}
  defp encode_data(:base32hex, d), do: {:ok, Base.hex_encode32(d)}
  defp encode_data(:base16, d), do: {:ok, Base.encode16(d)}
  defp encode_data(:base2msbf, d), do: {:ok, for(<<b::1 <- d>>, into: "", do: <<?0 + b>>)}
  defp encode_data(:base2lsbf, d), do: {:ok, for(<<byte <- d>>, into: "", do: for(i <- 0..7, into: "", do: <<?0 + (byte >>> i &&& 1)>>))}
  defp encode_data(:z85, d) when rem(byte_size(d), 4) == 0, do: {:ok, z85_encode(d)}
  defp encode_data(:z85, _), do: {:error, "invalid input (length must be a multiple of 4 characters)"}

  defp decode(:base64, d), do: Base.decode64(d, padding: false) |> or_padded(&Base.decode64/1, d)
  defp decode(:base64url, d), do: Base.url_decode64(d, padding: false) |> or_padded(&Base.url_decode64/1, d)
  defp decode(:base32, d), do: Base.decode32(d)
  defp decode(:base32hex, d), do: Base.hex_decode32(d)
  defp decode(:base16, d), do: Base.decode16(d, case: :mixed)

  defp decode(e, d) when e in [:base2msbf, :base2lsbf] do
    if rem(byte_size(d), 8) == 0 and d =~ ~r/^[01]*$/ do
      bytes = for <<group::binary-8 <- d>>, into: "", do: <<String.to_integer(if(e == :base2msbf, do: group, else: String.reverse(group)), 2)>>
      {:ok, bytes}
    else
      :error
    end
  end

  defp decode(:z85, d) when rem(byte_size(d), 5) == 0, do: z85_decode(d)
  defp decode(:z85, _), do: :error

  defp or_padded({:ok, _} = ok, _fun, _d), do: ok
  defp or_padded(:error, fun, d), do: fun.(d)

  defp z85_encode(d) do
    for <<n::32 <- d>>, into: "" do
      for i <- 4..0//-1, into: "", do: <<elem(@z85_tuple, rem(div(n, Integer.pow(85, i)), 85))>>
    end
  end

  defp z85_decode(d) do
    try do
      {:ok, for(<<group::binary-5 <- d>>, into: "", do: <<Enum.reduce(:binary.bin_to_list(group), 0, fn c, acc -> acc * 85 + Map.fetch!(@z85_index, c) end)::32>>)}
    rescue
      _ -> :error
    end
  end
end
