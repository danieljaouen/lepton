# Privilege separation in Lepton: a design

Status: proposed (November 2026). Step 1 is implemented in 1.51.0 (`elixir`,
`iex` and `.exs` scripts run as the user, in VMs of their own: `Lepton.UserVM`);
this document is about step 2, with step 3 sketched at the end.

## Why

Lepton's userland is one Erlang VM, PID 1, running as root. It is the
shell, every command, the desktop (Photon), the services (sshd, httpd,
cron, Torrents), and the code that talks to devices. Accounts are real
(their user IDs are real, files belong to them, native programs run as
them through `Lepton.RunAs`), but inside the VM a user is a value in a
`%Lepton.Ctx{}`: what they may do is decided by Lepton's own checks
(`Lepton.Users.check_read/2`, `check_write/2`, `root: true` commands,
`sudo`'s password), in a process that may do anything.

Two consequences:

1. **A bug in a check is a way to root.** So is any code path that
   forgets one.
2. **Code run on behalf of a user runs as root.** Step 1 moved the
   obvious ones out (`elixir`, `iex`, `.exs` scripts, lpm packages), but
   every command and the shell itself still run in the root VM, and
   every service that parses data from the network (sshd, httpd, the
   torrent client and DHT, Photon's Wayland clients, the bridge) runs as
   root: a remote-code-execution flaw in any of them is root on the
   machine. The hex.pm incident of 23 November 2026 was exactly that
   shape: crafted Erlang terms reaching a decoder in a server VM, and
   from there `{module, function, args}` executed as the VM's user.

The fix is the Unix one: do work as the user it's for, and keep the
privileged part small, behind a narrow interface that the kernel, not
Lepton's code, says who is calling.

## The shape

```
                 ┌───────────────────────────── root ──────────────────────────────┐
  kernel ◄────── │ system VM (PID 1)                                               │
                 │   init, mounts, devices (TTYs, input, sound, USB, Wi-Fi), the   │
                 │   process table, services' supervisor, Photon (display, input), │
                 │   users and passwords, app installs, the "system" protocol      │
                 └──────▲────────────────▲──────────────────────▲──────────────────┘
                        │ /run/lepton/system.sock (SO_PEERCRED: uid, pid)
          ┌─────────────┴──────┐  ┌──────┴─────────────┐  ┌─────┴──────────────────┐
          │ session VM (alice) │  │ session VM (bob)   │  │ service VM (httpd)     │
          │  lsh, commands,    │  │  lsh over SSH      │  │  as the `httpd` account │
          │  le, ncdu, apps'   │  │                    │  │                        │
          │  native programs   │  │                    │  │                        │
          └────────────────────┘  └────────────────────┘  └────────────────────────┘
```

- **The system VM** stays PID 1 and root, and keeps only what needs root
  or is shared by everyone: boot and shutdown, mounts and the data
  partition, device drivers' user space (the TTY layer, input, sound,
  USB drives, Wi-Fi, Bluetooth), the process table, Photon (it owns the
  framebuffers and input devices), accounts and passwords, the service
  supervisor, app installation.
- **A session VM** per login (the console's, each SSH login, each of
  Photon's terminal windows, each tmux server) runs as that user: lsh,
  every Lepton command, `le`, and the native programs started from
  them. It holds no privileges: the kernel stops it from reading
  others' files or changing the system.
- **The system protocol** is how a session asks the system VM for what
  it can't do itself.

## The system protocol

A Unix socket, `/run/lepton/system.sock`, mode 0666. On accept, the
system VM reads the peer's credentials (`SO_PEERCRED`: uid, gid, pid)
from the kernel; that, not anything the client says, is who's asking.

Frames: a 4-byte length, then a term. **Never `binary_to_term/1`**: the
decoder is `binary_to_term(frame, [:safe])` followed by a strict shape
check (a whitelist of request tuples, each field's type checked), so no
new atoms, no funs, no structs whose protocols could be invoked
(`inspect`, `String.Chars`) on attacker data. Nothing from a frame is
ever `apply`ed. Requests (the first set):

| Request | Who may | Does |
|---|---|---|
| `{:tty, :open \| :write \| :read \| :mode \| :size, tty}` | the TTY's session owner | terminal I/O (or pass the session a pty fd: below) |
| `{:proc, :register \| :list \| :signal, ...}` | anyone; `signal` only own processes (root: any) | the process table (`ps`, `kill`, jobs) |
| `{:sudo, password, argv}` | sudoers | run `argv` as root in a root session VM, after the password |
| `{:mount, :eject, dev}`, `{:media, :list}` | users at the console | USB drives |
| `{:sound, :volume, ...}`, `{:wifi, ...}`, `{:bluetooth, ...}` | users at the console | devices |
| `{:photon, :connect}` | the session that owns the display | Photon's Wayland socket is already a file with permissions; this just finds it |
| `{:app, :install \| :remove, name}` | root (through sudo) | apps |
| `{:svc, :start \| :stop \| :status, name}` | owner of a user service; root for system ones | services |
| `{:notify, ...}`, `{:clipboard, ...}` | the display's session | notifications, clipboard |

"At the console" means the session's TTY is the console or a Photon
window: the logind idea, without logind.

**Not distributed Erlang.** Connecting VMs with `net_kernel` would
give any session full RPC into the system VM (the cookie is the only
barrier); the protocol above is deliberately small.

## Sessions

- **Login.** The console's getty (today `Lepton.Application` starts
  `Shell.login/1` on tty1), sshd and Photon's terminal windows ask the
  system VM to start a session: it starts `erlexec` with Lepton's code
  and the `session` boot script as the user (through `runas`, as
  `Lepton.MixVM` already does for `mix`), passes it the TTY (see below),
  and registers it in the process table.
- **Terminals.** The simplest correct thing: the system VM allocates a
  pseudo-terminal per session (it owns the real console and the
  Photon/SSH byte streams), and gives the session VM the pty's slave,
  which the session opens as its stdin/stdout. Lepton's `TTY` module
  then runs in the session over the pty (raw mode, sizes, signals through
  the line discipline), and the system VM copies bytes between the
  pty's master and the real terminal. This also removes the special
  `script` path for native programs: they inherit a real terminal.
- **Startup time.** A BEAM with Lepton's code boots in roughly
  0.3–0.6 s on the user's machine (more when emulated). A warm spare
  session VM per user, started after login and handed the next
  terminal, hides it.
- **Memory.** Each session VM costs about 30–60 MB. With the shell and
  commands only (no desktop code loaded) it should stay near the low
  end; the boot script loads what lsh needs, and the rest on demand.

## What moves

| Today (root VM) | After |
|---|---|
| `Lepton.Shell`, `Exec`, `Builtins` | session VM |
| Commands (`Lepton.Commands.*`) | session VM; the few that need root (`mount`, `lepton-install`, `chroot`, `useradd`, `poweroff`) go through `sudo` (a root session VM) or a protocol request |
| `le`, `ncdu`, `fzf`, Torrents' UI, Radio, the Media Player | session VM |
| `Lepton.Proc` (the process table) | system VM; sessions register their processes and ask for `ps`/`kill` |
| `Lepton.TTY` | session VM over a pty; the system VM keeps the real console and copies |
| Photon | system VM (owns the displays and input); terminal windows' shells move to sessions |
| `Lepton.Users` (passwords) | system VM; sessions see the public part (names, uids, homes) through the protocol or `/etc/passwd` |
| sshd | system VM until step 3; after authentication it asks for a session as the user |
| httpd, Torrents, cron jobs | service VMs as service accounts (step 3); cron starts a session VM per job's user |
| `Lepton.Bridge` | each session VM serves its own user's bridge socket (it already checks the socket's owner) |
| Notifications, clipboard | system VM, through the protocol |

## How to get there (stages)

Each stage ships on its own and keeps everything working.

1. **The protocol and a session VM for `su -`/`sudo -i`** (a root
   session) and for `lsh` started explicitly (`lsh --session`), with the
   pty design. Proves boot, terminals, the process table and the protocol
   without changing what anyone gets by default.
2. **Photon's terminal windows and tmux panes in session VMs.** The
   commands that need root move behind `sudo`. Measure memory and
   startup; add the warm spare.
3. **SSH logins in session VMs.** After authentication, sshd hands the
   connection to a session.
4. **The console login in a session VM.** The root VM no longer runs
   any user's shell. From here, `Users.check_*` in commands becomes
   defence in depth: the kernel enforces the rest.
5. **Cron jobs and user services in session VMs** as their users.

## Step 3, sketched

- **sshd, split as OpenSSH's is:** the network-facing part (key exchange,
  parsing, authentication) in an unprivileged VM or OS process with no
  access to anything but its socket, talking to a small privileged
  monitor that checks credentials and starts the session. A flaw before
  authentication then reaches an empty, unprivileged process.
- **httpd, Torrents, the DHT** as service accounts (`httpd`,
  `torrents`) in service VMs, with only their own data folders.
- **Photon's clients** already run as the user (native programs); the
  compositor's parsing of their messages stays in the system VM, so it
  gets the same treatment as the protocol: strict decoding, no `apply`.
- Optionally Linux namespaces (mount, network) and seccomp for service
  VMs and apps.

## Risks and open questions

- **Device ownership.** Sound and input are in the system VM; native
  programs open `/dev/snd` themselves today (Firefox through alsa-lib).
  Device node permissions (a group for console users) must follow the
  session, as logind does with ACLs.
- **`ps` and job control across VMs.** Job control within a session is
  local; `ps` shows everyone's through the system VM; `kill` of another
  user's process is refused by the system VM (root may).
- **Debugging.** More VMs, more logs: each session logs to the system
  log through the protocol, tagged with its user.
- **Tests.** The host test suite runs everything in one VM; session
  behaviour needs VM tests (the harness already boots and logs in).
- **Backwards compatibility.** Users' crontabs, lpm packages and
  `~/.iex.exs` keep working; only where they run changes.
