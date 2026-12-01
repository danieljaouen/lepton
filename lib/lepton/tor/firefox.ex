defmodule Lepton.Tor.Firefox do
  @moduledoc """
  Firefox through Tor (`firefox --tor`, the desktop's **Firefox (Tor)**):
  a Firefox of its own, beside the usual one, with a profile of its own
  (`~/.mozilla/lepton-tor`) whose settings send everything to Tor's SOCKS
  port, names too, and never directly, whatever Lepton's proxy is.

  The profile's `user.js`, written at each start, also turns off what
  could reach out around the proxy or tie visits together: WebRTC (it
  can reveal your address), DNS and link prefetching, speculative
  connections, geolocation; it browses privately (nothing kept between
  starts) and resists fingerprinting (Firefox's settings from the Tor
  Browser: a common window size, time zone and fonts). It isn't the Tor
  Browser, which goes further.
  """

  alias Lepton.{Apps, Tor}

  @prefs [
    # every connection through Tor's SOCKS port, names looked up by Tor; never directly
    {"network.proxy.type", 1},
    {"network.proxy.socks", "127.0.0.1"},
    {"network.proxy.socks_port", 9050},
    {"network.proxy.socks_version", 5},
    {"network.proxy.socks_remote_dns", true},
    {"network.proxy.no_proxies_on", ""},
    {"network.proxy.allow_hijacking_localhost", true},
    {"network.proxy.failover_direct", false},
    {"network.trr.mode", 5},
    # what could go around the proxy
    {"media.peerconnection.enabled", false},
    {"network.dns.disablePrefetch", true},
    {"network.prefetch-next", false},
    {"network.predictor.enabled", false},
    {"network.http.speculative-parallel-limit", 0},
    {"browser.urlbar.speculativeConnect.enabled", false},
    {"geo.enabled", false},
    {"network.captive-portal-service.enabled", false},
    {"network.connectivity-service.enabled", false},
    # nothing kept between starts; harder to recognise
    {"browser.privatebrowsing.autostart", true},
    {"privacy.resistFingerprinting", true},
    {"privacy.firstparty.isolate", true},
    {"browser.startup.page", 1},
    {"browser.startup.homepage", "https://check.torproject.org/"},
    {"browser.shell.checkDefaultBrowser", false},
    # (Firefox's own background calls: fewer, all through Tor anyway)
    {"browser.region.update.enabled", false},
    {"browser.region.network.url", ""},
    {"startup.homepage_welcome_url", ""},
    {"startup.homepage_welcome_url.additional", ""},
    {"browser.startup.homepage_override.mstone", "ignore"},
    {"browser.aboutwelcome.enabled", false},
    {"browser.urlbar.suggest.quicksuggest.sponsored", false},
    {"browser.urlbar.suggest.quicksuggest.nonsponsored", false},
    {"datareporting.healthreport.uploadEnabled", false},
    {"toolkit.telemetry.enabled", false}
  ]

  def prefs, do: @prefs

  @doc "The profile's folder in `home`."
  def profile(home), do: Path.join(home, ".mozilla/lepton-tor")

  @doc "The profile's `user.js`."
  def user_js do
    "// Firefox through Tor (Lepton: firefox --tor). Written at each start.\n" <>
      Enum.map_join(@prefs, "", fn {k, v} -> "user_pref(#{JSON.encode!(k)}, #{JSON.encode!(v)});\n" end)
  end

  @doc "What stops it now: nil when it can start, else what to do."
  def problem do
    cond do
      not Apps.installed?("firefox") -> "Firefox isn't installed (sudo app install firefox)"
      not Tor.installed?() -> "Tor isn't installed (sudo tor setup)"
      not Tor.listening?() -> "Tor isn't running (sudo svc start tor)"
      true -> nil
    end
  end

  @doc "Write the profile (yours, 0700) and start Firefox with it, as `ctx`'s user: `{:ok, pid}`."
  def launch(urls, ctx) do
    home = ctx.env["HOME"] || Lepton.Ctx.home(ctx)
    dir = profile(home)

    Lepton.Users.own_new(ctx, dir, fn -> File.mkdir_p!(dir) end)
    File.chmod(dir, 0o700)
    File.write!(Path.join(dir, "user.js"), user_js())
    Lepton.Users.own(ctx, Path.join(dir, "user.js"))

    # (a separate instance: the usual Firefox and this one don't hand pages to each other)
    # (--name: its windows' app id, so the desktop tells them from Firefox's own)
    Apps.launch("firefox", ["--new-instance", "--name", "firefox-tor", "--profile", dir] ++ urls, ctx)
  end
end
