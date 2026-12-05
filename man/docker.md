## DESCRIPTION

Docker's own command line, as on any other Linux: run containers, and
build, pull and manage images and volumes. `docker compose` (Compose)
and `docker buildx` (Buildx) come with it. Docker is Alpine's Docker
Engine, installed as an app (`sudo app install docker`), which starts
the `docker` service; see dockerd(1).

COMMAND and its arguments are Docker's: `docker --help`, or
`docker COMMAND --help`, lists them, and Docker's documentation
(docs.docker.com) describes them. On a terminal, `docker run -it` gets
one.

**Who may use it**: root, and the members of the `sudo` group. Docker's
socket gives whoever can use it root's rights (a container can mount
the whole disk), which is what `sudo` gives already, so the socket
belongs to the `sudo` group and Lepton runs `docker` for its members
with that group. Anyone else is told so; `sudo docker ...` works for
them as for any root command.

## EXAMPLES

```
docker run --rm hello-world
docker run -it --rm alpine sh
docker run -d -p 8080:80 --name web nginx
docker ps
docker logs web
docker compose up -d
docker build -t myapp .
docker images
docker system prune
```

## ENVIRONMENT

- `DOCKER_HOST`: the daemon to talk to (default `unix:///run/docker.sock`,
  Lepton's).

## FILES

- `~/.docker/config.json`: your settings and registry logins
  (`docker login`).

## SEE ALSO

dockerd(1), svc(1), app(1)
