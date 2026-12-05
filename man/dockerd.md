## DESCRIPTION

Docker's daemon (Docker Engine: `dockerd`, with containerd and runc),
which runs containers. `sudo app install docker` installs it from
Alpine's packages and starts it as the `docker` service, which then
starts at boot. docker(1) is the command that talks to it.

Lepton does what a Linux distribution's packaging would: before
`dockerd` starts, it mounts cgroup v2 at `/sys/fs/cgroup` (containers'
resources are limited through it), loads the kernel modules for
Docker's bridge network and its NAT, and turns on IP forwarding. Lepton
runs from memory, where the usual way of switching a container to its
own root can't work, so dockerd is told to use another
(`DOCKER_RAMDISK=true`).

Images, containers and volumes are kept in `/var/lib/lepton/docker`: on
an installed system, on its data partition, so they stay; on the live
ISO, in memory, gone at shutdown. `sudo app remove docker` leaves them:
`sudo rm -rf /var/lib/lepton/docker` (with the service stopped) frees
the space.

## COMMANDS

- `dockerd`, `dockerd status`: installed or not, running or not, at boot
  or not, where images are kept, and whether cgroups are mounted.
  Exit status 0 when it's running.
- `dockerd server`: run dockerd in the foreground (what the service
  runs; root), after getting the system ready as above.

## EXAMPLES

```
sudo app install docker
dockerd
svc logs docker
sudo svc restart docker
sudo svc disable docker
```

## FILES

- `/run/docker.sock`: its socket (root and the `sudo` group).
- `/var/lib/lepton/docker`: images, containers, volumes.
- `/etc/docker/daemon.json`: Docker's settings, if you write one
  (`sudo svc restart docker` after a change).
- `svc logs docker`: its log.

## SEE ALSO

docker(1), svc(1), app(1)
