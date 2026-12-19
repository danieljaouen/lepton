---
title: Processes, memory and power
order: 1
section: system
summary: See and stop what runs, find open files, what happens when memory runs out, disk space, and power.
---

# Processes, memory and power

## Processes

```sh
ps                   # Lepton's processes
ps -e                # and the Linux ones: Firefox, daemons, kernel threads
top                  # live; q quits
pgrep firefox        # find by name
kill 412             # end one (kill -9: at once)
pkill firefox        # by name
```

Lepton's programs have plain PIDs (`412`). Linux programs' PIDs start with
a `k` (`k1058`), and `kill` takes those too. You can stop your own
processes; anyone else's take `sudo`.

For jobs in the shell, see
[Pipelines, redirection and jobs](shell.html#pipelines-redirection-and-jobs).
To keep a program running after you log out, make it a
[service](services.html).

## Open files: lsof

```sh
lsof ~/log.txt                    # who has it open
lsof -i :22                       # who listens on, or is connected to, port 22
sudo lsof +D /media/sdb1          # what keeps a drive busy
kill $(lsof -t ~/log.txt)         # end them
```

Without `sudo` you see only your own processes. A file in an editor isn't
listed: `le` and most programs read a file and close it.

## Disk space

```sh
df -h ~              # free space on the disk your files are on
ncdu                 # browse what takes space, largest first
du -sh ~/Downloads
```

## When memory runs out

Lepton has no swap, and Firefox uses most of the memory. When it runs
short:

1. At 10% left, Firefox unloads tabs you haven't used for a while. They
   load again when you go back to them.
2. At 5% left, Lepton stops Firefox's largest tab ("Gah. Your tab just
   crashed."; **Reload Tab** brings it back), or else the largest app.

`dmesg` shows each program Lepton stopped, and `free -h` the memory left.
If it happens often, give the VM more memory (in UTM: **System** →
**Memory**).

## Power

```sh
sudo poweroff        # save everything and switch off
sudo reboot
battery              # on a laptop: the charge and the time left
power                # what the power key and the lid do
sudo power lid poweroff      # change it (or: nothing)
```

Lepton warns when the battery is at 10% and 5%. In UTM, **Request power
down** is the same as `poweroff`.

## Terminals

Full-screen programs follow your terminal window's size. On a serial
console, `resize` sets it by hand. `NO_COLOR=1` turns colours off.

<!-- commands: ps top kill pgrep pkill lsof df du ncdu free mount poweroff reboot battery power resize cloc -->

## See also

- [What is kept, and /etc](persistence.html) {#storage-and-persistence}
- [Logs](logs.html) {#logs}
- [The clipboard](clipboard.html) {#clipboard}
- [Other Linux systems: chroot](chroot.html) {#other-linux-systems-chroot}
- [Elixir and Erlang](elixir.html) {#elixir-and-erlang}
- [Finding help](help.html) {#help-and-information}
