---
title: Docker
order: 12
section: system
summary: Run Docker containers, with Compose and Buildx, and start them at boot.
---

# Docker

```sh
sudo app install docker
```

This installs Alpine's Docker Engine, with Compose and Buildx (about
95 MB), and starts it as a [service](services.html), now and at every
boot. Then:

```sh
docker run --rm hello-world
docker run -it --rm alpine sh        # a shell in a container
docker run -d -p 8080:80 nginx       # a web server, on port 8080 here
docker compose up -d                 # a Compose project, in its folder
docker build -t myapp .
```

Images need an `arm64` build. The official ones, and most others, have
one.

A port that `-p` publishes is open to other machines even while the
[firewall](firewall.html) is on: Docker forwards it to the container,
which the firewall doesn't filter. To publish it to this machine only,
give the loopback address: `-p 127.0.0.1:8080:80`.

Root and the members of the `sudo` group may use Docker. It gives them
root's rights, which they have already.

## Containers that start at boot

The simplest way is Docker's own restart policy:

```sh
docker run -d --restart unless-stopped nginx
```

Or make the container a service, with `docker run` in the foreground
(without `-d`): {#a-container-as-a-service}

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

## Looking after it

```sh
dockerd                              # running? at boot? where are the images?
svc logs docker
sudo app update docker               # then restart the service, which stops containers
sudo svc restart docker              # also after changing /etc/docker/daemon.json
docker system prune                  # free what nothing uses
```

Images, containers and volumes are in `/var/lib/lepton/docker`. An
installed system keeps them. `sudo app remove docker` leaves them there,
for you to delete.

<!-- commands: docker dockerd -->
