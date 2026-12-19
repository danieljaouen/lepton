---
title: Virtual machines (vm)
order: 13
section: system
summary: Run arm64 virtual machines inside Lepton with QEMU, at full speed with nested virtualization.
---

# Virtual machines

`vm` runs arm64 guests (Lepton itself, or any arm64 Linux) with QEMU.
They have no display: you use their serial console, or SSH.

```sh
sudo app install qemu                     # QEMU (about 31 MB)
vm create test -i ~/lepton.iso            # a machine that starts Lepton's ISO
vm start test -c                          # start it, with its console
```

| Command | What it does |
|---|---|
| `vm` | list your machines |
| `vm create NAME [-m MB] [-c CPUS] [-s SIZE] [-i ISO] [-f HOST:GUEST]` | make one (by default 2048 MB, 2 CPUs, a 16G disk) |
| `vm start NAME [-c]` | start it (`-c`: with its console) |
| `vm console NAME` | its console; `C-]` leaves it running |
| `vm log NAME` | what its console printed lately |
| `vm stop NAME [-f]` | press its power button (`-f`: end it at once) |
| `vm set NAME KEY=VALUE...` | change `memory`, `cpus`, `iso`, `forward` |
| `vm info NAME`, `vm delete NAME` | show its settings, remove it |

A machine is a folder, `~/VMs/NAME`. It runs as you, and goes on after you
close the terminal. After installing from an ISO, `vm set NAME iso=` takes
the ISO out.

The guest reaches the network by itself, and Lepton at 10.0.2.2. To reach
the guest, forward a port: with `vm set test forward=2222:22`,
`ssh -p 2222 root@localhost` goes to its SSH server.

## At full speed: nested virtualization

Machines run at full speed when Lepton has KVM (`/dev/kvm`). Without it
they work, many times slower. `vm info NAME` says which.

When Lepton is itself a VM, that takes **nested virtualization**: a Mac
with an M3 or later chip, on macOS 15 or later.

- With `mix lepton.qemu`, add `--nested`.
- In UTM, set the QEMU machine option `virtualization=on`, and boot from
  the kernel image (`vmlinuz`, `initrd.img`, and the command line in
  `grub.cfg`, all on the ISO).

To build and test Lepton in a machine like this, see
[Building Lepton on Lepton](building.html).

<!-- commands: vm -->
