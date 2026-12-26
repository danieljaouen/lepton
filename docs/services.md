---
title: Services (svc)
order: 7
section: system
summary: Start, stop and restart long-running programs, and start them at boot, with systemd's unit files.
---

# Services: svc

`svc` (also `systemctl`) runs programs in the background, restarts them
when they fail, starts them at boot and keeps their logs. Anyone can look;
changing services takes [sudo](users.html).

```sh
svc                              # every service: state, PID, uptime
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock      # start now, and at every boot
svc logs clock -f                # follow its output; C-c stops
sudo svc disable --now clock
```

| Command | What it does |
|---|---|
| `svc status NAME` | details, and the last 10 log lines |
| `svc start`, `stop`, `restart NAME…` | control services |
| `svc enable`, `disable [--now] NAME` | start at boot, or not (`--now`: start or stop it too) |
| `svc logs NAME [-n N] [-f]` | the log (also `journalctl -u NAME`) |
| `svc new NAME COMMAND…` | make a service |
| `svc edit NAME`, `svc cat NAME` | edit its unit file in [le](editor-modes.html#unit-files-systemd-mode), or show it |
| `svc is-active`, `is-enabled NAME` | for scripts: exit status 0 means yes |

## Unit files

A service is a `NAME.service` file in systemd's format. Yours are in
`/root/.config/lepton/services/`; Lepton's are in `/etc/lepton/services/`.
Yours win over Lepton's of the same name.

```ini
[Unit]
Description=Static web server for ~/public (port 8080)
After=network-online.target   # wait for a network address

[Service]
ExecStart=mkdir -p ~/public && httpd -p 8080 ~/public
Restart=on-failure      # no (the default), on-failure or always
RestartSec=2            # seconds before a restart (default 1)
Environment=GREETING=hi "NAME=a b"
WorkingDirectory=~      # must exist; default: the account's home
User=www-data           # run as this account (default: root)
TimeoutStopSec=5        # wait this long before killing on stop

[Install]
WantedBy=multi-user.target   # in a shipped unit: on by default
```

`ExecStart` is any shell command line. Other keys are ignored, and
`svc status` lists them.

## Order: After, Requires, Wants

| Key | Meaning |
|---|---|
| `After=docker.service` | if Docker is starting too, wait until it is up |
| `After=network-online.target` | wait until the network has an address |
| `Requires=docker.service` | start Docker first, and stop with it; don't start if it can't |
| `Wants=docker.service` | start Docker first, but start anyway if it fails |

A wait ends after 90 seconds, and the service starts anyway.

## Running as another account: User

A service runs as root unless it has `User=`. {#running-as-another-account-user}
For a web app, use `www-data`, an account made for that: it has no rights
but over the files you give it.

```sh
sudo chown -R www-data /srv/myapp
```

[`httpd`](web.html) itself needs root for ports below 1024.

## How services behave

- Stopping a service ends everything it started.
- A service that exits with an error is `failed`, and `Restart=` decides
  whether it comes back. After 5 starts in 10 seconds, Lepton gives up
  until you start it yourself.
- The log is `/var/lib/lepton/log/NAME.log`.
- Every service is stopped cleanly before power-off.

## Services that come with Lepton

| Service | What it does | On by default |
|---|---|---|
| `cron` | [scheduled jobs](cron.html) | yes |
| `ntpd` | [the clock and time zone](time.html) | yes |
| `cups` | [printing](printing.html) | yes |
| `sshd` | [the SSH server](ssh-server.html) | no |
| `firewall` | [the firewall](firewall.html): other machines reach only the ports allowed | no |
| `httpd` | [the web server](web.html), on `/root/public` and port 8080 | no |
| `postgresql` | [PostgreSQL](postgresql.html), once set up | no |
| `hello` | says hello every two seconds, to try things with | no |

Apps such as [Docker](docker.html) and [Tor](tor.html) add theirs.

## Limits

No `Before=`, `BindsTo=`, timers (use [cron](cron.html)), socket
activation or resource limits. A service counts as up once it has started;
only Docker is asked whether it is ready.

<!-- commands: svc journalctl -->
