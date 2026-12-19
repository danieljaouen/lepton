---
title: Monero
order: 12
section: apps
summary: A Monero (XMR) wallet: receive, send with your password or a YubiKey, run your own node, and mine.
---

# Monero

**Monero**, on the desktop (or `monero` in a terminal window), sends,
receives and mines [Monero](https://www.getmonero.org) (XMR), a digital
currency whose amounts and addresses aren't public. The first time, it
installs Monero's own wallet program and a miner (about 31 MB).

## Your wallet

**Make a new wallet** asks for a name and a password, then shows **25
words**. Write them on paper, in order:

- the words *are* the wallet. Without them, a lost computer is lost money;
- anyone who sees them can take what's in it, so don't photograph them or
  save them in a file.

The password locks the wallet on this computer. If you forget it, choose
**Restore from 25 words**, and say when the wallet was made: without a
date, reading all the blocks takes many hours.

**Lock** (Ctrl+L) closes the wallet.

## Receiving

**Receive** shows an address, as text and as a QR code. Give each payer a
**New address** of their own, so they can't tell that they pay the same
person.

A payment shows within a minute or so. You can spend it after about 20
minutes.

## Sending

1. In **Send**, paste the address and type the amount.
2. **Review** shows the address, the amount and the fee. Nothing is sent
   yet.
3. Check the address against where you got it, then approve with the
   wallet's password.

A payment can't be taken back. If the window says that one *may* have been
sent, look in the list some minutes later before you try again.

### Approving with a YubiKey

A [security key](security-keys.html) that you added for logging in can
approve payments: when the review says "or touch your security key", a
touch sends it. This saves typing. It doesn't protect the wallet from
someone who has its file and password.

## The node

A wallet reads the blocks from a **node**. A public one sees your IP
address and when you send, but not your keys, balance or addresses.

The most private node is your own. It keeps all the blocks on a drive:

1. Plug in a [drive](storage.html): exFAT or ext4, and an SSD if you can.
2. In **Node**, choose it, and press **Keep the blocks here**.

**Pruned** needs about 100 GB and is enough for a wallet; all the blocks
take up to 300 GB. The first copy takes a day or more, and the public node
is used until then.

The node runs while the window is open. Before you eject the drive, press
**Stop it** and wait a few seconds, or the copy can be damaged.

## Mining

**Mine** has the computer work for Monero's network, through a pool, and
pays what you earn to this wallet. Choose a pool and the number of cores,
and press **Start mining**.

Don't expect much: an M1 MacBook Pro makes about 0.0001 to 0.0002 XMR a
day, at December 2026's difficulty. A pool pays only above a least amount,
which can take months or years.

- Other programs go first, but mining uses power and makes heat. On
  battery, it pauses.
- It stops when you close the window or lock the wallet.
- The pool takes about 1%, the miner's authors 1%, and the pool sees your
  IP address.

Mine only on computers that are yours, or whose owner agreed.

Your wallets are in `~/Monero/wallets`. Removing the app leaves them.

<!-- commands: monero -->
