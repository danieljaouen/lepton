---
title: SSH
order: 3
section: network
summary: Keys, logging in to other machines, ~/.ssh/config, jump hosts, copying files and mounting folders.
---

# SSH

This page is about connecting from Lepton. To log in to Lepton from
another computer, see
[Logging in to Lepton over SSH](ssh-server.html). {#logging-in-to-lepton}

```sh
ssh-keygen                      # make your key, ~/.ssh/id_ed25519
ssh me@server                   # a shell on another machine
ssh server uptime               # run one command
ssh -p 2222 -i ~/.ssh/work_ed25519 me@server
```

Type `~.` at the start of a line to disconnect. `ssh -v` shows what
happens, when a connection fails.

## Your key and GitHub

```sh
gh ssh-key add                  # upload the key (or paste it at github.com/settings/ssh/new)
ssh -T git@github.com           # "Hi you! You've successfully authenticated..."
git clone git@github.com:you/private-repo.git
```

`gh ssh-key add` needs a [GitHub token](git.html#github-gh). Give Lepton
a key of its own rather than copying your Mac's, so you can remove it on
its own later. On the live ISO, the key is gone at shutdown.

```sh
ssh-keygen -f ~/.ssh/work_ed25519   # another key
ssh-keygen -l -f ~/.ssh/id_ed25519  # its fingerprint
ssh-keygen -y -f ~/.ssh/id_ed25519  # its public half
```

Keys made elsewhere work too, if they have no passphrase.

## Known hosts

The first connection to a machine shows its fingerprint and asks before
trusting it. A machine whose key has **changed** is always refused.
GitHub's key is built in.

git can't ask, so run `ssh HOST` once first, or:

```sh
ssh-keyscan git.example.com >> ~/.ssh/known_hosts   # check the fingerprint
ssh-keygen -R git.example.com                       # forget a host
```

## ~/.ssh/config

```
Host gh
  HostName github.com
  User git
  IdentityFile ~/.ssh/github_ed25519
```

Then `ssh gh` works, and `git clone gh:you/repo.git`. Lepton reads
`HostName`, `User`, `Port`, `IdentityFile`, `StrictHostKeyChecking`,
`UserKnownHostsFile`, `ProxyJump` and `ProxyCommand`. `Host` takes
patterns (`*`, `?`, `!name`), and the first value found wins.

## Jump hosts and proxies

To reach a server through another one:

```sh
ssh -J bastion.example.com server.internal
ssh -J me@hop1,me@hop2:2222 server.internal
```

or with `ProxyJump bastion.example.com` in `~/.ssh/config`. Through an
HTTP or SOCKS proxy:

```sh
ssh -o ProxyCommand='nc -X connect -x proxy.example.com:3128 %h %p' server.example.com
```

SSH also uses Lepton's [proxy](proxy.html), when one is set;
`ProxyJump none` turns that off for a host.

## Copying files: scp

```sh
scp neo:~/Downloads/photo.HEIC ~/Pictures/
scp 'neo:~/Downloads/*.HEIC' ~/Pictures/     # quoted: matched on the other machine
scp -r ~/notes me@server:backup/
```

For a folder you copy again and again, [rsync](rsync.html) sends only what
changed.

## Mounting a folder: sshfs

`sshfs` makes a folder of another machine appear in yours, for every
program: {#mounting-another-machine-sshfs}

```sh
mkdir ~/server
sshfs me@server.example.com:projects ~/server
le ~/server/README.md
fusermount -u ~/server                          # unmount it
```

The other machine needs an SSH server (on a Mac: System Settings, Sharing,
Remote Login). On a slow connection, other file operations can wait for
it.

## Not supported

Passwords and passphrase-protected keys, `ssh-agent`, agent and port
forwarding from Lepton (`-L`, `-R`, `-D`), and an interactive `sftp`
command (use `scp`, rsync or `sshfs`).

<!-- commands: ssh ssh-keygen ssh-keyscan scp sshfs fusermount -->
