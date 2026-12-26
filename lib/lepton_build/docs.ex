defmodule LeptonBuild.Docs do
  @moduledoc """
  Builds the documentation (`docs/` in the site checkout, see
  `LeptonBuild.Paths`) from two sources of truth:

    * **guides** - `docs/*.md`, hand-written, one per topic. Front matter
      gives `title`, `order` and `summary`. A line
      `<!-- commands: ip ping curl -->` becomes a table of those commands'
      summaries and usage, read from the command registry (an unknown
      name is an error, so guides can't point at removed commands);
    * **the code** - the command reference (every built-in command and
      shell builtin), the tutorial lessons, and the key bindings Lepton
      loads from the dotfiles (the output of `keys`, `bindkey`, `alias`)
      are generated, so they can't go stale.

  `build/1` returns the pages without writing anything; `write/2` writes
  them and removes pages that no longer exist. Output is deterministic
  apart from the source revision shown in the footer.
  """

  alias LeptonBuild.Markdown

  @repo "https://github.com/danieljaouen/lepton"


  @set_titles %{
    Lepton.Commands.Core => "Files and basics",
    Lepton.Commands.Text => "Text",
    Lepton.Commands.System => "System",
    Lepton.Commands.Network => "Network",
    Lepton.Commands.Dev => "Development",
    Lepton.Commands.Admin => "Administration",
    Lepton.Commands.Services => "Services",
    Lepton.Commands.Printing => "Printing",
    Lepton.Commands.Desktop => "Desktop"
  }

  defmodule Page do
    @moduledoc false
    # (`lang`, `name`, `toc`: a translation's language, its name in that
    # language, and "On this page" in it)
    defstruct [:slug, :title, :summary, :order, :section, :markdown, :source, :html, headings: [], kind: :guide, lang: "en", name: "English", toc: "On this page"]
  end

  # The guides' sections, in order: each guide's front matter names one
  # (`section: network`). The contents show each as a drop-down.
  @sections [
    {"start", "Getting started"},
    {"shell", "Working in the shell"},
    {"dev", "Editing and development"},
    {"system", "System and services"},
    {"network", "Networking"},
    {"servers", "Web servers and databases"},
    {"desktop", "The desktop"},
    {"apps", "Apps"},
    {"hardware", "Hardware"}
  ]

  def sections, do: @sections

  # The Tutorial's translations (docs/tutorial/LANG.md), in the language
  # menu's order: every language of the keyboard menu, Chinese, Filipino,
  # Malay, Spanish, French, German, Portuguese, Italian, Dutch, Swedish,
  # Finnish, Polish, Czech, Greek, Hungarian, Romanian, Bulgarian and
  # Croatian.
  @tutorial_langs ~w(en es fr de pt-BR it nl sv fi pl cs el hu ro bg hr zh-Hans zh-Hant ja ko th vi fil ms hi bn ta km lo my ar ps he ru uk)
  @rtl ~w(ar ps he)

  @doc "The languages the Tutorial is in, English first."
  def tutorial_langs, do: @tutorial_langs

  @doc "The page (slug) of the Tutorial in `lang`."
  def tutorial_slug("en"), do: "tutorial"
  def tutorial_slug(lang), do: "tutorial-" <> String.downcase(lang)

  @doc "All pages, rendered. `opts`: `:docs` (guide dir), `:home` (dotfiles home), `:rev`."
  def build(opts \\ []) do
    docs = opts[:docs] || "docs"
    home = opts[:home] || Lepton.TestHelpers.dotfiles_home()

    guides =
      for path <- Path.wildcard(Path.join(docs, "*.md")) do
        {meta, body} = front_matter(File.read!(path), path)

        %Page{
          slug: Path.basename(path, ".md"),
          title: meta["title"] || raise("#{path}: front matter needs a title"),
          summary: meta["summary"],
          order: String.to_integer(meta["order"] || "100"),
          section: section!(meta["section"], path),
          markdown: expand_directives(body, path),
          source: "docs/" <> Path.basename(path)
        }
      end
      |> Enum.sort_by(&{&1.order, &1.slug})

    reference = [commands_page(), manual_page(), keybindings_page(home), tutorial_page(home)]
    pages = guides ++ reference ++ man_pages()
    index = index_page(guides, reference)

    pages =
      for page <- [index | pages] ++ translations(docs) do
        {html, headings} = Markdown.render(page.markdown)
        %{page | html: html, headings: headings}
      end

    # A translation's headings keep the English ones' ids (a heading in
    # Thai has no letters a fragment keeps): tutorial-ja.html#8-git-github-and-ssh.
    english = Enum.find(pages, &(&1.slug == "tutorial"))
    for p <- pages, do: if(p.kind == :translation and english != nil, do: english_ids(p, english), else: p)
  end

  defp translations(docs) do
    for path <- Path.wildcard(Path.join([docs, "tutorial", "*.md"])) |> Enum.sort() do
      {meta, body} = front_matter(File.read!(path), path)
      lang = meta["lang"] || raise("#{path}: front matter needs a lang")
      if lang not in @tutorial_langs, do: raise("#{path}: lang #{lang} isn't one of the Tutorial's (#{Enum.join(@tutorial_langs, " ")})")
      if Path.basename(path, ".md") != lang, do: raise("#{path}: the file of lang #{lang} is #{lang}.md")

      %Page{
        slug: tutorial_slug(lang),
        kind: :translation,
        title: meta["title"] || raise("#{path}: front matter needs a title"),
        summary: meta["summary"],
        order: 0,
        section: "start",
        markdown: body,
        source: "docs/tutorial/" <> Path.basename(path),
        lang: lang,
        name: meta["name"] || raise("#{path}: front matter needs a name (the language's, in it)"),
        toc: meta["toc"] || raise(~s[#{path}: front matter needs toc ("On this page" in the language)])
      }
    end
  end

  # Each heading element, in order, gets the English one's id (its anchor
  # link too).
  defp english_ids(page, english) do
    if length(page.headings) != length(english.headings),
      do: raise("#{page.source}: #{length(page.headings)} headings, the English Tutorial has #{length(english.headings)}")

    ids = Enum.map(english.headings, &elem(&1, 1))

    {parts, []} =
      Regex.split(~r/<h([1-4]) id="[^"]*">.*?<\/h\1>/s, page.html, include_captures: true)
      |> Enum.map_reduce(ids, fn
        "<h" <> _ = h, [id | rest] ->
          {Regex.replace(~r/ id="[^"]*"/, h, ~s( id="#{id}"), global: false) |> then(&Regex.replace(~r/class="anchor" href="#[^"]*"/, &1, ~s(class="anchor" href="##{id}"))), rest}

        part, ids ->
          {part, ids}
      end)

    headings = Enum.zip_with(page.headings, english.headings, fn {l, _, t}, {_, id, _} -> {l, id, t} end)
    %{page | html: Enum.join(parts), headings: headings}
  end

  @doc """
  What keeps a translation of the Tutorial (`text`) from matching the
  English one (`english`): its lessons (headings: their levels and
  numbers), its commands (each example's lines without their comments,
  which are translated), its links and its inline code; and characters
  written as escapes (`xc2xa0`, `\\u00a0`). [] when it
  matches; a change to the English Tutorial is then to be made in every
  translation.
  """
  def tutorial_problems(english, text) do
    {_, en} = front_matter(english, "docs/tutorial.md")
    {meta, tr} = front_matter(text, "translation")
    missing = for k <- ~w(title summary lang name toc), meta[k] in [nil, ""], do: "front matter: no #{k}"

    checks = [
      {"headings (level and number)", &heading_marks/1},
      {"commands in the examples", &commands/1},
      {"links", &(&1 |> prose() |> links())},
      {"inline code", &(&1 |> prose() |> code_spans())}
    ]

    # (a UTF-8 lead and continuation byte as text, or a \x / \u escape)
    escapes = Regex.scan(~r/x[c-f][0-9a-f]x[89ab][0-9a-f]|\\x[0-9a-fA-F]{2}|\\u[0-9a-fA-F]{4}/, tr) |> List.flatten()
    escaped = if escapes == [], do: [], else: ["characters written as escapes: #{inspect(Enum.uniq(escapes))}"]

    missing ++ escaped ++
      for {what, fun} <- checks, a = fun.(en), b = fun.(tr), a != b do
        diff = List.myers_difference(a, b) |> Enum.reject(&(elem(&1, 0) == :eq)) |> Enum.take(3)
        "#{what}: #{inspect(diff, limit: 6)}"
      end
  end

  # The text outside code blocks, and the code blocks' lines.
  defp split_code(md) do
    {prose, code, _} =
      md
      |> String.split("\n")
      |> Enum.reduce({[], [], nil}, fn line, {prose, code, block} ->
        fence = String.match?(line, ~r/^\s*```/)

        cond do
          fence and block == nil -> {prose, code, []}
          fence -> {prose, [Enum.reverse(block) | code], nil}
          block != nil -> {prose, code, [line | block]}
          true -> {[line | prose], code, nil}
        end
      end)

    {Enum.reverse(prose), Enum.reverse(code)}
  end

  defp prose(md), do: md |> split_code() |> elem(0) |> Enum.join("\n")

  defp heading_marks(md) do
    for line <- elem(split_code(md), 0), [_, hashes, title] <- [Regex.run(~r/^(\#{1,4})\s+(.*)$/, line)] do
      {String.length(hashes), List.first(Regex.run(~r/^\d+\./, title) || [nil])}
    end
  end

  # A comment: a line's `# ...` after a space, or a whole line of one.
  defp commands(md) do
    for block <- elem(split_code(md), 1) do
      for line <- block, cmd = line |> String.replace(~r/(^|\s)#\s.*$/, "") |> String.trim(), cmd != "", do: cmd
    end
  end

  defp links(text), do: Regex.scan(~r/\]\(([^)\s]+)\)/, text) |> Enum.map(&Enum.at(&1, 1)) |> Enum.sort()

  defp code_spans(text) do
    text
    |> String.replace(~r/\s*\n\s*/, " ")
    |> then(&Regex.scan(~r/`([^`]+)`/, &1))
    |> Enum.map(&(&1 |> Enum.at(1) |> String.replace(~r/\s+/, " ")))
    |> Enum.sort()
  end

  @doc "Write the pages to `out` (e.g. `../danieljaouen.github.io/docs`). Returns the paths written."
  def write(pages, out, rev) do
    File.mkdir_p!(out)
    nav = Enum.reject(pages, &(&1.slug == "index" or &1.kind in [:man, :translation]))
    tutorials = for lang <- @tutorial_langs, p = Enum.find(pages, &(&1.slug == tutorial_slug(lang))), do: p

    written =
      for page <- pages do
        path = Path.join(out, page.slug <> ".html")
        File.write!(path, layout(page, nav, rev, tutorials))
        path
      end

    # Pages whose guide was removed.
    for stale <- Path.wildcard(Path.join(out, "*.html")), stale not in written, do: File.rm!(stale)
    written
  end

  @doc "Problems that would publish broken docs: bad links and missing anchors."
  def check(pages) do
    anchors = Map.new(pages, fn p -> {p.slug <> ".html", MapSet.new(for [_, id] <- Regex.scan(~r/ id="([^"]+)"/, p.html), do: id)} end)

    for page <- pages,
        [_, href] <- Regex.scan(~r/href="([^"]+)"/, page.html),
        not String.starts_with?(href, ["http://", "https://", "mailto:", "../"]),
        problem = link_problem(href, page, anchors),
        do: "#{page.slug}: #{problem}"
  end

  defp link_problem(href, page, anchors) do
    {file, frag} =
      case String.split(href, "#", parts: 2) do
        ["", frag] -> {page.slug <> ".html", frag}
        [file, frag] -> {file, frag}
        [file] -> {file, nil}
      end

    cond do
      file == "../official.json" -> nil
      not Map.has_key?(anchors, file) -> "link to missing page #{href}"
      frag && not MapSet.member?(anchors[file], frag) -> "link to missing section #{href}"
      true -> nil
    end
  end

  # -- guides --------------------------------------------------------------------------------

  defp section!(nil, path) when binary_part(path, byte_size(path) - 12, 12) == "/tutorial.md", do: "start"
  defp section!(nil, path), do: raise("#{path}: front matter needs a section (#{Enum.map_join(@sections, ", ", &elem(&1, 0))})")

  defp section!(name, path) do
    if List.keymember?(@sections, name, 0), do: name, else: raise("#{path}: unknown section #{name}")
  end

  defp front_matter("---\n" <> rest, path) do
    case String.split(rest, "\n---\n", parts: 2) do
      [meta, body] ->
        meta =
          for line <- String.split(meta, "\n", trim: true), [k, v] <- [String.split(line, ":", parts: 2)], into: %{} do
            {String.trim(k), String.trim(v)}
          end

        {meta, body}

      _ ->
        raise "#{path}: unterminated front matter"
    end
  end

  defp front_matter(_text, path), do: raise("#{path}: missing front matter (---\\ntitle: ...\\n---)")

  defp expand_directives(body, path) do
    Regex.replace(~r/^<!-- commands: (.+?) -->$/m, body, fn _, names ->
      rows =
        for name <- String.split(names) do
          case Lepton.Commands.builtin_lookup(name) do
            {:ok, c} -> "| [`#{name}`](commands.html##{anchor(c.name)}) | #{cell(summary(c))} | `#{cell(c.usage)}` |"
            :error -> raise "#{path}: <!-- commands: --> names #{name}, which is not a command"
          end
        end

      "## Commands on this page\n\n| Command | What it does | Usage |\n|---|---|---|\n" <> Enum.join(rows, "\n") <> "\n"
    end)
  end

  # -- generated pages ---------------------------------------------------------------------------

  defp commands_page do
    sections =
      for set <- Lepton.Commands.sets(), Code.ensure_loaded?(set) do
        title = @set_titles[set] || set |> Module.split() |> List.last()

        rows =
          set.__commands__()
          |> Enum.sort_by(& &1.name)
          |> Enum.map_join("\n", fn c ->
            also = if c.aliases == [], do: "", else: " · also " <> Enum.map_join(c.aliases, ", ", &"`#{cell(&1)}`")
            "| {##{anchor(c.name)}}[`#{cell(c.name)}`](man-#{c.name}.html)#{also} | #{cell(summary(c))} | `#{cell(c.usage)}` |"
          end)

        "## #{title}\n\n| Command | What it does | Usage |\n|---|---|---|\n#{rows}\n"
      end

    builtins = Lepton.Shell.Builtins.names() |> Enum.map_join(" ", &"`#{&1}`")
    count = Lepton.Commands.builtins() |> Map.values() |> Enum.uniq_by(& &1.name) |> length()

    %Page{
      slug: "commands",
      kind: :reference,
      title: "Command reference",
      order: 1000,
      summary: "Every built-in command, with its usage and aliases.",
      source: :generated,
      markdown: """
      # Command reference

      All #{count} commands that ship with Lepton, generated from the command
      registry. Each name links to its [manual page](man.html). Inside
      Lepton, `help` lists them and `man COMMAND` shows one.
      Packages can add more ([packages](packages.html#packages-that-add-commands)).

      #{Enum.join(sections, "\n")}
      ## Shell builtins

      These run inside the shell itself ([the shell](shell.html#builtins),
      [builtins(1)](man-builtins.html)): #{builtins}.
      """
    }
  end

  # Every manual page `man` shows, one site page each (not in the menu:
  # manual_page/0 lists them).
  defp man_pages do
    for name <- Lepton.Man.names(), page = Lepton.Man.page(name), page.name == name do
      %Page{
        slug: "man-" <> name,
        kind: :man,
        title: "#{name}(1)",
        order: 2000,
        summary: page.summary,
        source: if(Lepton.Man.source(name), do: "man/#{name}.md", else: "man/builtins.md"),
        markdown: Lepton.Man.markdown(page)
      }
    end
  end

  defp manual_page do
    row = fn name ->
      page = Lepton.Man.page(name)
      "| [`#{cell(name)}`(1)](man-#{name}.html) | #{cell(page.summary)} |"
    end

    sections =
      for set <- Lepton.Commands.sets(), Code.ensure_loaded?(set) do
        title = @set_titles[set] || set |> Module.split() |> List.last()
        rows = set.__commands__() |> Enum.map(& &1.name) |> Enum.sort() |> Enum.map_join("\n", row)
        "## #{title}\n\n| Page | What it does |\n|---|---|\n#{rows}\n"
      end

    builtins = ["builtins" | Enum.sort(Lepton.Shell.Builtins.names())] |> Enum.map_join("\n", row)

    %Page{
      slug: "man",
      kind: :reference,
      title: "Manual pages",
      order: 1000,
      summary: "The manual page of every command and shell builtin, as man shows them inside Lepton.",
      source: :generated,
      markdown: """
      # Manual pages

      Every command that ships with Lepton has a manual page, and so does
      each shell builtin. Inside Lepton, `man COMMAND` shows one, and
      `man -k WORD` searches them. These are the same pages.

      #{Enum.join(sections, "\n")}
      ## Shell builtins

      | Page | What it does |
      |---|---|
      #{builtins}
      """
    }
  end

  defp keybindings_page(home) do
    run = fn cmd ->
      {out, _} = Lepton.Shell.run_capture(cmd <> " 2>&1", env: %{"HOME" => home, "PATH" => "/bin", "NO_COLOR" => "1"}, rc: true)
      String.trim_trailing(out)
    end

    %Page{
      slug: "keybindings",
      kind: :reference,
      title: "Key bindings",
      order: 1001,
      summary: "Everything Lepton loads from the dotfiles: editor, tmux, shell and git.",
      source: :generated,
      markdown: """
      # Key bindings

      Generated from what Lepton actually loads from the
      [dotfiles](dotfiles.html) the published ISO is built with, using the
      same commands you can run inside Lepton (`keys`, `bindkey`, `alias`).
      Built-in Spacemacs and tmux defaults are described on the
      [editor](editor.html) and [tmux](tmux.html) pages.

      ## Editor

      `keys editor`: bindings and settings read from `~/.spacemacs`.

      ```
      #{run.("keys editor")}
      ```

      ## tmux

      `keys tmux`: the key tables from `~/.tmux.conf`.

      ```
      #{run.("keys tmux")}
      ```

      ## Shell line editor

      `bindkey`: the line editor's keys (oh-my-zsh emacs bindings).

      ```
      #{run.("bindkey")}
      ```

      ## Shell aliases

      `alias`: from `~/.zshrc` and the oh-my-zsh git plugin.

      ```
      #{run.("alias")}
      ```

      ## git

      `keys git`: aliases from `~/.gitconfig`.

      ```
      #{run.("keys git")}
      ```
      """
    }
  end

  defp tutorial_page(home) do
    lessons =
      Lepton.Tutorial.lessons(home)
      |> Enum.with_index(1)
      |> Enum.map_join("\n", fn {{title, text, cmd}, n} ->
        body = text |> String.split("\n") |> Enum.map_join("\n", &String.trim/1) |> String.trim()
        try = if cmd, do: "\n\nTry:\n\n```sh\n#{cmd}\n```\n", else: "\n"
        "## #{n}. #{title}\n\n#{body}#{try}"
      end)

    %Page{
      slug: "lepton-tutorial",
      kind: :reference,
      title: "lepton-tutorial",
      order: 1002,
      summary: "The lessons of lepton-tutorial, the tour inside the OS.",
      source: :generated,
      markdown: """
      # lepton-tutorial

      `lepton-tutorial` is a short interactive tour inside Lepton: each
      lesson explains a topic and suggests a command to run for real. It is
      offered once after installation and runs any time. These are its
      lessons, generated from it, with the key bindings from the dotfiles.
      The [Tutorial](tutorial.html) is the longer tour, here on the site.

      #{lessons}
      """
    }
  end

  defp index_page(guides, reference) do
    list = fn pages -> Enum.map_join(pages, "\n", &"- [#{&1.title}](#{&1.slug}.html): #{&1.summary}") end

    %Page{
      slug: "index",
      kind: :index,
      title: "Documentation",
      order: 0,
      source: :generated,
      markdown: """
      # Lepton documentation

      Everything Lepton OS can do, for the version on the
      [download](../#download) page. New to Lepton? Take the
      [Tutorial](tutorial.html), a tour of everything from the first boot
      on, or start with [getting started](getting-started.html).

      #{for {key, title} <- @sections, pages = Enum.filter(guides, &(&1.section == key and &1.slug != "tutorial")), pages != [], into: "", do: "## #{title}\n\n#{list.(pages)}\n\n"}
      ## Reference

      #{list.(reference)}
      """
    }
  end

  defp anchor(name), do: "cmd-" <> String.replace(name, ~r/[^A-Za-z0-9_-]/, fn c -> "_#{:binary.first(c)}" end)
  # Commands only root may run say so (see Users and sudo).
  defp summary(%{root: true} = c), do: c.summary <> " (needs [sudo](users.html))"
  defp summary(c), do: c.summary

  defp cell(nil), do: ""
  defp cell(text), do: text |> String.replace("|", "\\|") |> String.replace("\n", " ")

  # -- layout ---------------------------------------------------------------------------------------

  defp layout(page, nav, rev, tutorials) do
    e = &Markdown.escape/1
    tutorial? = page.slug == "tutorial" or page.kind == :translation
    tutorials = if tutorial?, do: tutorials, else: []
    dir = if page.lang in @rtl, do: ~s( dir="rtl"), else: ""

    # The Tutorial's languages: alternates for search engines, and a menu
    # on each of its pages.
    alternates =
      Enum.map_join(tutorials, "", fn p ->
        ~s(\n  <link rel="alternate" hreflang="#{p.lang}" href="https://trylepton.app/docs/#{p.slug}.html">)
      end)

    langs =
      case tutorials do
        [] ->
          ""

        _ ->
          items =
            Enum.map_join(tutorials, "\n", fn p ->
              current = if p.slug == page.slug, do: ~s( aria-current="page"), else: ""
              ~s(              <li><a href="#{p.slug}.html" lang="#{p.lang}" hreflang="#{p.lang}"#{if p.lang in @rtl, do: ~s( dir="rtl"), else: ""}#{current}>#{e.(p.name)}</a></li>)
            end)

          ~s(\n        <details class="tutorial-langs">\n          <summary><span aria-hidden="true">&#127760;</span> <span lang="#{page.lang}">#{e.(page.name)}</span></summary>\n          <ul>\n#{items}\n          </ul>\n        </details>)
      end

    style =
      if tutorial? do
        """
          <style>
            .tutorial-langs { position: relative; float: inline-end; margin: 4px 0 12px 16px; font-size: 0.92rem; }
            .tutorial-langs summary { cursor: pointer; list-style: none; padding: 4px 10px; border: 1px solid var(--border); border-radius: 8px; color: var(--muted); }
            .tutorial-langs summary::-webkit-details-marker { display: none; }
            .tutorial-langs[open] summary, .tutorial-langs summary:hover { color: var(--text); }
            .tutorial-langs ul { position: absolute; inset-inline-end: 0; z-index: 5; margin: 6px 0 0; padding: 6px; list-style: none; columns: 2; column-gap: 4px; min-width: 300px; background: var(--bg); border: 1px solid var(--border); border-radius: 10px; box-shadow: 0 10px 30px rgba(0, 0, 0, 0.25); }
            .tutorial-langs li { break-inside: avoid; }
            .tutorial-langs a { display: block; padding: 5px 10px; border-radius: 6px; text-decoration: none; color: var(--text); }
            .tutorial-langs a[dir="rtl"] { text-align: right; }
            .tutorial-langs a[aria-current] { color: var(--accent, #66d9ef); font-weight: 600; }
            /* Right to left (Arabic, Pashto, Hebrew): the text; commands stay left to right. */
            .prose[dir="rtl"] pre, .prose[dir="rtl"] code { direction: ltr; unicode-bidi: isolate; }
            .prose[dir="rtl"] pre { text-align: left; }
            .docs-toc[dir="rtl"] ul { border-left: 0; border-right: 1px solid var(--border); }
            .docs-toc[dir="rtl"] a { padding: 4px 12px 4px 0; }
            /* Scripts whose marks stack above and below the line need more room. */
            .prose:is(:lang(my), :lang(km), :lang(lo), :lang(th), :lang(hi), :lang(bn), :lang(ta)) { line-height: 1.9; }
            .prose:is(:lang(ja), :lang(zh), :lang(ko)) { line-height: 1.8; }
          </style>
        """
      else
        ""
      end
    title = if page.slug == "index", do: "Lepton OS documentation", else: "#{page.title} - Lepton OS docs"

    # The Tutorial has its own place: the site's menu, and the top of the contents.
    {guides, reference} = nav |> Enum.reject(&(&1.slug == "tutorial")) |> Enum.split_with(&(&1.kind == :guide))
    tutorial_current = if tutorial?, do: "page", else: "false"

    links = fn pages ->
      Enum.map_join(pages, "\n", fn p ->
        current = if p.slug == page.slug, do: ~s( aria-current="page"), else: ""
        ~s(          <li><a href="#{p.slug}.html"#{current}>#{e.(p.title)}</a></li>)
      end)
    end

    group = fn title, pages ->
      open = if Enum.any?(pages, &(&1.slug == page.slug)), do: " open", else: ""
      ~s(        <details class="docs-sec"#{open}>\n          <summary>#{e.(title)}</summary>\n          <ul>\n#{links.(pages)}\n          </ul>\n        </details>)
    end

    groups =
      Enum.map_join(@sections, "\n", fn {key, t} ->
        case Enum.filter(guides, &(&1.section == key)) do
          [] -> ""
          pages -> group.(t, pages)
        end
      end) <> "\n" <> group.("Reference", reference)

    toc =
      case for({2, id, text} <- page.headings, do: {id, text}) do
        [] -> ""
        h2s ->
          items = Enum.map_join(h2s, "\n", fn {id, text} -> ~s(          <li><a href="##{id}">#{e.(text)}</a></li>) end)
          ~s(\n      <nav class="docs-toc" aria-label="#{e.(page.toc)}" lang="#{page.lang}"#{dir}>\n        <p class="docs-toc-title">#{e.(page.toc)}</p>\n        <ul>\n#{items}\n        </ul>\n      </nav>)
      end

    source =
      case page.source do
        :generated -> "Generated from the source of lepton@#{rev}."
        file -> ~s(Documents lepton@#{rev}. <a href="#{@repo}/blob/main/#{file}">Edit this page on GitHub</a>.)
      end

    """
    <!doctype html>
    <html lang="en">
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
    #{LeptonBuild.SiteTags.head()}
      <title>#{e.(title)}</title>
      <meta name="description" content="#{e.(page.summary || "Documentation for Lepton OS, a Unix-like operating system with an Elixir userland.")}">
      <meta name="theme-color" content="#1b1d1e">
      <link rel="icon" href="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 64 64'%3E%3Crect width='64' height='64' rx='14' fill='%2366d9ef'/%3E%3Cpath d='M22 14v32h20' stroke='%231b1d1e' stroke-width='8' fill='none' stroke-linecap='round' stroke-linejoin='round'/%3E%3C/svg%3E">
      <link rel="icon" href="../favicon.ico" sizes="16x16 32x32 48x48">
      <link rel="apple-touch-icon" href="../apple-touch-icon.png">
      <link rel="stylesheet" href="../assets/style.css">
      <link rel="stylesheet" href="../assets/docs.css">#{alternates}
#{style}      <script>try { var t = localStorage.getItem("lepton-theme"); if (t) document.documentElement.dataset.theme = t; } catch (e) {}</script>
    </head>
    <body class="docs">
      <a class="skip" href="#main">Skip to content</a>
      <header class="nav">
        <div class="wrap nav-inner">
          <a class="brand" href="../" aria-label="Lepton OS home"><span class="logo" aria-hidden="true">L</span> Lepton&nbsp;OS</a>
          <nav aria-label="Site">
            <ul class="nav-links">
              <li><a href="tutorial.html" aria-current="#{tutorial_current}">Tutorial</a></li>
              <li><a href="index.html" aria-current="#{if page.slug == "index", do: "page", else: "false"}">Docs</a></li>
              <li><a href="../#download">Download</a></li>
            </ul>
          </nav>
          <div class="nav-actions">
            <button class="icon-btn" id="theme-toggle" type="button" aria-label="Toggle light and dark theme">
              <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3a9 9 0 1 0 9 9 7 7 0 0 1-9-9z"/></svg>
            </button>
            <a class="btn btn-small" href="#{@repo}">GitHub</a>
          </div>
        </div>
      </header>
      <div class="wrap docs-grid">
        <nav class="docs-nav" aria-label="Documentation">
          <details class="docs-nav-all" open>
            <summary>Contents</summary>
            <p class="docs-nav-title"><a href="index.html">Documentation</a></p>
            <ul>
              <li><a href="tutorial.html"#{if tutorial?, do: ~s( aria-current="page"), else: ""}>Tutorial</a></li>
            </ul>
    #{groups}
          </details>
        </nav>
        <main id="main" class="docs-main">
          <article class="prose" lang="#{page.lang}"#{dir}>#{langs}
    #{page.html}
          </article>
          <footer class="docs-foot">#{source}</footer>
        </main>#{toc}
      </div>
      <script>
        // The contents list starts collapsed on phones.
        if (matchMedia("(max-width: 820px)").matches) document.querySelector(".docs-nav-all").open = false;
        document.getElementById("theme-toggle").addEventListener("click", function () {
          var root = document.documentElement;
          var cur = root.dataset.theme || (matchMedia("(prefers-color-scheme: light)").matches ? "light" : "dark");
          var next = cur === "light" ? "dark" : "light";
          root.dataset.theme = next;
          try { localStorage.setItem("lepton-theme", next); } catch (e) {}
        });
      </script>
    </body>
    </html>
    """
  end
end
