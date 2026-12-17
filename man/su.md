## DESCRIPTION

Start a shell as USER (root by default). `exit` or Ctrl-D returns to
your own shell. You need USER's password, unless you are root, or a touch of
one of USER's security keys (security-key(1)) if one is plugged in. root has
no password, so to become root use `sudo su -` or `sudo -i`. Neither do
the system accounts services run as (`www-data`, `postgres`, `tor`):
only root may become them, `sudo su - www-data`; to run one command,
`sudo -u www-data COMMAND`.

## OPTIONS

- `-`, `-l`, `--login`: a login shell, starting in USER's home with
  USER's environment.
- `-c COMMAND`: run COMMAND as USER instead of a shell.

## EXAMPLES

    sudo su -
    su bob
    su - bob -c 'ls ~'
    sudo su - www-data

## SEE ALSO

sudo(1), whoami(1), passwd(1), security-key(1)
