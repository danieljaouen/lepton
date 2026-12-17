## DESCRIPTION

Change your password: you are asked for the current one, then for the
new one twice. root may set anyone's password (`sudo passwd USER`)
without the current one. Passwords are stored only as salted
PBKDF2-SHA512 hashes.

An encrypted home's key (home(1)) is wrapped with the new password too.
Security keys that log you in (security-key(1)) keep working: they
don't depend on the password.
When root sets the password of someone whose encrypted home is locked,
it can't be: the home still opens with the old password, or the
recovery key (`home unlock`).

On a Lepton whose data partition is encrypted (`lepton-install
--encrypt`), the disk's key is wrapped with the new password as well,
so the password asked for at every start is the new one. The same goes
for one that `data encrypt` is to encrypt at the next start. If the key
can't be wrapped again, `passwd` says so, and how to put it right, and
exits with status 1: your login password has changed, the disk's hasn't.

## OPTIONS

- `--stdin`: read the new password from standard input (root only, for
  scripts).

## SEE ALSO

useradd(1), home(1), sudo(1), su(1), data(1), lepton-install(1), security-key(1)
