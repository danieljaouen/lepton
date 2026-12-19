---
title: Logs
order: 3
section: system
summary: Where Lepton's, the kernel's and the services' logs are, and rotating logs of your own.
---

# Logs

```sh
less /var/log/messages       # Lepton's log, with the kernel's messages
dmesg                        # the kernel's alone
svc logs sshd                # one service's
```

Times in `/var/log/messages` are UTC. Services' logs are in your
[time zone](time.html).

On an installed system, the logs are kept across restarts. At each boot,
the last one's moves to `/var/log/messages.previous`, and older ones to
`messages.previous.2` up to `.5`. After a crash, look there. If Lepton
itself stops, it leaves `/var/log/erl_crash.dump`.

## Rotating logs

`logrotate` compresses the logs once a week and keeps the last four. For
logs of your own, add a file in `/etc/logrotate.d/`:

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
sudo logrotate -d /etc/logrotate.conf   # what it would do
sudo logrotate -f /etc/logrotate.conf   # rotate everything now
```

<!-- commands: dmesg logrotate -->
