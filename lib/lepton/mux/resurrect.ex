defmodule Lepton.Mux.Resurrect do
  @moduledoc """
  tmux sessions that come back after a reboot, as tmux-resurrect and
  tmux-continuum make them do (Lepton's tmux has them built in).

  Each session saves itself to
  `~/.local/share/tmux/resurrect/NAME.json`: its windows (names,
  layouts, which one is active), each pane's folder, the program its
  shell was running (when it's one worth running again: `le`, `man`,
  `less`, `top` ... and `@resurrect-processes`) and what it showed (its
  last #{2000} lines; `@resurrect-capture-pane-contents 'off'` leaves
  them out). It saves when its windows or panes change, every minute
  when something else did, and at power-off (`save_all/0`). Ending a
  session (`exit` in its last pane, `kill-session`, `kill-server`)
  removes its file: only a session cut off (by a reboot, a crash) is
  kept.

  The next `tmux` command brings those back (`restore/1`), unless
  `@continuum-restore` is `'off'`; `prefix C-r` restores, `prefix C-s`
  saves, as with tmux-resurrect.
  """

  @lines 2000
  @version 1
  # tmux-resurrect's list, and Lepton's editor and programs
  @processes ~w(vi vim nvim emacs le man less more tail top htop irssi weechat mutt irc)

  def max_lines, do: @lines

  @doc "Where `home`'s sessions are saved."
  def dir(home), do: Path.join(home, ".local/share/tmux/resurrect")

  defp file(home, name), do: Path.join(dir(home), URI.encode_www_form(name) <> ".json")

  # -- saving ---------------------------------------------------------------------------------

  @doc """
  A session's state (`Lepton.Mux.Server`'s) as JSON-able data. `pane_info`
  gives a pane's `%{cwd:, fg:}` (its shell's, `Lepton.Proc`).
  """
  def snapshot(st, pane_info \\ &proc_info/1) do
    opts = st.cfg.options
    contents? = opts["@resurrect-capture-pane-contents"] != "off"
    keep = processes(opts["@resurrect-processes"])

    windows =
      for w <- st.windows |> Map.values() |> Enum.sort_by(& &1.index) do
        %{"index" => w.index, "name" => w.name, "auto_name" => w.auto_name, "active_pane" => w.active, "zoomed" => w.zoomed, "layout" => encode_layout(w.layout), "active" => w.id == st.active, "last" => w.id == st.last}
      end

    panes =
      for {id, p} <- st.panes, into: %{} do
        info = pane_info.(p)

        pane = %{
          "cwd" => info[:cwd] || st.ctx.cwd,
          # a pane started with a command (tmux new 'le notes.org') runs it again;
          # a shell's, the program it was running, if it's one to run again
          "command" => p.cmd,
          "run" => if(p.cmd == nil and restorable?(info[:fg], keep), do: info[:fg]),
          "contents" => if(contents?, do: lines(p.screen), else: [])
        }

        {to_string(id), pane}
      end

    %{"version" => @version, "name" => st.name, "user" => st.ctx.user, "saved" => System.os_time(:second), "used" => if(st.clients != %{}, do: System.os_time(:second), else: st.used), "windows" => windows, "panes" => panes}
  end

  defp proc_info(pane) do
    case Lepton.Proc.lookup(pane.lepton_pid) do
      %{cwd: cwd, fg: fg} -> %{cwd: cwd, fg: fg}
      _ -> %{}
    end
  end

  @doc "The programs a shell pane runs again: `@resurrect-processes` (`'false'`: none, `':all:'`: any) adds to tmux-resurrect's."
  def processes(nil), do: @processes
  def processes(opt) do
    case String.trim(opt) do
      "false" -> []
      ":all:" -> :all
      list -> @processes ++ (list |> String.split() |> Enum.map(&(&1 |> String.trim("\"") |> String.trim("'") |> String.trim_leading("~"))))
    end
  end

  def restorable?(nil, _), do: false
  def restorable?(_cmd, :all), do: true

  def restorable?(cmd, keep) do
    case String.split(cmd) do
      [word | _] -> Path.basename(word) in keep
      [] -> false
    end
  end

  @doc "A screen's lines (the main screen's, under a full-screen program), oldest first, the last #{@lines}."
  def lines(screen) do
    grid = case screen.alt do
      {grid, _, _} -> grid
      nil -> screen.grid
    end

    shown = %{screen | grid: grid}
    rows = for y <- 0..(screen.rows - 1)//1, do: Lepton.Screen.row_text(shown, y)
    rows = rows |> Enum.reverse() |> Enum.drop_while(&(&1 == "")) |> Enum.reverse()
    sb = screen.scrollback |> Enum.take(@lines) |> Enum.reverse()
    Enum.take(sb ++ rows, -@lines)
  end

  defp encode_layout({:pane, id}), do: %{"pane" => id}
  defp encode_layout({:split, dir, children}), do: %{"split" => to_string(dir), "children" => Enum.map(children, fn {t, w} -> [encode_layout(t), w] end)}

  @doc false
  def decode_layout(%{"pane" => id}, ids), do: {:pane, Map.fetch!(ids, id)}
  def decode_layout(%{"split" => dir, "children" => ch}, ids) when dir in ["h", "v"], do: {:split, String.to_existing_atom(dir), Enum.map(ch, fn [t, w] -> {decode_layout(t, ids), w} end)}

  @doc "Write a session's snapshot (`data`) for `ctx`'s user, unless it's what was written last (`last`). Returns what's there now."
  def save(ctx, data, last \\ nil) do
    # (when it was saved or last used alone isn't a change)
    text = JSON.encode!(Map.drop(data, ["saved", "used"]))

    if text == last or frozen?() do
      last
    else
      home = Lepton.Ctx.home(ctx)
      path = file(home, data["name"])
      Lepton.Users.own_new(ctx, dir(home), fn -> File.mkdir_p!(dir(home)) end)
      tmp = path <> ".tmp"
      File.write!(tmp, JSON.encode!(data))
      File.rename!(tmp, path)
      Lepton.Users.own(ctx, path)
      text
    end
  rescue
    # (not saved, this time: a full disk, a read-only one; the session carries on)
    _ -> last
  end

  @doc "Forget session `name` (ended on purpose)."
  def forget(ctx, name) do
    unless frozen?(), do: File.rm(file(Lepton.Ctx.home(ctx), name))
    :ok
  end

  @doc "At power-off: every session saved as it is now, and nothing changed after (their shells ending as the machine goes down don't end them)."
  def save_all do
    for {_, pid} <- Lepton.Mux.sessions() do
      try do
        Lepton.Mux.Server.save(pid)
      catch
        :exit, _ -> :ok
      end
    end

    :persistent_term.put({__MODULE__, :frozen}, true)
    :ok
  end

  defp frozen?, do: :persistent_term.get({__MODULE__, :frozen}, false)

  # -- restoring -------------------------------------------------------------------------------

  @doc "The sessions saved for `home`, most recently used first."
  def saved(home) do
    case File.ls(dir(home)) do
      {:ok, names} ->
        for n <- names, String.ends_with?(n, ".json"), {:ok, text} <- [File.read(Path.join(dir(home), n))], {:ok, %{"version" => @version, "name" => _, "windows" => [_ | _]} = d} <- [JSON.decode(text)] do
          d
        end
        |> Enum.sort_by(&(-(&1["used"] || &1["saved"] || 0)))

      _ ->
        []
    end
  end

  @doc """
  Bring back `ctx`'s user's saved sessions that aren't running (each
  started detached, its panes in their folders). Returns their names, the
  most recently used first.
  """
  def restore(ctx) do
    for data <- saved(Lepton.Ctx.home(ctx)), reduce: [] do
      acc ->
        name = data["name"]

        case Lepton.Mux.find(name) do
          nil ->
            start(ctx, name, data)
            acc ++ [name]

          pid ->
            # (another user's session has the name: this one comes back as another)
            if Lepton.Mux.Server.user(pid) == ctx.user do
              acc
            else
              new = Lepton.Mux.next_name()
              forget(ctx, name)
              start(ctx, new, data)
              acc ++ [new]
            end
        end
    end
  end

  defp start(ctx, name, data) do
    size = try do
      Lepton.TTY.size(ctx.tty)
    catch
      _, _ -> {24, 80}
    end

    DynamicSupervisor.start_child(Lepton.SessionSupervisor, {Lepton.Mux.Server, name: name, ctx: ctx, size: size, restore: data})
  end

  @doc "Whether the next tmux command restores (`@continuum-restore`, on unless `'off'`)."
  def auto?(cfg), do: cfg.options["@continuum-restore"] != "off"
end
