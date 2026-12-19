---
title: A web app behind httpd
order: 3
section: servers
summary: Put HTTPS in front of a Phoenix app, or any other, step by step.
---

# A web app behind httpd

`httpd -x http://127.0.0.1:4000` passes every request on to an app, as
nginx does, WebSockets included. The app gets plain HTTP, and these
headers:

| Header | Says |
|---|---|
| `X-Forwarded-For` | the browser's address |
| `X-Forwarded-Proto` | `https` or `http` |
| `X-Forwarded-Host` | the name asked for |
| `X-Forwarded-Port` | the port asked for |

## A Phoenix app, step by step

{#a-new-phoenix-app-step-by-step}This starts from an app that runs: see [Phoenix](phoenix.html). It uses
`myapp.local` for development, and `myapp.example.com` on the internet.

**1. Listen on this machine only**, so that only `httpd` reaches the app.
In `config/dev.exs`, and in `config/runtime.exs` for production:

```elixir
config :myapp, MyappWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4000]
```

**2. Tell the app its address.** Phoenix builds links from `url`, and
LiveView accepts only the addresses in `check_origin`:

```elixir
config :myapp, MyappWeb.Endpoint,
  url: [host: "myapp.local", scheme: "https", port: 443],
  check_origin: ["https://myapp.local"]
```

**3. Have it believe the headers.** In `lib/myapp_web/endpoint.ex`, before
`plug Plug.Session`:

```elixir
plug Plug.RewriteOn, [:x_forwarded_for, :x_forwarded_host, :x_forwarded_port, :x_forwarded_proto]
```

**4. Make the name and its certificate:**

```sh
echo '127.0.0.1 myapp.local' | sudo tee -a /etc/hosts
sudo cert local myapp.local localhost 127.0.0.1
```

**5. Run both:**

```sh
mix phx.server &
sudo httpd -p 80 -s 443 -r -x http://127.0.0.1:4000
```

Visit <https://myapp.local/>. If LiveView keeps reloading, `check_origin`
doesn't match the address in the browser.

**6. Keep them running.** Make the app a service, as in
[Phoenix](phoenix.html#4-run-it-as-a-service), and put the site in
[`httpd`'s config file](web.html#the-config-file).

## On the internet

With a domain that points at this machine, and ports 80 and 443 reaching
it:

1. In `config/runtime.exs`, set `url` and `check_origin` to
   `myapp.example.com`.
2. With `httpd` running on port 80, get a
   [certificate](certificates.html#for-the-internet-lets-encrypt):
   `sudo cert letsencrypt -m you@example.com myapp.example.com`.
3. `sudo svc restart myapp`.

## Behind a tunnel or another proxy

When a request comes from this machine or a private network, such as from a
Cloudflare Tunnel's `cloudflared`, `httpd` keeps that proxy's headers. So
the app still hears `https` and the visitor's address, and isn't sent in
circles ("too many redirects"). From anywhere else, such headers are
replaced, so nobody can pretend.

<!-- commands: httpd cert -->
