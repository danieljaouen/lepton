---
title: What is kept, and /etc
order: 2
section: system
summary: Which folders survive a restart, and how your changes to /etc are kept across updates.
---

# What is kept, and /etc

Lepton runs from memory. The live ISO keeps nothing. An
[installed](getting-started.html#install-to-a-disk) system keeps these
folders on its data partition:

| Folder | What is in it |
|---|---|
| `/home`, `/root` | your files, and root's |
| `/srv`, `/var/www` | web apps and sites |
| `/var/lib/lepton` | accounts, apps, packages, services, settings |
| `/var/log` | [logs](logs.html) |
| `/etc` | your changes to it |

Everything else starts afresh at each boot. `/tmp` is in memory.

## Your changes to /etc

`/etc` is the release's, with your changes over it. A file you edit, add
or delete stays that way. Files you never touched change with each
release.

```sh
etc                     # how many files differ
etc diff                # which: M changed, A added, D deleted
etc diff hosts          # how /etc/hosts differs from the release's
sudo etc reset hosts    # back to the release's
```

Lepton writes `passwd`, `group`, `resolv.conf` and `localtime` itself at
every boot, so don't edit those.

If a change stops Lepton from starting, add the boot option
`lepton.etc=reset`: it starts once without your changes.

<!-- commands: etc -->
