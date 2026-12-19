---
title: Elixir packages (lpm)
order: 7
section: dev
summary: Install Elixir and Erlang packages from hex.pm, and official updates for built-in commands.
---

# Elixir packages: lpm

`lpm` installs Elixir and Erlang packages from [hex.pm](https://hex.pm)
for the whole system. It checks each one against the registry and compiles
it inside Lepton. Installed packages are loaded at every boot.

```sh
lpm search json
lpm info jason
sudo lpm install jason      # or jason@~>1.4, or several at once
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
sudo lpm install ./my_tool  # a Mix project of yours
lpm list
sudo lpm update             # the latest versions
sudo lpm remove jason
```

For programs such as `htop` or `jq`, see [Apps](apps.html).

## Packages that add commands

A module that does `use Lepton.Command` adds shell commands when its
package loads:

```elixir
defmodule LeptonCowsay do
  use Lepton.Command

  defcmd "cowsay", "a talking cow", usage: "cowsay TEXT..." do
    IO.puts(ctx, "< " <> Enum.join(args, " ") <> " >")
    0
  end
end
```

Packages that rely on compile-time configuration, application callbacks in
`mix.exs` or NIFs aren't supported.

## What a package can't do

Anyone can publish to hex.pm, so `lpm` doesn't let a package take over
part of the system:

- a command named like a built-in one is skipped;
- a package can't define modules the system already has;
- only code compiled from the package's sources runs.

Installing a package still runs its code, so install only what you trust.

## Official updates for built-in apps

Lepton's project can update a built-in command through hex.pm, without a
new ISO:

```sh
lpm official               # what's available, and what's installed
sudo lpm upgrade grep      # install the update for grep
sudo lpm upgrade           # refresh all of them
sudo lpm revert grep       # back to the built-in grep
builtin grep ...           # run the built-in, even when replaced
```

Only updates in a list signed by the project are accepted. The list names
each package's exact version and checksum, so a look-alike or tampered
package is refused. The built-in command is never deleted.

Maintainers publish these with `mix lepton.official`; see its
documentation in the source.

<!-- commands: lpm -->
