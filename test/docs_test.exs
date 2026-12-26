defmodule Lepton.DocsTest do
  use ExUnit.Case

  # Guards the documentation: `mix lepton.docs` must build every page with
  # working links, every command must document itself, and guides can only
  # name commands that exist. (Host only: docs/ isn't in the image.)
  @moduletag :docs

  import Lepton.TestHelpers
  alias LeptonBuild.{Docs, Markdown}

  setup_all do
    %{pages: Docs.build(rev: "test")}
  end

  test "every page builds and every internal link resolves", %{pages: pages} do
    assert Docs.check(pages) == []
  end

  test "every guide in docs/ is a page, linked from the index", %{pages: pages} do
    slugs = MapSet.new(pages, & &1.slug)
    index = Enum.find(pages, &(&1.slug == "index"))

    for path <- Path.wildcard("docs/*.md"), slug = Path.basename(path, ".md") do
      assert MapSet.member?(slugs, slug)
      assert index.html =~ ~s(href="#{slug}.html"), "the index doesn't link #{slug}"
    end
  end

  test "every command documents itself and is in the reference", %{pages: pages} do
    reference = Enum.find(pages, &(&1.slug == "commands"))

    for c <- Lepton.Commands.builtins() |> Map.values() |> Enum.uniq_by(& &1.name) do
      assert c.summary not in [nil, ""], "#{c.name} has no summary"
      assert c.usage not in [nil, ""], "#{c.name} has no usage line (defcmd ..., usage: \"...\")"
      assert reference.html =~ ~s(>#{Markdown.escape(c.name)}</code>), "#{c.name} is missing from the command reference"
    end
  end

  test "the tutorial and key binding pages come from the code", %{pages: pages} do
    tutorial = Enum.find(pages, &(&1.slug == "lepton-tutorial"))
    for {title, _, _} <- Lepton.Tutorial.lessons(Lepton.TestHelpers.dotfiles_home()), do: assert(tutorial.html =~ Markdown.escape(title))
    keys = Enum.find(pages, &(&1.slug == "keybindings"))
    assert keys.html =~ "evil-ex"
  end

  test "every guide is in a section, and the contents show each as a drop-down" do
    pages = Docs.build(rev: "test")
    known = Enum.map(Docs.sections(), &elem(&1, 0))
    for p <- pages, p.kind == :guide, do: assert(p.section in known, "#{p.slug}: section #{inspect(p.section)}")

    dir = tmp_dir("docsout")
    Docs.write(pages, dir, "test")
    web = File.read!(Path.join(dir, "web.html"))
    assert web =~ ~s(<details class="docs-sec" open>\n          <summary>Web servers and databases</summary>)
    assert web =~ ~s(<details class="docs-sec">\n          <summary>Hardware</summary>)
    index = File.read!(Path.join(dir, "index.html"))
    for {_, title} <- Docs.sections(), do: assert(index =~ Markdown.escape(title))

    bad = tmp_dir("docsbad")
    File.write!(Path.join(bad, "y.md"), "---\ntitle: Y\nsection: nowhere\n---\n# Y\n")
    assert_raise RuntimeError, ~r/unknown section nowhere/, fn -> Docs.build(docs: bad, rev: "test") end
  end

  test "the Tutorial's translations follow the English one, and each links the others", %{pages: pages} do
    english = File.read!("docs/tutorial.md")
    files = Path.wildcard("docs/tutorial/*.md")
    langs = for f <- files, do: Path.basename(f, ".md")
    assert Enum.sort(langs) == Enum.sort(Docs.tutorial_langs() -- ["en"]), "docs/tutorial/ should have one translation per language of Docs.tutorial_langs/0"

    # A change to docs/tutorial.md (a lesson, a command, a link) goes into
    # every docs/tutorial/LANG.md too.
    for f <- files, do: assert(Docs.tutorial_problems(english, File.read!(f)) == [], "#{f} differs from docs/tutorial.md: #{inspect(Docs.tutorial_problems(english, File.read!(f)))}")

    en = Enum.find(pages, &(&1.slug == "tutorial"))
    dir = tmp_dir("docstr")
    Docs.write(pages, dir, "test")

    for lang <- Docs.tutorial_langs(), slug = Docs.tutorial_slug(lang) do
      page = Enum.find(pages, &(&1.slug == slug))
      # the same lessons, at the same anchors
      assert Enum.map(page.headings, &elem(&1, 1)) == Enum.map(en.headings, &elem(&1, 1)), lang
      html = File.read!(Path.join(dir, slug <> ".html"))
      assert html =~ ~s(<article class="prose" lang="#{lang}"#{if lang in ~w(ar ps he), do: ~s( dir="rtl"), else: ""}>), lang
      for other <- Docs.tutorial_langs(), do: assert(html =~ ~s(href="#{Docs.tutorial_slug(other)}.html" lang="#{other}"), "#{slug} doesn't link #{other}")
      assert html =~ ~s(<link rel="alternate" hreflang="#{lang}" href="https://trylepton.app/docs/#{slug}.html">)
    end

    # (the menu is on the Tutorial only)
    refute File.read!(Path.join(dir, "shell.html")) =~ "tutorial-langs"

    bad = english |> String.replace("ip addr", "ip a") |> String.replace("(shell.html)", "(x.html)")
    assert [_, _] = Docs.tutorial_problems(english, String.replace(bad, "title: Tutorial", "title: Tutorial\nlang: xx\nname: X\ntoc: T"))

    # (a character written as the text of its bytes: "commentairesxc2xa0:")
    escaped = String.replace(english, "title: Tutorial", "title: Tutorial\nlang: xx\nname: X\ntoc: T") <> "Plus de détailsxc2xa0:\n"
    assert ["characters written as escapes: " <> _] = Docs.tutorial_problems(english, escaped)
  end

  # The tutorial is a tour of everything, so it may be longer.
  @max_words 1_200

  test "no guide is too long for one page" do
    for path <- Path.wildcard("docs/*.md"), Path.basename(path) != "tutorial.md" do
      words = path |> File.read!() |> String.split() |> length()
      assert words <= @max_words, "#{path} has #{words} words (at most #{@max_words}): split it, or leave details to the manual pages"
    end
  end

  test "a guide naming an unknown command fails the build" do
    dir = Lepton.TestHelpers.tmp_dir("docs")
    File.write!(Path.join(dir, "x.md"), "---\ntitle: X\nsection: shell\n---\n# X\n\n<!-- commands: ls frobnicate -->\n")
    assert_raise RuntimeError, ~r/frobnicate, which is not a command/, fn -> Docs.build(docs: dir, rev: "test") end
  end

  test "broken links are reported" do
    # struct/2, not %Docs.Page{}: this file must compile inside Lepton too,
    # where the generator isn't present.
    pages = [struct(Docs.Page, slug: "a", html: ~s(<h2 id="x">X</h2><a href="b.html">b</a><a href="#y">y</a><a href="#x">x</a>), headings: [])]
    assert Docs.check(pages) == ["a: link to missing page b.html", "a: link to missing section #y"]
  end

  describe "Markdown" do
    test "numbered steps with blank lines and examples between them are one list" do
      {html, _} = Markdown.render("1. one\n\n   ```sh\n   ls\n   ```\n\n2. two\n\n3. three\n\nText.\n\n- a\n\n1. other\n")
      assert length(String.split(html, "<ol>")) == 3
      assert html =~ ~r/<ol>\s*<li>one.*<li>two.*<li>three<\/li>\s*<\/ol>\s*<p>Text/s
    end

    test "inline markup, escaping and anchors" do
      {html, [{1, "title-x", "Title x"}]} = Markdown.render("# Title `x`\n\nUse `a<b>` and **bold**, *em*, [l](u.html), <https://x.y/>, {#here}<b>.\n")
      assert html =~ "<code>a&lt;b&gt;</code>"
      assert html =~ "<strong>bold</strong>, <em>em</em>"
      assert html =~ ~s(<a href="u.html">l</a>)
      assert html =~ ~s(<a href="https://x.y/">https://x.y/</a>)
      assert html =~ ~s(<span class="anchor-target" id="here"></span>&lt;b&gt;.)
    end

    test "code spans holding backticks: as many backticks open as close" do
      {html, _} = Markdown.render("`'a` to the line (`` `a `` to the spot), `` ` `` and the letter; ```a``b```, then *em*.\n")
      assert html =~ "<code>'a</code> to the line (<code>`a</code> to the spot), <code>`</code> and the letter; <code>a``b</code>, then <em>em</em>."
    end

    test "lists, tables, code and quotes" do
      {html, _} = Markdown.render("- a\n  more\n  - nested\n- b\n\n1. one\n\n| A | B |\n|---|---|\n| `x\\|y` | z |\n\n```sh\necho <hi>\n```\n\n> quoted\n")
      assert html =~ "<li>a more<ul>\n<li>nested</li>"
      assert html =~ "<ol>\n<li>one</li>"
      assert html =~ "<td><code>x|y</code></td>"
      assert html =~ ~s(<pre><code class="language-sh">echo &lt;hi&gt;</code></pre>)
      assert html =~ "<blockquote>\n<p>quoted</p>"
    end
  end
end
