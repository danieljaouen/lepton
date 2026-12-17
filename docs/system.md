---
title: System
order: 11
section: system
summary: Processes and jobs, storage and persistence, running out of memory, logs, power, the clipboard, Elixir and the self-tests.
---

# System

## Processes and jobs

Every Lepton program is a BEAM process with a Unix-style PID, a parent, a
terminal, a user and a state. PID 1 is Lepton itself.

- `ps` lists them, `top` shows them live (`q` quits), and `pgrep` /
  `pkill` find or signal them by name;
- `kill PID` terminates a process, `kill -9` kills it, and `kill -STOP` /
  `kill -CONT` suspend and resume it: your own processes (and those on
  your terminal), anyone's as root;
- in the shell, `C-c` interrupts the foreground job, `C-z` suspends it,
  and `jobs`, `fg`, `bg` and `wait` manage background jobs.

Underneath run Linux processes too: the programs Lepton starts (Firefox,
daemons such as `wpa_supplicant` or `speakersafetyd`) and the kernel's
threads. `ps -e` lists them after Lepton's, with their PIDs written
`kPID`, and `pgrep` and `pkill` find them by command line as well.
`kill kPID` signals one: your own as yourself, any of them as root (with
`sudo`), except Lepton itself and kernel threads.

```sh
ps -e | grep speakersafetyd       # k289  k98 ?  S  - /usr/libexec/lepton/speakersafetyd ...
sudo kill k289                    # ends it (Lepton starts it again)
pgrep firefox                     # Lepton's processes, then Linux ones: k1058
```

### Open files: lsof

`lsof` lists which processes have which files open: Lepton's programs by
their PIDs, and the Linux ones as `kPID`, as `ps -e` does, so that what
it prints is what `kill` takes. (A Linux lsof sees all of Lepton's
programs as one process, the virtual machine they run in: Lepton's own
traces each of its files to the program holding it.)

```sh
lsof ~/log.txt                    # who has it open
lsof -i :22                       # who listens on, or is connected to, port 22
sudo lsof +D /media/sdb1          # what keeps a drive busy, before unplugging it
kill $(lsof -t ~/log.txt)         # end them
```

```text
COMMAND   PID USER    FD  TYPE DEVICE SIZE/OFF  NODE NAME
tail      412 alice   12r REG   252,1     5120 81234 /home/alice/log.txt
firefox k8811 alice   41u REG   252,1    98304 90122 /home/alice/.mozilla/firefox/places.sqlite
```

A file shows only while it is open: most programs, `le` included, read a
file and close it, and open it again only to save it, so a file being
edited isn't listed. Without `sudo`, you see your own processes only.
See [lsof(1)](man-lsof.html) for its options.

For long-running apps that should survive logouts and restart when they
fail, use [services](services.html).

## Storage and persistence

The live ISO runs entirely from RAM: nothing you do is kept. An
[installed](getting-started.html#install-to-a-disk) system keeps `/home`
(your files), `/root`, `/srv` (what you serve: web apps, sites),
`/var/www` (the `www-data` account's home) and `/var/lib/lepton`
(accounts, packages, services, logs and settings) on its data partition,
and `/var/log` (see [logs](#logs)); everything else resets at boot
(before 1.96.1, `/srv` and `/var/www` did too).

`/etc` is both: the release's, with your changes over it. A file you
edit or add there (`/etc/nginx/nginx.conf`, a package's settings) is
kept across restarts, and a file you delete stays deleted, while the
files you never touched are the release's and change with it (an
overlay file system; your changes are kept in `/persist/etc`). Lepton's
own (`passwd`, `group`, `resolv.conf`, `localtime`) are written again
at every boot, from what it keeps.

```sh
etc                     # are changes kept, and how many files differ
etc diff                # which: M changed, A added, D deleted
etc diff hosts          # how /etc/hosts differs from the release's
sudo etc reset hosts    # back to the release's
```

The boot option `lepton.etc=reset` starts once with the release's
`/etc` alone (your changes stay on the disk for the next boot). On the
live ISO, `/etc` is in memory like everything else.

`df` shows each file system's size and free space (`df -h ~`: the disk your files are on), `du` what files take, `ncdu` lets you browse that, largest first, and delete what you don't need, `cloc` counts lines of code by language (as cloc does: `cloc --vcs=git .`), `free` the memory and `mount` what is mounted.

## When memory runs out

Lepton has no swap, so the memory the VM has is all there is. Firefox
uses most of it: each tab is a program of its own. When memory runs
short:

1. At 10% left, Firefox unloads tabs you haven't looked at for a while.
   They stay in the tab bar and load again when you go back to them.
2. At 5% left (and at least 160 MiB), Lepton stops the largest of
   Firefox's tabs. That tab shows **Gah. Your tab just crashed.**, and
   **Reload Tab** brings it back. If there is no tab to stop, Lepton
   stops the largest app program instead.

Without step 2 the whole system would freeze: Linux keeps going until
almost nothing is left, and before that it spends all its time reading
programs back from the disk. Lepton's own processes are never stopped.

Each time Lepton stops a program, `dmesg` shows it (`lepton: memory:
... stopping process ...`). `free -h` shows how much memory is available. If
this happens often, give the VM more memory (in UTM: the VM's settings →
**System** → **Memory**), or keep fewer tabs open.

## Logs

Lepton logs what its services do to `/var/log/messages`, with the
kernel's messages among them (`kernel: ...`). `dmesg` shows the kernel's
log alone, and `less /var/log/messages` the whole log. Its times are UTC,
whatever the [time zone](time.html); the services' own logs (`svc logs`)
are in local time.

The live ISO keeps the log in memory, so a restart erases it. An
installed system keeps `/var/log` on its data partition:

- at each boot, the last boot's log moves to
  `/var/log/messages.previous`, so after a crash it shows what led up to
  it; the four boots before are `messages.previous.2` (two boots ago) to
  `messages.previous.5`, so a problem a few restarts back can still be
  looked into;
- if Lepton itself stops, its crash dump goes to
  `/var/log/erl_crash.dump`.

When the log reaches 4 MiB, it moves to `messages.0` (replacing the one
there) and a new one starts.

`logrotate` keeps the logs from growing: once a week (or at 2 MiB, for
`messages`) it moves each to a dated, compressed copy
(`messages-20261129.gz`) and keeps the last four. It runs hourly and at
boot (`/etc/crontab`, from [cron](cron.html)) and decides what's due
itself, from when each log was last rotated, so a machine that's often
off still rotates. Its settings are Linux's: `/etc/logrotate.conf`, and a
file for each set of logs in `/etc/logrotate.d/` (Lepton's own are in
`/etc/logrotate.d/lepton`). For your own logs, add a file there:

```text
/home/me/app/*.log {
    daily
    rotate 7
    compress
    missingok
    notifempty
    postrotate
        svc restart myapp
    endscript
}
```

```sh
sudo logrotate -d /etc/logrotate.conf   # what it would do, changing nothing
sudo logrotate -f /etc/logrotate.conf   # rotate everything now
```

## Other Linux systems: chroot

`chroot` runs a program with another folder as its `/`: a Linux root
file system, such as Alpine's, where the programs are that system's own
(Lepton isn't inside it). `--alpine` makes one in a new folder, from
Alpine Linux's minimal root file system (about 3 MB to download, its
SHA-256 checked), and `apk` inside installs what you like:

```sh
sudo chroot -m --alpine ~/alpine          # make it, then its shell (exit leaves)
sudo chroot -m ~/alpine apk add python3   # run a command in it
sudo chroot -m ~/alpine python3 --version
sudo chroot ~/alpine /bin/sh -c 'cat /etc/os-release'
```

Without a command it runs the root's `/bin/sh`. `-m` binds `/proc`,
`/sys`, `/dev` and `/etc/resolv.conf` into the root while the command
runs, and takes them out after: most programs (and `apk`, for the
network) need them. On a terminal the program gets one of its own, so
shells and full-screen programs work; in a pipe it reads and writes as
any command. `chroot` needs root (`sudo`), and what runs inside runs as
root. Kept under your home on an installed system, the root stays from
one boot to the next.

## Power

`poweroff` (also `halt`, `shutdown`) and `reboot` stop services, flush the
data partition and remount it read-only first, then have the kernel shut
every driver down before the machine restarts or powers off (on a Mac,
through its SMC: a full reset, the Wi-Fi chip's included). They need
root: `sudo poweroff`. UTM's **Request power down** does the same through the virtual
power button, as a laptop's power key does.

On a laptop (a Mac with Apple silicon, say), `battery` shows the charge
and the time left, and Lepton warns when it runs low (10%, then 5%).
`power` shows the battery and what the power key and the lid do; closing
the lid turns the screen off until it opens, and `sudo power lid
poweroff` (or `nothing`) changes that.

## Terminals

Each console runs a login session as `root`. On a serial console,
full-screen programs (`le`, `tmux`, `less`, `top`) follow the terminal
window's size as you resize it; `resize` sets the size by hand. Colours
follow your terminal; `NO_COLOR=1` turns them off.

## Clipboard

`pbcopy` and `pbpaste` (also `xclip`, `xsel`, `wl-copy`, `wl-paste`)
share one clipboard with tmux copy mode, editor yanks and the programs on
the [desktop](desktop.html#the-clipboard), such as Firefox.

### Sharing it with your Mac (UTM)

In UTM, Lepton's clipboard and your Mac's are one: copy on the Mac and
`pbpaste` has it, so a public key copied on the Mac goes straight in:

```sh
pbpaste >> ~/.ssh/authorized_keys
```

and what you copy in Lepton (`pbcopy`, tmux, the editor, Firefox) can be
pasted on the Mac with Cmd-V. This is UTM's **Clipboard Sharing** (VM
settings → **Sharing**), which is on by default; Lepton speaks the SPICE
guest agent's protocol to it, as `spice-vdagent` does on other Linux
systems. Only text is shared. If `pbpaste` still has nothing after you
copy on the Mac, check that setting is on and restart the VM (the
setting adds a device). Other SPICE clients (virt-manager, `remote-viewer`)
work the same way.

Copies are also sent to your computer's terminal with OSC 52, so they can
land in the Mac clipboard over a serial console or SSH too.

## Elixir and Erlang

- `iex` is interactive Elixir, and `elixir -e CODE` or `elixir
  FILE.exs` runs Elixir code; executable `*.exs` files on the path run
  as Elixir scripts. For you they run as on any other system: in an
  Erlang VM of their own, as you, so they can do what you can and no
  more (they can't write the system's files or read other people's).
  `~/.iex.exs` is loaded, `iex -S mix` works, and the packages `lpm`
  installed (Jason, say) are there. Run by root (`sudo iex`), they run
  inside Lepton's own VM, where Lepton's modules can be called
  (`Lepton.Proc.list()`) and `sh "ls"` and `~x(ls -la)` from `~/.iex.exs`
  run commands in `lsh`.
- `mix` runs in the project in the current directory, in an Erlang VM
  of its own (not Lepton's), as you: Hex, archives and
  [Phoenix](phoenix.html) work as elsewhere, and so does `iex -S mix`.
- Commands can be added at runtime with `Lepton.Commands.register/2`, or
  by [packages](packages.html#packages-that-add-commands).

## Help and information

`help` lists every command, and `help CMD` gives one's usage in a line or
two. `man CMD` shows its manual page: what it does, every option, and
examples. Every command has one, and so does each shell builtin (`man
cd`, or `man builtins` for them all).

To find the page for something when you don't know the command,
`apropos` searches the pages' names and summaries, and with `-t` their
whole text:

```sh
man ls              # the manual page, in the pager: Space, /search, q to quit
apropos usb         # pages whose name or summary mentions usb (man -k usb)
apropos -t "caps lock"  # ... or whose text does, with the words around it
apropos -a disk usb # pages that mention both
whatis grep         # grep's one-line summary (man -f grep)
man ls | grep -- -h # plain text when it isn't a terminal
```

`MANWIDTH` sets the width pages are laid out at (by default the
terminal's, up to 80 columns). The same pages are on this site:
[manual pages](man.html).

`keys` shows the bindings loaded from your dotfiles, `neofetch`
summarises the system, and `credits` says who made Lepton. The login
message and `help` point here, to <https://trylepton.app/docs/>.

## Self-tests

`lepton-test` runs Lepton's ExUnit test suite inside the running system:
mounts, drivers, DHCP, the shell, editor, multiplexer, git, packages and
services. `--only TAG` and file arguments pick tests.

<!-- commands: ps top kill pgrep pkill lsof df du ncdu cloc free mount poweroff reboot battery power resize pbcopy pbpaste iex elixir mix help man apropos whatis keys neofetch lepton-test -->
