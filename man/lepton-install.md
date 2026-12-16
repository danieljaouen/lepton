## DESCRIPTION

Install Lepton from the running ISO onto a disk, so that your files,
apps and accounts are kept, or upgrade an installed Lepton to the
release you booted. Only root may install: on the live ISO you are
root; on an installed system use `sudo`.

`lepton-install` asks which disk to use (unless DISK is named), shows
what is on it, and asks you to confirm. On a disk without Lepton it
installs, then asks you to create your user account (a name and a
password), which may use `sudo`. On a disk that has Lepton it asks
whether to upgrade (replace Lepton, keeping everything else) or erase
it and install from scratch.

A disk that has other systems on it keeps them: Lepton goes into an
empty partition or free space, never into EFI, Apple or Microsoft
system partitions or one with files in it. Name a PARTITION to choose
the place yourself.

On a Mac with Apple silicon (booted with the Asahi kernel) Lepton goes
into free space on the Mac's SSD (left by Asahi's installer) or on an
external drive. The SSD is never erased (`--erase` is refused there),
and its own partitions are never offered. Installed on the SSD, Lepton's
boot loader goes in the EFI partition Asahi's installer made, so the
Mac starts Lepton from there.

With backups on (`backup on`), an upgrade of the Lepton that is running
first keeps the release it replaces: on the backup drive if one is
plugged in, else on the data partition (its last three). `backup os
RELEASE` puts one back.

## ENCRYPTION

A new install can encrypt its data partition, `LEPTON-DATA`: the
installer asks, after your account (`--encrypt` answers yes; `-y`
alone means no). Everything on it (homes, accounts, Wi-Fi passwords,
apps, logs) is then encrypted with dm-crypt (AES-256-XTS), and at every
start each console asks for the disk password, before anything else
starts. It is your account's password (`passwd` changes both); it
opens your encrypted home too, if you have one. A recovery key, shown
once when the install is done, opens the disk if the password is lost:
write it down. The key is stored at the start of the partition, only
wrapped by the password and by the recovery key. An installed Lepton
is encrypted where it is with `data encrypt` (data(1)); upgrades keep
the encryption.

## OPTIONS

- `-y`, `--yes`: do not ask: install, or upgrade an existing Lepton.
- `--upgrade`: upgrade, without asking.
- `--erase`: erase the disk and install from scratch (asks to confirm
  unless `-y`).
- `--iso FILE`: install or upgrade from a downloaded ISO file instead of
  the booted ISO. On an installed system this is how to upgrade: then
  `sudo reboot`.
- `-u NAME`: the user account to create.
- `--password-stdin`: read the account's password from standard input.
- `--encrypt`: encrypt the data partition, without asking (see ENCRYPTION).

## EXAMPLES

    lepton-install
    echo PASSWORD | lepton-install -y -u alice --password-stdin /dev/vda
    echo PASSWORD | lepton-install -y -u alice --password-stdin --encrypt /dev/vda
    lepton-install /dev/vda3
    sudo lepton-install --iso ~/Downloads/lepton.iso

## SEE ALSO

lsblk(1), useradd(1), sudo(1), data(1), backup(1), https://trylepton.app/docs/getting-started.html
