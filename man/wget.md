## DESCRIPTION

Download each URL over HTTP or HTTPS to a file in the current folder,
named after the last part of the URL's path (`index.html` when it ends
in a folder), as GNU wget does. Redirects are followed, and the file is
written as it arrives, so a large download needn't fit in memory. A URL
without a scheme gets `http://`. HTTPS certificates are verified
against the system's certificate authorities.

`fetch` is the same command (as BSD's, it saves to a file). It shares
`curl`'s proxies and messages.

## OPTIONS

- `-O FILE`, `--output-document=FILE`: save to FILE instead (`-O -`:
  print to standard output).
- `-q`, `--quiet`: do not report where the file was saved.
- `-k`, `--no-check-certificate`: do not verify the server's
  certificate.

## EXIT STATUS

0 on success, 22 if the server answered with an HTTP error (400 or
above), 6 if a request failed.

## EXAMPLES

    wget https://github.com/danieljaouen/lepton.iso/releases/latest/download/lepton.iso
    wget -O page.html https://example.com/
    wget -qO - https://example.com/ | grep title

## SEE ALSO

curl(1), www(1), proxy(1)
