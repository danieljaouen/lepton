defmodule Lepton.FileBrowser do
  @moduledoc """
  The folder view of the Media Player (`play`) and SNES (`snes`): the
  folders and the files it can open in one folder, `..` first. Enter (or
  a double click) opens a folder or a file, Backspace goes up, a click
  selects, the wheel moves; `/` finds a file anywhere below with
  `Lepton.Fzf`, typing parts of its path. `q` quits.

  With `:multi`, files can be marked, in this folder and others: Space
  (or Insert, or a right click) marks the one selected, `a` all of this
  folder's, Esc unmarks them all; Enter on a file then opens just those,
  in the order they were marked (on a folder, it still opens it, to mark
  more there).
  """

  alias Lepton.{Ctx, Fzf, ListMouse, TTY}

  @doc """
  Browse from `dir` on the terminal. Options:

    * `:title` - the name at the top;
    * `:entries` - `fn dir -> [{:dir, name} | {:file, name}]`, what a folder shows;
    * `:only` - `fn name -> bool`, the files `/` finds;
    * `:open` - `fn dir, paths -> message | nil`: the file chosen first
      (and the ones after it in its folder, or those marked);
    * `:multi` - whether files can be marked (and Tab marks several in `/`);
    * `:verb` - what Enter does to the marked ones, for the keys line ("plays");
    * `:pick` - choose files and return them, `{:ok, paths}` (Enter: the
      file selected alone, or those marked), or `:cancel`, instead of
      calling `:open`; the terminal stays in the mode it was in;
    * `:screen` - `:shared`: already on the alternate screen (a pick from
      inside another browser), so it doesn't switch to it and back;
    * `:jumps` - `%{key => {dir, message}}`: a key that goes to a folder
      (the message when it doesn't exist);
    * `:foot`, `:empty` - the keys line, and what an empty folder says.
  """
  def run(ctx, dir, opts) do
    tty = ctx.tty
    opts = Map.new(opts)
    shared = opts[:screen] == :shared
    if !opts[:pick], do: TTY.set_mode(tty, :raw)
    TTY.write(tty, if(shared, do: "", else: "\e[?1049h") <> "\e[?25l" <> ListMouse.on())

    try do
      browse(ctx, tty, %{dir: dir, sel: 0, top: 0, message: nil, last: nil, marks: []}, opts)
    after
      if !shared, do: TTY.write(tty, ListMouse.off() <> "\e[0m\e[?25h\e[?1049l")
      if !opts[:pick], do: TTY.set_mode(tty, :cooked)
    end
  end

  @doc false
  def list(dir, opts), do: [{:dir, ".."} | opts.entries.(dir)]

  defp browse(ctx, tty, st, opts) do
    {rows, cols} = TTY.size(tty)
    list = list(st.dir, opts)
    n = length(list)
    sel = st.sel |> max(0) |> min(n - 1)
    height = max(rows - 4, 1)
    st = %{st | sel: sel, top: ListMouse.top(sel, st.top, height)}

    head = "\e[1m #{opts.title}\e[0m  #{Ctx.tildify(ctx, st.dir)}"
    multi = opts[:multi] == true

    body =
      for {{kind, name} = entry, i} <- list |> Enum.with_index() |> Enum.slice(st.top, height) do
        mark = cond do
          not multi -> ""
          marked?(st, entry) -> "✓ "
          true -> "  "
        end

        label = mark <> ((if kind == :dir, do: name <> "/", else: name) |> Lepton.Width.cut(cols - 3 - String.length(mark)))
        if i == sel, do: "\e[7m #{Lepton.Width.pad(label, cols - 2)}\e[0m", else: " #{label}"
      end

    none = if n == 1 && opts[:empty], do: ["", " " <> opts.empty], else: []
    foot = st.message || foot(st, opts)
    screen = [head, "" | body ++ none] ++ List.duplicate("", max(height - length(body) - length(none), 0)) ++ ["\e[2m" <> String.slice(foot, 0, cols) <> "\e[0m"]
    TTY.write(tty, ["\e[H\e[2J", Enum.join(screen, "\r\n")])

    st = %{st | message: nil}
    view = %{first: 2, height: height, top: st.top, n: n}
    jumps = opts[:jumps] || %{}

    case TTY.read_key(tty) do
      k when is_map_key(jumps, k) ->
        {to, missing} = Map.fetch!(jumps, k)
        st = if File.dir?(to), do: %{st | dir: to, sel: 0, top: 0, last: nil}, else: %{st | message: missing}
        browse(ctx, tty, st, opts)

      "ESC" when st.marks != [] -> browse(ctx, tty, %{st | marks: []}, opts)
      k when k in ["q", "ESC", "C-c"] -> if opts[:pick], do: :cancel, else: 0
      k when k in ["<down>", "j", "C-n"] -> browse(ctx, tty, %{st | sel: sel + 1}, opts)
      k when k in ["<up>", "k", "C-p"] -> browse(ctx, tty, %{st | sel: sel - 1}, opts)
      k when k in ["<next>", "C-v"] -> browse(ctx, tty, %{st | sel: sel + height}, opts)
      k when k in ["<prior>", "M-v"] -> browse(ctx, tty, %{st | sel: sel - height}, opts)
      k when k in ["<home>", "g"] -> browse(ctx, tty, %{st | sel: 0}, opts)
      k when k in ["<end>", "G"] -> browse(ctx, tty, %{st | sel: n - 1}, opts)
      k when k in ["DEL", "h", "<left>"] -> browse(ctx, tty, up(st, opts), opts)
      k when k in ["RET", "l", "<right>"] -> open(ctx, tty, st, list, sel, opts)
      k when k in ["/", "C-t"] -> find(ctx, tty, st, opts)
      k when multi and k in [" ", "SPC", "<insert>"] -> browse(ctx, tty, %{toggle(st, Enum.at(list, sel)) | sel: sel + 1}, opts)
      "a" when multi -> browse(ctx, tty, mark_all(st, list), opts)
      # (a right click, or Ctrl and a click: mark that one)
      {:mouse, :press, button, _, row, mods} when multi and (button == :right or (button == :left and mods == "C-")) ->
        i = st.top + row - 2
        st = if row >= 2 and row < 2 + height and i < n, do: %{toggle(st, Enum.at(list, i)) | sel: i}, else: st
        browse(ctx, tty, st, opts)

      {:mouse, _, _, _, _, _} = m ->
        case ListMouse.action(m, view, st.last) do
          {:select, i, last} -> browse(ctx, tty, %{st | sel: i, last: last}, opts)
          {:open, i} -> open(ctx, tty, %{st | sel: i, last: nil}, list, i, opts)
          {:move, d} -> browse(ctx, tty, %{st | sel: sel + d}, opts)
          :none -> browse(ctx, tty, st, opts)
        end

      _ -> browse(ctx, tty, st, opts)
    end
  end

  defp foot(%{marks: []}, opts), do: opts[:foot] || "Enter: open   /: find   Backspace: up   q: quit"

  defp foot(st, opts) do
    "#{length(st.marks)} marked: Enter #{opts[:verb] || "opens"} them   Space: mark or unmark   a: all here   Esc: unmark all"
  end

  defp marked?(st, {:file, name}), do: Path.join(st.dir, name) in st.marks
  defp marked?(_st, _), do: false

  # Mark a file, or unmark it (a folder: nothing).
  defp toggle(st, {:file, name}) do
    path = Path.join(st.dir, name)
    %{st | marks: if(path in st.marks, do: List.delete(st.marks, path), else: st.marks ++ [path])}
  end

  defp toggle(st, _), do: st

  # `a`: all the files here (all marked already: unmarked).
  defp mark_all(st, list) do
    here = for {:file, f} <- list, do: Path.join(st.dir, f)

    if here != [] and Enum.all?(here, &(&1 in st.marks)),
      do: %{st | marks: st.marks -- here},
      else: %{st | marks: st.marks ++ Enum.reject(here, &(&1 in st.marks))}
  end

  # Up a folder, the one left selected.
  defp up(st, opts) do
    parent = Path.dirname(st.dir)
    i = Enum.find_index(list(parent, opts), &(&1 == {:dir, Path.basename(st.dir)})) || 0
    %{st | dir: parent, sel: i, top: 0, last: nil, message: nil}
  end

  defp open(ctx, tty, st, list, sel, opts) do
    case Enum.at(list, sel) do
      {:dir, ".."} -> browse(ctx, tty, up(st, opts), opts)
      {:dir, d} -> browse(ctx, tty, %{st | dir: Path.join(st.dir, d), sel: 0, top: 0, last: nil}, opts)
      # (some marked: those; picking: just this one; opening: it and the ones after it)
      {:file, _} when st.marks != [] -> finish(ctx, tty, st, st.marks, opts)

      {:file, f} ->
        paths = if opts[:pick], do: [f], else: for({:file, f} <- Enum.drop(list, sel), do: f)
        finish(ctx, tty, st, Enum.map(paths, &Path.join(st.dir, &1)), opts)
    end
  end

  # These files chosen: picking, returned; otherwise opened, and the marks gone.
  defp finish(_ctx, _tty, _st, paths, %{pick: true}), do: {:ok, paths}

  defp finish(ctx, tty, st, paths, opts) do
    message = opts.open.(st.dir, paths)
    TTY.write(tty, "\e[?25l" <> ListMouse.on())
    browse(ctx, tty, %{st | message: message, marks: []}, opts)
  end

  # `/`: a file anywhere below, by parts of its path; it opens as Enter
  # would in its folder (the ones marked with Tab, just those).
  defp find(ctx, tty, st, opts) do
    walk = [hidden: false, only: opts[:only]]

    case Fzf.select(ctx, {:walk, st.dir, walk}, screen: :shared, multi: opts[:multi] == true, prompt: "Find: ", header: "Type parts of a name; Enter opens#{if opts[:multi], do: ", Tab marks several", else: ""}, Esc goes back") do
      {:ok, [one], _} ->
        path = Path.join(st.dir, one)
        dir = Path.dirname(path)
        list = list(dir, opts)
        i = Enum.find_index(list, &(&1 == {:file, Path.basename(path)})) || 0
        open(ctx, tty, %{st | dir: dir, sel: i, top: 0, last: nil}, list, i, opts)

      {:ok, many, _} ->
        finish(ctx, tty, st, Enum.map(many, &Path.join(st.dir, &1)), opts)

      _ ->
        browse(ctx, tty, st, opts)
    end
  end
end
