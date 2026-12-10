## DESCRIPTION

Change your password: you are asked for the current one, then for the
new one twice. root may set anyone's password (`sudo passwd USER`)
without the current one. Passwords are stored only as salted
PBKDF2-SHA512 hashes.

An encrypted home's key (home(1)) is wrapped with the new password too.
When root sets the password of someone whose encrypted home is locked,
it can't be: the home still opens with the old password, or the
recovery key (`home unlock`).

## OPTIONS

- `--stdin`: read the new password from standard input (root only, for
  scripts).

## SEE ALSO

useradd(1), home(1), sudo(1), su(1)
