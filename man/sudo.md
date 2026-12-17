## DESCRIPTION

Run COMMAND as root, after asking for your own password. If one of your
security keys is plugged in (security-key(1)), a touch of it does
instead: the prompt says `(or touch your security key)`. Once you have
answered, `sudo` remembers it for 5 minutes on that terminal. Members of
the `sudo` group may use `sudo`; the installer puts your account in it.
On the live ISO you are already root. With `-u USER`, COMMAND runs as
USER instead: any account, the system accounts services run as
(`www-data`, `postgres`) included.

## OPTIONS

- `-u USER`: run COMMAND (or the shell of `-i` and `-s`) as USER rather
  than root. A system account's home (`www-data`'s `/var/www`) is made
  the first time.
- `-i`: start a root login shell, in `/root` (like `sudo su -`).
- `-s`: start a root shell, staying in the current directory.
- `-k`: forget the password now.
- `-v`: ask for the password now, to start the 5 minutes.
- `-l`: say whether you may use `sudo`.
- `-S`: read the password from standard input (for scripts; never a
  security key).
- `-n`: never ask for a password; fail instead.

## ENVIRONMENT

The command gets `SUDO_USER` and `SUDO_UID`, naming who ran `sudo`.

## EXAMPLES

    sudo poweroff
    sudo le /etc/hosts
    sudo -i
    sudo -u www-data mix local.hex --force

## SEE ALSO

su(1), passwd(1), id(1), security-key(1), https://trylepton.app/docs/users.html
