---
title: Databases (PostgreSQL)
order: 6
section: servers
summary: Set up PostgreSQL with one command, use psql, and connect your apps.
---

# Databases: PostgreSQL

```sh
sudo postgresql setup
```

installs PostgreSQL 18 (about 18 MB), creates a database cluster, and
starts it now and at every boot. On the [classic desktop](desktop.html),
**Install PostgreSQL** does the same.

```sh
postgresql                  # installed? running? how to connect
svc logs postgresql
sudo svc restart postgresql
```

## psql

```text
$ psql
psql 18.7: PostgreSQL's SQL shell. \? for help, \q or C-d to quit.
postgres=# create table notes (id serial primary key, body text);
CREATE TABLE
postgres=# insert into notes (body) values ('hello');
INSERT 0 1
postgres=# \q
```

End each statement with `;`. `\l` lists the databases, `\c NAME` connects
to one, `\dt` lists its tables and `\d NAME` describes one.

```sh
psql -c 'select version()'
psql myapp_dev < schema.sql
createdb myapp_dev
pg_dump myapp_dev > myapp.sql
```

PostgreSQL's other tools are there too.

## Connecting your app

PostgreSQL listens on `localhost:5432`, for this machine only
(`127.0.0.1` and `[::1]`, IPv6's `127.0.0.1`). The
`postgres` role's password is `postgres`, as a new
[Phoenix](phoenix.html) app expects. In the shell, no password is asked.

For anything beyond development, change it, and give each app a role of its
own:

```sh
psql -c "ALTER USER postgres PASSWORD 'a long secret'"
psql -c "CREATE ROLE myapp LOGIN PASSWORD 'another secret' CREATEDB"
```

To reach it from another computer, use an SSH tunnel
(`ssh -L 5432:localhost:5432 alice@lepton`, run there) rather than opening
the port.

## Settings and files

The databases and `postgresql.conf` are in
`/var/lib/lepton/postgresql/18`. After changing a setting, restart the
service.

To remove PostgreSQL but keep the databases:

```sh
sudo svc disable --now postgresql
sudo app remove postgresql
```

<!-- commands: postgresql psql -->
