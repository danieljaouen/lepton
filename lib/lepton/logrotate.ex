defmodule Lepton.Logrotate do
  @moduledoc """
  logrotate: rotate, compress and remove old logs, as Linux's logrotate,
  from the same configuration (`/etc/logrotate.conf`, which includes
  `/etc/logrotate.d/`).

  A configuration has global directives and blocks of them for log files
  (`/var/log/messages { ... }`, globs and several paths too); a block
  starts from the global directives set before it. Supported:
  `hourly daily weekly monthly yearly`, `rotate N`, `size N`, `minsize
  N`, `maxsize N` (`k`, `M`, `G`), `maxage DAYS`, `missingok`/`nomissingok`,
  `notifempty`/`ifempty`, `compress`/`nocompress` (gzip, in Lepton),
  `delaycompress`, `create [MODE [OWNER [GROUP]]]`/`nocreate`,
  `copytruncate`, `copy`, `dateext`/`nodateext`, `dateformat FORMAT`
  (`%Y %m %d %H %M %S %s`), `extension EXT`, `olddir DIR`, `start N`,
  `prerotate`/`postrotate`/`firstaction`/`lastaction` ... `endscript`
  (run by lsh, the log's path as `$1`), `sharedscripts`, `include FILE|DIR`.
  `su`, `mail`, `shred`, `compresscmd` and the like are accepted and
  ignored.

  When a log is due: with its interval, when the hour, day, ISO week,
  month or year (local time) has changed since the last rotation (kept in
  the state file, `/var/lib/lepton/logrotate.status`); with `size`,
  whenever it's that big; `minsize` adds a size to the interval,
  `maxsize` rotates a big log before its time. A log seen for the first
  time is noted, not rotated (unless it's too big). Lepton runs it hourly
  and at boot (`/etc/crontab`).
  """

  alias Lepton.Archive.Gzip

  def state_file, do: Lepton.Persist.state_path("logrotate.status")

  # -- the configuration --------------------------------------------------------------------------------

  @defaults %{interval: nil, rotate: 0, size: nil, minsize: nil, maxsize: nil, maxage: nil, missingok: false, ifempty: true,
              compress: false, delaycompress: false, create: nil, copytruncate: false, copy: false, dateext: false,
              dateformat: "-%Y%m%d", extension: "", olddir: nil, start: 1, sharedscripts: false,
              prerotate: nil, postrotate: nil, firstaction: nil, lastaction: nil}

  @doc """
  Read configuration `files` (following `include`): `{:ok, [entry]}`,
  each entry `%{patterns: [path], opts: map}`, or `{:error, message}`.
  """
  def read(files) do
    {entries, _globals, errors} =
      Enum.reduce(files, {[], @defaults, []}, fn f, acc -> read_file(f, acc, 0) end)

    if errors == [], do: {:ok, Enum.reverse(entries)}, else: {:error, Enum.join(Enum.reverse(errors), "\n")}
  end

  defp read_file(_path, {entries, globals, errors}, depth) when depth > 8, do: {entries, globals, ["include nested too deep" | errors]}

  defp read_file(path, acc, depth) do
    cond do
      File.dir?(path) ->
        path
        |> File.ls!()
        |> Enum.reject(&(String.starts_with?(&1, ".") or String.ends_with?(&1, ["~", ".bak", ".orig", ".rpmsave", ".rpmnew", ".dpkg-old", ".dpkg-new", ".swp"])))
        |> Enum.sort()
        |> Enum.reduce(acc, &read_file(Path.join(path, &1), &2, depth + 1))

      true ->
        case File.read(path) do
          {:ok, text} -> parse(text, path, acc, depth)
          {:error, why} -> put_elem(acc, 2, ["#{path}: #{:file.format_error(why)}" | elem(acc, 2)])
        end
    end
  end

  @doc false
  def parse(text, file, {entries, globals, errors}, depth \\ 0) do
    lines = text |> String.split("\n") |> Enum.with_index(1)
    parse_lines(lines, file, %{entries: entries, globals: globals, errors: errors, block: nil, script: nil, depth: depth})
  end

  defp parse_lines([], _file, st), do: {st.entries, st.globals, st.errors}

  defp parse_lines([{line, n} | rest], file, st) do
    trimmed = String.trim(line)

    cond do
      # inside a script: every line, as it is, until endscript
      st.script ->
        {kind, acc} = st.script

        if trimmed == "endscript" do
          parse_lines(rest, file, set_opt(%{st | script: nil}, kind, Enum.join(Enum.reverse(acc), "\n")))
        else
          parse_lines(rest, file, %{st | script: {kind, [line | acc]}})
        end

      trimmed == "" or String.starts_with?(trimmed, "#") ->
        parse_lines(rest, file, st)

      String.ends_with?(trimmed, "{") ->
        patterns = trimmed |> String.trim_trailing("{") |> split_words()

        if st.block,
          do: parse_lines(rest, file, error(st, file, n, "a block inside a block")),
          else: parse_lines(rest, file, %{st | block: %{patterns: patterns, opts: st.globals}})

      trimmed == "}" ->
        case st.block do
          nil -> parse_lines(rest, file, error(st, file, n, "} without {"))
          b -> parse_lines(rest, file, %{st | block: nil, entries: [b | st.entries]})
        end

      true ->
        case split_words(trimmed) do
          ["include", target] when st.block == nil ->
            {entries, globals, errors} = read_file(target, {st.entries, st.globals, st.errors}, st.depth + 1)
            parse_lines(rest, file, %{st | entries: entries, globals: globals, errors: errors})

          [kind] when kind in ~w(prerotate postrotate firstaction lastaction preremove) ->
            parse_lines(rest, file, %{st | script: {String.to_atom(kind), []}})

          words ->
            case directive(words) do
              {:ok, changes} -> parse_lines(rest, file, Enum.reduce(changes, st, fn {k, v}, st -> set_opt(st, k, v) end))
              :ignore -> parse_lines(rest, file, st)
              {:error, msg} -> parse_lines(rest, file, error(st, file, n, msg))
            end
        end
    end
  end

  defp set_opt(%{block: nil} = st, k, v), do: %{st | globals: Map.put(st.globals, k, v)}
  defp set_opt(st, k, v), do: %{st | block: %{st.block | opts: Map.put(st.block.opts, k, v)}}
  defp error(st, file, n, msg), do: %{st | errors: ["#{file}:#{n}: #{msg}" | st.errors]}

  defp split_words(text) do
    Regex.scan(~r/"([^"]*)"|'([^']*)'|(\S+)/, text)
    |> Enum.map(fn m -> m |> Enum.drop(1) |> Enum.find(&(&1 != "")) || "" end)
  end

  @doc false
  def directive(words) do
    case words do
      [i] when i in ~w(hourly daily weekly monthly yearly) -> {:ok, interval: String.to_atom(i)}
      ["weekly", _] -> {:ok, interval: :weekly}
      ["rotate", n] -> int(n, &{:ok, rotate: &1})
      ["start", n] -> int(n, &{:ok, start: &1})
      ["maxage", n] -> int(n, &{:ok, maxage: &1})
      [k, n] when k in ~w(size minsize maxsize) -> bytes(n, &{:ok, [{String.to_atom(k), &1}]})
      ["missingok"] -> {:ok, missingok: true}
      ["nomissingok"] -> {:ok, missingok: false}
      ["notifempty"] -> {:ok, ifempty: false}
      ["ifempty"] -> {:ok, ifempty: true}
      ["compress"] -> {:ok, compress: true}
      ["nocompress"] -> {:ok, compress: false}
      ["delaycompress"] -> {:ok, delaycompress: true}
      ["nodelaycompress"] -> {:ok, delaycompress: false}
      ["copytruncate"] -> {:ok, copytruncate: true}
      ["nocopytruncate"] -> {:ok, copytruncate: false}
      ["copy"] -> {:ok, copy: true}
      ["nocopy"] -> {:ok, copy: false}
      ["nocreate"] -> {:ok, create: nil}
      ["create" | args] when length(args) <= 3 -> create(args)
      ["dateext"] -> {:ok, dateext: true}
      ["nodateext"] -> {:ok, dateext: false}
      ["dateformat", f] -> {:ok, dateformat: f}
      ["extension", e] -> {:ok, extension: e}
      ["olddir", d] -> {:ok, olddir: d}
      ["noolddir"] -> {:ok, olddir: nil}
      ["sharedscripts"] -> {:ok, sharedscripts: true}
      ["nosharedscripts"] -> {:ok, sharedscripts: false}
      [ignored | _] when ignored in ~w(su mail nomail mailfirst maillast shred noshred shredcycles compresscmd uncompresscmd
                                       compressext compressoptions tabooext taboopat dateyesterday nodateyesterday datehourago
                                       createolddir nocreateolddir renamecopy norenamecopy allowhardlink noallowhardlink
                                       ignoreduplicates minage) -> :ignore
      [other | _] -> {:error, "unknown directive #{other}"}
    end
  end

  defp int(s, f) do
    case Integer.parse(s) do
      {n, ""} -> f.(n)
      _ -> {:error, "#{s} isn't a number"}
    end
  end

  @doc false
  def bytes(s, f) do
    case Regex.run(~r/^(\d+)([kKmMgG]?)$/, s) do
      [_, n, unit] -> f.(String.to_integer(n) * %{"" => 1, "k" => 1024, "K" => 1024, "m" => 1024 ** 2, "M" => 1024 ** 2, "g" => 1024 ** 3, "G" => 1024 ** 3}[unit])
      _ -> {:error, "#{s} isn't a size (100k, 10M, 1G)"}
    end
  end

  defp create([]), do: {:ok, create: %{mode: nil, owner: nil, group: nil}}

  defp create([mode | rest]) do
    case Integer.parse(mode, 8) do
      {m, ""} -> {:ok, create: %{mode: m, owner: Enum.at(rest, 0), group: Enum.at(rest, 1)}}
      _ -> {:error, "create: #{mode} isn't a mode (0640)"}
    end
  end

  # -- the state file ---------------------------------------------------------------------------------

  @doc "The state file: `%{path => naive local datetime of its last rotation}`."
  def read_state(file) do
    case File.read(file) do
      {:ok, text} ->
        for line <- String.split(text, "\n"),
            [_, path, y, mo, d, h, mi, s] <- [Regex.run(~r/^"(.*)" (\d+)-(\d+)-(\d+)-(\d+):(\d+):(\d+)$/, line)],
            {:ok, t} <- [NaiveDateTime.new(String.to_integer(y), String.to_integer(mo), String.to_integer(d), String.to_integer(h), String.to_integer(mi), String.to_integer(s))],
            into: %{},
            do: {path, t}

      _ ->
        %{}
    end
  end

  defp write_state(file, state) do
    lines = for {path, t} <- Enum.sort(state), do: ~s("#{path}" #{t.year}-#{t.month}-#{t.day}-#{t.hour}:#{t.minute}:#{t.second})
    File.mkdir_p(Path.dirname(file))
    tmp = file <> ".tmp"
    File.write!(tmp, Enum.join(["logrotate state -- version 2" | lines], "\n") <> "\n")
    File.rename!(tmp, file)
  end

  # -- running ------------------------------------------------------------------------------------------

  @doc """
  Rotate what's due in `entries`. `opts`: `:force` (rotate them all),
  `:debug` (say what would be done, do nothing), `:state` (the state
  file), `:now` (a NaiveDateTime, local), `:say` (a function of a line:
  what's done, with `-v`), `:run` (runs a script: `fn script, arg -> status`).
  Returns `{:ok, rotated_paths}` or `{:error, messages, rotated_paths}`.
  """
  def run(entries, opts \\ []) do
    state_file = opts[:state] || state_file()
    state = read_state(state_file)
    now = opts[:now] || local_now()
    say = opts[:say] || fn _ -> :ok end

    {state, rotated, errors} =
      Enum.reduce(entries, {state, [], []}, fn entry, acc -> run_entry(entry, acc, now, say, opts) end)

    unless opts[:debug], do: write_state(state_file, state)
    if errors == [], do: {:ok, Enum.reverse(rotated)}, else: {:error, Enum.reverse(errors), Enum.reverse(rotated)}
  end

  defp local_now do
    t = Lepton.Time.local()
    NaiveDateTime.new!(t.year, t.month, t.day, t.hour, t.minute, t.second)
  end

  defp run_entry(%{patterns: patterns, opts: o}, {state, rotated, errors}, now, say, opts) do
    say.("rotating pattern: #{Enum.join(patterns, " ")}")
    files = Enum.flat_map(patterns, &expand/1) |> Enum.uniq()
    missing = for p <- patterns, expand(p) == [], do: p
    errors = if missing != [] and not o.missingok, do: Enum.map(missing, &"#{&1}: no such file") ++ errors, else: errors
    if missing != [] and o.missingok, do: Enum.each(missing, &say.("log #{&1} does not exist -- skipping"))

    due =
      Enum.filter(files, fn f ->
        say.("considering log #{f}")
        due?(f, o, state, now, opts[:force], say)
      end)

    {state, rotated, errors} =
      if due == [] do
        # (first seen: noted, so its time starts now)
        state = Enum.reduce(files, state, &Map.put_new(&2, &1, now))
        {state, rotated, errors}
      else
        script = opts[:run] || fn _s, _arg -> 0 end
        if o.firstaction, do: maybe(opts, say, "running firstaction script", fn -> script.(o.firstaction, Enum.join(due, " ")) end)
        if o.sharedscripts and o.prerotate, do: maybe(opts, say, "running shared prerotate script", fn -> script.(o.prerotate, Enum.join(due, " ")) end)

        {state, rotated, errors} =
          Enum.reduce(due, {state, rotated, errors}, fn f, {state, rotated, errors} ->
            if not o.sharedscripts and o.prerotate, do: maybe(opts, say, "running prerotate script", fn -> script.(o.prerotate, f) end)

            case rotate(f, o, now, say, opts) do
              :ok ->
                if not o.sharedscripts and o.postrotate, do: maybe(opts, say, "running postrotate script", fn -> script.(o.postrotate, f) end)
                {Map.put(state, f, now), [f | rotated], errors}

              {:error, msg} ->
                {state, rotated, ["#{f}: #{msg}" | errors]}
            end
          end)

        if o.sharedscripts and o.postrotate, do: maybe(opts, say, "running shared postrotate script", fn -> script.(o.postrotate, Enum.join(due, " ")) end)
        if o.lastaction, do: maybe(opts, say, "running lastaction script", fn -> script.(o.lastaction, Enum.join(due, " ")) end)
        state = Enum.reduce(files -- due, state, &Map.put_new(&2, &1, now))
        {state, rotated, errors}
      end

    {state, rotated, errors}
  end

  defp maybe(opts, say, what, fun) do
    say.(what)
    unless opts[:debug], do: fun.()
  end

  defp expand(pattern) do
    if String.contains?(pattern, ["*", "?", "["]),
      do: pattern |> Path.wildcard() |> Enum.filter(&File.regular?/1),
      else: if(File.regular?(pattern), do: [pattern], else: [])
  end

  @doc false
  def due?(f, o, state, now, force, say \\ fn _ -> :ok end) do
    size = case File.stat(f) do
      {:ok, s} -> s.size
      _ -> 0
    end

    last = state[f]

    time_due =
      case {o.interval, last} do
        {nil, _} -> false
        {_, nil} -> false
        {:hourly, t} -> {NaiveDateTime.to_date(t), t.hour} != {NaiveDateTime.to_date(now), now.hour}
        {:daily, t} -> NaiveDateTime.to_date(t) != NaiveDateTime.to_date(now)
        {:weekly, t} -> :calendar.iso_week_number(Date.to_erl(NaiveDateTime.to_date(t))) != :calendar.iso_week_number(Date.to_erl(NaiveDateTime.to_date(now)))
        {:monthly, t} -> {t.year, t.month} != {now.year, now.month}
        {:yearly, t} -> t.year != now.year
      end

    cond do
      size == 0 and not o.ifempty -> say.("  log is empty -- not rotating") && false
      force -> say.("  log needs rotating (forced)") && true
      o.size != nil -> (size >= o.size) |> tap(&say.(if &1, do: "  log needs rotating (size #{size} >= #{o.size})", else: "  log does not need rotating (size)"))
      o.maxsize != nil and size > o.maxsize -> say.("  log needs rotating (larger than maxsize)") && true
      time_due and o.minsize != nil and size < o.minsize -> say.("  log does not need rotating (smaller than minsize)") && false
      time_due -> say.("  log needs rotating") && true
      true -> say.(if last, do: "  log does not need rotating", else: "  log first seen: noted, not rotated") && false
    end
  end

  # -- one log -------------------------------------------------------------------------------------------

  defp rotate(f, o, now, say, opts) do
    dir = if o.olddir, do: Path.expand(o.olddir, Path.dirname(f)), else: Path.dirname(f)
    base = Path.basename(f)
    {stem, ext} = if o.extension != "" and String.ends_with?(base, o.extension), do: {String.replace_suffix(base, o.extension, ""), o.extension}, else: {base, ""}
    gz = if o.compress, do: ".gz", else: ""
    debug = opts[:debug] == true

    try do
      unless debug, do: File.mkdir_p!(dir)

      if o.dateext do
        name = stem <> strftime(o.dateformat, now) <> ext
        target = Path.join(dir, name)

        if File.exists?(target) or File.exists?(target <> ".gz") do
          throw({:error, "#{target} already exists (rotated already in this period)"})
        end

        move(f, target, o, say, debug)
        # (the older ones by name, which with a date format sorts by time)
        olds = Path.wildcard(Path.join(dir, glob_escape(stem) <> "-*" <> ext <> "*")) |> Enum.reject(&(&1 == target)) |> Enum.sort()
        if o.compress and not o.delaycompress, do: compress(target, say, debug)
        if o.compress and o.delaycompress, do: olds |> Enum.reject(&String.ends_with?(&1, ".gz")) |> Enum.each(&compress(&1, say, debug))
        keep = Path.wildcard(Path.join(dir, glob_escape(stem) <> "-*" <> ext <> "*")) |> Enum.sort(:desc)
        prune(keep, o, now, say, debug)
      else
        # f.N(.gz) -> f.N+1 ..., the one past `rotate` removed
        numbered = fn n, z -> Path.join(dir, stem <> "." <> Integer.to_string(n) <> ext <> z) end
        last = o.start + max(o.rotate, 0)

        # (the last kept one, start + rotate - 1, would move past the end: removed)
        for n <- (last - 1)..o.start//-1, z <- [".gz", ""], File.exists?(numbered.(n, z)) do
          if n == last - 1,
            do: remove(numbered.(n, z), say, debug),
            else: rename(numbered.(n, z), numbered.(n + 1, z), say, debug)
        end

        if o.rotate == 0 do
          # (rotate 0: the old log isn't kept)
          if o.copytruncate, do: truncate(f, say, debug), else: remove(f, say, debug)
        else
          first = numbered.(o.start, "")
          move(f, first, o, say, debug)
          if o.compress and not o.delaycompress, do: compress(first, say, debug)
          if o.compress and o.delaycompress, do: if(File.exists?(numbered.(o.start + 1, "")), do: compress(numbered.(o.start + 1, ""), say, debug))
          keep = for n <- o.start..(o.start + o.rotate - 1)//1, z <- [gz, ""], File.exists?(numbered.(n, z)), do: numbered.(n, z)
          if o.maxage, do: prune_age(keep, o.maxage, now, say, debug)
        end
      end

      unless o.copytruncate or o.copy, do: create_new(f, o.create, say, debug)
      :ok
    rescue
      e -> {:error, Exception.message(e)}
    catch
      {:error, msg} -> {:error, msg}
    end
  end

  # f -> target: renamed (programs that reopen their log by name start a
  # new one), or copied then emptied (copytruncate: for those that don't),
  # or just copied (copy).
  defp move(f, target, o, say, debug) do
    cond do
      o.copytruncate ->
        say.("copying #{f} to #{target}, then truncating #{f}")
        unless debug, do: (File.cp!(f, target); File.write!(f, ""))

      o.copy ->
        say.("copying #{f} to #{target}")
        unless debug, do: File.cp!(f, target)

      true ->
        rename(f, target, say, debug)
    end
  end

  defp rename(a, b, say, debug) do
    say.("renaming #{a} to #{b}")
    unless debug, do: File.rename!(a, b)
  end

  defp remove(f, say, debug) do
    say.("removing old log #{f}")
    unless debug, do: File.rm(f)
  end

  defp truncate(f, say, debug) do
    say.("truncating #{f}")
    unless debug, do: File.write!(f, "")
  end

  defp compress(f, say, debug) do
    say.("compressing log with gzip: #{f}")

    unless debug or not File.exists?(f) do
      stat = File.stat!(f)
      {:ok, src} = File.open(f, [:read, :binary])
      {:ok, dst} = File.open(f <> ".gz", [:write, :binary])

      try do
        Gzip.compress(Gzip.reader(src), &IO.binwrite(dst, &1), name: Path.basename(f))
      after
        File.close(src)
        File.close(dst)
      end

      File.chmod(f <> ".gz", Bitwise.band(stat.mode, 0o7777))
      File.touch(f <> ".gz", stat.mtime)
      File.rm!(f)
    end
  end

  defp create_new(_f, nil, _say, _debug), do: :ok

  defp create_new(f, %{mode: mode}, say, debug) do
    say.("creating new #{f}#{if mode, do: " mode = 0#{Integer.to_string(mode, 8)}", else: ""}")

    unless debug do
      File.write!(f, "")
      if mode, do: File.chmod!(f, mode)
    end
  end

  # dateext: the newest `rotate` kept (and none older than maxage)
  defp prune(newest_first, o, now, say, debug) do
    {keep, drop} = Enum.split(newest_first, max(o.rotate, 0))
    Enum.each(drop, &remove(&1, say, debug))
    if o.maxage, do: prune_age(keep, o.maxage, now, say, debug)
  end

  defp prune_age(files, days, now, say, debug) do
    cutoff = NaiveDateTime.add(now, -days * 86_400, :second)

    for f <- files, {:ok, %{mtime: m}} <- [File.stat(f)], {:ok, t} <- [NaiveDateTime.from_erl(m)], NaiveDateTime.compare(t, cutoff) == :lt do
      remove(f, say, debug)
    end
  end

  defp glob_escape(s), do: String.replace(s, ~r/([*?\[\]{}])/, "\\\\\\1")

  @doc false
  def strftime(format, t) do
    Regex.replace(~r/%([YmdHMSs%])/, format, fn _, c ->
      case c do
        "Y" -> Integer.to_string(t.year)
        "m" -> pad(t.month)
        "d" -> pad(t.day)
        "H" -> pad(t.hour)
        "M" -> pad(t.minute)
        "S" -> pad(t.second)
        "s" -> t |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_unix() |> Integer.to_string()
        "%" -> "%"
      end
    end)
  end

  defp pad(n), do: n |> Integer.to_string() |> String.pad_leading(2, "0")

end
