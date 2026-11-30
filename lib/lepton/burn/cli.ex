defmodule Lepton.Burn.CLI do
  @moduledoc """
  `burn` (the Desktop's Burn ISO): write an ISO to a USB drive, a step
  at a time: choose the image, then the drive, say yes, and watch it
  being written and checked. Lists take the usual keys (C-n/C-p, j/k,
  arrows), clicks (a double click chooses) and the wheel; `/` (or C-t)
  finds an image anywhere in the home folder with fzf; messages go after
  a few seconds. See `Lepton.Burn` for the writing.
  """

  alias Lepton.{Burn, Ctx, Fzf, ListMouse, StatusMessage, TTY}

  def main(args, ctx) do
    cond do
      ctx.tty == nil ->
        Lepton.IO.err(ctx, "burn: needs a terminal (to write an image without one: dd)")
        2

      true ->
        image = case args do
          [path | _] -> Ctx.path(ctx, path)
          [] -> nil
        end

        run(ctx, image)
    end
  end

  @doc """
  The app on `ctx`'s terminal, `image` (a path) chosen already or nil.
  `opts`: `:drives`, the function listing the drives (`Burn.drives/0`).
  """
  def run(ctx, image, opts \\ []) do
    tty = ctx.tty
    TTY.set_mode(tty, :raw)
    TTY.write(tty, "\e[?1049h\e[?25l" <> ListMouse.on())

    st = %{ctx: ctx, tty: tty, step: :image, images: Burn.images(ctx), sel: 0, top: 0, last: nil, message: nil,
           image: nil, kind: nil, drives: [], drive: nil, job: nil, progress: nil, started: nil, result: nil, quit: false,
           list_drives: opts[:drives] || &Burn.drives/0}

    st = if image && File.regular?(image), do: choose_image(st, image), else: st

    try do
      loop(st)
    after
      if st_job = Process.get(:burn_job), do: Process.exit(st_job, :kill)
      if d = Process.get(:burn_drive), do: Burn.release(d)
      TTY.write(tty, ListMouse.off() <> "\e[0m\e[?25h\e[?1049l")
      TTY.set_mode(tty, :cooked)
    end
  end

  defp loop(%{quit: true}), do: 0

  defp loop(st) do
    st = st |> refresh() |> StatusMessage.expire()
    {view, lines} = draw(st)
    TTY.write(st.tty, ["\e[H\e[2J", Enum.join(lines, "\r\n")])

    key = TTY.read_key(st.tty, 500)
    st = job_messages(st)
    loop(key(st, key, view))
  end

  # (the drives come and go: the list is read again each turn)
  defp refresh(%{step: :drive} = st), do: %{st | drives: st.list_drives.()}
  defp refresh(st), do: st

  defp job_messages(%{job: nil} = st), do: st

  defp job_messages(%{job: {_, job}} = st) do
    receive do
      {:burn_progress, ^job, p} -> job_messages(%{st | progress: p})
      {:burn_done, ^job, result} ->
        Process.delete(:burn_job)
        job_messages(%{st | job: nil, step: :done, result: result})
    after
      0 -> st
    end
  end

  # -- drawing ----------------------------------------------------------------------------------

  defp draw(st) do
    {rows, cols} = TTY.size(st.tty)
    {title, body, foot, view} = screen(st, rows, cols)
    head = "\e[1m Burn ISO\e[0m  " <> title
    height = rows - 3
    body = Enum.take(body, height)
    foot = st.message || foot
    lines = [String.slice(head, 0, cols + 8), "" | body] ++ List.duplicate("", max(height - length(body), 0)) ++ ["\e[2m" <> String.slice(foot, 0, cols) <> "\e[0m"]
    {view, lines}
  end

  defp list_lines(items, st, rows, cols, render) do
    height = max(rows - 4, 1)
    n = length(items)
    sel = st.sel |> min(n - 1) |> max(0)
    top = ListMouse.top(sel, st.top, height)

    lines =
      for {item, i} <- items |> Enum.with_index() |> Enum.slice(top, height) do
        {text, dim} = render.(item)
        text = String.slice(text, 0, cols - 2)
        cond do
          i == sel -> "\e[7m " <> String.pad_trailing(text, cols - 2) <> "\e[0m"
          dim -> "\e[2m " <> text <> "\e[0m"
          true -> " " <> text
        end
      end

    {lines, %{first: 2, height: height, top: top, n: n, sel: sel}}
  end

  defp screen(%{step: :image} = st, rows, cols) do
    if st.images == [] do
      {"1. Choose an image", ["", " No .iso or .img files in your home folder or on USB drives.", "", " Press / to find one anywhere in your home folder."], "/: find   r: look again   q: quit", nil}
    else
      {lines, view} =
        list_lines(st.images, st, rows, cols, fn img ->
          {String.pad_trailing(Path.basename(img.path), 40) <> " " <> String.pad_leading(Burn.human(img.size), 9) <> "  " <> Ctx.tildify(st.ctx, Path.dirname(img.path)), false}
        end)

      {"1. Choose an image", lines, "Enter: choose   /: find another   r: look again   q: quit", view}
    end
  end

  defp screen(%{step: :drive} = st, rows, cols) do
    title = "2. Choose a drive for #{Path.basename(st.image)} (#{Burn.human(File.stat!(st.image).size)})"
    size = File.stat!(st.image).size

    if st.drives == [] do
      {title, ["", " Plug in a USB drive (or put in an SD card): it shows here.", "", " Everything on the drive you choose will be erased."], "Backspace: another image   q: quit", nil}
    else
      {lines, view} =
        list_lines(st.drives, st, rows, cols, fn d ->
          why = d.blocked || (d.size < size && "too small")
          mounted = if d.mounts != [], do: "  (" <> Enum.join(d.mounts, ", ") <> ")", else: ""
          bus = if d.bus == :mmc, do: "SD ", else: "USB"
          text = String.pad_trailing(d.name, 8) <> bus <> "  " <> String.pad_leading(Burn.human(d.size), 8) <> "  " <> d.model <> mounted
          {text <> if(why, do: "  [" <> why <> "]", else: ""), !!why}
        end)

      {title, lines, "Enter: choose   Backspace: another image   q: quit", view}
    end
  end

  defp screen(%{step: :confirm} = st, _rows, _cols) do
    size = File.stat!(st.image).size

    warning =
      case st.kind do
        :cd_only -> ["", " \e[33mThis ISO has no partition table: it was made for CDs, and may not", " boot from a USB drive.\e[0m"]
        :unknown -> ["", " \e[33mThis doesn't look like a disk image (no ISO filesystem, no partition", " table): are you sure it's the right file?\e[0m"]
        _ -> []
      end

    body =
      ["", " Write", "     \e[1m#{Path.basename(st.image)}\e[0m (#{Burn.human(size)})", " to", "     \e[1m#{st.drive.model}\e[0m (#{st.drive.name}, #{Burn.human(st.drive.size)})", "",
       " \e[1;31mEverything on this drive will be erased.\e[0m"] ++ warning ++ ["", "", "     \e[7m [ Write ] \e[0m      [ Back ]"]

    {"3. Sure?", body, "y: write   n, Backspace: back   q: quit", %{buttons: length(body) + 1}}
  end

  defp screen(%{step: :writing} = st, _rows, cols) do
    {phase, done, total} = st.progress || {:writing, 0, 1}
    pct = if total > 0, do: done / total, else: 0.0
    width = max(cols - 12, 10)
    filled = round(pct * width)
    bar = " [" <> String.duplicate("#", filled) <> String.duplicate("-", width - filled) <> "] #{round(pct * 100)}%"
    secs = max((System.monotonic_time(:millisecond) - st.started) / 1000, 0.001)
    rate = done / secs
    left = if rate > 0 and done > 0, do: " · " <> clock((total - done) / rate) <> " left", else: ""
    what = if phase == :writing, do: "Writing", else: "Checking (reading it back)"

    body = ["", " #{what}: #{Path.basename(st.image)} → #{st.drive.model} (#{st.drive.name})", "", bar, "",
            " #{Burn.human(done)} of #{Burn.human(total)} · #{Burn.human(round(rate))}/s#{left}"]

    {"4. Writing", body, "q: stop (the drive is left half written)", nil}
  end

  defp screen(%{step: :done, result: :ok} = st, _rows, _cols) do
    body = ["", " \e[1;32mDone.\e[0m #{Path.basename(st.image)} is on #{st.drive.model} (#{st.drive.name}),", " written and checked.", "",
            " It's safe to unplug now; e ejects it first if you like."]

    {"Done", body, "e: eject   b: burn another   q: quit", nil}
  end

  defp screen(%{step: :done, result: {:error, why}}, _rows, _cols) do
    {"Not done", ["", " \e[1;31mThe image wasn't written:\e[0m", " " <> why], "b: try again   q: quit", nil}
  end

  defp clock(s) do
    s = round(s)
    "#{div(s, 60)}:#{s |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}"
  end

  # -- keys ---------------------------------------------------------------------------------------

  defp key(st, :timeout, _view), do: st

  # Writing: q twice stops it.
  defp key(%{step: :writing} = st, k, _view) when k in ["q", "C-c", "ESC"] do
    if st.message == "Press q again to stop: the drive is left half written" do
      stop(st)
    else
      %{st | message: "Press q again to stop: the drive is left half written"}
    end
  end

  defp key(%{step: :writing} = st, _k, _view), do: st

  defp key(st, k, _view) when k in ["q", "C-c"], do: %{st | quit: true}

  defp key(%{step: :image} = st, k, view) do
    case list_key(st, k, view, length(st.images)) do
      {:moved, st} -> st
      {:chosen, i} -> choose_image(st, Enum.at(st.images, i).path)
      :find -> find(st)
      :back -> %{st | quit: true}
      :none when k == "r" -> %{st | images: Burn.images(st.ctx), message: "Looked again"}
      :none -> st
    end
  end

  defp key(%{step: :drive} = st, k, view) do
    case list_key(st, k, view, length(st.drives)) do
      {:moved, st} -> st
      {:chosen, i} -> choose_drive(st, Enum.at(st.drives, i))
      :find -> find(st)
      :back -> %{st | step: :image, sel: 0, top: 0, last: nil}
      :none -> st
    end
  end

  defp key(%{step: :confirm} = st, k, view) do
    case k do
      k when k in ["y", "Y"] -> start(st)
      k when k in ["n", "N", "DEL", "ESC", "h", "<left>"] -> %{st | step: :drive, sel: 0, top: 0}
      {:mouse, :press, :left, x, row, _} when row == view.buttons ->
        cond do
          x >= 5 and x <= 15 -> start(st)
          x >= 20 and x <= 30 -> %{st | step: :drive, sel: 0, top: 0}
          true -> st
        end

      _ -> st
    end
  end

  defp key(%{step: :done} = st, k, _view) do
    case k do
      "e" when st.result == :ok ->
        message =
          case Lepton.Media.detach(st.drive.name) do
            :ok -> "Ejected #{st.drive.name}: unplug it whenever you like"
            {:error, why} -> "Couldn't eject: #{why}"
          end

        %{st | message: message}

      "b" ->
        if d = Process.delete(:burn_drive), do: Burn.release(d)
        %{st | step: :image, images: Burn.images(st.ctx), sel: 0, top: 0, result: nil, progress: nil}

      _ ->
        st
    end
  end

  # A list's keys: {:moved, st}, {:chosen, i}, :find, :back or :none.
  defp list_key(st, k, view, n) do
    move = fn d -> {:moved, %{st | sel: (st.sel + d) |> min(n - 1) |> max(0)}} end

    case k do
      k when k in ["<down>", "j", "C-n"] -> move.(1)
      k when k in ["<up>", "k", "C-p"] -> move.(-1)
      k when k in ["<next>", "C-v"] -> move.(10)
      k when k in ["<prior>", "M-v"] -> move.(-10)
      k when k in ["<home>", "g", "M-<"] -> {:moved, %{st | sel: 0}}
      k when k in ["<end>", "G", "M->"] -> {:moved, %{st | sel: max(n - 1, 0)}}
      k when k in ["RET", "l", "<right>"] and n > 0 -> {:chosen, min(st.sel, n - 1)}
      k when k in ["/", "C-t"] -> :find
      k when k in ["DEL", "ESC", "h", "<left>"] -> :back
      {:mouse, _, _, _, _, _} = m when view != nil ->
        case ListMouse.action(m, view, st.last) do
          {:select, i, last} -> {:moved, %{st | sel: i, last: last}}
          {:open, i} -> {:chosen, i}
          {:move, d} -> move.(d)
          :none -> :none
        end

      _ -> :none
    end
  end

  # -- steps ------------------------------------------------------------------------------------

  defp choose_image(st, path) do
    %{st | image: path, kind: Burn.kind(path), step: :drive, drives: st.list_drives.(), sel: 0, top: 0, last: nil}
  end

  defp choose_drive(st, d) do
    size = File.stat!(st.image).size

    cond do
      d.blocked -> %{st | message: "#{d.name} can't be written: #{d.blocked}"}
      d.size < size -> %{st | message: "#{d.name} is too small: the image needs #{Burn.human(size)}"}
      true -> %{st | drive: d, step: :confirm}
    end
  end

  # `/`: an image anywhere in the home folder, by parts of its path.
  defp find(st) do
    home = Ctx.home(st.ctx)
    picked = Fzf.select(st.ctx, {:walk, home, [hidden: false, only: &Burn.image?/1]}, screen: :shared, prompt: "Image: ", header: "Type parts of its name; Enter chooses, Esc goes back")
    TTY.write(st.tty, "\e[?25l" <> ListMouse.on())

    case picked do
      {:ok, [one | _], _} -> choose_image(st, Path.join(home, one))
      _ -> st
    end
  end

  defp start(st) do
    me = self()
    ref = make_ref()
    image = st.image
    drive = st.drive

    pid =
      spawn(fn ->
        result = Burn.burn(image, drive, fn p -> send(me, {:burn_progress, ref, p}) end)
        send(me, {:burn_done, ref, result})
      end)

    Process.put(:burn_job, pid)
    Process.put(:burn_drive, drive)
    %{st | step: :writing, job: {pid, ref}, started: System.monotonic_time(:millisecond), progress: nil, message: nil}
  end

  defp stop(st) do
    {pid, _} = st.job
    Process.exit(pid, :kill)
    Process.delete(:burn_job)
    %{st | job: nil, step: :done, result: {:error, "stopped: the drive is only partly written (write it again, or format it)"}, message: nil}
  end
end
