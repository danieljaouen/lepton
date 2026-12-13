defmodule Lepton.Editor.Systemd do
  @moduledoc """
  `le`'s systemd mode, after Spacemacs' `systemd` layer (systemd-mode),
  for unit files: `svc edit NAME` opens one (`NAME.service`).

    * highlighting: `[Section]` headings, comments (`#`, `;`), the
      directives Lepton reads (`Lepton.Services.Unit.directives/0`) apart
      from systemd's others, which Lepton ignores; `%` specifiers,
      `$VARIABLES`, booleans and numbers in values;
    * completion (company): a directive's name at a line's start (those
      of the section it's in, `=` after it), a section's after `[`, and
      values: `Restart=`'s, and services' names after `After=`,
      `Requires=` and `Wants=`;
    * `SPC m h o` (systemd-doc-open): what the directive under the cursor
      does; `SPC m h d` (systemd-doc-directives): all of them, in a
      buffer;
    * a check after each save (as flycheck's `systemd-analyze`): Lepton's
      own reading of the file, saying where it's wrong, and which lines
      it ignores.
  """

  alias Lepton.Editor.Buffer
  alias Lepton.Services.Unit

  @exts ~w(.service .socket .timer .target .path .mount .automount .swap .slice .scope .device .network .netdev .link)

  @doc "Is `name` a unit file (by its extension)?"
  def file?(name), do: Path.extname(name || "") in @exts

  @doc "The directives Lepton reads (their names)."
  def known, do: Enum.map(Unit.directives(), &elem(&1, 1)) |> Enum.uniq()

  @doc "The section line `l` is in (`\"Service\"`), or nil above the first."
  def section_at(b, l) do
    Enum.find_value(min(l, Buffer.line_count(b) - 1)..0//-1, fn i ->
      case Regex.run(~r/^\s*\[([^\]]+)\]/, Buffer.line(b, i)) do
        [_, s] -> s
        _ -> nil
      end
    end)
  end

  @doc """
  What completes the text before column `c` of line `l`: `{prefix,
  items}` (each item starting with the prefix), or nil.
  """
  def completions(b, l, c, services \\ &service_names/0) do
    before = String.slice(Buffer.line(b, l), 0, c)

    cond do
      # [Se → [Service]
      m = Regex.run(~r/^\s*\[([A-Za-z]*)$/, before) ->
        prefix = Enum.at(m, 1)
        items(prefix, for(s <- ~w(Unit Service Install), do: s <> "]"))

      # Res → Restart= (those of this section)
      m = Regex.run(~r/^\s*([A-Za-z]+)$/, before) ->
        prefix = Enum.at(m, 1)
        section = section_at(b, l)
        names = for {s, k, _} <- Unit.directives(), section in [nil, s], do: k <> "="
        items(prefix, names)

      # Restart=on → on-failure; After=net → network-online.target
      m = Regex.run(~r/^\s*([A-Za-z]+)\s*=(?:.*[\s=])?([\w.@-]*)$/, before) ->
        [_, key, prefix] = m

        values =
          cond do
            v = Unit.values(key) -> v
            key in ~w(After Requires Wants) -> services.() ++ ["network-online.target"]
            true -> []
          end

        items(prefix, values)

      true ->
        nil
    end
  end

  defp items(prefix, candidates) do
    case Enum.filter(candidates, &(String.starts_with?(&1, prefix) and &1 != prefix)) do
      [] -> nil
      list -> {prefix, Enum.take(list, 8)}
    end
  end

  defp service_names do
    for dir <- Lepton.Services.unit_dirs(), {:ok, names} <- [File.ls(dir)], n <- names, String.ends_with?(n, ".service"), uniq: true,
        do: String.replace_suffix(n, ".service", "")
  rescue
    _ -> []
  end

  @doc "What the directive on line `l` does (SPC m h o): a line of text."
  def describe(b, l) do
    line = Buffer.line(b, l)

    case Regex.run(~r/^\s*([A-Za-z]+)\s*=/, line) do
      [_, key] ->
        section = section_at(b, l)

        case Enum.find(Unit.directives(), fn {s, k, _} -> k == key and section in [nil, s] end) do
          {s, k, what} -> "[#{s}] #{k}=: #{what}"
          nil -> "#{key}=: systemd's, which Lepton ignores (Lepton reads: #{Enum.join(known(), ", ")}; SPC m h d lists them)"
        end

      _ ->
        cond do
          match = Regex.run(~r/^\s*\[([^\]]+)\]/, line) ->
            section = Enum.at(match, 1)
            keys = for {s, k, _} <- Unit.directives(), s == section, do: k <> "="
            if keys == [], do: "[#{section}]: a section Lepton ignores", else: "[#{section}]: #{Enum.join(keys, ", ")}"

          true ->
            "Not on a directive (KEY=VALUE): SPC m h d lists them"
        end
    end
  end

  @doc "The text of `SPC m h d`'s buffer: the directives Lepton reads, by section."
  def directives_text do
    sections =
      Unit.directives()
      |> Enum.chunk_by(&elem(&1, 0))
      |> Enum.map_join("\n", fn [{s, _, _} | _] = ds ->
        "[#{s}]\n" <> Enum.map_join(ds, fn {_, k, what} -> "  #{k}=\n      #{what}\n" end)
      end)

    """
    Directives: what Lepton reads in a unit file (svc edit NAME)

    #{sections}
    Anything else (Type=, ExecStartPre=, StandardOutput=, ...) is systemd's:
    Lepton ignores it, and says so when the file is saved.
    Lines starting with # or ; are comments; a \\ at a line's end goes on
    with the next line.
    """
  end

  @doc """
  Lepton's reading of the file (after a save): `{:ok, message}` or
  `{:error, message}` (where it's wrong); the message says which lines
  Lepton ignores.
  """
  def check(b) do
    name = b.path |> Path.basename() |> Path.rootname()
    text = Buffer.text(b)

    cond do
      Path.extname(b.path) != ".service" ->
        {:ok, "Lepton runs services (.service files) only: this #{Path.extname(b.path)} file isn't read"}

      true ->
        case Unit.parse(name, b.path, text) do
          {:ok, unit} ->
            case ignored_lines(text, unit.ignored) do
              [] -> {:ok, "#{name}.service: OK"}
              lines -> {:ok, "#{name}.service: OK; Lepton ignores #{Enum.join(lines, ", ")}"}
            end

          # ("x.service:5: ..." → "line 5: ..."; "x.service: ..." stays)
          {:error, e} ->
            {:error, Regex.replace(~r/^[^:]+:(\d+): /, e, "line \\1: ")}
        end
    end
  end

  # "Type= (line 4)" for each Section.Key ignored.
  defp ignored_lines(text, ignored) do
    keys = Enum.map(ignored, &(&1 |> String.split(".", parts: 2) |> List.last()))

    text
    |> String.split("\n")
    |> Enum.with_index(1)
    |> Enum.flat_map(fn {line, n} ->
      case Regex.run(~r/^\s*([A-Za-z]+)\s*=/, line) do
        [_, k] -> if k in keys, do: ["#{k}= (line #{n})"], else: []
        _ -> []
      end
    end)
    |> Enum.uniq()
  end
end
