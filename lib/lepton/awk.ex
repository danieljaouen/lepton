defmodule Lepton.Awk do
  @moduledoc """
  `awk`: the pattern scanning language (POSIX awk, with a few gawk
  extras: `nextfile`, `\\<`/`\\>` word boundaries, `length(array)`, a
  regex `RS`, `fflush`). `Lepton.Awk.Parser` reads the program; this
  module runs it.

  Values: numbers (floats), strings (binaries), "strnums" (`{:sn,
  string, number}`: input that looks like a number, compared as one) and
  `:uninit` (both "" and 0). The interpreter's state (variables,
  arrays, the current record, open files) lives in the process
  dictionary of the process running `awk`, cleared when it ends.
  """

  alias Lepton.Awk.Parser
  alias Lepton.Ctx

  @num_re ~r/^[ \t\n\r\f\v]*([-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?)/
  @looks_num ~r/^[ \t\n\r\f\v]*[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?[ \t\n\r\f\v]*$/

  @doc """
  Run `awk` with command-line `args` in `ctx`; returns the exit status.
  """
  def main(args, ctx) do
    case options(args, %{fs: nil, assigns: [], files: []}) do
      {:error, msg} ->
        Lepton.IO.err(ctx, "awk: " <> msg)
        Lepton.IO.err(ctx, "usage: awk [-F SEP] [-v VAR=VALUE] 'PROGRAM' | -f FILE [FILE | VAR=VALUE ...]")
        2

      {:ok, opts, operands} ->
        with {:ok, src, operands} <- source(opts, operands, ctx),
             {:ok, prog} <- Parser.parse(src) do
          run(prog, opts, operands, ctx)
        else
          {:error, msg} ->
            Lepton.IO.err(ctx, "awk: " <> msg)
            2
        end
    end
  end

  defp options(["--" | rest], o), do: {:ok, o, rest}
  defp options(["-F" | []], _), do: {:error, "-F needs a separator"}
  defp options(["-F", fs | rest], o), do: options(rest, %{o | fs: fs})
  defp options(["-F" <> fs | rest], o), do: options(rest, %{o | fs: fs})
  defp options(["-v"], _), do: {:error, "-v needs VAR=VALUE"}
  defp options(["-v", a | rest], o), do: assign_opt(a, rest, o)
  defp options(["-v" <> a | rest], o), do: assign_opt(a, rest, o)
  defp options(["-f"], _), do: {:error, "-f needs a file"}
  defp options(["-f", f | rest], o), do: options(rest, %{o | files: o.files ++ [f]})
  defp options(["-f" <> f | rest], o), do: options(rest, %{o | files: o.files ++ [f]})
  defp options(["-" <> x | _], _) when x != "", do: {:error, "unknown option -#{x}"}
  defp options(rest, o), do: {:ok, o, rest}

  defp assign_opt(a, rest, o) do
    case assignment(a) do
      {_, _} = kv -> options(rest, %{o | assigns: o.assigns ++ [kv]})
      nil -> {:error, "-v: #{a}: not VAR=VALUE"}
    end
  end

  defp assignment(a) do
    case Regex.run(~r/^([A-Za-z_][A-Za-z0-9_]*)=(.*)$/s, a) do
      [_, k, v] -> {k, Parser.unescape(v)}
      nil -> nil
    end
  end

  defp source(%{files: []}, [prog | rest], _), do: {:ok, prog, rest}
  defp source(%{files: []}, [], _), do: {:error, "no program"}

  defp source(%{files: files}, operands, ctx) do
    Enum.reduce_while(files, {:ok, "", operands}, fn f, {:ok, acc, ops} ->
      path = if f == "-", do: nil, else: Ctx.path(ctx, f)

      read =
        if path,
          do: with(:ok <- Lepton.Users.check_read(ctx, path), do: File.read(path)),
          else: {:ok, Lepton.IO.read_all(ctx.stdin)}

      case read do
        {:ok, text} -> {:cont, {:ok, acc <> text <> "\n", ops}}
        {:error, r} -> {:halt, {:error, "#{f}: #{:file.format_error(r)}"}}
      end
    end)
  end

  # -- running ------------------------------------------------------------------------------

  defp run(prog, opts, operands, ctx) do
    keys = Process.get_keys()

    try do
      setup(prog, opts, operands, ctx)
      status = run_program(prog)
      finish()
      status
    rescue
      e in ArithmeticError ->
        flush()
        close_all()
        _ = e
        Lepton.IO.err(ctx, "awk: arithmetic overflow, or a value out of range")
        2
    catch
      {:awk_error, msg} ->
        flush()
        close_all()
        Lepton.IO.err(ctx, "awk: " <> msg)
        2
    after
      for k <- Process.get_keys() -- keys, do: Process.delete(k)
    end
  end

  defp setup(prog, opts, operands, ctx) do
    Process.put(:awk_ctx, ctx)
    Process.put(:awk_prog, prog)
    Process.put(:awk_frames, [])
    Process.put(:awk_rec, "")
    Process.put(:awk_fields, {})
    Process.put(:awk_nf, 0)
    Process.put(:awk_streams, %{})
    Process.put(:awk_ranges, %{})
    Process.put(:awk_status, 0)
    Process.put(:awk_out, {[], 0})
    Process.put(:awk_tty, Lepton.TTY.tty?(ctx.stdout))
    Process.put(:awk_main, %{argi: 1, reader: nil, used: false, done: false})
    Process.put(:awk_seed, 0.0)
    :rand.seed(:exsss, {0, 0, 0})
    Process.put(:awk_arrparams, Map.new(prog.funcs, fn {f, {params, body}} -> {f, array_params(params, body)} end))

    fs = if opts.fs, do: (if opts.fs == "t", do: "\t", else: Parser.unescape(opts.fs)), else: " "

    Process.put(:awk_g, %{
      "FS" => fs, "OFS" => " ", "ORS" => "\n", "RS" => "\n", "NR" => 0.0, "FNR" => 0.0,
      "SUBSEP" => "\x1c", "CONVFMT" => "%.6g", "OFMT" => "%.6g", "RSTART" => 0.0,
      "RLENGTH" => -1.0, "FILENAME" => "", "ARGC" => (length(operands) + 1) / 1
    })

    put_array("ENVIRON", Map.new(ctx.env, fn {k, v} -> {k, strnum(v)} end))
    put_array("ARGV", Map.new(Enum.with_index(["awk" | operands]), fn {a, i} -> {Integer.to_string(i), strnum(a)} end))
    for {k, v} <- opts.assigns, do: set_var(k, strnum(v))
  end

  defp put_array(name, map) do
    id = make_ref()
    Process.put({:awk_a, id}, map)
    Process.put(:awk_g, Map.put(Process.get(:awk_g), name, {:arr, id}))
  end

  defp run_program(prog) do
    exit_code =
      catch_exit(fn ->
        Enum.each(prog.begin, &exec/1)

        if prog.rules != [] or prog.end != [] do
          main_loop(prog.rules)
        end
      end)

    exit_code =
      case exit_code do
        {:exited, _} = e -> e
        _ -> nil
      end

    end_code = catch_exit(fn -> Enum.each(prog.end, &exec/1) end)

    code =
      case {end_code, exit_code} do
        {{:exited, c}, _} when c != nil -> c
        {_, {:exited, c}} when c != nil -> c
        _ -> nil
      end

    code || Process.get(:awk_status)
  end

  # (an exit in BEGIN or the rules still runs END: run_program goes on)
  defp catch_exit(fun) do
    fun.()
  catch
    {:awk_exit, code} -> {:exited, code}
    :awk_next -> throw({:awk_error, "next used in BEGIN or END"})
  end

  defp main_loop(rules) do
    case next_main() do
      :eof ->
        :ok

      {:ok, rec} ->
        set_record(rec)

        try do
          Enum.each(rules, &rule/1)
        catch
          :awk_next -> :ok
          :awk_nextfile -> skip_file()
        end

        main_loop(rules)
    end
  end

  defp rule({nil, action}), do: act(action)

  defp rule({{:expr, e}, action}), do: if(truthy?(cond_value(e)), do: act(action))

  defp rule({{:range, a, b, n}, action}) do
    ranges = Process.get(:awk_ranges)

    if Map.get(ranges, n) do
      if truthy?(cond_value(b)), do: Process.put(:awk_ranges, Map.delete(ranges, n))
      act(action)
    else
      if truthy?(cond_value(a)) do
        unless truthy?(cond_value(b)), do: Process.put(:awk_ranges, Map.put(ranges, n, true))
        act(action)
      end
    end
  end

  defp act(nil), do: out(:stdout, [to_str(get_field(0)), ors()])
  defp act(stmt), do: exec(stmt)

  defp cond_value(e), do: eval(e)

  defp finish do
    flush()
    close_all()
  end

  # -- statements ---------------------------------------------------------------------------
  #
  # exec returns :normal, :break or :continue; next, exit and return throw.

  defp exec(:nop), do: :normal

  defp exec({:block, stmts}), do: exec_list(stmts)

  defp exec({:expr, e}) do
    eval(e)
    :normal
  end

  defp exec({:print, [], redir}), do: print_to(redir, [to_str(get_field(0)), ors()])

  defp exec({:print, args, redir}) do
    ofs = to_str(get_var("OFS"))
    print_to(redir, [Enum.map_intersperse(args, ofs, &out_str(eval(&1))), ors()])
  end

  defp exec({:printf, [f | args], redir}), do: print_to(redir, sprintf(to_str(eval(f)), Enum.map(args, &eval/1)))

  defp exec({:if, c, a, b}) do
    cond do
      truthy?(cond_value(c)) -> exec(a)
      b -> exec(b)
      true -> :normal
    end
  end

  defp exec({:while, c, body} = w) do
    if truthy?(cond_value(c)) do
      case exec(body) do
        :break -> :normal
        _ -> exec(w)
      end
    else
      :normal
    end
  end

  defp exec({:do, body, c} = d) do
    case exec(body) do
      :break -> :normal
      _ -> if truthy?(cond_value(c)), do: exec(d), else: :normal
    end
  end

  defp exec({:for, init, c, step, body}) do
    if init, do: exec(init)
    for_loop(c, step, body)
  end

  defp exec({:forin, v, a, body}) do
    keys = array(a) |> Map.keys() |> sort_keys()

    Enum.reduce_while(keys, :normal, fn k, _ ->
      # (an element deleted on the way is skipped)
      if Map.has_key?(array(a), k) do
        set_var(v, strnum(k))

        case exec(body) do
          :break -> {:halt, :normal}
          _ -> {:cont, :normal}
        end
      else
        {:cont, :normal}
      end
    end)
  end

  defp exec(:break), do: :break
  defp exec(:continue), do: :continue
  defp exec(:next), do: throw(:awk_next)
  defp exec(:nextfile), do: throw(:awk_nextfile)
  defp exec({:exit, nil}), do: throw({:awk_exit, nil})
  defp exec({:exit, e}), do: throw({:awk_exit, trunc(to_num(eval(e)))})
  defp exec({:return, nil}), do: throw({:awk_return, :uninit})
  defp exec({:return, e}), do: throw({:awk_return, eval(e)})

  defp exec({:delete, a, nil}) do
    {:arr, id} = array_ref(a)
    Process.put({:awk_a, id}, %{})
    :normal
  end

  defp exec({:delete, a, subs}) do
    {:arr, id} = array_ref(a)
    Process.put({:awk_a, id}, Map.delete(Process.get({:awk_a, id}), subscript(subs)))
    :normal
  end

  defp exec_list([]), do: :normal

  defp exec_list([s | rest]) do
    case exec(s) do
      :normal -> exec_list(rest)
      other -> other
    end
  end

  defp for_loop(c, step, body) do
    if c == nil or truthy?(cond_value(c)) do
      case exec(body) do
        :break ->
          :normal

        _ ->
          if step, do: exec(step)
          for_loop(c, step, body)
      end
    else
      :normal
    end
  end

  # Numbers first, in order, then the rest.
  defp sort_keys(keys) do
    Enum.sort_by(keys, fn k ->
      case strnum(k) do
        {:sn, _, n} -> {0, n, k}
        _ -> {1, 0, k}
      end
    end)
  end

  defp ors, do: to_str(get_var("ORS"))

  # -- expressions --------------------------------------------------------------------------

  defp eval({:num, n}), do: n
  defp eval({:str, s}), do: s
  defp eval({:group, e}), do: eval(e)
  defp eval({:re, src}), do: bool(matches?(to_str(get_field(0)), src))
  defp eval({:var, v}), do: scalar(v)
  defp eval({:field, e}), do: get_field(field_index(e))
  defp eval({:index, a, subs}), do: get_elem(a, subscript(subs))

  defp eval({:assign, :=, lv, e}) do
    v = eval(e)
    v = if is_tuple(v) and elem(v, 0) == :arr, do: throw({:awk_error, "can't assign an array"}), else: v
    assign(lv, v)
  end

  defp eval({:assign, op, lv, e}) do
    # (the right side first: a[i++] += i reads i once)
    b = to_num(eval(e))
    a = to_num(eval(lv))
    assign(lv, arith(op_of(op), a, b))
  end

  defp eval({:cond, c, a, b}), do: if(truthy?(cond_value(c)), do: eval(a), else: eval(b))
  defp eval({:or, a, b}), do: bool(truthy?(cond_value(a)) or truthy?(cond_value(b)))
  defp eval({:and, a, b}), do: bool(truthy?(cond_value(a)) and truthy?(cond_value(b)))
  defp eval({:not, e}), do: bool(not truthy?(cond_value(e)))
  defp eval({:in, subs, a}), do: bool(Map.has_key?(array(a), subscript(subs)))

  defp eval({:match, neg, s, re}) do
    m = matches?(to_str(eval(s)), regex_of(re))
    bool(if neg, do: not m, else: m)
  end

  defp eval({:cmp, op, a, b}) do
    c = compare(eval(a), eval(b))

    bool(
      case op do
        :< -> c == :lt
        :<= -> c != :gt
        :> -> c == :gt
        :>= -> c != :lt
        :== -> c == :eq
        :!= -> c != :eq
      end
    )
  end

  defp eval({:concat, a, b}) do
    x = to_str(eval(a))
    x <> to_str(eval(b))
  end

  defp eval({:bin, op, a, b}) do
    x = to_num(eval(a))
    arith(op, x, to_num(eval(b)))
  end

  defp eval({:neg, e}), do: -to_num(eval(e)) + 0.0
  defp eval({:plus, e}), do: to_num(eval(e))

  defp eval({:preinc, lv}), do: assign(lv, to_num(eval(lv)) + 1)
  defp eval({:predec, lv}), do: assign(lv, to_num(eval(lv)) - 1)

  defp eval({:postinc, lv}) do
    n = to_num(eval(lv))
    assign(lv, n + 1)
    n
  end

  defp eval({:postdec, lv}) do
    n = to_num(eval(lv))
    assign(lv, n - 1)
    n
  end

  defp eval({:call, f, args}), do: call(f, args)
  defp eval({:builtin, f, args}), do: builtin(f, args)
  defp eval({:getline, lv, src}), do: getline(lv, src)

  defp op_of(:"+="), do: :+
  defp op_of(:"-="), do: :-
  defp op_of(:"*="), do: :*
  defp op_of(:"/="), do: :/
  defp op_of(:"%="), do: :%
  defp op_of(:"^="), do: :^

  defp arith(:+, a, b), do: a + b
  defp arith(:-, a, b), do: a - b
  defp arith(:*, a, b), do: a * b
  defp arith(:/, _, b) when b == 0, do: throw({:awk_error, "division by zero"})
  defp arith(:/, a, b), do: a / b
  defp arith(:%, _, b) when b == 0, do: throw({:awk_error, "division by zero in %"})
  defp arith(:%, a, b), do: :math.fmod(a, b)
  defp arith(:^, a, b), do: power(a, b)

  defp power(a, b) when b == trunc(b) and b >= 0, do: ipow(a, trunc(b), 1.0)
  defp power(a, b), do: :math.pow(a, b)

  defp ipow(_, 0, acc), do: acc
  defp ipow(a, n, acc) when rem(n, 2) == 1, do: ipow(a * a, div(n, 2), acc * a)
  defp ipow(a, n, acc), do: ipow(a * a, div(n, 2), acc)

  defp bool(true), do: 1.0
  defp bool(false), do: 0.0

  defp field_index(e) do
    n = to_num(eval(e))
    if n < 0, do: throw({:awk_error, "trying to access out of range field #{trunc(n)}"})
    trunc(n)
  end

  # -- lvalues --------------------------------------------------------------------------------

  defp assign({:var, v}, val) do
    set_var(v, val)
    val
  end
  defp assign({:group, lv}, val), do: assign(lv, val)

  defp assign({:field, e}, val) do
    set_field(field_index(e), val)
    val
  end

  defp assign({:index, a, subs}, val) do
    {:arr, id} = array_ref(a)
    Process.put({:awk_a, id}, Map.put(Process.get({:awk_a, id}), subscript(subs), val))
    val
  end

  defp assign(_, _), do: throw({:awk_error, "assignment to something that isn't a variable"})

  # -- variables and arrays -------------------------------------------------------------------

  defp get_var("NF") do
    split_record()
    Process.get(:awk_nf) / 1
  end

  defp get_var(v) do
    case Process.get(:awk_frames) do
      [frame | _] when is_map_key(frame, v) -> Map.fetch!(frame, v)
      _ -> Map.get(Process.get(:awk_g), v, :uninit)
    end
  end

  defp scalar(v) do
    case get_var(v) do
      {:arr, _} -> throw({:awk_error, "can't use array #{v} in a scalar context"})
      val -> val
    end
  end

  defp set_var("NF", val) do
    set_nf(trunc(to_num(val)))
    true
  end

  defp set_var(v, val) do
    case Process.get(:awk_frames) do
      [frame | rest] when is_map_key(frame, v) ->
        check_scalar(Map.fetch!(frame, v), v)
        Process.put(:awk_frames, [Map.put(frame, v, val) | rest])

      _ ->
        g = Process.get(:awk_g)
        check_scalar(Map.get(g, v), v)
        Process.put(:awk_g, Map.put(g, v, val))
    end

    true
  end

  defp check_scalar({:arr, _}, v), do: throw({:awk_error, "can't assign to #{v}: it's an array"})
  defp check_scalar(_, _), do: :ok

  # The array a name stands for, made on first use.
  defp array_ref(a) do
    case get_var(a) do
      {:arr, _} = ref ->
        ref

      :uninit ->
        ref = {:arr, make_ref()}
        Process.put({:awk_a, elem(ref, 1)}, %{})
        bind(a, ref)
        ref

      _ ->
        throw({:awk_error, "can't use scalar #{a} as an array"})
    end
  end

  defp bind(a, ref) do
    case Process.get(:awk_frames) do
      [frame | rest] when is_map_key(frame, a) -> Process.put(:awk_frames, [Map.put(frame, a, ref) | rest])
      _ -> Process.put(:awk_g, Map.put(Process.get(:awk_g), a, ref))
    end
  end

  defp array(a) do
    {:arr, id} = array_ref(a)
    Process.get({:awk_a, id})
  end

  defp get_elem(a, k) do
    {:arr, id} = array_ref(a)
    map = Process.get({:awk_a, id})

    case map do
      %{^k => v} -> v
      _ ->
        Process.put({:awk_a, id}, Map.put(map, k, :uninit))
        :uninit
    end
  end

  defp subscript([e]), do: to_str(eval(e))
  defp subscript(subs), do: Enum.map_join(subs, to_str(get_var("SUBSEP")), &to_str(eval(&1)))

  # -- user functions -----------------------------------------------------------------------

  defp call(f, args) do
    {params, body} = Map.get(Process.get(:awk_prog).funcs, f) || throw({:awk_error, "calling undefined function #{f}"})
    if length(args) > length(params), do: throw({:awk_error, "function #{f} called with #{length(args)} arguments, takes #{length(params)}"})
    arr_params = Map.fetch!(Process.get(:awk_arrparams), f)

    vals =
      args
      |> Enum.with_index()
      |> Enum.map(fn {arg, i} ->
        case arg do
          {:var, v} ->
            case get_var(v) do
              {:arr, _} = ref -> ref
              :uninit -> if MapSet.member?(arr_params, Enum.at(params, i)), do: array_ref(v), else: :uninit
              val -> val
            end

          _ ->
            eval(arg)
        end
      end)

    frame = Map.new(Enum.zip(params, vals ++ List.duplicate(:uninit, length(params) - length(vals))))
    frames = Process.get(:awk_frames)
    if length(frames) > 10_000, do: throw({:awk_error, "function calls nested too deep (in #{f})"})
    Process.put(:awk_frames, [frame | frames])

    try do
      exec(body)
      :uninit
    catch
      {:awk_return, v} -> v
    after
      Process.put(:awk_frames, frames)
    end
  end

  # The parameters a function uses as arrays (an unset variable passed
  # for one becomes an array the caller sees).
  defp array_params(params, body) do
    used = collect_arrays(body, MapSet.new())
    MapSet.intersection(used, MapSet.new(params))
  end

  defp collect_arrays({:index, a, subs}, acc), do: collect_arrays(subs, MapSet.put(acc, a))
  defp collect_arrays({:in, subs, a}, acc), do: collect_arrays(subs, MapSet.put(acc, a))
  defp collect_arrays({:delete, a, subs}, acc), do: collect_arrays(subs, MapSet.put(acc, a))
  defp collect_arrays({:forin, _, a, body}, acc), do: collect_arrays(body, MapSet.put(acc, a))
  defp collect_arrays({:builtin, "split", [s, {:var, a} | rest]}, acc), do: collect_arrays([s | rest], MapSet.put(acc, a))
  defp collect_arrays(t, acc) when is_tuple(t), do: collect_arrays(Tuple.to_list(t), acc)
  defp collect_arrays(l, acc) when is_list(l), do: Enum.reduce(l, acc, &collect_arrays/2)
  defp collect_arrays(_, acc), do: acc

  # -- the record and its fields ---------------------------------------------------------------

  defp set_record(rec) do
    Process.put(:awk_rec, rec)
    Process.put(:awk_fields, nil)
  end

  defp split_record do
    if Process.get(:awk_fields) == nil do
      fields = field_split(Process.get(:awk_rec), to_str(get_var("FS")))
      Process.put(:awk_fields, List.to_tuple(fields))
      Process.put(:awk_nf, length(fields))
    end
  end

  defp get_field(0), do: strnum(Process.get(:awk_rec))

  defp get_field(i) do
    split_record()

    if i <= Process.get(:awk_nf), do: strnum(elem(Process.get(:awk_fields), i - 1)), else: :uninit
  end

  defp set_field(0, val), do: set_record(to_str(val))

  defp set_field(i, val) do
    split_record()
    nf = Process.get(:awk_nf)
    fields = Tuple.to_list(Process.get(:awk_fields))
    fields = if i > nf, do: fields ++ List.duplicate("", i - nf), else: fields
    fields = List.replace_at(fields, i - 1, to_str(val))
    rebuild(fields)
  end

  defp set_nf(n) do
    if n < 0, do: throw({:awk_error, "NF set to a negative value"})
    split_record()
    nf = Process.get(:awk_nf)
    fields = Tuple.to_list(Process.get(:awk_fields))
    rebuild(if n <= nf, do: Enum.take(fields, n), else: fields ++ List.duplicate("", n - nf))
  end

  defp rebuild(fields) do
    Process.put(:awk_fields, List.to_tuple(fields))
    Process.put(:awk_nf, length(fields))
    Process.put(:awk_rec, Enum.join(fields, to_str(get_var("OFS"))))
  end

  @doc "Split `s` into fields by `fs`, as awk does."
  def field_split(s, fs), do: field_split(s, fs, paragraph?())

  defp paragraph?, do: Process.get(:awk_g) != nil and to_str(get_var("RS")) == ""

  defp field_split("", _, _), do: []
  defp field_split(s, " ", _), do: String.split(s, [" ", "\t", "\n"], trim: true)
  defp field_split(s, "", _), do: chars(s)
  defp field_split(s, <<c>> = fs, false) when c != ?\\, do: :binary.split(s, fs, [:global])
  defp field_split(s, fs, para), do: Regex.split(compile(if(para, do: "(?:#{fs})|\n", else: fs), s), s)

  # -- strings and numbers ------------------------------------------------------------------

  @doc "A string's leading number (0 when none), as awk reads one."
  def str_to_num(s) do
    case Regex.run(@num_re, s, capture: :all_but_first) do
      [m] ->
        {sign, m} =
          case m do
            "-" <> r -> {-1, r}
            "+" <> r -> {1, r}
            r -> {1, r}
          end

        {mant, exp} =
          case String.split(String.downcase(m), "e") do
            [a, e] -> {a, e}
            [a] -> {a, "0"}
          end

        mant = if String.starts_with?(mant, "."), do: "0" <> mant, else: mant
        mant = if String.ends_with?(mant, "."), do: mant <> "0", else: mant
        mant = if String.contains?(mant, "."), do: mant, else: mant <> ".0"

        case Float.parse(mant <> "e" <> exp) do
          {f, _} -> sign * f
          :error -> 0.0
        end

      nil ->
        0.0
    end
  rescue
    ArgumentError -> 0.0
  end

  defp strnum(s) when is_binary(s) do
    if Regex.match?(@looks_num, s), do: {:sn, s, str_to_num(s)}, else: s
  end

  defp to_num(n) when is_float(n), do: n
  defp to_num({:sn, _, n}), do: n
  defp to_num(:uninit), do: 0.0
  defp to_num(s) when is_binary(s), do: str_to_num(s)
  defp to_num({:arr, _}), do: throw({:awk_error, "can't use an array as a number"})

  defp to_str(s) when is_binary(s), do: s
  defp to_str({:sn, s, _}), do: s
  defp to_str(:uninit), do: ""
  defp to_str(n) when is_float(n), do: num_str(n, "CONVFMT")
  defp to_str({:arr, _}), do: throw({:awk_error, "can't use an array as a string"})

  defp out_str(n) when is_float(n), do: num_str(n, "OFMT")
  defp out_str(v), do: to_str(v)

  defp num_str(n, fmt) do
    if n == trunc(n), do: Integer.to_string(trunc(n)), else: IO.iodata_to_binary(sprintf(to_str(get_var(fmt)), [n]))
  end

  defp truthy?(n) when is_float(n), do: n != 0
  defp truthy?({:sn, _, n}), do: n != 0
  defp truthy?(:uninit), do: false
  defp truthy?(s) when is_binary(s), do: s != ""

  defp numeric?(v), do: is_float(v) or v == :uninit or match?({:sn, _, _}, v)

  defp compare(a, b) do
    if numeric?(a) and numeric?(b) do
      {x, y} = {to_num(a), to_num(b)}
      cond do
        x < y -> :lt
        x > y -> :gt
        true -> :eq
      end
    else
      {x, y} = {to_str(a), to_str(b)}
      cond do
        x < y -> :lt
        x > y -> :gt
        true -> :eq
      end
    end
  end

  defp chars(s) do
    case :unicode.characters_to_list(s) do
      l when is_list(l) -> Enum.map(l, &<<&1::utf8>>)
      _ -> for <<b <- s>>, do: <<b>>
    end
  end

  defp clen(s) do
    if String.valid?(s), do: length(String.to_charlist(s)), else: byte_size(s)
  end

  # -- regular expressions ------------------------------------------------------------------

  defp regex_of({:re, src}), do: src
  defp regex_of({:group, e}), do: regex_of(e)
  defp regex_of(e), do: to_str(eval(e))

  defp matches?(s, src), do: Regex.match?(compile(src, s), s)

  # A regex for `src` (an ERE), compiled once; Unicode-aware unless the
  # subject isn't valid UTF-8.
  defp compile(src, subject) do
    uni = String.valid?(subject)
    key = {:awk_re, src, uni}

    case Process.get(key) do
      nil ->
        pcre = src |> String.replace("\\<", "\\b") |> String.replace("\\>", "\\b") |> String.replace("\\y", "\\b")
        opts = [:dotall, :dollar_endonly] ++ if(uni, do: [:unicode], else: [])

        case Regex.compile(pcre, opts) do
          {:ok, re} ->
            Process.put(key, re)
            re
          {:error, {why, _}} -> throw({:awk_error, "bad regular expression /#{src}/: #{why}"})
        end

      re ->
        re
    end
  end

  # -- builtins -----------------------------------------------------------------------------

  defp builtin("length", []), do: clen(to_str(get_field(0))) / 1

  defp builtin("length", [{:var, v}]) do
    case get_var(v) do
      {:arr, id} -> map_size(Process.get({:awk_a, id})) / 1
      val -> clen(to_str(val)) / 1
    end
  end

  defp builtin("length", [e]), do: clen(to_str(eval(e))) / 1

  defp builtin("substr", [s, m | n]) do
    s = to_str(eval(s))
    cs = chars(s)
    len = length(cs)
    m = to_num(eval(m))
    start = round_half_even(m)

    stop =
      case n do
        [] -> len + 1
        [n] -> start + round_half_even(to_num(eval(n)))
      end

    {start, stop} = {max(start, 1), min(stop, len + 1)}
    if stop <= start, do: "", else: cs |> Enum.slice((start - 1)..(stop - 2)//1) |> Enum.join()
  end

  defp builtin("index", [s, t]) do
    s = to_str(eval(s))
    t = to_str(eval(t))

    case t != "" && :binary.match(s, t) do
      {pos, _} -> (clen(binary_part(s, 0, pos)) + 1) / 1
      _ -> 0.0
    end
  end

  defp builtin("split", [s, {:var, a} | sep]) do
    s = to_str(eval(s))

    parts =
      case sep do
        [] -> field_split(s, to_str(get_var("FS")))
        [{:re, src}] -> if s == "", do: [], else: Regex.split(compile(src, s), s)
        [e] -> field_split(s, to_str(eval(e)), false)
      end

    {:arr, id} = array_ref(a)
    Process.put({:awk_a, id}, parts |> Enum.with_index(1) |> Map.new(fn {p, i} -> {Integer.to_string(i), strnum(p)} end))
    length(parts) / 1
  end

  defp builtin(f, [re, repl | target]) when f in ["sub", "gsub"] do
    lv =
      case target do
        [] -> {:field, {:num, 0.0}}
        [t] -> t
      end

    src = regex_of(re)
    repl = to_str(eval(repl))
    s = to_str(eval(lv))
    {out, n} = substitute(s, compile(src, s), repl, f == "gsub")
    if n > 0, do: assign(lv, out)
    n / 1
  end

  defp builtin("match", [s, re]) do
    s = to_str(eval(s))

    {start, len} =
      case Regex.run(compile(regex_of(re), s), s, return: :index) do
        [{pos, l} | _] -> {clen(binary_part(s, 0, pos)) + 1, clen(binary_part(s, pos, l))}
        nil -> {0, -1}
      end

    set_var("RSTART", start / 1)
    set_var("RLENGTH", len / 1)
    start / 1
  end

  defp builtin("sprintf", [f | args]), do: IO.iodata_to_binary(sprintf(to_str(eval(f)), Enum.map(args, &eval/1)))
  defp builtin("tolower", [s]), do: String.downcase(to_str(eval(s)))
  defp builtin("toupper", [s]), do: String.upcase(to_str(eval(s)))
  defp builtin("int", [x]), do: trunc(to_num(eval(x))) / 1
  defp builtin("sqrt", [x]), do: math(:sqrt, [to_num(eval(x))])
  defp builtin("exp", [x]), do: math(:exp, [to_num(eval(x))])
  defp builtin("log", [x]), do: math(:log, [to_num(eval(x))])
  defp builtin("sin", [x]), do: :math.sin(to_num(eval(x)))
  defp builtin("cos", [x]), do: :math.cos(to_num(eval(x)))
  defp builtin("atan2", [y, x]), do: :math.atan2(to_num(eval(y)), to_num(eval(x)))
  defp builtin("rand", []), do: :rand.uniform()

  defp builtin("srand", args) do
    seed = case args do
      [] -> System.os_time(:second) / 1
      [x] -> to_num(eval(x))
    end

    prev = Process.get(:awk_seed)
    Process.put(:awk_seed, seed)
    :rand.seed(:exsss, {trunc(seed), 0, 0})
    prev
  end

  defp builtin("system", [cmd]) do
    flush()
    flush_streams()
    ctx = Process.get(:awk_ctx)
    Lepton.Shell.run_string(to_str(eval(cmd)), shell_opts(ctx, ctx.stdout)) / 1
  end

  defp builtin("close", [name]), do: close_stream(to_str(eval(name))) / 1

  defp builtin("fflush", _) do
    flush()
    flush_streams()
    0.0
  end

  defp builtin(f, args), do: throw({:awk_error, "#{f}: wrong number of arguments (#{length(args)})"})

  defp math(f, args) do
    apply(:math, f, args)
  rescue
    ArithmeticError -> throw({:awk_error, "#{f}(#{Enum.map_join(args, ", ", &to_str/1)}): out of range"})
  end

  defp round_half_even(x) do
    t = trunc(x)
    d = x - t

    cond do
      d > 0.5 -> t + 1
      d < -0.5 -> t - 1
      d == 0.5 -> if rem(t, 2) == 0, do: t, else: t + 1
      d == -0.5 -> if rem(t, 2) == 0, do: t, else: t - 1
      true -> t
    end
  end

  # sub/gsub: & is the match, \& a literal &, \\ a backslash.
  defp substitute(s, re, repl, global), do: substitute(s, re, repl, global, 0, -1, [], 0)

  defp substitute(s, re, repl, global, pos, last_end, acc, n) do
    if pos > byte_size(s) or (not global and n > 0) do
      {IO.iodata_to_binary(Enum.reverse([binary_part(s, min(pos, byte_size(s)), byte_size(s) - min(pos, byte_size(s))) | acc])), n}
    else
      case Regex.run(re, s, offset: pos, return: :index) do
        nil ->
          {IO.iodata_to_binary(Enum.reverse([binary_part(s, pos, byte_size(s) - pos) | acc])), n}

        [{ms, 0} | _] when ms == last_end ->
          # (no empty match right after a match: step over a character)
          step(s, re, repl, global, ms, last_end, [binary_part(s, pos, ms - pos) | acc], n)

        [{ms, len} | _] ->
          matched = binary_part(s, ms, len)
          acc = [replacement(repl, matched), binary_part(s, pos, ms - pos) | acc]

          if len == 0 do
            step(s, re, repl, global, ms, ms, acc, n + 1)
          else
            substitute(s, re, repl, global, ms + len, ms + len, acc, n + 1)
          end
      end
    end
  end

  defp step(s, re, repl, global, at, last_end, acc, n) do
    if at >= byte_size(s) do
      {IO.iodata_to_binary(Enum.reverse(acc)), n}
    else
      size = char_size(s, at)
      substitute(s, re, repl, global, at + size, last_end, [binary_part(s, at, size) | acc], n)
    end
  end

  defp char_size(s, at) do
    case binary_part(s, at, byte_size(s) - at) do
      <<c::utf8, _::binary>> -> byte_size(<<c::utf8>>)
      _ -> 1
    end
  end

  defp replacement(repl, matched), do: replacement(repl, matched, [])
  defp replacement(<<>>, _, acc), do: Enum.reverse(acc)
  defp replacement(<<"\\\\", r::binary>>, m, acc), do: replacement(r, m, ["\\" | acc])
  defp replacement(<<"\\&", r::binary>>, m, acc), do: replacement(r, m, ["&" | acc])
  defp replacement(<<"&", r::binary>>, m, acc), do: replacement(r, m, [m | acc])
  defp replacement(<<c, r::binary>>, m, acc), do: replacement(r, m, [c | acc])

  # -- printf -------------------------------------------------------------------------------

  @doc "awk's (C's) printf formatting of `vals`, as iodata."
  def sprintf(fmt, vals), do: fmt_loop(fmt, vals, [])

  defp fmt_loop(<<>>, _, acc), do: Enum.reverse(acc)
  defp fmt_loop(<<"%%", r::binary>>, vals, acc), do: fmt_loop(r, vals, ["%" | acc])

  defp fmt_loop(<<"%", r::binary>> = s, vals, acc) do
    case Regex.run(~r/^([-+ #0]*)(\*|\d+)?(\.(\*|\d*))?([hlLqjzt]*)([diouxXeEfFgGcs])/, r) do
      [m, flags, width, dot, prec, _, conv] ->
        width = if width == "", do: nil, else: width
        prec = if dot == "", do: nil, else: prec
        {width, vals} = star(width, vals)
        {prec, vals} = star(prec, vals)
        {flags, width} = if width && width < 0, do: {flags <> "-", -width}, else: {flags, width}
        {val, vals} = case vals do
          [v | rest] -> {v, rest}
          [] -> {:uninit, []}
        end

        rest = binary_part(r, byte_size(m), byte_size(r) - byte_size(m))
        fmt_loop(rest, vals, [conv(conv, flags, width, prec, val) | acc])

      nil ->
        fmt_loop(binary_part(s, 1, byte_size(s) - 1), vals, ["%" | acc])
    end
  end

  defp fmt_loop(s, vals, acc) do
    case :binary.match(s, "%") do
      {p, _} -> fmt_loop(binary_part(s, p, byte_size(s) - p), vals, [binary_part(s, 0, p) | acc])
      :nomatch -> Enum.reverse([s | acc])
    end
  end

  defp star(nil, vals), do: {nil, vals}
  defp star("", vals), do: {0, vals}
  defp star("*", [v | rest]), do: {trunc(to_num(v)), rest}
  defp star("*", []), do: {0, []}
  defp star(n, vals), do: {String.to_integer(n), vals}

  defp conv("c", flags, width, _, val) do
    s =
      case val do
        n when is_float(n) -> (if n >= 0 and n < 0x110000, do: <<trunc(n)::utf8>>, else: "")
        v -> v |> to_str() |> chars() |> List.first("")
      end

    pad(s, flags, width)
  end

  defp conv("s", flags, width, prec, val) do
    s = to_str(val)
    s = if prec != nil and prec < clen(s), do: s |> chars() |> Enum.take(prec) |> Enum.join(), else: s
    pad(s, flags, width)
  end

  defp conv(c, flags, width, prec, val) when c in ["d", "i"] do
    n = trunc(to_num(val))
    digits = Integer.to_string(abs(n))
    digits = int_prec(digits, prec)
    num_pad(sign(n < 0, flags), digits, flags, width, prec)
  end

  defp conv(c, flags, width, prec, val) when c in ["o", "u", "x", "X"] do
    n = trunc(to_num(val))
    n = if n < 0, do: n + 0x10000000000000000, else: n

    digits =
      case c do
        "o" -> Integer.to_string(n, 8)
        "u" -> Integer.to_string(n)
        "x" -> String.downcase(Integer.to_string(n, 16))
        "X" -> Integer.to_string(n, 16)
      end

    digits = int_prec(digits, prec)

    prefix =
      cond do
        not String.contains?(flags, "#") or n == 0 -> ""
        c == "x" -> "0x"
        c == "X" -> "0X"
        c == "o" and not String.starts_with?(digits, "0") -> "0"
        true -> ""
      end

    num_pad(prefix, digits, flags, width, prec)
  end

  defp conv(c, flags, width, prec, val) when c in ["e", "E", "f", "F", "g", "G"] do
    x = to_num(val)
    p = prec || 6
    body = float_body(String.downcase(c), abs(x), p, String.contains?(flags, "#"))
    body = if c in ["E", "G"], do: String.upcase(body), else: body
    num_pad(sign(x < 0 or (x == 0 and is_negative_zero(x)), flags), body, flags, width, nil)
  end

  defp is_negative_zero(x), do: <<x::float>> == <<-0.0::float>>

  defp float_body("f", x, p, alt) do
    s = :erlang.float_to_binary(x, decimals: p)
    if alt and p == 0, do: s <> ".", else: s
  end

  defp float_body("e", x, p, alt) do
    s = :erlang.float_to_binary(x, [{:scientific, p}])
    # (C's exponent has at least two digits; Erlang's too, but check)
    s = if p == 0, do: String.replace(s, ".", "", global: false) |> then(&(if alt, do: String.replace(&1, "e", ".e"), else: &1)), else: s
    s
  end

  defp float_body("g", x, p, alt) do
    p = if p == 0, do: 1, else: p

    exp =
      if x == 0 do
        0
      else
        e = :erlang.float_to_binary(x, [{:scientific, p - 1}])
        [_, ex] = String.split(e, "e")
        String.to_integer(ex)
      end

    s = if exp < -4 or exp >= p, do: float_body("e", x, p - 1, alt), else: float_body("f", x, p - 1 - exp, alt)

    if alt do
      s
    else
      case String.split(s, "e") do
        [m, e] -> strip_zeros(m) <> "e" <> e
        [m] -> strip_zeros(m)
      end
    end
  end

  defp strip_zeros(m), do: if(String.contains?(m, "."), do: m |> String.trim_trailing("0") |> String.trim_trailing("."), else: m)

  defp int_prec(digits, nil), do: digits
  defp int_prec("0", 0), do: ""
  defp int_prec(digits, p), do: String.pad_leading(digits, p, "0")

  defp sign(true, _), do: "-"

  defp sign(false, flags) do
    cond do
      String.contains?(flags, "+") -> "+"
      String.contains?(flags, " ") -> " "
      true -> ""
    end
  end

  defp num_pad(prefix, digits, flags, width, prec) do
    len = byte_size(prefix) + byte_size(digits)

    cond do
      width == nil or len >= width -> prefix <> digits
      String.contains?(flags, "-") -> prefix <> digits <> String.duplicate(" ", width - len)
      String.contains?(flags, "0") and prec == nil -> prefix <> String.duplicate("0", width - len) <> digits
      true -> String.duplicate(" ", width - len) <> prefix <> digits
    end
  end

  defp pad(s, _, nil), do: s

  defp pad(s, flags, width) do
    n = width - clen(s)

    cond do
      n <= 0 -> s
      String.contains?(flags, "-") -> s <> String.duplicate(" ", n)
      true -> String.duplicate(" ", n) <> s
    end
  end

  # -- input --------------------------------------------------------------------------------

  defp new_reader(dev, close), do: %{dev: dev, buf: "", eof: dev == nil, close: close}

  # The next record from a reader: {:ok, rec, reader} or {:eof, reader}.
  defp read_record(r) do
    case to_str(get_var("RS")) do
      "\n" -> read_line(r)
      rs -> read_sep(slurp(r), rs)
    end
  end

  defp read_line(r) do
    case :binary.split(r.buf, "\n") do
      [rec, rest] ->
        {:ok, rec, %{r | buf: rest}}

      [_] when r.eof ->
        if r.buf == "", do: {:eof, r}, else: {:ok, r.buf, %{r | buf: ""}}

      [_] ->
        case Lepton.IO.read_line(r.dev) do
          :eof -> read_line(%{r | eof: true})
          data -> read_line(%{r | buf: r.buf <> data})
        end
    end
  end

  defp slurp(%{eof: true} = r), do: r

  defp slurp(r) do
    case Lepton.IO.read_chars(r.dev, 65_536) do
      :eof -> %{r | eof: true}
      data -> slurp(%{r | buf: r.buf <> data})
    end
  end

  defp read_sep(%{buf: ""} = r, _), do: {:eof, r}

  defp read_sep(r, "") do
    buf = String.trim_leading(r.buf, "\n")

    cond do
      buf == "" ->
        {:eof, %{r | buf: ""}}

      true ->
        case Regex.run(~r/\n\n+/, buf, return: :index) do
          [{p, l}] -> {:ok, binary_part(buf, 0, p), %{r | buf: binary_part(buf, p + l, byte_size(buf) - p - l)}}
          nil -> {:ok, String.trim_trailing(buf, "\n"), %{r | buf: ""}}
        end
    end
  end

  defp read_sep(r, <<_>> = rs) do
    case :binary.split(r.buf, rs) do
      [rec, rest] -> {:ok, rec, %{r | buf: rest}}
      [rec] -> {:ok, rec, %{r | buf: ""}}
    end
  end

  defp read_sep(r, rs) do
    case Regex.run(compile(rs, r.buf), r.buf, return: :index) do
      [{p, l} | _] when l > 0 -> {:ok, binary_part(r.buf, 0, p), %{r | buf: binary_part(r.buf, p + l, byte_size(r.buf) - p - l)}}
      _ -> {:ok, r.buf, %{r | buf: ""}}
    end
  end

  # The main input: the files named in ARGV (assignments done on the
  # way), else standard input. {:ok, rec} or :eof.
  defp next_main do
    m = Process.get(:awk_main)

    cond do
      m.done ->
        :eof

      m.reader ->
        case read_record(m.reader) do
          {:ok, rec, r} ->
            Process.put(:awk_main, %{m | reader: r})
            set_var("NR", to_num(get_var("NR")) + 1)
            set_var("FNR", to_num(get_var("FNR")) + 1)
            {:ok, rec}

          {:eof, r} ->
            r.close.()
            Process.put(:awk_main, %{m | reader: nil})
            next_main()
        end

      true ->
        open_next(m)
        next_main()
    end
  end

  defp open_next(m) do
    argc = trunc(to_num(get_var("ARGC")))
    ctx = Process.get(:awk_ctx)

    if m.argi >= argc do
      if m.used do
        Process.put(:awk_main, %{m | done: true})
      else
        Process.put(:awk_main, %{m | used: true, reader: new_reader(ctx.stdin, fn -> :ok end)})
        set_var("FNR", 0.0)
      end
    else
      arg = to_str(Map.get(array("ARGV"), Integer.to_string(m.argi), ""))
      m = %{m | argi: m.argi + 1}

      cond do
        arg == "" ->
          Process.put(:awk_main, m)

        kv = assignment(arg) ->
          {k, v} = kv
          set_var(k, strnum(v))
          Process.put(:awk_main, m)

        true ->
          case Lepton.Commands.Core.open_input(ctx, arg) do
            {:ok, dev, close} ->
              Process.put(:awk_main, %{m | used: true, reader: new_reader(dev, close)})
              set_var("FILENAME", arg)
              set_var("FNR", 0.0)

            {:error, msg} ->
              flush()
              Lepton.IO.err(ctx, "awk: can't open #{msg}")
              Process.put(:awk_status, 2)
              Process.put(:awk_main, %{m | used: true})
          end
      end
    end
  end

  defp skip_file do
    m = Process.get(:awk_main)
    if m.reader, do: m.reader.close.()
    Process.put(:awk_main, %{m | reader: nil})
  end

  defp getline(lv, :main) do
    case next_main() do
      {:ok, rec} -> getline_set(lv, rec)
      :eof -> 0.0
    end
  end

  defp getline(lv, {:file, f}) do
    name = to_str(eval(f))

    with {:ok, r} <- input_stream(name, :file) do
      case read_record(r) do
        {:ok, rec, r} ->
          put_stream(name, {:in, r})
          getline_set(lv, rec, false)

        {:eof, r} ->
          put_stream(name, {:in, r})
          0.0
      end
    else
      _ -> -1.0
    end
  end

  defp getline(lv, {:cmd, c}) do
    cmd = to_str(eval(c))
    {:ok, r} = input_stream(cmd, :cmd)

    case read_record(r) do
      {:ok, rec, r} ->
        put_stream(cmd, {:in, r})
        set_var("NR", to_num(get_var("NR")) + 1)
        getline_set(lv, rec, false)

      {:eof, r} ->
        put_stream(cmd, {:in, r})
        0.0
    end
  end

  defp getline_set(lv, rec, counts \\ true) do
    if counts do
      set_var("NR", to_num(get_var("NR")) + 1)
      set_var("FNR", to_num(get_var("FNR")) + 1)
    end

    if lv, do: assign(lv, strnum(rec)), else: set_record(rec)
    1.0
  end

  defp input_stream(name, kind) do
    case Map.get(Process.get(:awk_streams), name) do
      {:in, r} ->
        {:ok, r}

      nil when kind == :file ->
        ctx = Process.get(:awk_ctx)

        dev =
          case name do
            n when n in ["-", "/dev/stdin"] -> {:ok, ctx.stdin, fn -> :ok end}
            _ -> Lepton.Commands.Core.open_input(ctx, name)
          end

        case dev do
          {:ok, d, close} -> {:ok, new_reader(d, close)}
          {:error, _} -> :error
        end

      nil ->
        flush()
        flush_streams()
        ctx = Process.get(:awk_ctx)
        {out, status} = Lepton.Shell.run_capture(name, shell_opts(ctx, nil))
        Process.put({:awk_cmd_status, name}, status)
        {:ok, %{new_reader(nil, fn -> :ok end) | buf: out}}

      _ ->
        throw({:awk_error, "#{name} is open for output, not input"})
    end
  end

  defp put_stream(name, s), do: Process.put(:awk_streams, Map.put(Process.get(:awk_streams), name, s))

  defp shell_opts(ctx, stdout) do
    [cwd: ctx.cwd, env: ctx.env, stdin: ctx.stdin, stdout: stdout, stderr: ctx.stderr, user: ctx.user, tty: ctx.tty]
  end

  # -- output -------------------------------------------------------------------------------

  defp print_to(nil, data), do: out(:stdout, data)
  defp print_to({kind, e}, data), do: out(output_stream(to_str(eval(e)), kind), data)

  defp out(:stdout, data) do
    if Process.get(:awk_tty) do
      Lepton.IO.write(Process.get(:awk_ctx), data)
    else
      {buf, size} = Process.get(:awk_out)
      size = size + IO.iodata_length(data)
      Process.put(:awk_out, {[buf | data], size})
      if size > 65_536, do: flush()
    end

    :normal
  end

  defp out({:dev, dev}, data) do
    flush()
    Lepton.IO.write(dev, data)
    :normal
  end

  defp flush do
    case Process.get(:awk_out) do
      {_, 0} -> :ok
      {buf, _} ->
        Process.put(:awk_out, {[], 0})
        Lepton.IO.write(Process.get(:awk_ctx), buf)
    end
  end

  defp flush_streams, do: :ok

  defp output_stream(name, kind) do
    ctx = Process.get(:awk_ctx)

    case {name, Map.get(Process.get(:awk_streams), name)} do
      {n, _} when n in ["/dev/stdout", "-"] -> :stdout
      {"/dev/stderr", _} -> {:dev, ctx.stderr}
      {_, {:out, dev, _}} -> {:dev, dev}
      {_, {:pipe, pipe, _}} -> {:dev, pipe}
      {_, {:in, _}} -> throw({:awk_error, "#{name} is open for input, not output"})
      {_, nil} when kind == :pipe -> open_pipe(name, ctx)
      {_, nil} -> open_file(name, kind, ctx)
    end
  end

  defp open_file(name, kind, ctx) do
    path = Ctx.path(ctx, name)
    mode = if kind == :append, do: :append, else: :write

    case with(:ok <- Lepton.Users.check_write(ctx, path), do: File.open(path, [mode, :binary])) do
      {:ok, dev} ->
        put_stream(name, {:out, dev, nil})
        {:dev, dev}

      {:error, r} ->
        throw({:awk_error, "can't write to #{name}: #{:file.format_error(r)}"})
    end
  end

  defp open_pipe(cmd, ctx) do
    flush()
    {:ok, pipe} = Lepton.Pipe.open()
    me = self()
    ref = make_ref()

    pid =
      spawn(fn ->
        Lepton.Pipe.set_reader(pipe, self())
        status = Lepton.Shell.run_string(cmd, Keyword.put(shell_opts(ctx, ctx.stdout), :stdin, pipe))
        send(me, {ref, status})
      end)

    put_stream(cmd, {:pipe, pipe, {pid, ref}})
    {:dev, pipe}
  end

  defp close_stream(name) do
    streams = Process.get(:awk_streams)

    case Map.get(streams, name) do
      nil ->
        -1

      s ->
        Process.put(:awk_streams, Map.delete(streams, name))
        close(name, s)
    end
  end

  defp close(_, {:out, dev, _}), do: (File.close(dev) && 0) || 0

  defp close(_, {:pipe, pipe, {pid, ref}}) do
    Lepton.Pipe.close_write(pipe)
    mon = Process.monitor(pid)

    receive do
      {^ref, status} ->
        Process.demonitor(mon, [:flush])
        status

      {:DOWN, ^mon, _, _, _} ->
        receive do
          {^ref, status} -> status
        after
          0 -> -1
        end
    end
  end

  defp close(name, {:in, r}) do
    r.close.()
    Process.delete({:awk_cmd_status, name}) || 0
  end

  defp close_all do
    for name <- Map.keys(Process.get(:awk_streams) || %{}), do: close_stream(name)
  end
end
