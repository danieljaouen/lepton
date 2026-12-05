## DESCRIPTION

Fetch URL over HTTP or HTTPS and write the response body to standard
output (or to a file). Redirects are followed with `-L`, as curl
does (without it, a redirect's own answer is shown). A URL without a scheme
gets `http://`. HTTPS certificates are verified against the system's
certificate authorities, and Lepton's own (the one `cert local` and
`httpd` sign with).

A download is written to its file as it arrives, so a large one (an
ISO) needn't fit in memory, and it may take as long as it needs.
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
- `-I`: send a HEAD request and print the status line and headers.
- `-d DATA`: send DATA as a form POST.
- `-s`: silent: do not report where the body was saved.
- `-k`: do not verify the server's certificate.
- `-x PROXY`, `--proxy=PROXY`: go through PROXY (`http://`, `socks5://`,
  `socks5h://`, ...) instead of the configured one.
- `--noproxy=HOSTS`: reach these hosts directly (`*` for all).
- `-L`, `--location`: follow redirects.
- `-H`, `-X`: accepted for compatibility.

## PROXIES

Requests go through the system's proxy, if one is set (see `proxy`), or
through `https_proxy`, `http_proxy` or `all_proxy` when set.

## EXIT STATUS

0 on success, 22 if the server answered with an HTTP error (400 or
above), 23 if the output couldn't be written (binary refused on a
terminal, or `-O` with no file name in the URL). A failed request says
why, as curl does, with curl's status: 6 the name couldn't be resolved,
7 the connection failed (refused, no route), 28 it timed out, 35 the
TLS handshake failed, 60 the server's certificate isn't trusted (`-k`
connects anyway), 52 the server sent nothing, 56 receiving failed.

## EXAMPLES

    curl https://trylepton.app/
    curl -o page.html https://example.com/
    curl -I https://github.com/
    curl -LO https://github.com/danieljaouen/lepton.iso/releases/latest/download/lepton.iso
    curl -sL https://example.com/file.tar.gz | tar xz

## SEE ALSO

wget(1), www(1), firefox(1), httpd(1), gh(1), proxy(1)
