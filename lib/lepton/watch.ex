defmodule Lepton.Watch do
  @moduledoc """
  `watch`: run a command again and again and show its output full screen,
  as procps's watch: `-n` interval, `-d` to highlight what changed since
  the last run (`-d=permanent`: since the first), `-t` no header, `-g`
  stop when the output changes, `-e` stop when the command fails, `-b`
  beep then, `-x` run it without the shell, `-c` keep its colours, `-w`
  cut long lines instead of wrapping them, `-p` keep to the interval
  exactly, `-q N` stop when the output stays the same N times.
  """

  alias Lepton.{IO, TTY, Width}

  @options %{"-n" => {:interval, :value}, "--interval" => {:interval, :value},
          "-d" => {:diff, :optional, "normal"}, "--differences" => {:diff, :optional, "normal"},
          "-t" => {:no_title, true}, "--no-title" => {:no_title, true}, "-b" => {:beep, true}, "--beep" => {:beep, true},
          "-e" => {:errexit, true}, "--errexit" => {:errexit, true}, "-g" => {:chgexit, true}, "--chgexit" => {:chgexit, true},
          "-q" => {:equexit, :value}, "--equexit" => {:equexit, :value}, "-x" => {:exec, true}, "--exec" => {:exec, true},
          "-c" => {:color, true}, "--color" => {:color, true}, "-C" => {:color, false}, "--no-color" => {:color, false},
          "-w" => {:no_wrap, true}, "--no-wrap" => {:no_wrap, true}, "-p" => {:precise, true}, "--precise" => {:precise, true}}

  @defaults %{interval: nil, diff: nil, no_title: false, beep: false, errexit: false, chgexit: false, equexit: nil, exec: false,
              color: false, no_wrap: false, precise: false}

  def cli(args, ctx) do
    with {:ok, o, cmd} <- Lepton.Coreutils.parse(args, @options, @defaults, stop_at_operand: true),
         true <- cmd != [] || {:error, "no command given (watch [OPTION]... COMMAND)"},
         {:ok, interval} <- interval(o.interval || Lepton.Ctx.get_env(ctx, "WATCH_INTERVAL", "2")),
         {:ok, equexit} <- if(o.equexit, do: Lepton.Coreutils.int(o.equexit, "number of cycles", 1), else: {:ok, nil}),
         true <- (o.diff && String.trim_leading(o.diff, "=")) in [nil, "normal", "permanent"] || {:error, "invalid argument '#{o.diff}' for '--differences' (permanent, or nothing)"},
         true <- ctx.tty != nil || {:error, "standard output is not a terminal"} do
      o = %{o | diff: o.diff && String.trim_leading(o.diff, "=")}
      src = if o.exec, do: Enum.map_join(cmd, " ", &shell_quote/1), else: Enum.join(cmd, " ")
      TTY.set_mode(ctx.tty, :raw)
      IO.write(ctx, "\e[?25l")

      try do
        loop(ctx, %{o | interval: interval, equexit: equexit}, src, %{prev: nil, ever: MapSet.new(), same: 0, first: nil})
      after
        IO.write(ctx, "\e[?25h")
        TTY.set_mode(ctx.tty, :cooked)
      end
    else
      {:error, msg} -> Lepton.Coreutils.fail(ctx, "watch", msg)
    end
  end

  # (as procps's: a tenth of a second at least)
  defp interval(text) do
    case Float.parse(String.replace(text, ",", ".")) do
      {f, ""} when f >= 0 -> {:ok, max(f, 0.1)}
      _ -> {:error, "failed to parse argument: '#{text}'"}
    end
  end

  defp shell_quote(arg) do
    if Regex.match?(~r/^[A-Za-z0-9_\/.,:=+@%-]+$/, arg), do: arg, else: "'" <> String.replace(arg, "'", ~S"'\''") <> "'"
  end

  defp loop(ctx, o, src, st) do
    started = System.monotonic_time(:millisecond)
    {out, status} = Lepton.Shell.run_capture(src, cwd: ctx.cwd, env: ctx.env, user: ctx.user)
    {rows, cols} = TTY.size(ctx.tty)
    body = if o.no_title, do: rows, else: max(rows - 2, 0)
    grid = grid(clean(out, o), cols, body, o.no_wrap)
    changed = st.prev != nil and grid != st.prev

    # (cells that differ from the last screen; with permanent, from any before)
    diffs = if o.diff && st.prev, do: differences(st.prev, grid), else: MapSet.new()
    ever = MapSet.union(st.ever, diffs)
    marks = if o.diff == "permanent", do: ever, else: diffs

    screen = [
      "\e[H\e[2J",
      if(o.no_title, do: "", else: [title(ctx, o, src, cols), "\n\n"]),
      render(grid, marks, o.color)
    ]

    IO.write(ctx, screen)
    if o.beep and status != 0, do: IO.write(ctx, "\a")
    same = if st.prev != nil and not changed, do: st.same + 1, else: 0

    cond do
      o.chgexit and changed ->
        0

      o.equexit && same >= o.equexit ->
        0

      o.errexit and status != 0 ->
        IO.write(ctx, "\e[#{rows};1H\e[7mcommand exit with a non-zero status (#{status}), press a key to exit\e[27m")
        TTY.read_key(ctx.tty)
        status

      true ->
        wait = if o.precise, do: round(o.interval * 1000) - (System.monotonic_time(:millisecond) - started), else: round(o.interval * 1000)

        case TTY.read_key(ctx.tty, max(wait, 0)) do
          k when k in ["q", "C-c"] -> 0
          _ -> loop(ctx, o, src, %{st | prev: grid, ever: ever, same: same})
        end
    end
  end

  # "Every 2.0s: COMMAND" on the left, "HOST: DATE" on the right, as procps's
  defp title(ctx, o, src, cols) do
    left = "Every #{:erlang.float_to_binary(o.interval / 1, decimals: 1)}s: "
    now = Lepton.Time.local(System.os_time(:second), Lepton.Time.zone(ctx))
    right = "#{Lepton.Sys.hostname()}: #{Calendar.strftime(now, "%a %b ")}#{String.pad_leading(to_string(now.day), 2)}#{Calendar.strftime(now, " %H:%M:%S %Y")}"
    room = cols - Width.string(left) - Width.string(right) - 1

    cond do
      room >= Width.string(src) -> left <> Width.pad(src, room) <> " " <> right
      room > 3 -> left <> Width.cut(src, room - 3) <> "... " <> right
      true -> Width.cut(left <> src, cols)
    end
  end

  # Output as screen text: tabs to spaces; escape sequences kept with -c
  # (unless -d, which compares the text), dropped otherwise, as are other
  # control characters.
  defp clean(out, o) do
    out = String.replace(out, "\r\n", "\n")

    if o.color and o.diff == nil do
      out
    else
      out |> String.replace(~r/\e\[[0-9;?]*[ -\/]*[@-~]|\e\][^\a\e]*(\a|\e\\)|\e[@-Z\\-_]/, "") |> String.replace(~r/[\x00-\x08\x0b-\x1f\x7f]/, "")
    end
  end

  @doc "The screen's rows (at most `rows`) as lists of graphemes, wrapped (or cut) at `cols`."
  def grid(text, cols, rows, no_wrap \\ false) do
    text
    |> String.split("\n")
    |> then(&if(List.last(&1) == "", do: Enum.drop(&1, -1), else: &1))
    |> Stream.flat_map(fn line -> line |> expand_tabs() |> wrap(cols, no_wrap) end)
    |> Enum.take(rows)
  end

  # (a line as cells: graphemes, and with -c its escape sequences, each whole)
  defp expand_tabs(line) do
    {out, _} =
      Regex.split(~r/\e\[[0-9;?]*[ -\/]*[@-~]/, line, include_captures: true)
      |> Enum.flat_map(fn t -> if String.starts_with?(t, "\e"), do: [t], else: String.graphemes(t) end)
      |> Enum.reduce({[], 0}, fn
        "\t", {acc, col} -> n = 8 - rem(col, 8); {[acc | List.duplicate(" ", n)], col + n}
        "\e" <> _ = esc, {acc, col} -> {[acc, [esc]], col}
        g, {acc, col} -> {[acc, g], col + Width.string(g)}
      end)

    List.flatten(out)
  end

  # (escape sequences take no room; a wide character two columns)
  defp wrap([], _cols, _), do: [[]]

  defp wrap(graphemes, cols, no_wrap) do
    {rows, cur, _} =
      Enum.reduce(graphemes, {[], [], 0}, fn g, {rows, cur, w} ->
        gw = if String.starts_with?(g, "\e"), do: 0, else: Width.string(g)

        cond do
          w + gw <= cols -> {rows, [g | cur], w + gw}
          no_wrap -> {rows, cur, w}
          true -> {[Enum.reverse(cur) | rows], [g], gw}
        end
      end)

    Enum.reverse([Enum.reverse(cur) | rows])
  end

  @doc "The cells {row, column} where two screens differ (what's gone counts: a blank now)."
  def differences(old, new) do
    n = max(length(old), length(new))

    for r <- 0..(n - 1)//1,
        a = Enum.at(old, r) || [],
        b = Enum.at(new, r) || [],
        c <- 0..(max(length(a), length(b)) - 1)//1,
        (Enum.at(a, c) || " ") != (Enum.at(b, c) || " "),
        into: MapSet.new(),
        do: {r, c}
  end

  @doc "Rows as text, the marked cells in reverse video."
  def render(grid, marks, _color) do
    grid
    |> Enum.with_index()
    |> Enum.map(fn {row, r} ->
      last = marks |> Enum.filter(&(elem(&1, 0) == r)) |> Enum.map(&elem(&1, 1)) |> Enum.max(fn -> -1 end)
      # (a cell gone blank: shown as a highlighted space)
      row = row ++ List.duplicate(" ", max(last + 1 - length(row), 0))

      {cells, on} =
        row
        |> Enum.with_index()
        |> Enum.reduce({[], false}, fn {g, c}, {acc, on} ->
          mark = MapSet.member?(marks, {r, c})

          cond do
            mark and not on -> {[acc, "\e[7m", g], true}
            not mark and on -> {[acc, "\e[27m", g], false}
            true -> {[acc, g], on}
          end
        end)

      [cells, if(on, do: "\e[27m", else: "")]
    end)
    |> Enum.intersperse("\n")
  end
end
