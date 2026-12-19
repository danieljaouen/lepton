## DESCRIPTION

Start the Firefox web browser on the desktop, opening each URL. Run it
from a terminal window in `photon` or `classic`, or from the classic
desktop's icon or Start menu. The first time, Firefox is installed
(which takes `sudo` unless you are root); when updates are due, they
are installed before it starts.

Its fonts cover Chinese, Japanese and Korean (Noto CJK), and Thai,
Hindi, Bengali, Tamil, Khmer, Lao, Myanmar, Arabic (and Persian, Urdu and
Pashto) and Hebrew, besides Latin, Greek and Cyrillic. An install from
before these fonts came with Firefox downloads them on its next start and uses them from the start
after that; `sudo app update firefox`, with Firefox closed, does it at
once.

Firefox is not tied to the terminal it was started from: it keeps
running when that window is closed.

Passkeys are kept in your vault: Firefox sees Lepton as a security key,
and the Passwords window asks before a site makes or uses one (vault(1)).
A real security key you plug in, such as a YubiKey, works for websites
too: Lepton makes it yours when Firefox starts, or when you plug it in
(security-key(1)). With both, the Passwords window asks which to use.

Firefox opens the windows and tabs you had open last time, whether you
quit it or powered off or rebooted with it open (it saves them every 5
seconds). Settings > General > "Open previous windows and tabs" turns
this off.

When Firefox is already running, `firefox URL` opens URL in a new tab
of it (and so does `open`). The running Firefox receives it over a
D-Bus session bus that Lepton starts with Firefox and stops when it
closes. If a Firefox started without that bus (installed before it came
with Firefox) is still open, `firefox` says to close it and start it
again.

Spotify's web player, Netflix and other streaming sites need Widevine,
a DRM plugin from Google: install it with `sudo widevine install`, and
restart Firefox. See widevine(1).

Video calls (Zoom, Meet, Teams) work in Firefox with the camera and the
microphone camera(1) uses; for Zoom, choose "Join from your browser".
Sharing your screen in a call goes through PipeWire (which comes with
Firefox): once Firefox asks, the desktop asks what to share. Click a
window, drag across part of the screen, or press Enter for the whole
screen (Esc: nothing). It stays shared until you stop sharing there,
and goes on at the new size when the screen or the window changes
size.

## OPTIONS

- `--tor`: a Firefox of its own, beside the usual one, that goes through
  Tor: its own profile (`~/.mozilla/lepton-tor`) sends every connection
  to Tor's SOCKS port, names too, never directly, whatever Lepton's
  proxy is. It browses privately (nothing kept), resists
  fingerprinting, and has WebRTC, prefetching and geolocation off. Tor
  must be running (`sudo svc start tor`). It's **Firefox (Tor)** on the
  desktop's Start menu and icons. It isn't the Tor Browser. See tor(1).

## FILES

- `~/.cache/lepton/firefox.log`: Firefox's output.
- `~/.mozilla`: your Firefox profile; `~/.mozilla/lepton-tor`: the one
  `firefox --tor` uses (its `user.js` is written at each start).
- `$XDG_RUNTIME_DIR/bus`: Firefox's session bus, while it runs.
- `~/.cache/lepton/screen-cast.log`: PipeWire's and GStreamer's output
  while something is shared.

## EXAMPLES

    firefox
    firefox https://trylepton.app/
    firefox --tor https://check.torproject.org/

## SEE ALSO

app(1), camera(1), widevine(1), tor(1), photon(1), classic(1), www(1), vault(1), security-key(1), https://trylepton.app/docs/firefox.html
