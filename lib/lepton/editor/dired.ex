defmodule Lepton.Editor.Dired do
  @moduledoc """
  Dired in `le`: a folder as a buffer (`le FOLDER`, `:e FOLDER`, `SPC f j`).

  Each line is a file: its mark, size, date and name. The keys (evil
  style, as in Spacemacs; `?` lists them):

    * `RET` (or a double click) opens the file or folder, `-` goes up;
    * `d` flags the file for deletion, `x` deletes the flagged ones (after
      asking), `D` deletes the marked ones (or this one) now;
    * `m` marks, `u` unmarks, `U` unmarks all; `% m` marks the names a
      regular expression matches, `% d` flags them;
    * `R` moves or renames the marked files (or this one), `C` copies
      them: to a name, or into a folder;
    * `+` makes a folder;
    * `i` (or `C-x C-q`) edits the names in place, as wdired does: change
      them, then `C-c C-c` (`, c`, `:w`) renames, `C-c C-k` (`, k`) cancels;
    * `s` sorts by name, size or date (newest first), in turn;
    * `g r` reads the folder again, `q` closes it.

  Marks are kept by name in the buffer's meta (`marks`: `"*"` marked,
  `"D"` flagged); the lines are made again from the folder each time.
  """

  alias Lepton.Editor
  alias Lepton.Editor.Buffer

  # Where the name starts on a line: "* " mark, size (6), date (16).
  @name_col 26
  @sorts [:name, :size, :date]

  def name_col, do: @name_col

  @keys [
    {"RET", "open the file or folder (a double click too)"},
    {"-", "up to the parent folder"},
    {"d", "flag for deletion"},
    {"x", "delete the flagged files (asks first)"},
    {"D", "delete the marked files, or this one, now (asks first)"},
    {"m", "mark"},
    {"u", "unmark"},
    {"U", "unmark all"},
    {"% m", "mark the names a regexp matches"},
    {"% d", "flag the names a regexp matches for deletion"},
    {"R", "move or rename the marked files (or this one)"},
    {"C", "copy the marked files (or this one)"},
    {"+", "make a folder"},
    {"i, C-x C-q", "edit names in place; C-c C-c renames, C-c C-k cancels"},
    {"s", "sort by name, size, date (in turn)"},
    {"g r", "read the folder again"},
    {"q", "close"},
    {"?", "this list"}
  ]

  @doc "The keys, for `?` and the manual: `[{keys, what}]`."
  def keys, do: @keys

  # -- the buffer -----------------------------------------------------------------------------------

  @doc "A dired buffer for `dir` (`opts`: `:id`, `:sort`, `:marks`, `:cursor`)."
  def buffer(dir, opts \\ []) do
    sort = opts[:sort] || :name
    entries = entries(dir, sort)
    marks = Map.take(opts[:marks] || %{}, Enum.map(entries, & &1.name))
    meta = %{dir: dir, sort: sort, marks: marks, entries: entries, cursor: opts[:cursor] || {2, @name_col}}

    Buffer.new(Path.basename(dir) <> "/", text(dir, sort, entries, marks),
      id: opts[:id],
      kind: :dired,
      mode: "Dired",
      meta: meta,
      path: dir,
      read_only: true
    )
  end

  defp entries(dir, sort) do
    names =
      case File.ls(dir) do
        {:ok, names} -> names
        _ -> []
      end

    entries =
      for name <- names do
        path = Path.join(dir, name)

        case File.stat(path, time: :local) do
          {:ok, s} -> %{name: name, dir?: s.type == :directory, size: s.size, mtime: s.mtime}
          # (a dangling link)
          _ -> %{name: name, dir?: false, size: 0, mtime: {{1970, 1, 1}, {0, 0, 0}}}
        end
      end

    case sort do
      :name -> Enum.sort_by(entries, &{not &1.dir?, String.downcase(&1.name), &1.name})
      :size -> Enum.sort_by(entries, &{-&1.size, &1.name})
      :date -> Enum.sort_by(entries, &{&1.mtime, &1.name}, :desc)
    end
  end

  defp text(dir, sort, entries, marks) do
    head = "  #{dir}: (sorted by #{sort})"
    parent = "  " <> String.duplicate(" ", @name_col - 2) <> "../"
    Enum.join([head, parent | Enum.map(entries, &line(&1, marks))], "\n")
  end

  defp line(e, marks) do
    mark = Map.get(marks, e.name, " ")
    size = if e.dir?, do: "-", else: human(e.size)
    {{y, mo, d}, {h, mi, _}} = e.mtime
    date = :io_lib.format("~4..0B-~2..0B-~2..0B ~2..0B:~2..0B", [y, mo, d, h, mi]) |> IO.iodata_to_binary()
    "#{mark} #{String.pad_leading(size, 6)} #{date} " <> e.name <> if(e.dir?, do: "/", else: "")
  end

  @doc false
  def human(n) when n < 1024, do: Integer.to_string(n)

  def human(n) do
    {v, unit} = Enum.reduce_while(["K", "M", "G", "T"], n / 1024, fn u, v -> if v < 1024, do: {:halt, {v, u}}, else: {:cont, v / 1024} end) |> then(fn
      {v, u} -> {v, u}
      v -> {v, "P"}
    end)

    if v < 10, do: :erlang.float_to_binary(v, decimals: 1) <> unit, else: "#{round(v)}#{unit}"
  end

  @doc "The entry on line `l` (nil on the heading, `:parent` on `../`)."
  def entry_at(b, l) do
    cond do
      l == 0 -> nil
      l == 1 -> :parent
      true -> Enum.at(b.meta.entries, l - 2)
    end
  end

  # Read the folder again, keeping the marks, the sort and the cursor's line
  # (or `on`: the name to put the cursor on).
  def refresh(st, on \\ nil) do
    b = Editor.buf(st)
    {l, _} = Editor.api(st, :cursor, nil)
    nb = buffer(b.meta.dir, id: b.id, sort: b.meta.sort, marks: b.meta.marks)
    line = if on, do: line_of(nb, on) || l, else: l
    st |> Editor.api(:put_buf, nb) |> Editor.api(:set_cursor, {min(line, Buffer.line_count(nb) - 1), @name_col})
  end

  defp line_of(b, name), do: Enum.find_index(b.meta.entries, &(&1.name == name)) |> then(&(&1 && &1 + 2))

  defp put_marks(st, marks) do
    b = Editor.buf(st)
    st |> Editor.api(:put_buf, %{b | meta: %{b.meta | marks: marks}}) |> refresh()
  end

  # -- keys -----------------------------------------------------------------------------------------

  @doc "A dired key's action on `st`."
  def action(st, action) do
    b = Editor.buf(st)
    {l, _} = Editor.api(st, :cursor, nil)

    case action do
      :special_open -> open(st, entry_at(b, l))
      :dired_up -> up(st)
      :special_refresh -> refresh(st) |> Editor.api(:msg, "Read #{b.meta.dir} again")
      :dired_flag -> mark_line(st, "D")
      :dired_mark -> mark_line(st, "*")
      :dired_unmark -> mark_line(st, nil)
      :dired_unmark_all -> put_marks(st, %{}) |> Editor.api(:msg, "Unmarked all")
      :dired_mark_regexp -> Editor.api(st, :prompt, {{:call, &mark_regexp(&1, &2, "*")}, "Mark (regexp): ", ""})
      :dired_flag_regexp -> Editor.api(st, :prompt, {{:call, &mark_regexp(&1, &2, "D")}, "Flag for deletion (regexp): ", ""})
      :dired_execute -> execute(st)
      :dired_delete -> delete_now(st)
      :dired_rename -> transfer(st, :move)
      :dired_copy -> transfer(st, :copy)
      :dired_mkdir -> Editor.api(st, :prompt, {{:call, &mkdir/2}, "Create folder: ", ""})
      :dired_sort -> sort(st)
      :dired_wdired -> wdired(st)
      :dired_help -> help(st)
    end
  end

  defp open(st, nil), do: st
  defp open(st, :parent), do: up(st)
  defp open(st, e), do: Editor.api(st, :visit, Path.join(Editor.buf(st).meta.dir, e.name))

  # Up a folder, with the cursor on the one left.
  defp up(st) do
    dir = Editor.buf(st).meta.dir
    st = Editor.api(st, :visit, Path.dirname(dir))
    b = Editor.buf(st)

    case b.kind == :dired && line_of(b, Path.basename(dir)) do
      l when is_integer(l) -> Editor.api(st, :set_cursor, {l, @name_col})
      _ -> st
    end
  end

  # Mark this line (`nil`: unmark), and down to the next.
  defp mark_line(st, mark) do
    b = Editor.buf(st)
    {l, _} = Editor.api(st, :cursor, nil)

    case entry_at(b, l) do
      %{name: name} ->
        marks = if mark, do: Map.put(b.meta.marks, name, mark), else: Map.delete(b.meta.marks, name)
        st |> put_marks(marks) |> Editor.api(:set_cursor, {min(l + 1, Buffer.line_count(b) - 1), @name_col})

      _ ->
        Editor.api(st, :set_cursor, {min(l + 1, Buffer.line_count(b) - 1), @name_col})
    end
  end

  defp mark_regexp(st, "", _mark), do: st

  defp mark_regexp(st, text, mark) do
    case Regex.compile(text, "u") do
      {:ok, re} ->
        b = Editor.buf(st)
        hits = for e <- b.meta.entries, Regex.match?(re, e.name), do: e.name
        marks = Enum.reduce(hits, b.meta.marks, &Map.put(&2, &1, mark))
        what = if mark == "D", do: "flagged for deletion", else: "marked"
        st |> put_marks(marks) |> Editor.api(:msg, "#{length(hits)} #{plural(length(hits), "file")} #{what}")

      {:error, {why, _}} ->
        Editor.api(st, :error, "Invalid regexp: #{why}")
    end
  end

  # The files an operation works on: the marked ones, else the one here.
  defp targets(st) do
    b = Editor.buf(st)
    {l, _} = Editor.api(st, :cursor, nil)

    case for(e <- b.meta.entries, b.meta.marks[e.name] == "*", do: e.name) do
      [] ->
        case entry_at(b, l) do
          %{name: name} -> [name]
          _ -> []
        end

      marked ->
        marked
    end
  end

  defp execute(st) do
    b = Editor.buf(st)
    flagged = for e <- b.meta.entries, b.meta.marks[e.name] == "D", do: e.name

    if flagged == [] do
      Editor.api(st, :msg, "(No deletions requested: d flags a file)")
    else
      confirm_delete(st, flagged)
    end
  end

  defp delete_now(st) do
    case targets(st) do
      [] -> st
      names -> confirm_delete(st, names)
    end
  end

  defp confirm_delete(st, names) do
    dir = Editor.buf(st).meta.dir
    folders = Enum.count(names, &File.dir?(Path.join(dir, &1)))
    what = if length(names) == 1, do: hd(names), else: "#{length(names)} files"
    also = if folders > 0, do: " (#{folders} #{plural(folders, "folder")}, with everything in #{if folders == 1, do: "it", else: "them"})", else: ""

    Editor.api(st, :prompt, {{:confirm, fn st, answer -> if answer == "y", do: delete(st, names), else: Editor.api(st, :msg, "Nothing deleted") end},
     "Delete #{what}#{also}? (y or n) ", ""})
  end

  defp delete(st, names) do
    dir = Editor.buf(st).meta.dir

    {done, failed} =
      Enum.split_with(names, fn name ->
        path = Path.join(dir, name)
        result = if File.dir?(path) and not symlink?(path), do: File.rm_rf(path), else: File.rm(path)
        match?({:ok, _}, result) or result == :ok
      end)

    st = Enum.reduce(done, st, &forget_buffers(&2, Path.join(dir, &1)))
    b = Editor.buf(st)
    st = Editor.api(st, :put_buf, %{b | meta: %{b.meta | marks: Map.drop(b.meta.marks, done)}}) |> refresh()
    msg = "Deleted #{length(done)} #{plural(length(done), "file")}"
    if failed == [], do: Editor.api(st, :msg, msg), else: Editor.api(st, :error, msg <> "; couldn't delete #{Enum.join(failed, ", ")}")
  end

  defp symlink?(path), do: match?({:ok, %{type: :symlink}}, File.lstat(path))

  # Buffers showing a deleted file (or one in a deleted folder) close,
  # unless they have changes.
  defp forget_buffers(st, path) do
    st.buffers
    |> Map.values()
    |> Enum.filter(&(&1.kind == :file and &1.path != nil and under?(&1.path, path) and not &1.modified))
    |> Enum.reduce(st, &Editor.api(&2, :kill_buffer, &1.id))
  end

  defp under?(p, dir), do: p == dir or String.starts_with?(p, dir <> "/")

  # R and C: where to, then move (rename) or copy.
  defp transfer(st, how) do
    b = Editor.buf(st)
    verb = if how == :move, do: "Move", else: "Copy"

    case targets(st) do
      [] ->
        st

      [one] ->
        initial = Lepton.Ctx.tildify(st.ctx, Path.join(b.meta.dir, one))
        Editor.api(st, :prompt, {{:call, &do_transfer(&1, &2, how, [one])}, "#{if how == :move, do: "Rename or move", else: "Copy"} #{one} to: ", initial})

      many ->
        initial = Lepton.Ctx.tildify(st.ctx, b.meta.dir) <> "/"
        Editor.api(st, :prompt, {{:call, &do_transfer(&1, &2, how, many)}, "#{verb} #{length(many)} files into: ", initial})
    end
  end

  defp do_transfer(st, "", _how, _names), do: st

  defp do_transfer(st, text, how, names) do
    b = Editor.buf(st)
    dest = expand(st, text, b.meta.dir)
    into? = File.dir?(dest) or String.ends_with?(text, "/") or length(names) > 1

    cond do
      into? and not File.dir?(dest) and length(names) > 1 ->
        Editor.api(st, :error, "No such folder: #{text}")

      true ->
        if into?, do: File.mkdir_p(dest)

        results =
          for name <- names do
            from = Path.join(b.meta.dir, name)
            to = if into?, do: Path.join(dest, name), else: dest

            cond do
              from == to -> {name, {:error, "the same file"}}
              under?(to, from) -> {name, {:error, "into itself"}}
              File.exists?(to) and not (how == :copy and File.dir?(from)) -> {name, {:error, "#{Path.basename(to)} is already there"}}
              true -> {name, if(how == :move, do: move(from, to), else: copy(from, to)), from, to}
            end
          end

        st = Enum.reduce(results, st, fn
          {_name, :ok, from, to}, st when how == :move -> follow_buffers(st, from, to)
          _, st -> st
        end)

        moved = for {name, :ok, _, _} <- results, do: name
        failed = for {name, {:error, why}} <- results, do: "#{name}: #{why}"
        failed = failed ++ for({name, {:error, why}, _, _} <- results, do: "#{name}: #{why}")
        b = Editor.buf(st)
        st = Editor.api(st, :put_buf, %{b | meta: %{b.meta | marks: Map.drop(b.meta.marks, moved)}})
        on = if how == :move and not into? and length(moved) == 1 and Path.dirname(dest) == b.meta.dir, do: Path.basename(dest), else: nil
        st = refresh(st, on)
        verb = if how == :move, do: "Moved", else: "Copied"
        msg = "#{verb} #{length(moved)} #{plural(length(moved), "file")}" <> if(length(moved) == 1 and length(names) == 1, do: " to #{Lepton.Ctx.tildify(st.ctx, if(into?, do: Path.join(dest, hd(names)), else: dest))}", else: "")
        if failed == [], do: Editor.api(st, :msg, msg), else: Editor.api(st, :error, msg <> "; " <> Enum.join(failed, "; "))
    end
  end

  # (across file systems, a rename can't: copied, then the original deleted)
  defp move(from, to) do
    case File.rename(from, to) do
      :ok ->
        :ok

      {:error, :exdev} ->
        with :ok <- copy(from, to), {:ok, _} <- File.rm_rf(from), do: :ok

      {:error, why} ->
        {:error, :file.format_error(why) |> to_string()}
    end
  end

  defp copy(from, to) do
    result = if File.dir?(from), do: File.cp_r(from, to), else: File.cp(from, to)

    case result do
      :ok -> :ok
      {:ok, _} -> :ok
      {:error, why} -> {:error, :file.format_error(why) |> to_string()}
      {:error, why, _} -> {:error, :file.format_error(why) |> to_string()}
    end
  end

  # Buffers showing a moved file (or one in a moved folder) follow it.
  defp follow_buffers(st, from, to) do
    st.buffers
    |> Map.values()
    |> Enum.filter(&(&1.kind == :file and &1.path != nil and under?(&1.path, from)))
    |> Enum.reduce(st, fn b, st ->
      path = to <> String.replace_prefix(b.path, from, "")
      Editor.api(st, :put_buf, %{b | path: path, name: Path.basename(path)})
    end)
  end

  defp mkdir(st, ""), do: st

  defp mkdir(st, text) do
    dir = Editor.buf(st).meta.dir
    path = expand(st, text, dir)

    case File.mkdir_p(path) do
      :ok ->
        on = if Path.dirname(path) == dir, do: Path.basename(path), else: nil
        st |> refresh(on) |> Editor.api(:msg, "Created #{Lepton.Ctx.tildify(st.ctx, path)}")

      {:error, why} ->
        Editor.api(st, :error, "Can't create #{text}: #{:file.format_error(why)}")
    end
  end

  defp expand(st, text, dir) do
    home = Lepton.Ctx.home(st.ctx)

    cond do
      text == "~" -> home
      String.starts_with?(text, "~/") -> Path.join(home, String.slice(text, 2..-1//1))
      true -> Path.expand(text, dir)
    end
  end

  defp sort(st) do
    b = Editor.buf(st)
    next = Enum.at(@sorts, rem(Enum.find_index(@sorts, &(&1 == b.meta.sort)) + 1, length(@sorts)))
    {l, _} = Editor.api(st, :cursor, nil)
    on = case entry_at(b, l) do
      %{name: n} -> n
      _ -> nil
    end

    st
    |> Editor.api(:put_buf, %{b | meta: %{b.meta | sort: next}})
    |> refresh(on)
    |> Editor.api(:msg, "Sorted by #{next}#{if next == :date, do: " (newest first)", else: if(next == :size, do: " (biggest first)", else: "")}")
  end

  defp help(st) do
    width = @keys |> Enum.map(&String.length(elem(&1, 0))) |> Enum.max()
    lines = ["Dired keys (q closes this):", ""] ++ Enum.map(@keys, fn {k, what} -> "  " <> String.pad_trailing(k, width + 2) <> what end)
    Editor.special_buffer(st, "*Dired keys*", :help, Enum.join(lines, "\n"))
  end

  # -- wdired ---------------------------------------------------------------------------------------

  # The names become editable text; the rest of the line stays as it is.
  defp wdired(st) do
    b = Editor.buf(st)
    st = Editor.api(st, :put_buf, %{b | kind: :wdired, read_only: false, mode: "Wdired"})
    {l, _} = Editor.api(st, :cursor, nil)

    st
    |> Editor.api(:set_cursor, {max(l, 2), @name_col})
    |> Editor.api(:msg, "Edit the names, then C-c C-c (or , c or :w) to rename; C-c C-k (or , k) cancels")
  end

  @doc "wdired's `C-c C-c`: rename the files whose names were changed."
  def wdired_finish(st) do
    b = Editor.buf(st)
    lines = for l <- 0..(Buffer.line_count(b) - 1), do: Buffer.line(b, l)

    if length(lines) != length(b.meta.entries) + 2 do
      Editor.api(st, :error, "Lines were added or removed: change only the names (C-c C-k cancels)")
    else
      changes =
        for {e, line} <- Enum.zip(b.meta.entries, Enum.drop(lines, 2)),
            new = line |> String.slice(@name_col..-1//1) |> String.trim() |> String.trim_trailing("/"),
            new != e.name,
            do: {e.name, new}

      cond do
        Enum.any?(changes, fn {_, new} -> new == "" end) ->
          Editor.api(st, :error, "A name was left empty (C-c C-k cancels)")

        true ->
          {done, failed} = rename_all(b.meta.dir, changes)
          st = Enum.reduce(done, st, fn {from, to}, st -> follow_buffers(st, Path.join(b.meta.dir, from), Path.expand(to, b.meta.dir)) end)
          marks = Map.drop(b.meta.marks, Enum.map(done, &elem(&1, 0)))
          st = Editor.api(st, :put_buf, %{b | kind: :dired, read_only: true, mode: "Dired", modified: false, meta: %{b.meta | marks: marks}}) |> refresh()
          msg = if changes == [], do: "(No changes to the names)", else: "Renamed #{length(done)} #{plural(length(done), "file")}"
          if failed == [], do: Editor.api(st, :msg, msg), else: Editor.api(st, :error, msg <> "; " <> Enum.join(failed, "; "))
      end
    end
  end

  @doc "wdired's `C-c C-k`: the names as they were."
  def wdired_cancel(st) do
    b = Editor.buf(st)
    st |> Editor.api(:put_buf, %{b | kind: :dired, read_only: true, mode: "Dired", modified: false}) |> refresh() |> Editor.api(:msg, "Renaming canceled")
  end

  # Through temporary names first, so names can be swapped (a -> b, b -> a).
  defp rename_all(dir, changes) do
    staged =
      for {{from, to}, i} <- Enum.with_index(changes) do
        tmp = Path.join(dir, ".wdired-#{System.unique_integer([:positive])}-#{i}")
        target = Path.expand(to, dir)

        cond do
          File.exists?(target) and not Enum.any?(changes, fn {f, _} -> Path.join(dir, f) == target end) ->
            {:error, from, "#{to} is already there"}

          true ->
            case File.rename(Path.join(dir, from), tmp) do
              :ok -> {:ok, from, to, tmp}
              {:error, why} -> {:error, from, to_string(:file.format_error(why))}
            end
        end
      end

    results =
      for s <- staged do
        case s do
          {:ok, from, to, tmp} ->
            target = Path.expand(to, dir)
            File.mkdir_p(Path.dirname(target))

            case File.rename(tmp, target) do
              :ok -> {:ok, {from, to}}
              {:error, why} -> File.rename(tmp, Path.join(dir, from)) && {:error, "#{from}: #{:file.format_error(why)}"}
            end

          {:error, from, why} ->
            {:error, "#{from}: #{why}"}
        end
      end

    {for({:ok, c} <- results, do: c), for({:error, m} <- results, do: m)}
  end

  defp plural(1, word), do: word
  defp plural(_, word), do: word <> "s"
end
