defmodule Lepton.Editor.UndoFile do
  @moduledoc """
  `le`'s undo history kept across sessions, as Vim's `undofile`: saving
  a file writes its buffer's undo (and redo) steps, the 200 `u` goes
  back through, to `$XDG_STATE_HOME/le/undo/` (by default
  `~/.local/state/le/undo/`), and opening the file again brings them
  back, so `u` undoes what was done before it was closed.

  Only while the file is as `le` saved it: the history is kept with a
  digest of the text, and a file changed since (by another program, or
  a `git checkout`) opens without it, since its steps would no longer
  fit. Each step is kept as what it changed from the next one (the
  lines both share at the start and the end left out), so 200 steps of
  a big file are about the size of the edits, not 200 copies.

  The history holds text that was deleted, so its files are the user's
  alone (mode 600). `(setq undo-tree-auto-save-history nil)` in the
  dotfiles' Emacs settings turns it off, as in Spacemacs.
  """

  alias Lepton.Editor.{Buffer, Lines}

  @version 1

  @doc "The folder of the undo files for this session's environment."
  def dir(ctx) do
    state = Lepton.Ctx.get_env(ctx, "XDG_STATE_HOME", nil)
    state = if state in [nil, ""], do: Path.join(Lepton.Ctx.home(ctx), ".local/state"), else: state
    Path.join([state, "le", "undo"])
  end

  @doc "The undo file of `path` in `dir` (one per file, by its full path)."
  def file(dir, path) do
    full = Path.expand(path)
    name = :crypto.hash(:sha256, full) |> Base.url_encode64(padding: false) |> binary_part(0, 32)
    Path.join(dir, Path.basename(full) <> "." <> name)
  end

  @doc """
  Write buffer `b`'s history (after it was saved: its text is the
  file's). `:ok`, or `{:error, reason}`; nothing to keep removes it.
  """
  def save(dir, %Buffer{path: path} = b) when is_binary(path) do
    file = file(dir, path)

    if b.undo == [] and b.redo == [] do
      File.rm(file)
      :ok
    else
      data = %{
        version: @version,
        path: Path.expand(path),
        digest: digest(b),
        undo: encode(b.lines, b.undo),
        redo: encode(b.lines, b.redo)
      }

      Lepton.Users.own_new_in_home(file, fn ->
        File.mkdir_p(dir)
        File.chmod(dir, 0o700)
        tmp = file <> ".tmp"

        with :ok <- File.write(tmp, :erlang.term_to_binary(data, [:compressed])),
             :ok <- File.chmod(tmp, 0o600),
             :ok <- File.rename(tmp, file) do
          :ok
        else
          err -> File.rm(tmp); err
        end
      end)
    end
  end

  def save(_dir, _b), do: :ok

  @doc """
  Buffer `b` (just read from its file) with the history saved for it,
  if the file is still as it was saved; else `b` as it is.
  """
  def load(dir, %Buffer{path: path} = b) when is_binary(path) do
    with {:ok, bin} <- File.read(file(dir, path)),
         %{version: @version, path: saved, digest: d, undo: u, redo: r} <- safe_decode(bin),
         true <- saved == Path.expand(path) and d == digest(b) do
      %{b | undo: decode(b.lines, u), redo: decode(b.lines, r)}
    else
      _ -> b
    end
  rescue
    # (steps that don't read as steps, from a damaged file: no history,
    # but the file opens as it is)
    _ -> b
  end

  def load(_dir, b), do: b

  defp safe_decode(bin) do
    :erlang.binary_to_term(bin, [:safe])
  rescue
    _ -> nil
  end

  defp digest(b), do: :crypto.hash(:sha256, Buffer.text(b))

  # Each step as `{prefix, suffix, middle, cursor}` from the one after it
  # (the first, from the buffer's lines): its lines are the newer one's
  # first `prefix` and last `suffix`, `middle` between them.
  @doc false
  def encode(lines, steps) do
    {list, _} =
      Enum.map_reduce(steps, lines, fn {old, cursor, _mod}, newer ->
        {prefix, suffix} = Lines.common(newer, old)
        middle = Lines.slice(old, prefix, Lines.size(old) - suffix - 1)
        {{prefix, suffix, middle, cursor}, old}
      end)

    list
  end

  # (a step back from the saved file is a change: modified)
  @doc false
  def decode(lines, list) do
    {steps, _} =
      Enum.map_reduce(list, lines, fn {prefix, suffix, middle, cursor}, newer ->
        old = Lines.replace(newer, prefix, Lines.size(newer) - suffix - 1, middle)
        {{old, cursor, true}, old}
      end)

    steps
  end
end
