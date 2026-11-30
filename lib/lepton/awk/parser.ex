defmodule Lepton.Awk.Parser do
  @moduledoc """
  The awk language (POSIX, with a few gawk extras): a lexer and a
  recursive-descent parser giving the program as a tree for
  `Lepton.Awk` to run.

  Program: `%{begin: [stmt], end: [stmt], rules: [{pattern, action}],
  funcs: %{name => {params, body}}}`; a pattern is nil, `{:expr, e}` or
  `{:range, e1, e2, n}`, an action a statement or nil (print `$0`).
  """

  @keywords %{
    "BEGIN" => :begin, "END" => :end, "function" => :function, "func" => :function,
    "if" => :if, "else" => :else, "while" => :while, "for" => :for, "do" => :do,
    "break" => :break, "continue" => :continue, "next" => :next, "nextfile" => :nextfile,
    "exit" => :exit, "return" => :return, "delete" => :delete, "in" => :in,
    "getline" => :getline, "print" => :print, "printf" => :printf
  }

  @builtins ~w(length substr index split sub gsub match sprintf tolower toupper int sqrt exp log sin cos atan2 rand srand system close fflush)

  @doc "The builtin functions' names."
  def builtins, do: @builtins

  # Longest first.
  @ops ["+=", "-=", "*=", "/=", "%=", "^=", "**=", "==", "<=", ">=", "!=", "!~", "&&", "||", "++", "--", ">>", "**", "{", "}", "(", ")", "[", "]", ";", ",", "+", "-", "*", "/", "%", "^", "!", ">", "<", "|", "?", ":", "~", "$", "="]

  @doc "Parse `src`: `{:ok, program}` or `{:error, message}`."
  def parse(src) do
    toks = lex(src)
    {prog, _} = program(toks, %{begin: [], end: [], rules: [], funcs: %{}})
    {:ok, %{prog | rules: Enum.reverse(prog.rules), begin: Enum.reverse(prog.begin), end: Enum.reverse(prog.end)}}
  catch
    {:awk_syntax, msg} -> {:error, msg}
  end

  defp fail(msg), do: throw({:awk_syntax, msg})

  defp fail_at([{t, v, line} | _]) do
    near =
      case t do
        :eof -> "end of program"
        :nl -> "end of line"
        :str -> inspect(v)
        :ere -> "/#{v}/"
        :num -> fmt_num(v)
        _ when is_binary(v) -> v
        _ -> to_string(t)
      end

    fail("syntax error at line #{line}, near #{near}")
  end

  defp fmt_num(f) when f == trunc(f), do: Integer.to_string(trunc(f))
  defp fmt_num(f), do: Float.to_string(f)

  # -- lexer ----------------------------------------------------------------------------------

  @doc false
  def lex(src), do: lex(src, 1, nil, [])

  defp lex(<<>>, line, _, acc), do: Enum.reverse([{:eof, nil, line} | acc])
  defp lex(<<"\\\r\n", r::binary>>, line, prev, acc), do: lex(r, line + 1, prev, acc)
  defp lex(<<"\\\n", r::binary>>, line, prev, acc), do: lex(r, line + 1, prev, acc)
  defp lex(<<c, r::binary>>, line, prev, acc) when c in [?\s, ?\t, ?\r], do: lex(r, line, prev, acc)
  defp lex(<<"\n", r::binary>>, line, _, acc), do: lex(r, line + 1, :nl, [{:nl, nil, line} | acc])

  defp lex(<<"#", r::binary>>, line, prev, acc) do
    case :binary.split(r, "\n") do
      [_, rest] -> lex("\n" <> rest, line, prev, acc)
      [_] -> lex(<<>>, line, prev, acc)
    end
  end

  defp lex(<<"\"", r::binary>>, line, _, acc) do
    {s, rest, line2} = string(r, line, [])
    lex(rest, line2, :str, [{:str, s, line} | acc])
  end

  defp lex(<<"/", r::binary>>, line, prev, acc) when prev not in [:num, :str, :ere, :name, :func_name, :builtin, :")", :"]", :"$", :incr, :decr] do
    {re, rest} = regex(r, line, false, [])
    lex(rest, line, :ere, [{:ere, re, line} | acc])
  end

  defp lex(<<c, _::binary>> = s, line, _, acc) when c in ?0..?9 or (c == ?. and byte_size(s) > 1 and binary_part(s, 1, 1) >= "0" and binary_part(s, 1, 1) <= "9") do
    [m] = Regex.run(~r/^(?:0[xX][0-9a-fA-F]+|(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?)/, s)
    rest = binary_part(s, byte_size(m), byte_size(s) - byte_size(m))

    n =
      case m do
        <<"0", x, hex::binary>> when x in [?x, ?X] -> String.to_integer(hex, 16) / 1
        _ -> Lepton.Awk.str_to_num(m)
      end

    lex(rest, line, :num, [{:num, n, line} | acc])
  end

  defp lex(<<c, _::binary>> = s, line, _, acc) when c in ?a..?z or c in ?A..?Z or c == ?_ do
    [w] = Regex.run(~r/^[A-Za-z_][A-Za-z0-9_]*/, s)
    rest = binary_part(s, byte_size(w), byte_size(s) - byte_size(w))

    tok =
      cond do
        kw = @keywords[w] -> {kw, w, line}
        w in @builtins -> {:builtin, w, line}
        String.starts_with?(rest, "(") -> {:func_name, w, line}
        true -> {:name, w, line}
      end

    lex(rest, line, elem(tok, 0), [tok | acc])
  end

  defp lex(s, line, _, acc) do
    case Enum.find(@ops, &String.starts_with?(s, &1)) do
      nil ->
        fail("syntax error at line #{line}: unexpected character #{inspect(String.first(s))}")

      op ->
        rest = binary_part(s, byte_size(op), byte_size(s) - byte_size(op))

        type =
          case op do
            "++" -> :incr
            "--" -> :decr
            "**" -> :^
            "**=" -> :"^="
            _ -> String.to_atom(op)
          end

        lex(rest, line, type, [{type, op, line} | acc])
    end
  end

  defp string(<<"\"", r::binary>>, line, acc), do: {IO.iodata_to_binary(Enum.reverse(acc)), r, line}
  defp string(<<"\\\n", r::binary>>, line, acc), do: string(r, line + 1, acc)

  defp string(<<"\\", r::binary>>, line, acc) do
    {ch, rest} = escape(r)
    string(rest, line, [ch | acc])
  end

  defp string(<<"\n", _::binary>>, line, _), do: fail("newline in string at line #{line}")
  defp string(<<>>, line, _), do: fail("unterminated string at line #{line}")
  defp string(<<c, r::binary>>, line, acc), do: string(r, line, [c | acc])

  @doc "One escape sequence (after its backslash): `{chars, rest}`."
  def escape(<<"n", r::binary>>), do: {"\n", r}
  def escape(<<"t", r::binary>>), do: {"\t", r}
  def escape(<<"r", r::binary>>), do: {"\r", r}
  def escape(<<"\\", r::binary>>), do: {"\\", r}
  def escape(<<"\"", r::binary>>), do: {"\"", r}
  def escape(<<"/", r::binary>>), do: {"/", r}
  def escape(<<"a", r::binary>>), do: {"\a", r}
  def escape(<<"b", r::binary>>), do: {"\b", r}
  def escape(<<"f", r::binary>>), do: {"\f", r}
  def escape(<<"v", r::binary>>), do: {"\v", r}

  def escape(<<c, _::binary>> = s) when c in ?0..?7 do
    [o] = Regex.run(~r/^[0-7]{1,3}/, s)
    {<<rem(String.to_integer(o, 8), 256)>>, binary_part(s, byte_size(o), byte_size(s) - byte_size(o))}
  end

  # (anything else keeps its backslash: "\." is a regex's literal dot)
  def escape(<<c::utf8, r::binary>>), do: {<<?\\, c::utf8>>, r}
  def escape(<<>>), do: {"\\", <<>>}

  @doc "A string's escape sequences, processed (`-v` values, `-F`)."
  def unescape(s), do: unescape(s, [])
  defp unescape(<<>>, acc), do: IO.iodata_to_binary(Enum.reverse(acc))

  defp unescape(<<"\\", r::binary>>, acc) do
    {ch, rest} = escape(r)
    unescape(rest, [ch | acc])
  end

  defp unescape(<<c, r::binary>>, acc), do: unescape(r, [c | acc])

  defp regex(<<"/", r::binary>>, _, false, acc), do: {IO.iodata_to_binary(Enum.reverse(acc)), r}
  defp regex(<<"\\/", r::binary>>, line, br, acc), do: regex(r, line, br, ["/" | acc])
  defp regex(<<"\\", c, r::binary>>, line, br, acc), do: regex(r, line, br, [<<?\\, c>> | acc])
  defp regex(<<"[:", r::binary>>, line, true, acc), do: regex(r, line, true, ["[:" | acc])
  defp regex(<<"[^]", r::binary>>, line, false, acc), do: regex(r, line, true, ["[^]" | acc])
  defp regex(<<"[]", r::binary>>, line, false, acc), do: regex(r, line, true, ["[]" | acc])
  defp regex(<<"[", r::binary>>, line, false, acc), do: regex(r, line, true, ["[" | acc])
  defp regex(<<":]", r::binary>>, line, true, acc), do: regex(r, line, true, [":]" | acc])
  defp regex(<<"]", r::binary>>, line, true, acc), do: regex(r, line, false, ["]" | acc])
  defp regex(<<"\n", _::binary>>, line, _, _), do: fail("newline in regex at line #{line}")
  defp regex(<<>>, line, _, _), do: fail("unterminated regex at line #{line}")
  defp regex(<<c, r::binary>>, line, br, acc), do: regex(r, line, br, [c | acc])

  # -- program ----------------------------------------------------------------------------------

  defp skip_terms([{t, _, _} | r]) when t in [:nl, :";"], do: skip_terms(r)
  defp skip_terms(ts), do: ts

  defp skip_nl([{:nl, _, _} | r]), do: skip_nl(r)
  defp skip_nl(ts), do: ts

  defp expect([{t, _, _} | r], t), do: r
  defp expect(ts, _), do: fail_at(ts)

  defp program(ts, prog) do
    case skip_terms(ts) do
      [{:eof, _, _} | _] = ts -> {prog, ts}
      ts -> {prog, ts} = item(ts, prog); program(ts, prog)
    end
  end

  defp item([{:function, _, _} | r], prog) do
    {name, r} =
      case r do
        [{t, n, _} | r] when t in [:name, :func_name] -> {n, r}
        _ -> fail_at(r)
      end

    if name in @builtins or Map.has_key?(prog.funcs, name), do: fail("function #{name} defined twice (or a builtin's name)")
    r = expect(r, :"(")
    {params, r} = params(r, [])
    {body, r} = block(skip_nl(r))
    {%{prog | funcs: Map.put(prog.funcs, name, {params, body})}, r}
  end

  defp item([{:begin, _, _} | r], prog) do
    {b, r} = block(skip_nl(r))
    {%{prog | begin: [b | prog.begin]}, r}
  end

  defp item([{:end, _, _} | r], prog) do
    {b, r} = block(skip_nl(r))
    {%{prog | end: [b | prog.end]}, r}
  end

  defp item([{:"{", _, _} | _] = ts, prog) do
    {b, r} = block(ts)
    {%{prog | rules: [{nil, b} | prog.rules]}, r}
  end

  defp item(ts, prog) do
    {e, r} = expr(ts, false)

    {pat, r} =
      case r do
        [{:",", _, _} | r] ->
          {e2, r} = expr(skip_nl(r), false)
          {{:range, e, e2, length(prog.rules)}, r}

        _ ->
          {{:expr, e}, r}
      end

    case r do
      [{:"{", _, _} | _] ->
        {b, r} = block(r)
        {%{prog | rules: [{pat, b} | prog.rules]}, r}

      [{t, _, _} | _] when t in [:nl, :";", :eof] ->
        {%{prog | rules: [{pat, nil} | prog.rules]}, r}

      _ ->
        fail_at(r)
    end
  end

  defp params([{:")", _, _} | r], acc), do: {Enum.reverse(acc), r}

  defp params(ts, acc) do
    case skip_nl(ts) do
      [{:name, p, _}, {:",", _, _} | r] -> params(skip_nl(r), [p | acc])
      [{:name, p, _}, {:")", _, _} | r] -> {Enum.reverse([p | acc]), r}
      ts -> fail_at(ts)
    end
  end

  defp block([{:"{", _, _} | r]), do: stmts(r, [])
  defp block(ts), do: fail_at(ts)

  defp stmts(ts, acc) do
    case skip_terms(ts) do
      [{:"}", _, _} | r] -> {{:block, Enum.reverse(acc)}, r}
      [{:eof, _, _} | _] = ts -> fail_at(ts)
      ts -> {s, r} = stmt(ts); stmts(r, [s | acc])
    end
  end

  # -- statements ---------------------------------------------------------------------------

  defp stmt([{:";", _, _} | r]), do: {:nop, r}
  defp stmt([{:"{", _, _} | _] = ts), do: block(ts)

  defp stmt([{:if, _, _} | r]) do
    {c, r} = paren_expr(r)
    {then, r} = stmt(skip_nl(r))

    case skip_terms(r) do
      [{:else, _, _} | r2] ->
        {els, r2} = stmt(skip_nl(r2))
        {{:if, c, then, els}, r2}

      _ ->
        {{:if, c, then, nil}, r}
    end
  end

  defp stmt([{:while, _, _} | r]) do
    {c, r} = paren_expr(r)

    case r do
      [{:";", _, _} | r] -> {{:while, c, :nop}, r}
      _ -> {body, r} = stmt(skip_nl(r)); {{:while, c, body}, r}
    end
  end

  defp stmt([{:do, _, _} | r]) do
    {body, r} = stmt(skip_nl(r))

    case skip_terms(r) do
      [{:while, _, _} | r] ->
        {c, r} = paren_expr(r)
        {{:do, body, c}, end_simple(r)}

      ts ->
        fail_at(ts)
    end
  end

  defp stmt([{:for, _, _}, {:"(", _, _}, {:name, v, _}, {:in, _, _}, {:name, a, _}, {:")", _, _} | r]) do
    {body, r} = stmt(skip_nl(r))
    {{:forin, v, a, body}, r}
  end

  defp stmt([{:for, _, _}, {:"(", _, _} | r]) do
    {init, r} = opt_simple(r, :";")
    r = expect(r, :";")
    {c, r} = opt_expr(skip_nl(r), :";")
    r = expect(r, :";")
    {step, r} = opt_simple(skip_nl(r), :")")
    r = expect(r, :")")

    case r do
      [{:";", _, _} | r] -> {{:for, init, c, step, :nop}, r}
      _ -> {body, r} = stmt(skip_nl(r)); {{:for, init, c, step, body}, r}
    end
  end

  defp stmt(ts) do
    {s, r} = simple(ts)
    {s, end_simple(r)}
  end

  defp end_simple([{t, _, _} | r]) when t in [:";", :nl], do: r
  defp end_simple([{t, _, _} | _] = ts) when t in [:"}", :eof], do: ts
  defp end_simple(ts), do: fail_at(ts)

  defp opt_simple([{t, _, _} | _] = ts, t), do: {nil, ts}
  defp opt_simple(ts, _), do: simple(ts)

  defp opt_expr([{t, _, _} | _] = ts, t), do: {nil, ts}
  defp opt_expr(ts, _), do: expr(ts, false)

  defp paren_expr(ts) do
    r = expect(ts, :"(")
    {e, r} = expr(skip_nl(r), false)
    {e, expect(skip_nl(r), :")")}
  end

  defp terminator?([{t, _, _} | _]), do: t in [:";", :nl, :"}", :eof]

  defp simple([{:break, _, _} | r]), do: {:break, r}
  defp simple([{:continue, _, _} | r]), do: {:continue, r}
  defp simple([{:next, _, _} | r]), do: {:next, r}
  defp simple([{:nextfile, _, _} | r]), do: {:nextfile, r}

  defp simple([{kw, _, _} | r]) when kw in [:exit, :return] do
    if terminator?(r) do
      {{kw, nil}, r}
    else
      {e, r} = expr(r, false)
      {{kw, e}, r}
    end
  end

  defp simple([{:delete, _, _}, {:name, a, _}, {:"[", _, _} | r]) do
    {subs, r} = expr_list(r, :"]")
    {{:delete, a, subs}, r}
  end

  defp simple([{:delete, _, _}, {:name, a, _} | r]), do: {{:delete, a, nil}, r}

  defp simple([{kw, _, _} | r]) when kw in [:print, :printf] do
    {args, r} = print_args(r)
    if kw == :printf and args == [], do: fail_at(r)

    {redir, r} =
      case r do
        [{:>, _, _} | r] -> {e, r} = concat(r, true); {{:file, e}, r}
        [{:">>", _, _} | r] -> {e, r} = concat(r, true); {{:append, e}, r}
        [{:"|", _, _} | r] -> {e, r} = concat(r, true); {{:pipe, e}, r}
        _ -> {nil, r}
      end

    {{kw, args, redir}, r}
  end

  defp simple(ts) do
    {e, r} = expr(ts, false)
    {{:expr, e}, r}
  end

  defp print_args(ts) do
    redirect? = fn [{t, _, _} | _] -> t in [:>, :">>", :"|"] end

    cond do
      terminator?(ts) or redirect?.(ts) ->
        {[], ts}

      match?([{:"(", _, _} | _], ts) ->
        # print (a, b) > "file": a parenthesised list, if that's all there is
        try do
          [_ | r] = ts
          {list, r} = expr_list(r, :")")
          if terminator?(r) or redirect?.(r), do: {list, r}, else: throw(:not_a_list)
        catch
          _, _ -> print_list(ts)
        end

      true ->
        print_list(ts)
    end
  end

  defp print_list(ts) do
    {e, r} = expr(ts, true)

    case r do
      [{:",", _, _} | r] -> {more, r} = print_list(skip_nl(r)); {[e | more], r}
      _ -> {[e], r}
    end
  end

  # Expressions up to the closing token (`)` or `]`), separated by commas.
  defp expr_list(ts, close) do
    case skip_nl(ts) do
      [{^close, _, _} | r] ->
        {[], r}

      ts ->
        {e, r} = expr(ts, false)

        case skip_nl(r) do
          [{:",", _, _} | r] -> {more, r} = expr_list(skip_nl(r), close); if more == [], do: fail_at(r), else: {[e | more], r}
          [{^close, _, _} | r] -> {[e], r}
          r -> fail_at(r)
        end
    end
  end

  # -- expressions --------------------------------------------------------------------------
  #
  # `ng`: no `>` (it's print's redirection), outside parentheses.

  @assign_ops [:=, :"+=", :"-=", :"*=", :"/=", :"%=", :"^="]

  defp expr(ts, ng) do
    {lhs, r} = ternary(ts, ng)

    case r do
      [{op, _, _} | r] when op in @assign_ops ->
        unless lvalue?(lhs), do: fail_at(r)
        {rhs, r} = expr(skip_nl(r), ng)
        {{:assign, op, lhs, rhs}, r}

      _ ->
        {lhs, r}
    end
  end

  defp lvalue?({t, _}) when t in [:var, :field], do: true
  defp lvalue?({:index, _, _}), do: true
  defp lvalue?({:group, e}), do: lvalue?(e)
  defp lvalue?(_), do: false

  defp unwrap({:group, e}), do: unwrap(e)
  defp unwrap(e), do: e

  defp ternary(ts, ng) do
    {c, r} = or_expr(ts, ng)

    case r do
      [{:"?", _, _} | r] ->
        {a, r} = ternary(skip_nl(r), ng)
        # (an assignment in a branch: c ? x = 1 : y = 2)
        {a, r} = maybe_assign(a, r, ng)
        r = expect(skip_nl(r), :":")
        {b, r} = ternary(skip_nl(r), ng)
        {b, r} = maybe_assign(b, r, ng)
        {{:cond, c, a, b}, r}

      _ ->
        {c, r}
    end
  end

  defp maybe_assign(lhs, [{op, _, _} | r], ng) when op in @assign_ops do
    unless lvalue?(lhs), do: fail_at(r)
    {rhs, r} = expr(skip_nl(r), ng)
    {{:assign, op, lhs, rhs}, r}
  end

  defp maybe_assign(e, r, _), do: {e, r}

  defp or_expr(ts, ng) do
    {a, r} = and_expr(ts, ng)
    or_more(a, r, ng)
  end

  defp or_more(a, [{:||, _, _} | r], ng) do
    {b, r} = and_expr(skip_nl(r), ng)
    or_more({:or, a, b}, r, ng)
  end

  defp or_more(a, r, _), do: {a, r}

  defp and_expr(ts, ng) do
    {a, r} = in_expr(ts, ng)
    and_more(a, r, ng)
  end

  defp and_more(a, [{:&&, _, _} | r], ng) do
    {b, r} = in_expr(skip_nl(r), ng)
    and_more({:and, a, b}, r, ng)
  end

  defp and_more(a, r, _), do: {a, r}

  defp in_expr(ts, ng) do
    {a, r} = match_expr(ts, ng)
    in_more(a, r)
  end

  defp in_more(a, [{:in, _, _}, {:name, arr, _} | r]), do: in_more({:in, [a], arr}, r)
  defp in_more(_, [{:in, _, _} | r]), do: fail_at(r)
  defp in_more(a, r), do: {a, r}

  defp match_expr(ts, ng) do
    {a, r} = cmp(ts, ng)
    match_more(a, r, ng)
  end

  defp match_more(a, [{op, _, _} | r], ng) when op in [:"~", :"!~"] do
    {b, r} = cmp(r, ng)
    match_more({:match, op == :"!~", a, b}, r, ng)
  end

  defp match_more(a, r, _), do: {a, r}

  defp cmp(ts, ng) do
    {a, r} = concat(ts, ng)
    {a, r} = pipe_getline(a, r)

    case r do
      [{op, _, _} | r] when op in [:<, :<=, :!=, :==, :>=] or (op == :> and not ng) ->
        {b, r} = concat(r, ng)
        {b, r} = pipe_getline(b, r)
        {{:cmp, op, a, b}, r}

      _ ->
        {a, r}
    end
  end

  # cmd | getline [var]
  defp pipe_getline(cmd, [{:"|", _, _}, {:getline, _, _} | r]) do
    {lv, r} = getline_var(r)
    pipe_getline({:getline, lv, {:cmd, cmd}}, r)
  end

  defp pipe_getline(a, r), do: {a, r}

  defp concat(ts, ng) do
    {a, r} = additive(ts, ng)
    concat_more(a, r, ng)
  end

  defp concat_more(a, [{t, _, _} | _] = r, ng) when t in [:num, :str, :ere, :name, :func_name, :builtin, :"$", :"(", :incr, :decr] do
    {b, r} = additive(r, ng)
    concat_more({:concat, a, b}, r, ng)
  end

  defp concat_more(a, r, _), do: {a, r}

  defp additive(ts, ng) do
    {a, r} = mul(ts, ng)
    add_more(a, r, ng)
  end

  defp add_more(a, [{op, _, _} | r], ng) when op in [:+, :-] do
    {b, r} = mul(r, ng)
    add_more({:bin, op, a, b}, r, ng)
  end

  defp add_more(a, r, _), do: {a, r}

  defp mul(ts, ng) do
    {a, r} = unary(ts, ng)
    mul_more(a, r, ng)
  end

  defp mul_more(a, [{op, _, _} | r], ng) when op in [:*, :/, :%] do
    {b, r} = unary(r, ng)
    mul_more({:bin, op, a, b}, r, ng)
  end

  defp mul_more(a, r, _), do: {a, r}

  defp unary([{:!, _, _} | r], ng), do: unary(r, ng) |> then(fn {e, r} -> {{:not, e}, r} end)
  defp unary([{:-, _, _} | r], ng), do: unary(r, ng) |> then(fn {e, r} -> {{:neg, e}, r} end)
  defp unary([{:+, _, _} | r], ng), do: unary(r, ng) |> then(fn {e, r} -> {{:plus, e}, r} end)
  defp unary(ts, ng), do: pow(ts, ng)

  defp pow(ts, ng) do
    {a, r} = postfix(ts, ng)

    case r do
      [{:^, _, _} | r] ->
        {b, r} = pow_rhs(r, ng)
        {{:bin, :^, a, b}, r}

      _ ->
        {a, r}
    end
  end

  defp pow_rhs([{:-, _, _} | r], ng), do: pow_rhs(r, ng) |> then(fn {e, r} -> {{:neg, e}, r} end)
  defp pow_rhs([{:+, _, _} | r], ng), do: pow_rhs(r, ng)
  defp pow_rhs([{:!, _, _} | r], ng), do: pow_rhs(r, ng) |> then(fn {e, r} -> {{:not, e}, r} end)
  defp pow_rhs(ts, ng), do: pow(ts, ng)

  defp postfix(ts, ng) do
    {a, r} = primary(ts, ng)

    case r do
      [{:incr, _, _} | r] -> if lvalue?(a), do: {{:postinc, unwrap(a)}, r}, else: fail_at(r)
      [{:decr, _, _} | r] -> if lvalue?(a), do: {{:postdec, unwrap(a)}, r}, else: fail_at(r)
      _ -> {a, r}
    end
  end

  defp primary([{:num, n, _} | r], _), do: {{:num, n}, r}
  defp primary([{:str, s, _} | r], _), do: {{:str, s}, r}
  defp primary([{:ere, s, _} | r], _), do: {{:re, s}, r}

  defp primary([{:"$", _, _} | r], ng) do
    {e, r} =
      case r do
        [{t, _, _} | _] when t in [:incr, :decr, :-, :+, :!] -> unary(r, ng)
        _ -> primary(r, ng)
      end

    {{:field, e}, r}
  end

  defp primary([{op, _, _} | r], ng) when op in [:incr, :decr] do
    {lv, r} = primary(r, ng)
    unless lvalue?(lv), do: fail_at(r)
    {{if(op == :incr, do: :preinc, else: :predec), unwrap(lv)}, r}
  end

  defp primary([{:"(", _, _} | r], _) do
    case expr_list(r, :")") do
      {[e], r} -> {{:group, e}, r}
      {[_, _ | _] = list, [{:in, _, _}, {:name, arr, _} | r]} -> {{:in, list, arr}, r}
      {_, r} -> fail_at(r)
    end
  end

  defp primary([{:func_name, f, _}, {:"(", _, _} | r], _) do
    {args, r} = expr_list(r, :")")
    {{:call, f, args}, r}
  end

  defp primary([{:builtin, f, _}, {:"(", _, _} | r], _) do
    {args, r} = expr_list(r, :")")
    {{:builtin, f, args}, r}
  end

  defp primary([{:builtin, "length", _} | r], _), do: {{:builtin, "length", []}, r}

  defp primary([{:name, a, _}, {:"[", _, _} | r], _) do
    {subs, r} = expr_list(r, :"]")
    if subs == [], do: fail_at(r)
    {{:index, a, subs}, r}
  end

  defp primary([{:name, v, _} | r], _), do: {{:var, v}, r}

  defp primary([{:getline, _, _} | r], _) do
    {lv, r} = getline_var(r)

    case r do
      [{:<, _, _} | r] ->
        {file, r} = postfix(r, true)
        {{:getline, lv, {:file, file}}, r}

      _ ->
        {{:getline, lv, :main}, r}
    end
  end

  defp primary(ts, _), do: fail_at(ts)

  defp getline_var([{t, _, _} | _] = ts) when t in [:name, :"$"] do
    {lv, r} = primary(ts, true)
    {lv, r}
  end

  defp getline_var(ts), do: {nil, ts}
end
