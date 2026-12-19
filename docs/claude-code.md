---
title: Claude Code
order: 5
section: dev
summary: Install Claude Code, Anthropic's coding agent, log in, and let it work on your projects.
---

# Claude Code

[Claude Code](https://code.claude.com/docs) is Anthropic's coding agent
for the terminal. You ask it to explain, change or test your code, and it
reads files, edits them and runs commands.

It isn't open source, so it isn't part of Lepton: Lepton downloads
Anthropic's own build and checks it. You need a Claude account (Pro, Max,
Team or Enterprise) or an Anthropic Console account, and Anthropic's terms
apply.

## Install it

```sh
sudo claude-code install
```

This downloads Claude Code (about 365 MB) and the programs it expects:
bash, git, ripgrep and util-linux. On the live ISO, give the VM 4 GB of
memory; there it is gone after a restart.

```sh
claude-code                 # installed? which version?
sudo claude-code update     # get the latest release
sudo claude-code remove     # remove it; your ~/.claude is kept
```

It doesn't update itself on Lepton, so run the update now and then.

## Use it

```sh
cd ~/src/myapp
claude
```

The first time, it shows a link to log in with. Open it in a browser, on
Lepton or on your Mac, and paste the code you get back. Or set
`ANTHROPIC_API_KEY` instead.

For one question, use print mode:

```sh
claude -p "what does lib/myapp/accounts.ex do?"
git diff | claude -p "review this change"
```

- It runs as you and can change the files you can, so review what it
  proposes.
- Alt types [accents](accents.html) in it. For its own Alt shortcuts, run
  `keyboard accents off`.
- Ctrl-G opens a long prompt in Lepton's [editor](editor.html).

## The commands it runs

Claude Code runs commands in Alpine's **bash**, with the usual Unix
programs, git, ripgrep, `mix` and `elixir`. With
`sudo app install qemu`, it can also run Lepton's self-tests in a
[virtual machine](virtual-machines.html).

Lepton's own commands aren't programs that bash can run directly. It runs
them through `lepton`:

```sh
lepton svc status
git log | lepton grep fix
lepton -c 'vm log test | tail -5'
lepton -t le notes.txt          # lend it the terminal, for full-screen commands
```

<!-- commands: claude claude-code -->
