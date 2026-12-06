---
title: Docker
order: 12
section: system
summary: Docker containers on Lepton: one command installs Docker Engine (with Compose and Buildx) and starts it as a service.
---

# Docker

Lepton runs Docker: Alpine's Docker Engine, with the `docker` command,
Compose and Buildx. It's an [app](apps.html), installed when you want
it:

```sh
sudo app install docker
```

That downloads it (16 packages, about 95 MB) and starts the `docker`
[service](services.html), which then starts at every boot. Then:

```sh
docker run --rm hello-world          # pulls an image from Docker Hub, runs it
docker run -it --rm alpine sh        # a shell in a container
docker run -d -p 8080:80 nginx       # a web server, on port 8080 here
docker compose up -d                 # a Compose project, in its folder
docker build -t myapp .              # an image from a Dockerfile
```

Lepton runs on Arm (aarch64), so containers do too: images need an
`arm64` build. The official images, and most others, have one; Docker
picks it.

<!-- commands: docker dockerd -->

## Who may use it

Root, and the members of the `sudo` group: the first account the
installer makes is one. Docker's socket gives whoever can use it root's
rights (a container can mount the whole disk), so on Lepton it goes with
`sudo`, which gives them already. Anyone else gets "only root and the
sudo group can use Docker".

## Where things are kept

Images, containers and volumes are in `/var/lib/lepton/docker`. On an
installed system that's the data partition, so they stay across
reboots; on the live ISO it's memory, so they're gone at shutdown, and
big images need a VM with the memory for them.

`sudo app remove docker` stops the service and removes Docker, but not
your images: `sudo rm -rf /var/lib/lepton/docker` frees that space too.
`docker system prune` frees what nothing uses.

## The service

`dockerd` (or `dockerd status`) says how Docker is: running or not, at
boot or not, where images are kept.

```sh
svc logs docker                      # what Docker said (also: journalctl -u docker)
sudo svc restart docker              # after changing /etc/docker/daemon.json, or an update
sudo svc disable docker              # don't start it at boot
```

`sudo app update docker` gets a newer Docker; `sudo svc restart docker`
then runs it (which stops running containers, unless they have a
restart policy).

### A container as a service

Two ways to have a container come back at every boot:

- Docker's own restart policy: `docker run -d --restart unless-stopped
  ...` (or `restart: unless-stopped` in a Compose file). Docker starts
  it again when its service starts.
- A [service](services.html) of its own, whose command is `docker run`
  (in the foreground, without `-d`). It waits at boot until Docker
  answers, as if its unit said `After=docker.service`; add
  `Requires=docker.service` to stop it with Docker, and to start
  Docker when it starts:

```ini
[Unit]
Description=Cloudflare Tunnel
Requires=docker.service
After=docker.service network-online.target

[Service]
ExecStart=docker run --rm cloudflare/cloudflared:latest tunnel run --token TOKEN
Restart=always
RestartSec=5
```

## What Lepton does for it

On other Linux systems the distribution's packaging gets the system
ready for Docker. On Lepton, the service does, each time it starts:

- it mounts cgroup v2 at `/sys/fs/cgroup`, through which Docker limits
  what each container may use;
- it loads the kernel modules for Docker's bridge network (`docker0`),
  the virtual cables to containers, and the NAT that gets them to the
  network and publishes their ports, and turns on IP forwarding;
- Lepton runs from memory (its initramfs), where the usual way of giving
  a container its own root (`pivot_root`) can't work, so Docker is told
  to use the other (`DOCKER_RAMDISK=true`).

Lepton has no firewall of its own, so Docker's rules don't collide with
one.
