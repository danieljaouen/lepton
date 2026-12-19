---
title: Building Lepton on Lepton
order: 10
section: dev
summary: Build the ISO from source, test it in a virtual machine, and publish it, without leaving Lepton.
---

# Building Lepton on Lepton

Lepton can build, test and publish itself. Install the tools, and put the
repositories side by side:

```sh
sudo app install qemu mix-tools
cd ~/src
git clone --recurse-submodules https://github.com/danieljaouen/lepton.git
git clone https://github.com/danieljaouen/danieljaouen.github.io.git
git clone https://github.com/danieljaouen/lepton.iso.git
cd lepton
mix lepton.iso                  # build the ISO (about 1 GB of sources the first time)
mix lepton.qemu --test          # run the self-tests in a VM
```

On the live ISO, all of this is in memory: give the VM 6 GB or more.

To only run the self-tests of a release, put its ISO in `out/lepton.iso`
and run `mix lepton.qemu --test`. With
[KVM](virtual-machines.html#at-full-speed-nested-virtualization) it takes
about as long as on a Mac.

## Publishing

`mix lepton.publish` releases the ISO and the site. It needs a GitHub
token that may push to the three repositories (`gh auth login`, or
`GH_TOKEN`), and your name and email in `~/.gitconfig`.

## Dotfiles

The ISO includes a [dotfiles](dotfiles.html) repository, fetched from
GitHub at each build. `LEPTON_DOTFILES` names a local checkout instead.

## A newer Erlang or Elixir

`versions.toml` names the versions Lepton is built with. The build fetches
them when the ones running are different:

```sh
mix lepton.versions             # what is newer
mix lepton.versions --write     # record it in versions.toml
mix lepton.toolchain test       # the tests, under the new versions
mix lepton.iso && mix lepton.qemu --test
```

A Mac that builds Lepton after that needs the same versions:
`brew upgrade erlang elixir`.
