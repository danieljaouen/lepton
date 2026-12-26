---
title: Logging in to Lepton over SSH
order: 4
section: network
summary: Turn on Lepton's SSH server, log in with a key from another computer, and copy files.
---

# Logging in to Lepton over SSH

Lepton's SSH server, `sshd`, is off until you turn it on. It takes only
keys, never passwords.

1. On Lepton, add the other computer's public key (its
   `~/.ssh/id_ed25519.pub`) to your account. In UTM, copy it on the Mac
   and paste it:

   ```sh
   mkdir -p ~/.ssh
   pbpaste >> ~/.ssh/authorized_keys
   chmod 600 ~/.ssh/authorized_keys
   ```

2. Start the server, now and at every boot:

   ```sh
   sudo svc enable --now sshd
   svc logs sshd                  # the address to use, and the host key's fingerprint
   ```

3. From the other computer:

   ```sh
   ssh alice@192.168.1.23
   ```

   The first time, compare the fingerprint with the one in the log.

To use another port, run `sudo svc edit sshd` and change the command to
`sshd -p 2222`. If the [firewall](firewall.html) is on, allow that port
too: `sudo firewall allow 2222`. It allows port 22 from the start. To turn it off, `sudo svc disable --now sshd`.

## In UTM

The Mac itself can reach a VM on the **Shared Network**. For other
computers, choose **Bridged** networking.

## Copying files

`scp`, `sftp`, [`rsync`](rsync.html) and `sshfs` on the other computer all
work:

```sh
rsync -av dir/ alice@192.168.1.23:dir/
```

Over SFTP, each account sees only its home.

## Good to know

- `who` shows who is logged in. `svc logs sshd` shows every login and
  every refused key.
- `authorized_keys` is ignored if others may write to it.
- Root can log in with `/root/.ssh/authorized_keys`, which is how to reach
  the live ISO.
- Closing the connection ends what the session started. Use
  [tmux](tmux.html) to keep it.
- An [encrypted home](home-encryption.html) asks for your password after
  the key. With an [encrypted disk](disk-encryption.html#unlocking-over-ssh),
  the server starts only once the disk is unlocked.
- Lepton can be a jump host: `ssh -J alice@lepton server`.

<!-- commands: sshd who -->
