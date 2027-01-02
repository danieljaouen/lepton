## DESCRIPTION

Print the name of the user who logged in on this terminal (at the
console or over SSH): what `su` and `sudo` don't change, unlike
whoami(1). It fails when there is no login (in a service, say).

## EXIT STATUS

0 on success, 1 if there is no login.

## EXAMPLES

    logname
    sudo sh -c 'echo $(logname) is root now'

## SEE ALSO

whoami(1), who(1), id(1)
