## DESCRIPTION

The data partition, `LEPTON-DATA`: everything an installed Lepton keeps
(homes, accounts, Wi-Fi passwords, apps, logs). `data` says whether it
is encrypted, which accounts' passwords open it, and whether it can be
unlocked over SSH at boot. Everything else is root's: run it with
`sudo`.

An encrypted data partition (made by `lepton-install --encrypt`, or
encrypted where it is with `data encrypt`) is opened at every start,
before anything else: each console asks for the disk password, an
account's password or the recovery key.

`data encrypt [USER]`
:   Encrypt the data partition where it is, keeping everything on it,
    at the next start. USER (by default, the one running `sudo`) is the
    account whose password opens it; you are asked for it, and shown a
    recovery key once: write it down. At the restart, Lepton asks for
    the disk password, makes 16 MiB of room at the end of the file
    system (`resize2fs`), and rewrites the whole partition encrypted: a
    few minutes for every 10 GB. If it stops (a power cut), the next
    start asks for the password again and carries on. It needs 64 MiB
    free. Copy what you can't lose somewhere else first. If USER's
    password changes before the restart (`passwd`), the new one opens
    the disk.

`data cancel`
:   Don't encrypt it at the next start after all.

`data add USER`
:   USER's password opens the disk too (you are asked for it).

`data remove USER`
:   USER's password no longer opens it (`userdel` does this too). Not
    the last account's: the disk would open with the recovery key only.

`data recovery`
:   A new recovery key, shown once; the old one no longer opens the disk.

`data ssh on`
:   Unlock over SSH at boot, for a machine nobody sits at (a VM on
    another computer): while Lepton waits for the disk password, a small
    SSH server on port 2222 lets the accounts that open the disk log in
    with their keys (from `~/.ssh/authorized_keys`, copied into the
    partition's header, and again at every start), and asks for it there.
    Its host key is its own, kept unencrypted (it must be read before the
    disk opens): someone with the disk could pretend to be this server,
    never sshd. Wired networks only: Wi-Fi's passwords are on the
    encrypted partition.

`data ssh off`
:   Only the consoles ask.

## OPTIONS

- `--password-stdin`: read the account's password from standard input
  (`encrypt`, `add`).
- `--port PORT`: the port to unlock on, for `ssh on` (default 2222; not
  22, sshd's).

## EXAMPLES

    data
    sudo data encrypt
    sudo reboot
    sudo data add bob
    sudo data ssh on
    ssh -p 2222 alice@lepton

## SEE ALSO

lepton-install(1), home(1), passwd(1), sshd(8), https://trylepton.app/docs/getting-started.html#encrypting-the-data-partition
