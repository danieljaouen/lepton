---
title: Hosting a Phoenix application
order: 5
section: servers
summary: From nothing to a Phoenix app in production: the database, mix, live reload, and a service.
---

# Hosting a Phoenix application

This page goes from nothing to a [Phoenix](https://www.phoenixframework.org/)
app that runs as a service. Give the VM at least 4 GB of memory.

## 1. Set up once

```sh
sudo postgresql setup                       # the database
sudo app install mix-tools                  # git and inotifywait, for mix
mix local.hex --force
mix local.rebar --force
mix archive.install hex phx_new --force     # the Phoenix generator
```

See [PostgreSQL](postgresql.html) for the database.

## 2. Create the app and develop

In your home, as yourself:

```sh
mix phx.new myapp --no-install
cd myapp
mix deps.get
mix ecto.create             # builds everything the first time: a few minutes
mix phx.server
```

Open <http://localhost:4000> in [Firefox](firefox.html). Save a template,
and the page reloads by itself. `C-c` stops the server, and
`iex -S mix phx.server` runs it with IEx.

`mix` has no C compiler. For `mix phx.gen.auth`, add
`--hashing-lib pbkdf2`, since the default, bcrypt, needs one.

## 3. Build for production

Give the app a database role of its own, and build it as root in `/srv`:

```sh
psql -c "CREATE ROLE myapp LOGIN PASSWORD 'a long secret' CREATEDB"
sudo -i
git clone https://github.com/you/myapp.git /srv/myapp
cd /srv/myapp
export MIX_ENV=prod
mix deps.get --only prod
mix compile                         # before assets.deploy, which needs it
mix assets.deploy
export DATABASE_URL=ecto://myapp:SECRET@localhost/myapp_prod
mix ecto.create
mix ecto.migrate
mix phx.gen.secret | tail -1        # copy this: SECRET_KEY_BASE
```

In `config/runtime.exs`, change the endpoint's
`ip: {0, 0, 0, 0, 0, 0, 0, 0}` to `ip: {127, 0, 0, 1}`, so that only the
web server reaches the app.

## 4. Run it as a service

Still as root, `svc edit myapp`:

```ini
[Unit]
Description=myapp (Phoenix)
Wants=postgresql.service
After=postgresql.service network-online.target

[Service]
ExecStart=mix phx.server
WorkingDirectory=/srv/myapp
User=www-data
Restart=on-failure
Environment=MIX_ENV=prod PORT=4000 PHX_HOST=myapp.example.com
Environment=DATABASE_URL=ecto://myapp:SECRET@localhost/myapp_prod
Environment=SECRET_KEY_BASE=PASTE_IT_HERE
```

```sh
chown -R www-data /srv/myapp             # the app runs as www-data
sudo -u www-data mix local.hex --force   # which needs Hex of its own
svc enable --now myapp                   # now, and at every boot
svc logs -f myapp
```

See [Services](services.html) for more about unit files.

## 5. Put HTTPS in front of it

[A web app behind httpd](web-apps.html) does this step by step, with the
settings Phoenix needs.

## 6. Update the app

```sh
sudo -i
cd /srv/myapp && git pull
export MIX_ENV=prod
mix deps.get --only prod && mix compile && mix assets.deploy
DATABASE_URL=ecto://myapp:SECRET@localhost/myapp_prod mix ecto.migrate
chown -R www-data /srv/myapp
svc restart myapp
```

## 7. Back up the database

```sh
pg_dump myapp_prod > /root/myapp-$(date +%F).sql     # make a backup
psql myapp_prod < /root/myapp-2026-11-21.sql         # restore into an empty database
```

For one every night, add a line to root's [crontab](cron.html):

```sh
0 3 * * * pg_dump myapp_prod > /root/backups/myapp.sql
```

## When something goes wrong

| What you see | What to do |
|---|---|
| `the "git" executable is not available`, or no live reload | `sudo app install mix-tools` |
| `connection refused` on port 5432 | `sudo svc start postgresql` |
| `password authentication failed` | the role's password differs from the app's settings |
| a dependency fails with `make` or `cc` | it needs a C compiler: use a pure-Elixir one |
| `could not find static manifest` | `mix compile`, then `mix assets.deploy`, with `MIX_ENV=prod` |
| `Mix requires the Hex package manager` | `sudo -u www-data mix local.hex --force` |
| `permission denied` under `_build` or `priv` | `sudo chown -R www-data /srv/myapp` |
| the service restarts over and over | `svc logs myapp`: often a missing `Environment=` |
