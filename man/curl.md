## DESCRIPTION

Fetch URL over HTTP or HTTPS and write the response body to standard
output (or to a file). Redirects are followed with `-L`, as curl
does (without it, a redirect's own answer is shown). A URL without a scheme
gets `http://`. HTTPS certificates are verified against the system's
certificate authorities, and Lepton's own (the one `cert local` and
`httpd` sign with).

Over TLS 1.3 the key exchange is post-quantum, `X25519MLKEM768`
(ML-KEM-768 with X25519, as current browsers offer it), with a server
that supports it, and X25519 with one that doesn't; `-k` changes only
the certificate check.

A download is written to its file as it arrives, so a large one (an
ISO) needn't fit in memory, and it may take as long as it needs; so it
is through a pipe. On a terminal, one that takes more than a moment says
how much it has, its speed and how long is left (`-s`: it doesn't).
A file that is there already is replaced.
Binary output (a NUL byte, or bytes that aren't UTF-8) is not printed
on a terminal, where it would garble the screen or end a `tmux`
session: save it with `-o` or `-O`, or print it anyway with `-o -`.
Through a pipe or into a file, it is written as it is.

To save to a file by default, use `wget`.

## OPTIONS

- `-o FILE`, `--output=FILE`: write the body to FILE (`-o -`: standard
  output, binary too).
- `-O`, `--remote-name`: write the body to a file named after the last
  part of the URL's path, in the current folder.
- `-C -`, `--continue-at=-`: go on with the file `-o` or `-O` names from
  where it ends (from the start, if there is none), as after a
  connection that was cut. Nothing is downloaded if it's complete.
  `-C BYTES`: from that byte on. If the server can't do this (status
  33), or answers with an error, the file stays as it is.
- `-I`: send a HEAD request and print the status line and headers.
- `-d DATA`: send DATA as a form POST (with `-H "Content-Type: ..."`,
  as that type).
- `-H HEADER`, `--header=HEADER`: send HEADER (`"Name: value"`) with the
  request; give it again for more. Yours win over curl's own
  (`User-Agent`).
- `-X METHOD`, `--request=METHOD`: GET, POST, PUT, PATCH, DELETE, HEAD
  or OPTIONS (with `-d`, PUT and PATCH send DATA too).
- `-m SECONDS`, `--max-time=SECONDS`: give up after SECONDS (status
  28), as for a stream that never ends. Without it, a download takes as
  long as it takes.
- `-s`: silent: do not report where the body was saved.
- `-k`: do not verify the server's certificate.
- `-x PROXY`, `--proxy=PROXY`: go through PROXY (`http://`, `socks5://`,
  `socks5h://`, ...) instead of the configured one.
- `--noproxy=HOSTS`: reach these hosts directly (`*` for all).
- `-L`, `--location`: follow redirects.
- `-w FORMAT`, `--write-out=FORMAT`: after the transfer, print FORMAT
  on standard output, with `%{http_code}` (`000` when no answer came),
  `%{size_download}`, `%{content_type}` and `%{url_effective}` filled
  in; `\n` and `\t` are a newline and a tab, `%%` a `%`.

Options that take a value take it as the next argument too
(`--output FILE`, as `--output=FILE`).

## PROXIES

Requests go through the system's proxy, if one is set (see `proxy`), or
through `https_proxy`, `http_proxy` or `all_proxy` when set.

## EXIT STATUS

0 on success, 22 if the server answered with an HTTP error (400 or
above), 23 if the output couldn't be written (binary refused on a
terminal, `-O` with no file name in the URL, no space, or not yours to
write). A failed request says
why, as curl does, with curl's status: 6 the name couldn't be resolved,
7 the connection failed (refused, no route), 28 it timed out, 35 the
TLS handshake failed, 60 the server's certificate isn't trusted (`-k`
connects anyway), 52 the server sent nothing, 18 the connection ended
before all of it came (go on with `-C -`), 33 the server can't send the
rest of a file, 56 receiving failed.

## EXAMPLES

    curl https://trylepton.app/
    curl -o page.html https://example.com/
    curl -I https://github.com/
    curl -s -o /dev/null -w "%{http_code}\n" https://trylepton.app/
    curl -LO https://github.com/danieljaouen/lepton.iso/releases/latest/download/lepton.iso
    curl -C - -LO https://example.com/large-file.zim
    curl -sL https://example.com/file.tar.gz | tar xz
    curl -X PUT -H "Content-Type: application/json" -d '{"on":true}' http://127.0.0.1:8080/api
    curl -m 5 -o sample.bin -H "Icy-MetaData: 1" http://radio.example/stream

## SEE ALSO

wget(1), www(1), firefox(1), httpd(1), gh(1), proxy(1)
