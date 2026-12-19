---
title: Time and time zones
order: 9
section: system
summary: The clock is kept right over the network, and the time zone is found for you or set by hand.
---

# Time and time zones

Lepton sets its clock and finds your time zone by itself, with the `ntpd`
service.

```sh
timedatectl                              # local time, UTC, the zone, the last check
timedatectl list-timezones america       # zone names
sudo timedatectl set-timezone Europe/Paris
sudo timedatectl set-timezone auto       # back to finding it
TZ=Asia/Tokyo date                       # another zone, for one command
```

## The clock

`ntpd` asks `pool.ntp.org` and `time.cloudflare.com`; change them in
`/etc/ntp.conf`. `svc logs ntpd` shows each correction.

If something else sets the clock, such as a VM's host, turn this off with
`sudo timedatectl set-ntp no`. `sudo ntpd -q` sets it once.

## The time zone

Unless you choose one, Lepton looks the zone up from your network's public
address, at <https://ipapi.co> (or <http://ip-api.com>), when the network
comes up and every six hours. It follows you when you travel. Once you set
a zone by hand, no lookups are made.

The zone applies to everything: `date`, logs, [cron](cron.html), git, the
desktop's clock and Firefox.

<!-- commands: timedatectl ntpd date -->
