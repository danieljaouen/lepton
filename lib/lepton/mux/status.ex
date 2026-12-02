defmodule Lepton.Mux.Status do
  @moduledoc ~S"""
  tmux's status line formats, as `~/.tmux.conf` sets them
  (`status-left`, `status-right`, `window-status-format`, ...), turned
  into what the terminal shows.

  A format has:

    * `#S #W #I #P #H #h #T #F`: the session, the window's name and
      index, the pane's index, the host (short with `#h`), the pane's
      title, the window's flags (`*` current, `-` last, `#` activity,
      `Z` zoomed); `##` is a `#`;
    * `#{name}` for those and more (`session_name`, `window_name`,
      `window_index`, `pane_index`, `host`, `host_short`, `pane_title`,
      `window_flags`, `client_prefix`, `battery_percentage`),
      `#{?name,yes,no}` (yes when it's set and not 0), and
      `#{=N:name}` (its first N characters; `=-N`, its last);
    * `#(command)`: the first line the command printed, run by lsh as
      the user, again every `status-interval` seconds (`cmds` holds the
      outputs so far: the client runs them in the background);
    * `#[fg=colour,bg=colour,bold,...]`: styles until the next one;
    * `%H:%M` and the rest of `strftime`.

  Colours: names (`red`, `brightred`), `colour0`-`colour255` (or
  `color`), `#rrggbb`, `default`. Attributes: `bold`, `dim`,
  `underscore`, `italics`, `blink`, `reverse`, `none` (and `no...`).
  """

  @names ~w(black red green yellow blue magenta cyan white)

  @doc """
  `format` expanded for `vars` (`%{"session_name" => ...}`) and `cmds`
  (`%{command => output}`), in `base` style (an SGR string): `{text,
  width}`, the text with escape sequences, `width` its visible columns.
  Commands not yet run are in `missing` of the third element.
  """
  def render(format, vars, cmds \\ %{}, base \\ "", now \\ nil) do
    {parts, missing} = expand(format, vars, cmds, base, [], [])
    text = parts |> Enum.reverse() |> IO.iodata_to_binary()
    text = if now, do: Lepton.Commands.System.strftime(now, text), else: String.replace(text, "%%", "%")
    {text, width(text), Enum.uniq(missing)}
  end

  defp expand("", _vars, _cmds, _base, acc, missing), do: {acc, missing}
  defp expand("##" <> rest, vars, cmds, base, acc, missing), do: expand(rest, vars, cmds, base, ["#" | acc], missing)

  defp expand("#[" <> rest, vars, cmds, base, acc, missing) do
    case String.split(rest, "]", parts: 2) do
      [style, rest] -> expand(rest, vars, cmds, base, [sgr(style, base) | acc], missing)
      [_] -> expand(rest, vars, cmds, base, ["#[" | acc], missing)
    end
  end

  defp expand("#(" <> rest, vars, cmds, base, acc, missing) do
    case close_paren(rest, 0, "") do
      {cmd, rest} ->
        case Map.fetch(cmds, cmd) do
          {:ok, out} -> expand(rest, vars, cmds, base, [plain(out) | acc], missing)
          :error -> expand(rest, vars, cmds, base, acc, [cmd | missing])
        end

      nil ->
        expand(rest, vars, cmds, base, ["#(" | acc], missing)
    end
  end

  defp expand("\#{" <> rest, vars, cmds, base, acc, missing) do
    case close_brace(rest, 0, "") do
      {inner, rest} -> expand(rest, vars, cmds, base, [plain(variable(inner, vars)) | acc], missing)
      nil -> expand(rest, vars, cmds, base, ["\#{" | acc], missing)
    end
  end

  defp expand(<<"#", c, rest::binary>>, vars, cmds, base, acc, missing) when c in ~c"SWIPHhTF" do
    name = %{?S => "session_name", ?W => "window_name", ?I => "window_index", ?P => "pane_index", ?H => "host", ?h => "host_short", ?T => "pane_title", ?F => "window_flags"}[c]
    expand(rest, vars, cmds, base, [plain(to_string(vars[name] || "")) | acc], missing)
  end

  defp expand(<<c::utf8, rest::binary>>, vars, cmds, base, acc, missing), do: expand(rest, vars, cmds, base, [<<c::utf8>> | acc], missing)

  # (a command or a variable's text may not carry escapes of its own, nor %)
  defp plain(text), do: text |> to_string() |> String.replace(~r/\e(\[[0-9;?]*[ -\/]*[@-~]|\][^\a\e]*(\a|\e\\\\)?|.)?/, "") |> String.replace(~r/[\x00-\x1f\x7f]/, "") |> String.replace("%", "%%")

  defp close_paren(")" <> rest, 0, acc), do: {acc, rest}
  defp close_paren(")" <> rest, n, acc), do: close_paren(rest, n - 1, acc <> ")")
  defp close_paren("(" <> rest, n, acc), do: close_paren(rest, n + 1, acc <> "(")
  defp close_paren(<<c::utf8, rest::binary>>, n, acc), do: close_paren(rest, n, acc <> <<c::utf8>>)
  defp close_paren("", _, _), do: nil

  defp close_brace("}" <> rest, 0, acc), do: {acc, rest}
  defp close_brace("}" <> rest, n, acc), do: close_brace(rest, n - 1, acc <> "}")
  defp close_brace("\#{" <> rest, n, acc), do: close_brace(rest, n + 1, acc <> "\#{")
  defp close_brace(<<c::utf8, rest::binary>>, n, acc), do: close_brace(rest, n, acc <> <<c::utf8>>)
  defp close_brace("", _, _), do: nil

  @doc false
  # The text of `#{inner}`: a name, a condition, or a trimmed name.
  def variable("?" <> rest, vars) do
    case split_top(rest) do
      [cond_, yes, no] -> if truthy?(value(cond_, vars)), do: inline(yes, vars), else: inline(no, vars)
      [cond_, yes] -> if truthy?(value(cond_, vars)), do: inline(yes, vars), else: ""
      _ -> ""
    end
  end

  def variable("=" <> rest, vars) do
    case Regex.run(~r/^(-?\d+):(.*)$/s, rest) do
      [_, n, name] ->
        n = String.to_integer(n)
        v = to_string(value(name, vars))
        if n >= 0, do: String.slice(v, 0, n), else: String.slice(v, max(String.length(v) + n, 0)..-1//1)

      _ ->
        ""
    end
  end

  def variable(name, vars), do: to_string(value(name, vars))

  defp value(name, vars), do: vars[String.trim(name)] || ""
  defp truthy?(v), do: v not in ["", "0", 0, nil, false]

  # A condition's branches may hold #{...} of their own (and plain text).
  defp inline(text, vars), do: Regex.replace(~r/#\{([^{}]*)\}/, text, fn _, inner -> variable(inner, vars) end)

  # Split on commas outside #{...}.
  defp split_top(text), do: split_top(text, 0, "", [])
  defp split_top("", _, cur, acc), do: Enum.reverse([cur | acc])
  defp split_top("\#{" <> rest, n, cur, acc), do: split_top(rest, n + 1, cur <> "\#{", acc)
  defp split_top("}" <> rest, n, cur, acc) when n > 0, do: split_top(rest, n - 1, cur <> "}", acc)
  defp split_top("," <> rest, 0, cur, acc), do: split_top(rest, 0, "", [cur | acc])
  defp split_top(<<c::utf8, rest::binary>>, n, cur, acc), do: split_top(rest, n, cur <> <<c::utf8>>, acc)

  # -- styles ---------------------------------------------------------------------------------

  @doc """
  A style (`fg=colour235,bg=colour252,bold`, or space-separated) as SGR
  escape sequences, on top of `base` (`default` goes back to it).
  """
  def sgr(style, base \\ "") do
    style
    |> String.split(~r/[,\s]+/, trim: true)
    |> Enum.map(&attr(&1, base))
    |> IO.iodata_to_binary()
  end

  defp attr("fg=" <> c, base), do: colour(c, 30, base)
  defp attr("bg=" <> c, base), do: colour(c, 40, base)
  defp attr(a, base) when a in ["default", "none"], do: "\e[0m" <> base
  defp attr("bold", _), do: "\e[1m"
  defp attr(a, _) when a in ["dim", "dimmed"], do: "\e[2m"
  defp attr(a, _) when a in ["italics", "italic"], do: "\e[3m"
  defp attr(a, _) when a in ["underscore", "underline"], do: "\e[4m"
  defp attr("blink", _), do: "\e[5m"
  defp attr("reverse", _), do: "\e[7m"
  defp attr(a, _) when a in ["nobold", "nodim"], do: "\e[22m"
  defp attr("noitalics", _), do: "\e[23m"
  defp attr("nounderscore", _), do: "\e[24m"
  defp attr("noblink", _), do: "\e[25m"
  defp attr("noreverse", _), do: "\e[27m"
  defp attr(_, _), do: ""

  @doc false
  # A colour for SGR `kind` (30: foreground, 40: background).
  def colour(c, kind, base \\ "") do
    c = String.downcase(c)
    named = Enum.find_index(@names, &(&1 == c))
    bright = Enum.find_index(@names, &("bright" <> &1 == c))
    indexed = Regex.run(~r/^colou?r(\d{1,3})$/, c)
    rgb = Regex.run(~r/^#([0-9a-f]{6})$/, c)

    cond do
      c in ["default", "terminal"] -> "\e[#{kind + 9}m" <> base_colour(base, kind)
      named -> "\e[#{kind + named}m"
      bright -> "\e[#{kind + 60 + bright}m"
      indexed -> "\e[#{kind + 8};5;#{min(String.to_integer(List.last(indexed)), 255)}m"
      rgb -> (<<r, g, b>> = Base.decode16!(List.last(rgb), case: :lower); "\e[#{kind + 8};2;#{r};#{g};#{b}m")
      true -> ""
    end
  end

  # `default` within a status line is the status line's colour, not the terminal's.
  defp base_colour(base, kind) do
    Regex.scan(~r/\e\[(#{kind + 8};[25];[\d;]+|#{div(kind, 10)}\d|#{div(kind, 10) + 6}\d)m/, base) |> Enum.map_join(fn [all | _] -> all end)
  end

  # -- widths ---------------------------------------------------------------------------------

  @doc "The columns `text` takes on screen (escape sequences take none)."
  def width(text), do: text |> String.replace(~r/\e\[[0-9;?]*[A-Za-z]/, "") |> String.length()

  @doc "`text` cut to `n` columns, its escape sequences kept (and the style reset after)."
  def truncate(text, n) do
    if width(text) <= n, do: text, else: cut(text, n, "") <> "\e[0m"
  end

  defp cut(_text, 0, acc), do: acc

  defp cut(text, n, acc) do
    case Regex.run(~r/^\e\[[0-9;?]*[A-Za-z]/, text) do
      [esc] -> cut(binary_part(text, byte_size(esc), byte_size(text) - byte_size(esc)), n, acc <> esc)
      nil ->
        case String.next_grapheme(text) do
          {g, rest} -> cut(rest, n - 1, acc <> g)
          nil -> acc
        end
    end
  end

  # -- commands -------------------------------------------------------------------------------

  @doc "The `#(command)`s in a format."
  def commands(format) do
    Regex.scan(~r/#\(/, format, return: :index)
    |> Enum.flat_map(fn [{at, 2}] ->
      case close_paren(binary_part(format, at + 2, byte_size(format) - at - 2), 0, "") do
        {cmd, _} -> [cmd]
        nil -> []
      end
    end)
    |> Enum.uniq()
  end

  @doc """
  Run `cmd` as lsh would for `ctx` (its user, home and environment) and
  return its first line of output (stderr left out), within `timeout`.
  """
  def run(cmd, ctx, timeout \\ 5_000) do
    task =
      Task.async(fn ->
        {:ok, out} = StringIO.open("")
        {:ok, err} = StringIO.open("")
        Lepton.Shell.run_string(cmd, stdout: out, stderr: err, cwd: ctx.env["HOME"] || ctx.cwd, env: ctx.env, user: ctx.user)
        {_, text} = StringIO.contents(out)
        text |> String.split("\n") |> List.first() |> to_string() |> String.trim_trailing()
      end)

    case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
      {:ok, line} -> line
      _ -> ""
    end
  end
end
