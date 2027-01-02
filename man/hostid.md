## DESCRIPTION

Print the host's numeric identifier in hexadecimal: the 4 bytes of
`/etc/hostid` if there is one, or else a number from the machine's IPv4
address (as glibc's gethostid makes it). Some licensed software uses it
to tell machines apart; it isn't unique.

## EXAMPLES

    hostid

## SEE ALSO

hostname(1), uname(1)
