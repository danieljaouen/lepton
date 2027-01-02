defmodule Lepton.Coreutils do
  @moduledoc """
  What the GNU coreutils commands in `Lepton.Coreutils.*` share: reading
  operands (FILE, or `-` for standard input), splitting them into lines,
  option parsing helpers, and the error convention (`NAME: message`).
  """

  alias Lepton.IO

  @doc "The whole of FILE (`-`: standard input) as a binary: `{:ok, data}` or `{:error, message}`."
  def read(ctx, "-") do
    {:ok, if(ctx.stdin, do: read_dev(ctx.stdin, []), else: "")}
  end

  def read(ctx, file) do
    path = Lepton.Ctx.path(ctx, file)

    cond do
      File.dir?(path) ->
        {:error, "#{file}: Is a directory"}

      true ->
        with :ok <- Lepton.Users.check_read(ctx, path),
             {:ok, data} <- File.read(path) do
          {:ok, data}
        else
          {:error, r} -> {:error, "#{file}: #{message(r)}"}
        end
    end
  end

  defp read_dev(dev, acc) do
    case IO.read_chars(dev, 65_536) do
      data when is_binary(data) -> read_dev(dev, [acc | data])
      _ -> :erlang.iolist_to_binary(acc)
    end
  end

  @doc "A file error as coreutils words it (`No such file or directory`)."
  def message(r) when is_atom(r) do
    case r do
      :enoent -> "No such file or directory"
      :eacces -> "Permission denied"
      :eisdir -> "Is a directory"
      :enotdir -> "Not a directory"
      :eexist -> "File exists"
      :enotempty -> "Directory not empty"
      :exdev -> "Invalid cross-device link"
      :eperm -> "Operation not permitted"
      :enospc -> "No space left on device"
      other -> other |> :file.format_error() |> to_string()
    end
  end

  def message(r), do: to_string(r)

  @doc "Lines of `data` without their ends (`sep`: \"\\n\", or <<0>> for -z); a last line without one counts."
  def lines(data, sep \\ "\n") do
    parts = :binary.split(data, sep, [:global])
    if List.last(parts) == "", do: Enum.drop(parts, -1), else: parts
  end

  @doc "Every FILE operand (`-` when none) read whole, or the first error."
  def read_all(ctx, files) do
    files = if files == [], do: ["-"], else: files

    Enum.reduce_while(files, {:ok, []}, fn f, {:ok, acc} ->
      case read(ctx, f) do
        {:ok, d} -> {:cont, {:ok, [{f, d} | acc]}}
        {:error, _} = e -> {:halt, e}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      e -> e
    end
  end

  @doc "Say `NAME: msg` on standard error; returns `status`."
  def fail(ctx, name, msg, status \\ 1) do
    IO.err(ctx, name <> ": " <> msg)
    status
  end

  @doc """
  Parse options by a spec: `%{"-w" => {:width, :value}, "-s" => {:split, true}}`
  (long ones `"--width"` likewise, `--width=N` too), stopping at `--`;
  short flags cluster (`-sw 60`, `-w60`). Returns `{:ok, opts, operands}`
  or `{:error, message}`. Options may follow operands (GNU's permutation)
  unless `stop_at_operand: true`.
  """
  def parse(args, spec, defaults, opts \\ []) do
    parse(args, spec, defaults, [], opts[:stop_at_operand] == true)
  end

  defp parse([], _spec, acc, ops, _stop), do: {:ok, acc, Enum.reverse(ops)}
  defp parse(["--" | rest], _spec, acc, ops, _stop), do: {:ok, acc, Enum.reverse(ops) ++ rest}

  defp parse(["--" <> long = arg | rest], spec, acc, ops, stop) do
    {name, inline} =
      case String.split(long, "=", parts: 2) do
        [n, v] -> {"--" <> n, v}
        [n] -> {"--" <> n, nil}
      end

    case spec[name] do
      nil ->
        {:error, "unrecognized option '#{arg}'"}

      {key, :value} ->
        case {inline, rest} do
          {nil, [v | rest]} -> parse(rest, spec, Map.put(acc, key, v), ops, stop)
          {nil, []} -> {:error, "option '#{name}' requires an argument"}
          {v, _} -> parse(rest, spec, Map.put(acc, key, v), ops, stop)
        end

      {key, :list} ->
        case {inline, rest} do
          {nil, [v | rest]} -> parse(rest, spec, Map.update(acc, key, [v], &(&1 ++ [v])), ops, stop)
          {nil, []} -> {:error, "option '#{name}' requires an argument"}
          {v, _} -> parse(rest, spec, Map.update(acc, key, [v], &(&1 ++ [v])), ops, stop)
        end

      # (an optional value: --header, --header=2)
      {key, :optional, default} ->
        parse(rest, spec, Map.put(acc, key, inline || default), ops, stop)

      {key, value} ->
        if inline, do: {:error, "option '#{name}' doesn't allow an argument"}, else: parse(rest, spec, Map.put(acc, key, value), ops, stop)
    end
  end

  defp parse(["-" <> <<c::utf8, more::binary>> | rest], spec, acc, ops, stop) do
    case spec["-" <> <<c::utf8>>] do
      nil ->
        cond do
          # (-NUM: handled by a "-#" entry, as head -5)
          spec["-#"] != nil and Regex.match?(~r/^\d+$/, <<c::utf8, more::binary>>) ->
            {key, _} = spec["-#"]
            parse(rest, spec, Map.put(acc, key, <<c::utf8, more::binary>>), ops, stop)

          true ->
            {:error, "invalid option -- '#{<<c::utf8>>}'"}
        end

      {key, kind} when kind in [:value, :list] ->
        put = fn acc, v -> if kind == :list, do: Map.update(acc, key, [v], &(&1 ++ [v])), else: Map.put(acc, key, v) end

        case {more, rest} do
          {"", [v | rest]} -> parse(rest, spec, put.(acc, v), ops, stop)
          {"", []} -> {:error, "option requires an argument -- '#{<<c::utf8>>}'"}
          {v, _} -> parse(rest, spec, put.(acc, v), ops, stop)
        end

      {key, :optional, default} ->
        parse(rest, spec, Map.put(acc, key, if(more == "", do: default, else: more)), ops, stop)

      {key, :count} ->
        acc = Map.update(acc, key, 1, &((&1 || 0) + 1))
        if more == "", do: parse(rest, spec, acc, ops, stop), else: parse(["-" <> more | rest], spec, acc, ops, stop)

      {key, value} ->
        acc = Map.put(acc, key, value)
        if more == "", do: parse(rest, spec, acc, ops, stop), else: parse(["-" <> more | rest], spec, acc, ops, stop)
    end
  end

  defp parse([op | rest], _spec, acc, ops, true), do: {:ok, acc, Enum.reverse([op | ops]) ++ rest}
  defp parse([op | rest], spec, acc, ops, stop), do: parse(rest, spec, acc, [op | ops], stop)

  @doc "A whole number (`min` or more), or `{:error, message}` naming what it was for."
  def int(v, what, min \\ 0) do
    case Integer.parse(to_string(v)) do
      {n, ""} when n >= min -> {:ok, n}
      _ -> {:error, "invalid #{what}: '#{v}'"}
    end
  end

  @doc """
  A size as GNU writes them: `10`, `10K` (1024), `10KB` (1000), `10KiB`,
  M, G, T, P, E; `b` 512. `{:ok, bytes}` or `{:error, message}`.
  """
  def size(text, what \\ "size") do
    case Regex.run(~r/^(\d+)([bKkMGTPEZY]?)(iB|B)?$/, text) do
      [_, n, ""] -> {:ok, String.to_integer(n)}
      [_, n, "b"] -> {:ok, String.to_integer(n) * 512}
      [_, n, u | rest] when u not in ["", "b"] ->
        base = if rest == ["B"], do: 1000, else: 1024
        p = Enum.find_index(~w(K M G T P E Z Y), &(&1 == String.upcase(u))) + 1
        {:ok, String.to_integer(n) * Integer.pow(base, p)}

      _ ->
        {:error, "invalid #{what}: '#{text}'"}
    end
  end

  import Bitwise

  @doc """
  A file mode from a chmod-style MODE: octal (`755`), or symbolic clauses
  separated by commas (`u+x,go-w`, `a=rX`, `+t`, `g=u`) applied to
  `current`. `dir?`: whether X applies (a directory, or execute already
  set). `{:ok, mode}` or `:error`.
  """
  def mode(spec, current, dir? \\ false) do
    cond do
      Regex.match?(~r/^[0-7]{1,4}$/, spec) ->
        {:ok, String.to_integer(spec, 8)}

      true ->
        spec
        |> String.split(",")
        |> Enum.reduce_while({:ok, current}, fn clause, {:ok, m} ->
          case Regex.run(~r/^([ugoa]*)((?:[+\-=][rwxXst]*|[+\-=][ugo])+)$/, clause) do
            [_, who, actions] ->
              {:cont, {:ok, apply_actions(who, Regex.scan(~r/([+\-=])([rwxXst]*|[ugo])/, actions), m, dir?)}}

            _ ->
              {:halt, :error}
          end
        end)
    end
  end

  defp apply_actions(who, actions, m, dir?) do
    # (no who: as if a, but not the bits a 022 umask keeps, as GNU's: -w
    # takes away only the owner's; Lepton makes files 644, as that umask)
    keep = if who == "", do: 0o7777 &&& bnot(0o022), else: 0o7777
    who = if who in ["", "a"], do: "ugo", else: who

    Enum.reduce(actions, m, fn [_, op, perms], m ->
      bits =
        if perms in ["u", "g", "o"] do
          shift = %{"u" => 6, "g" => 3, "o" => 0}[perms]
          rwx = m >>> shift &&& 7
          for(w <- String.graphemes(who), reduce: 0, do: (acc -> acc ||| rwx <<< %{"u" => 6, "g" => 3, "o" => 0}[w]))
        else
          exec? = dir? or (m &&& 0o111) != 0

          for p <- String.graphemes(perms), w <- String.graphemes(who), reduce: 0 do
            acc ->
              shift = %{"u" => 6, "g" => 3, "o" => 0}[w]

              acc |||
                case p do
                  "r" -> 4 <<< shift
                  "w" -> 2 <<< shift
                  "x" -> 1 <<< shift
                  "X" -> if exec?, do: 1 <<< shift, else: 0
                  "s" -> %{"u" => 0o4000, "g" => 0o2000, "o" => 0}[w]
                  "t" -> if w == "o", do: 0o1000, else: 0
                end
          end
        end

      mask = for(w <- String.graphemes(who), reduce: 0, do: (acc -> acc ||| (7 <<< %{"u" => 6, "g" => 3, "o" => 0}[w]) ||| %{"u" => 0o4000, "g" => 0o2000, "o" => 0o1000}[w]))

      bits = bits &&& keep

      case op do
        "+" -> m ||| bits
        "-" -> m &&& bnot(bits)
        "=" -> (m &&& bnot(mask &&& keep)) ||| bits
      end
    end)
  end
end
