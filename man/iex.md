## DESCRIPTION

Interactive Elixir: type Elixir expressions and see their values.

For users other than root, it's Elixir's own IEx, in an Erlang VM of its
own, started as you: it can do what you can and nothing more, and
`~/.iex.exs` is loaded first. Run by root (`sudo iex`), it runs inside
Lepton itself, so Lepton's own modules can be called (for example
`Lepton.Proc.list()`); `~/.iex.exs` is loaded there too, and
`System.shell/2` runs commands in `lsh`.

`iex -S mix` starts IEx with the Mix project in the current directory
(compiled and running: `iex -S mix phx.server`), for users other than
root. The packages `lpm` installed are on the code path.

Type `exit` or press Ctrl-D to leave (in Elixir's IEx, Ctrl-C shows the
BREAK menu and Ctrl-C again quits, as does
`System.halt()`).

## FILES

- `~/.iex.exs`: evaluated at startup.

## SEE ALSO

elixir(1), mix(1), erl(1)
