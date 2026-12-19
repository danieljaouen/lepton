---
title: Elixir and Erlang
order: 6
section: dev
summary: iex, elixir and mix on Lepton, and adding commands of your own.
---

# Elixir and Erlang

```sh
iex                                  # interactive Elixir
elixir -e 'IO.puts Enum.sum(1..100)'
elixir script.exs
mix test                             # in a project
iex -S mix
```

These run as they do on any other system: as you, in an Erlang VM of their
own. `~/.iex.exs` is loaded, and so are the packages installed with
[`lpm`](packages.html). An executable `.exs` file on your path runs as a
command.

Hex, archives and [Phoenix](phoenix.html) work as elsewhere. For git
dependencies and live reload, install the programs `mix` calls:

```sh
sudo app install mix-tools
```

`mix` has no C compiler, so dependencies with C code (NIFs built with a
Makefile) can't be built.

## Inside Lepton's own VM

Run by root (`sudo iex`), Elixir runs inside Lepton itself, where you can
call its modules, such as `Lepton.Proc.list()`. The helpers `sh "ls"` and
`~x(ls -la)` run commands in `lsh`.

To add commands of your own, write a
[package](packages.html#packages-that-add-commands), or call
`Lepton.Commands.register/2`.

## Self-tests

`lepton-test` runs Lepton's own tests in the running system. `--only TAG`
and file names pick tests.

<!-- commands: iex elixir mix lepton-test -->
