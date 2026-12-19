## DESCRIPTION

Manage the security keys (a YubiKey, or another FIDO2 key) that log you
in. While one of your keys is plugged in, the console's login prompt,
`sudo` and `su` take a touch of it in place of your password: their
prompts say `(or touch your security key)`, and the key blinks while it
waits. The password still works. A key that isn't plugged in, or isn't
yours, changes nothing.

A key must support FIDO2's hmac-secret extension (every YubiKey 5 does).
If your home is encrypted (home(1)), a key added opens it too: the home's
key is wrapped with a secret that only that key can make.

The keys also approve payments in the Monero window (monero(1)).

The vault has keys of its own, which you add with `vault key add`
(vault(1)). Firefox uses the keys plugged in for websites, without
`security-key`: they are made the user's whose Firefox started, as are
keys plugged in later. When Lepton's own passkeys are there too, the
Passwords window asks which to use (Return for Passwords, or touch the
key).

## COMMANDS

- `list` (or nothing): your keys, whether each opens your encrypted home,
  and the keys plugged in. root: everyone's keys.
- `add [NAME]`: add the key plugged in (only one may be). It asks for
  your password, the key's PIN if the key wants it, then two touches.
  NAME defaults to the device's name, such as "Yubico YubiKey".
- `remove NAME` (or `rm`): the key no longer logs you in, or opens your
  home.
- `test`: touch a key, to see which of yours it is.
- `info`: what each key plugged in supports, and whether its PIN is set.

## OPTIONS

- `-u USER`: list or remove USER's keys (root only).

## EXAMPLES

    security-key add
    security-key add Spare
    security-key
    security-key test
    sudo security-key remove -u bob "Yubico YubiKey"

## FILES

- `/var/lib/lepton/security-keys`: the keys, and the public keys their
  signatures are checked with (root's alone).

## SEE ALSO

sudo(1), su(1), passwd(1), home(1), vault(1), firefox(1), https://trylepton.app/docs/security-keys.html
